import Foundation
import UIKit
import Network
@preconcurrency import WebRTC

/// Lab-only test receiver; the caller owns a foreground Task and cancels on dismissal.
/// WebRTC objects stay on the main actor; delegate callbacks export only value data.
@MainActor
final class NOLiveTestPeer {
    enum Failure: Error { case unavailable, busy, negotiation, invalidReply, candidateLimit }
    enum Source: String {
        case test, aquarium
    }
    enum Encoder: String {
        case auto, software, v4l2
    }
    enum CaptureProfile: String {
        case low, standard
    }
    private var mediaText = ""
    private var currentCaptureFps: Int?
    private var currentBitrate: Int?
    private var currentWidth: Int?
    private var currentEncoder: String?
    private var reducePending = false
    func reduceCaptureLoad() { if running { reducePending = true } }
    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(),
                                        decoderFactory: RTCDefaultVideoDecoderFactory())
    }()
    let view = RTCMTLVideoView(frame: .zero)
    private var running = false
    private var track: RTCVideoTrack?
    private var bridge = NOLivePeerCallbacks()
    private let counter = NOLiveFrameCounter()
    var decodedFrames: Int { counter.count }
    private(set) var stage = "idle"
    private(set) var detail = ""
    private var statisticsText = "RTP packets: — · DTLS: —"
    private var serverText = "Pi: —"
    private var remoteCandidates = 0
    var diagnosticText: String {
        "\(stage) · \(detail)\n\(bridge.summary) · Remote ICE: \(remoteCandidates)\n\(serverText)\n\(mediaText)\n\(statisticsText)\nDecoded frames: \(decodedFrames)"
    }
    func errorText(_ error: Error) -> String {
        if let http = error as? NOLiveHTTPError { return http.description }
        if error is CancellationError { return "cancelled" }
        if let failure = error as? Failure { return String(describing: failure) }
        if let failure = error as? NOTransactionV1.Failure { return String(describing: failure) }
        if let url = error as? URLError { return "URL error \(url.code.rawValue)" }
        return "SDK error code \((error as NSError).code)"
    }
    private func mark(_ value: String, _ info: String = "") {
        stage = value; detail = info
        print("LIVEVIEW \(value) \(info)")
    }
    private var connection: RTCPeerConnection?

    private struct Reply: Decodable {
        let sessionId: String
        let state: String
        let answer: String?
        let candidates: [String]
        let diagnostics: Diagnostics?
    }
    private struct Diagnostics: Decodable {
        let iceGathering: String?
        let iceConnection: String?
        let peerConnection: String?
        let signaling: String?
        let dtls: String?
        let localCandidates: Int?
        let remoteCandidates: Int?
        let source: String?
        let encoder: String?
        let width: Int?
        let height: Int?
        let fps: Int?
        let bitrateKbps: Int?
        let captureFrames: Int?
        let captureDropped: Int?
        let captureFps: Int?
        let encoderOutputFrames: Int?
        let captureReadbackUs: Int?
        let captureFrameAgeMs: Double?
    }

    /// Blocks until cancellation/error. Do not call from a detached or background task.
    func run(device: NODeviceSession, generation: UUID, source: Source = .test,
             encoder: Encoder = .auto, profile: CaptureProfile = .low) async throws {
        guard !running else { throw Failure.busy }
        running = true
        bridge = NOLivePeerCallbacks()
        counter.reset()
        statisticsText = "RTP packets: — · DTLS: —"
        serverText = "Pi: —"; remoteCandidates = 0
        mediaText = ""; currentCaptureFps = nil; currentBitrate = nil
        currentWidth = nil; currentEncoder = nil; reducePending = false
        mark("capabilities")
        defer {
            if let track { track.remove(view); track.remove(counter) }
            track = nil
            connection?.close(); connection = nil
            running = false
        }
        let cap = try await device.liveCapabilities(generation: generation)
        guard cap.supported, (source == .test ? cap.testSource == true : cap.aquariumSource == true) else {
            mark("capabilities", "requested source unavailable"); throw Failure.unavailable
        }
        if source == .aquarium, encoder == .v4l2, cap.v4l2Available != true {
            mark("capabilities", "V4L2 factory unavailable"); throw Failure.unavailable
        }
        mark("peer setup", source.rawValue)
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
        let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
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
            if op != "poll" { mark("HTTPS " + op) }
            let bytes = try await device.liveSignal(generation: generation, payload: data)
            let reply = try JSONDecoder().decode(Reply.self, from: bytes)
            guard reply.sessionId == id, reply.candidates.count <= 64,
                  ["negotiating", "answer", "closed"].contains(reply.state) else { throw Failure.invalidReply }
            if let d = reply.diagnostics {
                serverText = "Pi ICE: \(d.iceConnection ?? "—") · Gathering: \(d.iceGathering ?? "—") · DTLS: \(d.dtls ?? "—")"
                currentCaptureFps = d.captureFps
                currentBitrate = d.bitrateKbps
                currentWidth = d.width
                currentEncoder = d.encoder
                if let source = d.source, let encoder = d.encoder {
                    mediaText = "\(source) / \(encoder) · \(d.width ?? 0)×\(d.height ?? 0) · \(d.captureFps ?? d.fps ?? 0) fps · \(d.bitrateKbps ?? 0) kbps\nCapture: \(d.captureFrames ?? 0) · Dropped: \(d.captureDropped ?? 0) · Encoder buffers: \(d.encoderOutputFrames ?? 0)\nReadback: \(d.captureReadbackUs ?? 0) µs · Frame age: \(d.captureFrameAgeMs ?? 0) ms"
                }
            }
            return reply
        }

        do {
            // Wait for the monitor's initial path. This is a gate, not a per-socket binding guarantee.
            mark("Wi-Fi path check")
            for _ in 0..<30 where !route.allowed {
                try await Task.sleep(for: .milliseconds(100))
            }
            guard route.allowed else { throw Failure.unavailable }
            mark("create SDP offer")
            let sdp: String = try await withCheckedThrowingContinuation { c in
                peer.offer(for: constraints) { description, error in
                    if let error { c.resume(throwing: error) }
                    else if let description { c.resume(returning: description.sdp) }
                    else { c.resume(throwing: Failure.negotiation) }
                }
            }
            try Task.checkCancellation()
            mark("set local SDP")
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                peer.setLocalDescription(RTCSessionDescription(type: .offer, sdp: sdp)) { error in
                    if let error { c.resume(throwing: error) } else { c.resume() }
                }
            }
            var extra: [String: Any] = ["sdp": sdp]
            if source == .aquarium {
                extra["source"] = source.rawValue
                extra["encoder"] = encoder.rawValue
                extra["profile"] = profile.rawValue
            }
            var reply = try await request("offer", extra: extra)
            mark("offer accepted", "waiting for answer")
            var applied = false
            var seen = Set<String>()
            var seq = 0
            var ended = false
            let start = ContinuousClock.now
            var lastStats = start
            var lastFrames = 0
            while !Task.isCancelled {
                guard route.allowed else { mark("Wi-Fi path lost"); throw Failure.unavailable }
                guard !bridge.failed else { mark("ICE failed"); throw Failure.negotiation }
                if let answer = reply.answer, !applied {
                    guard answer.utf8.count <= 32000,
                          !answer.split(whereSeparator: \.isNewline).contains(where: { $0.hasPrefix("a=candidate:") }),
                          answer.contains("a=fingerprint:sha-256 ") else { throw Failure.invalidReply }
                    mark("set remote SDP")
                    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                        peer.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: answer)) { error in
                            if let error { c.resume(throwing: error) } else { c.resume() }
                        }
                    }
                    applied = true
                    mark("answer applied", "waiting for ICE/media")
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
                        remoteCandidates = seen.count
                    }
                    if track == nil, let video = peer.receivers.compactMap({ $0.track as? RTCVideoTrack }).first {
                        video.add(view); video.add(counter); track = video
                        mark("video track attached")
                    }
                }
                let batch = bridge.drain()
                for value in batch.values {
                    guard seq < 63 else { throw Failure.candidateLimit }
                    do {
                        _ = try await request("ice", extra: ["sequence": seq + 1, "candidate": value])
                        seq += 1
                    } catch let error as NOLiveHTTPError where error.status == 400 &&
                        ["ice_address_mismatch", "ice_mdns_unresolved", "ice_mdns_resolver_unavailable"].contains(error.code ?? "") {
                        mark("ICE candidate skipped", error.description)
                    }
                }
                if batch.complete && !ended {
                    seq += 1
                    _ = try await request("ice", extra: ["sequence": seq, "candidate": NSNull()])
                    ended = true
                }
                let now = ContinuousClock.now
                if now - lastStats >= .seconds(1) {
                    let delta = decodedFrames - lastFrames
                    lastFrames = decodedFrames
                    lastStats = now
                    let callbacks = bridge
                    if callbacks.beginStats() {
                        peer.statistics { report in
                            callbacks.endStats(NOLivePeerCallbacks.statisticsSummary(report))
                        }
                    }
                    statisticsText = callbacks.statsText + " · Frames/sample: \(delta)"
                }
                if decodedFrames > 0 { stage = "receiving video"; detail = "first frame received" }
                else if now - start > .seconds(20) {
                    mark("first frame timeout", bridge.summary)
                    throw Failure.negotiation
                }
                if reducePending, source == .aquarium, let width = currentWidth,
                   let bitrate = currentBitrate, let activeEncoder = currentEncoder, currentCaptureFps != nil {
                    reducePending = false
                    reply = try await request("quality", extra: [
                        "fps": width == 320 ? 3 : 5,
                        "bitrateKbps": activeEncoder == "software" ? min(bitrate, 200) : bitrate
                    ])
                }
                try await Task.sleep(for: .milliseconds(500))
                reply = try await request("poll")
                guard reply.state != "closed" else { throw Failure.negotiation }
            }
        } catch {
            // If the generation has already ended, the server's short lease cleans up.
            let previous = stage
            let message = errorText(error)
            if !Task.isCancelled { _ = try? await request("stop") }
            mark(previous + " failed", message)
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
    private var gathering = 0
    private var ice = 0
    private var accepted = 0
    private var skipped = 0
    private var statsPending = false
    private var statsValue = "RTP packets: — · DTLS: —"
    var statsText: String { lock.withLock { statsValue } }
    func beginStats() -> Bool {
        lock.withLock {
            guard !statsPending else { return false }
            statsPending = true
            return true
        }
    }
    func endStats(_ value: String) { lock.withLock { statsValue = value; statsPending = false } }
    var summary: String { lock.withLock { "ICE gathering: \(gathering) · state: \(ice) · Local: \(accepted) / skipped: \(skipped)" } }
    var failed: Bool { lock.withLock { fault } }
    func reset() { lock.withLock { queue.removeAll(); complete = false; fault = false; gathering = 0; ice = 0; accepted = 0; skipped = 0 } }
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
    static func isMDNSHost(_ value: String) -> Bool {
        let p = value.split(separator: " ")
        guard value.utf8.count <= 1024, p.count >= 8, p[0].hasPrefix("candidate:"),
              p[1] == "1", p[2].lowercased() == "udp", p[6] == "typ", p[7] == "host",
              let port = UInt16(p[5]), port > 0 else { return false }
        let host = String(p[4]).lowercased()
        let name = host.hasSuffix(".local.") ? String(host.dropLast(7)) : host.hasSuffix(".local") ? String(host.dropLast(6)) : ""
        return UUID(uuidString: name) != nil
    }
    static func statisticsSummary(_ report: RTCStatisticsReport) -> String {
        var packets = 0
        var frames = 0
        var dtls = "—"
        for entry in report.statistics.values {
            if entry.type == "inbound-rtp",
               (entry.values["kind"] as? String ?? entry.values["mediaType"] as? String) == "video" {
                packets += (entry.values["packetsReceived"] as? NSNumber)?.intValue ?? 0
                frames += (entry.values["framesDecoded"] as? NSNumber)?.intValue ?? 0
            }
            if entry.type == "transport", let state = entry.values["dtlsState"] as? String,
               ["new", "connecting", "connected", "closed", "failed"].contains(state) { dtls = state }
        }
        return "RTP packets: \(packets) · SDK decoded: \(frames) · DTLS: \(dtls)"
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let value = candidate.sdp
        guard candidate.sdpMLineIndex == 0, Self.isPrivateHost(value) || Self.isMDNSHost(value) else {
            lock.withLock { skipped += 1 }; return
        }
        lock.withLock { if accepted < 63 { queue.append(value); accepted += 1 } else { fault = true } }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {
        lock.withLock { gathering = newState.rawValue; if newState == .complete { complete = true } }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        lock.withLock { ice = newState.rawValue; if newState == .failed || newState == .closed { fault = true } }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}
