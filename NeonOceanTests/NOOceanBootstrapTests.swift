import XCTest
@testable import NeonOcean_iOS

nonisolated final class NOOceanBootstrapTests:XCTestCase {
    func testScaleInitialCountWire() throws {
        var config=NOOceanBootstrap.Config(oceanId:"pacific",biomeId:"pacific_reef")
        let old=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(config)) as? [String:Any])
        XCTAssertNil(old["initialCount"])
        config.initialCount=200
        config.worldCapacity=240
        try config.validate()
        let wire=try NOOceanBootstrap.encode(config:config,token:nil,request:nil)
        let object=try XCTUnwrap(JSONSerialization.jsonObject(with:wire) as? [String:Any])
        XCTAssertEqual((object["config"] as? [String:Any])?["initialCount"] as? Int,200)
        XCTAssertEqual((object["config"] as? [String:Any])?["worldCapacity"] as? Int,240)
        config.initialCount=1001
        XCTAssertThrowsError(try config.validate())
    }
    func testVentFieldOptIn() throws {
        let legacy=NOOceanBootstrap.Config(oceanId:"pacific",biomeId:"pacific_deep",mode:"natural")
        let legacyJSON=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(legacy)) as? [String:Any])
        XCTAssertNil(legacyJSON["ventField"])
        var vent=legacy;vent.ventField=true
        try vent.validate()
        let json=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(vent)) as? [String:Any])
        XCTAssertEqual(json["ventField"] as? Bool,true)
        XCTAssertEqual(try JSONDecoder().decode(NOOceanBootstrap.Config.self,from:JSONEncoder().encode(vent)),vent)
        vent.mode="pet"
        XCTAssertThrowsError(try vent.validate())
    }
    func testConfigurationAndWire() throws {
        let c=NOOceanBootstrap.Config(oceanId:"pacific",biomeId:"pacific_reef",timeScale:30)
        let id=UUID()
        let token=String(repeating:"a",count:64)
        let wire=try NOSceneCommand.bootstrapConfirm(c,token:token,request:id).encoded()
        let obj=try XCTUnwrap(JSONSerialization.jsonObject(with:wire) as? [String:Any])
        XCTAssertEqual(obj["op"] as? String,"bootstrap_confirm")
        XCTAssertEqual(obj["requestId"] as? String,id.uuidString.lowercased())
        XCTAssertTrue(NOSceneCommand.bootstrapConfirm(c,token:token,request:id).isMutation)
        XCTAssertFalse(NOSceneCommand.bootstrapPreview(c).isMutation)
        XCTAssertThrowsError(try NOSceneCommand.bootstrapConfirm(c,token:"bad",request:id).encoded())
        var bad=c;bad.timeScale=0
        XCTAssertThrowsError(try bad.validate())
        bad=c;bad.biomeId="arctic_ice"
        XCTAssertThrowsError(try bad.validate())
        XCTAssertThrowsError(try NODeviceCommand.oceanBiomes("unknown").encoded())
    }
    func testCoarseRecommendation() {
        XCTAssertEqual(NOOceanBootstrap.recommendations(latitude:1.3,longitude:103.8),["pacific","indian"])
        XCTAssertEqual(NOOceanBootstrap.recommendations(latitude:78,longitude:15),["arctic"])
        XCTAssertEqual(NOOceanBootstrap.recommendations(latitude:-68,longitude:140),["southern"])
        XCTAssertEqual(NOOceanBootstrap.recommendations(latitude:25,longitude:-40),["atlantic"])
        XCTAssertEqual(NOOceanBootstrap.recommendations(latitude:0,longitude:70),["indian"])
        XCTAssertEqual(NOOceanBootstrap.recommendations(latitude:0,longitude:-150),["pacific"])
        XCTAssertTrue(NOOceanBootstrap.recommendations(latitude:100,longitude:0).isEmpty)
    }
    func testStatusAndPending() throws {
        let c=NOOceanBootstrap.Config(oceanId:"pacific",biomeId:"pacific_reef")
        let record=NOOceanBootstrap.Pending(request:UUID(),config:c)
        XCTAssertEqual(try JSONDecoder().decode(NOOceanBootstrap.Pending.self,from:JSONEncoder().encode(record)),record)
        let legacy=Data(#"{"schemaVersion":1,"state":"running","ownerBound":true,"legacyWorld":true,"snapshotId":1}"#.utf8)
        try JSONDecoder().decode(NOOceanBootstrap.Status.self,from:legacy).validate()
        let invalid=Data(#"{"schemaVersion":1,"state":"generating","ownerBound":true}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(NOOceanBootstrap.Status.self,from:invalid).validate())
    }
}
