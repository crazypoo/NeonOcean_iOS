import Foundation
import XCTest
@testable import NeonOcean_iOS

nonisolated final class NOFeedingV1Tests: XCTestCase {
    func testWorldScopedBegin() throws {
        let legacy=try NOFeedingV1.begin(session:1,food:.flake)
        let scoped=try NOFeedingV1.begin(session:1,food:.flake,worldEpoch:19)
        XCTAssertEqual(legacy.count,7)
        XCTAssertEqual(Array(scoped),Array(legacy)+[19,0,0,0])
        XCTAssertThrowsError(try NOFeedingV1.begin(session:1,food:.flake,worldEpoch:-1))
    }

    private let id: UInt32 = 0x12345678
    func testGoldenBeginStreamEnd() throws {
        XCTAssertEqual(try NOFeedingV1.begin(session: id, food: .flake), Data([1,1,0x78,0x56,0x34,0x12,0]))
        let input = NOFeedingV1.Telemetry(x: 500, tilt: 90, shake: 0)
        XCTAssertEqual(try NOFeedingV1.frame(.stream, session: id, sequence: 1, total: 5, telemetry: input),
                       Data([1,2,0x78,0x56,0x34,0x12,1,0,5,0,0xf4,1,90,0]))
        XCTAssertEqual(try NOFeedingV1.frame(.end, session: id, sequence: 2, total: 5, telemetry: input),
                       Data([1,3,0x78,0x56,0x34,0x12,2,0,5,0,0xf4,1,90,0]))
    }

    func testGoldenAck() throws {
        let ack = try NOFeedingV1.decode(Data([1,128,0x78,0x56,0x34,0x12,0,1,0,5,0,5,0]))
        try NOFeedingV1.validate(ack, session: id, sequence: 1, total: 5, previousObserved: 0, previousAccepted: 0)
        XCTAssertEqual(ack.accepted, 5)
    }

    func testInvalidFramesAndFields() throws {
        XCTAssertThrowsError(try NOFeedingV1.begin(session: 0, food: .flake))
        XCTAssertThrowsError(try NOFeedingV1.frame(.begin, session: id, sequence: 1, total: 0, telemetry: .init()))
        XCTAssertThrowsError(try NOFeedingV1.frame(.stream, session: id, sequence: 0, total: 0, telemetry: .init()))
        XCTAssertThrowsError(try NOFeedingV1.frame(.stream, session: id, sequence: 1, total: 4097, telemetry: .init()))
        XCTAssertThrowsError(try NOFeedingV1.frame(.stream, session: id, sequence: 1, total: 1, telemetry: .init(x: 1001)))
        XCTAssertThrowsError(try NOFeedingV1.decode(Data([1,128])))
        XCTAssertThrowsError(try NOFeedingV1.decode(Data([1,128,1,0,0,0,7,1,0,1,0,1,0])))
        XCTAssertThrowsError(try NOFeedingV1.decode(Data([1,128,1,0,0,0,0,1,0,1,0,2,0])))
    }

    func testLedgerFiniteChargeAndBatching() throws {
        var ledger = NOFeedingLedger()
        for _ in 0..<80 { XCTAssertTrue(ledger.exit(x: 250)) }
        XCTAssertFalse(ledger.exit(x: 250))
        XCTAssertEqual(ledger.nextTotal, 32)
        XCTAssertEqual(ledger.batchX(fallback: 500), 250)
        let seq = try ledger.nextSequence()
        try ledger.apply(.init(session: id, status: .limited, sequence: seq, observed: 32, accepted: 20), session: id, total: 32)
        XCTAssertEqual(ledger.pending, 48)
        XCTAssertEqual(ledger.nextTotal, 64) // relative to observed, never accepted
        XCTAssertEqual(ledger.accepted, 20)
        let seq2 = try ledger.nextSequence()
        try ledger.apply(.init(session: id, status: .ok, sequence: seq2, observed: 64, accepted: 52), session: id, total: 64)
        XCTAssertEqual(ledger.nextTotal, 80)
        let seq3 = try ledger.nextSequence()
        try ledger.apply(.init(session: id, status: .ok, sequence: seq3, observed: 80, accepted: 68), session: id, total: 80)
        XCTAssertEqual(ledger.pending, 0)
        XCTAssertEqual(ledger.observed - ledger.accepted, 12)
    }

    func testReceiptRejectsWrongSessionSequenceAndImpossibleDelta() throws {
        let good = NOFeedingV1.Ack(session: id, status: .ok, sequence: 1, observed: 5, accepted: 5)
        XCTAssertThrowsError(try NOFeedingV1.validate(good, session: 2, sequence: 1, total: 5, previousObserved: 0, previousAccepted: 0))
        XCTAssertThrowsError(try NOFeedingV1.validate(good, session: id, sequence: 2, total: 5, previousObserved: 0, previousAccepted: 0))
        XCTAssertThrowsError(try NOFeedingV1.validate(good, session: id, sequence: 1, total: 5, previousObserved: 4, previousAccepted: 0))
        XCTAssertThrowsError(try NOFeedingV1.validate(.init(session: id, status: .engine, sequence: 1, observed: 5, accepted: 5),
                                                    session: id, sequence: 1, total: 5, previousObserved: 0, previousAccepted: 0))
        XCTAssertThrowsError(try NOFeedingV1.validate(.init(session: id, status: .limited, sequence: 1, observed: 5, accepted: 5),
                                                    session: id, sequence: 1, total: 5, previousObserved: 0, previousAccepted: 0))
    }

    func testHeartbeatCannotCreateFoodAndLedgerDoesNotInventExits() throws {
        var ledger = NOFeedingLedger()
        let seq = try ledger.nextSequence()
        try ledger.apply(.init(session: id, status: .ok, sequence: seq, observed: 0, accepted: 0), session: id, total: 0)
        XCTAssertEqual(ledger.exited, 0)
        let seq2 = try ledger.nextSequence()
        XCTAssertThrowsError(try ledger.apply(.init(session: id, status: .ok, sequence: seq2, observed: 1, accepted: 1), session: id, total: 1))
        XCTAssertEqual(ledger.exited, 0)
        XCTAssertEqual(ledger.accepted, 0)
    }

    func testSweptApertureCrossing() {
        func crossing(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double) -> Int? {
            NOFeedingExitGate.normalizedX(fromX: ax, fromY: ay, toX: bx, toY: by, exitY: 282, left: 115, right: 205)
        }
        XCTAssertEqual(crossing(115, 270, 205, 294), 500)
        XCTAssertEqual(crossing(160, 270, 160, 282), 500)
        XCTAssertNil(crossing(50, 280, 160, 300)) // intersection outside aperture
        XCTAssertNil(crossing(160, 290, 160, 270))
        XCTAssertNil(crossing(160, 270, 160, 281))
        XCTAssertNil(crossing(.nan, 270, 160, 290))
    }
}


extension NOFeedingV1Tests {
    func testExpiredProximityRequiresThreeFreshSamples() {
        let now=ContinuousClock().now
        var policy=NOFeedingProximity()
        for n in 0..<3 { policy.ingest(-60,now:now.advanced(by:.seconds(n))) }
        XCTAssertTrue(policy.isNear(now:now.advanced(by:.seconds(2))))
        policy.ingest(-60,now:now.advanced(by:.seconds(9)))
        XCTAssertFalse(policy.isNear(now:now.advanced(by:.seconds(9))))
        policy.ingest(-60,now:now.advanced(by:.seconds(10)))
        XCTAssertFalse(policy.isNear(now:now.advanced(by:.seconds(10))))
        policy.ingest(-60,now:now.advanced(by:.seconds(11)))
        XCTAssertTrue(policy.isNear(now:now.advanced(by:.seconds(11))))
        XCTAssertFalse(policy.permits(lanOnly:true,hybrid:true,now:now.advanced(by:.seconds(11))))
    }
    func testHybridProximityPolicyAcrossModesAndStaleness() {
        let now = ContinuousClock().now
        var policy = NOFeedingProximity()
        XCTAssertTrue(policy.permits(lanOnly:false,hybrid:false,now:now))
        XCTAssertFalse(policy.permits(lanOnly:true,hybrid:true,now:now))
        XCTAssertFalse(policy.permits(lanOnly:false,hybrid:true,now:now))
        for _ in 0..<10 { policy.ingest(-60,now:now) }
        XCTAssertFalse(policy.isNear(now:now))
        policy.ingest(-61,now:now.advanced(by:.seconds(1)))
        policy.ingest(-62,now:now.advanced(by:.seconds(2)))
        XCTAssertTrue(policy.permits(lanOnly:false,hybrid:true,now:now.advanced(by:.seconds(2))))
        XCTAssertFalse(policy.permits(lanOnly:true,hybrid:true,now:now.advanced(by:.seconds(2))))
        XCTAssertFalse(policy.isNear(now:now.advanced(by:.seconds(8))))
        XCTAssertFalse(policy.isNear(now:now))
        for i in 3...8 { policy.ingest(-85,now:now.advanced(by:.seconds(i))) }
        XCTAssertFalse(policy.isNear(now:now.advanced(by:.seconds(8))))
        policy.ingest(nil,now:now.advanced(by:.seconds(9)))
        XCTAssertNil(policy.rssi)
        XCTAssertTrue(policy.permits(lanOnly:false,hybrid:false,now:now.advanced(by:.seconds(9))))
    }
}
