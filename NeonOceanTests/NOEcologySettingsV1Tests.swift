import Foundation
import XCTest
@testable import NeonOcean_iOS

final class NOEcologySettingsV1Tests: XCTestCase {
    func testWireAndReadBack() throws {
        let value = try NOEcologySettingsV1.decode(Data([1,2,0,2,1,0,0,0,1,1,3,0,2,0,3,0,4,0,5,0]))
        XCTAssertEqual(value.revision,1)
        XCTAssertEqual(value.births,4)
        XCTAssertEqual(value.clashes,5)
        XCTAssertTrue(value.confirmedApplied)
        XCTAssertEqual(try NOEcologySettingsV1.encode(value.requested,revision:0),Data([1,1,2,0,2,0,0,0,0]))
        XCTAssertEqual(NOEcologySettingsV1.readBack(value,settings:value.requested,baseRevision:0),.applied(value))
        XCTAssertEqual(NOEcologySettingsV1.readBack(value,settings:value.requested,baseRevision:1),.uncertain(value))
        XCTAssertEqual(NOEcologySettingsV1.readBack(value,settings:.init(activity:0,breeding:0,competition:0),baseRevision:0),.conflict(value))
        XCTAssertFalse(NOBindingV1.effective([.ecology],role:.member).contains(.ecology))
        XCTAssertThrowsError(try NOEcologySettingsV1.decode(Data(repeating:0,count:20)))
        XCTAssertThrowsError(try NOEcologySettingsV1.encode(value.requested,revision:UInt32.max))
    }
    func testStaleStatusAndContract() throws {
        let value = try NOEcologySettingsV1.decode(Data([1,1,1,1,0,0,0,0,0,255,0,0,0,0,0,0,0,0,0,0]))
        XCTAssertNil(value.mode)
        XCTAssertFalse(value.confirmedApplied)
        XCTAssertFalse(NODeviceContract.requirements(for:[.feeding,.ecology]).contains { $0.service == NOEcologySettingsV1.service })
        XCTAssertEqual(NODeviceContract.requirements(for:[.feeding,.binding,.ecology]).filter { $0.service == NOEcologySettingsV1.service }.count,2)
    }
}

extension NOEcologySettingsV1Tests {
    func testIndependentLifeModeWire() throws {
        let initial = try NOLifeModeV1.decode(Data([1,255,0,0,0,0,0,1,1]))
        XCTAssertEqual(initial.requested.mode,255)
        XCTAssertEqual(initial.actual,1)
        let desired = NOLifeModeV1.Settings(mode:2)
        XCTAssertEqual(try NOLifeModeV1.encode(desired,revision:0),Data([1,1,2,0,0,0,0]))
        let pending = try NOLifeModeV1.decode(Data([1,2,1,0,0,0,0,1,1]))
        XCTAssertEqual(NOLifeModeV1.readBack(pending,settings:desired,baseRevision:0),.persisted(pending))
        let applied = try NOLifeModeV1.decode(Data([1,2,1,0,0,0,1,2,1]))
        XCTAssertEqual(NOLifeModeV1.readBack(applied,settings:desired,baseRevision:0),.applied(applied))
        XCTAssertThrowsError(try NOLifeModeV1.encode(.init(mode:255),revision:0))
    }
}

extension NOEcologySettingsV1Tests {
    func testBalancePolicyWire() throws {
        let settings = NOBalancePolicyV1.Settings(flags:14)
        XCTAssertEqual(try NOBalancePolicyV1.encode(settings,revision:0),Data([1,1,14,0,0,0,0]))
        let status = try NOBalancePolicyV1.decode(Data([1,14,1,0,0,0,1,14,1]))
        XCTAssertEqual(NOBalancePolicyV1.readBack(status,settings:settings,baseRevision:0),.applied(status))
        XCTAssertThrowsError(try NOBalancePolicyV1.encode(.init(flags:17),revision:0))
        XCTAssertEqual(try NOBalancePolicyV1.encode(.init(flags:20),revision:1),Data([1,1,20,1,0,0,0]))
        XCTAssertEqual(try NOBalancePolicyV1.decode(Data([1,20,2,0,0,0,1,20,1])).requested.flags,20)
    }
}

extension NOEcologySettingsV1Tests {
    func testLifetimeWire() throws {
        let settings = NOLifetimeV1.Settings(scale:365)
        XCTAssertEqual(try NOLifetimeV1.encode(settings,revision:0),Data([1,1,109,1,0,0,0,0]))
        let status = try NOLifetimeV1.decode(Data([1,109,1,1,0,0,0,1,109,1,1]))
        XCTAssertEqual(NOLifetimeV1.readBack(status,settings:settings,baseRevision:0),.applied(status))
        XCTAssertThrowsError(try NOLifetimeV1.encode(.init(scale:366),revision:0))
        XCTAssertThrowsError(try NOLifetimeV1.encode(.init(scale:0),revision:0))
        XCTAssertThrowsError(try NOLifetimeV1.decode(Data([1,109,1,1,0,0,0,1,0,0,0])))
    }
}
