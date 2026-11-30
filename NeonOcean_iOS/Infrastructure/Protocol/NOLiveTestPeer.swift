import Foundation
import UIKit
import Network
@preconcurrency import WebRTC

/// Lab-only test receiver; the caller owns a foreground Task and cancels on dismissal.
/// WebRTC objects stay on the main actor; delegate callbacks export only value data.
@MainActor
final class NOLiveTestPeer {
    enum Failure: Error, Equatable { case unavailable, busy, negotiation, invalidReply, candidateLimit, firstFrameTimeout, frameFrozen, hardwareUnqualified }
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
    private var fallbackText = ""
    private var hardwareAttempt = false
    var frameIsStale: Bool { decodedFrames == 0 || counter.ageSeconds > 3 }
    private struct ProbeReply: Decodable {
        let state: String
        let reason: String?
        let requestedLevel: String?
        let minimumLevel: String?
        let actualLevel: String?
        let profileLevelId: String?
    }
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
    private var counter = NOLiveFrameCounter()
    var decodedFrames: Int { counter.count }
    private(set) var stage = "idle"
    private(set) var detail = ""
    private var statisticsText = "RTP packets: — · DTLS: —"
    private var serverText = "Pi: —"
    private var remoteCandidates = 0
    var diagnosticText: String {
        "\(stage) · \(detail)\n\(fallbackText)\n\(bridge.summary) · Remote ICE: \(remoteCandidates)\n\(serverText)\n\(mediaText)\n\(statisticsText)\nDecoded frames: \(decodedFrames) · Last frame: \(String(format: "%.1f", counter.ageSeconds)) s"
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
        let captureSequence: Int?
        let rtpOutputPackets: Int?
        let captureProgressAgeMs: Int?
        let encoderProgressAgeMs: Int?
        let rtpProgressAgeMs: Int?
        let encoderFallback: Bool?
        let h264Level: String?
        let h264MinimumLevel: String?
        let h264OfferedLevel: String?
        let h264AnswerLevel: String?
        let h264ActualLevel: String?
    }

    /// Blocks until cancellation/error. Do not call from a detached or background task.
    func run(device: NODeviceSession, generation: UUID, source: Source = .test,
             encoder: Encoder = .auto, profile: CaptureProfile = .low) async throws {
        guard !running else { throw Failure.busy }
        running = true
        fallbackText = ""
        hardwareAttempt = false
        defer { running = false }
        do {
            try await runAttempt(device: device, generation: generation, source: source, encoder: encoder, profile: profile)
        } catch {
            let hardwareError: Bool
            if let failure = error as? Failure {
                hardwareError = failure == .firstFrameTimeout || failure == .frameFrozen
            } else if let http = error as? NOLiveHTTPError {
                let codes: Set<String> = [
                    "pipeline_start_failed", "live_pipeline_start_failed", "live_ended_start_failed",
                    "live_ended_pipeline_error_or_eos", "live_ended_live_encoder_output_timeout",
                    "live_ended_live_rtp_output_timeout", "live_ended_live_answer_timeout",
                    "live_ended_live_h264_caps_missing", "live_ended_live_h264_profile_or_level_mismatch",
                    "live_ended_live_answer_codec_or_direction", "live_ended_negotiation_callback_failed",
                    "live_ended_live_appsrc_push", "live_v4l2_probe_required",
                    "live_h264_level_unsupported", "live_ended_live_answer_level_missing",
                    "live_ended_live_answer_level_invalid", "live_ended_live_answer_level_mismatch"
                ]
                hardwareError = codes.contains(http.code ?? "")
            } else {
                hardwareError = false
            }
            guard source == .aquarium, encoder == .auto, hardwareAttempt, hardwareError,
                  !Task.isCancelled else { throw error }
            fallbackText = "V4L2 failed: \(errorText(error)); retrying software (once)"
            mark("waiting for encoder release", fallbackText)
            // New UUID/PeerConnection only after Pi confirms its old pipeline retired.
            for _ in 0..<16 {
                try Task.checkCancellation()
                let cap = try await device.liveCapabilities(generation: generation)
                if cap.mediaBusy == false { break }
                try await Task.sleep(for: .milliseconds(500))
            }
            guard (try await device.liveCapabilities(generation: generation)).mediaBusy == false else {
                throw Failure.busy
            }
            try await runAttempt(device: device, generation: generation, source: .aquarium,
                                 encoder: .software, profile: .low)
        }
    }

    private func runAttempt(device: NODeviceSession, generation: UUID, source: Source,
                            encoder: Encoder, profile: CaptureProfile) async throws {
        bridge = NOLivePeerCallbacks()
        counter = NOLiveFrameCounter()
        hardwareAttempt = false
        statisticsText = "RTP packets: — · DTLS: —"
        serverText = "Pi: —"; remoteCandidates = 0
        mediaText = ""; currentCaptureFps = nil; currentBitrate = nil
        currentWidth = nil; currentEncoder = nil; reducePending = false
        mark("capabilities")
        defer {
            if let track { track.remove(view); track.remove(counter) }
            track = nil
            connection?.close(); connection = nil
        }
        let cap = try await device.liveCapabilities(generation: generation)
        guard cap.supported, (source == .test ? cap.testSource == true : cap.aquariumSource == true) else {
            mark("capabilities", "requested source unavailable"); throw Failure.unavailable
        }
        var selectedEncoder = encoder
        if source == .aquarium, encoder != .software {
            if cap.encoderProbe == true, cap.v4l2Available == true {
                mark("qualifying hardware encoder", profile.rawValue)
                let bytes = try JSONSerialization.data(withJSONObject: ["op":"probe","version":1,"profile":profile.rawValue])
                let deadline = ContinuousClock.now + .seconds(24)
                var verified = false
                while ContinuousClock.now < deadline {
                    try Task.checkCancellation()
                    let response = try await device.liveSignal(generation: generation, payload: bytes)
                    let result = try JSONDecoder().decode(ProbeReply.self, from: response)
                    if result.state == "verified" {
                        mark("hardware qualified", "H264 requested \(result.requestedLevel ?? "—") · actual \(result.actualLevel ?? "—")")
                        verified = true; break
                    }
                    if ["failed","unavailable"].contains(result.state) {
                        mark("hardware probe failed", result.reason ?? "unknown")
                        break
                    }
                    if result.state == "busy" { throw Failure.busy }
                    guard result.state == "probing" else { throw Failure.invalidReply }
                    try await Task.sleep(for: .milliseconds(500))
                }
                if !verified {
                    guard encoder == .auto else { throw Failure.hardwareUnqualified }
                    let latest = try await device.liveCapabilities(generation: generation)
                    guard latest.mediaBusy == false else { throw Failure.busy }
                    selectedEncoder = .software
                    fallbackText = "V4L2 not qualified (\(detail)) — software low"
                } else {
                    hardwareAttempt = true
                }
            } else {
                guard encoder == .auto else { throw Failure.hardwareUnqualified }
                selectedEncoder = .software
                fallbackText = "No verified V4L2 — software low"
            }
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
                if let value = d.encoder { hardwareAttempt = value == "v4l2" }
                if d.encoderFallback == true, fallbackText.isEmpty {
                    fallbackText = "Pi selected software low instead of hardware"
                }
                if let source = d.source, let encoder = d.encoder {
                    mediaText = "\(source) / \(encoder) · \(d.width ?? 0)×\(d.height ?? 0) · \(d.captureFps ?? d.fps ?? 0) fps · \(d.bitrateKbps ?? 0) kbps\nCapture: \(d.captureFrames ?? 0) · Dropped: \(d.captureDropped ?? 0) · Encoder buffers: \(d.encoderOutputFrames ?? 0)\nReadback: \(d.captureReadbackUs ?? 0) µs · Frame age: \(d.captureFrameAgeMs ?? 0) ms\nPi RTP buffers: \(d.rtpOutputPackets ?? 0) · Ages (ms) C/E/R: \(d.captureProgressAgeMs ?? 0)/\(d.encoderProgressAgeMs ?? 0)/\(d.rtpProgressAgeMs ?? 0)\nH264 level min/offer/set/answer/actual: \(d.h264MinimumLevel ?? "—") / \(d.h264OfferedLevel ?? "—") / \(d.h264Level ?? "—") / \(d.h264AnswerLevel ?? "—") / \(d.h264ActualLevel ?? "—")"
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
                extra["encoder"] = selectedEncoder.rawValue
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
                if decodedFrames > 0 {
                    if counter.ageSeconds > 5 {
                        mark("video frozen", "no decoded renderer frame for 5 seconds")
                        throw Failure.frameFrozen
                    }
                    stage = counter.ageSeconds > 3 ? "video stalled" : "receiving video"
                    detail = counter.ageSeconds > 3 ? "waiting for new frame" : "live frames arriving"
                } else if now - start > .seconds(20) {
                    mark("first frame timeout", bridge.summary)
                    throw Failure.firstFrameTimeout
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
            // An unstructured main-actor cleanup task is not already cancelled.
            // The transaction lane can therefore actually transmit stop after UI cancellation.
            await Task { @MainActor in _ = try? await request("stop") }.value
            mark(previous + " failed", message)
            throw error
        }
        await Task { @MainActor in _ = try? await request("stop") }.value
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
    private var lastArrival: TimeInterval?
    var count: Int { lock.withLock { frames } }
    var ageSeconds: TimeInterval {
        lock.withLock {
            guard let lastArrival else { return 0 }
            return max(0, ProcessInfo.processInfo.systemUptime - lastArrival)
        }
    }
    func setSize(_ size: CGSize) {}
    func renderFrame(_ frame: RTCVideoFrame?) {
        if frame != nil {
            lock.withLock { frames += 1; lastArrival = ProcessInfo.processInfo.systemUptime }
        }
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
