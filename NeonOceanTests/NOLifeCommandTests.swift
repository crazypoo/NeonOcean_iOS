import Foundation
import XCTest
@testable import NeonOcean_iOS

nonisolated final class NOLifeCommandTests: XCTestCase {
    func testReadOnlyQueries() throws {
        let id = "12345678-1234-4567-89ab-123456789abc"
        let commands: [NODeviceCommand] = [.creatures(offset:10,limit:10),.individual(uuid:id),.lineage(uuid:id)]
        let expected: [[String:Any]] = [["op":"creatures","offset":10,"limit":10],["op":"individual","uuid":id],["op":"lineage","uuid":id]]
        for (command, object) in zip(commands,expected) {
            let raw = try JSONSerialization.jsonObject(with:command.encoded()) as? NSDictionary
            XCTAssertEqual(raw,object as NSDictionary)
        }
        XCTAssertThrowsError(try NODeviceCommand.creatures(offset:-1,limit:10).encoded())
        XCTAssertThrowsError(try NODeviceCommand.creatures(offset:0,limit:21).encoded())
        XCTAssertThrowsError(try NODeviceCommand.lineage(uuid:"invalid").encoded())
    }
}
