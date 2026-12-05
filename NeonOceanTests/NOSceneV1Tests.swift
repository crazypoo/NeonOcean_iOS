import Foundation
import XCTest
import CryptoKit
@testable import NeonOcean_iOS

nonisolated final class NOSceneV1Tests: XCTestCase {
    func testRemoteCounterResultValidation() throws {
        func h(_ c:Character)->String { String(repeating:String(c),count:64) }
        let hunter="00000000-0000-4000-8000-000000000001"
        let prey="00000000-0000-4000-8000-000000000002"
        let guardID="00000000-0000-4000-8000-000000000003"
        let defense:[String:Any]=["protected":prey,"threat":hunter,"contributions":[["subject":guardID,"units":8_400_000]],
            "counterState":"remote_unexecuted","counter":NSNull()]
        var counter:[String:Any]=["aggregate":h("d"),"subject":hunter,"owner":h("e"),"scope":h("f"),"authorization":h("a"),
            "units":8_400_000,"issuedAt":1000,"expiresAt":1120,"at":1001,"status":"applied","before":90,"after":86]
        var row:[String:Any]=["id":h("a"),"request":h("b"),"kind":"contact_hit","peer":h("c"),"issuedAt":1000,
            "resident":["subject":hunter,"species":"orca","generation":0],"encounterTarget":prey,"contactPurpose":"capture",
            "contactRole":"source","contactTargetSpecies":"seal","nativeOutcome":"injured","defenseResult":defense]
        func valid() throws -> Bool {
            try JSONDecoder().decode(NOSharedActivityV1.Event.self,from:JSONSerialization.data(withJSONObject:row)).valid
        }
        XCTAssertTrue(try valid())
        row["counterResult"]=counter;XCTAssertTrue(try valid())
        counter["after"]=85;row["counterResult"]=counter;XCTAssertFalse(try valid())
        counter["after"]=86;counter["at"]=1120;row["counterResult"]=counter;XCTAssertFalse(try valid())
        counter["status"]="expired";counter["before"]=NSNull();counter["after"]=NSNull()
        row["counterResult"]=counter;XCTAssertTrue(try valid())
        counter["status"]="legacy_unconfirmed";counter["at"]=1000
        row["counterResult"]=counter;XCTAssertTrue(try valid())
        counter["after"]=86;row["counterResult"]=counter;XCTAssertFalse(try valid())
        counter["after"]=NSNull();row["counterResult"]=counter
        row.removeValue(forKey:"defenseResult");XCTAssertFalse(try valid())
    }

    func testCooperativeDetailAndCancelledExecution() throws {
        func h(_ c:Character)->String { String(repeating:String(c),count:64) }
        let hunter="00000000-0000-4000-8000-000000000001"
        let prey="00000000-0000-4000-8000-000000000002"
        let share:[String:Any]=["shareId":h("e"),"actor":hunter,"owner":h("c"),"units":0,"status":"no_allocation"]
        var row:[String:Any]=["id":h("a"),"request":h("b"),"kind":"contact_miss","peer":h("c"),"issuedAt":1000,
            "resident":["subject":hunter,"species":"orca","generation":0],"encounterTarget":prey,
            "contactPurpose":"capture","contactRole":"target","contactTargetSpecies":"seal","nativeOutcome":"not_executed",
            "cooperativeDetail":["planRequest":h("b"),"aggregate":h("d"),"shares":[share]]]
        func valid() throws -> Bool {
            try JSONDecoder().decode(NOSharedActivityV1.Event.self,from:JSONSerialization.data(withJSONObject:row)).valid
        }
        XCTAssertTrue(try valid())
        row["kind"]="contact_hit";XCTAssertFalse(try valid())
        row["nativeOutcome"]="killed";XCTAssertTrue(try valid())
        row["cooperativeDetail"]=["planRequest":h("b"),"aggregate":h("d"),"shares":[share,share]]
        XCTAssertFalse(try valid())
    }

    func testCooperativeNutritionShareJournalLegs() throws {
        func h(_ c:Character)->String { String(repeating:String(c),count:64) }
        let share:[String:Any]=["planRequest":h("d"),"shareId":h("e"),"actionId":h("f"),
            "actor":"00000000-0000-4000-8000-000000000001","victim":"00000000-0000-4000-8000-000000000002"]
        var row:[String:Any]=["id":h("a"),"request":h("b"),"kind":"resource_debit","peer":h("c"),"issuedAt":1000,
            "resource":["kind":"organic","mass":3.900001,"captureShare":share]]
        func decode() throws -> NOSharedActivityV1.Event {
            try JSONDecoder().decode(NOSharedActivityV1.Event.self,from:JSONSerialization.data(withJSONObject:row))
        }
        for kind in ["resource_debit","resource_credit","resource_settle","resource_cancel","resource_refuse","resource_refund"] {
            row["kind"]=kind
            let event=try decode()
            XCTAssertTrue(event.valid)
            XCTAssertEqual(event.resource?.captureShare?.shareId,h("e"))
        }
        row["resource"]=["kind":"mineral","mass":3.900001,"captureShare":share]
        XCTAssertFalse(try decode().valid)
        var invalid=share;invalid["shareId"]="invalid"
        row["resource"]=["kind":"organic","mass":3.900001,"captureShare":invalid]
        XCTAssertFalse(try decode().valid)
        row["resource"]=["kind":"organic","mass":3.900001]
        XCTAssertTrue(try decode().valid)
    }

    func testNativeCaptureHistoryOptInAndOutcome() throws {
        let world=NOPopulationWorld(id:"legacy",epoch:7)
        XCTAssertThrowsError(try NOSceneCommand.sharedEncounterHistory(before:nil,world:world,includeNativeCapture:true).encoded())
        let cmd=NOSceneCommand.sharedEncounterHistory(before:nil,world:world,includeContacts:true,includeContactSpecies:true,includeNativeCapture:true)
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:cmd.encoded()) as? [String:Any])
        XCTAssertEqual(body["includeNativeCapture"] as? Bool,true)
        var row:[String:Any]=["id":String(repeating:"a",count:64),"request":String(repeating:"b",count:64),
            "kind":"contact_hit","peer":String(repeating:"c",count:64),"issuedAt":1000,
            "resident":["subject":"00000000-0000-4000-8000-000000000001","species":"orca","generation":0],
            "encounterTarget":"00000000-0000-4000-8000-000000000002","contactPurpose":"capture",
            "contactRole":"target","contactTargetSpecies":"seal","nativeOutcome":"killed"]
        func valid(_ value:[String:Any]) throws -> Bool {
            try JSONDecoder().decode(NOSharedActivityV1.Event.self,from:JSONSerialization.data(withJSONObject:value)).valid
        }
        XCTAssertTrue(try valid(row))
        row["nativeOutcome"]="unconfirmed"
        XCTAssertTrue(try valid(row))
        row["kind"]="contact_miss";row["nativeOutcome"]="killed"
        XCTAssertFalse(try valid(row))
        row["nativeOutcome"]="not_admitted"
        XCTAssertTrue(try valid(row))
    }

    func testSharedIndependentV1HandshakeAndPhoneCommandIsolation() throws {
        XCTAssertEqual(NOSharedContract.service,"_neonshare._tcp")
        XCTAssertEqual(NOSharedContract.version,1)
        let a=Curve25519.Signing.PrivateKey()
        let b=Curve25519.Signing.PrivateKey()
        let aid=try NOSharedContract.identity(a.publicKey.rawRepresentation)
        let bid=try NOSharedContract.identity(b.publicKey.rawRepresentation)
        let offered=NOSharedContract.Offer(version:1,capabilities:["observe_v1","projection_v1","projection_delta_v1"],maxVisitors:8,maxFrameBytes:4096,leaseSeconds:5)
        let agreed=try NOSharedContract.negotiate(NOSharedContract.offer,offered)
        XCTAssertEqual(agreed.capabilities,["observe_v1"])
        let na=String(repeating:"a",count:64),nb=String(repeating:"b",count:64)
        let bytes=try NOSharedContract.transcript(initiator:aid,responder:bid,initiatorNonce:na,responderNonce:nb,signer:bid,agreed:agreed)
        XCTAssertEqual(String(decoding:bytes,as:UTF8.self),["NeonOcean-SHARED-V1",aid,bid,na,nb,bid,"guest_observe","observe_v1","8","4096","5"].joined(separator:"\n"))
        let proof=try b.signature(for:bytes)
        XCTAssertTrue(NOSharedContract.verify(publicKey:b.publicKey.rawRepresentation,peer:bid,transcript:bytes,signature:proof,pinnedKey:b.publicKey.rawRepresentation))
        let phoneCommand=try NODeviceCommand.sharedStatus.encoded()
        XCTAssertFalse(NOSharedContract.verify(publicKey:b.publicKey.rawRepresentation,peer:bid,transcript:phoneCommand,signature:proof,pinnedKey:b.publicKey.rawRepresentation))
        XCTAssertFalse(NOSharedContract.verify(publicKey:b.publicKey.rawRepresentation,peer:bid,transcript:bytes,signature:proof,pinnedKey:nil))
        XCTAssertThrowsError(try NOSharedContract.negotiate(NOSharedContract.offer,.init(version:2,capabilities:["observe_v1"],maxVisitors:8,maxFrameBytes:4096,leaseSeconds:5)))
    }

    func testSharedStatusLegacyAndCurrentReadback() throws {
        var legacy:[String:Any]=["available":true,"version":1,"state":"observation_only","members":1,
             "visitors":0,"visitorLimit":32,"regions":[],"ecologyWrites":false]
        func decode(_ raw:[String:Any]) throws -> NOSharedStatusV1 {
            let result=try JSONDecoder().decode(NOSharedStatusV1.self,from:JSONSerialization.data(withJSONObject:raw))
            try result.validate()
            return result
        }
        XCTAssertNil(try decode(legacy).eventFeed)
        XCTAssertNil(try decode(legacy).displayLayout)
        legacy["eventFeed"]=["stream":String(repeating:"a",count:32),"events":[
            ["sequence":1,"id":String(repeating:"b",count:64),"kind":"members_changed","before":0,"after":1,"sampledAt":1000.0]]]
        XCTAssertEqual(try decode(legacy).eventFeed?.events.count,1)
        legacy["ecologyWrites"]=true
        XCTAssertThrowsError(try decode(legacy))
        let request=try XCTUnwrap(JSONSerialization.jsonObject(with:NODeviceCommand.sharedStatus.encoded()) as? [String:String])
        XCTAssertEqual(request,["op":"shared_status_v1"])
    }

    func testRecoveryCertificateRequiresAllOldSealsAndNoPossibleMajority() throws {
        let a=String(repeating:"a",count:64),b=String(repeating:"b",count:64),c=String(repeating:"c",count:64)
        let parent=String(repeating:"d",count:64),left=String(repeating:"e",count:64),right=String(repeating:"f",count:64)
        let roster=[a,b,c],world=NOPopulationWorld(id:"legacy",epoch:1)
        let vote=NOSharedEnrollmentV1.SealVote(public:a,signature:String(repeating:"a",count:128))
        let choices:[String:String?]=[a:left,b:nil,c:right]
        let cert=NOSharedEnrollmentV1.RecoveryCertificate(proposal:.init(version:2,old:roster,new:roster,parent:parent,abandoned:choices),votes:[a:vote,b:vote,c:vote])
        XCTAssertTrue(cert.valid)
        let command=NOSceneCommand.sharedEnrollmentInstall(owner:a,revision:parent,certificate:cert,world:world)
        XCTAssertTrue(command.requiresBLE);XCTAssertTrue(command.isMutation)
        let raw=try XCTUnwrap(JSONSerialization.jsonObject(with:command.encoded()) as? [String:Any])
        let evidence=try XCTUnwrap(raw["certificate"] as? [String:Any])
        let proposal=try XCTUnwrap(evidence["proposal"] as? [String:Any])
        let abandoned=try XCTUnwrap(proposal["abandoned"] as? [String:Any])
        XCTAssertTrue(abandoned[b] is NSNull)
        XCTAssertFalse(NOSharedEnrollmentV1.RecoveryCertificate(proposal:cert.proposal,votes:[a:vote,b:vote]).valid)
        XCTAssertFalse(NOSharedEnrollmentV1.RecoveryCertificate(proposal:.init(version:2,old:roster,new:roster,parent:parent,abandoned:[a:left,b:left,c:right]),votes:cert.votes).valid)
    }

    func testSharedEnrollmentBatchReadbackAndBaselineConflict() throws {
        let a=String(repeating:"a",count:64),b=String(repeating:"b",count:64),r=String(repeating:"c",count:64)
        let certA="-----BEGIN CERTIFICATE-----\nYQ==\n-----END CERTIFICATE-----\n"
        let certB="-----BEGIN CERTIFICATE-----\nYg==\n-----END CERTIFICATE-----\n"
        func info(_ id:String,_ cert:String,_ address:String,revision:String?,enabled:Bool,pins:[String:String]) throws -> NOSharedEnrollmentV1.Info {
            let raw:[String:Any]=["version":1,"owner":id,"certificate":cert,"policyRevision":revision.map{$0 as Any} ?? NSNull(),"enabled":enabled,"peerPins":pins,
                "address":address,"network":"192.168.1.0/24","port":5000,"worldId":"legacy","worldEpoch":1]
            return try JSONDecoder().decode(NOSharedEnrollmentV1.Info.self,from:JSONSerialization.data(withJSONObject:raw))
        }
        let first=try info(a,certA,"192.168.1.10",revision:nil,enabled:false,pins:[:])
        let second=try info(b,certB,"192.168.1.11",revision:nil,enabled:false,pins:[:])
        let group=try NOSharedEnrollmentV1.Group(devices:[first,second])
        XCTAssertTrue(try group.needsApply(local:first))
        XCTAssertTrue(try group.permitsInitialSetup())
        let pins=try group.targetPins(for:a)
        let published=try info(a,certA,"192.168.1.10",revision:r,enabled:true,pins:pins)
        XCTAssertTrue(try NOSharedEnrollmentV1.Group(devices:[published,second]).permitsInitialSetup())
        let revoked=try info(a,certA,"192.168.1.10",revision:r,enabled:false,pins:[:])
        XCTAssertFalse(try NOSharedEnrollmentV1.Group(devices:[revoked,second]).permitsInitialSetup())
        XCTAssertFalse(try group.needsApply(local:info(a,certA,"192.168.1.10",revision:r,enabled:true,pins:pins)))
        XCTAssertThrowsError(try group.needsApply(local:info(a,certA,"192.168.1.10",revision:r,enabled:false,pins:[:])))
        XCTAssertThrowsError(try group.needsApply(local:info(a,certA,"192.168.1.10",revision:r,enabled:true,pins:[b:r])))
    }

    func testSharedEnrollmentCommandsAreOwnerBLEOnly() throws {
        let world=NOPopulationWorld(id:"legacy",epoch:7)
        let a=String(repeating:"a",count:64),b=String(repeating:"b",count:64)
        let certA="-----BEGIN CERTIFICATE-----\nYQ==\n-----END CERTIFICATE-----\n"
        let certB="-----BEGIN CERTIFICATE-----\nYg==\n-----END CERTIFICATE-----\n"
        func info(_ id:String,_ cert:String,_ address:String,_ network:String="192.168.1.0/24") throws -> NOSharedEnrollmentV1.Info {
            let payload:[String:Any]=["version":1,"owner":id,"certificate":cert,"policyRevision":NSNull(),"enabled":false,
                 "address":address,"network":network,"port":5000,"worldId":world.id,"worldEpoch":world.epoch]
            return try JSONDecoder().decode(NOSharedEnrollmentV1.Info.self,from:JSONSerialization.data(withJSONObject:payload))
        }
        let first=try info(a,certA,"192.168.1.10"),second=try info(b,certB,"192.168.1.11")
        let group=try NOSharedEnrollmentV1.Group(devices:[first,second])
        let query=NOSceneCommand.sharedEnrollmentInfo(world:world)
        XCTAssertTrue(query.requiresBLE)
        XCTAssertFalse(query.isMutation)
        let apply=try group.command(for:first)
        XCTAssertTrue(apply.requiresBLE)
        XCTAssertTrue(apply.isMutation)
        XCTAssertNil(apply.expectedRevision)
        let object=try XCTUnwrap(JSONSerialization.jsonObject(with:apply.encoded()) as? [String:Any])
        XCTAssertEqual(object["owner"] as? String,a)
        XCTAssertEqual(object["certificates"] as? [String],[certB])
        XCTAssertTrue(object["expectedPolicyRevision"] is NSNull)
        XCTAssertEqual(object["worldEpoch"] as? Int,7)
        XCTAssertThrowsError(try NOSharedEnrollmentV1.Group(devices:[first,first]))
        XCTAssertThrowsError(try NOSharedEnrollmentV1.Group(devices:[first,info(b,certB,"192.168.2.11","192.168.2.0/24")]))
        XCTAssertThrowsError(try NOSceneCommand.sharedEnrollmentApply(owner:a,revision:nil,certificates:[certB,certB],world:world).encoded())
    }

    func testSharedControlOwnerWireAndReply() throws {
        let world=NOPopulationWorld(id:"legacy",epoch:7)
        let read=NOSceneCommand.sharedControl(paused:nil,revision:nil,world:world)
        let write=NOSceneCommand.sharedControl(paused:true,revision:0,world:world)
        XCTAssertFalse(read.isMutation)
        XCTAssertTrue(write.isMutation)
        let envelope=try XCTUnwrap(JSONSerialization.jsonObject(with:write.encoded()) as? [String:Any])
        XCTAssertEqual(envelope["op"] as? String,"shared_control_v1")
        XCTAssertEqual(envelope["paused"] as? Bool,true)
        XCTAssertEqual(envelope["revision"] as? Int,0)
        XCTAssertEqual(envelope["worldEpoch"] as? Int,7)
        XCTAssertThrowsError(try NOSceneCommand.sharedControl(paused:true,revision:nil,world:world).encoded())
        let result=Data(#"{"version":1,"paused":true,"revision":1,"worldId":"legacy","worldEpoch":7,"ecologyWrites":false}"#.utf8)
        let decoded=try JSONDecoder().decode(NOSharedControlV1.self,from:result)
        try decoded.validate(world:world)
        XCTAssertThrowsError(try decoded.validate(world:.init(id:"legacy",epoch:8)))
    }

    func testSharedHistoryCursorAndPageValidation() throws {
        let world=NOPopulationWorld(id:"legacy",epoch:7)
        let ids=(1...6).map { String(repeating:String($0),count:64) }
        let rows:[[String:Any]]=ids.enumerated().map { i,id in
            ["id":id,"subject":UUID().uuidString,"species":"orca","generation":0,"sourceHead":10-i]
        }
        let cursor=NOSharedHistoryV1.Cursor(id:ids[5],sourceHead:5)
        let command=NOSceneCommand.sharedHistory(before:cursor,world:world)
        XCTAssertFalse(command.isMutation)
        XCTAssertNil(command.expectedRevision)
        let request=try XCTUnwrap(JSONSerialization.jsonObject(with:command.encoded()) as? [String:Any])
        XCTAssertEqual(request["op"] as? String,"shared_history_v1")
        var value:[String:Any]=["version":1,"worldId":"legacy","worldEpoch":7,"ecologyWrites":false,"available":true,"departures":rows,"next":["id":cursor.id,"sourceHead":cursor.sourceHead]]
        func decode(_ before:NOSharedHistoryV1.Cursor?=nil) throws -> NOSharedHistoryV1 {
            let reply=try JSONDecoder().decode(NOSharedHistoryV1.self,from:JSONSerialization.data(withJSONObject:value))
            try reply.validate(world:world,before:before)
            return reply
        }
        XCTAssertEqual(try decode().next,cursor)
        XCTAssertThrowsError(try decode(cursor))
        value["departures"]=Array(rows.reversed())
        XCTAssertThrowsError(try decode())
        value["departures"]=[rows[0]]
        XCTAssertThrowsError(try decode())
        value.removeValue(forKey:"next")
        XCTAssertEqual(try decode().departures?.count,1)
        value["worldEpoch"]=8
        XCTAssertThrowsError(try decode())
    }

    func testSharedLifecycleOwnerReplyAndDepartureBinding() throws {
        let world=NOPopulationWorld(id:"legacy",epoch:7)
        let id=String(repeating:"a",count:64)
        let uid="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        let departureJSON=["id":id,"subject":uid,"species":"humpback_whale","generation":2,"sourceHead":7] as [String:Any]
        let departure=try JSONDecoder().decode(NOSharedControlV1.Escrow.Departure.self,from:JSONSerialization.data(withJSONObject:departureJSON))
        XCTAssertTrue(departure.valid)
        let request=NOSceneCommand.sharedLifecycle(id:id,world:world)
        XCTAssertFalse(request.isMutation)
        XCTAssertNil(request.expectedRevision)
        let command=try XCTUnwrap(JSONSerialization.jsonObject(with:request.encoded()) as? [String:Any])
        XCTAssertEqual(command["op"] as? String,"shared_lifecycle_v1")
        XCTAssertEqual(command["id"] as? String,id)
        XCTAssertThrowsError(try NOSceneCommand.sharedLifecycle(id:"invalid",world:world).encoded())
        var reply:[String:Any]=["version":1,"worldId":"legacy","worldEpoch":7,"id":id,"ecologyWrites":false,
                                 "available":true,"subject":uid,"generation":2,"state":"dead",
                                 "death":["at":123,"age":456,"cause":"predation"]]
        func decode(_ value:[String:Any]) throws -> NOSharedLifecycleV1 {
            let result=try JSONDecoder().decode(NOSharedLifecycleV1.self,from:JSONSerialization.data(withJSONObject:value))
            try result.validate(world:world,departure:departure)
            return result
        }
        XCTAssertEqual(try decode(reply).death?.cause,"predation")
        reply["generation"]=1
        XCTAssertThrowsError(try decode(reply))
        reply["generation"]=2;reply["state"]="alive"
        XCTAssertThrowsError(try decode(reply))
        reply.removeValue(forKey:"death")
        XCTAssertEqual(try decode(reply).state,"alive")
        reply["available"]=false
        XCTAssertThrowsError(try decode(reply))
        for key in ["subject","generation","state"] { reply.removeValue(forKey:key) }
        XCTAssertFalse(try decode(reply).available)
        reply["worldEpoch"]=8
        XCTAssertThrowsError(try decode(reply))
    }

    func testSharedCarcassSubsetAndRecentDeparturesValidation() throws {
        let id=String(repeating:"a",count:64)
        let counts=["pending":1,"delivered":2,"refunded":0,"unverified":0]
        let empty=["pending":0,"delivered":0,"refunded":0,"unverified":0]
        let departure:[String:Any]=["id":id,"subject":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","species":"orca","generation":0,"sourceHead":9]
        var value:[String:Any]=["available":true,"pendingExports":1,"verifiedDeliveries":3,"refundedExports":0,
                                "unverifiedReceipts":0,"historyCapacity":8320,"resourceBreakdown":["stock":empty,"organic":counts,"mineral":empty],
                                "carcassTransfers":["pending":1,"delivered":1,"refunded":0,"unverified":0],"recentExports":[departure]]
        func valid(_ v:[String:Any]) throws -> Bool {
            try JSONDecoder().decode(NOSharedControlV1.Escrow.self,from:JSONSerialization.data(withJSONObject:v)).valid
        }
        XCTAssertTrue(try valid(value))
        value["recentExports"]=[departure,departure]
        XCTAssertFalse(try valid(value))
        value["recentExports"]=[departure]
        value["carcassTransfers"]=["pending":1,"delivered":3,"refunded":0,"unverified":0]
        XCTAssertFalse(try valid(value))
    }

    func testContactUnknownExpiredDoesNotImplyMiss() throws {
        func decode(_ raw:String) throws -> NOSharedControlV1.Escrow.ContactCounts {
            try JSONDecoder().decode(NOSharedControlV1.Escrow.ContactCounts.self,from:Data(raw.utf8))
        }
        let legacy=try decode(#"{"pending":1,"confirmedHits":0,"confirmedMisses":0,"unverified":0}"#)
        XCTAssertTrue(legacy.valid)
        XCTAssertNil(legacy.unknownExpired)
        let retired=try decode(#"{"pending":0,"confirmedHits":0,"confirmedMisses":0,"unverified":0,"unknownExpired":1}"#)
        XCTAssertTrue(retired.valid)
        XCTAssertEqual(retired.unknownExpired,1)
        XCTAssertEqual(retired.confirmedMisses,0)
        XCTAssertFalse(try decode(#"{"pending":0,"confirmedHits":0,"confirmedMisses":0,"unverified":0,"unknownExpired":-1}"#).valid)
    }

    func testSharedControlEscrowBackwardCompatibilityAndBounds() throws {
        let world=NOPopulationWorld(id:"legacy",epoch:7)
        let base=#"{"version":1,"paused":true,"revision":1,"worldId":"legacy","worldEpoch":7,"ecologyWrites":false"#
        func decode(_ escrow:String?) throws -> NOSharedControlV1 {
            let raw=base+(escrow.map { ",\"escrow\":"+$0 } ?? "")+"}"
            let result=try JSONDecoder().decode(NOSharedControlV1.self,from:Data(raw.utf8))
            try result.validate(world:world)
            return result
        }
        XCTAssertNil(try decode(nil).escrow)
        XCTAssertEqual(try decode(#"{"available":false}"#).escrow?.available,false)
        XCTAssertEqual(try decode(#"{"available":true,"pendingExports":2,"verifiedDeliveries":3,"refundedExports":1,"unverifiedReceipts":1}"#).escrow?.pendingExports,2)
        let extended=#"{"available":true,"pendingExports":2,"verifiedDeliveries":200,"refundedExports":3,"unverifiedReceipts":1,"historyCapacity":8320,"resourceBreakdown":{"stock":{"pending":1,"delivered":130,"refunded":2,"unverified":1},"organic":{"pending":1,"delivered":40,"refunded":1,"unverified":0},"mineral":{"pending":0,"delivered":30,"refunded":0,"unverified":0}}}"#
        let escrow=try XCTUnwrap(decode(extended).escrow)
        XCTAssertEqual(escrow.resourceBreakdown?["stock"]?.delivered,130)
        XCTAssertEqual(escrow.verifiedDeliveries,200)
        let archived=#"{"available":true,"pendingExports":2,"verifiedDeliveries":10000,"refundedExports":0,"unverifiedReceipts":1,"historyCapacity":8320,"retainedResourceEvents":20004,"resourceBreakdown":{"stock":{"pending":1,"delivered":10000,"refunded":0,"unverified":1},"organic":{"pending":1,"delivered":0,"refunded":0,"unverified":0},"mineral":{"pending":0,"delivered":0,"refunded":0,"unverified":0}}}"#
        XCTAssertEqual(try decode(archived).escrow?.retainedResourceEvents,20004)
        let residentHistory=#"{"available":true,"pendingExports":2,"verifiedDeliveries":200,"refundedExports":1,"unverifiedReceipts":1,"retainedResidentEvents":300}"#
        XCTAssertEqual(try decode(residentHistory).escrow?.retainedResidentEvents,300)
        XCTAssertThrowsError(try decode(residentHistory.replacingOccurrences(of:"\"retainedResidentEvents\":300",with:"\"retainedResidentEvents\":202")))
        XCTAssertThrowsError(try decode(residentHistory.replacingOccurrences(of:"\"retainedResidentEvents\":300",with:"\"retainedResidentEvents\":-1")))
        let both=String(archived.dropLast())+",\"retainedResidentEvents\":300}"
        XCTAssertEqual(try decode(both).escrow?.retainedResidentEvents,300)
        let peers=String(archived.dropLast())+",\"peerBreakdown\":{\""+String(repeating:"a",count:64)+"\":{\"pending\":2,\"delivered\":10000,\"refunded\":0,\"unverified\":1}}}"
        XCTAssertEqual(try decode(peers).escrow?.peerBreakdown?.count,1)
        let wrongPeerTotals=String(peers.dropLast(3)) // deliberately malformed
        XCTAssertThrowsError(try decode(wrongPeerTotals))
        XCTAssertThrowsError(try decode(peers.replacingOccurrences(of:"\"delivered\":10000,\"refunded\":0,\"unverified\":1}}}",with:"\"delivered\":9999,\"refunded\":0,\"unverified\":1}}}")))
        XCTAssertThrowsError(try decode(archived.replacingOccurrences(of:"\"retainedResourceEvents\":20004",with:"\"retainedResourceEvents\":1")))
        XCTAssertThrowsError(try decode(archived.replacingOccurrences(of:"\"retainedResourceEvents\":20004",with:"\"retainedResourceEvents\":2147483648")))
        XCTAssertThrowsError(try decode(extended.replacingOccurrences(of:"\"verifiedDeliveries\":200",with:"\"verifiedDeliveries\":199")))
        XCTAssertThrowsError(try decode(extended.replacingOccurrences(of:"\"historyCapacity\":8320",with:"\"historyCapacity\":9000")))
        XCTAssertThrowsError(try decode(extended.replacingOccurrences(of:"\"mineral\"",with:"\"unknown\"")))
        for invalid in [#"{"available":true}"#,#"{"available":false,"pendingExports":0}"#,#"{"available":true,"pendingExports":0,"verifiedDeliveries":0,"refundedExports":0,"unverifiedReceipts":1}"#,#"{"available":true,"pendingExports":128,"verifiedDeliveries":1,"refundedExports":0,"unverifiedReceipts":0}"#] {
            XCTAssertThrowsError(try decode(invalid))
        }
    }

    func testObservationCameraOwnerWriteWire() throws {
        let world=NOPopulationWorld(id:"legacy",epoch:2)
        let uid="12345678-1234-4234-8234-123456789abc"
        let command=NOSceneCommand.observeCamera(mode:"follow",uuid:uid,world:world)
        XCTAssertTrue(command.isMutation)
        XCTAssertNil(command.expectedRevision)
        let raw=try XCTUnwrap(JSONSerialization.jsonObject(with:command.encoded()) as? [String:Any])
        XCTAssertEqual(raw["op"] as? String,"observe_camera_v1")
        XCTAssertEqual(raw["uuid"] as? String,uid)
        XCTAssertThrowsError(try NOSceneCommand.observeCamera(mode:"manual",uuid:uid,world:world).encoded())
        XCTAssertThrowsError(try NOSceneCommand.observeCamera(mode:"follow",uuid:nil,world:world).encoded())
        let receipt=try JSONDecoder().decode(NOObserveCameraReceipt.self,from:Data(#"{"version":1,"worldId":"legacy","worldEpoch":2,"request":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","queued":true}"#.utf8))
        try receipt.validate(world:world)
        XCTAssertThrowsError(try receipt.validate(world:NOPopulationWorld(id:"legacy",epoch:3)))
        let read=NOSceneCommand.observeCameraStatus(request:receipt.request,world:world)
        XCTAssertFalse(read.isMutation)
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:read.encoded()) as? [String:Any])
        XCTAssertEqual(body["op"] as? String,"observe_camera_status_v1")
        XCTAssertThrowsError(try NOSceneCommand.observeCameraStatus(request:"../private",world:world).encoded())
        let status=try JSONDecoder().decode(NOObserveCameraStatus.self,from:Data(#"{"version":1,"worldId":"legacy","worldEpoch":2,"request":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","rendered":true}"#.utf8))
        try status.validate(world:world,request:receipt.request)
        XCTAssertThrowsError(try status.validate(world:world,request:String(repeating:"b",count:32)))
    }
    private func config(_ id: String = "custom_a") -> NOSceneConfig {
        .init(schemaVersion:1,id:id,name:"Ocean",visual:.init(background:"#020B12",glow:1,brightness:1,bubbles:30,seaweed:18,scale:0,dayNight:false,expressions:["life","eco"]),
              environment:.init(currentX:0,currentY:0,temperature:24,salinity:35,aeration:0.7,light:0.8),
              rules:.init(mode:"pet",breeding:true,genetics:true,predation:true,lethal:true,territory:true,symbiosis:true,environment:true),
              population:["neon_fish":20],decorations:[.init(id:"cave_1",kind:"cave",x:0.5,y:0.8,scale:1,rotation:0,z:0,color:"#537589",radius:80)])
    }
    private func object(_ command: NOSceneCommand) throws -> [String:Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with:command.encoded()) as? [String:Any])
    }
    func testMicrohabitatWireAndValidation() throws {
        var value = config()
        value.schemaVersion = 2
        value.ecology = .init(lightFactor:1,currentFactor:1,reefGrowthFactor:1,sedimentTrapFactor:1,vegetationGrowthFactor:1,erosionFactor:1)
        value.microhabitat = .init(substrates:[.init(region:19,kind:"sand")],shelters:[.init(id:"cave_1",entrance:8,slots:2)])
        try value.validate()
        let bytes = try JSONEncoder().encode(value)
        try NOSceneConfig.validateShape(bytes)
        XCTAssertEqual(try JSONDecoder().decode(NOSceneConfig.self,from:bytes),value)
        let patch = try XCTUnwrap(try object(.patch(value,revision:3))["patch"] as? [String:Any])
        XCTAssertNotNil(patch["microhabitat"])
        var old = value
        old.microhabitat = nil
        let oldPatch = try XCTUnwrap(try object(.patch(old,revision:3))["patch"] as? [String:Any])
        XCTAssertNil(oldPatch["microhabitat"])
        value.microhabitat?.substrates.append(.init(region:19,kind:"reef"))
        XCTAssertThrowsError(try value.validate())
        value.microhabitat = .init(shelters:[.init(id:"missing",entrance:8,slots:2)])
        XCTAssertThrowsError(try value.validate())
    }
    func testCapacityDiagnosticsAndNoImplicitExpansion() throws {
        let raw: [String:Any] = [
            "revision":1,"recommendedInitial":200,"initialCount":0,"runtimeLimit":100,
            "renderLimit":100,"residentCount":80,"visibleCount":75,"reservedBirths":5,
            "visitorLimit":0,"visitorCount":0,"lineageCount":4089,"lineageLimit":4096,"foodLimit":180,
            "available":2,"nativeExplorationMax":500,"expandedCapacityEnabled":false,
            "worldCoordinates":["width":1280,"height":720,"unit":"logicalPixel"]
        ]
        func decode(_ value:[String:Any]) throws -> NOPopulationCapacityV1 {
            try JSONDecoder().decode(NOPopulationCapacityV1.self,from:JSONSerialization.data(withJSONObject:value))
        }
        for ceiling in [100,200,300,500,1000] {
            var value=raw;value["nativeExplorationMax"]=ceiling
            let result=try decode(value)
            XCTAssertEqual(result.nativeExplorationMax,ceiling)
            XCTAssertTrue(result.valid(legacyAvailable:2))
        }
        var bad=raw;bad["runtimeLimit"]=500;bad["expandedCapacityEnabled"]=true
        XCTAssertFalse(try decode(bad).valid(legacyAvailable:2))
        bad=raw;bad["visitorCount"]=1
        XCTAssertFalse(try decode(bad).valid(legacyAvailable:2))
        bad=raw;bad["available"]=15
        XCTAssertFalse(try decode(bad).valid(legacyAvailable:15))
        var legacy=raw
        for key in ["visitorCount","lineageCount","lineageLimit","foodLimit"] { legacy.removeValue(forKey:key) }
        XCTAssertTrue(try decode(legacy).valid(legacyAvailable:2))
    }
    func testCompanionCommandWire() throws {
        let world=NOPopulationWorld(id:"legacy",epoch:5)
        let uid=UUID(),request=UUID()
        let command=NOPopulationCommand.companion(species:"blue_whale",uuid:uid,name:"蓝鲸",favorite:true,protected:false,revision:3,request:request,world:world)
        let value=try object(.population(command))
        XCTAssertTrue(command.isMutation)
        XCTAssertEqual(value["op"] as? String,"population_companion")
        XCTAssertEqual(value["name"] as? String,"蓝鲸")
        XCTAssertEqual(value["favorite"] as? Bool,true)
        XCTAssertEqual(value["protected"] as? Bool,false)
        XCTAssertEqual(value["worldEpoch"] as? Int,5)
        XCTAssertEqual(command.requestID,request)
        XCTAssertThrowsError(try NOPopulationCommand.companion(species:"blue_whale",uuid:uid,name:String(repeating:"a",count:33),favorite:true,protected:false,revision:3,request:request,world:world).encoded())
    }
    func testScopedSettingsWireAndRecoveryIntent() throws {
        let world=NOPopulationWorld(id:"legacy",epoch:19)
        let read=NOSceneCommand.worldSetting(kind:"mode",frame:nil,world:nil)
        XCTAssertFalse(read.isMutation)
        let command=NOSceneCommand.worldSetting(kind:"mode",frame:Data([1,1,2,0,0,0,0]),world:world)
        let json=try object(command)
        XCTAssertTrue(command.isMutation)
        XCTAssertEqual(json["frame"] as? String,"01010200000000")
        XCTAssertEqual(json["worldEpoch"] as? Int,19)
        XCTAssertThrowsError(try NOSceneCommand.worldSetting(kind:"mode",frame:Data([1]),world:nil).encoded())
        let reply=try JSONDecoder().decode(NOWorldSettingReply.self,from:Data(#"{"worldId":"legacy","worldEpoch":19,"status":"0102"}"#.utf8))
        XCTAssertEqual(try reply.decoded(expected:world).0,Data([1,2]))
        XCTAssertThrowsError(try reply.decoded(expected:.init(id:"legacy",epoch:18)))
        let bad=try JSONDecoder().decode(NOWorldSettingReply.self,from:Data(#"{"worldId":"legacy","worldEpoch":19,"status":"🦈"}"#.utf8))
        XCTAssertThrowsError(try bad.decoded())
        let pending=NOPopulationPending(device:UUID(),ownerSlot:1,request:UUID(),world:world)
        let decoded=try JSONDecoder().decode(NOPopulationPending.self,from:JSONEncoder().encode(pending))
        XCTAssertEqual(decoded,pending)
        XCTAssertFalse(decoded.query.isMutation)
    }
    func testWorldScopedPopulationAndReceipt() throws {
        let request=UUID()
        let world=NOPopulationWorld(id:"legacy",epoch:3)
        let command=NOPopulationCommand.habitatPolicy("free",revision:0,request:request,world:world)
        let json=try object(.population(command))
        XCTAssertEqual(json["worldId"] as? String,"legacy")
        XCTAssertEqual(json["worldEpoch"] as? Int,3)
        let query=NOPopulationCommand.receipt(request,world:world)
        XCTAssertFalse(query.isMutation)
        XCTAssertEqual(try object(.population(query))["op"] as? String,"population_receipt")
        let raw=Data(#"{"ok":true,"revision":1,"habitatPolicy":"free","affected":[],"worldId":"legacy","worldEpoch":3}"#.utf8)
        let reply=try JSONDecoder().decode(NOPopulationReply.self,from:raw)
        try reply.validate(for:command)
        try reply.validate(for:query)
        XCTAssertThrowsError(try reply.validate(for:.receipt(request,world:.init(id:"legacy",epoch:4))))
        XCTAssertThrowsError(try NOPopulationCommand.receipt(request,world:.init(id:"../bad",epoch:3)).encoded())
    }
    func testHabitatPolicyAndLegacyCatalog() throws {
        let id = UUID()
        let command = NOPopulationCommand.habitatPolicy("free",revision:3,request:id)
        let json = try object(.population(command))
        XCTAssertEqual(json["op"] as? String,"population_policy")
        XCTAssertEqual(json["policy"] as? String,"free")
        XCTAssertEqual(json["revision"] as? Int,3)
        XCTAssertTrue(command.isMutation)
        XCTAssertThrowsError(try NOPopulationCommand.habitatPolicy("invalid",revision:3,request:id).encoded())
        let legacy = #"{"ok":true,"revision":3,"capacity":4,"species":[{"id":"orca","count":0,"available":false,"managed":false}]}"#
        let old = try JSONDecoder().decode(NOPopulationReply.self,from:Data(legacy.utf8))
        try old.validate(for:.catalog)
        XCTAssertNil(old.habitatPolicy)
        XCTAssertNil(old.species?.first?.habitatReason)
        let modern = #"{"ok":true,"revision":3,"capacity":4,"habitatPolicy":"strict","habitatBiome":"pacific_reef","habitatTemperature":27,"species":[{"id":"emperor_penguin","count":0,"available":false,"managed":false,"habitatReason":"region_mismatch","recommendedBiomes":["southern_ice","southern_shelf"]}]}"#
        let new = try JSONDecoder().decode(NOPopulationReply.self,from:Data(modern.utf8))
        try new.validate(for:.catalog)
        XCTAssertEqual(new.species?.first?.habitatReason,"region_mismatch")
        let invalid = try JSONDecoder().decode(NOPopulationReply.self,from:Data(modern.replacingOccurrences(of:"region_mismatch",with:"ok").utf8))
        XCTAssertThrowsError(try invalid.validate(for:.catalog))
        let reply = try JSONDecoder().decode(NOPopulationReply.self,from:Data(#"{"ok":true,"revision":4,"habitatPolicy":"free","affected":[]}"#.utf8))
        try reply.validate(for:command)
    }
    func testHabitatDiagnosticsFutureReasonAndPreview() throws {
        let raw = #"{"ok":true,"revision":1,"capacity":5,"policyImpact":{"strict":{"orca":2},"free":{},"fantasy":{}},"species":[{"id":"orca","count":2,"available":false,"managed":true,"habitatReason":"future_reason","habitatDiagnostic":{"reasons":["future_reason","low_oxygen"],"risk":"high","current":{"temperatureC":20},"ranges":{"temperatureC":[-2,28]}}}]}"#
        let reply=try JSONDecoder().decode(NOPopulationReply.self,from:Data(raw.utf8))
        try reply.validate(for:.catalog)
        XCTAssertEqual(reply.policyImpact?["strict"]?["orca"],2)
        XCTAssertEqual(reply.species?.first?.habitatDiagnostic?.reasons.count,2)
        let invalid=try JSONDecoder().decode(NOPopulationReply.self,from:Data(raw.replacingOccurrences(of:"[-2,28]",with:"[28,-2]").utf8))
        XCTAssertThrowsError(try invalid.validate(for:.catalog))
    }
    func testSceneSchemaAndIdentity() throws {
        let value = config()
        try value.validate()
        let bytes = try JSONEncoder().encode(value)
        try NOSceneConfig.validateShape(bytes)
        XCTAssertEqual(try JSONDecoder().decode(NOSceneConfig.self,from:bytes),value)
        XCTAssertFalse(NOSceneSchema.id("Bad"))
        XCTAssertFalse(NOSceneSchema.id("abc\n"))
        XCTAssertFalse(NOSceneSchema.color("#ffffff\n"))
        XCTAssertThrowsError(try config("a-b").validate())
    }
    func testOptionalCognitionSummaryCompatibility() throws {
        let base: [String:Any] = ["uuid":"00000000-0000-4000-8000-000000000001","sex":"female","stage":"adult","age":20,"health":100,"energy":80,"satiety":80,"stress":10,"action":"cruise"]
        func decode(_ value: [String:Any]) throws -> NOPopulationIndividual {
            try JSONDecoder().decode(NOPopulationIndividual.self,from:JSONSerialization.data(withJSONObject:value))
        }
        XCTAssertNil(try decode(base).cognition)
        var current = base
        current["cognition"]=["version":1,"tier":"advanced","evidence":"game_approximation","enabled":true,"recordCount":3]
        XCTAssertEqual(try decode(current).cognition?.supported,true)
        current["cognition"]=["version":2,"unknownPayload":["future":true]]
        XCTAssertEqual(try decode(current).cognition?.supported,false)
        current["cognition"]=["version":1,"tier":"response_only","evidence":"game_approximation","enabled":true,"recordCount":9]
        XCTAssertEqual(try decode(current).cognition?.supported,false)
        current["cognition"]="malformed"
        XCTAssertEqual(try decode(current).cognition?.supported,false)
    }
    func testNumericAndPopulationBounds() throws {
        var v = config(); v.environment.currentX = 36
        XCTAssertThrowsError(try v.validate())
        v = config(); v.visual.brightness = 0.1
        XCTAssertThrowsError(try v.validate())
        v = config(); v.population = ["a":100,"b":1]
        XCTAssertThrowsError(try v.validate())
        v = config(); v.visual.expressions = ["life","life"]
        XCTAssertThrowsError(try v.validate())
        v = config(); v.decorations[0].radius = 0
        XCTAssertThrowsError(try v.validate())
        v = config(); v.decorations[0].id = "anemone_reserved"
        XCTAssertThrowsError(try v.validate())
    }
    func testImportExactShape() throws {
        let bytes = try JSONEncoder().encode(config())
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with:bytes) as? [String:Any])
        obj["script"] = "not allowed"
        XCTAssertThrowsError(try NOSceneConfig.validateShape(JSONSerialization.data(withJSONObject:obj)))
        obj.removeValue(forKey:"script")
        var environment = try XCTUnwrap(obj["environment"] as? [String:Any])
        environment["unknown"] = 1
        obj["environment"] = environment
        XCTAssertThrowsError(try NOSceneConfig.validateShape(JSONSerialization.data(withJSONObject:obj)))
    }
    func testReadAndMutationEncoding() throws {
        XCTAssertEqual(try object(.list)["op"] as? String,"list")
        XCTAssertEqual(try object(.get("classic"))["id"] as? String,"classic")
        XCTAssertEqual(try object(.export("classic"))["op"] as? String,"export")
        let clone = try object(.clone(source:"classic",newID:"custom_a",name:"Ocean",revision:3))
        XCTAssertEqual(clone["newId"] as? String,"custom_a")
        XCTAssertEqual(clone["revision"] as? Int,3)
        XCTAssertThrowsError(try NOSceneCommand.clone(source:"classic",newID:"deep_ocean",name:"Bad",revision:3).encoded())
        XCTAssertThrowsError(try NOSceneCommand.patch(config("classic"),revision:3).encoded())
        XCTAssertEqual(try object(.importScene(config(),revision:3))["op"] as? String,"import")
        XCTAssertEqual(try object(.save(config(),revision:3))["op"] as? String,"save")
        XCTAssertEqual(try object(.delete("custom_a",revision:3))["op"] as? String,"delete")
        XCTAssertThrowsError(try NOSceneCommand.activate("classic",revision:.max).encoded())
    }
    func testPreviewContainsOnlyVisualAndDecorations() throws {
        let data = try object(.preview(config(),revision:7))
        let patch = try XCTUnwrap(data["patch"] as? [String:Any])
        XCTAssertEqual(Set(patch.keys),["visual","decorations"])
        XCTAssertEqual(try object(.cancelPreview(revision:8))["op"] as? String,"cancel_preview")
        let full = try XCTUnwrap(try object(.patch(config(),revision:7))["patch"] as? [String:Any])
        XCTAssertEqual(Set(full.keys),["name","visual","environment","rules","population","decorations"])
    }
    func testScheduleSortedAndValidated() throws {
        let entries: [NOSceneScheduleEntry] = [.init(minute:1320,id:"deep_ocean"),.init(minute:420,id:"classic")]
        let data = try object(.schedule(entries,revision:4))
        let sorted = try XCTUnwrap(data["entries"] as? [[String:Any]])
        XCTAssertEqual(sorted.first?["minute"] as? Int,420)
        XCTAssertThrowsError(try NOSceneCatalog.validateSchedule([.init(minute:1440,id:"classic")]))
        XCTAssertThrowsError(try NOSceneCatalog.validateSchedule([entries[0],entries[0]]))
        XCTAssertThrowsError(try NOSceneCatalog.validateSchedule(entries,catalog:["classic"]))
        XCTAssertNoThrow(try NOSceneCommand.schedule([],revision:4).encoded())
    }
    func testRevisionAndEndpointIsolation() throws {
        XCTAssertEqual(NOTransactionEndpoint.device.prefixes.last,"8d7e0033")
        XCTAssertEqual(NOTransactionEndpoint.scene.prefixes.last,"8d7e0023")
        XCTAssertEqual(NOTransactionEndpoint.device.fixedRevision,0)
        XCTAssertNil(NOTransactionEndpoint.scene.fixedRevision)
        try NOSceneReceipt.check(8,expected:7)
        XCTAssertThrowsError(try NOSceneReceipt.check(7,expected:7))
        XCTAssertThrowsError(try NOSceneReceipt.checkJSON(8,receipt:9))
        let reply = NOTransactionV1.Reply.ack(.init(requestID:1,status:.ok,offset:0,revision:7))
        XCTAssertThrowsError(try NOTransactionV1.checkedAck(reply,id:1))
        XCTAssertEqual(try NOTransactionV1.checkedAck(reply,id:1,revision:nil).revision,7)
    }
    func testPageAckRevisionAndCatalogMissingOTA() throws {
        var assembly = try NOTransactionV1.Assembly(requestID:1,total:1)
        let error = NOTransactionV1.Reply.ack(.init(requestID:1,status:.invalid,offset:0,revision:7))
        XCTAssertThrowsError(try assembly.append(error,revision:7)) { XCTAssertEqual($0 as? NOTransactionV1.Failure,.rejected(.invalid)) }
        XCTAssertThrowsError(try assembly.append(error)) { XCTAssertEqual($0 as? NOTransactionV1.Failure,.invalidRevision) }
        let json = #"{"revision":7,"active":"missing_ota","scenes":[{"id":"classic","name":"Classic"}],"schedule":[{"minute":420,"id":"missing_ota"}]}"#
        let catalog = try JSONDecoder().decode(NOSceneCatalog.self,from:Data(json.utf8))
        try catalog.validate()
        XCTAssertThrowsError(try NOSceneCatalog.validateSchedule(catalog.schedule,catalog:["classic"]))
    }
    func testSharedActivityReadOnlyPageAndCursor() throws {
        let world=NOPopulationWorld(id:"legacy",epoch:7)
        let id=String(repeating:"a",count:64)
        let peer=String(repeating:"b",count:64)
        let cursor=NOSharedActivityV1.Cursor(id:id,issuedAt:1000)
        let cmd=NOSceneCommand.sharedActivity(before:cursor,world:world)
        XCTAssertFalse(cmd.isMutation)
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:cmd.encoded()) as? [String:Any])
        XCTAssertEqual(body["op"] as? String,"shared_activity_v1")
        let event:[String:Any]=["id":id,"request":id,"kind":"resource_credit","peer":peer,"issuedAt":1000,
                                "resource":["kind":"stock","mass":2.5]]
        let payload:[String:Any]=["version":1,"worldId":"legacy","worldEpoch":7,"ecologyWrites":false,"available":true,"events":[event]]
        let page=try JSONDecoder().decode(NOSharedActivityV1.self,from:JSONSerialization.data(withJSONObject:payload))
        XCTAssertNoThrow(try page.validate(world:world,before:nil))
        XCTAssertThrowsError(try page.validate(world:world,before:cursor))
        var invalid=payload
        invalid["events"]=[event,event]
        let repeated=try JSONDecoder().decode(NOSharedActivityV1.self,from:JSONSerialization.data(withJSONObject:invalid))
        XCTAssertThrowsError(try repeated.validate(world:world,before:nil))
    }
    func testSharedLayoutCASCommandAndGeometry() throws {
        let world=NOPopulationWorld(id:"legacy",epoch:7)
        let a=String(repeating:"a",count:64),b=String(repeating:"b",count:64)
        let g=NOSharedLayoutV1.Geometry(originMm:[0,0],activeMm:[160,90],bezelMm:[5,5,5,5],pixels:[1280,720])
        XCTAssertTrue(g.valid)
        let query=NOSceneCommand.sharedLayout(update:nil,world:world)
        XCTAssertFalse(query.isMutation)
        let update=NOSharedLayoutV1.Update(revision:nil,rosterRevision:a,screens:[.init(slot:a,geometry:g),.init(slot:b,geometry:g)])
        let command=NOSceneCommand.sharedLayout(update:update,world:world)
        XCTAssertTrue(command.isMutation)
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:command.encoded()) as? [String:Any])
        XCTAssertEqual(body["op"] as? String,"shared_layout_v1")
        XCTAssertTrue(body["revision"] is NSNull)
        XCTAssertThrowsError(try NOSceneCommand.sharedLayout(update:.init(revision:nil,rosterRevision:a,screens:[.init(slot:a,geometry:g),.init(slot:a,geometry:g)]),world:world).encoded())
    }
    func testSharedReplayCursorAndGap() throws {
        let world=NOPopulationWorld(id:"legacy",epoch:7)
        let stream=String(repeating:"a",count:32),id=String(repeating:"b",count:64)
        let cursor=NOSharedEventReplayV1.Cursor(stream:stream,sequence:1)
        let command=NOSceneCommand.sharedEventReplay(after:cursor,world:world)
        XCTAssertFalse(command.isMutation)
        let encoded=try XCTUnwrap(JSONSerialization.jsonObject(with:command.encoded()) as? [String:Any])
        XCTAssertEqual(encoded["op"] as? String,"shared_event_replay_v1")
        let row:[String:Any]=["id":id,"sequence":2,"kind":"observation_gap","before":0,"after":1,"sampledAt":1000]
        let payload:[String:Any]=["version":1,"worldId":"legacy","worldEpoch":7,"ecologyWrites":false,"available":true,
                                  "stream":stream,"events":[row],"cursor":["stream":stream,"sequence":2],
                                  "head":2,"reset":false,"truncated":false,"more":false]
        let page=try JSONDecoder().decode(NOSharedEventReplayV1.self,from:JSONSerialization.data(withJSONObject:payload))
        XCTAssertNoThrow(try page.validate(world:world,after:cursor))
        XCTAssertThrowsError(try page.validate(world:world,after:.init(stream:stream,sequence:0)))
    }
    func testIndependentContactHistoryRequiresExactRoleAndOptIn() throws {
        let world=NOPopulationWorld(id:"legacy",epoch:7)
        let cmd=NOSceneCommand.sharedEncounterHistory(before:nil,world:world,includeContacts:true)
        XCTAssertFalse(cmd.isMutation)
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:cmd.encoded()) as? [String:Any])
        XCTAssertEqual(body["includeContacts"] as? Bool,true)
        XCTAssertNil(body["includeInteractions"])
        let id=String(repeating:"a",count:64),peer=String(repeating:"b",count:64)
        let actor="00000000-0000-4000-8000-000000000001",target="00000000-0000-4000-8000-000000000002"
        var event:[String:Any]=["id":id,"request":id,"kind":"contact_hit","peer":peer,"issuedAt":1000,
            "resident":["subject":actor,"species":"orca","generation":0],"encounterTarget":target,
            "contactPurpose":"pursuit","contactRole":"target"]
        func decode(_ value:[String:Any]) throws -> NOSharedActivityV1.Event {
            try JSONDecoder().decode(NOSharedActivityV1.Event.self,from:JSONSerialization.data(withJSONObject:value))
        }
        XCTAssertTrue(try decode(event).valid)
        event["kind"]="contact_attempted"
        XCTAssertFalse(try decode(event).valid)
        event["contactRole"]="source"
        XCTAssertTrue(try decode(event).valid)
        event["contactPurpose"]="defense"
        XCTAssertFalse(try decode(event).valid)
        event["contactPurpose"]="pursuit"
        event["resident"]=["subject":actor,"species":"shark","generation":0]
        XCTAssertFalse(try decode(event).valid)
        event["contactTargetSpecies"]="hawaiian_monk_seal"
        XCTAssertTrue(try decode(event).valid)
        event["contactTargetSpecies"]="blue_whale"
        XCTAssertFalse(try decode(event).valid)
        event["contactTargetSpecies"]="hawaiian_monk_seal"
        let extended=NOSceneCommand.sharedEncounterHistory(before:nil,world:world,includeContacts:true,includeContactSpecies:true)
        let extendedBody=try XCTUnwrap(JSONSerialization.jsonObject(with:extended.encoded()) as? [String:Any])
        XCTAssertEqual(extendedBody["includeContactSpecies"] as? Bool,true)
        XCTAssertThrowsError(try NOSceneCommand.sharedEncounterHistory(before:nil,world:world,includeContactSpecies:true).encoded())
        event["encounterTarget"]=actor
        XCTAssertFalse(try decode(event).valid)
    }

    func testSharedExtendedInteractionHistoryRequiresTargetAndOptIn() throws {
        let world=NOPopulationWorld(id:"legacy",epoch:7)
        let cmd=NOSceneCommand.sharedEncounterHistory(before:nil,world:world,includeInteractions:true)
        XCTAssertFalse(cmd.isMutation)
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:cmd.encoded()) as? [String:Any])
        XCTAssertEqual(body["includeInteractions"] as? Bool,true)
        XCTAssertNil(body["includeBreeding"])
        let old=try XCTUnwrap(JSONSerialization.jsonObject(with:NOSceneCommand.sharedEncounterHistory(before:nil,world:world).encoded()) as? [String:Any])
        XCTAssertNil(old["includeInteractions"])
        let id=String(repeating:"a",count:64),peer=String(repeating:"b",count:64)
        let actor="00000000-0000-4000-8000-000000000001",target="00000000-0000-4000-8000-000000000002"
        func decode(_ event:[String:Any]) throws -> NOSharedActivityV1.Event {
            try JSONDecoder().decode(NOSharedActivityV1.Event.self,from:JSONSerialization.data(withJSONObject:event))
        }
        for kind in ["resident_defended","resident_school_joined","resident_territory_won","resident_territory_lost"] {
            var event:[String:Any]=["id":id,"request":id,"kind":kind,"peer":peer,"issuedAt":1000,
                "resident":["subject":actor,"species":"orca","generation":0],"encounterTarget":target]
            XCTAssertTrue(try decode(event).valid)
            event["encounterTarget"]=actor
            XCTAssertFalse(try decode(event).valid)
            event.removeValue(forKey:"encounterTarget")
            XCTAssertFalse(try decode(event).valid)
        }
    }

    func testSharedEncounterHistoryReadOnlyCommand() throws {
        let world=NOPopulationWorld(id:"legacy",epoch:7)
        let cmd=NOSceneCommand.sharedEncounterHistory(before:nil,world:world)
        XCTAssertFalse(cmd.isMutation)
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:cmd.encoded()) as? [String:Any])
        XCTAssertEqual(body["op"] as? String,"shared_encounter_history_v1")
        XCTAssertNil(body["includeBreeding"])
        let extended=NOSceneCommand.sharedEncounterHistory(before:nil,world:world,includeBreeding:true)
        XCTAssertFalse(extended.isMutation)
        let extendedBody=try XCTUnwrap(JSONSerialization.jsonObject(with:extended.encoded()) as? [String:Any])
        XCTAssertEqual(extendedBody["includeBreeding"] as? Bool,true)
        let father="00000000-0000-4000-8000-000000000001"
        let mother="00000000-0000-4000-8000-000000000002"
        let child="00000000-0000-4000-8000-000000000003"
        var event:[String:Any]=["id":String(repeating:"a",count:64),"request":String(repeating:"b",count:64),
            "peer":String(repeating:"c",count:64),"issuedAt":1000,"kind":"resident_birth",
            "resident":["subject":father,"species":"orca","generation":0],"mother":mother,"offspring":child]
        func valid(_ row:[String:Any]) throws -> Bool {
            try JSONDecoder().decode(NOSharedActivityV1.Event.self,from:JSONSerialization.data(withJSONObject:row)).valid
        }
        XCTAssertTrue(try valid(event))
        event["offspring"]=father
        XCTAssertFalse(try valid(event))
        event.removeValue(forKey:"offspring")
        XCTAssertFalse(try valid(event))
        event["kind"]="resident_conception"
        XCTAssertTrue(try valid(event))
        event["kind"]="resident_import"
        XCTAssertFalse(try valid(event))

    }
}
