import Foundation
import XCTest
@testable import NeonOcean_iOS
final class NOEcologySettingsV1Tests: XCTestCase {
    func testWire() throws {
        let value = try NOEcologySettingsV1.decode(Data([1,2,0,2,1,0,0,0,1,1,3,0,2,0,3,0,4,0,5,0]))
        XCTAssertEqual(value.requested.revision,1)
        XCTAssertEqual(value.births,4)
        XCTAssertEqual(value.clashes,5)
        XCTAssertTrue(value.applied)
        XCTAssertEqual(try value.requested.encode(),Data([1,1,2,0,2,1,0,0,0]))
        XCTAssertFalse(NOBindingV1.effective([.ecology],role:.member).contains(.ecology))
        XCTAssertThrowsError(try NOEcologySettingsV1.decode(Data(repeating:0,count:20)))
    }
}
