import Foundation
import CryptoKit

// English: PUSH v1 accepts only redacted, world-scoped APNs metadata and never carries ecology commands.
// Español: PUSH v1 acepta únicamente metadatos APNs redactados y ligados al mundo; nunca transporta comandos ecológicos.
// 中文：PUSH v1 只接受脱敏且绑定世界范围的 APNs 元数据，永远不携带生态命令。
nonisolated enum NOPushV1 {
    static let version = 1
    static let supportedLocales: Set<String> = ["en", "zh-Hans", "zh-Hant"]
    static let supportedKinds: Set<String> = [
        "members_changed", "regions_changed", "layout_changed", "observation_gap",
        "creature.life.birth", "creature.life.death", "creature.life.brood", "creature.life.brood_loss",
        "creature.life.courtship", "creature.eco.capture", "creature.eco.shared_capture",
        "creature.eco.shared_injury", "creature.eco.defense", "creature.social.school",
        "creature.territory.clash"
    ]

    enum Failure: Error, Equatable, Sendable {
        case invalid
    }

    struct Event: Decodable, Equatable, Sendable {
        let version: Int
        let eventId: String
        let worldId: String
        let worldEpoch: Int
        let kind: String
        let snapshotId: Int64
        let sequence: Int64
        let lifeTime: Double
        let createdAt: Double
        let expiresAt: Double

        func validate() throws {
            guard version == NOPushV1.version, NOPushV1.validWorldID(worldId),
                  eventId.hasPrefix(worldId + ":"), NOPushV1.validHex64(String(eventId.dropFirst(worldId.count + 1))),
                  (0...2_147_483_646).contains(worldEpoch), supportedKinds.contains(kind), snapshotId > 0,
                  (1..<9_007_199_254_740_992).contains(sequence), lifeTime.isFinite,
                  createdAt.isFinite, createdAt > 0, expiresAt.isFinite, expiresAt > createdAt else {
                throw Failure.invalid
            }
        }
    }

    struct Alert: Decodable, Equatable, Sendable {
        let titleLocKey: String
        let locKey: String
        let locArgs: [String]

        private enum CodingKeys: String, CodingKey {
            case titleLocKey = "title-loc-key"
            case locKey = "loc-key"
            case locArgs = "loc-args"
        }
    }

    struct APS: Decodable, Equatable, Sendable {
        let alert: Alert
        let threadId: String
        let mutableContent: Int
        let contentAvailable: Int

        private enum CodingKeys: String, CodingKey {
            case alert
            case threadId = "thread-id"
            case mutableContent = "mutable-content"
            case contentAvailable = "content-available"
        }
    }

    struct Metadata: Decodable, Equatable, Sendable {
        let version: Int
        let eventId: String
        let worldId: String
        let worldEpoch: Int
        let kind: String
        let snapshotId: Int64
        let sequence: Int64
        let locale: String
        let ecologyWrites: Bool
    }

    struct Payload: Decodable, Equatable, Sendable {
        let aps: APS
        let neonocean: Metadata

        func validate() throws {
            let metadata = neonocean
            guard metadata.version == NOPushV1.version, NOPushV1.validWorldID(metadata.worldId),
                  metadata.eventId.hasPrefix(metadata.worldId + ":"),
                  NOPushV1.validHex64(String(metadata.eventId.dropFirst(metadata.worldId.count + 1))),
                  (0...2_147_483_646).contains(metadata.worldEpoch), NOPushV1.supportedKinds.contains(metadata.kind),
                  metadata.snapshotId > 0, (1..<9_007_199_254_740_992).contains(metadata.sequence),
                  NOPushV1.supportedLocales.contains(metadata.locale), metadata.ecologyWrites == false,
                  aps.threadId == metadata.worldId + ":" + String(metadata.worldEpoch),
                  aps.mutableContent == 1, aps.contentAvailable == 1,
                  aps.alert.titleLocKey == "neonocean.push.title",
                  aps.alert.locKey == NOPushV1.localizationKey(for: metadata.kind), aps.alert.locArgs.isEmpty else {
                throw Failure.invalid
            }
        }

        var route: Route {
            .init(worldId: neonocean.worldId, worldEpoch: neonocean.worldEpoch, eventId: neonocean.eventId,
                  kind: neonocean.kind, snapshotId: neonocean.snapshotId, sequence: neonocean.sequence)
        }
    }

    struct Route: Codable, Equatable, Sendable {
        let worldId: String
        let worldEpoch: Int
        let eventId: String
        let kind: String
        let snapshotId: Int64
        let sequence: Int64

        var valid: Bool {
            NOPushV1.validWorldID(worldId) && eventId.hasPrefix(worldId + ":") &&
                NOPushV1.validHex64(String(eventId.dropFirst(worldId.count + 1))) &&
                (0...2_147_483_646).contains(worldEpoch) && NOPushV1.supportedKinds.contains(kind) &&
                snapshotId > 0 && (1..<9_007_199_254_740_992).contains(sequence)
        }
    }

    static func validWorldID(_ value: String) -> Bool {
        value == "legacy" || validUUID(value)
    }

    static func validHex64(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }

    static func localizationKey(for kind: String) -> String {
        "neonocean.push." + kind.replacingOccurrences(of: ".", with: "_")
    }

    static func endpointDigest(_ token: Data) -> String {
        digest(Data("NeonOcean-PUSH-endpoint-v1:".utf8) + token)
    }

    static func subscriptionID(deviceId: UUID, worldId: String, worldEpoch: Int) throws -> String {
        let deviceID = deviceId.uuidString.lowercased()
        guard validWorldID(worldId), validUUID(deviceID), (0...2_147_483_646).contains(worldEpoch) else { throw Failure.invalid }
        struct Input: Encodable {
            let deviceId: String
            let platform: String
            let version: Int
            let worldEpoch: Int
            let worldId: String
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let input = Input(deviceId: deviceID, platform: "ios", version: version,
                          worldEpoch: worldEpoch, worldId: worldId)
        guard let data = try? encoder.encode(input) else { throw Failure.invalid }
        return digest(data)
    }

    static func route(from userInfo: [AnyHashable: Any]) -> Route? {
        var object: [String: Any] = [:]
        for (key, value) in userInfo {
            guard let key = key as? String else { return nil }
            object[key] = value
        }
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              let payload = try? JSONDecoder().decode(Payload.self, from: data),
              (try? payload.validate()) != nil else { return nil }
        return payload.route
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func validUUID(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard value == value.lowercased(), bytes.count == 36 else { return false }
        for (index, byte) in bytes.enumerated() {
            if [8, 13, 18, 23].contains(index) {
                guard byte == 45 else { return false }
            } else {
                guard (48...57).contains(byte) || (97...102).contains(byte) else { return false }
            }
        }
        return (49...53).contains(bytes[14]) && [56, 57, 97, 98].contains(bytes[19])
    }
}
