import Foundation
import PToolsBluetooth

/// Single foreground run; one frame in flight. A bounded exact retry is permitted only
/// on ENGINE receipt. No blind replay or next-session replay of locally escaped particles.
@MainActor
final class NOFeedingRun {
    private let connection: PTBluetoothConnection
    private let transport: NOAckTransport
    private let sid = UInt32.random(in: 1...UInt32.max)
    private let food: NOFeedingV1.Food
    private let worldEpoch:Int?
    private let publish: @MainActor (NOFeedingSnapshot) -> Void
    private let clock = ContinuousClock()
    private let service = PTBluetoothUUID(rawValue: NOProtocolV1.feedingService)
    private let control = PTBluetoothUUID(rawValue: NOProtocolV1.feedingControl)
    private let stream = PTBluetoothUUID(rawValue: NOProtocolV1.feedingStream)
    private let status = PTBluetoothUUID(rawValue: NOProtocolV1.feedingStatus)
    private var ledger = NOFeedingLedger()
    private var state: NOFeedingPhase = .starting
    private var stopRequested = false
    private var motionExpired = false
    private var telemetry: NOFeedingV1.Telemetry
    private var lastMotion: ContinuousClock.Instant
    private var latestAck: NOFeedingV1.Ack?
    private var notificationError: Error?
    private var began = false
    private var beginSent = false
    private var lastFrameStart: ContinuousClock.Instant?

    init(connection: PTBluetoothConnection, transport: NOAckTransport, food: NOFeedingV1.Food,
         telemetry: NOFeedingV1.Telemetry,worldEpoch:Int?=nil, publish: @escaping @MainActor (NOFeedingSnapshot) -> Void) {
        self.connection = connection; self.transport = transport; self.food = food
        self.telemetry = telemetry; self.publish = publish; self.worldEpoch=worldEpoch
        lastMotion = ContinuousClock().now
    }

    func updateMotion(_ value: NOFeedingV1.Telemetry) {
        guard !stopRequested else { return }
        telemetry = value
        lastMotion = clock.now
    }

    func particleExited(x: Int) -> Bool {
        guard state == .active, !stopRequested, ledger.exit(x: x) else { return false }
        emit()
        if ledger.exited == NOFeedingLedger.charge { stop() }
        return true
    }

    func stop() {
        guard state.busy else { return }
        stopRequested = true
        state = .ending
        emit()
    }

    private func emit(_ key: String? = nil) {
        publish(.init(phase: state, food: food, exited: ledger.exited, observed: ledger.observed,
                      accepted: ledger.accepted, errorKey: key))
    }

    func run() async {
        var subscription: PTBluetoothSubscription?
        var reader: Task<Void, Never>?
        do {
            if transport == .notification {
                let sub = try await connection.subscribe(service: service, characteristic: status, timeout: 3)
                subscription = sub
                reader = Task { @MainActor [weak self] in
                    do {
                        for try await raw in sub.values {
                            guard !Task.isCancelled, let self else { return }
                            let ack = try NOFeedingV1.decode(raw)
                            if ack.session == self.sid { self.latestAck = ack }
                        }
                        if !Task.isCancelled { self?.notificationError = NOFeedingV1.Failure.interrupted }
                    } catch { self?.notificationError = error }
                }
            }
            try Task.checkCancellation()
            // User left before BEGIN: no session and no particles sent.
            if stopRequested {
                state = .completed
            } else {
                guard lastMotion.duration(to: clock.now) <= .milliseconds(300) else { throw NOFeedingV1.Failure.motion }
                let frame = try NOFeedingV1.begin(session:sid,food:food,worldEpoch:worldEpoch)
                beginSent = true
                let started = clock.now
                lastFrameStart = started
                try await connection.write(frame, service: service, characteristic: control, withResponse: true, timeout: 0.35)
                let ack = try await receipt(sequence: 0, total: 0, deadline: started.advanced(by: .milliseconds(350)))
                // A definitive rejected BEGIN with zero counters has not created food.
                if ack.status != .ok {
                    if (ack.status == .busy || ack.status == .invalid || ack.status == .expired),
                       ack.sequence == 0, ack.observed == 0, ack.accepted == 0 { beginSent = false }
                    throw NOFeedingV1.Failure.rejected(ack.status)
                }
                try NOFeedingV1.validate(ack, session: sid, sequence: 0, total: 0, previousObserved: 0, previousAccepted: 0)
                began = true
                if !stopRequested { state = .active; emit() }
                let sessionDeadline = started.advanced(by: .seconds(120))
                while true {
                    try Task.checkCancellation()
                    if !stopRequested && lastMotion.duration(to: clock.now) > .milliseconds(300) {
                        motionExpired = true
                        stop()
                    }
                    if clock.now >= sessionDeadline { stop() }
                    if stopRequested && ledger.pending <= NOFeedingV1.maxDelta {
                        try await send(.end)
                        state = .completed
                        break
                    }
                    let next = (lastFrameStart ?? clock.now).advanced(by: .milliseconds(100))
                    if clock.now < next { try await clock.sleep(until: next) }
                    // Stop may be requested during the cadence sleep.
                    if stopRequested && ledger.pending <= NOFeedingV1.maxDelta { continue }
                    try await send(.stream)
                    emit()
                }
            }
            // Preserve a definitive END receipt even if subsequent unsubscribe disconnects.
            emit(motionExpired ? "feeding.error.motionEnded" : nil)
            await subscription?.cancel()
            reader?.cancel()
        } catch {
            // If BEGIN or any subsequent write may have reached Pi, do not claim zero or END.
            // Closing the connection terminates the server session; already created food remains.
            state = beginSent || began ? .uncertain : .failed
            if state == .uncertain { emit("feeding.error.uncertain"); await connection.disconnect() }
            else if subscription == nil && transport == .notification { await connection.disconnect() }
            await subscription?.cancel()
            reader?.cancel()
            let key: String
            if let failure = error as? NOFeedingV1.Failure, failure == .rejected(.busy) { key = "feeding.error.busy" }
            else if state == .uncertain { key = "feeding.error.uncertain" }
            else { key = "feeding.error.start" }
            emit(key)
        }
    }

    private func send(_ op: NOFeedingV1.Opcode) async throws {
        try Task.checkCancellation()
        // Leave margin before the server's 500ms watchdog; do not send after a local stall.
        if let lastFrameStart, lastFrameStart.duration(to: clock.now) >= .milliseconds(400) {
            throw NOFeedingV1.Failure.timeout
        }
        let sequence = try ledger.nextSequence()
        let total = ledger.nextTotal
        var input = telemetry
        input.x = ledger.batchX(fallback: telemetry.x)
        let bytes = try NOFeedingV1.frame(op, session: sid, sequence: sequence, total: total, telemetry: input)
        let started = clock.now
        let previous = lastFrameStart ?? started
        lastFrameStart = started
        let deadline = min(started.advanced(by: .milliseconds(350)), previous.advanced(by: .milliseconds(450)))
        let char = op == .end ? control : stream
        latestAck = nil
        try await connection.write(bytes, service: service, characteristic: char, withResponse: op == .end, timeout: 0.25)
        var ack = try await receipt(sequence: sequence, total: total, deadline: deadline)
        if ack.status == .engine {
            guard ack.sequence < sequence, ack.observed == ledger.observed, ack.accepted == ledger.accepted,
                  clock.now < deadline else { throw NOFeedingV1.Failure.rejected(.engine) }
            // Retry only identical bytes, same session/sequence/cumulative count.
            latestAck = nil
            try await connection.write(bytes, service: service, characteristic: char, withResponse: op == .end, timeout: 0.15)
            ack = try await receipt(sequence: sequence, total: total, deadline: deadline, ignoringEngine: true)
        }
        try ledger.apply(ack, session: sid, total: total)
    }

    private func receipt(sequence: UInt16, total: Int, deadline: ContinuousClock.Instant,
                         ignoringEngine: Bool = false) async throws -> NOFeedingV1.Ack {
        while clock.now < deadline {
            try Task.checkCancellation()
            if let notificationError { throw notificationError }
            let ack: NOFeedingV1.Ack?
            if transport == .readStatus {
                ack = try NOFeedingV1.decode(await connection.read(service: service, characteristic: status, timeout: 0.2))
            } else {
                ack = latestAck
                latestAck = nil
            }
            guard clock.now < deadline else { throw NOFeedingV1.Failure.timeout }
            if let ack, ack.session == sid {
                guard ack.sequence <= sequence else { throw NOFeedingV1.Failure.unexpected }
                if ack.status == .engine {
                    if !ignoringEngine { return ack }
                } else if ack.status != .ok && ack.status != .limited {
                    return ack
                } else if ack.sequence == sequence {
                    guard ack.observed == total else { throw NOFeedingV1.Failure.counter }
                    return ack
                }
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw NOFeedingV1.Failure.timeout
    }
}
