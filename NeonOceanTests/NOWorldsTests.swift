import XCTest
@testable import NeonOcean_iOS

nonisolated final class NOWorldsTests:XCTestCase {
    func testWire() throws {
        let id=UUID()
        let config=NOOceanBootstrap.Config(oceanId:"pacific",biomeId:"pacific_reef")
        let c=NOSceneCommand.world(.create(config,token:String(repeating:"a",count:64),request:id,revision:0))
        XCTAssertTrue(c.isMutation)
        XCTAssertNil(c.expectedRevision)
        let json=try XCTUnwrap(JSONSerialization.jsonObject(with:c.encoded()) as? [String:Any])
        XCTAssertEqual(json["op"] as? String,"world_create")
        XCTAssertEqual(json["requestId"] as? String,id.uuidString.lowercased())
        XCTAssertThrowsError(try NOWorlds.Command.switchTo("../bad",request:id,revision:0).encoded())
        XCTAssertFalse(NOSceneCommand.world(.preview(config)).isMutation)
        XCTAssertEqual(NODeviceCommand.worldList.rawValue,"world_list")
    }
    func testListing() throws {
        let raw=Data(#"{"schemaVersion":1,"revision":0,"activeWorldId":"legacy","worlds":[{"id":"legacy","population":2,"state":"active"}],"limit":8}"#.utf8)
        let l=try JSONDecoder().decode(NOWorlds.Listing.self,from:raw)
        try l.validate()
        XCTAssertFalse(l.busy)
    }
}
