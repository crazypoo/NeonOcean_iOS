import Foundation
/// Optional, owner-only Ecology Service extension. Original 0071/0072 remain unchanged.
nonisolated enum NOCombatV1 {
    static let service = NOEcologySettingsV1.service
    static let characteristic = NODeviceContract.uuid("8d7e0073")
    struct Settings: Equatable, Sendable { var intensity: UInt8 }
    struct Status: Equatable, Sendable {
        var world:NOPopulationWorld? = nil
        let requested: Settings
        let revision: UInt32
        let applied: Bool
        let enabled: Bool
        let fresh: Bool
        let strikes: UInt16
        let defenses: UInt16
        let interventions: UInt16
        var confirmedApplied: Bool { applied && fresh }
    }
    enum Failure: Error, Equatable, Sendable { case invalidFrame, exhaustedRevision, busy, unsupported, disconnected, conflict, uncertain }
    enum Result: Equatable, Sendable {
        case read(Status), applied(Status), persisted(Status), conflict(Status), uncertain(Status)
        var status: Status {
            switch self { case .read(let s),.applied(let s),.persisted(let s),.conflict(let s),.uncertain(let s): s }
        }
    }
    static func encode(_ settings: Settings,revision: UInt32) throws -> Data {
        guard settings.intensity <= 3 else { throw Failure.invalidFrame }
        guard revision < UInt32.max else { throw Failure.exhaustedRevision }
        var b: [UInt8] = [1,1,settings.intensity]
        NOTransactionV1.append32(revision,to:&b)
        return Data(b)
    }
    static func decode(_ raw: Data) throws -> Status {
        let b = Array(raw)
        guard b.count == 15,b[0] == 1,b[1] <= 3,b[6] <= 1,b[7] <= 1,b[8] <= 1 else { throw Failure.invalidFrame }
        return .init(requested:.init(intensity:b[1]),revision:NOTransactionV1.read32(b,2),applied:b[6] == 1,enabled:b[7] == 1,fresh:b[8] == 1,
                     strikes:UInt16(NOTransactionV1.read16(b,9)),defenses:UInt16(NOTransactionV1.read16(b,11)),interventions:UInt16(NOTransactionV1.read16(b,13)))
    }
    static func readBack(_ status: Status,settings: Settings,baseRevision: UInt32) -> Result {
        guard baseRevision < UInt32.max else { return .conflict(status) }
        if status.revision == baseRevision { return .uncertain(status) }
        guard status.revision == baseRevision+1,status.requested == settings else { return .conflict(status) }
        return status.confirmedApplied ? .applied(status) : .persisted(status)
    }
}
