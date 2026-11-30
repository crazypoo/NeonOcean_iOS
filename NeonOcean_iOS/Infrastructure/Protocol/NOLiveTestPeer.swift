import Foundation
import UIKit
import Network
@preconcurrency import WebRTC

/// Lab-only test receiver; the caller owns a foreground Task and cancels on dismissal.
/// WebRTC objects stay on the main actor; delegate callbacks export only value data.
@MainActor
final class NOLiveTestPeer {
    enum Failure: Error { case unavailable, busy, negotiation, invalidReply, candidateLimit }
    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(),
                                        decoderFactory: RTCDefaultVideoDecoderFactory())
    }()
    let view = RTCMTLVideoView(frame: .zero)
    private var running = false
    private var track: RTCVideoTrack?
    private let bridge = NOLivePeerCallbacks()
    private let counter = NOLiveFrameCounter()
    var decodedFrames: Int { counter.count }
    private var connection: RTCPeerConnection?

    private struct Reply: Decodable {
        let sessionId: String
        let state: String
        let answer: String?
        let candidates: [String]
    }

    /// Blocks until cancellation/error. Do not call from a detached or background task.
    func run(device: NODeviceSession, generation: UUID) async throws {
        guard !running else { throw Failure.busy }
        running = true
        bridge.reset()
        counter.reset()
        defer {
            if let track { track.remove(view); track.remove(counter) }
            track = nil
            connection?.close(); connection = nil
            running = false
        }
        let cap = try await device.liveCapabilities(generation: generation)
        guard cap.supported, cap.testSource == true else { throw Failure.unavailable }
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.iceServers = []
        config.tcpCandidatePolicy = .disabled
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let peer = Self.factory.peerConnection(with: config, constraints: constraints, delegate: bridge) else {
            throw Failure.negotiation
        }
        connection = peer
        let transceiver = RTCRtpTransceiverInit()
        transceiver.direction = .recvOnly
        guard peer.addTransceiver(of: .video, init: transceiver) != nil else { throw Failure.negotiation }
        let id = UUID().uuidString.lowercased()
        let monitor = NWPathMonitor()
        let route = NOLiveRoute()
        monitor.pathUpdateHandler = { path in
            route.update(path.status == .satisfied &&
                (path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)))
        }
        monitor.start(queue: DispatchQueue(label: "neonocean.live.route"))
        defer { monitor.cancel() }

        func request(_ op: String, extra: [String: Any] = [:]) async throws -> Reply {
            var object = extra
            object["op"] = op; object["version"] = 1; object["sessionId"] = id
            let data = try JSONSerialization.data(withJSONObject: object)
            let bytes = try await device.liveSignal(generation: generation, payload: data)
            let reply = try JSONDecoder().decode(Reply.self, from: bytes)
            guard reply.sessionId == id, reply.candidates.count <= 64,
                  ["negotiating", "answer", "closed"].contains(reply.state) else { throw Failure.invalidReply }
            return reply
        }

        do {
            // Wait for the monitor's initial path. This is a gate, not a per-socket binding guarantee.
            for _ in 0..<10 where !route.allowed {
                try await Task.sleep(for: .milliseconds(100))
            }
            guard route.allowed else { throw Failure.unavailable }
            let sdp: String = try await withCheckedThrowingContinuation { c in
                peer.offer(for: constraints) { description, error in
                    if let error { c.resume(throwing: error) }
                    else if let description { c.resume(returning: description.sdp) }
                    else { c.resume(throwing: Failure.negotiation) }
                }
            }
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                peer.setLocalDescription(RTCSessionDescription(type: .offer, sdp: sdp)) { error in
                    if let error { c.resume(throwing: error) } else { c.resume() }
                }
            }
            var reply = try await request("offer", extra: ["sdp": sdp])
            var applied = false
            var seen = Set<String>()
            var seq = 0
            var ended = false
            let start = ContinuousClock.now
            while !Task.isCancelled {
                guard route.allowed, !bridge.failed else { throw Failure.negotiation }
                if let answer = reply.answer, !applied {
                    guard answer.utf8.count <= 32000,
                          !answer.split(whereSeparator: \.isNewline).contains(where: { $0.hasPrefix("a=candidate:") }),
                          answer.contains("a=fingerprint:sha-256 ") else { throw Failure.invalidReply }
                    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                        peer.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: answer)) { error in
                            if let error { c.resume(throwing: error) } else { c.resume() }
                        }
                    }
                    applied = true
                }
                if applied {
                    for value in reply.candidates where !seen.contains(value) {
                        guard NOLivePeerCallbacks.isPrivateHost(value) else { throw Failure.invalidReply }
                        let ice = RTCIceCandidate(sdp: value, sdpMLineIndex: 0, sdpMid: nil)
                        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                            peer.add(ice) { error in
                                if let error { c.resume(throwing: error) } else { c.resume() }
                            }
                        }
                        seen.insert(value)
                    }
                    if track == nil, let video = peer.receivers.compactMap({ $0.track as? RTCVideoTrack }).first {
                        video.add(view); video.add(counter); track = video
                    }
                }
                let batch = bridge.drain()
                for value in batch.values {
                    seq += 1
                    guard seq <= 63 else { throw Failure.candidateLimit }
                    _ = try await request("ice", extra: ["sequence": seq, "candidate": value])
                }
                if batch.complete && !ended {
                    seq += 1
                    _ = try await request("ice", extra: ["sequence": seq, "candidate": NSNull()])
                    ended = true
                }
                if decodedFrames == 0, ContinuousClock.now - start > .seconds(12) { throw Failure.negotiation }
                try await Task.sleep(for: .milliseconds(500))
                reply = try await request("poll")
                guard reply.state != "closed" else { throw Failure.negotiation }
            }
        } catch {
            // If the generation has already ended, the server's short lease cleans up.
            if !Task.isCancelled { _ = try? await request("stop") }
            throw error
        }
        _ = try? await request("stop")
    }
}

nonisolated private final class NOLiveRoute: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func update(_ allowed: Bool) { lock.withLock { value = allowed } }
    var allowed: Bool { lock.withLock { value } }
}

nonisolated private final class NOLiveFrameCounter: NSObject, RTCVideoRenderer, @unchecked Sendable {
    private let lock = NSLock()
    private var frames = 0
    var count: Int { lock.withLock { frames } }
    func reset() { lock.withLock { frames = 0 } }
    func setSize(_ size: CGSize) {}
    func renderFrame(_ frame: RTCVideoFrame?) {
        if frame != nil { lock.withLock { frames += 1 } }
    }
}

nonisolated private final class NOLivePeerCallbacks: NSObject, RTCPeerConnectionDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [String] = []
    private var complete = false
    private var fault = false
    var failed: Bool { lock.withLock { fault } }
    func reset() { lock.withLock { queue.removeAll(); complete = false; fault = false } }
    func drain() -> (values: [String], complete: Bool) {
        lock.withLock { let values = queue; queue.removeAll(); return (values, complete) }
    }
    static func isPrivateHost(_ value: String) -> Bool {
        let p = value.split(separator: " ")
        guard value.utf8.count <= 1024, p.count >= 8, p[0].hasPrefix("candidate:"),
              p[1] == "1", p[2].lowercased() == "udp", p[6] == "typ", p[7] == "host",
              let port = UInt16(p[5]), port > 0 else { return false }
        let ip = p[4].split(separator: ".").compactMap { UInt8($0) }
        guard ip.count == 4 else { return false }
        return ip[0] == 10 || (ip[0] == 172 && (16...31).contains(ip[1])) || (ip[0] == 192 && ip[1] == 168)
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let value = candidate.sdp
        guard candidate.sdpMLineIndex == 0, Self.isPrivateHost(value) else { return }
        lock.withLock { if queue.count < 64 { queue.append(value) } else { fault = true } }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {
        if newState == .complete { lock.withLock { complete = true } }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        if newState == .failed || newState == .closed { lock.withLock { fault = true } }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}
