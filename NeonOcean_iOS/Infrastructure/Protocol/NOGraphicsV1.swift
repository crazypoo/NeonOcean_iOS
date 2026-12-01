import Foundation

/// Raspberry Graphics Service V1. No JSON framing, notify or legacy MAC transport.
nonisolated enum NOGraphicsV1 {
    static let service = "8d7e0060" + NOProtocolV1.suffix
    static let control = "8d7e0061" + NOProtocolV1.suffix
    static let status = "8d7e0062" + NOProtocolV1.suffix

    enum Quality: UInt8, CaseIterable, Sendable {
        case auto = 0, low, balanced, high
        var key: String { "graphics.quality." + String(rawValue) }
    }
    enum Resolution: UInt8, CaseIterable, Sendable {
        case r270 = 0, r360, r540, r720
        var eighths: Int {
            switch self { case .r270: 3; case .r360: 4; case .r540: 6; case .r720: 8 }
        }
        var dimensions: String { NOGraphicsV1.dimensions(eighths) }
    }
    struct Settings: Equatable, Sendable {
        var quality: Quality
        var atlas: Bool
        var dynamic: Bool
        var resolution: Resolution
        var flags: UInt8 { (atlas ? 1 : 0) | (dynamic ? 2 : 0) }
    }
    struct Status: Equatable, Sendable {
        let requested: Settings
        let revision: UInt32
        let actualQuality: Quality?
        let actualAtlas: Bool
        let actualDynamic: Bool
        let effectiveEighths: Int?
        let thermalLevel: UInt8
        let applied: Bool
        let temperatureC: Double?
        let fps: Double
        /// Stale heartbeat has unknown quality/scale, zero flags and FPS by server convention.
        var hasEffectiveState: Bool { actualQuality != nil && effectiveEighths != nil }
        var effectiveDimensions: String? { effectiveEighths.map(NOGraphicsV1.dimensions) }
        var confirmedApplied: Bool { applied && hasEffectiveState }
    }
    enum Failure: Error, Equatable, Sendable {
        case invalidFrame, exhaustedRevision, busy, unsupported, disconnected, conflict, uncertain
    }
    enum Result: Equatable, Sendable {
        case read(Status)
        case applied(Status)
        case persisted(Status)
        case conflict(Status)
        /// Read-back after a failed write did not establish a commit.
        case uncertain(Status)
        var status: Status {
            switch self {
            case .read(let s),.applied(let s),.persisted(let s),.conflict(let s),.uncertain(let s): s
            }
        }
    }
    static func dimensions(_ eighths: Int) -> String { "\(160 * eighths) × \(90 * eighths)" }
    static func encode(_ settings: Settings, revision: UInt32) throws -> Data {
        guard revision < UInt32.max else { throw Failure.exhaustedRevision }
        var bytes: [UInt8] = [1,1,settings.quality.rawValue,settings.flags,settings.resolution.rawValue]
        NOTransactionV1.append32(revision,to:&bytes)
        return Data(bytes)
    }
    static func decode(_ raw: Data) throws -> Status {
        let b = Array(raw)
        guard b.count == 18, b[0] == 1, b[17] == 0,
              let quality = Quality(rawValue:b[1]), b[2] <= 3,
              let resolution = Resolution(rawValue:b[3]),
              b[8] == 255 || (1...3).contains(b[8]), b[9] <= 3,
              b[10] == 255 || (3...8).contains(b[10]), b[11] <= 2, b[12] <= 1 else {
            throw Failure.invalidFrame
        }
        let temp = Int16(bitPattern:UInt16(NOTransactionV1.read16(b,13)))
        return .init(requested:.init(quality:quality,atlas:b[2]&1 != 0,dynamic:b[2]&2 != 0,resolution:resolution),
                     revision:NOTransactionV1.read32(b,4),actualQuality:Quality(rawValue:b[8]),
                     actualAtlas:b[9]&1 != 0,actualDynamic:b[9]&2 != 0,
                     effectiveEighths:b[10] == 255 ? nil : Int(b[10]),
                     thermalLevel:b[11],applied:b[12] == 1,
                     temperatureC:temp == Int16.min ? nil : Double(temp)/10,
                     fps:Double(NOTransactionV1.read16(b,15))/10)
    }
    /// Requested settings + exact revision establish persistence; thermal/auto
    /// effective values may legitimately differ, even after renderer application.
    static func readBack(_ status: Status, settings: Settings, baseRevision: UInt32) -> Result {
        guard baseRevision < UInt32.max else { return .conflict(status) }
        if status.revision == baseRevision { return .uncertain(status) }
        guard status.revision == baseRevision+1,status.requested == settings else { return .conflict(status) }
        return status.confirmedApplied ? .applied(status) : .persisted(status)
    }
}

nonisolated enum NODisplayV2 {
    static let control = "8d7e0063" + NOProtocolV1.suffix
    static let status = "8d7e0064" + NOProtocolV1.suffix
    struct Status: Equatable, Sendable {
        let aspect: UInt8
        let orientation: UInt8
        let revision: UInt32
        let pending: Bool
        let applied: Bool
    }
    static func decode(_ data: Data) throws -> Status {
        let b=Array(data)
        guard b.count==10,b[0]==2,b[1]<=1,b[2]<=2,b[3]<=3,
              b[8]<=1 || b[8]==255,b[9]<=2 || b[9]==255,
              b[3]&2==0 || (b[8]==b[1] && b[9]==b[2]) else { throw NOGraphicsV1.Failure.invalidFrame }
        return .init(aspect:b[1],orientation:b[2],revision:NOTransactionV1.read32(b,4),pending:b[3]&1 != 0,applied:b[3]&2 != 0)
    }
    struct Request: Equatable, Sendable {
        let aspect: UInt8
        let orientation: UInt8
        let revision: UInt32
    }
    static func request(_ data: Data) throws -> Request {
        let b=Array(data)
        guard b.count==8,b[0]==2,b[1]==1,b[2]<=1,b[3]<=2 else { throw NOGraphicsV1.Failure.invalidFrame }
        let revision=NOTransactionV1.read32(b,4)
        guard revision<UInt32.max-1 else { throw NOGraphicsV1.Failure.invalidFrame }
        return .init(aspect:b[2],orientation:b[3],revision:revision)
    }
    enum Outcome: Equatable, Sendable {
        case applied, pending, rolledBack, conflict, uncertain
    }
    static func outcome(_ status: Status, request: Request) -> Outcome {
        if status.revision==request.revision+1,status.aspect==request.aspect,status.orientation==request.orientation {
            return status.pending ? .pending : status.applied ? .applied : .uncertain
        }
        if status.revision==request.revision+2,!status.pending,
           status.aspect != request.aspect || status.orientation != request.orientation { return .rolledBack }
        if status.revision==request.revision { return .uncertain }
        return .conflict
    }
    static func encode(aspect: UInt8, orientation: UInt8, baseline: Status) throws -> Data {
        guard aspect<=1,orientation<=2,!baseline.pending,baseline.revision<UInt32.max-1 else { throw NOGraphicsV1.Failure.invalidFrame }
        var b: [UInt8]=[2,1,aspect,orientation]
        NOTransactionV1.append32(baseline.revision,to:&b)
        return Data(b)
    }
}

nonisolated enum NORenderCeilingV2 {
    static let control="8d7e0065" + NOProtocolV1.suffix
    static let status="8d7e0066" + NOProtocolV1.suffix
    struct Status: Equatable, Sendable {
        let width: UInt16
        let revision: UInt32
        let actualWidth: UInt16
        let applied: Bool
    }
    static func valid(_ w: UInt16) -> Bool { w==0 || (480...1280).contains(w) && w%32==0 }
    static func dimensions(_ w: UInt16) -> String { "\(w) × \(Int(w)*9/16)" }
    static func decode(_ raw: Data) throws -> Status {
        let b=Array(raw)
        guard b.count==10,b[0]==2,b[9]<=1 else { throw NOGraphicsV1.Failure.invalidFrame }
        let w=UInt16(NOTransactionV1.read16(b,1)),actual=UInt16(NOTransactionV1.read16(b,7))
        guard valid(w),valid(actual), (b[9]==1 ? actual>0 && (w==0 || actual<=w) : actual==0) else { throw NOGraphicsV1.Failure.invalidFrame }
        return .init(width:w,revision:NOTransactionV1.read32(b,3),actualWidth:actual,applied:b[9]==1)
    }
    static func encode(width: UInt16,baseline: Status) throws -> Data {
        guard valid(width),baseline.revision<UInt32.max else { throw NOGraphicsV1.Failure.invalidFrame }
        var b:[UInt8]=[2,1,UInt8(truncatingIfNeeded:width),UInt8(width>>8)]
        NOTransactionV1.append32(baseline.revision,to:&b)
        return Data(b)
    }
}
