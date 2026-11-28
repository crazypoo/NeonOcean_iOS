import Foundation
import XCTest
@testable import NeonOcean_iOS

final class NOSoftwareV1Tests: XCTestCase {
    func testWireAndStatus() throws {
        XCTAssertEqual(NOSoftwareV1.check, Data([1,1]))
        XCTAssertEqual(NOSoftwareV1.install, Data([1,2]))
        let value = try NOSoftwareV1.decode(Data([1,2,0,0,1,0,0,0,2,0,0,0,1,0,0,0]))
        XCTAssertEqual(value.phase, .available)
        XCTAssertEqual(value.candidateBuild, 2)
        XCTAssertFalse(value.confirms(build: 2))
        let installed = try NOSoftwareV1.decode(Data([1,6,0,0,2,0,0,0,0,0,0,0,2,0,0,0]))
        XCTAssertTrue(installed.confirms(build: 2))
        XCTAssertFalse(installed.confirms(build: 3))
    }
    func testMalformedAndAuthorization() throws {
        XCTAssertThrowsError(try NOSoftwareV1.decode(Data(repeating: 0, count: 16)))
        XCTAssertThrowsError(try NOSoftwareV1.decode(Data([1,2,0,0,2,0,0,0,1,0,0,0,2,0,0,0])))
        let caps = try NOProtocolV1.decodeInfo(Data([1,63]))
        XCTAssertTrue(NOBindingV1.effective(caps, role: .owner).contains(.software))
        XCTAssertFalse(NOBindingV1.effective(caps, role: .member).contains(.software))
        let requirements = NODeviceContract.requirements(for: [.feeding,.binding,.software])
        XCTAssertTrue(requirements.contains { $0.characteristic == NOSoftwareV1.status && $0.properties == NODeviceContract.read })
    }
}
