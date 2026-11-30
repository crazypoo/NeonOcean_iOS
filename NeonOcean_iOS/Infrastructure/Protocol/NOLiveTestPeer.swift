import Foundation
import UIKit
import Network
import CoreVideo
import CoreImage
@preconcurrency import WebRTC

/// Reusable foreground receive-only WebRTC session. Keep the old source file
/// in the explicit Xcode target; the DEBUG controller uses the same session.
@MainActor
final class NOWebRTCSession {
    nonisolated enum Failure: Error, Equatable, Sendable { case unavailable, routeLost, busy, negotiation, invalidReply, candidateLimit, firstFrameTimeout, frameFrozen, hardwareUnqualified }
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
    private var sharedActive = false
    private var congestionReduced = false
    private(set) var nativeStats = NOWebRTCStats()
    var videoSize: CGSize { counter.size }
    var frameAgeSeconds: TimeInterval { counter.ageSeconds }
    var frameIsStale: Bool { decodedFrames == 0 || frameAgeSeconds > 3 }
    var isSharedPlayback: Bool { sharedActive }
    var activeEncoder: String? { currentEncoder }
    var activeFPS: Int? { currentCaptureFps }
    private(set) var mediaBudget: NOWebRTCMediaBudget?
    func latestPhotoFrame() -> NOWebRTCPhotoFrame? {
        guard running, !frameIsStale else { return nil }
        return counter.latest()
    }
    private struct ProbeReply: Decodable {
        let state: String
        let reason: String?
        let requestedLevel: String?
        let minimumLevel: String?
        let actualLevel: String?
        let profileLevelId: String?
    }
    func reduceCaptureLoad() {
        guard running else { return }
        if sharedActive {
            detail = "Shared encoder: quality stays fixed for all viewers"
            return
        }
        reducePending = true
    }
    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(),
                                        decoderFactory: RTCDefaultVideoDecoderFactory())
    }()
    let view = RTCMTLVideoView(frame: .zero)
    init() {
        view.videoContentMode = .scaleAspectFit
        view.backgroundColor = .black
        view.clipsToBounds = true
        view.isAccessibilityElement = true
        view.accessibilityLabel = "Live aquarium video"
    }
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
        let h264ProbeLevel: String?
        let sharedEncoder: Bool?
        let sharedViewers: Int?
        let sharedEncoderFrames: Int?
        let sharedKeyframeRequests: Int?
        let sharedKeyframeAccepted: Int?
        let peerQueueDepth: Int?
        let peerQueueDrops: Int?
        let peerWaitingForIDR: Bool?
        let congestionHint: Bool?
        let rtcp: RTCPStats?
        let mediaBudget: NOWebRTCMediaBudget?
    }
    private struct RTCPStats: Decodable {
        let packetsSent: Int?
        let bytesSent: Int?
        let nackCount: Int?
        let pliCount: Int?
        let firCount: Int?
        let forceKeyUnitEvents: Int?
        let fractionLost: Double?
        let roundTripTimeMs: Double?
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
                    "live_ended_live_answer_level_invalid", "live_ended_live_answer_level_mismatch",
                    "live_ended_live_encoder_sps_preflight_failed", "live_ended_live_answer_packetization_invalid",
                    "live_ended_live_shared_encoder_bus_error", "live_ended_live_shared_encoder_caps_mismatch",
                    "live_ended_live_shared_encoder_sps_mismatch", "live_ended_live_shared_encoder_start_failed",
                    "live_ended_live_shared_encoder_push_failed"
                ]
                hardwareError = codes.contains(http.code ?? "")
            } else {
                hardwareError = false
            }
            guard source == .aquarium, encoder == .auto, !sharedActive, hardwareAttempt, hardwareError,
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
        sharedActive = false
        congestionReduced = false
        nativeStats = NOWebRTCStats()
        mediaBudget = nil
        statisticsText = "RTP packets: — · DTLS: —"
        serverText = "Pi: —"; remoteCandidates = 0
        mediaText = ""; currentCaptureFps = nil; currentBitrate = nil
        currentWidth = nil; currentEncoder = nil; reducePending = false
        mark("capabilities")
        defer {
            if let track { track.remove(view); track.remove(counter) }
            track = nil
            counter.clearPhoto()
            connection?.close(); connection = nil
        }
        let signaling = NOWebRTCSignalingAdapter(device: device, generation: generation)
        let cap = try await signaling.capabilities()
        guard cap.supported, (source == .test ? cap.testSource == true : cap.aquariumSource == true) else {
            mark("capabilities", "requested source unavailable"); throw Failure.unavailable
        }
        var selectedEncoder = encoder
        var selectedProfile = profile
        sharedActive = cap.sharedMedia == true && source == .aquarium
        if sharedActive, let active = cap.sharedEncoder, let existing = Encoder(rawValue: active) {
            guard cap.sharedStarting != true, cap.mediaBusy != true else { throw Failure.busy }
            guard encoder == .auto || encoder == existing else { throw Failure.busy }
            if let current = cap.sharedProfile, let sharedProfile = CaptureProfile(rawValue: current) {
                guard encoder == .auto || profile == sharedProfile else { throw Failure.busy }
                selectedProfile = sharedProfile
            }
            selectedEncoder = existing
            hardwareAttempt = existing == .v4l2
            mark("joining shared encoder", existing.rawValue)
        } else if source == .aquarium, encoder != .software {
            if cap.encoderProbe == true, cap.v4l2Available == true {
                mark("qualifying hardware encoder", profile.rawValue)
                let bytes = try signaling.makeRequest("probe", fields: ["profile":profile.rawValue])
                let deadline = ContinuousClock.now + .seconds(24)
                var verified = false
                while ContinuousClock.now < deadline {
                    try Task.checkCancellation()
                    let response = try await signaling.send(bytes)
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
            let data = try signaling.makeRequest(op, sessionId: id, fields: extra)
            if op != "poll" { mark("HTTPS " + op) }
            let bytes = try await signaling.send(data)
            let reply = try JSONDecoder().decode(Reply.self, from: bytes)
            guard reply.sessionId == id, reply.candidates.count <= 64,
                  ["negotiating", "answer", "closed"].contains(reply.state) else { throw Failure.invalidReply }
            if let d = reply.diagnostics {
                serverText = "Pi ICE: \(d.iceConnection ?? "—") · Gathering: \(d.iceGathering ?? "—") · DTLS: \(d.dtls ?? "—")"
                mediaBudget = d.mediaBudget
                currentCaptureFps = d.captureFps
                currentBitrate = d.bitrateKbps
                currentWidth = d.width
                currentEncoder = d.encoder
                if let value = d.encoder { hardwareAttempt = value == "v4l2" }
                if d.encoderFallback == true, fallbackText.isEmpty {
                    fallbackText = "Pi selected software low instead of hardware"
                }
                if d.sharedEncoder == true { sharedActive = true }
                if d.congestionHint == true, !sharedActive, encoder == .auto,
                   !congestionReduced, d.captureFps != nil {
                    congestionReduced = true
                    reducePending = true
                }
                if let source = d.source, let encoder = d.encoder {
                    mediaText = "\(source) / \(encoder) · \(d.width ?? 0)×\(d.height ?? 0) · \(d.captureFps ?? d.fps ?? 0) fps · \(d.bitrateKbps ?? 0) kbps\nCapture: \(d.captureFrames ?? 0) · Dropped: \(d.captureDropped ?? 0) · Encoder buffers: \(d.encoderOutputFrames ?? 0)\nReadback: \(d.captureReadbackUs ?? 0) µs · Frame age: \(d.captureFrameAgeMs ?? 0) ms\nPi RTP buffers: \(d.rtpOutputPackets ?? 0) · Ages (ms) C/E/R: \(d.captureProgressAgeMs ?? 0)/\(d.encoderProgressAgeMs ?? 0)/\(d.rtpProgressAgeMs ?? 0)\nH264 level min/offer/set/answer/actual: \(d.h264MinimumLevel ?? "—") / \(d.h264OfferedLevel ?? "—") / \(d.h264Level ?? "—") / \(d.h264AnswerLevel ?? "—") / \(d.h264ActualLevel ?? "—") · SPS probe: \(d.h264ProbeLevel ?? "—")"
                    if d.sharedEncoder == true {
                        mediaText += "\nShared encoder: \(d.sharedViewers ?? 0) viewers · \(d.sharedEncoderFrames ?? 0) AU · Queue \(d.peerQueueDepth ?? 0) / drops \(d.peerQueueDrops ?? 0) · IDR wait \(d.peerWaitingForIDR == true)"
                    }
                    if let rtcp = d.rtcp {
                        mediaText += "\nPi RTCP NACK/PLI/FIR: \(rtcp.nackCount.map(String.init) ?? "—")/\(rtcp.pliCount.map(String.init) ?? "—")/\(rtcp.firCount.map(String.init) ?? "—") · ForceKeyUnit \(rtcp.forceKeyUnitEvents ?? 0)"
                    }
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
            guard route.allowed else { throw Failure.routeLost }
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
                extra["profile"] = selectedProfile.rawValue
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
                guard route.allowed else { mark("Wi-Fi path lost"); throw Failure.routeLost }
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
                            callbacks.endStats(NOWebRTCStats.read(report))
                        }
                    }
                    nativeStats = callbacks.statsSnapshot
                    statisticsText = nativeStats.summary + " · Frames/sample: \(delta) · Renderer: \(Int(videoSize.width))×\(Int(videoSize.height))"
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
                if reducePending, !sharedActive, source == .aquarium, let width = currentWidth,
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
    private var dimensions = CGSize.zero
    private var photo: NOWebRTCPhotoFrame?
    func latest() -> NOWebRTCPhotoFrame? { lock.withLock { photo } }
    func clearPhoto() { lock.withLock { photo = nil } }
    var size: CGSize { lock.withLock { dimensions } }
    var count: Int { lock.withLock { frames } }
    var ageSeconds: TimeInterval {
        lock.withLock {
            guard let lastArrival else { return 0 }
            return max(0, ProcessInfo.processInfo.systemUptime - lastArrival)
        }
    }
    func setSize(_ size: CGSize) {
        guard size.width.isFinite, size.height.isFinite, size.width >= 0, size.height >= 0,
              size.width <= 8192, size.height <= 8192 else { return }
        lock.withLock { dimensions = size }
    }
    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame else { return }
        // Retain at most one native decoder surface; no GPU-view screenshots.
        // Non-CVPixelBuffer decoders still display normally; export is unavailable.
        let native = frame.buffer as? RTCCVPixelBuffer
        let stamp = ProcessInfo.processInfo.systemUptime
        lock.withLock {
            frames += 1
            lastArrival = stamp
            if let native {
                photo = NOWebRTCPhotoFrame(buffer: native.pixelBuffer,
                                          rotation: Int(frame.rotation.rawValue),
                                          sequence: frames, arrival: stamp)
            } else { photo = nil }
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
    private var statsValue = NOWebRTCStats()
    var statsSnapshot: NOWebRTCStats { lock.withLock { statsValue } }
    func beginStats() -> Bool {
        lock.withLock {
            guard !statsPending else { return false }
            statsPending = true
            return true
        }
    }
    func endStats(_ value: NOWebRTCStats) { lock.withLock { statsValue = value; statsPending = false } }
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


/// Generation-bound adapter over the existing authenticated LAN transaction lane.
/// Does not open another socket, pair another device, or bypass the TLS pin.
@MainActor
final class NOWebRTCSignalingAdapter {
    private let device: NODeviceSession
    private let generation: UUID
    init(device: NODeviceSession, generation: UUID) {
        self.device = device; self.generation = generation
    }
    func capabilities() async throws -> NOLiveCapabilitiesV1 {
        try await device.liveCapabilities(generation: generation)
    }
    func makeRequest(_ op: String, sessionId: String? = nil, fields: [String: Any] = [:]) throws -> Data {
        var object = fields
        object["op"] = op; object["version"] = 1
        if let sessionId { object["sessionId"] = sessionId }
        let data = try JSONSerialization.data(withJSONObject: object)
        guard data.count <= 16384 else { throw NOWebRTCSession.Failure.invalidReply }
        return data
    }
    func send(_ data: Data) async throws -> Data {
        try await device.liveSignal(generation: generation, payload: data)
    }
}

/// Native SDK counters are value-only. Missing reports are not fabricated.
nonisolated struct NOWebRTCStats: Sendable {
    var packetsReceived: Int?
    var framesDecoded: Int?
    var bytesReceived: Int?
    var packetsLost: Int?
    var framesDropped: Int?
    var nackCount: Int?
    var pliCount: Int?
    var jitterMs: Double?
    var decoderImplementation: String?
    var powerEfficientDecoder: Bool?
    var dtlsState: String?
    var summary: String {
        func number(_ value: Int?) -> String { value.map(String.init) ?? "—" }
        return "RTP packets: \(number(packetsReceived)) · SDK decoded: \(number(framesDecoded)) · DTLS: \(dtlsState ?? "—")\nLost: \(number(packetsLost)) · Dropped: \(number(framesDropped)) · NACK/PLI: \(number(nackCount))/\(number(pliCount)) · Jitter ms: \(jitterMs.map { String(format: "%.1f", $0) } ?? "—")\nDecoder: \(decoderImplementation ?? "unreported") · Power efficient: \(powerEfficientDecoder.map { String($0) } ?? "unreported")"
    }
    static func read(_ report: RTCStatisticsReport) -> Self {
        var result = Self()
        // One recvonly video track. The SDK may include auxiliary streams.
        // Prefer the video inbound report with the highest decoded frame count.
        let inbound = report.statistics.values.filter {
            $0.type == "inbound-rtp" &&
            ($0.values["kind"] as? String ?? $0.values["mediaType"] as? String) == "video"
        }.max {
            (($0.values["framesDecoded"] as? NSNumber)?.intValue ?? -1) <
            (($1.values["framesDecoded"] as? NSNumber)?.intValue ?? -1)
        }
        if let entry = inbound {
            func number(_ key: String) -> Int? {
                guard let n = entry.values[key] as? NSNumber else { return nil }
                let value = n.intValue
                return value >= 0 ? value : nil
            }
            result.packetsReceived = number("packetsReceived")
            result.framesDecoded = number("framesDecoded")
            result.bytesReceived = number("bytesReceived")
            result.packetsLost = number("packetsLost")
            result.framesDropped = number("framesDropped")
            result.nackCount = number("nackCount")
            result.pliCount = number("pliCount")
            if let j = (entry.values["jitter"] as? NSNumber)?.doubleValue, j.isFinite, j >= 0 {
                result.jitterMs = j * 1000
            }
            if let decoder = entry.values["decoderImplementation"] as? String,
               decoder.utf8.count <= 64,
               decoder.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || " ._-()".unicodeScalars.contains($0)) }) {
                result.decoderImplementation = decoder
            }
            result.powerEfficientDecoder = (entry.values["powerEfficientDecoder"] as? NSNumber)?.boolValue
        }
        for entry in report.statistics.values where entry.type == "transport" {
            if let state = entry.values["dtlsState"] as? String,
               ["new","connecting","connected","closed","failed"].contains(state) {
                result.dtlsState = state
            }
        }
        return result
    }
}

/// Owns exactly one foreground session task and all UI callbacks on MainActor.
/// The device page can use this without the hardware DEBUG controller.
@MainActor
final class NOWebRTCManager {
    enum State: Equatable { case idle, connecting, playing, stopping, failed(String) }
    let session = NOWebRTCSession()
    private(set) var state: State = .idle
    private(set) var lastFailureRecoverable = false
    private(set) var lastFailureUnsupported = false
    private var evidence: NOWebRTCPlaybackEvidence?
    func evidenceReport() -> String? {
        guard let evidence, let bytes = try? JSONEncoder().encode(evidence) else { return nil }
        return String(data: bytes, encoding: .utf8)
    }
    private var task: Task<Void, Never>?
    private var observer: Task<Void, Never>?
    var isRunning: Bool { task != nil }
    deinit {
        task?.cancel()
        observer?.cancel()
    }
    func start(device: NODeviceSession, generation: UUID,
               source: NOWebRTCSession.Source = .aquarium,
               encoder: NOWebRTCSession.Encoder = .auto,
               profile: NOWebRTCSession.CaptureProfile = .low,
               onUpdate: @escaping @MainActor (State, String) -> Void) {
        guard task == nil else { return }
        let session = self.session
        state = .connecting
        lastFailureRecoverable = false
        lastFailureUnsupported = false
        evidence = NOWebRTCPlaybackEvidence(source: source.rawValue, requestedEncoder: encoder.rawValue,
                                          profile: profile.rawValue,
                                          appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
                                          appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown")
        session.view.alpha = 0.3
        onUpdate(state, "Connecting")
        observer = Task { @MainActor [weak self, session] in
            // Avoid presenting the preceding session's last frame before run resets counters.
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            while !Task.isCancelled {
                if let self {
                    if self.state != .stopping {
                        self.state = session.frameIsStale ? .connecting : .playing
                    }
                    session.view.alpha = session.frameIsStale ? 0.3 : 1
                    self.evidence?.observe(frames: session.decodedFrames, age: session.frameAgeSeconds,
                                           nativeFrames: session.nativeStats.framesDecoded, encoder: session.activeEncoder)
                    onUpdate(self.state, session.diagnosticText)
                } else { return }
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
        }
        task = Task { @MainActor [weak self, session] in
            var final: State = .idle
            var message = "Stopped"
            do {
                try await session.run(device: device, generation: generation, source: source, encoder: encoder, profile: profile)
            } catch {
                if !Task.isCancelled {
                    message = session.errorText(error)
                    self?.lastFailureRecoverable = NOWebRTCRecoveryPolicy.isTransient(error)
                    self?.lastFailureUnsupported = NOWebRTCRecoveryPolicy.isUnsupported(error)
                    final = .failed(message)
                }
            }
            self?.observer?.cancel()
            self?.observer = nil
            self?.task = nil
            self?.state = final
            self?.evidence?.finished = true
            self?.evidence?.failed = final != .idle
            session.view.alpha = 0.3
            onUpdate(final, message + "\n" + session.diagnosticText)
        }
    }
    func stop() {
        guard task != nil else { return }
        state = .stopping
        task?.cancel()
        observer?.cancel()
        session.view.alpha = 0.3
    }
    func reduceCaptureLoad() { session.reduceCaptureLoad() }
}

// Source compatibility for existing diagnostic callers.
typealias NOLiveTestPeer = NOWebRTCSession


/// The reference is immutable and retained by CoreVideo until the consumer
/// releases it. Never mutate the decoder-owned buffer. Only one latest slot.
nonisolated struct NOWebRTCPhotoFrame: @unchecked Sendable {
    let buffer: CVPixelBuffer
    let rotation: Int
    let sequence: Int
    let arrival: TimeInterval
    func image() -> CIImage {
        let source = CIImage(cvPixelBuffer: buffer)
        switch rotation {
        case 90: return source.oriented(forExifOrientation: 6)
        case 180: return source.oriented(forExifOrientation: 3)
        case 270: return source.oriented(forExifOrientation: 8)
        default: return source
        }
    }
}

nonisolated struct NOWebRTCMediaBudget: Decodable, Sendable {
    let tier: Int?
    let reason: String?
    let hostCpuPercent: Double?
    let fps: Double?
    let baselineFps: Double?
    let drawCpuMs: Double?
    let memoryAvailableKiB: Double?
    let temperatureTenths: Double?
    let healthStale: Bool?
}


/// The V1 server accepts only a new offer/session, not renegotiation in place.
/// Recovery intentionally allocates a new authenticated session and never replays
/// an old SDP/ICE sequence. Security, profile and resource failures are terminal.
nonisolated enum NOWebRTCRecoveryPolicy {
    static let maxAttempts = 3
    static let delays: [Int] = [1, 2, 4]
    static func isUnsupported(_ error: Error) -> Bool {
        if let http = error as? NOLiveHTTPError { return [404,405,501].contains(http.status) }
        if let failure = error as? NOWebRTCSession.Failure { return failure == .unavailable }
        if let failure = error as? NOTransactionV1.Failure { return failure == .unsupported }
        return false
    }
    static func isTransient(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        if let url = error as? URLError {
            return [.timedOut, .networkConnectionLost, .notConnectedToInternet,
                    .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed].contains(url.code)
        }
        if let http = error as? NOLiveHTTPError {
            // Never automatically retry a rejected authorization or unknown HTTP error.
            guard http.status != 401, http.status != 403 else { return false }
            return ["live_ended_live_media_reset", "live_ended_live_transport_timeout",
                    "live_ended_live_answer_timeout", "live_ended_live_capture_frame_timeout",
                    "live_ended_live_rtp_output_timeout", "live_encoder_busy",
                    "live_shared_starting", "live_shared_busy"].contains(http.code ?? "")

        }
        if let failure = error as? NOWebRTCSession.Failure {
            return [.routeLost, .negotiation, .firstFrameTimeout, .frameFrozen, .busy].contains(failure)
        }
        if let failure = error as? NOTransactionV1.Failure { return failure == .disconnected || failure == .timedOut }
        return false
    }
}


/// Local value-only evidence for one uninterrupted manager run. Does not prove
/// photons on the display, hardware decode, or a scientific ecology result.
nonisolated struct NOWebRTCPlaybackEvidence: Codable, Sendable {
    let source: String
    let requestedEncoder: String
    let profile: String
    let appVersion: String
    let appBuild: String
    var startedAt: Double = Date.now.timeIntervalSince1970
    var startedUptime: Double = ProcessInfo.processInfo.systemUptime
    var firstFrameSeconds: Double?
    var elapsedSeconds: Double = 0
    var observedPlayingSeconds: Double = 0
    var observations = 0
    var staleObservations = 0
    var counterResets = 0
    var rendererFrames = 0
    var sdkDecodedFrames: Int?
    var encoder: String?
    var maxFrameAgeSeconds: Double = 0
    var maxObservationGapSeconds: Double = 0
    var finished = false
    var failed = false
    private var lastObservation: Double?
    init(source: String, requestedEncoder: String, profile: String, appVersion: String, appBuild: String) {
        self.source = source; self.requestedEncoder = requestedEncoder; self.profile = profile
        self.appVersion = appVersion; self.appBuild = appBuild
    }
    mutating func observe(frames: Int, age: Double, nativeFrames: Int?, encoder: String?,
                          now: Double = ProcessInfo.processInfo.systemUptime) {
        guard now.isFinite, now >= startedUptime, age.isFinite, age >= 0 else { return }
        if let lastObservation, now-lastObservation < 0.9 { return }
        elapsedSeconds = now-startedUptime
        if frames < rendererFrames { counterResets += 1 }
        if frames > 0 && firstFrameSeconds == nil { firstFrameSeconds = elapsedSeconds }
        if let first = firstFrameSeconds {
            observedPlayingSeconds = max(0, elapsedSeconds-first)
            if frames == 0 || age > 3 { staleObservations += 1 }
            maxFrameAgeSeconds = max(maxFrameAgeSeconds,age)
            if let lastObservation { maxObservationGapSeconds = max(maxObservationGapSeconds,now-lastObservation) }
        }
        observations += 1
        rendererFrames = frames
        sdkDecodedFrames = nativeFrames
        self.encoder = encoder
        lastObservation = now
    }
}
