import Foundation
import XCTest
@testable import NeonOcean_iOS

final class NODeviceContractTests: XCTestCase {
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
}
