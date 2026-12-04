import Foundation
import XCTest
import CryptoKit
@testable import NeonOcean_iOS

nonisolated final class NODeviceContractTests: XCTestCase {
    func testSharedTileAgreementRequiresCompleteLayoutAndRoster() throws {
        var state:[String:Any]=["available":true,"version":1,"state":"observation_only","members":1,
            "visitors":0,"visitorLimit":32,"ecologyWrites":false,
            "regions":[["region":String(repeating:"a",count:64),"compatible":true,"visitors":0]],
            "displayLayout":["extent":[1.0,0.5],"screens":[
                ["local":true,"rect":[0.0,0.0,0.45,0.5]],
                ["local":false,"rect":[0.55,0.0,0.45,0.5]]]],
            "rosterStatus":["approved":1,"compatibleOnline":1,"matching":1,"different":0,"legacy":0]]
        func decode(_ object:[String:Any]) throws -> NOSharedStatusV1 {
            let value=try JSONDecoder().decode(NOSharedStatusV1.self,from:JSONSerialization.data(withJSONObject:object))
            try value.validate()
            return value
        }
        XCTAssertNil(try decode(state).displayTileAgreement)
        state["displayTileAgreement"]=true
        XCTAssertEqual(try decode(state).displayTileAgreement,true)
        XCTAssertNil(try decode(state).displayTilePresented)
        state["displayTilePresented"]=true
        XCTAssertEqual(try decode(state).displayTilePresented,true)
        var notAgreed=state;notAgreed["displayTileAgreement"]=false
        XCTAssertThrowsError(try decode(notAgreed))
        var noAgreement=state;noAgreement.removeValue(forKey:"displayTileAgreement")
        XCTAssertThrowsError(try decode(noAgreement))
        state.removeValue(forKey:"displayTilePresented")
        var missing=state;missing.removeValue(forKey:"displayLayout")
        XCTAssertThrowsError(try decode(missing))
        var mismatch=state
        mismatch["rosterStatus"]=["approved":1,"compatibleOnline":1,"matching":0,"different":1,"legacy":0]
        XCTAssertThrowsError(try decode(mismatch))
        mismatch["displayTileAgreement"]=false
        XCTAssertEqual(try decode(mismatch).displayTileAgreement,false)
    }

    func testSharedRosterStatusIsOptionalAndBounded() throws {
        let base:[String:Any]=["available":true,"version":1,"state":"observation_only","members":3,
            "visitors":0,"visitorLimit":32,"regions":[],"ecologyWrites":false]
        func decode(_ object:[String:Any]) throws -> NOSharedStatusV1 {
            let value=try JSONDecoder().decode(NOSharedStatusV1.self,from:JSONSerialization.data(withJSONObject:object))
            try value.validate()
            return value
        }
        XCTAssertNil(try decode(base).rosterStatus)
        var status=base
        let good=["approved":4,"compatibleOnline":3,"matching":1,"different":1,"legacy":1]
        status["rosterStatus"]=good
        XCTAssertEqual(try decode(status).rosterStatus?.matching,1)
        for (key,value) in [("matching",2),("compatibleOnline",4),("approved",2),("legacy",-1)] {
            var invalid=good
            invalid[key]=value
            status["rosterStatus"]=invalid
            XCTAssertThrowsError(try decode(status))
        }
        XCTAssertThrowsError(try decode(["available":false,"version":1,"ecologyWrites":false,"rosterStatus":good]))
    }

    func testSharedObservationEventsAreOptionalAndBounded() throws {
        let base:[String:Any]=["available":true,"version":1,"state":"observation_only","members":1,
            "visitors":0,"visitorLimit":32,"regions":[],"ecologyWrites":false]
        func decode(_ object:[String:Any]) throws -> NOSharedStatusV1 {
            let value=try JSONDecoder().decode(NOSharedStatusV1.self,from:JSONSerialization.data(withJSONObject:object))
            try value.validate()
            return value
        }
        XCTAssertNil(try decode(base).eventFeed)
        let event:[String:Any]=["sequence":1,"id":String(repeating:"b",count:64),"kind":"members_changed",
                               "before":0,"after":1,"sampledAt":1000.0]
        var state=base
        state["eventFeed"]=["stream":String(repeating:"a",count:32),"events":[event]]
        XCTAssertEqual(try decode(state).eventFeed?.events.count,1)
        var bad=event;bad["kind"]="migration"
        state["eventFeed"]=["stream":String(repeating:"a",count:32),"events":[bad]]
        XCTAssertThrowsError(try decode(state))
        bad=event;bad["sequence"]=3;bad["id"]=String(repeating:"c",count:64)
        state["eventFeed"]=["stream":String(repeating:"a",count:32),"events":[event,bad]]
        XCTAssertThrowsError(try decode(state))
    }

    func testSharedDisplayPreviewBoundsAndBackwardCompatibility() throws {
        let base:[String:Any]=["available":true,"version":1,"state":"observation_only","members":1,
            "visitors":2,"visitorLimit":32,"regions":[["region":String(repeating:"a",count:64),"compatible":true,"visitors":2]],"ecologyWrites":false]
        func decode(_ object:[String:Any]) throws -> NOSharedStatusV1 {
            let value=try JSONDecoder().decode(NOSharedStatusV1.self,from:JSONSerialization.data(withJSONObject:object))
            try value.validate()
            return value
        }
        XCTAssertNil(try decode(base).displayLayout)
        var value=base
        value["displayLayout"]=["extent":[1.0,0.5],"screens":[["local":true,"rect":[0.02,0.02,0.44,0.46]],["local":false,"rect":[0.54,0.02,0.44,0.46]]]]
        XCTAssertEqual(try decode(value).displayLayout?.screens.count,2)
        var calibrated=try XCTUnwrap(value["displayLayout"] as? [String:Any])
        XCTAssertNil(try decode(value).displayLayout?.seams)
        let seam:[String:Any]=["first":0,"second":1,"axis":"horizontal","span":[0.02,0.48]]
        calibrated["seams"]=[seam]
        value["displayLayout"]=calibrated
        XCTAssertEqual(try decode(value).displayLayout?.seams?.count,1)
        calibrated["seams"]=[seam,seam]
        value["displayLayout"]=calibrated
        XCTAssertThrowsError(try decode(value))
        calibrated["seams"]=[["first":1,"second":0,"axis":"horizontal","span":[0.02,0.48]]]
        value["displayLayout"]=calibrated
        XCTAssertThrowsError(try decode(value))
        calibrated["seams"]=[["first":0,"second":7,"axis":"horizontal","span":[0.02,0.48]]]
        value["displayLayout"]=calibrated
        XCTAssertThrowsError(try decode(value))
        calibrated["seams"]=[["first":0,"second":1,"axis":"horizontal","span":[0.10,0.48]]]
        value["displayLayout"]=calibrated
        XCTAssertThrowsError(try decode(value))
        calibrated["screens"]=[["local":true,"rect":[0.02,0.02,0.44,0.20]],["local":false,"rect":[0.02,0.28,0.44,0.20]]]
        calibrated["seams"]=[["first":0,"second":1,"axis":"vertical","span":[0.02,0.46]]]
        value["displayLayout"]=calibrated
        XCTAssertEqual(try decode(value).displayLayout?.seams?.first?.axis,"vertical")
        value["displayLayout"]=["extent":[1.0,0.5],"screens":[["local":true,"rect":[0.02,0.02,0.44,0.46]],["local":false,"rect":[0.10,0.02,0.44,0.46]]]]
        XCTAssertThrowsError(try decode(value))
        value["displayLayout"]=["extent":[1.0,0.5],"screens":[["local":true,"rect":[0.02,0.02,0.44,0.46]],["local":true,"rect":[0.54,0.02,0.44,0.46]]]]
        XCTAssertThrowsError(try decode(value))
    }

    func testSharedStatusBoundsAndReadOnlyContract() throws {
        let good=Data("""
        {"available":true,"version":1,"state":"observation_only","members":1,"visitors":2,"visitorLimit":32,"regions":[{"region":"\(String(repeating:"a",count:64))","compatible":true,"visitors":2}],"ecologyWrites":false}
        """.utf8)
        try JSONDecoder().decode(NOSharedStatusV1.self,from:good).validate()
        var data=try XCTUnwrap(JSONSerialization.jsonObject(with:good) as? [String:Any])
        data["ecologyWrites"]=true
        XCTAssertThrowsError(try JSONDecoder().decode(NOSharedStatusV1.self,from:JSONSerialization.data(withJSONObject:data)).validate())
        data["ecologyWrites"]=false
        data["visitors"]=33
        XCTAssertThrowsError(try JSONDecoder().decode(NOSharedStatusV1.self,from:JSONSerialization.data(withJSONObject:data)).validate())
        let request=try XCTUnwrap(JSONSerialization.jsonObject(with:NODeviceCommand.sharedStatus.encoded()) as? [String:String])
        XCTAssertEqual(request,["op":"shared_status_v1"])
        try JSONDecoder().decode(NOSharedStatusV1.self,from:Data(#"{"available":false,"version":1,"ecologyWrites":false}"#.utf8)).validate()
    }

    func testSharedNegotiationAndPinnedProof() throws {
        let a=Curve25519.Signing.PrivateKey()
        let b=Curve25519.Signing.PrivateKey()
        let aid=try NOSharedContract.identity(a.publicKey.rawRepresentation)
        let bid=try NOSharedContract.identity(b.publicKey.rawRepresentation)
        let local=NOSharedContract.offer
        let remote=NOSharedContract.Offer(version:1,capabilities:["observe_v1"],maxVisitors:8,maxFrameBytes:4096,leaseSeconds:5)
        let agreed=try NOSharedContract.negotiate(local,remote)
        XCTAssertEqual(agreed,remote)
        let payload=try NOSharedContract.transcript(initiator:aid,responder:bid,initiatorNonce:String(repeating:"a",count:64),responderNonce:String(repeating:"b",count:64),signer:bid,agreed:agreed)
        let signature=try b.signature(for:payload)
        XCTAssertTrue(NOSharedContract.verify(publicKey:b.publicKey.rawRepresentation,peer:bid,transcript:payload,signature:signature,pinnedKey:b.publicKey.rawRepresentation))
        XCTAssertFalse(NOSharedContract.verify(publicKey:b.publicKey.rawRepresentation,peer:bid,transcript:payload,signature:signature,pinnedKey:nil))
        XCTAssertFalse(NOSharedContract.verify(publicKey:b.publicKey.rawRepresentation,peer:aid,transcript:payload,signature:signature,pinnedKey:b.publicKey.rawRepresentation))
        XCTAssertFalse(NOSharedContract.verify(publicKey:b.publicKey.rawRepresentation,peer:bid,transcript:payload+Data([1]),signature:signature,pinnedKey:b.publicKey.rawRepresentation))
        XCTAssertThrowsError(try NOSharedContract.negotiate(local,.init(version:1,capabilities:["write"],maxVisitors:8,maxFrameBytes:4096,leaseSeconds:5)))
    }

    private let suffix = "-6b5a-4c99-a110-4e454f4e0001"

    private func description(_ service: String, _ characteristic: String, _ properties: UInt32) -> NOCharacteristicDescription {
        .init(service: service + suffix, characteristic: characteristic + suffix, properties: properties)
    }

    // Literal Raspberry V1 GATT contract fixtures; no simulated peripheral or transport.
    private var feeding: [NOCharacteristicDescription] {
        [description("8d7e0001", "8d7e0002", 0x08),
         description("8d7e0001", "8d7e0003", 0x04),
         description("8d7e0001", "8d7e0004", 0x12),
         description("8d7e0001", "8d7e0005", 0x02)]
    }

    func testMandatoryFeedingCharacteristicsAndInfo() throws {
        try NODeviceContract.validateInfo(feeding)
        try NODeviceContract.validate(capabilities: .feeding, characteristics: feeding, responseLength: 20, streamLength: 20)
    }

    func testMissingAndWrongCharacteristicRejected() {
        XCTAssertThrowsError(try NODeviceContract.validateInfo(Array(feeding.dropLast())))
        var wrong = feeding
        wrong[1] = description("8d7e0001", "8d7e0003", 0x08)
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities: .feeding, characteristics: wrong, responseLength: 20, streamLength: 20))
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities: .feeding, characteristics: feeding + [feeding[0]], responseLength: 20, streamLength: 20))
    }

    func testAdvertisedOptionalServicesRequired() throws {
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities: [.feeding, .ota], characteristics: feeding, responseLength: 20, streamLength: 20))
        let all = feeding + [
            description("8d7e0010", "8d7e0011", 8), description("8d7e0010", "8d7e0012", 8), description("8d7e0010", "8d7e0013", 18),
            description("8d7e0020", "8d7e0021", 8), description("8d7e0020", "8d7e0022", 8), description("8d7e0020", "8d7e0023", 18),
            description("8d7e0030", "8d7e0031", 8), description("8d7e0030", "8d7e0032", 8), description("8d7e0030", "8d7e0033", 18)
        ]
        try NODeviceContract.validate(capabilities: [.feeding, .ota, .scene, .device], characteristics: all, responseLength: 20, streamLength: 20)
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities: [.feeding, .ota], characteristics: all, responseLength: 19, streamLength: 20))
    }

    func testNoFeedingAndTooSmallWritesRejected() {
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities: [], characteristics: feeding, responseLength: 20, streamLength: 20))
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities: .feeding, characteristics: feeding, responseLength: 13, streamLength: 20))
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities: .feeding, characteristics: feeding, responseLength: 20, streamLength: 13))
    }

    func testUnknownCapabilityBitsRemainForwardCompatible() throws {
        let caps = try NOProtocolV1.decodeInfo(Data([1, 0x81]))
        try NODeviceContract.validate(capabilities: caps, characteristics: feeding, responseLength: 14, streamLength: 14)
    }

    func testRememberedDeviceRoundTrip() throws {
        let record = NORememberedDevice(identifier: UUID(), name: "Aquarium")
        XCTAssertEqual(try JSONDecoder().decode(NORememberedDevice.self, from: JSONEncoder().encode(record)), record)
    }

    func testSnapshotGatesConcurrentOrBackgroundOperations() {
        var value = NODeviceSnapshot()
        XCTAssertTrue(value.canStart)
        for phase in [NODevicePhase.scanning, .connecting, .pairing, .verifying, .ready, .stopping] {
            value.phase = phase
            XCTAssertFalse(value.canStart)
        }
        value.phase = .failed
        XCTAssertTrue(value.canStart)
        value.active = false
        XCTAssertFalse(value.canStart)
    }

    func testSoftwareCapabilityRequiresReadStatusInBinding() throws {
        let caps: NOProtocolV1.Capabilities = [.feeding,.binding,.software]
        let requirements = NODeviceContract.requirements(for:caps)
        let values = requirements.map { NOCharacteristicDescription(service:$0.service,characteristic:$0.characteristic,properties:$0.properties) }
        try NODeviceContract.validate(capabilities:caps,characteristics:values,responseLength:20,streamLength:20)
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities:caps,
            characteristics:values.filter{$0.characteristic != NOSoftwareV1.status.uppercased()},
            responseLength:20,streamLength:20))
    }

    func testPendingSoftwareIntentBlocksOtherBusiness() {
        var state = NODeviceSnapshot()
        let id = UUID()
        state.phase = .ready
        state.details = .init(identifier:id,name:"Aquarium",capabilities:[.feeding,.binding,.device,.scene,.ota,.software],
            responseLength:20,streamLength:20,characteristicCount:20,stableID:id,
            authorization:.init(slot:1,role:.owner,phoneCount:1,windowOpen:false),transport:.readStatus)
        XCTAssertTrue(state.canFeed && state.canQueryLife && state.canQueryScene && state.canQueryResource && state.canQuerySoftware)
        state.softwarePending = .init(deviceID:id,oldBuild:1,targetBuild:2,deadline:.now)
        XCTAssertFalse(state.canFeed || state.canQueryLife || state.canQueryScene || state.canQueryResource)
        XCTAssertTrue(state.canQuerySoftware)
        state.softwarePending = nil
        state.softwareIntentFault = true
        XCTAssertFalse(state.canFeed || state.canQueryLife || state.canQueryScene || state.canQueryResource)
        state.active = false
        XCTAssertFalse(state.canQuerySoftware)
    }

    func testGraphicsRequiresBindingAndReadStatus() throws {
        let caps: NOProtocolV1.Capabilities = [.feeding,.binding,.graphics]
        let requirements = NODeviceContract.requirements(for:caps)
        let values = requirements.map { NOCharacteristicDescription(service:$0.service,characteristic:$0.characteristic,properties:$0.properties) }
        try NODeviceContract.validate(capabilities:caps,characteristics:values,responseLength:20,streamLength:20)
        XCTAssertThrowsError(try NODeviceContract.validate(capabilities:caps,characteristics:values.filter{$0.characteristic != NOGraphicsV1.status.uppercased()},responseLength:20,streamLength:20))
        XCTAssertFalse(NODeviceContract.requirements(for:[.feeding,.graphics]).contains{$0.service == NOGraphicsV1.service})
        XCTAssertFalse(NOBindingV1.effective(caps,role:.member).contains(.graphics))
    }
    func testGraphicsBusinessGate() {
        var state = NODeviceSnapshot()
        let id = UUID()
        state.phase = .ready
        state.details = .init(identifier:id,name:"Aquarium",capabilities:[.feeding,.binding,.graphics],responseLength:20,streamLength:20,characteristicCount:6,
            stableID:id,authorization:.init(slot:1,role:.owner,phoneCount:1,windowOpen:false),transport:.readStatus)
        XCTAssertTrue(state.canQueryGraphics)
        state.lifeBusy = true; XCTAssertFalse(state.canQueryGraphics)
        state.lifeBusy = false; state.feedingReserved = true; XCTAssertFalse(state.canQueryGraphics)
        state.feedingReserved = false; state.dashboard.loading = true; XCTAssertFalse(state.canQueryGraphics)
        state.dashboard.loading = false; state.authorizationBusy = true; XCTAssertFalse(state.canQueryGraphics)
        state.authorizationBusy = false; state.softwareIntentFault = true; XCTAssertFalse(state.canQueryGraphics)
        state.softwareIntentFault = false
        state.softwarePending = .init(deviceID:id,oldBuild:1,targetBuild:2,deadline:.now)
        XCTAssertFalse(state.canQueryGraphics)
        state.softwarePending = nil; state.active = false; XCTAssertFalse(state.canQueryGraphics)
        state.active = true; state.details?.authorization = .init(slot:2,role:.member,phoneCount:2,windowOpen:false)
        XCTAssertFalse(state.canQueryGraphics)
        state.details?.authorization = .init(slot:1,role:.owner,phoneCount:1,windowOpen:false)
        state.details?.transport = .notification; XCTAssertFalse(state.canQueryGraphics)
    }
}


extension NODeviceContractTests {
    func testScaleExpansionWireAndScope() throws {
        let req=UUID()
        let world=NOPopulationWorld(id:"legacy",epoch:5)
        let command=NOPopulationCommand.expand(additions:["neon_fish":2,"shrimp":1],revision:3,request:req,world:world)
        let object=try XCTUnwrap(JSONSerialization.jsonObject(with:command.encoded()) as? [String:Any])
        XCTAssertEqual(object["op"] as? String,"population_expand")
        XCTAssertEqual(object["additions"] as? [String:Int],["neon_fish":2,"shrimp":1])
        XCTAssertEqual(object["worldId"] as? String,"legacy")
        XCTAssertEqual(object["worldEpoch"] as? Int,5)
        XCTAssertEqual(command.requestID,req)
        XCTAssertEqual(command.world,world)
        XCTAssertTrue(command.isMutation)
        XCTAssertThrowsError(try NOPopulationCommand.expand(additions:["neon_fish":12,"shrimp":1],revision:3,request:req,world:world).encoded())
        XCTAssertThrowsError(try NOPopulationCommand.expand(additions:[:],revision:3,request:req,world:world).encoded())
        XCTAssertThrowsError(try NOPopulationCommand.expand(additions:["neon_fish":0],revision:3,request:req,world:world).encoded())
    }

    func testPopulationCommandWireAndReceipt() throws {
        let req = UUID(uuidString:"00000000-0000-4000-8000-000000000001")!
        let command = NOPopulationCommand.add(species:"sea_turtle",count:2,revision:3,request:req)
        let bytes = try NOSceneCommand.population(command).encoded()
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with:bytes) as? [String:Any])
        XCTAssertEqual(json["op"] as? String,"population_add")
        XCTAssertEqual(json["speciesId"] as? String,"sea_turtle")
        XCTAssertEqual(json["count"] as? Int,2)
        XCTAssertNil(NOSceneCommand.population(command).expectedRevision)
        XCTAssertTrue(NOSceneCommand.population(command).isMutation)
        XCTAssertThrowsError(try NOPopulationCommand.add(species:"sea_turtle",count:13,revision:3,request:req).encoded())
        let direct=try NOPopulationCommand.catalogSpecies("orca").encoded()
        XCTAssertEqual((try JSONSerialization.jsonObject(with:direct) as? [String:Any])?["speciesId"] as? String,"orca")
        XCTAssertFalse(NOPopulationCommand.catalogSpecies("orca").isMutation)
        let filter=NOPopulationFilter(query:"虎鲸",matchingIds:["orca"],availableOnly:true)
        let filtered=try NOPopulationCommand.catalogFilter(filter,after:"orca").encoded()
        let object=try JSONSerialization.jsonObject(with:filtered) as? [String:Any]
        XCTAssertEqual((object?["filters"] as? [String:Any])?["matchingIds"] as? [String],["orca"])
        XCTAssertFalse(NOPopulationCommand.catalogFilter(filter,after:nil).isMutation)
        let page = try NOPopulationCommand.catalogPage("orca").encoded()
        XCTAssertEqual((try JSONSerialization.jsonObject(with:page) as? [String:Any])?["after"] as? String,"orca")
    }

    @MainActor
    func testCreatorBuildsSignedStoredZIP() throws {
        let key = Curve25519.Signing.PrivateKey()
        let text = """
        {"id":"phone_fish","shape":"fish","color":"#00D9FF","scale":0.65,"speed":64,"food":["flake"],"count":0,"school":true,"min_y":130,"max_y":520}
        """
        let (name,archive) = try NOResourceCreator.build(payload:text,scene:false,version:"1.0.0",dependencies:"{}",key:key)
        XCTAssertEqual(name,"phone_fish-1.0.0.neonpack")
        func u16(_ i: Int) -> Int { Int(archive[i]) | (Int(archive[i+1]) << 8) }
        func u32(_ i: Int) -> Int { u16(i) | (u16(i+2) << 16) }
        var offset = 0, entries: [String:Data] = [:]
        for _ in 0..<3 {
            XCTAssertEqual(u32(offset),0x04034b50)
            let size = u32(offset+18), nameLength = u16(offset+26), extra = u16(offset+28)
            let filename = try XCTUnwrap(String(data:archive.subdata(in:(offset+30)..<(offset+30+nameLength)),encoding:.utf8))
            let start = offset+30+nameLength+extra
            entries[filename] = archive.subdata(in:start..<(start+size)); offset = start+size
        }
        XCTAssertEqual(u32(offset),0x02014b50)
        let manifest = try XCTUnwrap(entries["manifest.json"])
        let signature = try XCTUnwrap(entries["signature.bin"])
        XCTAssertTrue(key.publicKey.isValidSignature(signature,for:manifest))
        let payload = try XCTUnwrap(entries["creature.json"])
        let manifestObject = try XCTUnwrap(JSONSerialization.jsonObject(with:manifest) as? [String:Any])
        let hashes = try XCTUnwrap(manifestObject["files"] as? [String:String])
        XCTAssertEqual(hashes["creature.json"],SHA256.hash(data:payload).map{String(format:"%02x",$0)}.joined())
        let legacy=try XCTUnwrap(NOResourcePackageRequirements.inspect(archive))
        XCTAssertEqual(legacy.schema,1)
        XCTAssertTrue(legacy.features.isEmpty)
        var draft=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(text.utf8)) as? [String:Any])
        draft["social"]=["mutualists":[String](),"cooperativeHunt":false,"organization":["groupStyle":"leader","groupRadius":180,"careMode":"both","careRadius":150,"careStressRelief":0.3]] as [String:Any]
        let edited=String(decoding:try JSONSerialization.data(withJSONObject:draft),as:UTF8.self)
        let (_,modern)=try NOResourceCreator.build(payload:edited,scene:false,version:"1.0.1",dependencies:"{}",key:key)
        let requirements=try XCTUnwrap(NOResourcePackageRequirements.inspect(modern))
        XCTAssertEqual(requirements.schema,2)
        XCTAssertEqual(requirements.minimum,"2.0.0")
        XCTAssertEqual(requirements.features,["authoredSocial","authoredGroupOrganization"])
        XCTAssertEqual(requirements.blockKey(catalog:nil),"ota.refreshCompatibility")

    }
}


extension NODeviceContractTests {
    func testSoftwareDisabledReasonsAndRecoveryIdentity() {
        var state = NODeviceSnapshot()
        let id = UUID()
        XCTAssertEqual(state.softwareQueryBlock,.disconnected)
        state.phase = .ready
        state.details = .init(identifier:id,name:"Pi",capabilities:[.feeding],responseLength:20,streamLength:20,characteristicCount:6)
        XCTAssertEqual(state.softwareQueryBlock,.legacy)
        state.details = .init(identifier:id,name:"Pi",capabilities:[.feeding,.binding],responseLength:20,streamLength:20,characteristicCount:6,stableID:id,authorization:.init(slot:2,role:.member,phoneCount:2,windowOpen:false),transport:.readStatus)
        XCTAssertEqual(state.softwareQueryBlock,.owner)
        state.details?.authorization = .init(slot:1,role:.owner,phoneCount:1,windowOpen:false)
        XCTAssertEqual(state.softwareQueryBlock,.notAdvertised)
        state.details = .init(identifier:id,name:"Pi",capabilities:[.feeding,.binding,.software],responseLength:20,streamLength:20,characteristicCount:6,stableID:id,authorization:.init(slot:1,role:.owner,phoneCount:1,windowOpen:false),transport:.readStatus)
        XCTAssertNil(state.softwareQueryBlock)
        XCTAssertTrue(state.canQuerySoftware)
        state.dashboard.loading = true; XCTAssertEqual(state.softwareQueryBlock,.dashboard)
        state.dashboard.loading = false; state.feedingReserved = true; XCTAssertEqual(state.softwareQueryBlock,.feeding)
        state.feedingReserved = false; state.lifeBusy = true; XCTAssertEqual(state.softwareQueryBlock,.busy)
        state.lifeBusy = false; state.softwarePending = .init(deviceID:UUID(),oldBuild:0,targetBuild:1,deadline:.now)
        XCTAssertEqual(state.softwareQueryBlock,.wrongDevice)
        XCTAssertFalse(state.canQuerySoftware)
        state.softwarePending = .init(deviceID:id,oldBuild:0,targetBuild:1,deadline:.now)
        XCTAssertTrue(state.canQuerySoftware)
    }
}


extension NODeviceContractTests {
    func testLANTicketWire() throws {
        let raw = Data([1,192,168,1,9,0x12,0x34] + Array(repeating:UInt8(0xAB),count:32) + Array(repeating:UInt8(0xCD),count:32))
        let ticket = try NOLANTicket.decode(raw)
        XCTAssertEqual(ticket.host,"192.168.1.9")
        XCTAssertEqual(ticket.port,4660)
        XCTAssertEqual(ticket.pin,Data(repeating:0xAB,count:32))
        XCTAssertEqual(ticket.token,String(repeating:"cd",count:32))
        XCTAssertThrowsError(try NOLANTicket.decode(Data(raw.dropLast())))
    }
}


extension NODeviceContractTests {
    func testHybridFeedingProximityHysteresisAndExpiry() {
        var state = NODeviceSnapshot()
        let now = ContinuousClock().now
        XCTAssertTrue(state.feedingProximityAllowed)
        state.lanReadActive = true
        XCTAssertFalse(state.feedingProximityAllowed)
        var filter = NOFeedingProximity()
        for i in 0..<3 { filter.ingest(-60,now:now.advanced(by:.seconds(i))) }
        XCTAssertTrue(filter.isNear(now:now.advanced(by:.seconds(2))))
        XCTAssertFalse(filter.isNear(now:now.advanced(by:.seconds(8))))
        for i in 3..<8 { filter.ingest(-85,now:now.advanced(by:.seconds(i))) }
        XCTAssertFalse(filter.isNear(now:now.advanced(by:.seconds(7))))
        filter.ingest(nil,now:now.advanced(by:.seconds(8)))
        XCTAssertNil(filter.rssi)
        state.lanReadActive = false
        XCTAssertTrue(state.feedingProximityAllowed)
    }
}


extension NODeviceContractTests {
    func testLANOnlyNeverAllowsFeedingOrBLEUpload() {
        var state = NODeviceSnapshot()
        state.lanOnly = true
        state.lanReadActive = true
        XCTAssertFalse(state.feedingProximityAllowed)
        XCTAssertFalse(state.canFeed)
        XCTAssertFalse(state.canQueryResource)
    }
}


extension NODeviceContractTests {
    @MainActor func testPlayfulResourceDrafts() throws {
        let key = Curve25519.Signing.PrivateKey()
        for shape in NOPlayfulResourceDraft.shapes.indices {
            let json = try NOPlayfulResourceDraft.creature(id:"child_fish",shape:shape,color:4,size:2,speed:2,school:true)
            let pack = try NOResourceCreator.build(payload:json,scene:false,version:"1.0.0",dependencies:"{}",key:key)
            XCTAssertEqual(pack.0,"child_fish-1.0.0.neonpack")
            XCTAssertTrue(pack.1.starts(with:[0x50,0x4b,0x03,0x04]))
        }
        let json = try NOPlayfulResourceDraft.scene(id:"child_ocean",name:"海洋",color:2,bubbles:2,population:[12,12,12,12,12,12],dayNight:true)
        let scene = try NOScenePresentation.parseConfig(json)
        XCTAssertEqual(scene.population.values.reduce(0,+),72)
        XCTAssertFalse(scene.rules.lethal)
        XCTAssertEqual(scene.rules.mode,"pet")
        XCTAssertNoThrow(try NOResourceCreator.build(payload:json,scene:true,version:"1.0.0",dependencies:"{}",key:key))
        XCTAssertThrowsError(try NOPlayfulResourceDraft.creature(id:"child_fish",shape:99,color:0,size:0,speed:0,school:false))
        XCTAssertThrowsError(try NOPlayfulResourceDraft.scene(id:"child_ocean",name:"Ocean",color:0,bubbles:0,population:[13],dayNight:false))
    }
}


extension NODeviceContractTests {
    @MainActor func testStripedCreationUsesExistingProtocolShape() throws {
        let draft = try NOPlayfulResourceDraft.creature(id:"child_striped",shape:6,color:1,size:1,speed:1,school:true)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(draft.utf8)) as? [String:Any])
        XCTAssertEqual(object["shape"] as? String,"clownfish")
        XCTAssertEqual(object["count"] as? Int,0)
        XCTAssertNoThrow(try NOResourceCreator.build(payload:draft,scene:false,version:"1.0.0",dependencies:"{}",key:Curve25519.Signing.PrivateKey()))
    }
}


extension NODeviceContractTests {
    @MainActor func testNamedAppearanceDraft() throws {
        let draft = try NOPlayfulResourceDraft.creature(id:"child_named",shape:0,color:1,size:1,speed:1,school:true,name:"小彩虹",pattern:2,accent:3,fin:4)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(draft.utf8)) as? [String:Any])
        XCTAssertEqual(object["displayName"] as? String,"小彩虹")
        XCTAssertEqual((object["appearance"] as? [String:String])?["pattern"],"spots")
        XCTAssertNoThrow(try NOResourceCreator.build(payload:draft,scene:false,version:"1.0.0",dependencies:"{}",key:Curve25519.Signing.PrivateKey()))
        XCTAssertThrowsError(try NOPlayfulResourceDraft.creature(id:"child_named",shape:0,color:0,size:0,speed:0,school:false,name:"bad\nname"))
    }
}


extension NODeviceContractTests {
    func testLiveViewRecoveryPolicySecurityBoundary() {
        XCTAssertTrue(NOWebRTCRecoveryPolicy.isTransient(URLError(.networkConnectionLost)))
        XCTAssertTrue(NOWebRTCRecoveryPolicy.isTransient(NOWebRTCSession.Failure.routeLost))
        XCTAssertTrue(NOWebRTCRecoveryPolicy.isTransient(NOLiveHTTPError(status:400,phase:"poll",code:"live_ended_live_media_reset")))
        XCTAssertFalse(NOWebRTCRecoveryPolicy.isTransient(NOLiveHTTPError(status:403,phase:"offer",code:"authorization_or_session_denied")))
        XCTAssertFalse(NOWebRTCRecoveryPolicy.isTransient(NOLiveHTTPError(status:400,phase:"poll",code:"live_ended_live_media_budget_paused")))
        XCTAssertFalse(NOWebRTCRecoveryPolicy.isTransient(CancellationError()))
        XCTAssertFalse(NOWebRTCRecoveryPolicy.isTransient(NOWebRTCSession.Failure.hardwareUnqualified))
        XCTAssertTrue(NOWebRTCRecoveryPolicy.isUnsupported(NOLiveHTTPError(status:404,phase:nil,code:nil)))
        XCTAssertEqual(NOWebRTCRecoveryPolicy.delays,[1,2,4])
    }

    func testLiveViewEvidenceDetectsCounterResetAndStaleFrames() throws {
        var evidence=NOWebRTCPlaybackEvidence(source:"aquarium",requestedEncoder:"software",
            profile:"low",appVersion:"test",appBuild:"1")
        evidence.startedUptime=100
        evidence.observe(frames:0,age:0,nativeFrames:nil,encoder:nil,now:101)
        evidence.observe(frames:3,age:0.1,nativeFrames:3,encoder:"software",now:102)
        evidence.observe(frames:3,age:4,nativeFrames:3,encoder:"software",now:106)
        evidence.observe(frames:1,age:0.2,nativeFrames:1,encoder:"software",now:107)
        XCTAssertEqual(evidence.firstFrameSeconds,2)
        XCTAssertEqual(evidence.staleObservations,1)
        XCTAssertEqual(evidence.counterResets,1)
        XCTAssertEqual(evidence.maxObservationGapSeconds,4)
        XCTAssertEqual(evidence.rendererFrames,1)
        XCTAssertNoThrow(try JSONEncoder().encode(evidence))
    }
}
