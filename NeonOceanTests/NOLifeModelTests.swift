import Foundation
import XCTest
@testable import NeonOcean_iOS

nonisolated final class NOLifeModelTests: XCTestCase {
    func testObserveHistoryCommandAndPage() throws {
        let uid="12345678-1234-4234-8234-123456789abc"
        let world=NOPopulationWorld(id:"legacy",epoch:2)
        let request=try NODeviceCommand.observeHistory(uuid:uid,world:world,snapshotId:3,offset:12,limit:12,kind:"all").encoded()
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:request) as? [String:Any])
        XCTAssertEqual(body["op"] as? String,"observe_history_v1")
        XCTAssertEqual(body["worldEpoch"] as? Int,2)
        XCTAssertThrowsError(try NODeviceCommand.observeHistory(uuid:uid,world:world,snapshotId:nil,offset:12,limit:12,kind:"all").encoded())
        let source=Data(#"{"available":true,"version":1,"scope":"retained_committed_simulation","uuid":"12345678-1234-4234-8234-123456789abc","kind":"all","snapshotId":3,"savedAt":100,"recovered":false,"worldId":"legacy","worldEpoch":2,"offset":0,"limit":12,"total":1,"nextOffset":null,"events":[{"kind":"creature.life.birth","sequence":1,"lifeTime":40}],"lifeClock":100,"simulationWindows":{"1":1,"7":1,"30":1},"historyComplete":false}"#.utf8)
        let page=try JSONDecoder().decode(NOObserveHistoryPage.self,from:source)
        XCTAssertEqual(try page.validate(uuid:uid,world:world,kind:"all",snapshot:3,offset:0,limit:12).id,3)
        XCTAssertThrowsError(try page.validate(uuid:uid,world:world,kind:"all",snapshot:4,offset:0,limit:12))
        XCTAssertThrowsError(try page.validate(uuid:uid,world:world,kind:"creature.life.rest",snapshot:3,offset:0,limit:12))
    }

    func testObserveSelectedBranchAndCrossWorldRoute() throws {
        let evidence=try JSONDecoder().decode(NOObserveArchive.DecisionEvidence.self,from:Data(#"{"scope":"selected_steering_branch","action":"surface","reason":"air_due","tick":42}"#.utf8))
        try evidence.validate(action:"surface")
        XCTAssertThrowsError(try evidence.validate(action:"feed"))
        let route=try JSONDecoder().decode(NOObserveArchive.MigrationRoute.self,from:Data(#"{"scope":"retained_committed_route","complete":false,"items":[{"ordinal":1,"sourceBiome":"atlantic_shelf","targetBiome":"arctic_shelf","recordedAt":1000,"reason":"manual"},{"ordinal":2,"sourceBiome":"arctic_shelf","targetBiome":"pacific_kelp","recordedAt":1100,"reason":"seasonal"}]}"#.utf8))
        try route.validate()
        let occurrence=try JSONDecoder().decode(NOObserveHistoryPage.RecordedCalendar.self,from:Data(#"{"timezone":"UTC","basis":"runtime_event_creation","asOf":1000,"known":1,"unknown":2,"counts":{"day":1,"week":1,"month":1}}"#.utf8))
        try occurrence.validate(total:3,savedAt:1000,expectedBasis:"runtime_event_creation")
        XCTAssertThrowsError(try occurrence.validate(total:3,savedAt:1000))
    }

    func testObserveRecordedCalendarBounds() throws {
        func decode(_ counts:[String:Int],known:Int=3,unknown:Int=2,zone:String="UTC") throws -> NOObserveHistoryPage.RecordedCalendar {
            let raw:[String:Any]=["timezone":zone,"basis":"first_retained_commit","asOf":1000,"known":known,"unknown":unknown,"counts":counts]
            return try JSONDecoder().decode(NOObserveHistoryPage.RecordedCalendar.self,from:JSONSerialization.data(withJSONObject:raw))
        }
        let valid=try decode(["day":1,"week":3,"month":2])
        try valid.validate(total:5,savedAt:1000)
        XCTAssertThrowsError(try valid.validate(total:5,savedAt:1001))
        XCTAssertThrowsError(try decode(["day":2,"week":1,"month":2]).validate(total:5,savedAt:1000))
        XCTAssertThrowsError(try decode(["day":1,"week":4,"month":2]).validate(total:5,savedAt:1000))
        XCTAssertThrowsError(try decode(["day":1,"week":3,"month":2],unknown:1).validate(total:5,savedAt:1000))
        XCTAssertThrowsError(try decode(["day":1,"week":3,"month":2],zone:"local").validate(total:5,savedAt:1000))
    }

    func testObserveGrowthAndLearningEvidence() throws {
        let raw=Data(#"{"scope":"retained_snapshot_samples","complete":false,"samples":[{"snapshotId":2,"savedAt":1000,"lifeClock":10,"ageSeconds":50,"stage":"juvenile","healthIndex":80,"growthFactor":0.7},{"snapshotId":3,"savedAt":1001,"lifeClock":11,"ageSeconds":60,"stage":"juvenile","healthIndex":79,"growthFactor":0.8}]}"#.utf8)
        let growth=try JSONDecoder().decode(NOObserveArchive.GrowthHistory.self,from:raw)
        try growth.validate(clock:11)
        XCTAssertEqual(growth.samples.last?.ageSeconds,60)
        XCTAssertThrowsError(try growth.validate(clock:10))
        var bad=try XCTUnwrap(JSONSerialization.jsonObject(with:raw) as? [String:Any])
        bad["samples"]=try XCTUnwrap(bad["samples"] as? [[String:Any]]).reversed().map{$0}
        let reverse=try JSONDecoder().decode(NOObserveArchive.GrowthHistory.self,from:JSONSerialization.data(withJSONObject:bad))
        XCTAssertThrowsError(try reverse.validate(clock:11))
        let memory=Data(#"{"scope":"retained_world_local_memory","complete":false,"items":[{"kind":"visit","retainedCount":8},{"kind":"food","retainedCount":2}]}"#.utf8)
        let learning=try JSONDecoder().decode(NOObserveArchive.Learning.self,from:memory)
        try learning.validate()
        for source in [
            #"{"scope":"retained_world_local_memory","complete":true,"items":[]}"#,
            #"{"scope":"retained_world_local_memory","complete":false,"items":[{"kind":"private","retainedCount":1}]}"#,
            #"{"scope":"retained_world_local_memory","complete":false,"items":[{"kind":"visit","retainedCount":2041}]}"#,
            #"{"scope":"retained_world_local_memory","complete":false,"items":[{"kind":"visit","retainedCount":1},{"kind":"visit","retainedCount":2}]}"#
        ] {
            let invalid=try JSONDecoder().decode(NOObserveArchive.Learning.self,from:Data(source.utf8))
            XCTAssertThrowsError(try invalid.validate())
        }
    }

    func testObserveLongitudinalGrowthBoundsAndLegacyCompatibility() throws {
        func decode(_ count:Int,scope:String="retained_committed_growth") throws -> NOObserveArchive.GrowthHistory {
            let samples:[[String:Any]]=(0..<count).map { i in
                ["snapshotId":i+1,"savedAt":1000+i,"lifeClock":i*3600,"ageSeconds":30+i*3600,"stage":"juvenile","healthIndex":80,"growthFactor":0.7]
            }
            let data=try JSONSerialization.data(withJSONObject:["scope":scope,"complete":false,"samples":samples])
            return try JSONDecoder().decode(NOObserveArchive.GrowthHistory.self,from:data)
        }
        let retained=try decode(12)
        try retained.validate(clock:40_000,longitudinal:true)
        XCTAssertEqual(retained.samples.count,12)
        XCTAssertThrowsError(try retained.validate(clock:40_000))
        XCTAssertThrowsError(try retained.validate(clock:1_000,longitudinal:true))
        XCTAssertThrowsError(try decode(13).validate(clock:50_000,longitudinal:true))
        let legacy=try decode(3,scope:"retained_snapshot_samples")
        try legacy.validate(clock:8_000)
        XCTAssertThrowsError(try legacy.validate(clock:8_000,longitudinal:true))
    }

    func testObserveArchiveSafeRetainedHistory() throws {
        let source=Data(#"{"version":1,"scope":"retained_committed_simulation","lifeClock":100,"state":"living","bornAt":null,"deathAt":null,"removedAt":null,"ageAtDeath":null,"arrivedFromWorld":false,"departedToWorld":false,"current":{"ageSeconds":50,"healthIndex":80,"stage":"juvenile","growthFactor":0.7},"events":[{"kind":"creature.life.milestone","sequence":1,"lifeTime":40}],"retainedTotal":1,"historyComplete":false}"#.utf8)
        let valid=try JSONDecoder().decode(NOObserveArchive.self,from:source)
        try valid.validate()
        XCTAssertEqual(valid.current?.growthFactor,0.7)
        let raw=try XCTUnwrap(JSONSerialization.jsonObject(with:source) as? [String:Any])
        for (key,value) in [("historyComplete",true as Any),("retainedTotal",0 as Any),("state","deceased" as Any),("events",[["kind":"creature.eco.strike","sequence":1,"lifeTime":40]] as Any)] {
            var bad=raw;bad[key]=value
            let decoded=try JSONDecoder().decode(NOObserveArchive.self,from:JSONSerialization.data(withJSONObject:bad))
            XCTAssertThrowsError(try decoded.validate())
        }
    }

    func testSharedMigrationHistoryUsesSeparateExperimentalScope() throws {
        let legacy=Data(#"{"version":1,"scope":"retained_committed_simulation","lifeClock":100,"state":"living","arrivedFromWorld":false,"departedToWorld":false,"events":[],"retainedTotal":0,"historyComplete":false}"#.utf8)
        let old=try JSONDecoder().decode(NOObserveArchive.self,from:legacy)
        try old.validate()
        XCTAssertNil(old.sharedMigrationHistory)
        var raw=try XCTUnwrap(JSONSerialization.jsonObject(with:legacy) as? [String:Any])
        let row:[String:Any]=["snapshotId":1,"direction":"arrival","recordedAt":1000,"lifeTime":20,"reason":"shared_offline"]
        let shared:[String:Any]=["scope":"disposable_shared_ownership_transfers","complete":false,"items":[row]]
        raw["sharedMigrationHistory"]=shared
        let archive=try JSONDecoder().decode(NOObserveArchive.self,from:JSONSerialization.data(withJSONObject:raw))
        try archive.validate()
        XCTAssertEqual(archive.sharedMigrationHistory?.items.first?.reason,"shared_offline")
        for patch in [["scope":"committed_local_ownership_transfers"] as [String:Any],["complete":true],["items":[row,row]],["items":[]]] {
            var invalid=shared
            for (key,value) in patch { invalid[key]=value }
            raw["sharedMigrationHistory"]=invalid
            let bad=try JSONDecoder().decode(NOObserveArchive.self,from:JSONSerialization.data(withJSONObject:raw))
            XCTAssertThrowsError(try bad.validate())
        }
        raw.removeValue(forKey:"sharedMigrationHistory")
        raw["migrationHistory"]=["scope":"committed_local_ownership_transfers","complete":false,"items":[row]] as [String:Any]
        let invalidLegacy=try JSONDecoder().decode(NOObserveArchive.self,from:JSONSerialization.data(withJSONObject:raw))
        XCTAssertThrowsError(try invalidLegacy.validate())
    }

    func testLifeSummaryAndHealthHistory() throws {
        let data=Data(#"{"stage":"subadult","ageScale":365,"reproductionScale":30,"remainingLow":100,"remainingHigh":200,"referenceKind":"representative","dietStage":"standard"}"#.utf8)
        let summary=try JSONDecoder().decode(NOLifeSummary.self,from:data)
        try summary.validate()
        XCTAssertEqual(summary.reproductionScale,30)
        let invalid=try JSONDecoder().decode(NOLifeSummary.self,from:Data(#"{"stage":"adult","ageScale":365,"reproductionScale":365,"remainingLow":100,"remainingHigh":200,"referenceKind":"representative","dietStage":"standard"}"#.utf8))
        XCTAssertThrowsError(try invalid.validate())
        let health=try JSONDecoder().decode(NOHealthHistory.self,from:Data(#"{"damage":{"heat":12,"hypoxia":8},"burden":{"heat":10,"hypoxia":5},"recovery":2,"last":"hypoxia"}"#.utf8))
        try health.validate()
        XCTAssertEqual(health.primaryRisk,"heat")
    }
    func testStageDietProvenanceAndPools() throws {
        let data=Data(#"{"stage":"subadult","ageScale":365,"reproductionScale":30,"remainingLow":100,"remainingHigh":200,"referenceKind":"species_model","dietStage":"juvenile_mixed","ageEvidence":"game_approximation","dietEvidence":"stage_proxy","temperatureEvidence":"game_approximation","stageFoodStocks":["forage","krill"],"stageHuntAllowed":true}"#.utf8)
        let value=try JSONDecoder().decode(NOLifeSummary.self,from:data)
        try value.validate()
        XCTAssertEqual(value.stageFoodStocks,["forage","krill"])
        XCTAssertEqual(value.stageHuntAllowed,true)
        var raw=try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
        for (key,bad) in [("ageEvidence","verified_all" as Any),("temperatureEvidence","exact" as Any),("dietEvidence","unknown" as Any),("stageFoodStocks",["zoo","zoo"] as Any),("stageFoodStocks",["unknown"] as Any)] {
            var candidate=raw;candidate[key]=bad
            let invalid=try JSONDecoder().decode(NOLifeSummary.self,from:JSONSerialization.data(withJSONObject:candidate))
            XCTAssertThrowsError(try invalid.validate())
        }
        for key in ["ageEvidence","dietEvidence","temperatureEvidence","stageFoodStocks","stageHuntAllowed"] { raw.removeValue(forKey:key) }
        let legacy=try JSONDecoder().decode(NOLifeSummary.self,from:JSONSerialization.data(withJSONObject:raw))
        try legacy.validate()
        XCTAssertNil(legacy.stageFoodStocks)
    }
    func testMilkDependencySummary() throws {
        let data=Data(#"{"stage":"juvenile","ageScale":1,"reproductionScale":1,"remainingLow":100,"remainingHigh":200,"referenceKind":"species_model","dietStage":"juvenile_mixed","stageFoodStocks":[],"stageHuntAllowed":false,"milkDependent":true}"#.utf8)
        let value=try JSONDecoder().decode(NOLifeSummary.self,from:data)
        try value.validate()
        XCTAssertEqual(value.milkDependent,true)
        var raw=try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
        raw["stageHuntAllowed"]=true
        let invalid=try JSONDecoder().decode(NOLifeSummary.self,from:JSONSerialization.data(withJSONObject:raw))
        XCTAssertThrowsError(try invalid.validate())
        raw.removeValue(forKey:"milkDependent")
        let legacy=try JSONDecoder().decode(NOLifeSummary.self,from:JSONSerialization.data(withJSONObject:raw))
        try legacy.validate()
        XCTAssertNil(legacy.milkDependent)
    }
    func testNursingTransitionSummary() throws {
        let data=Data(#"{"stage":"juvenile","ageScale":1,"reproductionScale":1,"remainingLow":100,"remainingHigh":200,"referenceKind":"species_model","dietStage":"juvenile_mixed","stageFoodStocks":["krill"],"stageHuntAllowed":true,"milkDependent":false,"nursingFraction":0.5}"#.utf8)
        let mixed=try JSONDecoder().decode(NOLifeSummary.self,from:data)
        try mixed.validate()
        XCTAssertEqual(mixed.nursingFraction,0.5)
        let raw=try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
        for (key,value) in [("nursingFraction",1 as Any),("nursingFraction",-0.1 as Any),("nursingFraction",1.1 as Any),("stage","adult" as Any)] {
            var bad=raw; bad[key]=value
            let decoded=try JSONDecoder().decode(NOLifeSummary.self,from:JSONSerialization.data(withJSONObject:bad))
            XCTAssertThrowsError(try decoded.validate())
        }
        var legacy=raw;legacy.removeValue(forKey:"nursingFraction")
        let old=try JSONDecoder().decode(NOLifeSummary.self,from:JSONSerialization.data(withJSONObject:legacy))
        try old.validate()
        XCTAssertNil(old.nursingFraction)
    }
    func testReproductionStrategyCompatibility() throws {
        let raw = #"{"stage":"adult","ageScale":1,"reproductionScale":1,"remainingLow":100,"remainingHigh":200,"referenceKind":"species_model","dietStage":"standard"}"#
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String:Any])
        let old = try JSONDecoder().decode(NOLifeSummary.self, from: JSONSerialization.data(withJSONObject: json))
        try old.validate()
        XCTAssertNil(old.reproductionStrategy)
        for strategy in ["egg","live","bud","male_brood","aplacental_live_birth","aplacental_histotrophy","egg_ice_seasonal"] {
            json["reproductionStrategy"] = strategy
            let decoded = try JSONDecoder().decode(NOLifeSummary.self, from: JSONSerialization.data(withJSONObject: json))
            try decoded.validate()
            XCTAssertEqual(decoded.reproductionStrategy,strategy)
        }
        json["reproductionEvidence"] = "game_approximation"
        let documented = try JSONDecoder().decode(NOLifeSummary.self, from: JSONSerialization.data(withJSONObject: json))
        try documented.validate()
        XCTAssertEqual(documented.reproductionEvidence,"game_approximation")
        json["reproductionStrategy"] = "invented"
        let invalid = try JSONDecoder().decode(NOLifeSummary.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertThrowsError(try invalid.validate())
    }
    func testCompanionAlbumPage() throws {
        let data=Data(#"{"available":true,"snapshotId":9,"savedAt":1000,"recovered":false,"worldId":"legacy","worldEpoch":5,"total":1,"offset":0,"items":[{"uuid":"12345678-1234-4234-8234-123456789abc","species":"blue_whale","name":"Blue","state":"deceased"}]}"#.utf8)
        let page=try JSONDecoder().decode(NOCompanionPage.self,from:data)
        XCTAssertEqual(try page.validate(offset:0)?.world?.epoch,5)
        XCTAssertEqual(page.items?.first?.state,"deceased")
        XCTAssertThrowsError(try page.validate(offset:1))
    }
    func testSnapshotIdentityIncludesWorldEpoch() throws {
        let a=try NOLifeStamp(id:1,savedAt:100,recovered:false,worldId:"legacy",worldEpoch:3)
        let b=try NOLifeStamp(id:1,savedAt:100,recovered:false,worldId:"legacy",worldEpoch:4)
        XCTAssertNotEqual(a,b)
        XCTAssertThrowsError(try NOLifeStamp(id:1,savedAt:100,recovered:false,worldId:"legacy"))
        let old=try NOLifeStamp(id:1,savedAt:100,recovered:false)
        XCTAssertNil(old.world)
    }

    let first = "12345678-1234-4567-89ab-123456789abc"
    let second = "12345678-1234-4567-89ab-123456789abd"

    private func page(_ snapshot: Int, offset: Int, total: Int, ids: [String]) throws -> NOCreaturePage {
        let rows = ids.map { #"{"uuid":"\#($0)","species":"neon_fish","sex":"male","age":12.5,"stage":"juvenile","health":99,"generation":0,"protected":false}"# }.joined(separator: ",")
        return try JSONDecoder().decode(NOCreaturePage.self, from: Data(#"{"available":true,"snapshotId":\#(snapshot),"savedAt":1000.0,"recovered":false,"offset":\#(offset),"total":\#(total),"items":[\#(rows)]}"#.utf8))
    }
    func testVisualProtocolAndBundledCoverage() throws {
        let raw = ##"{"revision":2,"shape":"penguin","color":"#12abEF","scale":0.8,"growth":0.45,"appearance":{"pattern":"spots","accent":"#123456","finColor":"#ffffff"}}"##
        let v = try JSONDecoder().decode(NOCreatureVisual.self,from:Data(raw.utf8))
        try v.validate()
        XCTAssertEqual(v.shape,"penguin")
        for (old,new) in [("penguin","missing"),("0.45","100"),("spots","script"),("2,","3,")] {
            let invalid = try JSONDecoder().decode(NOCreatureVisual.self,from:Data(raw.replacingOccurrences(of:old,with:new).utf8))
            XCTAssertThrowsError(try invalid.validate())
        }
        guard let root = ProcessInfo.processInfo.environment["NEON_VISUAL_RESOURCE_ROOT"] else { return }
        let folder = URL(fileURLWithPath:root)
        let poses = try JSONDecoder().decode(NOSharedPoseCatalog.self,from:Data(contentsOf:folder.appendingPathComponent("creature_poses_v2.json")))
        try poses.validate()
        XCTAssertEqual(poses.shapes.count,45)
        let catalog = try JSONDecoder().decode(NOSpeciesVisualCatalog.self,from:Data(contentsOf:folder.appendingPathComponent("species_visual_v2.json")))
        try catalog.validate()
        XCTAssertEqual(catalog.species.count,120)
        XCTAssertEqual(catalog.species["emperor_penguin"]?.shape,"penguin")
        XCTAssertEqual(catalog.species["blue_whale"]?.shape,"whale")
    }
    func testEducationCoverageAndScope() throws {
        guard let root = ProcessInfo.processInfo.environment["NEON_VISUAL_RESOURCE_ROOT"] else { return }
        let folder = URL(fileURLWithPath:root)
        let visual = try JSONDecoder().decode(NOSpeciesVisualCatalog.self,from:Data(contentsOf:folder.appendingPathComponent("species_visual_v2.json")))
        let bytes = try Data(contentsOf:folder.appendingPathComponent("species_education_v1.json"))
        let catalog = try JSONDecoder().decode(NOEducationCatalog.self,from:bytes)
        try catalog.validate(expectedIDs:Set(visual.species.keys))
        XCTAssertEqual(catalog.entries.count,120)
        XCTAssertEqual(catalog.entries.values.filter{$0.kind == .species}.count,79)
        XCTAssertEqual(catalog.entries.values.filter{$0.kind == .group}.count,41)
        XCTAssertEqual(catalog.entries.values.filter{$0.facts?["conservation"] != nil}.count,14)
        XCTAssertEqual(catalog.entries["blue_whale"]?.scientificName,"Balaenoptera musculus")
        XCTAssertEqual(catalog.entries["humphead_wrasse"]?.scientificName,"Cheilinus undulatus")
        XCTAssertTrue(catalog.entries["humphead_wrasse"]?.facts?["conservation"]?["en"]?.contains("Endangered") ?? false)
        XCTAssertTrue(catalog.entries["northern_shrimp"]?.facts?["conservation"]?["en"]?.contains("2028") ?? false)
        XCTAssertEqual(catalog.entries["reef_manta_ray"]?.scientificName,"Mobula alfredi")
        XCTAssertEqual(catalog.entries["emperor_penguin"]?.group,"penguin")
        XCTAssertEqual(catalog.entries["common_octopus"]?.kind,.group)
        XCTAssertEqual(catalog.entries["crown_of_thorns"]?.kind,.group)
        XCTAssertNotNil(catalog.entries["common_octopus"]?.scopeNote)
        XCTAssertTrue(catalog.entries["whale_shark"]?.facts?["conservation"]?["en"]?.contains("IUCN") ?? false)
        for entry in catalog.entries.values where entry.kind == .species {
            let facts = entry.facts ?? [:]
            let citations = entry.factSources ?? [:]
            XCTAssertNotNil(entry.taxonomySource)
            XCTAssertEqual(Set(citations.keys),Set(facts.keys))
            XCTAssertTrue(citations.values.allSatisfy{!$0.isEmpty})
        }
        XCTAssertNil(catalog.entries["neon_fish"]?.scientificName)
        XCTAssertNil(catalog.entries["fish_custom_test"])
        XCTAssertEqual(NOEducationCatalog.localized(["en":"English","zh-Hans":"简体","zh-Hant":"繁體"],language:"zh-HK"),"繁體")
        XCTAssertEqual(NOEducationCatalog.localized(["en":"English","zh-Hans":"简体","zh-Hant":"繁體"],language:"zh-CN"),"简体")
        XCTAssertThrowsError(try catalog.validate(expectedIDs:["blue_whale"]))
        let altered = try JSONDecoder().decode(NOEducationCatalog.self,from:Data(String(decoding:bytes,as:UTF8.self).replacingOccurrences(of:"https://www.fisheries.noaa.gov/",with:"https://example.com/").utf8))
        XCTAssertThrowsError(try altered.validate())
    }
    func testBundledRelationshipGraph() throws {
        let graph = try XCTUnwrap(NOLifeRelationshipGraph.bundled)
        try graph.validate()
        XCTAssertEqual(graph.model,"curated_gameplay_approximation")
        XCTAssertEqual(graph.diet.count,120)
        XCTAssertEqual(graph.diet.values.reduce(0) { $0 + $1.count },1750)
        let exclusions: [String: [String]] = ["sperm_whale":["seychelles_anemonefish","regal_angelfish","moorish_idol","humphead_wrasse","longnose_butterflyfish","queen_angelfish","stoplight_parrotfish"],"humpback_whale":["seychelles_anemonefish"],"walrus":["queen_conch","giant_clam"],"sea_otter":["queen_conch","giant_clam"],"whale_shark":["arctic_copepod","antarctic_krill","crystal_krill"],"reef_manta_ray":["arctic_copepod","antarctic_krill","crystal_krill"],"oceanic_manta":["arctic_copepod","antarctic_krill","crystal_krill"],"north_atlantic_right_whale":["antarctic_krill","crystal_krill"],"bowhead_whale":["antarctic_krill","crystal_krill"]]
        for (predator, prey) in exclusions {
            XCTAssertTrue(Set(graph.diet[predator,default:[]]).isDisjoint(with:prey))
        }
        XCTAssertTrue(graph.diet["humpback_whale",default:[]].contains("pacific_sardine"))
        XCTAssertTrue(graph.diet["sperm_whale",default:[]].contains("giant_squid"))
        XCTAssertTrue(graph.diet["whale_shark",default:[]].contains("krill"))
        for predator in ["greenland_shark","beluga","narwhal","emperor_penguin","adelie_penguin","chinstrap_penguin","gentoo_penguin","leopard_seal","southern_elephant_seal"] {
            let prey = Set(graph.diet[predator,default:[]])
            XCTAssertTrue(prey.isDisjoint(with:["seychelles_anemonefish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","longnose_butterflyfish","queen_angelfish","stoplight_parrotfish"]))
        }
        XCTAssertTrue(graph.diet["beluga",default:[]].contains("arctic_cod"))
        XCTAssertTrue(graph.diet["greenland_shark",default:[]].contains("atlantic_cod"))
        XCTAssertFalse(graph.diet["sperm_whale",default:[]].contains("powder_blue_tang"))
        XCTAssertEqual(graph.diet["crown_of_thorns"],["coral"])
        XCTAssertTrue(graph.diet["humphead_wrasse",default:[]].contains("crown_of_thorns"))
        XCTAssertEqual(graph.diet["blue_whale"],["krill","antarctic_krill","crystal_krill"])
        XCTAssertEqual(graph.diet["phytoplankton"],[])
        XCTAssertNil(graph.diet["fish_custom_test"])
        XCTAssertTrue(graph.reverseDiet()["antarctic_krill"]?.contains("blue_whale") ?? false)
        XCTAssertTrue(graph.partners(graph.mutualism,species:"clownfish").contains("sea_anemone"))
        XCTAssertTrue(graph.defense["humpback_whale"]?.contains("orca") ?? false)
        XCTAssertThrowsError(try graph.validate(expectedIDs:["blue_whale"]))
        if let root = ProcessInfo.processInfo.environment["NEON_VISUAL_RESOURCE_ROOT"] {
            let bytes = try Data(contentsOf:URL(fileURLWithPath:root).appendingPathComponent("species_visual_v2.json"))
            let visual = try JSONDecoder().decode(NOSpeciesVisualCatalog.self,from:bytes)
            try graph.validate(expectedIDs:Set(visual.species.keys))
        }
    }
    func testCommittedRelationshipScopeCompatibility() throws {
        let graph = try XCTUnwrap(NOLifeRelationshipGraph.bundled)
        let blob = NOLifeRelationshipGraph.sourceBlob
        func scope(_ ids: [String], biome: String = "southern_ice", revision: Int = 1, source: String? = nil) throws -> NOLifeRelationshipScope {
            let object: [String:Any] = ["schemaVersion":1,"revision":revision,
                "sourceBlob":source ?? blob,"biomeId":biome,"speciesIds":ids]
            return try JSONDecoder().decode(NOLifeRelationshipScope.self,from:JSONSerialization.data(withJSONObject:object))
        }
        let first = try scope(["blue_whale","antarctic_krill"])
        try first.validate(species:"blue_whale")
        let members = try XCTUnwrap(first.compatibleMembers(graph:graph,species:"blue_whale"))
        XCTAssertEqual(Set(graph.diet["blue_whale"] ?? []).intersection(members),["antarctic_krill"])
        let second = try scope(["blue_whale","orca"],biome:"pacific_kelp")
        XCTAssertEqual(second.compatibleMembers(graph:graph,species:"blue_whale"),["blue_whale","orca"])
        XCTAssertNil(try scope(["blue_whale"],revision:2).compatibleMembers(graph:graph,species:"blue_whale"))
        XCTAssertNil(try scope(["blue_whale"],source:String(repeating:"0",count:40)).compatibleMembers(graph:graph,species:"blue_whale"))
        XCTAssertNil(try scope(["blue_whale","fish_custom_test"]).compatibleMembers(graph:graph,species:"blue_whale"))
        XCTAssertThrowsError(try scope(["blue_whale","blue_whale"]).validate(species:"blue_whale"))
        XCTAssertThrowsError(try scope(["orca"]).validate(species:"blue_whale"))
        XCTAssertThrowsError(try scope(["blue_whale"],biome:"unknown").validate(species:"blue_whale"))
    }
    func testConsistentPages() throws {
        var list = NOCreatureList()
        try list.append(page(1, offset: 0,total: 2,ids:[first]), requestedOffset: 0, limit: 1)
        XCTAssertTrue(list.hasMore)
        try list.append(page(1,offset:1,total:2,ids:[second]), requestedOffset: 1, limit: 1)
        XCTAssertEqual(list.rows.map(\.uuid), [first,second])
        XCTAssertFalse(list.hasMore)
    }
    func testSnapshotChangedDoesNotMixPages() throws {
        var list = NOCreatureList()
        try list.append(page(1,offset:0,total:2,ids:[first]),requestedOffset:0,limit:1)
        XCTAssertThrowsError(try list.append(page(2,offset:1,total:2,ids:[second]),requestedOffset:1,limit:1)) {
            XCTAssertEqual($0 as? NOLifeFailure,.snapshotChanged)
        }
        XCTAssertEqual(list.rows.count,1)
        XCTAssertEqual(list.stamp?.id,1)
    }
    func testDuplicateAndWrongOffsetRejected() throws {
        var list = NOCreatureList()
        try list.append(page(1,offset:0,total:2,ids:[first]),requestedOffset:0,limit:1)
        XCTAssertThrowsError(try list.append(page(1,offset:1,total:2,ids:[first.uppercased()]),requestedOffset:1,limit:1))
        XCTAssertThrowsError(try list.append(page(1,offset:0,total:2,ids:[second]),requestedOffset:1,limit:1))
        XCTAssertEqual(list.rows.count,1)
    }
    func testUnavailableVersusEmpty() throws {
        var list = NOCreatureList()
        let missing = try JSONDecoder().decode(NOCreaturePage.self,from:Data(#"{"available":false}"#.utf8))
        try list.append(missing,requestedOffset:0,limit:10)
        XCTAssertTrue(list.unavailable)
        XCTAssertNil(list.total)
        try list.append(page(1,offset:0,total:0,ids:[]),requestedOffset:0,limit:10)
        XCTAssertFalse(list.unavailable)
        XCTAssertEqual(list.total,0)
    }
    func testLineageNullAndSimulationClock() throws {
        let json = #"{"available":true,"snapshotId":1,"savedAt":1000,"recovered":false,"record":{"uuid":"\#(first)","species_id":"neon_fish","parents":[],"children":["\#(second)"],"generation":0,"born_at":null,"death_at":12,"death_cause":"age","sex":"male","genome":{"hue":0,"size":1,"speed":1,"boldness":0.5,"mutated":false}}}"#
        let env = try JSONDecoder().decode(NOLifeRecordEnvelope<NOLineageRecord>.self,from:Data(json.utf8))
        let record = try XCTUnwrap(env.record)
        try record.validate(id:first)
        XCTAssertNil(record.bornAt)
        XCTAssertEqual(record.deathAt,12)
        XCTAssertEqual(record.children,[second])
        XCTAssertThrowsError(try record.validate(id:second))
        let missing = try JSONDecoder().decode(NOLifeRecordEnvelope<NOLineageRecord>.self,from:Data(#"{"available":true,"snapshotId":1,"savedAt":1000,"recovered":false,"record":null}"#.utf8))
        XCTAssertNil(missing.record)
        XCTAssertNotNil(try missing.stamp())
    }
    func testSelfReferenceAndMalformedUUID() {
        XCTAssertFalse(NOLifeValidation.ids([first.uppercased()],max:2,excluding:first))
        XCTAssertFalse(NOLifeValidation.ids([second,second.uppercased()],max:2,excluding:first))
        XCTAssertFalse(NOLifeValidation.validID("not-a-uuid"))
        XCTAssertFalse(NOLifeValidation.score(101))
        XCTAssertFalse(NOLifeValidation.time(-1))
    }

    func testIndividualWireKeysAndValidation() throws {
        let json = #"{"uuid":"\#(first)","spec":{"id":"neon_fish","shape":"fish","food":["flake"],"school":true},"sex":"male","age_seconds":12.5,"stage":"juvenile","health":99,"generation":1,"protected":false,"energy":80,"stress":4,"satiety":60,"parents":["\#(second)"],"genome":{"hue":0,"size":1,"speed":1,"boldness":0.5,"mutated":false},"personality":{"aggression":0.2,"territoriality":0.1,"sociability":0.8,"parental_care":0.2},"partner_uuid":"","brooding":false,"resting":false,"action":"cruise","pos":{"$vec2":[120.5,300]}}"#
        let record = try JSONDecoder().decode(NOIndividual.self, from: Data(json.utf8))
        try record.validate(id: first)
        XCTAssertEqual(record.ageSeconds, 12.5)
        XCTAssertEqual(record.personality.parentalCare, 0.2)
        XCTAssertEqual(record.pos.coordinates, [120.5,300])
        XCTAssertNil(record.relationshipScope)
        XCTAssertNil(record.thermalAcclimation)
        var thermalWire = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(json.utf8)) as? [String:Any])
        thermalWire["thermal_acclimation"] = -0.75
        let acclimated = try JSONDecoder().decode(NOIndividual.self,from:JSONSerialization.data(withJSONObject:thermalWire))
        try acclimated.validate(id:first)
        XCTAssertEqual(acclimated.thermalAcclimation,-0.75)
        thermalWire["thermal_acclimation"] = 1.6
        let invalidThermal = try JSONDecoder().decode(NOIndividual.self,from:JSONSerialization.data(withJSONObject:thermalWire))
        XCTAssertThrowsError(try invalidThermal.validate(id:first))
        var wire = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(json.utf8)) as? [String:Any])
        wire["relationshipScope"] = ["schemaVersion":1,"revision":1,"sourceBlob":NOLifeRelationshipGraph.sourceBlob,
                                     "biomeId":"legacy","speciesIds":["neon_fish","orca"]]
        let scoped = try JSONDecoder().decode(NOIndividual.self,from:JSONSerialization.data(withJSONObject:wire))
        try scoped.validate(id:first)
        XCTAssertEqual(scoped.relationshipScope?.speciesIds,["neon_fish","orca"])
        wire["relationshipScope"] = ["schemaVersion":1,"revision":1,"sourceBlob":NOLifeRelationshipGraph.sourceBlob,
                                     "biomeId":"legacy","speciesIds":["orca"]]
        let malformed = try JSONDecoder().decode(NOIndividual.self,from:JSONSerialization.data(withJSONObject:wire))
        XCTAssertThrowsError(try malformed.validate(id:first))

        XCTAssertThrowsError(try record.validate(id: second))
        let invalid = try JSONDecoder().decode(NOIndividual.self, from: Data(json.replacingOccurrences(of: "\"health\":99", with: "\"health\":101").utf8))
        XCTAssertThrowsError(try invalid.validate(id: first))
    }
}
