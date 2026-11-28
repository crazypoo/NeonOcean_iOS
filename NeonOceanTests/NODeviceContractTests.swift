import Foundation
import XCTest
@testable import NeonOcean_iOS

nonisolated final class NODeviceContractTests: XCTestCase {
    private let suffix = "-6b5a-4c99-a110-4e454f4e0001"

    private func description(_ service: String, _ characteristic: String, _ properties: UInt32) -> NOCharacteristicDescription {
        .init(service: service + suffix, characteristic: characteristic + suffix, properties: properties)
    }

    // Literal Raspberry V1 GATT contract fixtures; no simulated peripheral or transport.
    private var feeding: [NOCharacteristicDescription] {
        [description("8d7e0001", "8d7e0002", 0x08),
         description("8d7e0001", "8d7e0003", 0x04),
         description("8d7e0001", "8d7e0004", 0x12),
         description("8d7e0001", "8d7e0005", 0x02)]
    }

    func testMandatoryFeedingCharacteristicsAndInfo() throws {
        try NODeviceContract.validateInfo(feeding)
        try NODeviceContract.validate(capabilities: .feeding, characteristics: feeding, responseLength: 20, streamLength: 20)
    }

    func testMissingAndWrongCharacteristicRejected() {
        XCTAssertThrowsError(try NODeviceContract.validateInfo(Array(feeding.dropLast())))
        var wrong = feeding
        wrong[1] = description("8d7e0001", "8d7e0003", 0x08)
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities: .feeding, characteristics: wrong, responseLength: 20, streamLength: 20))
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities: .feeding, characteristics: feeding + [feeding[0]], responseLength: 20, streamLength: 20))
    }

    func testAdvertisedOptionalServicesRequired() throws {
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities: [.feeding, .ota], characteristics: feeding, responseLength: 20, streamLength: 20))
        let all = feeding + [
            description("8d7e0010", "8d7e0011", 8), description("8d7e0010", "8d7e0012", 8), description("8d7e0010", "8d7e0013", 18),
            description("8d7e0020", "8d7e0021", 8), description("8d7e0020", "8d7e0022", 8), description("8d7e0020", "8d7e0023", 18),
            description("8d7e0030", "8d7e0031", 8), description("8d7e0030", "8d7e0032", 8), description("8d7e0030", "8d7e0033", 18)
        ]
        try NODeviceContract.validate(capabilities: [.feeding, .ota, .scene, .device], characteristics: all, responseLength: 20, streamLength: 20)
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities: [.feeding, .ota], characteristics: all, responseLength: 19, streamLength: 20))
    }

    func testNoFeedingAndTooSmallWritesRejected() {
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities: [], characteristics: feeding, responseLength: 20, streamLength: 20))
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities: .feeding, characteristics: feeding, responseLength: 13, streamLength: 20))
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities: .feeding, characteristics: feeding, responseLength: 20, streamLength: 13))
    }

    func testUnknownCapabilityBitsRemainForwardCompatible() throws {
        let caps = try NOProtocolV1.decodeInfo(Data([1, 0x81]))
        try NODeviceContract.validate(capabilities: caps, characteristics: feeding, responseLength: 14, streamLength: 14)
    }

    func testRememberedDeviceRoundTrip() throws {
        let record = NORememberedDevice(identifier: UUID(), name: "Aquarium")
        XCTAssertEqual(try JSONDecoder().decode(NORememberedDevice.self, from: JSONEncoder().encode(record)), record)
    }

    func testSnapshotGatesConcurrentOrBackgroundOperations() {
        var value = NODeviceSnapshot()
        XCTAssertTrue(value.canStart)
        for phase in [NODevicePhase.scanning, .connecting, .pairing, .verifying, .ready, .stopping] {
            value.phase = phase
            XCTAssertFalse(value.canStart)
        }
        value.phase = .failed
        XCTAssertTrue(value.canStart)
        value.active = false
        XCTAssertFalse(value.canStart)
    }

    func testSoftwareCapabilityRequiresReadStatusInBinding() throws {
        let caps: NOProtocolV1.Capabilities = [.feeding,.binding,.software]
        let requirements = NODeviceContract.requirements(for:caps)
        let values = requirements.map { NOCharacteristicDescription(service:$0.service,characteristic:$0.characteristic,properties:$0.properties) }
        try NODeviceContract.validate(capabilities:caps,characteristics:values,responseLength:20,streamLength:20)
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities:caps,
            characteristics:values.filter{$0.characteristic != NOSoftwareV1.status.uppercased()},
            responseLength:20,streamLength:20))
    }

    func testPendingSoftwareIntentBlocksOtherBusiness() {
        var state = NODeviceSnapshot()
        let id = UUID()
        state.phase = .ready
        state.details = .init(identifier:id,name:"Aquarium",capabilities:[.feeding,.binding,.device,.scene,.ota,.software],
            responseLength:20,streamLength:20,characteristicCount:20,stableID:id,
            authorization:.init(slot:1,role:.owner,phoneCount:1,windowOpen:false),transport:.readStatus)
        XCTAssertTrue(state.canFeed && state.canQueryLife && state.canQueryScene && state.canQueryResource && state.canQuerySoftware)
        state.softwarePending = .init(deviceID:id,oldBuild:1,targetBuild:2,deadline:.now)
        XCTAssertFalse(state.canFeed || state.canQueryLife || state.canQueryScene || state.canQueryResource)
        XCTAssertTrue(state.canQuerySoftware)
        state.softwarePending = nil
        state.softwareIntentFault = true
        XCTAssertFalse(state.canFeed || state.canQueryLife || state.canQueryScene || state.canQueryResource)
        state.active = false
        XCTAssertFalse(state.canQuerySoftware)
    }

    func testGraphicsRequiresBindingAndReadStatus() throws {
        let caps: NOProtocolV1.Capabilities = [.feeding,.binding,.graphics]
        let requirements = NODeviceContract.requirements(for:caps)
        let values = requirements.map { NOCharacteristicDescription(service:$0.service,characteristic:$0.characteristic,properties:$0.properties) }
        try NODeviceContract.validate(capabilities:caps,characteristics:values,responseLength:20,streamLength:20)
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities:caps,characteristics:values.filter{$0.characteristic != NOGraphicsV1.status.uppercased()},responseLength:20,streamLength:20))
        XCTAssertFalse(NODeviceContract.requirements(for:[.feeding,.graphics]).contains{$0.service == NOGraphicsV1.service})
        XCTAssertFalse(NOBindingV1.effective(caps,role:.member).contains(.graphics))
    }
    func testGraphicsBusinessGate() {
        var state = NODeviceSnapshot()
        let id = UUID()
        state.phase = .ready
        state.details = .init(identifier:id,name:"Aquarium",capabilities:[.feeding,.binding,.graphics],responseLength:20,streamLength:20,characteristicCount:6,
            stableID:id,authorization:.init(slot:1,role:.owner,phoneCount:1,windowOpen:false),transport:.readStatus)
        XCTAssertTrue(state.canQueryGraphics)
        state.lifeBusy = true; XCTAssertFalse(state.canQueryGraphics)
        state.lifeBusy = false; state.feedingReserved = true; XCTAssertFalse(state.canQueryGraphics)
        state.feedingReserved = false; state.dashboard.loading = true; XCTAssertFalse(state.canQueryGraphics)
        state.dashboard.loading = false; state.authorizationBusy = true; XCTAssertFalse(state.canQueryGraphics)
        state.authorizationBusy = false; state.softwareIntentFault = true; XCTAssertFalse(state.canQueryGraphics)
        state.softwareIntentFault = false
        state.softwarePending = .init(deviceID:id,oldBuild:1,targetBuild:2,deadline:.now)
        XCTAssertFalse(state.canQueryGraphics)
        state.softwarePending = nil; state.active = false; XCTAssertFalse(state.canQueryGraphics)
        state.active = true; state.details?.authorization = .init(slot:2,role:.member,phoneCount:2,windowOpen:false)
        XCTAssertFalse(state.canQueryGraphics)
        state.details?.authorization = .init(slot:1,role:.owner,phoneCount:1,windowOpen:false)
        state.details?.transport = .notification; XCTAssertFalse(state.canQueryGraphics)
    }
}
