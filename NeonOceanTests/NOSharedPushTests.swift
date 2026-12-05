import Foundation
import XCTest
@testable import NeonOcean_iOS

nonisolated final class NOSharedPushTests: XCTestCase {
    func testSharedClosure46DecodesAndValidates() throws {
        let raw = Data(#"{"available":true,"version":1,"ecologyWrites":false,"state":"observation_only","members":2,"visitors":0,"visitorLimit":32,"regions":[],"closure46":{"version":1,"phase":"cohort_ready","members":2,"live":2,"partitioned":false,"rejoined":true,"coordinatorAuthority":false,"ecologyWrites":false,"display":{"mode":"stitched","presented":true},"phone":{"minimumIOS":17,"controlRevision":4}}}"#.utf8)
        let status = try JSONDecoder().decode(NOSharedStatusV1.self, from: raw)
        try status.validate()
        XCTAssertEqual(status.closure46?.phase, "cohort_ready")
        XCTAssertEqual(status.closure46?.display?.mode, "stitched")
        XCTAssertEqual(status.closure46?.phone?.controlRevision, 4)
    }

    func testSharedClosure46RejectsAuthority() throws {
        let raw = Data(#"{"version":1,"phase":"independent","members":1,"live":0,"partitioned":false,"rejoined":false,"coordinatorAuthority":true,"ecologyWrites":false}"#.utf8)
        let closure = try JSONDecoder().decode(NOSharedClosure46V1.self, from: raw)
        XCTAssertThrowsError(try closure.validate())
    }

    func testPushPayloadRoutesOnlyValidatedMetadata() throws {
        let eventID = "legacy:" + String(repeating: "a", count: 64)
        let raw = Data((#"{"aps":{"alert":{"title-loc-key":"neonocean.push.title","loc-key":"neonocean.push.creature_life_birth","loc-args":[]},"thread-id":"legacy:7","mutable-content":1,"content-available":1},"neonocean":{"version":1,"eventId":""# + eventID + #"","worldId":"legacy","worldEpoch":7,"kind":"creature.life.birth","snapshotId":12,"sequence":31,"locale":"zh-Hans","ecologyWrites":false}}"#).utf8)
        let payload = try JSONDecoder().decode(NOPushV1.Payload.self, from: raw)
        try payload.validate()
        XCTAssertEqual(payload.route.kind, "creature.life.birth")
        XCTAssertEqual(payload.route.sequence, 31)

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        let userInfo = Dictionary(uniqueKeysWithValues: object.map { (AnyHashable($0.key), $0.value) })
        XCTAssertEqual(NOPushV1.route(from: userInfo), payload.route)
    }

    func testPushPayloadRejectsUnknownKind() throws {
        let raw = Data(#"{"aps":{"alert":{"title-loc-key":"neonocean.push.title","loc-key":"neonocean.push.unknown","loc-args":[]},"thread-id":"legacy:7","mutable-content":1,"content-available":1},"neonocean":{"version":1,"eventId":"legacy:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","worldId":"legacy","worldEpoch":7,"kind":"unknown","snapshotId":12,"sequence":31,"locale":"en","ecologyWrites":false}}"#.utf8)
        let payload = try JSONDecoder().decode(NOPushV1.Payload.self, from: raw)
        XCTAssertThrowsError(try payload.validate())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        let userInfo = Dictionary(uniqueKeysWithValues: object.map { (AnyHashable($0.key), $0.value) })
        XCTAssertNil(NOPushV1.route(from: userInfo))
    }

    func testPushIdentityUsesPrivateDigests() throws {
        let token = Data(repeating: 0x01, count: 32)
        let endpoint = NOPushV1.endpointDigest(token)
        XCTAssertEqual(endpoint.count, 64)
        XCTAssertNotEqual(endpoint, token.map { String(format: "%02x", $0) }.joined())

        let device = try XCTUnwrap(UUID(uuidString: "00000000-0000-4000-8000-000000000001"))
        let first = try NOPushV1.subscriptionID(deviceId: device, worldId: "legacy", worldEpoch: 7)
        let second = try NOPushV1.subscriptionID(deviceId: device, worldId: "legacy", worldEpoch: 7)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.count, 64)
    }
}
