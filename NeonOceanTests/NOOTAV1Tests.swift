import Foundation
import XCTest
@testable import NeonOcean_iOS

nonisolated final class NOOTAV1Tests: XCTestCase {
    let id: UInt32 = 0x12345678
    func testCreatorAuthorizationFrames() throws {
        let key = Data((1...32).map(UInt8.init))
        let frames = try NOResourceV1.creatorFrames(id:1,key:key,writeLength:20)
        XCTAssertEqual(frames.map(\.count),[20,20,13,6])
        XCTAssertEqual(frames.dropLast().map { Array($0)[6] },[0,13,26])
        XCTAssertEqual(Data(frames.dropLast().flatMap { $0.dropFirst(7) }),key)
        XCTAssertEqual(Array(frames.last!),[1,26,1,0,0,0])
        XCTAssertEqual(Array(try NOResourceV1.creatorRevoke(id:1)),[1,27,1,0,0,0])
        XCTAssertThrowsError(try NOResourceV1.creatorFrames(id:1,key:Data(repeating:0,count:32),writeLength:20))
        XCTAssertThrowsError(try NOResourceV1.creatorFrames(id:1,key:key,writeLength:7))
        let auth = NOCreatorAuthorization(supported:true,fingerprint:String(repeating:"a",count:64),officialKey:false)
        XCTAssertNoThrow(try auth.validate())
        XCTAssertThrowsError(try NOCreatorAuthorization(supported:true,fingerprint:"bad",officialKey:false).validate())
    }
    func testResourceGoldenFrames() throws {
        XCTAssertEqual(try NOResourceV1.begin(id:id,size:100),Data([1,16,0x78,0x56,0x34,0x12,100,0,0,0]))
        XCTAssertEqual(try NOResourceV1.fragment(id:id,offset:0,bytes:Data([1,2,3]),writeLength:20),
                       Data([1,17,0x78,0x56,0x34,0x12,0,0,0,0,1,2,3]))
        XCTAssertEqual(try NOResourceV1.simple(.query,id:id),Data([1,18,0x78,0x56,0x34,0x12]))
        for (op,raw) in [(NOResourceV1.Opcode.verify,19),(.install,20),(.cancel,21)] {
            XCTAssertEqual(try NOResourceV1.simple(op,id:id),Data([1,UInt8(raw),0x78,0x56,0x34,0x12]))
        }
    }
    func testFragmentLimits() throws {
        XCTAssertEqual(try NOResourceV1.fragmentLimit(20),10)
        XCTAssertEqual(try NOResourceV1.fragmentLimit(512),170)
        XCTAssertThrowsError(try NOResourceV1.fragmentLimit(10))
        XCTAssertThrowsError(try NOResourceV1.begin(id:id,size:262145))
        XCTAssertThrowsError(try NOResourceV1.begin(id:0,size:1))
        XCTAssertThrowsError(try NOResourceV1.fragment(id:id,offset:262143,bytes:Data([1,2]),writeLength:20))
    }
    func testAckAndDurableOffset() throws {
        let raw = Data([1,144,0x78,0x56,0x34,0x12,0,1,3,0,0,0,100,0,0,0])
        guard case .ack(let a) = try NOResourceV1.decode(raw,id:id) else { return XCTFail("ACK") }
        XCTAssertEqual(a.offset,3); XCTAssertEqual(a.size,100); XCTAssertEqual(a.phase,.receiving)
        XCTAssertNoThrow(try a.checked(size:100))
        XCTAssertThrowsError(try a.checked(size:101))
        XCTAssertThrowsError(try NOResourceV1.decode(raw,id:1))
        var bad = raw; bad[8] = 101
        XCTAssertThrowsError(try NOResourceV1.decode(bad,id:id))
        bad = raw; bad[7] = 3
        XCTAssertThrowsError(try NOResourceV1.decode(bad,id:id))
    }
    func testCatalogAssembly() throws {
        var a = NOResourceV1.CatalogAssembly(id:id)
        let first = Data([1,145,0x78,0x56,0x34,0x12,12,0,0,0] + Array(0..<10))
        let last = Data([1,145,0x78,0x56,0x34,0x12,12,0,10,0,10,11])
        try a.append(NOResourceV1.decode(first,id:id))
        XCTAssertFalse(a.complete)
        XCTAssertThrowsError(try a.append(NOResourceV1.decode(first,id:id)))
        try a.append(NOResourceV1.decode(last,id:id))
        XCTAssertTrue(a.complete); XCTAssertEqual(a.bytes,Data(0..<12))
    }
    func testVersionAndSelection() throws {
        let key = Data([0,1,2,3,4,5,6,7])
        let v = try NOResourceVersion("1.2.3")
        XCTAssertTrue(try NOResourceVersion("1.10.0") > NOResourceVersion("1.2.9"))
        XCTAssertEqual(try NOResourceV1.selectCatalog(id:id,key:key,version:v),
                       Data([1,24,0x78,0x56,0x34,0x12,0,1,2,3,4,5,6,7,1,0,2,0,3,0]))
        XCTAssertEqual(try NOResourceV1.selectCatalog(id:id,key:key,version:nil).suffix(6),Data(repeating:255,count:6))
        for bad in ["01.0.0","1.2","1.0.65536","65535.65535.65535","1.-1.0","1.0.0\n"] {
            XCTAssertThrowsError(try NOResourceVersion(bad))
        }
    }
    func testCatalogNamespacesAndBounds() throws {
        let bytes = Data(#"{"revision":3,"species":[{"id":"custom_a","key":"0123456789abcdef","active":"1.0.0","versions":["1.0.0"]}],"scenes":[{"id":"custom_a","key":"abcdef0123456789","active":null,"versions":["2.0.0"]}]}"#.utf8)
        let c = try JSONDecoder().decode(NOResourceCatalog.self,from:bytes)
        try c.validate()
        XCTAssertEqual(try c.species[0].keyBytes(),Data([1,35,69,103,137,171,205,239]))
        XCTAssertNil(c.scenes?.first?.active)
        let duplicate = Data(String(decoding:bytes,as:UTF8.self).replacingOccurrences(of:"abcdef0123456789",with:"0123456789abcdef").utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(NOResourceCatalog.self,from:duplicate).validate())
    }
    func testRegionalResourceCatalogCompatibility() throws {
        let modern = Data(#"{"revision":4,"engineVersion":"1.3.0","species":[{"id":"blue_whale","key":"0123456789abcdef","active":"1.0.0","versions":["1.0.0"],"shadowed":true}]}"#.utf8)
        let decoded = try JSONDecoder().decode(NOResourceCatalog.self,from:modern)
        try decoded.validate()
        XCTAssertEqual(decoded.engineVersion,"1.3.0")
        XCTAssertFalse(decoded.species[0].canActivate)
        let legacy = Data(#"{"revision":3,"species":[{"id":"custom_a","key":"0123456789abcdef","active":null,"versions":["1.0.0"]}]}"#.utf8)
        let old = try JSONDecoder().decode(NOResourceCatalog.self,from:legacy)
        try old.validate()
        XCTAssertNil(old.engineVersion)
        XCTAssertTrue(old.species[0].canActivate)
        let bad = Data(String(decoding:modern,as:UTF8.self).replacingOccurrences(of:"1.3.0",with:"1.3.65536").utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(NOResourceCatalog.self,from:bad).validate())
    }
    func testResourceCapabilitiesAndRegionalHabitat() throws {
        let modern = Data(#"{"revision":5,"engineVersion":"1.4.0","species":[],"capabilities":{"revision":1,"packSchemas":[1],"maxArchive":262144,"maxVersions":4,"features":["creature","regionalHabitat"]}}"#.utf8)
        let catalog = try JSONDecoder().decode(NOResourceCatalog.self,from:modern)
        try catalog.validate()
        XCTAssertTrue(catalog.supportsRegionalHabitat)
        let old = Data(#"{"revision":4,"engineVersion":"1.3.0","species":[]}"#.utf8)
        let legacy = try JSONDecoder().decode(NOResourceCatalog.self,from:old)
        try legacy.validate()
        XCTAssertFalse(legacy.supportsRegionalHabitat)
        let bad = Data(String(decoding:modern,as:UTF8.self).replacingOccurrences(of:"1.4.0",with:"1.3.0").utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(NOResourceCatalog.self,from:bad).validate())
        let habitat = NORegionalResourceHabitat(biomes:["pacific_reef"],temperatureC:[20,30],salinityPSU:[30,40],depthMeters:[0,100])
        try habitat.validate()
        XCTAssertThrowsError(try NORegionalResourceHabitat(biomes:["legacy"],temperatureC:[20,30],salinityPSU:[30,40],depthMeters:[0,100]).validate())
        XCTAssertThrowsError(try NORegionalResourceHabitat(biomes:["pacific_reef"],temperatureC:[30,20],salinityPSU:[30,40],depthMeters:[0,100]).validate())
    }
    func testRegionalTrophicContract() throws {
        let trophic = NORegionalResourceTrophic(role:"consumer",stocks:["zoo"],prey:["shrimp"])
        try trophic.validate(id:"custom_fish",shape:"fish",food:["flake"],dependencies:[:])
        XCTAssertThrowsError(try trophic.validate(id:"shrimp",shape:"fish",food:["flake"],dependencies:[:]))
        XCTAssertThrowsError(try NORegionalResourceTrophic(role:"producer",stocks:["zoo"],prey:[]).validate(id:"custom",shape:"phyto",food:[],dependencies:[:]))
        let raw = Data(#"{"revision":6,"engineVersion":"1.5.0","species":[],"capabilities":{"revision":1,"packSchemas":[1],"maxArchive":262144,"maxVersions":4,"features":["regionalHabitat","regionalFoodWeb"]}}"#.utf8)
        let value = try JSONDecoder().decode(NOResourceCatalog.self,from:raw)
        try value.validate()
        XCTAssertTrue(value.supportsRegionalFoodWeb)
        let bad = Data(String(decoding:raw,as:UTF8.self).replacingOccurrences(of:"1.5.0",with:"1.4.0").utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(NOResourceCatalog.self,from:bad).validate())
    }
    func testV2AuthoredProfilesAndCapabilities() throws {
        let raw = Data(#"{"revision":7,"engineVersion":"2.0.0","species":[],"capabilities":{"revision":1,"packSchemas":[1,2],"maxArchive":262144,"maxVersions":4,"features":["authoredLifecycle","authoredReproduction","authoredBehavior","authoredDiveInterval"]}}"#.utf8)
        let value = try JSONDecoder().decode(NOResourceCatalog.self,from:raw)
        try value.validate()
        XCTAssertTrue(value.supportsAuthoredProfiles)
        let bad = Data(String(decoding:raw,as:UTF8.self).replacingOccurrences(of:"[1,2]",with:"[1]").utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(NOResourceCatalog.self,from:bad).validate())
        let object: [String:Any] = [
            "lifecycle":["maturityDays":30,"lifespanDays":365,"gestationDays":3,"interBirthDays":30],
            "reproduction":["kind":"egg","habitat":"water","offspring":[1,3],"parentalCare":0.4,"singleEpisode":false,"protandry":false],
            "behavior":["aggression":0.2,"territoriality":0.8]
        ]
        try NOResourceProfilesV2.validate(object,shape:"fish")
        var invalid=object
        invalid["behavior"]=["aggression":2,"territoriality":0]
        XCTAssertThrowsError(try NOResourceProfilesV2.validate(invalid,shape:"fish"))
        invalid=object
        invalid.removeValue(forKey:"lifecycle")
        XCTAssertThrowsError(try NOResourceProfilesV2.validate(invalid,shape:"fish"))
        XCTAssertThrowsError(try NOResourceProfilesV2.validate(["physiology":["diveSeconds":45]],shape:"fish"))
        try NOResourceProfilesV2.validate(["physiology":["diveSeconds":45]],shape:"dolphin")
    }
    func testV2ExtendedProfiles() throws {
        let valid: [String:Any] = [
            "id":"custom_fish","school":true,
            "genetics":["mutationRate":0.04,"mutationStrength":0.5,"protogyny":false],
            "social":["mutualists":["sea_anemone"],"cooperativeHunt":false],
            "migration":["localSeasonal":false],
            "metabolism":["rateFactor":1.25,"assimilation":0.6,"excretionSeconds":90]
        ]
        try NOResourceProfilesV2.validate(valid,shape:"fish")
        try NOResourceProfilesV2.validate(["combat":["powerFactor":1.2,"defendGroup":true]],shape:"fish")
        XCTAssertThrowsError(try NOResourceProfilesV2.validate(["combat":["powerFactor":2.0,"defendGroup":true]],shape:"fish"))
        var bad=valid
        bad["genetics"]=["mutationRate":0.5,"mutationStrength":0.5,"protogyny":false]
        XCTAssertThrowsError(try NOResourceProfilesV2.validate(bad,shape:"fish"))
        bad=valid
        bad["social"]=["mutualists":["custom_fish"],"cooperativeHunt":false]
        XCTAssertThrowsError(try NOResourceProfilesV2.validate(bad,shape:"fish"))
        bad=valid
        bad["migration"]=["localSeasonal":true]
        XCTAssertThrowsError(try NOResourceProfilesV2.validate(bad,shape:"fish"))
        bad=valid
        bad["metabolism"]=["rateFactor":1.25,"assimilation":1.2,"excretionSeconds":90]
        XCTAssertThrowsError(try NOResourceProfilesV2.validate(bad,shape:"fish"))
        let raw = Data(#"{"revision":8,"engineVersion":"2.0.0","species":[],"capabilities":{"revision":1,"packSchemas":[1,2],"maxArchive":262144,"maxVersions":4,"features":["authoredLifecycle","authoredReproduction","authoredBehavior","authoredDiveInterval","authoredGenetics","authoredSocial","authoredLocalMigration","authoredSubstrate","authoredMetabolism","authoredCombat"]}}"#.utf8)
        let value = try JSONDecoder().decode(NOResourceCatalog.self,from:raw)
        try value.validate()
        XCTAssertTrue(value.supportsExtendedProfiles)
    }
    func testV2OrganizationAndCapabilityFence() throws {
        let organization: [String:Any] = ["groupStyle":"leader","groupRadius":180,"careMode":"both","careRadius":150,"careStressRelief":0.3]
        let social: [String:Any] = ["mutualists":[String](),"cooperativeHunt":false,"organization":organization]
        let valid: [String:Any] = ["id":"custom_fish","school":true,"social":social]
        try NOResourceProfilesV2.validate(valid,shape:"fish")
        var invalid=valid
        invalid["school"]=false
        XCTAssertThrowsError(try NOResourceProfilesV2.validate(invalid,shape:"fish"))
        var wrong=organization; wrong["careMode"]="invincible"
        var bad=social; bad["organization"]=wrong; invalid=valid; invalid["social"]=bad
        XCTAssertThrowsError(try NOResourceProfilesV2.validate(invalid,shape:"fish"))
        let raw = Data(#"{"revision":9,"engineVersion":"2.0.0","species":[],"capabilities":{"revision":1,"packSchemas":[1,2],"maxArchive":262144,"maxVersions":4,"features":["authoredLifecycle","authoredReproduction","authoredBehavior","authoredDiveInterval","authoredSocial","authoredGroupOrganization"]}}"#.utf8)
        let catalog=try JSONDecoder().decode(NOResourceCatalog.self,from:raw)
        try catalog.validate()
        XCTAssertTrue(catalog.supportsGroupOrganization)
        let requirement=NOResourcePackageRequirements(schema:2,minimum:"2.0.0",features:["authoredSocial","authoredGroupOrganization"])
        XCTAssertNil(requirement.blockKey(catalog:catalog))
        XCTAssertEqual(requirement.blockKey(catalog:nil),"ota.refreshCompatibility")
        let older=Data(String(decoding:raw,as:UTF8.self).replacingOccurrences(of: #","authoredGroupOrganization""#,with:"").utf8)
        let old=try JSONDecoder().decode(NOResourceCatalog.self,from:older)
        try old.validate()
        XCTAssertEqual(requirement.blockKey(catalog:old),"ota.incompatibleEngine")
        XCTAssertNil(NOResourcePackageRequirements(schema:1,minimum:"1.1.0",features:[]).blockKey(catalog:nil))
        XCTAssertNil(NOResourcePackageRequirements.inspect(Data([0x50,0x4b,0x03,0x04])))
    }
    func testV2DynamicRespiration() throws {
        let air: [String:Any] = ["diveSeconds":90,"recoverySeconds":6,"activityMultiplier":1.5,"juvenileCapacity":0.7,"elderCapacity":0.8]
        try NOResourceProfilesV2.validate(["physiology":air],shape:"dolphin")
        try NOResourceProfilesV2.validate(["physiology":["diveSeconds":90]],shape:"orca")
        try NOResourceProfilesV2.validate(["physiology":["oxygenDemandFactor":1.3,"minimumOxygen":55]],shape:"fish")
        for (key,value) in [("recoverySeconds",0.0),("activityMultiplier",4.0),("juvenileCapacity",0.49),("elderCapacity",1.1),("diveSeconds",601.0)] {
            var bad=air; bad[key]=value
            XCTAssertThrowsError(try NOResourceProfilesV2.validate(["physiology":bad],shape:"dolphin"))
        }
        XCTAssertThrowsError(try NOResourceProfilesV2.validate(["physiology":["diveSeconds":90,"recoverySeconds":6]],shape:"dolphin"))
        XCTAssertThrowsError(try NOResourceProfilesV2.validate(["physiology":air],shape:"fish"))
        XCTAssertThrowsError(try NOResourceProfilesV2.validate(["physiology":["oxygenDemandFactor":1.3,"minimumOxygen":55]],shape:"orca"))
        XCTAssertThrowsError(try NOResourceProfilesV2.validate(["physiology":["oxygenDemandFactor":1.3,"minimumOxygen":81]],shape:"fish"))
        XCTAssertThrowsError(try NOResourceProfilesV2.validate(["physiology":["oxygenDemandFactor":true,"minimumOxygen":55]],shape:"fish"))
        let raw=Data(#"{"revision":9,"engineVersion":"2.0.0","species":[],"capabilities":{"revision":1,"packSchemas":[1,2],"maxArchive":262144,"maxVersions":4,"features":["authoredLifecycle","authoredReproduction","authoredBehavior","authoredDiveInterval","authoredRespiration"]}}"#.utf8)
        let catalog=try JSONDecoder().decode(NOResourceCatalog.self,from:raw)
        try catalog.validate()
        XCTAssertTrue(catalog.supportsDynamicRespiration)
        let req=NOResourcePackageRequirements(schema:2,minimum:"2.0.0",features:["authoredDiveInterval","authoredRespiration"])
        XCTAssertNil(req.blockKey(catalog:catalog))
        let old=Data(String(decoding:raw,as:UTF8.self).replacingOccurrences(of: #","authoredRespiration""#,with:"").utf8)
        XCTAssertEqual(req.blockKey(catalog:try JSONDecoder().decode(NOResourceCatalog.self,from:old)),"ota.incompatibleEngine")
    }
    func testV2BreedingNurseryAndSceneEcology() throws {
        let life:[String:Any]=["maturityDays":30,"lifespanDays":365,"gestationDays":3,"interBirthDays":30]
        let rep:[String:Any]=["kind":"egg","habitat":"deep","offspring":[1,2],"parentalCare":0.7,"singleEpisode":false,"protandry":false,"seasonMask":5,"eggIncubation":"father"]
        let habitat:[String:Any]=["biomes":["indian_deep"],"temperatureC":[2,10],"salinityPSU":[30,40],"depthMeters":[200,1000]]
        let object:[String:Any]=["lifecycle":life,"reproduction":rep,"habitat":habitat]
        try NOResourceProfilesV2.validate(object,shape:"fish")
        for (key,value) in [("seasonMask",0 as Any),("seasonMask",true as Any),("eggIncubation","unknown" as Any),("habitat","ice" as Any),("habitat","freshwater" as Any),("habitat","water" as Any)] {
            var badRep=rep; badRep[key]=value
            var bad=object; bad["reproduction"]=badRep
            XCTAssertThrowsError(try NOResourceProfilesV2.validate(bad,shape:"fish"))
        }
        let policy=NOSceneConfig.Ecology(lightFactor:1.1,currentFactor:0.8,reefGrowthFactor:1.5,sedimentTrapFactor:1.2,vegetationGrowthFactor:1.1,erosionFactor:0.7,primaryProductionFactor:1.2,recyclingFactor:0.9,foodWebFactor:1.1)
        try policy.validate()
        var bad=policy; bad.foodWebFactor=2
        XCTAssertThrowsError(try bad.validate())
        let raw=Data(#"{"revision":10,"engineVersion":"2.0.0","species":[],"capabilities":{"revision":1,"packSchemas":[1,2],"maxArchive":262144,"maxVersions":4,"features":["authoredLifecycle","authoredReproduction","authoredBehavior","authoredDiveInterval","authoredNurseries","authoredSceneEcology"]}}"#.utf8)
        let catalog=try JSONDecoder().decode(NOResourceCatalog.self,from:raw)
        try catalog.validate()
        XCTAssertTrue(catalog.supportsAuthoredNurseries && catalog.supportsSceneEcology)
        let req=NOResourcePackageRequirements(schema:2,minimum:"2.0.0",features:["authoredSceneEcology"])
        XCTAssertNil(req.blockKey(catalog:catalog))
        let older=Data(String(decoding:raw,as:UTF8.self).replacingOccurrences(of: #","authoredSceneEcology""#,with:"").utf8)
        XCTAssertEqual(req.blockKey(catalog:try JSONDecoder().decode(NOResourceCatalog.self,from:older)),"ota.incompatibleEngine")
    }
    func testSoftwareGoldenStatusAndCommands() throws {
        XCTAssertEqual(NOSoftwareV1.check,Data([1,1])); XCTAssertEqual(NOSoftwareV1.install,Data([1,2]))
        let bytes = Data([1,2,0,0,0,0,0,0,5,0,0,0,3,0,0,0])
        let status = try NOSoftwareV1.decode(bytes)
        XCTAssertEqual(status.current,0); XCTAssertEqual(status.candidate,5); XCTAssertEqual(status.highest,3)
        XCTAssertTrue(status.canInstall)
        var bad = bytes; bad[3] = 1
        XCTAssertThrowsError(try NOSoftwareV1.decode(bad))
        bad = bytes; bad[8] = 3
        XCTAssertThrowsError(try NOSoftwareV1.decode(bad))
    }
    func testSoftwareRecoveryOutcomes() {
        let pending = NOSoftwareV1.Pending(deviceID:UUID(),oldBuild:2,targetBuild:5,deadline:.now)
        XCTAssertEqual(pending.outcome(.init(phase:.trial,error:.none,current:2,candidate:5,highest:5)),.waiting)
        XCTAssertEqual(pending.outcome(.init(phase:.installed,error:.none,current:5,candidate:0,highest:5)),.installed)
        XCTAssertEqual(pending.outcome(.init(phase:.installed,error:.none,current:4,candidate:0,highest:5)),.uncertain)
        XCTAssertEqual(pending.outcome(.init(phase:.rolledBack,error:.rollback,current:2,candidate:5,highest:5)),.rolledBack)
        XCTAssertEqual(pending.outcome(.init(phase:.failed,error:.activation,current:2,candidate:5,highest:2)),.failed)
        XCTAssertEqual(pending.outcome(.init(phase:.available,error:.none,current:2,candidate:5,highest:2)),.uncertain)
    }
    func testCapabilityBit() throws {
        let c = try NOProtocolV1.decodeInfo(Data([1,63]))
        XCTAssertTrue(c.contains([.software,.binding,.ota]))
        XCTAssertEqual(NOProtocolV1.Capabilities.software.rawValue,32)
        XCTAssertEqual(NOSoftwareV1.status,"8d7e0052-6b5a-4c99-a110-4e454f4e0001")
    }
}
