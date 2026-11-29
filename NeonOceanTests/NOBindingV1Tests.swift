import Foundation
import XCTest
@testable import NeonOcean_iOS

nonisolated final class NOBindingV1Tests: XCTestCase {
    func testPublicInfoNetworkOrder() throws {
        let bytes: [UInt8] = [1,1,2,4,0x12,0x34,0x56,0x78,0x12,0x34,0x56,0x78,0x9a,0xbc,0xde,0xf0,0x12,0x34,0x56,0x78]
        let info = try NOBindingV1.decodeInfo(Data(bytes))
        XCTAssertEqual(info.deviceID.uuidString, "12345678-1234-5678-9ABC-DEF012345678")
        XCTAssertTrue(info.windowOpen)
        XCTAssertEqual(info.phoneCount, 2)
        XCTAssertEqual(info.maxPhones, 4)
    }
    func testAuthorizationAndSlots() throws {
        let owner = try NOBindingV1.decodeAuthorization(Data([1,0,1,2,3,0]))
        XCTAssertEqual(owner.role, .owner)
        let member = try NOBindingV1.decodeAuthorization(Data([1,0,3,1,3,0]))
        XCTAssertEqual(member.slot, 3)
        XCTAssertEqual(member.role, .member)
        XCTAssertEqual(try NOBindingV1.decodeAuthorization(Data([1,0,0,0,1,1])).role, .none)
        XCTAssertEqual(try NOBindingV1.decodeMembers(Data([1,2,0,1,1])).map(\.role), [.owner,.none,.member,.member])
    }
    func testMalformedBindingRejected() {
        XCTAssertThrowsError(try NOBindingV1.decodeInfo(Data(repeating: 0, count: 20)))
        XCTAssertThrowsError(try NOBindingV1.decodeAuthorization(Data([1,0,0,2,1,1])))
        XCTAssertThrowsError(try NOBindingV1.decodeAuthorization(Data([1,0,1,1,0,0])))
        XCTAssertThrowsError(try NOBindingV1.decodeMembers(Data([1,2,2,0,0])))
        XCTAssertThrowsError(try NOBindingV1.decodeMembers(Data([1,0,1,0,0])))
    }
    func testCommandsAndRoleCapabilities() throws {
        XCTAssertEqual(NOBindingV1.claim, Data([1,1]))
        XCTAssertEqual(NOBindingV1.open, Data([1,2]))
        XCTAssertEqual(try NOBindingV1.remove(slot: 4), Data([1,3,4]))
        XCTAssertThrowsError(try NOBindingV1.remove(slot: 0))
        let all = try NOProtocolV1.decodeInfo(Data([1,127]))
        XCTAssertEqual(NOBindingV1.effective(all, role: .owner), all)
        XCTAssertEqual(NOBindingV1.effective(all, role: .member), [.feeding,.device,.binding])
        XCTAssertEqual(NOBindingV1.effective(all, role: .none), [])
    }
    func testStatusReadOnlyContractAndLegacyNotify() throws {
        let requirements = NODeviceContract.requirements(for: [.feeding,.device,.binding])
        let values = requirements.map { NOCharacteristicDescription(service: $0.service, characteristic: $0.characteristic, properties: $0.properties) }
        try NODeviceContract.validate(capabilities: [.feeding,.device,.binding], characteristics: values, responseLength: 20, streamLength: 20)
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities: [.feeding,.device], characteristics: values, responseLength: 20, streamLength: 20))
    }
    func testLegacyRecordMigration() throws {
        let raw = Data(#"{"identifier":"12345678-1234-5678-9ABC-DEF012345678","name":"Legacy"}"#.utf8)
        let record = try JSONDecoder().decode(NORememberedDevice.self, from: raw)
        XCTAssertNil(record.stableID)
        var bound = record
        bound.stableID = UUID()
        XCTAssertEqual(try JSONDecoder().decode(NORememberedDevice.self, from: JSONEncoder().encode(bound)), bound)
    }
}


extension NOBindingV1Tests {
    func testFamilyPolicyWire() throws {
        XCTAssertEqual(try NOBindingV1.decodeFamily(Data([1,3,2,0,0])),[3,2,0,0])
        XCTAssertEqual(try NOBindingV1.setFamily(slot:2,feed:false),Data([1,4,2,0]))
        XCTAssertThrowsError(try NOBindingV1.decodeFamily(Data([1,4,0,0,0])))
        XCTAssertThrowsError(try NOBindingV1.setFamily(slot:0,feed:true))
    }
}
