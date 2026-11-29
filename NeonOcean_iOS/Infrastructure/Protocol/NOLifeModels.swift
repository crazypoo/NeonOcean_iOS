import Foundation

nonisolated enum NOLifeFailure: Error, Equatable, Sendable {
    case invalid, snapshotChanged, busy, disconnected, unsupported
}
nonisolated enum NOLifeValidation {
    static func validID(_ value: String) -> Bool { value.utf8.count == 36 && UUID(uuidString: value) != nil }
    static func validText(_ value: String) -> Bool { !value.isEmpty && value.utf8.count <= 256 }
    static func score(_ value: Double) -> Bool { (0...100).contains(value) }
    static func time(_ value: Double) -> Bool { value.isFinite && value >= 0 }
    static func ids(_ values: [String], max: Int, excluding: String) -> Bool {
        values.count <= max && values.allSatisfy { validID($0) && $0.lowercased() != excluding.lowercased() } &&
        Set(values.map { $0.lowercased() }).count == values.count
    }
}
nonisolated struct NOLifeStamp: Equatable, Sendable {
    let id: Int64
    let savedAt: Double
    let recovered: Bool
    init(id: Int64?, savedAt: Double?, recovered: Bool?) throws {
        guard let id, id > 0, let savedAt, savedAt.isFinite, savedAt > 0, savedAt < 253402300800,
              let recovered else { throw NOLifeFailure.invalid }
        self.id = id; self.savedAt = savedAt; self.recovered = recovered
    }
}
nonisolated struct NOCreatureSummary: Decodable, Sendable {
    let uuid: String
    let species: String
    let sex: String
    let age: Double
    let stage: String
    let health: Double
    let generation: Int
    let protected: Bool
    var displayName: String? = nil
    func validate() throws {
        guard NOLifeValidation.validID(uuid), [species,sex,stage].allSatisfy(NOLifeValidation.validText),
              displayName.map({NOPlayfulResourceDraft.validName($0)}) ?? true,
              NOLifeValidation.time(age), NOLifeValidation.score(health), (0...4096).contains(generation) else { throw NOLifeFailure.invalid }
    }
}
nonisolated struct NOCreaturePage: Decodable, Sendable {
    let available: Bool
    let snapshotId: Int64?
    let savedAt: Double?
    let recovered: Bool?
    let total: Int?
    let offset: Int?
    let items: [NOCreatureSummary]?
}
/// The list only publishes pages that share the exact snapshot metadata. A changed
/// snapshot clears the assembled list and causes an explicit restart from offset zero.
nonisolated struct NOCreatureList: Sendable {
    private(set) var stamp: NOLifeStamp?
    private(set) var total: Int?
    private(set) var rows: [NOCreatureSummary] = []
    private(set) var unavailable = false
    var hasMore: Bool { total.map { rows.count < $0 } ?? false }
    mutating func append(_ page: NOCreaturePage, requestedOffset: Int, limit: Int) throws {
        guard requestedOffset == rows.count, (1...20).contains(limit) else { throw NOLifeFailure.invalid }
        guard page.available else {
            if stamp != nil { throw NOLifeFailure.snapshotChanged }
            unavailable = true; return
        }
        let incoming = try NOLifeStamp(id: page.snapshotId, savedAt: page.savedAt, recovered: page.recovered)
        if let stamp, stamp != incoming { throw NOLifeFailure.snapshotChanged }
        guard let count = page.total, (0...100).contains(count), let offset = page.offset,
              offset == requestedOffset, offset <= count, let items = page.items,
              items.count == min(limit,count-offset), total == nil || total == count else { throw NOLifeFailure.invalid }
        for item in items { try item.validate() }
        let combined = rows + items
        guard Set(combined.map { $0.uuid.lowercased() }).count == combined.count else { throw NOLifeFailure.invalid }
        stamp = incoming; total = count; rows = combined; unavailable = false
    }
}
nonisolated struct NOLifeGenome: Decodable, Sendable {
    let hue: Double
    let size: Double
    let speed: Double
    let boldness: Double
    let mutated: Bool
    func validate() throws {
        guard (-0.45...0.45).contains(hue), (0.65...1.4).contains(size),
              (0.7...1.3).contains(speed), (0...1).contains(boldness) else { throw NOLifeFailure.invalid }
    }
}
nonisolated struct NOIndividual: Decodable, Sendable {
    struct Species: Decodable, Sendable {
        let id: String
        let shape: String
        let food: [String]
        let school: Bool
        var displayName: String? = nil
    }
    struct Personality: Decodable, Sendable {
        let aggression: Double
        let territoriality: Double
        let sociability: Double
        let parentalCare: Double
        enum CodingKeys: String, CodingKey {
            case aggression, territoriality, sociability
            case parentalCare = "parental_care"
        }
    }
    struct Vector: Decodable, Sendable {
        let coordinates: [Double]
        enum CodingKeys: String, CodingKey { case coordinates = "$vec2" }
    }
    let uuid: String
    let spec: Species
    let sex: String
    let ageSeconds: Double
    let stage: String
    let health: Double
    let generation: Int
    let protected: Bool
    let energy: Double
    let stress: Double
    let satiety: Double
    let parents: [String]
    let genome: NOLifeGenome
    let personality: Personality
    let partnerUUID: String
    let brooding: Bool
    let resting: Bool
    let action: String
    let pos: Vector
    enum CodingKeys: String, CodingKey {
        case uuid, spec, sex, stage, health, generation, protected, energy, stress, satiety
        case parents, genome, personality, brooding, resting, action, pos
        case ageSeconds = "age_seconds"
        case partnerUUID = "partner_uuid"
    }
    func validate(id: String) throws {
        try NOCreatureSummary(uuid: uuid, species: spec.id, sex: sex, age: ageSeconds, stage: stage,
                              health: health, generation: generation, protected: protected,displayName:spec.displayName).validate()
        guard uuid == id, NOLifeValidation.validText(spec.shape), spec.food.count <= 20,
              spec.food.allSatisfy(NOLifeValidation.validText), NOLifeValidation.validText(action),
              [energy,stress,satiety].allSatisfy(NOLifeValidation.score),
              [personality.aggression,personality.territoriality,personality.sociability,personality.parentalCare].allSatisfy({ (0...1).contains($0) }),
              NOLifeValidation.ids(parents,max:2,excluding:uuid),
              partnerUUID.isEmpty || (NOLifeValidation.validID(partnerUUID) && partnerUUID != uuid),
              pos.coordinates.count == 2, pos.coordinates.allSatisfy(\.isFinite) else { throw NOLifeFailure.invalid }
        try genome.validate()
    }
}
nonisolated struct NOLineageRecord: Decodable, Sendable {
    let uuid: String
    let speciesID: String
    let parents: [String]
    let children: [String]
    let generation: Int
    let bornAt: Double?
    let deathAt: Double?
    let deathCause: String?
    let sex: String
    let genome: NOLifeGenome
    enum CodingKeys: String, CodingKey {
        case uuid, parents, children, generation, sex, genome
        case speciesID = "species_id", bornAt = "born_at", deathAt = "death_at", deathCause = "death_cause"
    }
    func validate(id: String) throws {
        guard uuid == id, NOLifeValidation.validID(uuid), [speciesID,sex].allSatisfy(NOLifeValidation.validText),
              (0...4096).contains(generation), NOLifeValidation.ids(parents,max:2,excluding:uuid),
              NOLifeValidation.ids(children,max:4096,excluding:uuid),
              Set(parents.map { $0.lowercased() }).isDisjoint(with: children.map { $0.lowercased() }),
              bornAt.map(NOLifeValidation.time) ?? true, deathAt.map(NOLifeValidation.time) ?? true,
              deathAt.map({ $0 >= (bornAt ?? 0) }) ?? true else { throw NOLifeFailure.invalid }
        try genome.validate()
    }
}
nonisolated struct NOLifeRecordEnvelope<Record: Decodable & Sendable>: Decodable, Sendable {
    let available: Bool
    let snapshotId: Int64?
    let savedAt: Double?
    let recovered: Bool?
    let record: Record?
    func stamp() throws -> NOLifeStamp? {
        guard available else { return nil }
        return try .init(id: snapshotId, savedAt: savedAt, recovered: recovered)
    }
}
