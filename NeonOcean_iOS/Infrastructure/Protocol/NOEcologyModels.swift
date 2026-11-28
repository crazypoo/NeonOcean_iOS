import Foundation

/// Device V1 exposes committed snapshots, not an event stream or an environmental control API.
nonisolated enum NOEcologyCollection: String, CaseIterable, Sendable {
    case events, territories, relations
    var maximum: Int {
        switch self {
        case .events: 512
        case .territories: 64
        case .relations: 768
        }
    }
    func command(offset: Int, limit: Int) -> NODeviceCommand {
        switch self {
        case .events: .events(offset: offset, limit: limit)
        case .territories: .territories(offset: offset, limit: limit)
        case .relations: .relations(offset: offset, limit: limit)
        }
    }
}

nonisolated protocol NOEcologyRow: Decodable, Sendable {
    static var collection: NOEcologyCollection { get }
    /// nil for events: identical events can legitimately occur in the same simulation second.
    var stableKey: String? { get }
    func validate() throws
}

nonisolated struct NOEcologyPosition: Decodable, Sendable {
    let coordinates: [Double]
    enum CodingKeys: String, CodingKey { case coordinates = "$vec2" }
    func validate() throws {
        guard coordinates.count == 2, coordinates.allSatisfy(\.isFinite) else { throw NOLifeFailure.invalid }
    }
}
nonisolated struct NOLifeEvent: NOEcologyRow {
    static let collection = NOEcologyCollection.events
    let type: String
    let id: Int
    let uuid: String
    let position: NOEcologyPosition
    let text: String
    let lifeTime: Double
    let cause: String?
    let parents: [String]?
    let count: Int?
    let kind: String?
    let site: String?
    let opponent: String?
    let target: String?
    let cooperative: Bool?
    let partner: String?
    let partnerUUID: String?
    enum CodingKeys: String, CodingKey {
        case type,id,uuid,position,text,cause,parents,count,kind,site,opponent,target,cooperative,partner
        case lifeTime = "life_time"
        case partnerUUID = "partner_uuid"
    }
    var stableKey: String? { nil }
    var category: String {
        if type.hasPrefix("creature.life.") { return "life" }
        if type.hasPrefix("creature.territory.") { return "territory" }
        if type.hasPrefix("creature.eco.") { return "ecology" }
        return "other"
    }
    func validate() throws {
        guard id >= 0, NOLifeValidation.validID(uuid), NOLifeValidation.validText(type),
              text.utf8.count <= 256, NOLifeValidation.time(lifeTime),
              [cause,kind,site].compactMap({$0}).allSatisfy(NOLifeValidation.validText),
              [opponent,target,partner,partnerUUID].compactMap({$0}).allSatisfy(NOLifeValidation.validID),
              parents.map({ values in
                  values.count <= 2 && values.allSatisfy(NOLifeValidation.validID) &&
                  Set(values.map { $0.lowercased() }).count == values.count &&
                  (type != "creature.life.birth" || !values.contains { $0.lowercased() == uuid.lowercased() })
              }) ?? true,
              count.map({ (1...100).contains($0) }) ?? true else { throw NOLifeFailure.invalid }
        try position.validate()
    }
}
nonisolated struct NOTerritoryRecord: NOEcologyRow {
    static let collection = NOEcologyCollection.territories
    let id: String
    let kind: String
    let pos: NOEcologyPosition
    let radius: Double
    let owner: String
    let source: String
    let awaySince: Double
    enum CodingKeys: String, CodingKey {
        case id,kind,pos,radius,owner,source
        case awaySince = "away_since"
    }
    var stableKey: String? { id }
    func validate() throws {
        guard NOLifeValidation.validText(id), NOLifeValidation.validText(kind),
              (20...180).contains(radius), awaySince == -1 || NOLifeValidation.time(awaySince),
              owner.isEmpty || NOLifeValidation.validID(owner),
              source.isEmpty || NOLifeValidation.validID(source) else { throw NOLifeFailure.invalid }
        try pos.validate()
    }
}
nonisolated struct NOSocialRecord: NOEcologyRow {
    static let collection = NOEcologyCollection.relations
    let a: String
    let b: String
    let familiarity: Double
    let affinity: Double
    let rivalry: Double
    let dominant: String
    let lastSeen: Double
    let interactions: Int
    let kind: String
    enum CodingKeys: String, CodingKey {
        case a,b,familiarity,affinity,rivalry,dominant,interactions,kind
        case lastSeen = "last_seen"
    }
    var stableKey: String? { [a.lowercased(),b.lowercased()].sorted().joined(separator:"|") }
    func validate() throws {
        guard NOLifeValidation.validID(a), NOLifeValidation.validID(b), a.lowercased() != b.lowercased(),
              NOLifeValidation.score(familiarity), (-100...100).contains(affinity), NOLifeValidation.score(rivalry),
              dominant.isEmpty || dominant == a || dominant == b,
              NOLifeValidation.time(lastSeen), interactions > 0,
              NOLifeValidation.validText(kind) else { throw NOLifeFailure.invalid }
    }
}
nonisolated struct NOEcologyPage<Row: NOEcologyRow>: Decodable, Sendable {
    let available: Bool
    let snapshotId: Int64?
    let savedAt: Double?
    let recovered: Bool?
    let total: Int?
    let offset: Int?
    let items: [Row]?
}
nonisolated struct NOEcologyPages<Row: NOEcologyRow>: Sendable {
    private(set) var stamp: NOLifeStamp?
    private(set) var total: Int?
    private(set) var rows: [Row] = []
    private(set) var unavailable = false
    private var keys: Set<String> = []
    private(set) var tailStart: Int?
    var nextOffset: Int { rows.count }
    var hasMore: Bool { tailStart.map { $0 > 0 } ?? (total.map { rows.count < $0 } ?? false) }
    var request: (offset: Int, limit: Int) {
        if let tailStart { return (max(0,tailStart-10),min(10,tailStart)) }
        return (rows.count,10)
    }

    mutating func append(_ page: NOEcologyPage<Row>, offset: Int, limit: Int) throws {
        guard tailStart == nil, offset == rows.count, (1...20).contains(limit) else { throw NOLifeFailure.invalid }
        guard page.available else {
            if stamp != nil { throw NOLifeFailure.snapshotChanged }
            unavailable = true; return
        }
        let incoming = try NOLifeStamp(id: page.snapshotId,savedAt:page.savedAt,recovered:page.recovered)
        if let stamp, stamp != incoming { throw NOLifeFailure.snapshotChanged }
        guard let count = page.total, (0...Row.collection.maximum).contains(count),
              page.offset == offset, offset <= count, total == nil || total == count,
              let items = page.items, items.count == min(limit,count-offset) else { throw NOLifeFailure.invalid }
        var updated = keys
        for item in items {
            try item.validate()
            if let key = item.stableKey, !updated.insert(key).inserted { throw NOLifeFailure.invalid }
        }
        stamp = incoming; total = count; rows.append(contentsOf: items); keys = updated; unavailable = false
    }

    /// Obtain the current count and stamp using a one-item probe. The event log is
    /// oldest-first on the wire; fetch its tail, then prepend older pages.
    mutating func seedEventTail(_ page: NOEcologyPage<Row>) throws {
        guard Row.collection == .events, stamp == nil, rows.isEmpty, tailStart == nil else { throw NOLifeFailure.invalid }
        var probe = NOEcologyPages<Row>()
        try probe.append(page,offset:0,limit:1)
        stamp = probe.stamp; total = probe.total; unavailable = probe.unavailable
        tailStart = probe.total
    }

    mutating func prependEventPage(_ page: NOEcologyPage<Row>, offset: Int, limit: Int) throws {
        guard Row.collection == .events, let start = tailStart, start > 0,
              (1...20).contains(limit), offset >= 0, offset == start - limit else { throw NOLifeFailure.invalid }
        guard page.available else { throw NOLifeFailure.snapshotChanged }
        let incoming = try NOLifeStamp(id:page.snapshotId,savedAt:page.savedAt,recovered:page.recovered)
        guard incoming == stamp else { throw NOLifeFailure.snapshotChanged }
        guard page.total == total, page.offset == offset, let items = page.items, items.count == limit else { throw NOLifeFailure.invalid }
        for item in items { try item.validate() }
        rows.insert(contentsOf:items,at:0)
        tailStart = offset
    }

}
