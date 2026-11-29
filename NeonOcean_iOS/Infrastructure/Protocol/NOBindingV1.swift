import Foundation

/// Binding UUID bytes use RFC4122 network order, unlike business request IDs.
nonisolated enum NOBindingV1 {
    static let service = NODeviceContract.uuid("8d7e0040")
    static let info = NODeviceContract.uuid("8d7e0041")
    static let control = NODeviceContract.uuid("8d7e0042")
    static let status = NODeviceContract.uuid("8d7e0043")
    static let members = NODeviceContract.uuid("8d7e0044")
    static let family = NODeviceContract.uuid("8d7e0045")
    static func decodeFamily(_ data: Data) throws -> [UInt8] {
        let b = Array(data)
        guard b.count == 5,b[0] == 1,b.dropFirst().allSatisfy({$0<=3}) else { throw Failure.invalidFrame }
        return Array(b.dropFirst())
    }
    static func setFamily(slot: UInt8,feed: Bool) throws -> Data {
        guard (1...4).contains(slot) else { throw Failure.invalidFrame }
        return Data([1,4,slot,feed ? 1:0])
    }
    enum Role: UInt8, Codable, Sendable { case none = 0, member = 1, owner = 2 }
    enum Failure: Error, Equatable, Sendable {
        case invalidFrame, identityMismatch, windowClosed, unauthorized, denied, legacyChanged
    }
    struct Info: Equatable, Sendable {
        let deviceID: UUID
        let windowOpen: Bool
        let phoneCount: Int
        let maxPhones: Int
    }
    struct Authorization: Equatable, Sendable {
        let slot: UInt8
        let role: Role
        let phoneCount: Int
        let windowOpen: Bool
    }
    struct Slot: Equatable, Sendable {
        let number: UInt8
        let role: Role
    }
    static func decodeInfo(_ data: Data) throws -> Info {
        let b = Array(data)
        guard b.count == 20, b[0] == 1, b[1] <= 1, b[3] == 4, b[2] <= b[3] else { throw Failure.invalidFrame }
        let id = UUID(uuid: (b[4],b[5],b[6],b[7],b[8],b[9],b[10],b[11],b[12],b[13],b[14],b[15],b[16],b[17],b[18],b[19]))
        guard b[4...19].contains(where: { $0 != 0 }) else { throw Failure.invalidFrame }
        return .init(deviceID: id, windowOpen: b[1] == 1, phoneCount: Int(b[2]), maxPhones: Int(b[3]))
    }
    static func decodeAuthorization(_ data: Data) throws -> Authorization {
        let b = Array(data)
        guard b.count == 6, b[0] == 1, b[1] == 0, b[2] <= 4,
              let role = Role(rawValue: b[3]), b[4] <= 4, b[5] <= 1,
              (role == .none) == (b[2] == 0), role == .none || b[4] > 0 else { throw Failure.invalidFrame }
        return .init(slot: b[2], role: role, phoneCount: Int(b[4]), windowOpen: b[5] == 1)
    }
    static func decodeMembers(_ data: Data) throws -> [Slot] {
        let b = Array(data)
        guard b.count == 5, b[0] == 1 else { throw Failure.invalidFrame }
        let roles = try b.dropFirst().enumerated().map { index, raw -> Slot in
            guard let role = Role(rawValue: raw) else { throw Failure.invalidFrame }
            return .init(number: UInt8(index + 1), role: role)
        }
        guard roles.filter({ $0.role == .owner }).count == 1 else { throw Failure.invalidFrame }
        return roles
    }
    static let claim = Data([1,1])
    static let open = Data([1,2])
    static func remove(slot: UInt8) throws -> Data {
        guard (1...4).contains(slot) else { throw Failure.invalidFrame }
        return Data([1,3,slot])
    }
    static func effective(_ advertised: NOProtocolV1.Capabilities, role: Role) -> NOProtocolV1.Capabilities {
        switch role {
        case .owner: return advertised
        case .member: return advertised.subtracting([.ota,.scene,.software,.graphics,.ecology])
        case .none: return []
        }
    }
}

nonisolated enum NOAckTransport: String, Sendable {
    case readStatus, notification
}
