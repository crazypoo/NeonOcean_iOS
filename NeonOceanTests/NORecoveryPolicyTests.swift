import Foundation
import XCTest
@testable import NeonOcean_iOS

nonisolated final class NORecoveryPolicyTests: XCTestCase {
    func testForegroundSessionRecoveryRequiresMatchingIdentity() {
        let device=UUID(),other=UUID()
        XCTAssertTrue(NORecoveryPolicy.mayReconnectForeground(active:true,automatic:false,resuming:device,remembered:device))
        XCTAssertFalse(NORecoveryPolicy.mayReconnectForeground(active:false,automatic:true,resuming:device,remembered:device))
        XCTAssertFalse(NORecoveryPolicy.mayReconnectForeground(active:true,automatic:false,resuming:device,remembered:other))
        XCTAssertFalse(NORecoveryPolicy.mayReconnectForeground(active:true,automatic:false,resuming:nil,remembered:device))
        XCTAssertFalse(NORecoveryPolicy.mayReconnectForeground(active:true,automatic:true,resuming:device,remembered:nil))
        XCTAssertTrue(NORecoveryPolicy.mayReconnectForeground(active:true,automatic:true,resuming:nil,remembered:device))
    }
    func testNormalRetriesBounded() {
        XCTAssertEqual((1...3).compactMap { NORecoveryPolicy.delay(attempt:$0,updating:false) },[2,5,10])
        XCTAssertNil(NORecoveryPolicy.delay(attempt:4,updating:false))
        XCTAssertNil(NORecoveryPolicy.delay(attempt:0,updating:true))
    }
    func testSoftwareBackoffCap() {
        XCTAssertEqual((1...8).compactMap { NORecoveryPolicy.delay(attempt:$0,updating:true) },[2,5,10,15,20,30,30,30])
        XCTAssertEqual(NORecoveryPolicy.delay(attempt:Int.max,updating:true),30)
    }
    func testStableIdentityRequired() {
        let id = UUID()
        XCTAssertTrue(NORecoveryPolicy.sameDevice(expected:id,actual:id))
        XCTAssertFalse(NORecoveryPolicy.sameDevice(expected:id,actual:UUID()))
        XCTAssertFalse(NORecoveryPolicy.sameDevice(expected:nil,actual:nil))
    }
    func testRecoveryDeadlineAndConsent() {
        let id = UUID(),now = Date(timeIntervalSince1970:100),deadline = Date(timeIntervalSince1970:400)
        XCTAssertTrue(NORecoveryPolicy.mayRecover(expected:id,remembered:id,now:now,deadline:deadline,enabled:true))
        XCTAssertFalse(NORecoveryPolicy.mayRecover(expected:id,remembered:id,now:deadline,deadline:deadline,enabled:true))
        XCTAssertFalse(NORecoveryPolicy.mayRecover(expected:id,remembered:id,now:now,deadline:deadline,enabled:false))
        XCTAssertFalse(NORecoveryPolicy.mayRecover(expected:id,remembered:UUID(),now:now,deadline:deadline,enabled:true))
    }
    func testProgressSampling() {
        XCTAssertFalse(NORecoveryPolicy.publishProgress(previousPhase:1,phase:1,offset:20,size:100,elapsed:0.02))
        XCTAssertTrue(NORecoveryPolicy.publishProgress(previousPhase:1,phase:1,offset:30,size:100,elapsed:0.1))
        XCTAssertTrue(NORecoveryPolicy.publishProgress(previousPhase:1,phase:1,offset:100,size:100,elapsed:0))
        XCTAssertTrue(NORecoveryPolicy.publishProgress(previousPhase:1,phase:2,offset:90,size:100,elapsed:0))
        XCTAssertTrue(NORecoveryPolicy.publishProgress(previousPhase:nil,phase:1,offset:0,size:100,elapsed:0))
    }
}
