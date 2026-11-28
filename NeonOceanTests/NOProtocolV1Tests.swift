import Foundation
import XCTest
@testable import NeonOcean_iOS

nonisolated final class NOProtocolV1Tests: XCTestCase {
    func testAdvertisedServiceAndCapabilities() throws {
        XCTAssertEqual(NOProtocolV1.feedingService, "8d7e0001-6b5a-4c99-a110-4e454f4e0001")
        let caps = try NOProtocolV1.decodeInfo(Data([1, 15]))
        XCTAssertTrue(caps.contains([.feeding, .ota, .scene, .device]))
        XCTAssertEqual(try NOProtocolV1.decodeInfo(Data([1, 1])), .feeding)
    }

    func testRejectsInvalidInfo() {
        XCTAssertThrowsError(try NOProtocolV1.decodeInfo(Data([1]))) { error in
            XCTAssertEqual(error as? NOProtocolV1.DecodeError, .invalidLength)
        }
        XCTAssertThrowsError(try NOProtocolV1.decodeInfo(Data([2, 1]))) { error in
            XCTAssertEqual(error as? NOProtocolV1.DecodeError, .unsupportedVersion(2))
        }
    }

    func testUnknownCapabilityBitsPreserved() throws {
        let caps = try NOProtocolV1.decodeInfo(Data([1, 0x81]))
        XCTAssertTrue(caps.contains(.feeding))
        XCTAssertEqual(caps.rawValue, 0x81)
    }
}
