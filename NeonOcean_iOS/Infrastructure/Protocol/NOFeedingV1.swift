import Foundation

/// Compact wire format from services/feeding.py at the pinned Raspberry revision.
nonisolated enum NOFeedingV1 {
    static let maxTotal = 4096
    static let maxDelta = 32
    enum Food: UInt8, CaseIterable, Sendable {
        case flake = 0, meat, krill, shrimp, plankton
        var key: String {
            switch self {
            case .flake: "feeding.food.flake"
            case .meat: "feeding.food.meat"
            case .krill: "feeding.food.krill"
            case .shrimp: "feeding.food.shrimp"
            case .plankton: "feeding.food.plankton"
            }
        }
    }
    enum Opcode: UInt8, Sendable { case begin = 1, stream = 2, end = 3, ack = 128 }
    enum Status: UInt8, Sendable { case ok = 0, invalid, busy, expired, order, engine, limited }
    enum Failure: Error, Equatable, Sendable {
        case malformed, range, unexpected, counter, timeout, motion, interrupted, rejected(Status)
    }
    struct Telemetry: Equatable, Sendable {
        var x: Int = 500
        var tilt: Int = 0
        var shake: Int = 0
    }
    struct Ack: Equatable, Sendable {
        let session: UInt32
        let status: Status
        let sequence: UInt16
        let observed: Int
        let accepted: Int
    }
    static func begin(session: UInt32, food: Food, worldEpoch:Int?=nil) throws -> Data {
        guard session != 0 else { throw Failure.range }
        var b: [UInt8] = [1, Opcode.begin.rawValue]
        NOTransactionV1.append32(session, to: &b)
        b.append(food.rawValue)
        if let worldEpoch {
            guard (0..<2147483647).contains(worldEpoch) else { throw Failure.range }
            NOTransactionV1.append32(UInt32(worldEpoch),to:&b)
        }
        return Data(b)
    }
    static func frame(_ op: Opcode, session: UInt32, sequence: UInt16, total: Int, telemetry: Telemetry) throws -> Data {
        guard op == .stream || op == .end, session != 0, sequence != 0,
              (0...maxTotal).contains(total), (0...1000).contains(telemetry.x),
              (0...180).contains(telemetry.tilt), (0...100).contains(telemetry.shake) else { throw Failure.range }
        var b: [UInt8] = [1, op.rawValue]
        NOTransactionV1.append32(session, to: &b)
        NOTransactionV1.append16(Int(sequence), to: &b)
        NOTransactionV1.append16(total, to: &b)
        NOTransactionV1.append16(telemetry.x, to: &b)
        b.append(UInt8(telemetry.tilt)); b.append(UInt8(telemetry.shake))
        return Data(b)
    }
    static func decode(_ raw: Data) throws -> Ack {
        let b = Array(raw)
        guard b.count == 13, b[0] == 1, b[1] == Opcode.ack.rawValue,
              let status = Status(rawValue: b[6]) else { throw Failure.malformed }
        let observed = NOTransactionV1.read16(b, 9), accepted = NOTransactionV1.read16(b, 11)
        guard observed <= maxTotal, accepted <= observed else { throw Failure.counter }
        return .init(session: NOTransactionV1.read32(b, 2), status: status,
                     sequence: UInt16(NOTransactionV1.read16(b, 7)), observed: observed, accepted: accepted)
    }
    /// Exact ACK receipt, not a GATT write confirmation. Reject impossible creation deltas.
    static func validate(_ ack: Ack, session: UInt32, sequence: UInt16, total: Int, previousObserved: Int, previousAccepted: Int) throws {
        guard ack.session == session, ack.sequence == sequence else { throw Failure.unexpected }
        guard ack.status == .ok || ack.status == .limited else { throw Failure.rejected(ack.status) }
        let delta = total - previousObserved, created = ack.accepted - previousAccepted
        guard (0...maxDelta).contains(delta), ack.observed == total,
              created >= 0, created <= delta,
              (ack.status == .ok ? created == delta : created < delta) else { throw Failure.counter }
    }
}

/// Local physical exits are never credited from motion alone. Pending exits are bounded
/// by the finite charge in the scene, drained in batches relative to observed (not accepted).
nonisolated struct NOFeedingLedger: Sendable {
    static let charge = 80
    private(set) var exited = 0
    private(set) var observed = 0
    private(set) var accepted = 0
    private(set) var sequence: UInt16 = 0
    private var positions: [Int] = []
    mutating func exit(x: Int) -> Bool {
        guard exited < Self.charge, (0...1000).contains(x) else { return false }
        exited += 1
        positions.append(x)
        return true
    }
    var pending: Int { exited - observed }
    var nextTotal: Int { observed + min(NOFeedingV1.maxDelta, pending) }
    func batchX(fallback: Int) -> Int {
        let batch = positions.prefix(NOFeedingV1.maxDelta)
        return batch.isEmpty ? fallback : batch.reduce(0,+) / batch.count
    }
    mutating func nextSequence() throws -> UInt16 {
        guard sequence < UInt16.max else { throw NOFeedingV1.Failure.range }
        sequence += 1
        return sequence
    }
    mutating func apply(_ ack: NOFeedingV1.Ack, session: UInt32, total: Int) throws {
        try NOFeedingV1.validate(ack, session: session, sequence: sequence, total: total, previousObserved: observed, previousAccepted: accepted)
        guard total <= exited, ack.observed - observed <= positions.count else { throw NOFeedingV1.Failure.counter }
        positions.removeFirst(ack.observed - observed)
        observed = ack.observed
        accepted = ack.accepted
    }
}

/// Intersect the actual swept center trajectory with the top aperture plane.
/// A side or bottom escape, backward crossing or non-finite position gets no credit.
nonisolated enum NOFeedingExitGate {
    static func normalizedX(fromX: Double, fromY: Double, toX: Double, toY: Double,
                            exitY: Double, left: Double, right: Double) -> Int? {
        guard [fromX,fromY,toX,toY,exitY,left,right].allSatisfy(\.isFinite),
              left < right, fromY < exitY, toY >= exitY else { return nil }
        let fraction = (exitY - fromY) / (toY - fromY)
        let crossing = fromX + (toX - fromX) * fraction
        guard crossing.isFinite, crossing >= left, crossing <= right else { return nil }
        return Int(((crossing - left) / (right - left) * 1000).rounded())
    }
}

nonisolated enum NOFeedingPhase: String, Sendable {
    case idle, starting, active, ending, completed, failed, uncertain
    var busy: Bool { self == .starting || self == .active || self == .ending }
}
nonisolated struct NOFeedingSnapshot: Sendable {
    var phase: NOFeedingPhase = .idle
    var food: NOFeedingV1.Food = .flake
    var exited = 0
    var observed = 0
    var accepted = 0
    var errorKey: String?
}


/// Hysteresis on connected RSSI, not an estimate of physical metres.
/// Three strong samples to enter; two weak samples to exit; stale samples fail closed.
nonisolated struct NOFeedingProximity: Sendable {
    private(set) var rssi: Int?
    private var samples: [Int] = []
    private var strong = 0
    private var weakCount = 0
    private var near = false
    private var last: ContinuousClock.Instant?
    mutating func ingest(_ value: Int?,now: ContinuousClock.Instant) {
        guard let value,(-127...0).contains(value) else { self = .init(); return }
        if let last {
            let age = last.duration(to:now)
            if age < .zero || age > .seconds(5) { self = .init() }
            else if age < .milliseconds(500) { return }
        }
        last = now; rssi = value
        samples.append(value)
        if samples.count > 5 { samples.removeFirst() }
        let sorted = samples.sorted()
        let median = sorted[sorted.count/2]
        strong = median >= -65 ? strong + 1 : 0
        weakCount = median <= -75 ? weakCount + 1 : 0
        if strong >= 3 { near = true; strong = 3 }
        if weakCount >= 2 { near = false; weakCount = 2 }
    }
    func isNear(now: ContinuousClock.Instant) -> Bool {
        guard let last, last.duration(to:now) >= .zero,last.duration(to:now) <= .seconds(5) else { return false }
        return near
    }
    func permits(lanOnly: Bool,hybrid: Bool,now: ContinuousClock.Instant) -> Bool {
        !lanOnly && (!hybrid || isNear(now:now))
    }
}
