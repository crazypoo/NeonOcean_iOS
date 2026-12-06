import XCTest
@testable import NeonOcean_iOS

nonisolated final class NOPlanV3Tests: XCTestCase {
    func testV3DeviceCommandsMatchPiWire() throws {
        let peer="00000000-0000-4000-8000-000000000001"
        let hash=String(repeating:"a",count:64)
        let commands:[(NODeviceCommand,String,String)]=[
            (.scienceStatus,"science_status","science_v1"),
            (.scienceSources,"science_sources","science_source_v1"),
            (.scienceEvidence(speciesId:"orca"),"science_evidence","science_evidence_v1"),
            (.scienceKnowledge(speciesId:nil,kind:"education",limit:1),"science_knowledge","science_knowledge_v1"),
            (.meshContentReconcile(peerId:peer,contentHashes:[hash]),"mesh_content_reconcile","mesh_reconcile_v1"),
            (.intelligenceProfile("orca"),"intelligence_profile","intelligence_v1"),
            (.productLifePassport(peer),"product_life_passport","product_passport_v1"),
            (.notifyStatus,"notify_status","notify_v1")
        ]
        for (command,op,capability) in commands {
            let object=try XCTUnwrap(JSONSerialization.jsonObject(with:command.encoded()) as? [String:Any])
            XCTAssertEqual(object["op"] as? String,op)
            XCTAssertEqual(command.capability,capability)
        }
        let reconcile=try XCTUnwrap(JSONSerialization.jsonObject(with:NODeviceCommand.meshContentReconcile(peerId:peer,contentHashes:[hash]).encoded()) as? [String:Any])
        XCTAssertEqual(reconcile["peerId"] as? String,peer)
        XCTAssertEqual(reconcile["contentHashes"] as? [String],[hash])
        XCTAssertThrowsError(try NODeviceCommand.scienceKnowledge(speciesId:nil,kind:"unknown",limit:1).encoded())
    }

    func testUniverseProjectionAndCommands() throws {
        let raw=Data(#"{"version":1,"defaultOn":true,"enabledOceanIds":["pacific","atlantic","indian","arctic","southern"],"state":"selection_required","completedOceanIds":[],"progress":0}"#.utf8)
        let value=try JSONDecoder().decode(NOWorlds.Universe.self,from:raw)
        XCTAssertTrue(value.valid)
        let request=UUID()
        let initialize=try XCTUnwrap(JSONSerialization.jsonObject(with:NOWorlds.Command.universeInitialize(oceanId:"pacific",request:request,revision:3).encoded()) as? [String:Any])
        XCTAssertEqual(initialize["op"] as? String,"universe_initialize")
        XCTAssertEqual(initialize["oceanId"] as? String,"pacific")
        XCTAssertEqual(initialize["requestId"] as? String,request.uuidString.lowercased())
        let retry=try XCTUnwrap(JSONSerialization.jsonObject(with:NOWorlds.Command.universeRetry(request:request,revision:3).encoded()) as? [String:Any])
        XCTAssertEqual(retry["op"] as? String,"universe_retry")
        XCTAssertThrowsError(try NOWorlds.Command.universeInitialize(oceanId:"unknown",request:request,revision:3).encoded())
    }

    func testRedactedProjectionsRejectEcologyWrites() throws {
        let raw=Data(#"{"version":1,"available":true,"provider":"external_apns_not_configured","subscriptions":0,"enabledSubscriptions":0,"events":0,"deliveries":{"pending":0,"retry":0,"inflight":0,"delivered":0,"dead":0,"superseded":0,"expired":0},"providerCredentialsOnNode":false,"ecologyWrites":false}"#.utf8)
        let value=try JSONDecoder().decode(NOPlanV3.NotifyStatus.self,from:raw)
        XCTAssertTrue(value.validate())
        let unsafe=Data(#"{"version":1,"available":true,"provider":"external_apns_not_configured","subscriptions":0,"enabledSubscriptions":0,"events":0,"deliveries":{"pending":0,"retry":0,"inflight":0,"delivered":0,"dead":0,"superseded":0,"expired":0},"providerCredentialsOnNode":false,"ecologyWrites":true}"#.utf8)
        let rejected=try JSONDecoder().decode(NOPlanV3.NotifyStatus.self,from:unsafe)
        XCTAssertFalse(rejected.validate())
    }

    func testNotificationRegistrationNeverCarriesEcologyCommand() throws {
        let device=UUID(),world=NOPopulationWorld(id:"legacy",epoch:4),request=UUID()
        let endpoint=String(repeating:"a",count:32)
        let command=NOSceneCommand.notifySubscriptionRegister(deviceId:device,world:world,request:request,environment:"sandbox",locale:"en",eventKinds:["members_changed"],endpoint:endpoint,expectedRevision:nil)
        XCTAssertTrue(command.isMutation)
        XCTAssertNil(command.expectedRevision)
        let object=try XCTUnwrap(JSONSerialization.jsonObject(with:command.encoded()) as? [String:Any])
        XCTAssertEqual(object["op"] as? String,"notify_subscription_register")
        XCTAssertEqual(object["requestId"] as? String,request.uuidString.lowercased())
        XCTAssertEqual(object["endpoint"] as? String,endpoint)
        XCTAssertTrue(object["expectedRevision"] is NSNull)
        XCTAssertThrowsError(try NOSceneCommand.notifySubscriptionRegister(deviceId:device,world:world,request:request,environment:"sandbox",locale:"en",eventKinds:["bad"],endpoint:endpoint,expectedRevision:nil).encoded())
    }

    func testMeshConfigurationWireIsExplicitAndBounded() throws {
        let request = UUID()
        let command = NOSceneCommand.meshConfigure(mode: "mesh", publicShare: false, cacheLimitBytes: 64 * 1024 * 1024, request: request, revision: 7)
        XCTAssertTrue(command.isMutation)
        XCTAssertNil(command.expectedRevision)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: command.encoded()) as? [String: Any])
        XCTAssertEqual(object["op"] as? String, "mesh_configure")
        XCTAssertEqual(object["requestId"] as? String, request.uuidString.lowercased())
        XCTAssertEqual(object["revision"] as? Int, 7)
        XCTAssertEqual(object["publicShare"] as? Bool, false)
        XCTAssertThrowsError(try NOSceneCommand.meshConfigure(mode: "lan", publicShare: true, cacheLimitBytes: 1, request: request, revision: 7).encoded())
    }

    func testMeshMutationProjectionCarriesOptionalRevision() throws {
        let node = "00000000-0000-4000-8000-000000000002"
        let raw = Data((#"{"version":1,"revision":8,"state":"mesh_ready","defaultOn":true,"ecologyWrites":false,"nodeId":""# + node + #"","identityDigest":""# + String(repeating: "a", count: 64) + #"","mode":"mesh","publicShare":true,"peerCount":1,"observedPeerCount":1,"contentCount":2,"cachedContentCount":1,"cacheLimitBytes":67108864,"transport":"mesh_transport_pending","hardwareDataUpload":false,"arbitraryProxy":false,"requestId":"00000000-0000-4000-8000-000000000003"}"#).utf8)
        let value = try JSONDecoder().decode(NOPlanV3.MeshStatus.self, from: raw)
        XCTAssertEqual(value.revision, 8)
        XCTAssertTrue(value.validate())
    }
}
