import Foundation

/// Raspberry Ecology Settings V1, distinct from the read-only marine ecology queries.
nonisolated enum NOEcologySettingsV1 {
    static let service = NODeviceContract.uuid("8d7e0070")
    static let control = NODeviceContract.uuid("8d7e0071")
    static let status = NODeviceContract.uuid("8d7e0072")
    struct Settings: Equatable, Sendable {
        var activity: UInt8
        var breeding: UInt8
        var competition: UInt8
    }
    struct Status: Equatable, Sendable {
        var world:NOPopulationWorld? = nil
        let requested: Settings
        let revision: UInt32
        let applied: Bool
        let mode: UInt8?
        let breedingEnabled: Bool
        let territoryEnabled: Bool
        let pairs: UInt16
        let broods: UInt16
        let births: UInt16
        let clashes: UInt16
        var confirmedApplied: Bool { applied && mode != nil }
    }
    enum Failure: Error, Equatable, Sendable {
        case invalidFrame, exhaustedRevision, busy, unsupported, disconnected, conflict, uncertain
    }
    enum Result: Equatable, Sendable {
        case read(Status), applied(Status), persisted(Status), conflict(Status), uncertain(Status)
        var status: Status {
            switch self {
            case .read(let s),.applied(let s),.persisted(let s),.conflict(let s),.uncertain(let s): s
            }
        }
    }
    static func encode(_ settings: Settings, revision: UInt32) throws -> Data {
        guard settings.activity < 3, settings.breeding < 3, settings.competition < 3 else { throw Failure.invalidFrame }
        guard revision < UInt32.max else { throw Failure.exhaustedRevision }
        var bytes: [UInt8] = [1,1,settings.activity,settings.breeding,settings.competition]
        NOTransactionV1.append32(revision,to:&bytes)
        return Data(bytes)
    }
    static func decode(_ raw: Data) throws -> Status {
        let b = Array(raw)
        guard b.count == 20,b[0] == 1,b[1] < 3,b[2] < 3,b[3] < 3,
              b[8] <= 1,b[9] <= 2 || b[9] == 255,b[10] <= 3,b[11] == 0 else { throw Failure.invalidFrame }
        return .init(requested:.init(activity:b[1],breeding:b[2],competition:b[3]),
                     revision:NOTransactionV1.read32(b,4),applied:b[8] == 1,mode:b[9] == 255 ? nil : b[9],
                     breedingEnabled:b[10]&1 != 0,territoryEnabled:b[10]&2 != 0,
                     pairs:UInt16(NOTransactionV1.read16(b,12)),broods:UInt16(NOTransactionV1.read16(b,14)),
                     births:UInt16(NOTransactionV1.read16(b,16)),clashes:UInt16(NOTransactionV1.read16(b,18)))
    }
    static func readBack(_ status: Status,settings: Settings,baseRevision: UInt32) -> Result {
        guard baseRevision < UInt32.max else { return .conflict(status) }
        if status.revision == baseRevision { return .uncertain(status) }
        guard status.revision == baseRevision+1,status.requested == settings else { return .conflict(status) }
        return status.confirmedApplied ? .applied(status) : .persisted(status)
    }
}

/// Optional independent life-mode characteristic. Legacy ecology V1 remains unchanged.
nonisolated enum NOLifeModeV1 {
    static let service = NOEcologySettingsV1.service
    static let characteristic = NODeviceContract.uuid("8d7e0074")
    struct Settings: Equatable, Sendable { var mode: UInt8 }
    struct Status: Equatable, Sendable {
        var world:NOPopulationWorld? = nil
        let requested: Settings
        let revision: UInt32
        let applied: Bool
        let actual: UInt8?
        let fresh: Bool
        var confirmedApplied: Bool { applied && fresh && actual != nil && (requested.mode == 255 || actual == requested.mode) }
    }
    enum Failure: Error, Equatable, Sendable { case invalidFrame, exhaustedRevision, busy, unsupported, disconnected, conflict, uncertain }
    enum Result: Equatable, Sendable {
        case read(Status), applied(Status), persisted(Status), conflict(Status), uncertain(Status)
        var status: Status {
            switch self { case .read(let s),.applied(let s),.persisted(let s),.conflict(let s),.uncertain(let s): s }
        }
    }
    static func encode(_ settings: Settings,revision: UInt32) throws -> Data {
        guard settings.mode <= 2 else { throw Failure.invalidFrame }
        guard revision < UInt32.max else { throw Failure.exhaustedRevision }
        var bytes: [UInt8] = [1,1,settings.mode]
        NOTransactionV1.append32(revision,to:&bytes)
        return Data(bytes)
    }
    static func decode(_ raw: Data) throws -> Status {
        let b = Array(raw)
        guard b.count == 9,b[0] == 1,(b[1]<=2 || b[1]==255),b[6]<=1,(b[7]<=2 || b[7]==255),b[8]<=1,
              (b[8]==1) == (b[7] != 255) else { throw Failure.invalidFrame }
        return .init(requested:.init(mode:b[1]),revision:NOTransactionV1.read32(b,2),applied:b[6]==1,actual:b[7]==255 ? nil : b[7],fresh:b[8]==1)
    }
    static func readBack(_ status: Status,settings: Settings,baseRevision: UInt32) -> Result {
        guard baseRevision < UInt32.max else { return .conflict(status) }
        if status.revision == baseRevision { return .uncertain(status) }
        guard status.revision == baseRevision+1,status.requested == settings else { return .conflict(status) }
        return status.confirmedApplied ? .applied(status) : .persisted(status)
    }
}


nonisolated enum NOBalancePolicyV1 {
    static let service = NOEcologySettingsV1.service
    static let characteristic = NODeviceContract.uuid("8d7e0075")
    struct Settings: Equatable, Sendable { var flags: UInt8 }
    struct Status: Equatable, Sendable {
        var world:NOPopulationWorld? = nil
        let requested: Settings
        let revision: UInt32
        let applied: Bool
        let actual: UInt8?
        let fresh: Bool
        var confirmedApplied: Bool { applied && fresh && actual != nil && actual == requested.flags }
    }
    enum Failure: Error, Equatable, Sendable { case invalidFrame, exhaustedRevision, busy, unsupported, disconnected, conflict, uncertain }
    enum Result: Equatable, Sendable {
        case read(Status), applied(Status), persisted(Status), conflict(Status), uncertain(Status)
        var status: Status {
            switch self { case .read(let s),.applied(let s),.persisted(let s),.conflict(let s),.uncertain(let s): s }
        }
    }
    static func validFlags(_ flags:UInt8) -> Bool { flags<=31 && (flags & 17) != 17 }
    static func encode(_ settings: Settings,revision: UInt32) throws -> Data {
        guard validFlags(settings.flags) else { throw Failure.invalidFrame }
        guard revision < UInt32.max else { throw Failure.exhaustedRevision }
        var bytes: [UInt8] = [1,1,settings.flags]
        NOTransactionV1.append32(revision,to:&bytes)
        return Data(bytes)
    }
    static func decode(_ raw: Data) throws -> Status {
        let b = Array(raw)
        guard b.count == 9,b[0] == 1,validFlags(b[1]),b[6]<=1,(validFlags(b[7]) || b[7]==255),b[8]<=1,
              (b[8]==1) == (b[7] != 255) else { throw Failure.invalidFrame }
        return .init(requested:.init(flags:b[1]),revision:NOTransactionV1.read32(b,2),applied:b[6]==1,actual:b[7]==255 ? nil : b[7],fresh:b[8]==1)
    }
    static func readBack(_ status: Status,settings: Settings,baseRevision: UInt32) -> Result {
        guard baseRevision < UInt32.max else { return .conflict(status) }
        if status.revision == baseRevision { return .uncertain(status) }
        guard status.revision == baseRevision+1,status.requested == settings else { return .conflict(status) }
        return status.confirmedApplied ? .applied(status) : .persisted(status)
    }
}


nonisolated enum NOLifetimeV1 {
    static let service = NOEcologySettingsV1.service
    static let characteristic = NODeviceContract.uuid("8d7e0076")
    struct Settings: Equatable, Sendable { var scale: UInt16 }
    struct Status: Equatable, Sendable {
        var world:NOPopulationWorld? = nil
        let requested: Settings
        let revision: UInt32
        let applied: Bool
        let actual: UInt16?
        let fresh: Bool
        var confirmedApplied: Bool { applied && fresh && actual != nil && actual == requested.scale }
    }
    enum Failure: Error, Equatable, Sendable { case invalidFrame, exhaustedRevision, busy, unsupported, disconnected, conflict, uncertain }
    enum Result: Equatable, Sendable {
        case read(Status), applied(Status), persisted(Status), conflict(Status), uncertain(Status)
        var status: Status {
            switch self { case .read(let s),.applied(let s),.persisted(let s),.conflict(let s),.uncertain(let s): s }
        }
    }
    static func encode(_ settings: Settings,revision: UInt32) throws -> Data {
        guard (1...365).contains(settings.scale) else { throw Failure.invalidFrame }
        guard revision < UInt32.max else { throw Failure.exhaustedRevision }
        var bytes: [UInt8] = [1,1,UInt8(truncatingIfNeeded:settings.scale),UInt8(settings.scale >> 8)]
        NOTransactionV1.append32(revision,to:&bytes)
        return Data(bytes)
    }
    static func decode(_ raw: Data) throws -> Status {
        let b = Array(raw)
        guard b.count == 11,b[0] == 1,b[7]<=1,b[10]<=1 else { throw Failure.invalidFrame }
        let scale = UInt16(NOTransactionV1.read16(b,1))
        let actual = UInt16(NOTransactionV1.read16(b,8))
        guard (1...365).contains(scale),actual<=365,(b[10]==1)==(actual != 0),
              b[7]==0 || (b[10]==1 && actual==scale) else { throw Failure.invalidFrame }
        return .init(requested:.init(scale:scale),revision:NOTransactionV1.read32(b,3),applied:b[7]==1,actual:actual==0 ? nil : actual,fresh:b[10]==1)
    }
    static func readBack(_ status: Status,settings: Settings,baseRevision: UInt32) -> Result {
        guard baseRevision < UInt32.max else { return .conflict(status) }
        if status.revision == baseRevision { return .uncertain(status) }
        guard status.revision == baseRevision+1,status.requested == settings else { return .conflict(status) }
        return status.confirmedApplied ? .applied(status) : .persisted(status)
    }
}
