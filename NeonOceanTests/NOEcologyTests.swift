import Foundation
import XCTest
@testable import NeonOcean_iOS

nonisolated final class NOEcologyTests: XCTestCase {
    let a = "12345678-1234-4567-89ab-123456789abc"
    let b = "12345678-1234-4567-89ab-123456789abd"

    private func event(_ id: Int) -> String {
        #"{"type":"creature.life.birth","id":\#(id),"uuid":"\#(a)","position":{"$vec2":[1.5,2]},"text":"Hatch!","life_time":12,"parents":["\#(b)"]}"#
    }
    private func page<Row: NOEcologyRow>(_ type: Row.Type, _ items: [String], total: Int, offset: Int, snapshot: Int = 1) throws -> NOEcologyPage<Row> {
        let json = #"{"available":true,"snapshotId":\#(snapshot),"savedAt":1000,"recovered":false,"total":\#(total),"offset":\#(offset),"items":[\#(items.joined(separator:","))]}"#
        return try JSONDecoder().decode(NOEcologyPage<Row>.self,from:Data(json.utf8))
    }
    private func relation(_ x: String, _ y: String, affinity: Int = -25) -> String {
        #"{"a":"\#(x)","b":"\#(y)","familiarity":40,"affinity":\#(affinity),"rivalry":65,"dominant":"\#(x)","last_seen":30.5,"interactions":2,"kind":"rival"}"#
    }
    private func territory(_ id: String, owner: String = "") -> String {
        #"{"id":"\#(id)","kind":"cave","pos":{"$vec2":[350,642]},"radius":80,"owner":"\#(owner)","source":"","away_since":-1}"#
    }

    func testQueryBounds() throws {
        for (command,op,offset) in [(NODeviceCommand.events(offset:512,limit:20),"events",512),(.territories(offset:64,limit:1),"territories",64),(.relations(offset:768,limit:10),"relations",768)] {
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with:command.encoded()) as? [String:Any])
            XCTAssertEqual(json["op"] as? String,op)
            XCTAssertEqual(json["offset"] as? Int,offset)
        }
        XCTAssertThrowsError(try NODeviceCommand.events(offset:513,limit:1).encoded())
        XCTAssertThrowsError(try NODeviceCommand.territories(offset:-1,limit:1).encoded())
        XCTAssertThrowsError(try NODeviceCommand.relations(offset:0,limit:21).encoded())
    }
    func testEventTailAndOlderPartialPage() throws {
        var pages = NOEcologyPages<NOLifeEvent>()
        try pages.seedEventTail(page(NOLifeEvent.self,[event(0)],total:22,offset:0))
        XCTAssertEqual(pages.request.offset,2)
        XCTAssertEqual(pages.request.limit,20)
        try pages.prependEventPage(page(NOLifeEvent.self,(2..<22).map(event),total:22,offset:2),offset:2,limit:20)
        XCTAssertEqual(pages.request.offset,0)
        XCTAssertEqual(pages.request.limit,2)
        try pages.prependEventPage(page(NOLifeEvent.self,[event(0),event(1)],total:22,offset:0),offset:0,limit:2)
        XCTAssertEqual(pages.rows.map(\.id),Array(0..<22))
        XCTAssertFalse(pages.hasMore)
    }
    func testEventTailRejectsDriftAndRetainsDuplicateEvents() throws {
        var pages = NOEcologyPages<NOLifeEvent>()
        try pages.seedEventTail(page(NOLifeEvent.self,[event(1)],total:2,offset:0))
        XCTAssertThrowsError(try pages.prependEventPage(page(NOLifeEvent.self,[event(1),event(1)],total:2,offset:0,snapshot:2),offset:0,limit:2)) {
            XCTAssertEqual($0 as? NOLifeFailure,.snapshotChanged)
        }
        XCTAssertTrue(pages.rows.isEmpty)
        try pages.prependEventPage(page(NOLifeEvent.self,[event(1),event(1)],total:2,offset:0),offset:0,limit:2)
        XCTAssertEqual(pages.rows.count,2)
    }
    func testEventSchemaAndInvalidPosition() throws {
        let value = try JSONDecoder().decode(NOLifeEvent.self,from:Data(event(1).utf8))
        try value.validate()
        XCTAssertEqual(value.category,"life")
        XCTAssertEqual(value.lifeTime,12)
        XCTAssertEqual(value.parents,[b])
        let bad = try JSONDecoder().decode(NOLifeEvent.self,from:Data(event(1).replacingOccurrences(of:"[1.5,2]",with:"[1.5]").utf8))
        XCTAssertThrowsError(try bad.validate())
    }
    func testTerritoryPagingAndDuplicateSite() throws {
        var pages = NOEcologyPages<NOTerritoryRecord>()
        try pages.append(page(NOTerritoryRecord.self,[territory("cave_1",owner:a)],total:2,offset:0),offset:0,limit:1)
        XCTAssertEqual(pages.rows.first?.owner,a)
        XCTAssertThrowsError(try pages.append(page(NOTerritoryRecord.self,[territory("cave_1")],total:2,offset:1),offset:1,limit:1))
        try pages.append(page(NOTerritoryRecord.self,[territory("cave_2")],total:2,offset:1),offset:1,limit:1)
        XCTAssertFalse(pages.hasMore)
        XCTAssertEqual(pages.rows.last?.owner,"")
    }
    func testSignedAffinityAndUnorderedPairIdentity() throws {
        var pages = NOEcologyPages<NOSocialRecord>()
        try pages.append(page(NOSocialRecord.self,[relation(a,b)],total:2,offset:0),offset:0,limit:1)
        XCTAssertEqual(pages.rows.first?.affinity,-25)
        XCTAssertThrowsError(try pages.append(page(NOSocialRecord.self,[relation(b,a)],total:2,offset:1),offset:1,limit:1))
        let bad = try JSONDecoder().decode(NOSocialRecord.self,from:Data(relation(a,b,affinity:101).utf8))
        XCTAssertThrowsError(try bad.validate())
    }
    func testUnavailableEmptyAndCollectionBounds() throws {
        var pages = NOEcologyPages<NOTerritoryRecord>()
        let unavailable = try JSONDecoder().decode(NOEcologyPage<NOTerritoryRecord>.self,from:Data(#"{"available":false}"#.utf8))
        try pages.append(unavailable,offset:0,limit:10)
        XCTAssertTrue(pages.unavailable)
        XCTAssertNil(pages.total)
        try pages.append(page(NOTerritoryRecord.self,[],total:0,offset:0),offset:0,limit:10)
        XCTAssertEqual(pages.total,0)
        XCTAssertFalse(pages.unavailable)
        var overflow = NOEcologyPages<NOTerritoryRecord>()
        XCTAssertThrowsError(try overflow.append(page(NOTerritoryRecord.self,[territory("a")],total:65,offset:0),offset:0,limit:1))
    }
    func testForwardSnapshotAndOffsetFences() throws {
        var pages = NOEcologyPages<NOTerritoryRecord>()
        try pages.append(page(NOTerritoryRecord.self,[territory("a")],total:2,offset:0),offset:0,limit:1)
        XCTAssertThrowsError(try pages.append(page(NOTerritoryRecord.self,[territory("b")],total:2,offset:1,snapshot:2),offset:1,limit:1))
        XCTAssertThrowsError(try pages.append(page(NOTerritoryRecord.self,[territory("b")],total:2,offset:0),offset:1,limit:1))
        XCTAssertEqual(pages.rows.count,1)
        XCTAssertEqual(pages.stamp?.id,1)
    }

    func testBroodCarrierCanBeParentButNewbornCannot() throws {
        let json = #"{"type":"creature.life.brood","id":1,"uuid":"\#(a)","position":{"$vec2":[350,642]},"text":"Eggs!","life_time":40,"parents":["\#(a)","\#(b)"],"count":2,"kind":"egg"}"#
        let brood = try JSONDecoder().decode(NOLifeEvent.self,from:Data(json.utf8))
        try brood.validate()
        XCTAssertEqual(brood.parents,[a,b])
        XCTAssertEqual(brood.count,2)
        let birth = try JSONDecoder().decode(NOLifeEvent.self,from:Data(json.replacingOccurrences(of:"creature.life.brood",with:"creature.life.birth").utf8))
        XCTAssertThrowsError(try birth.validate())
    }

    func testBroodWaitRecoveryAndLossEvents() throws {
        for type in ["brood_wait", "brood_recovered", "brood_loss"] {
            let count = type == "brood_recovered" ? "" : ",\"count\":2"
            let json = #"{"type":"creature.life.\#(type)","id":0,"uuid":"\#(a)","position":{"$vec2":[350,642]},"text":"Brood","life_time":40,"cause":"nursery_unavailable"\#(count)}"#
            let event = try JSONDecoder().decode(NOLifeEvent.self, from: Data(json.utf8))
            try event.validate()
            XCTAssertEqual(event.category, "life")
            XCTAssertEqual(event.count, type == "brood_recovered" ? nil : 2)
        }
    }

    func testFoodWebPageAndCommand() throws {
        let cmd=NODeviceCommand.foodWeb(biome:"southern_ice",offset:0,limit:20)
        let json=try XCTUnwrap(JSONSerialization.jsonObject(with:cmd.encoded()) as? [String:Any])
        XCTAssertEqual(json["op"] as? String,"food_web")
        XCTAssertEqual(json["biomeId"] as? String,"southern_ice")
        XCTAssertThrowsError(try NODeviceCommand.foodWeb(biome:"../bad",offset:0,limit:20).encoded())
        let bytes=Data(#"{"schemaVersion":1,"revision":1,"biomeId":"southern_ice","total":1,"offset":0,"items":[{"source":"emperor_penguin","target":"leopard_seal","kind":"predation"}],"model":"curated_gameplay_approximation","unsupported":["parasitism"]}"#.utf8)
        let page=try JSONDecoder().decode(NOFoodWebPage.self,from:bytes)
        try page.validate(biome:"southern_ice",offset:0,limit:20)
        XCTAssertThrowsError(try page.validate(biome:"legacy",offset:0,limit:20))
    }

    func testExtendedFoodWebAndLedger() throws {
        let command=NODeviceCommand.foodWebExtended(biome:"pacific_reef",offset:0,limit:20)
        let json=try XCTUnwrap(JSONSerialization.jsonObject(with:command.encoded()) as? [String:Any])
        XCTAssertEqual(json["op"] as? String,"food_web_extended")
        let data=Data(#"{"schemaVersion":1,"revision":2,"biomeId":"pacific_reef","total":1,"offset":0,"items":[{"source":"fish_ectoparasites","target":"clownfish","kind":"parasitism"}],"model":"curated_gameplay_approximation","unsupported":["physical_reef_construction"]}"#.utf8)
        let page=try JSONDecoder().decode(NOFoodWebPage.self,from:data)
        try page.validate(biome:"pacific_reef",offset:0,limit:20,expectedRevision:2)
        XCTAssertThrowsError(try page.validate(biome:"pacific_reef",offset:0,limit:20))
        var ledger=Dictionary(uniqueKeysWithValues:NOEcologicalBalance.ledgerKeys.map{($0,0.0)})
        ledger["stockOpening"]=100; ledger["stockAdded"]=20; ledger["stockRemoved"]=10
        ledger["detritusAdded"]=12;ledger["detritusScavenged"]=2;ledger["detritusMineralized"]=3;ledger["detritusOverflow"]=1
        try NOEcologicalBalance.validateLedger(ledger,stockCurrent:110,detritusCurrent:6)
        XCTAssertThrowsError(try NOEcologicalBalance.validateLedger(ledger,stockCurrent:111,detritusCurrent:6))
    }

    func testCurrentFoodWebAndShadowLedger() throws {
        let raw = #"{"available":true,"schemaVersion":1,"revision":3,"graphRevision":1,"sourceBlob":"0123456789012345678901234567890123456789","worldId":"legacy","worldEpoch":0,"snapshotId":9,"policy":"strict","biomeId":"pacific_reef","speciesIds":["orca","shark"],"total":1,"offset":0,"items":[{"source":"shark","target":"orca","kind":"predation","coResident":true,"policyCandidate":false,"observedContacts":1}],"model":"snapshot_policy_candidates"}"#
        let page=try JSONDecoder().decode(NOCurrentFoodWebPage.self,from:Data(raw.utf8))
        try page.validate(offset:0,limit:20,expected:nil)
        XCTAssertThrowsError(try page.validate(offset:0,limit:20,expected:.init(worldId:"legacy",worldEpoch:0,snapshotId:10)))
        let wire=try XCTUnwrap(JSONSerialization.jsonObject(with:NODeviceCommand.foodWebCurrent(offset:20,limit:20,stamp:page.stamp).encoded()) as? [String:Any])
        XCTAssertEqual(wire["snapshotId"] as? Int,9)
        XCTAssertEqual(wire["op"] as? String,"food_web_current")
        var shadow=Dictionary(uniqueKeysWithValues:NOEcologicalBalance.bodyShadowKeys.map{($0,0.0)})
        shadow["opening"]=10;shadow["current"]=11;shadow["residual"]=1
        try NOEcologicalBalance.validateBodyShadow(shadow)
        shadow["residual"]=0
        XCTAssertThrowsError(try NOEcologicalBalance.validateBodyShadow(shadow))
    }
    func testOxygenIndexLedgerKeepsResidual() throws {
        var v=Dictionary(uniqueKeysWithValues:NOEcologicalBalance.oxygenFlowKeys.map{($0,0.0)})
        v["opening"]=90;v["gasExchange"]=2;v["respiration"]=3;v["current"]=88;v["residual"] = -1
        try NOEcologicalBalance.validateOxygenFlow(v)
        v["residual"]=0
        XCTAssertThrowsError(try NOEcologicalBalance.validateOxygenFlow(v))
    }
    func testSixPoolCalibrationDoesNotHideResidual() throws {
        var v=Dictionary(uniqueKeysWithValues:NOEcologicalBalance.sixPoolKeys.map{($0,0.0)})
        v["opening"]=20;v["input"]=5;v["output"]=3;v["current"]=23;v["residual"]=1
        try NOEcologicalBalance.validateSixPool(v)
        v["residual"]=0
        XCTAssertThrowsError(try NOEcologicalBalance.validateSixPool(v))
    }
    func testStrictSixPoolGateRejectsFalsePass() throws {
        let json = #"{"opening":100,"input":0,"output":0,"current":100.2,"residual":0.2,"tolerance":0.005,"poolTolerance":0.002,"poolMaxResidual":0,"stockResidual":0,"detritusResidual":0,"fiveResidual":0,"bodyResidual":0,"transferMismatch":0,"unclassifiedGrowth":0.2,"unclassifiedShrinkage":0,"passed":false,"mode":"parallel_calibration"}"#
        let gate=try JSONDecoder().decode(NOSixPoolGate.self,from:Data(json.utf8))
        try gate.validate()
        let bad=try JSONDecoder().decode(NOSixPoolGate.self,from:Data(json.replacingOccurrences(of:"false",with:"true").utf8))
        XCTAssertThrowsError(try bad.validate())
    }
    func testCurrentInteractionNegotiation() throws {
        let raw = #"{"available":true,"schemaVersion":1,"revision":3,"graphRevision":1,"sourceBlob":"0123456789012345678901234567890123456789","worldId":"legacy","worldEpoch":0,"snapshotId":9,"policy":"strict","biomeId":"pacific_reef","speciesIds":["clownfish","sea_anemone"],"total":1,"offset":0,"items":[{"source":"clownfish","target":"sea_anemone","kind":"mutualism","coResident":true,"policyCandidate":true,"observedContacts":1}],"model":"snapshot_policy_candidates","includeInteractions":true}"#
        let page=try JSONDecoder().decode(NOCurrentFoodWebPage.self,from:Data(raw.utf8))
        try page.validate(offset:0,limit:20,expected:nil,expectedInteractions:true)
        XCTAssertThrowsError(try page.validate(offset:0,limit:20,expected:nil,expectedInteractions:true,expectedGraphBlob:String(repeating:"a",count:64)))
        XCTAssertThrowsError(try page.validate(offset:0,limit:20,expected:nil))
        let wire=try XCTUnwrap(JSONSerialization.jsonObject(with:NODeviceCommand.foodWebCurrent(offset:0,limit:20,stamp:nil,includeInteractions:true).encoded()) as? [String:Any])
        XCTAssertEqual(wire["includeInteractions"] as? Bool,true)
    }
    func testCoherentFailingLedgerRemainsInspectable() throws {
        let raw = #"{"opening":100,"input":1,"output":0,"current":100,"residual":-1,"tolerance":0.005,"poolTolerance":0.002,"poolMaxResidual":0,"stockResidual":-1,"detritusResidual":0,"fiveResidual":-1,"bodyResidual":0,"transferMismatch":0,"unclassifiedGrowth":0,"unclassifiedShrinkage":0,"passed":false,"mode":"parallel_calibration"}"#
        let gate=try JSONDecoder().decode(NOSixPoolGate.self,from:Data(raw.utf8))
        try gate.validate()
        var material=Dictionary(uniqueKeysWithValues:NOEcologicalBalance.materialKeys.map{($0,0.0)})
        material["totalOpening"]=100;material["externalInput"]=1;material["totalCurrent"]=100;material["residual"] = -1
        XCTAssertThrowsError(try NOEcologicalBalance.validateMaterial(material,stocks:100,waste:0))
        try NOEcologicalBalance.validateMaterial(material,stocks:100,waste:0,diagnosticGate:gate)
        var resource=Dictionary(uniqueKeysWithValues:NOEcologicalBalance.ledgerKeys.map{($0,0.0)})
        resource["stockOpening"]=100;resource["stockAdded"]=1
        XCTAssertThrowsError(try NOEcologicalBalance.validateLedger(resource,stockCurrent:100,detritusCurrent:0))
        try NOEcologicalBalance.validateLedger(resource,stockCurrent:100,detritusCurrent:0,diagnosticGate:gate)
        material["residual"]=0
        XCTAssertThrowsError(try NOEcologicalBalance.validateMaterial(material,stocks:100,waste:0,diagnosticGate:gate))
        resource["stockAdded"]=2
        XCTAssertThrowsError(try NOEcologicalBalance.validateLedger(resource,stockCurrent:100,detritusCurrent:0,diagnosticGate:gate))
    }
    func testSixPoolCompanionLedgersRejectContradictions() throws {
        let raw = #"{"opening":100,"input":0,"output":0,"current":100.2,"residual":0.2,"tolerance":0.005,"poolTolerance":0.002,"poolMaxResidual":0,"stockResidual":0,"detritusResidual":0,"fiveResidual":0,"bodyResidual":0,"transferMismatch":0,"unclassifiedGrowth":0.2,"unclassifiedShrinkage":0,"unclassifiedDeath":0,"explicitDeathExport":0,"passed":false,"mode":"parallel_calibration"}"#
        let gate=try JSONDecoder().decode(NOSixPoolGate.self,from:Data(raw.utf8))
        try gate.validate()
        var shadow:[String:Double]=["opening":100,"input":0.2,"output":0,"current":100.2,"residual":0,"digestFunding":0,"parentTransfer":0,"unfundedBirth":0,"unclassifiedGrowth":0.2,"unclassifiedShrinkage":0,"deathExport":0,"transferMismatch":0]
        var body=Dictionary(uniqueKeysWithValues:NOEcologicalBalance.bodyShadowKeys.map{($0,0.0)})
        body["opening"]=10; body["growth"]=0.2; body["current"]=10.2
        let material:[String:Double]=["totalOpening":90,"totalCurrent":90]
        try gate.validateCompanionLedgers(shadow:shadow,body:body,material:material)
        try gate.validateCompanionLedgers(shadow:nil,body:nil,material:nil)
        shadow["input"]=0.3; shadow["current"]=100.3
        XCTAssertThrowsError(try gate.validateCompanionLedgers(shadow:shadow,body:body,material:material))
        body["current"]=10.3; body["residual"]=0.1
        XCTAssertThrowsError(try gate.validateCompanionLedgers(shadow:nil,body:body,material:material))
        XCTAssertThrowsError(try gate.validateCompanionLedgers(shadow:nil,body:body,material:nil))
    }
    func testIndividualPoolFailureBelowGlobalTolerance() throws {
        let raw = #"{"opening":100,"input":0,"output":0,"current":100.002,"residual":0.002,"tolerance":0.005,"poolTolerance":0.002,"poolMaxResidual":0,"stockResidual":0.002,"detritusResidual":0,"fiveResidual":0.002,"bodyResidual":0,"transferMismatch":0,"unclassifiedGrowth":0,"unclassifiedShrinkage":0,"passed":false,"mode":"parallel_calibration","poolChecks":{"stock":{"residual":0.002,"tolerance":0.001},"detritus":{"residual":0,"tolerance":0.001},"digest":{"residual":0,"tolerance":0.002},"gut":{"residual":0,"tolerance":0.002},"mineral":{"residual":0,"tolerance":0.002},"five":{"residual":0.002,"tolerance":0.005}}}"#
        let gate=try JSONDecoder().decode(NOSixPoolGate.self,from:Data(raw.utf8))
        try gate.validate()
        var resource=Dictionary(uniqueKeysWithValues:NOEcologicalBalance.ledgerKeys.map{($0,0.0)})
        resource["stockOpening"]=100
        try NOEcologicalBalance.validateLedger(resource,stockCurrent:100.002,detritusCurrent:0,diagnosticGate:gate)
        let invalid=try JSONDecoder().decode(NOSixPoolGate.self,from:Data(raw.replacingOccurrences(of:"false",with:"true").utf8))
        XCTAssertThrowsError(try invalid.validate())
        let widened=try JSONDecoder().decode(NOSixPoolGate.self,from:Data(raw.replacingOccurrences(of:#""stock":{"residual":0.002,"tolerance":0.001}"#,with:#""stock":{"residual":0.002,"tolerance":0.003}"#).replacingOccurrences(of:"false",with:"true").utf8))
        XCTAssertThrowsError(try NOEcologicalBalance.validateLedger(resource,stockCurrent:100.002,detritusCurrent:0,diagnosticGate:widened))
    }
    func testIndependentStructuralPoolTolerance() throws {
        let raw = #"{"opening":100,"input":0,"output":0,"current":100.003,"residual":0.003,"tolerance":0.005,"poolTolerance":0.002,"bodyTolerance":0.002,"poolMaxResidual":0,"stockResidual":0,"detritusResidual":0,"fiveResidual":0,"bodyResidual":0.003,"transferMismatch":0,"unclassifiedGrowth":0,"unclassifiedShrinkage":0,"passed":false,"mode":"parallel_calibration"}"#
        let gate=try JSONDecoder().decode(NOSixPoolGate.self,from:Data(raw.utf8))
        try gate.validate()
        var body=Dictionary(uniqueKeysWithValues:NOEcologicalBalance.bodyShadowKeys.map{($0,0.0)})
        body["opening"]=10; body["current"]=10.003; body["residual"]=0.003
        try gate.validateCompanionLedgers(shadow:nil,body:body,material:nil)
        let forged=try JSONDecoder().decode(NOSixPoolGate.self,from:Data(raw.replacingOccurrences(of:"false",with:"true").utf8))
        XCTAssertThrowsError(try forged.validate())
        let widened=try JSONDecoder().decode(NOSixPoolGate.self,from:Data(raw.replacingOccurrences(of:#""bodyTolerance":0.002"#,with:#""bodyTolerance":0.004"#).replacingOccurrences(of:"false",with:"true").utf8))
        try widened.validate()
        XCTAssertThrowsError(try widened.validateCompanionLedgers(shadow:nil,body:body,material:nil))
        let legacy=try JSONDecoder().decode(NOSixPoolGate.self,from:Data(raw.replacingOccurrences(of:#""bodyTolerance":0.002,"#,with:"").replacingOccurrences(of:"false",with:"true").utf8))
        try legacy.validate()
    }

    func testFivePoolMaterialLedger() throws {
        var v=Dictionary(uniqueKeysWithValues:NOEcologicalBalance.materialKeys.map{($0,0.0)})
        v["digestOpening"]=2; v["digestCurrent"]=2
        v["gutOpening"]=3; v["gutCurrent"]=3
        v["mineralOpening"]=10; v["mineralCurrent"]=10
        v["totalOpening"]=135; v["externalInput"]=5; v["externalOutput"]=5; v["totalCurrent"]=135
        try NOEcologicalBalance.validateMaterial(v,stocks:100,waste:20)
        v["externalInput"]=6
        XCTAssertThrowsError(try NOEcologicalBalance.validateMaterial(v,stocks:100,waste:20))
    }

    func testRegionalEnvironment() throws {
        let json=#"{"revision":1,"biomeId":"pacific_deep","model":"provisional_game_environment","clock":10,"event":"snow_pulse","eventUntil":1800,"eventCount":1,"nextEvent":21600,"seaIce":0,"daylight":0.5,"seasonal":0,"snowImported":0.25,"snowRecycled":0.2,"migrationWindows":0,"migrationWindow":false,"surfaceAccess":false,"depthMin":200,"depthMax":4000,"layers":[{"id":"twilight","minDepth":200,"maxDepth":1000,"pressureBar":61},{"id":"deep","minDepth":1000,"maxDepth":4000,"pressureBar":251}],"temperature":5,"salinity":34.5,"light":0.01}"#
        let v=try JSONDecoder().decode(NORegionalEnvironment.self,from:Data(json.utf8))
        try v.validate()
        XCTAssertNil(v.vent)
        XCTAssertNil(v.biogenicBed)
        let extensionJSON=json.dropLast()+#","vent":{"enabled":true,"fuel":20,"used":4,"imported":0,"production":1,"reagents":{"revision":1,"baselineProduction":0,"carbonOpening":6,"oxygenOpening":6,"carbon":5,"oxygen":5,"carbonImported":0,"oxygenImported":0,"extent":1,"sulfurProduct":4,"waterProduct":3,"organicEquivalent":1}},"biogenicBed":{"revision":1,"cellCount":1,"reef":2,"sediment":3,"grassCover":0.02,"algaeCover":0,"carbonate":22,"suspended":21,"accreted":2,"dissolved":0,"deposited":3,"resuspended":0}}"#
        let extended=try JSONDecoder().decode(NORegionalEnvironment.self,from:Data(extensionJSON.utf8))
        try extended.validate()
        XCTAssertEqual(extended.biogenicBed?.reef,2)
        let broken=String(extensionJSON).replacingOccurrences(of:#""sulfurProduct":4"#,with:#""sulfurProduct":5"#)
        XCTAssertThrowsError(try JSONDecoder().decode(NORegionalEnvironment.self,from:Data(broken.utf8)).validate())
        let brokenBed=String(extensionJSON).replacingOccurrences(of:#""carbonate":22"#,with:#""carbonate":23"#)
        XCTAssertThrowsError(try JSONDecoder().decode(NORegionalEnvironment.self,from:Data(brokenBed.utf8)).validate())
        let history=json.dropLast()+#","environmentHistory":[{"kind":"snow_pulse","state":"start","clock":1},{"kind":"snow_pulse","state":"end","clock":10}],"recoveryKind":"snow_pulse","recoveryUntil":610,"environmentPhases":{"day":"night","season":"winter","ice":"ice_clear"}}"#
        let modern=try JSONDecoder().decode(NORegionalEnvironment.self,from:Data(history.utf8))
        try modern.validate()
        XCTAssertEqual(modern.environmentHistory?.count,2)
        let invalidHistory=try JSONDecoder().decode(NORegionalEnvironment.self,from:Data(history.replacingOccurrences(of:#""clock":10}]"#,with:#""clock":11}]"#).utf8))
        XCTAssertThrowsError(try invalidHistory.validate())
        let enriched=json.dropLast()+#","routePhase":0.25,"iceRestAvailable":false,"airSeeking":0,"airRecovering":0,"waterColumn":[{"id":"twilight","minDepth":200,"maxDepth":1000,"fraction":0.21052631578947367,"nutrients":3},{"id":"deep","minDepth":1000,"maxDepth":4000,"fraction":0.7894736842105263,"nutrients":9}]}"#
        let layered=try JSONDecoder().decode(NORegionalEnvironment.self,from:Data(enriched.utf8))
        try layered.validate()
        let nurseryJSON=json.dropLast()+#","iceNursery":false,"shoreNursery":false,"nurseryBroods":0,"migrationRouteCount":0}"#
        try JSONDecoder().decode(NORegionalEnvironment.self,from:Data(nurseryJSON.utf8)).validate()
        let impossible=String(nurseryJSON).replacingOccurrences(of:#""iceNursery":false"#,with:#""iceNursery":true"#)
        XCTAssertThrowsError(try JSONDecoder().decode(NORegionalEnvironment.self,from:Data(impossible.utf8)).validate())
        let invalid=try JSONDecoder().decode(NORegionalEnvironment.self,from:Data(json.replacingOccurrences(of:"\"pressureBar\":61",with:"\"pressureBar\":1").utf8))
        XCTAssertThrowsError(try invalid.validate())
    }
}
