import XCTest
import Foundation
@testable import NeonOcean_iOS
final class NOCombatV1Tests: XCTestCase {
    func testWire() throws {
        let status = try NOCombatV1.decode(Data([1,3,1,0,0,0,1,1,1,5,0,6,0,7,0]))
        XCTAssertEqual(status.revision,1)
        XCTAssertEqual(status.interventions,7)
        XCTAssertEqual(try NOCombatV1.encode(status.requested,revision:0),Data([1,1,3,0,0,0,0]))
        XCTAssertEqual(NOCombatV1.readBack(status,settings:status.requested,baseRevision:0),.applied(status))
        XCTAssertThrowsError(try NOCombatV1.decode(Data(repeating:0,count:15)))
    }
}
