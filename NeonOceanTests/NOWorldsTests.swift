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
    func testMaintenanceAndArchiveListing() throws {
        let id=UUID(),target=id.uuidString.lowercased()
        let command=NOWorlds.Command.maintain("world_archive",target:target,name:nil,request:UUID(),revision:2)
        XCTAssertTrue(command.isMutation)
        let wire=try XCTUnwrap(JSONSerialization.jsonObject(with:command.encoded()) as? [String:Any])
        XCTAssertEqual(wire["op"] as? String,"world_archive")
        XCTAssertEqual(wire["worldId"] as? String,target)
        XCTAssertThrowsError(try NOWorlds.Command.maintain("world_rename",target:target,name:" ",request:UUID(),revision:2).encoded())
        let object:[String:Any]=["schemaVersion":1,"revision":3,"activeWorldId":"legacy","worlds":[["id":"legacy","population":1,"state":"active"]],"limit":8,"archiveLimit":24,"archivedWorlds":[["id":target,"population":0,"state":"archived","name":"Pacific"]]]
        let listing=try JSONDecoder().decode(NOWorlds.Listing.self,from:JSONSerialization.data(withJSONObject:object))
        try listing.validate()
        XCTAssertEqual(listing.archivedWorlds?.first?.name,"Pacific")
    }
    func testListing() throws {
        let raw=Data(#"{"schemaVersion":1,"revision":0,"activeWorldId":"legacy","worlds":[{"id":"legacy","population":2,"state":"active"}],"limit":8}"#.utf8)
        let l=try JSONDecoder().decode(NOWorlds.Listing.self,from:raw)
        try l.validate()
        XCTAssertFalse(l.busy)
    }
}

extension NOWorldsTests {
    func testBackgroundPolicyAndEffectiveState() throws {
        let request=UUID()
        let frame=try NOWorlds.Command.background("legacy",policy:"continue",request:request,revision:2).encoded()
        let wire=try XCTUnwrap(JSONSerialization.jsonObject(with:frame) as? [String:Any])
        XCTAssertEqual(wire["policy"] as? String,"continue")
        XCTAssertEqual(wire["op"] as? String,"world_background")
        XCTAssertThrowsError(try NOWorlds.Command.background("legacy",policy:"unknown",request:request,revision:2).encoded())
        let raw=Data(#"{"schemaVersion":1,"revision":0,"activeWorldId":"legacy","worlds":[{"id":"legacy","population":200,"state":"active","backgroundV1":{"version":1,"policy":"sleep","state":"foreground"}},{"id":"00000000-0000-4000-8000-000000000001","population":200,"state":"paused","backgroundV1":{"version":1,"policy":"continue","state":"limited","reason":"validation_required"}}],"limit":8}"#.utf8)
        let list=try JSONDecoder().decode(NOWorlds.Listing.self,from:raw)
        try list.validate()
        XCTAssertEqual(list.worlds.last?.backgroundV1?.state,"limited")
        XCTAssertEqual(list.worlds.last?.backgroundV1?.policy,"continue")
    }
}

extension NOWorldsTests {
    func testBackgroundSummaryPinnedWorld() throws {
        let raw=Data(#"{"available":true,"version":1,"worldId":"legacy","revision":2,"snapshotId":5,"savedAt":100,"population":3,"lifeClock":123,"meanHealth":81,"meanAgeSeconds":23,"events":[{"eventId":"legacy:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","snapshotId":4,"kind":"creature.life.birth","creatureId":"00000000-0000-4000-8000-000000000001","sequence":1,"lifeTime":10}],"totalEvents":1,"offset":0}"#.utf8)
        let page=try JSONDecoder().decode(NOWorlds.BackgroundPage.self,from:raw)
        try page.validate(world:"legacy",revision:2,stamp:5,offset:0,limit:10)
        XCTAssertThrowsError(try page.validate(world:"00000000-0000-4000-8000-000000000001",revision:2,stamp:5,offset:0,limit:10))
        XCTAssertThrowsError(try page.validate(world:"legacy",revision:2,stamp:6,offset:0,limit:10))
        XCTAssertThrowsError(try NODeviceCommand.backgroundSummary(worldId:"legacy",revision:2,snapshotId:nil,offset:1,limit:10).encoded())
        let request=try NODeviceCommand.backgroundSummary(worldId:"legacy",revision:2,snapshotId:5,offset:1,limit:10).encoded()
        let object=try XCTUnwrap(JSONSerialization.jsonObject(with:request) as? [String:Any])
        XCTAssertEqual(object["op"] as? String,"background_summary_v1")
        XCTAssertEqual(object["snapshotId"] as? Int,5)
    }
}

extension NOWorldsTests {
    func testLocalEventInboxIsolationAndDeduplication() throws {
        let world="legacy",other="00000000-0000-4000-8000-000000000001"
        let key=world+":"+String(repeating:"a",count:64)
        let event=NOWorlds.BackgroundPage.Event(eventId:key,snapshotId:2,kind:"creature.life.birth",creatureId:other,sequence:1,lifeTime:5)
        let alien=NOWorlds.BackgroundPage.Event(eventId:other+":"+String(repeating:"a",count:64),snapshotId:2,kind:"creature.life.birth",creatureId:other,sequence:1,lifeTime:5)
        var inbox=NOWorlds.EventInbox(world:world,stored:[alien.eventId,"invalid"])
        XCTAssertEqual(inbox.unread([event,alien]),[event])
        inbox.markRead([event,alien,event])
        XCTAssertEqual(inbox.seen,[key])
        XCTAssertTrue(inbox.unread([event]).isEmpty)
        XCTAssertEqual(NOWorlds.EventInbox(world:world,stored:inbox.seen).seen,[key])
        XCTAssertTrue(NOWorlds.EventInbox(world:other,stored:inbox.seen).seen.isEmpty)
    }
}

extension NOWorldsTests {
    func testBackgroundEventRouteRejectsOtherDeviceAndSnapshot() throws {
        let world="legacy",device=UUID(),key="legacy:"+String(repeating:"a",count:64)
        let listingRaw=Data(#"{"schemaVersion":1,"revision":2,"activeWorldId":"legacy","worlds":[{"id":"legacy","population":3,"state":"active"}],"limit":8}"#.utf8)
        let pageRaw=Data(#"{"available":true,"version":1,"worldId":"legacy","revision":2,"snapshotId":5,"savedAt":100,"population":3,"events":[{"eventId":"legacy:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","snapshotId":4,"kind":"creature.life.birth","creatureId":"00000000-0000-4000-8000-000000000001","sequence":1,"lifeTime":10}],"totalEvents":1,"offset":0}"#.utf8)
        let list=try JSONDecoder().decode(NOWorlds.Listing.self,from:listingRaw)
        let page=try JSONDecoder().decode(NOWorlds.BackgroundPage.self,from:pageRaw)
        let route=NOWorlds.BackgroundEventRoute(device:device,world:world,revision:2,snapshot:5,eventID:key)
        XCTAssertEqual(route.resolve(device:device,listing:list,page:page)?.eventId,key)
        XCTAssertNil(route.resolve(device:UUID(),listing:list,page:page))
        XCTAssertNil(NOWorlds.BackgroundEventRoute(device:device,world:world,revision:2,snapshot:6,eventID:key).resolve(device:device,listing:list,page:page))
        XCTAssertNil(NOWorlds.BackgroundEventRoute(device:device,world:world,revision:3,snapshot:5,eventID:key).resolve(device:device,listing:list,page:page))
    }
}

extension NOWorldsTests {
    func testEventDeliveryCursorAndGap() throws {
        let epoch=String(repeating:"a",count:32)
        var state=NOWorlds.EventDeliveryState()
        let baseline=Data(#"{"available":true,"version":1,"worldId":"legacy","revision":2,"snapshotId":5,"cursor":{"epoch":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","position":4},"events":[],"hasMore":false,"baseline":true}"#.utf8)
        try state.consume(JSONDecoder().decode(NOWorlds.EventFeed.self,from:baseline),world:"legacy",revision:2,limit:10)
        XCTAssertEqual(state.cursor,.init(epoch:epoch,position:4))
        let event=Data(#"{"available":true,"version":1,"worldId":"legacy","revision":2,"snapshotId":6,"cursor":{"epoch":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","position":5},"events":[{"position":5,"eventId":"legacy:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","snapshotId":6,"kind":"creature.life.birth","creatureId":"00000000-0000-4000-8000-000000000001","sequence":1,"lifeTime":10}],"hasMore":false,"baseline":false}"#.utf8)
        try state.consume(JSONDecoder().decode(NOWorlds.EventFeed.self,from:event),world:"legacy",revision:2,limit:10)
        XCTAssertEqual(state.pending,1)
        XCTAssertEqual(state.recent?.count,1)
        XCTAssertTrue(state.valid(world:"legacy"))
        XCTAssertFalse(state.valid(world:"00000000-0000-4000-8000-000000000001"))
        let saved=try JSONEncoder().encode(state)
        let restored=try JSONDecoder().decode(NOWorlds.EventDeliveryState.self,from:saved)
        XCTAssertEqual(restored.recent,state.recent)
        XCTAssertEqual(state.cursor?.position,5)
        XCTAssertThrowsError(try state.consume(JSONDecoder().decode(NOWorlds.EventFeed.self,from:event),world:"legacy",revision:2,limit:10))
        let gap=Data(#"{"available":false,"version":1,"error":"history_gap"}"#.utf8)
        try state.consume(JSONDecoder().decode(NOWorlds.EventFeed.self,from:gap),world:"legacy",revision:2,limit:10)
        XCTAssertTrue(state.needsReset)
        XCTAssertEqual(state.cursor?.position,5)
    }
}

extension NOWorldsTests {
    func testRetiringStatusCompatibilityAndBounds() throws {
        let raw=Data(#"{"version":1,"policy":"sleep","state":"limited","reason":"device_budget","retiring":true,"livePopulation":100,"snapshotId":12}"#.utf8)
        let status=try JSONDecoder().decode(NOWorlds.Background.self,from:raw)
        XCTAssertTrue(status.valid())
        XCTAssertEqual(status.retiring,true)
        XCTAssertEqual(status.livePopulation,100)
        XCTAssertEqual(status.snapshotId,12)
        let invalid=Data(#"{"version":1,"policy":"sleep","state":"sleeping","retiring":true}"#.utf8)
        XCTAssertFalse(try JSONDecoder().decode(NOWorlds.Background.self,from:invalid).valid())
        let legacy=Data(#"{"version":1,"policy":"sleep","state":"sleeping"}"#.utf8)
        XCTAssertTrue(try JSONDecoder().decode(NOWorlds.Background.self,from:legacy).valid())
    }
}

extension NOWorldsTests {
    func testObservationOverviewValidatesWithoutTargetIdentity() throws {
        let decoder=JSONDecoder()
        let raw=Data(#"{"mode":"follow","targetStatus":"tracking","visibleCount":2,"totalCount":5}"#.utf8)
        let overview=try decoder.decode(NOWorlds.Observation.Overview.self,from:raw)
        XCTAssertTrue(overview.valid)
        for value in [
            #"{"mode":"follow","targetStatus":"dead","visibleCount":2,"totalCount":5}"#,
            #"{"mode":"manual","targetStatus":"idle","visibleCount":6,"totalCount":5}"#,
            #"{"mode":"unknown","targetStatus":"idle","visibleCount":0,"totalCount":0}"#
        ] {
            XCTAssertFalse(try decoder.decode(NOWorlds.Observation.Overview.self,from:Data(value.utf8)).valid)
        }
    }

    func testObservationScopeRejectsWrongEpochAndWorld() throws {
        let raw=Data(#"{"schemaVersion":1,"revision":3,"activationEpoch":5,"activeWorldId":"legacy","worlds":[{"id":"legacy","population":2,"state":"active"}],"limit":8,"observationV1":{"version":1,"worldId":"legacy","worldEpoch":5,"revision":0,"frameReady":true,"headless":false,"centerX":640,"centerY":360,"zoom":1}}"#.utf8)
        let list=try JSONDecoder().decode(NOWorlds.Listing.self,from:raw)
        try list.validate()
        XCTAssertEqual(list.observationV1?.frameReady,true)
        let text=String(decoding:raw,as:UTF8.self)
        for invalid in [text.replacingOccurrences(of:"\"worldEpoch\":5",with:"\"worldEpoch\":4"),text.replacingOccurrences(of:"\"worldId\":\"legacy\"",with:"\"worldId\":\"00000000-0000-4000-8000-000000000001\""),text.replacingOccurrences(of:"\"headless\":false",with:"\"headless\":true")] {
            let changed=try JSONDecoder().decode(NOWorlds.Listing.self,from:Data(invalid.utf8))
            XCTAssertThrowsError(try changed.validate())
        }
    }
}
