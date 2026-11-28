import Foundation
import XCTest
@testable import NeonOcean_iOS
final class NOGraphicsV1Tests: XCTestCase {
    func testWire() throws {
        let status = try NOGraphicsV1.decode(Data([1,3,3,2,1,0,0,0,1,1,3,2,1,64,3,200,0,0]))
        XCTAssertEqual(status.requested.revision,1)
        XCTAssertEqual(status.actualScaleEighths,3)
        XCTAssertEqual(status.thermal,2)
        XCTAssertEqual(status.temperature,83.2)
        XCTAssertEqual(try status.requested.encode(),Data([1,1,3,3,2,1,0,0,0]))
        XCTAssertFalse(NOBindingV1.effective([.graphics],role:.member).contains(.graphics))
        XCTAssertThrowsError(try NOGraphicsV1.decode(Data(repeating:0,count:18)))
    }
}
