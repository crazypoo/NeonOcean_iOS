import Foundation
#if canImport(Compression)
import Compression
#endif

nonisolated enum NOOTAError: Error, Equatable, Sendable {
    case invalid, busy, unavailable, disconnected, uncertain, timeout, storage
    case creatorConflict, creatorUnavailable
    case rejected(NOResourceV1.Status)
}

nonisolated enum NOResourceV1 {
    static let maxArchive = 262_144
    static let service = "8d7e0010" + NOProtocolV1.suffix
    static let control = "8d7e0011" + NOProtocolV1.suffix
    static let data = "8d7e0012" + NOProtocolV1.suffix
    static let status = "8d7e0013" + NOProtocolV1.suffix
    enum Opcode: UInt8, Sendable {
        case begin = 16, data = 17, query = 18, verify = 19, install = 20, cancel = 21, select = 22, catalog = 23, selectCatalog = 24, creatorChunk = 25, creatorCommit = 26, creatorRevoke = 27
    }
    enum Phase: UInt8, Codable, Sendable {
        case empty, receiving, verifying, verified, installing, installed, failed, cancelled
        var terminal: Bool { self == .installed || self == .cancelled }
    }
    enum Status: UInt8, Sendable { case ok, invalid, busy, offset, state, error, feeding }
    struct Ack: Sendable, Equatable {
        let id: UInt32
        let status: Status
        let phase: Phase
        let offset: Int
        let size: Int
        func checked(size expected: Int) throws -> Ack {
            guard status == .ok || (status == .error && phase == .failed) else { throw NOOTAError.rejected(status) }
            guard size == expected else { throw NOOTAError.invalid }
            return self
        }
    }
    struct Page: Sendable {
        let id: UInt32
        let total: Int
        let offset: Int
        let bytes: Data
    }
    enum Reply: Sendable { case ack(Ack), page(Page) }
    static func header(_ op: Opcode,_ id: UInt32) throws -> [UInt8] {
        guard id != 0 else { throw NOOTAError.invalid }
        var b: [UInt8] = [1,op.rawValue]; NOTransactionV1.append32(id,to:&b); return b
    }
    static func simple(_ op: Opcode,id: UInt32) throws -> Data {
        guard [.query,.verify,.install,.cancel].contains(op) else { throw NOOTAError.invalid }
        return Data(try header(op,id))
    }
    static func creatorFrames(id: UInt32,key: Data,writeLength: Int) throws -> [Data] {
        guard key.count == 32, key.contains(where:{$0 != 0}),writeLength >= 8 else { throw NOOTAError.invalid }
        let limit = min(13,writeLength-7)
        let bytes = Array(key)
        var frames: [Data] = []
        for offset in stride(from:0,to:32,by:limit) {
            var b = try header(.creatorChunk,id)
            b.append(UInt8(offset)); b.append(contentsOf:bytes[offset..<min(32,offset+limit)])
            frames.append(Data(b))
        }
        frames.append(Data(try header(.creatorCommit,id)))
        return frames
    }
    static func creatorRevoke(id: UInt32) throws -> Data { Data(try header(.creatorRevoke,id)) }
    static func begin(id: UInt32,size: Int) throws -> Data {
        guard (1...maxArchive).contains(size) else { throw NOOTAError.invalid }
        var b = try header(.begin,id); NOTransactionV1.append32(UInt32(size),to:&b); return Data(b)
    }
    static func fragmentLimit(_ writeLength: Int) throws -> Int {
        guard writeLength >= 11 else { throw NOOTAError.invalid }
        return min(170,writeLength-10)
    }
    static func fragment(id: UInt32,offset: Int,bytes: Data,writeLength: Int) throws -> Data {
        guard (0..<maxArchive).contains(offset), !bytes.isEmpty, bytes.count <= (try fragmentLimit(writeLength)),
              bytes.count <= maxArchive-offset else { throw NOOTAError.invalid }
        var b = try header(.data,id); NOTransactionV1.append32(UInt32(offset),to:&b); b.append(contentsOf:bytes); return Data(b)
    }
    static func catalog(id: UInt32,offset: Int) throws -> Data {
        guard (0...65535).contains(offset) else { throw NOOTAError.invalid }
        var b = try header(.catalog,id); NOTransactionV1.append16(offset,to:&b); return Data(b)
    }
    static func selectCatalog(id: UInt32,key: Data,version: NOResourceVersion?) throws -> Data {
        guard key.count == 8 else { throw NOOTAError.invalid }
        var b = try header(.selectCatalog,id); b.append(contentsOf:key)
        for part in version?.parts ?? [65535,65535,65535] { NOTransactionV1.append16(Int(part),to:&b) }
        return Data(b)
    }
    static func decode(_ bytes: Data,id: UInt32) throws -> Reply {
        let b = Array(bytes)
        guard id != 0,b.count >= 6,b[0] == 1,NOTransactionV1.read32(b,2) == id else { throw NOOTAError.invalid }
        switch b[1] {
        case 144:
            guard b.count == 16,let status = Status(rawValue:b[6]),let phase = Phase(rawValue:b[7]) else { throw NOOTAError.invalid }
            let offset = Int(NOTransactionV1.read32(b,8)),size = Int(NOTransactionV1.read32(b,12))
            guard offset <= size,size <= maxArchive,(phase != .empty || (offset == 0 && size == 0)),
                  (phase == .empty || size > 0),phase != .cancelled || offset == 0 else { throw NOOTAError.invalid }
            if [.verifying,.verified,.installing,.installed].contains(phase),offset != size { throw NOOTAError.invalid }
            return .ack(.init(id:id,status:status,phase:phase,offset:offset,size:size))
        case 145:
            guard (11...20).contains(b.count) else { throw NOOTAError.invalid }
            let total = NOTransactionV1.read16(b,6),offset = NOTransactionV1.read16(b,8)
            guard total > 0,offset < total,b.count-10 == min(10,total-offset) else { throw NOOTAError.invalid }
            return .page(.init(id:id,total:total,offset:offset,bytes:Data(b.dropFirst(10))))
        default: throw NOOTAError.invalid
        }
    }
    struct CatalogAssembly: Sendable {
        let id: UInt32
        private(set) var total: Int?
        private(set) var bytes = Data()
        var complete: Bool { total == bytes.count }
        mutating func append(_ reply: Reply) throws {
            if case .ack(let ack) = reply { throw NOOTAError.rejected(ack.status) }
            guard case .page(let page) = reply,page.id == id,page.offset == bytes.count,
                  total == nil || total == page.total,!complete else { throw NOOTAError.invalid }
            total = page.total; bytes.append(page.bytes)
        }
    }
}
nonisolated struct NOResourceVersion: Equatable, Comparable, Sendable {
    let parts: [UInt16]
    init(_ value: String) throws {
        let pieces = value.split(separator:".",omittingEmptySubsequences:false)
        guard pieces.count == 3 else { throw NOOTAError.invalid }
        let values = try pieces.map { piece -> UInt16 in
            guard !piece.isEmpty,piece.utf8.allSatisfy({(48...57).contains($0)}),
                  piece.count <= 5,(piece.count == 1 || piece.first != "0"),let number = UInt16(piece) else { throw NOOTAError.invalid }
            return number
        }
        guard values != [65535,65535,65535] else { throw NOOTAError.invalid }
        parts = values
    }
    static func < (lhs: Self,rhs: Self) -> Bool { lhs.parts.lexicographicallyPrecedes(rhs.parts) }
}
nonisolated struct NOResourceEntry: Decodable, Sendable {
    let id: String
    let key: String
    let active: String?
    let versions: [String]
    var displayName: String? = nil
    var shadowed: Bool? = nil
    var canActivate: Bool { shadowed != true }
    func keyBytes() throws -> Data {
        let b = Array(key.utf8)
        guard b.count == 16,b.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}) else { throw NOOTAError.invalid }
        return Data(stride(from:0,to:16,by:2).map { i in
            func nibble(_ c: UInt8)->UInt8 { c <= 57 ? c-48 : c-87 }
            return nibble(b[i])*16+nibble(b[i+1])
        })
    }
    func validate() throws {
        guard NOSceneSchema.id(id),(1...4).contains(versions.count),Set(versions).count == versions.count,
              active.map({versions.contains($0)}) ?? true,
              displayName.map({NOSceneSchema.validName($0)}) ?? true else { throw NOOTAError.invalid }
        _ = try keyBytes()
        for version in versions { _ = try NOResourceVersion(version) }
    }
}
/// Signed payload metadata. It declares game habitat constraints, not real-world taxonomy.
nonisolated struct NORegionalResourceHabitat: Codable, Equatable, Sendable {
    let biomes: [String]
    let temperatureC: [Double]
    let salinityPSU: [Double]
    let depthMeters: [Double]
    func validate() throws {
        func range(_ values: [Double],_ lower: Double,_ upper: Double) -> Bool {
            values.count == 2 && values.allSatisfy { $0.isFinite && (lower...upper).contains($0) } && values[0] <= values[1]
        }
        guard (1...15).contains(biomes.count),Set(biomes).count == biomes.count,
              biomes.allSatisfy({ $0 != "legacy" && NOFoodWebPage.biomes.contains($0) }),
              range(temperatureC,-2,40),range(salinityPSU,0,45),range(depthMeters,0,11000) else { throw NOOTAError.invalid }
    }
}
nonisolated struct NORegionalResourceTrophic: Codable, Equatable, Sendable {
    let role: String
    let stocks: [String]
    let prey: [String]
    func validate(id: String,shape: String,food: [String],dependencies: [String:String]) throws {
        let allowed = Set(["phyto","zoo","krill","seaweed","forage","benthos"])
        guard ["producer","consumer","filter","scavenger"].contains(role),
              stocks.count <= 6,Set(stocks).count == stocks.count,Set(stocks).isSubset(of:allowed),
              prey.count <= 12,Set(prey).count == prey.count,
              prey.allSatisfy({NOSceneSchema.id($0) && $0 != id}) else { throw NOOTAError.invalid }
        // Device validates bundled IDs and custom prey dependencies against its authoritative registry.
        if role == "producer" {
            guard ["phyto","seaweed"].contains(shape),food.isEmpty,stocks.isEmpty,prey.isEmpty else { throw NOOTAError.invalid }
        } else {
            guard !["phyto","seaweed"].contains(shape),!food.isEmpty,!stocks.isEmpty,
                  role != "scavenger" || prey.isEmpty,
                  role != "filter" || Set(stocks).isSubset(of:Set(["phyto","zoo","krill"])) else { throw NOOTAError.invalid }
        }
    }
}
/// Authored gameplay profiles, not measured species facts. Device repeats all checks.
nonisolated enum NOResourceProfilesV2 {
    static let fields: Set<String> = ["lifecycle","reproduction","behavior","physiology","genetics","social","migration","substrate","metabolism","combat"]
    static let extensionFeatures: Set<String> = ["authoredGenetics","authoredSocial","authoredLocalMigration","authoredSubstrate","authoredMetabolism","authoredCombat"]
    struct Lifecycle: Decodable, Sendable {
        let maturityDays: Double
        let lifespanDays: Double
        let gestationDays: Double
        let interBirthDays: Double
        func validate() throws {
            guard (2...73050).contains(lifespanDays),(0.25...(lifespanDays*0.6)).contains(maturityDays),
                  (0.01...(lifespanDays*0.4)).contains(gestationDays),
                  (gestationDays...lifespanDays).contains(interBirthDays) else { throw NOOTAError.invalid }
        }
    }
    struct Reproduction: Decodable, Sendable {
        let kind: String
        let habitat: String
        let offspring: [Int]
        let parentalCare: Double
        let singleEpisode: Bool
        let protandry: Bool
        let seasonMask: Int?
        let eggIncubation: String?
        func validate(shape: String, habitatProfile: [String:Any]?) throws {
            guard ["egg","live","bud","male_brood"].contains(kind),
                  ["water","shore","ice","freshwater","deep"].contains(habitat),
                  (kind == "bud") == ["phyto","seaweed","coral","anemone"].contains(shape),
                  (kind == "male_brood") == (shape == "seahorse"),
                  habitat == "water" || kind == "egg",
                  !protandry || (kind == "egg" && ["fish","clownfish"].contains(shape)),
                  offspring.count == 2,offspring.allSatisfy({ (1...5).contains($0) }),
                  offspring[0] <= offspring[1],(0...1).contains(parentalCare) else { throw NOOTAError.invalid }
            if let seasonMask,!(1...15).contains(seasonMask) { throw NOOTAError.invalid }
            if let eggIncubation {
                guard eggIncubation == "independent" || (eggIncubation == "father" && kind == "egg" && habitat != "water") else { throw NOOTAError.invalid }
            }
            if ["shore","ice"].contains(habitat), !["seal","turtle"].contains(shape) { throw NOOTAError.invalid }
            if ["deep","freshwater"].contains(habitat) {
                guard let habitatProfile,!["orca","whale","dolphin","seal","turtle","humpback","pilot","sperm","coral","anemone","seaweed"].contains(shape) else { throw NOOTAError.invalid }
                let data=try JSONSerialization.data(withJSONObject:habitatProfile)
                let regional=try JSONDecoder().decode(NORegionalResourceHabitat.self,from:data)
                try regional.validate()
                guard habitat == "deep" ? (regional.depthMeters.last ?? 0)>200 : (regional.salinityPSU.last ?? 45)<=0.5 else { throw NOOTAError.invalid }
            }
        }
    }
    struct Behavior: Decodable, Sendable {
        let aggression: Double
        let territoriality: Double
        func validate() throws {
            guard (0...1).contains(aggression),(0...1).contains(territoriality) else { throw NOOTAError.invalid }
        }
    }
    struct Physiology: Decodable, Sendable {
        let diveSeconds: Double?
        let recoverySeconds: Double?
        let activityMultiplier: Double?
        let juvenileCapacity: Double?
        let elderCapacity: Double?
        let oxygenDemandFactor: Double?
        let minimumOxygen: Double?
        static let airShapes: Set<String> = ["orca","whale","dolphin","seal","turtle","humpback","pilot","sperm"]
        static let legacyKeys: Set<String> = ["diveSeconds"]
        static let dynamicKeys: Set<String> = ["diveSeconds","recoverySeconds","activityMultiplier","juvenileCapacity","elderCapacity"]
        static let waterKeys: Set<String> = ["oxygenDemandFactor","minimumOxygen"]
        func validate(shape: String, keys: Set<String>) throws {
            if Self.airShapes.contains(shape) {
                guard let diveSeconds,(10...600).contains(diveSeconds) else { throw NOOTAError.invalid }
                if keys == Self.legacyKeys { return }
                guard keys == Self.dynamicKeys,
                      let recoverySeconds,(1...30).contains(recoverySeconds),
                      let activityMultiplier,(1...3).contains(activityMultiplier),
                      let juvenileCapacity,(0.5...1).contains(juvenileCapacity),
                      let elderCapacity,(0.5...1).contains(elderCapacity) else { throw NOOTAError.invalid }
            } else {
                guard keys == Self.waterKeys,!["phyto","seaweed","zoo","krill"].contains(shape),
                      let oxygenDemandFactor,(0.5...2).contains(oxygenDemandFactor),
                      let minimumOxygen,(20...80).contains(minimumOxygen) else { throw NOOTAError.invalid }
            }
        }
    }
    struct Genetics: Decodable, Sendable {
        let mutationRate: Double
        let mutationStrength: Double
        let protogyny: Bool
    }
    struct Social: Decodable, Sendable {
        struct Organization: Decodable, Sendable {
            let groupStyle: String
            let groupRadius: Double
            let careMode: String
            let careRadius: Double
            let careStressRelief: Double
            func validate(school: Bool,shape: String) throws {
                guard ["loose","leader","family"].contains(groupStyle),
                      groupStyle == "loose" || (school && !["phyto","seaweed","zoo","krill","coral","anemone"].contains(shape)),
                      (80...260).contains(groupRadius),["none","follow","guard","both"].contains(careMode),
                      (60...240).contains(careRadius),(0...0.4).contains(careStressRelief) else { throw NOOTAError.invalid }
            }
        }
        let mutualists: [String]
        let cooperativeHunt: Bool
        let organization: Organization?
    }
    struct Migration: Decodable, Sendable {
        let localSeasonal: Bool
    }
    struct Substrate: Decodable, Sendable {
        let kind: String
        let growthFactor: Double
        let lightRequired: Bool
    }
    struct Combat: Decodable, Sendable {
        let powerFactor: Double
        let defendGroup: Bool
    }
    struct Metabolism: Decodable, Sendable {
        let rateFactor: Double
        let assimilation: Double
        let excretionSeconds: Double
    }
    static func validate(_ object: [String:Any], shape: String) throws {
        func decode<T: Decodable>(_ type: T.Type, _ field: String, _ keys: Set<String>) throws -> T? {
            guard let raw = object[field] else { return nil }
            guard let value = raw as? [String:Any],Set(value.keys) == keys else { throw NOOTAError.invalid }
            return try JSONDecoder().decode(type,from:JSONSerialization.data(withJSONObject:value))
        }
        let life = try decode(Lifecycle.self,"lifecycle",["maturityDays","lifespanDays","gestationDays","interBirthDays"])
        try life?.validate()
        let reproduction: Reproduction?
        if let raw=object["reproduction"] {
            let base:Set<String>=["kind","habitat","offspring","parentalCare","singleEpisode","protandry"]
            guard life != nil,let value=raw as? [String:Any],base.isSubset(of:Set(value.keys)),
                  Set(value.keys).isSubset(of:base.union(["seasonMask","eggIncubation"])),
                  !value.values.contains(where:{$0 is NSNull}) else { throw NOOTAError.invalid }
            let model=try JSONDecoder().decode(Reproduction.self,from:JSONSerialization.data(withJSONObject:value))
            try model.validate(shape:shape,habitatProfile:object["habitat"] as? [String:Any])
            reproduction=model
        } else { reproduction=nil }
        try decode(Behavior.self,"behavior",["aggression","territoriality"])?.validate()
        if let raw = object["physiology"] {
            guard let physiology = raw as? [String:Any] else { throw NOOTAError.invalid }
            let keys=Set(physiology.keys)
            let model=try JSONDecoder().decode(Physiology.self,from:JSONSerialization.data(withJSONObject:physiology))
            try model.validate(shape:shape,keys:keys)
        }
        if let p = try decode(Genetics.self,"genetics",["mutationRate","mutationStrength","protogyny"]) {
            guard (0...0.25).contains(p.mutationRate),(0.25...1).contains(p.mutationStrength) else { throw NOOTAError.invalid }
            if p.protogyny {
                let rep = reproduction
                guard shape == "fish",rep?.kind == "egg",rep?.protandry == false else { throw NOOTAError.invalid }
            }
        }
        let socialRaw = object["social"] as? [String:Any]
        let socialKeys: Set<String> = socialRaw?["organization"] == nil ? ["mutualists","cooperativeHunt"] : ["mutualists","cooperativeHunt","organization"]
        if let p = try decode(Social.self,"social",socialKeys) {
            if socialRaw?["organization"] != nil {
                guard let org = socialRaw?["organization"] as? [String:Any],
                      Set(org.keys) == ["groupStyle","groupRadius","careMode","careRadius","careStressRelief"],
                      let policy = p.organization else { throw NOOTAError.invalid }
                try policy.validate(school:object["school"] as? Bool == true,shape:shape)
            }
            let trophic = object["trophic"] as? [String:Any]
            let prey = trophic?["prey"] as? [String] ?? []
            let id = object["id"] as? String
            guard let id,p.mutualists.count <= 8,Set(p.mutualists).count == p.mutualists.count,
                  p.mutualists.allSatisfy({NOSceneSchema.id($0) && $0 != id}),
                  Set(p.mutualists).isDisjoint(with:Set(prey)),
                  !p.cooperativeHunt || (trophic?["role"] as? String == "consumer" && !prey.isEmpty && object["school"] as? Bool == true) else { throw NOOTAError.invalid }
        }
        if let p = try decode(Migration.self,"migration",["localSeasonal"]) {
            guard !p.localSeasonal || (["fish","shark","orca","whale","dolphin","seal","turtle","humpback","pilot","sperm"].contains(shape) && object["habitat"] != nil) else { throw NOOTAError.invalid }
        }
        if let p = try decode(Substrate.self,"substrate",["kind","growthFactor","lightRequired"]) {
            guard object["habitat"] != nil,(0.25...2).contains(p.growthFactor),
                  (p.kind == "reef" && shape == "coral") || (["grass","algae"].contains(p.kind) && shape == "seaweed" && p.lightRequired) else { throw NOOTAError.invalid }
        }
        if let p = try decode(Combat.self,"combat",["powerFactor","defendGroup"]) {
            guard !["phyto","seaweed","zoo","krill","coral","anemone"].contains(shape),(0.75...1.25).contains(p.powerFactor) else { throw NOOTAError.invalid }
        }
        if let p = try decode(Metabolism.self,"metabolism",["rateFactor","assimilation","excretionSeconds"]) {
            guard !["phyto","seaweed","zoo","krill"].contains(shape),(0.5...2).contains(p.rateFactor),(0.25...0.85).contains(p.assimilation),(30...600).contains(p.excretionSeconds) else { throw NOOTAError.invalid }
        }
    }
}
nonisolated struct NOResourceCapabilities: Decodable, Equatable, Sendable {
    let revision: Int
    let packSchemas: [Int]
    let maxArchive: Int
    let maxVersions: Int
    let features: [String]
    func validate() throws {
        guard revision == 1,(1...8).contains(packSchemas.count),Set(packSchemas).count == packSchemas.count,
              packSchemas.allSatisfy({ (1...65535).contains($0) }),
              (1...NOResourceV1.maxArchive).contains(maxArchive),(1...4).contains(maxVersions),
              (1...32).contains(features.count),Set(features).count == features.count,
              features.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 48 && $0.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) } }) else { throw NOOTAError.invalid }
    }
}
nonisolated struct NOCreatorAuthorization: Decodable, Equatable, Sendable {
    let supported: Bool
    let fingerprint: String?
    let officialKey: Bool
    func validate() throws {
        guard supported, fingerprint.map({ $0.utf8.count == 64 && $0.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }) ?? true else { throw NOOTAError.invalid }
    }
}
nonisolated struct NOResourceCatalog: Decodable, Sendable {
    let revision: UInt64
    let species: [NOResourceEntry]
    let scenes: [NOResourceEntry]?
    var engineVersion: String? = nil
    var capabilities: NOResourceCapabilities? = nil
    var creatorAuthorization: NOCreatorAuthorization? = nil
    var supportsRegionalHabitat: Bool {
        guard let engineVersion,let version = try? NOResourceVersion(engineVersion),
              let minimum = try? NOResourceVersion("1.4.0"),version >= minimum,
              let capabilities,capabilities.packSchemas.contains(1) else { return false }
        return capabilities.features.contains("regionalHabitat")
    }
    var supportsRegionalFoodWeb: Bool {
        guard supportsRegionalHabitat,let engineVersion,let version = try? NOResourceVersion(engineVersion),
              let minimum = try? NOResourceVersion("1.5.0"),version >= minimum,
              let capabilities else { return false }
        return capabilities.features.contains("regionalFoodWeb")
    }
    var supportsAuthoredProfiles: Bool {
        guard let engineVersion,let version = try? NOResourceVersion(engineVersion),
              let minimum = try? NOResourceVersion("2.0.0"),version >= minimum,
              let capabilities,capabilities.packSchemas.contains(2) else { return false }
        return Set(["authoredLifecycle","authoredReproduction","authoredBehavior","authoredDiveInterval"]).isSubset(of:Set(capabilities.features))
    }
    var supportsAuthoredNurseries: Bool {
        supportsAuthoredProfiles && capabilities?.features.contains("authoredNurseries") == true
    }
    var supportsMicrohabitat: Bool { supportsSceneEcology && capabilities?.features.contains("authoredMicrohabitat") == true }
    var supportsSceneEcology: Bool {
        supportsAuthoredProfiles && capabilities?.features.contains("authoredSceneEcology") == true
    }
    var supportsDynamicRespiration: Bool {
        supportsAuthoredProfiles && capabilities?.features.contains("authoredRespiration") == true
    }
    var supportsGroupOrganization: Bool {
        supportsAuthoredProfiles && capabilities?.features.contains("authoredGroupOrganization") == true
    }
    var supportsExtendedProfiles: Bool {
        supportsAuthoredProfiles && NOResourceProfilesV2.extensionFeatures.isSubset(of:Set(capabilities?.features ?? []))
    }
    func validate() throws {
        try creatorAuthorization?.validate()
        if let engineVersion { _ = try NOResourceVersion(engineVersion) }
        if let capabilities {
            try capabilities.validate()
            guard engineVersion != nil else { throw NOOTAError.invalid }
            if capabilities.features.contains("regionalHabitat") && !supportsRegionalHabitat { throw NOOTAError.invalid }
            if capabilities.features.contains("regionalFoodWeb") && !supportsRegionalFoodWeb { throw NOOTAError.invalid }
            if capabilities.features.contains(where: { ["authoredLifecycle","authoredReproduction","authoredBehavior","authoredDiveInterval"].contains($0) }) && !supportsAuthoredProfiles { throw NOOTAError.invalid }
            if !NOResourceProfilesV2.extensionFeatures.isDisjoint(with:Set(capabilities.features)) && !supportsAuthoredProfiles { throw NOOTAError.invalid }
            if capabilities.features.contains("authoredRespiration") && !supportsDynamicRespiration { throw NOOTAError.invalid }
            if capabilities.features.contains("authoredNurseries") && !supportsAuthoredNurseries { throw NOOTAError.invalid }
            if capabilities.features.contains("authoredSceneEcology") && !supportsSceneEcology { throw NOOTAError.invalid }
            if capabilities.features.contains("authoredMicrohabitat") && !supportsMicrohabitat { throw NOOTAError.invalid }
            if capabilities.features.contains("authoredGroupOrganization") && (!supportsGroupOrganization || !capabilities.features.contains("authoredSocial")) { throw NOOTAError.invalid }
        }
        let groups = [species,scenes ?? []]
        for group in groups {
            guard group.count <= 64,Set(group.map(\.id)).count == group.count else { throw NOOTAError.invalid }
            for entry in group { try entry.validate() }
        }
        let keys = groups.flatMap{$0.map(\.key)}
        guard Set(keys).count == keys.count else { throw NOOTAError.invalid }
    }
}
nonisolated enum NOSoftwareV1 {
    static let service = "8d7e0050" + NOProtocolV1.suffix
    static let control = "8d7e0051" + NOProtocolV1.suffix
    static let status = "8d7e0052" + NOProtocolV1.suffix
    static let check = Data([1,1])
    static let install = Data([1,2])
    enum Phase: UInt8, Sendable {
        case idle, checking, available, queued, installing, trial, installed, failed, rolledBack, upToDate
        var restarting: Bool { [.queued,.installing,.trial].contains(self) }
    }
    enum ErrorCode: UInt8, Sendable { case none, check, activation, rollback, interrupted }
    struct Status: Sendable, Equatable {
        let phase: Phase
        let error: ErrorCode
        let current: UInt32
        let candidate: UInt32
        let highest: UInt32
        var canInstall: Bool { phase == .available && candidate > max(current,highest) && error == .none }
    }
    static func decode(_ raw: Data) throws -> Status {
        let b = Array(raw)
        guard b.count == 16,b[0] == 1,b[3] == 0,let phase = Phase(rawValue:b[1]),
              let error = ErrorCode(rawValue:b[2]) else { throw NOOTAError.invalid }
        let value = Status(phase:phase,error:error,current:NOTransactionV1.read32(b,4),
                           candidate:NOTransactionV1.read32(b,8),highest:NOTransactionV1.read32(b,12))
        if phase == .available && !value.canInstall { throw NOOTAError.invalid }
        return value
    }
    struct Pending: Codable, Equatable, Sendable {
        let deviceID: UUID
        let oldBuild: UInt32
        let targetBuild: UInt32
        var deadline: Date
        func outcome(_ status: Status) -> Outcome {
            if status.phase == .installed,status.current == targetBuild,status.highest >= targetBuild,status.error == .none { return .installed }
            if status.phase == .rolledBack,status.current == oldBuild,status.candidate == targetBuild,status.error == .rollback { return .rolledBack }
            if status.phase == .failed,status.current == oldBuild { return .failed }
            if status.phase.restarting { return .waiting }
            return .uncertain
        }
    }
    enum Outcome: String, Sendable { case installed, rolledBack, failed, waiting, uncertain }
}


/// Bounded advisory metadata inspection only. The device still authenticates
/// the complete ZIP, signature, digest, dependencies and world admission.
/// Unsupported ZIP framing is deliberately left to the existing server verifier.
nonisolated struct NOResourcePackageRequirements: Sendable {
    let schema: Int
    let minimum: String
    let features: Set<String>
    static func inspect(_ archive: Data) -> Self? {
        guard (1...NOResourceV1.maxArchive).contains(archive.count) else { return nil }
        let bytes=Array(archive)
        func u16(_ i:Int)->Int { Int(bytes[i]) | (Int(bytes[i+1]) << 8) }
        func u32(_ i:Int)->Int { u16(i) | (u16(i+2) << 16) }
        var offset=0
        var entries:[String:Data]=[:]
        while offset+4<=bytes.count && u32(offset)==0x04034b50 {
            guard entries.count<3,offset+30<=bytes.count else { return nil }
            let flags=u16(offset+6),method=u16(offset+8)
            let compressed=u32(offset+18),size=u32(offset+22)
            let nameLength=u16(offset+26),extraLength=u16(offset+28)
            let start=offset+30+nameLength+extraLength
            guard flags & ~0x0800 == 0,(method==0 || method==8),(1...16384).contains(size),
                  compressed>0,start<=bytes.count,compressed<=bytes.count-start,
                  (1...64).contains(nameLength),
                  let name=String(bytes:bytes[(offset+30)..<(offset+30+nameLength)],encoding:.utf8),
                  ["manifest.json","creature.json","scene.json","signature.bin"].contains(name),entries[name]==nil else { return nil }
            let payload=Array(bytes[start..<(start+compressed)])
            if method==0 {
                guard compressed==size else { return nil }
                entries[name]=Data(payload)
            } else {
                #if canImport(Compression)
                var output=[UInt8](repeating:0,count:size+1)
                let decoded=output.withUnsafeMutableBufferPointer { dest in
                    payload.withUnsafeBufferPointer { src in
                        compression_decode_buffer(dest.baseAddress!,dest.count,src.baseAddress!,src.count,nil,COMPRESSION_ZLIB)
                    }
                }
                guard decoded==size else { return nil }
                entries[name]=Data(output.prefix(size))
                #else
                return nil
                #endif
            }
            offset=start+compressed
        }
        guard offset+4<=bytes.count,u32(offset)==0x02014b50,entries.count==3,
              entries["signature.bin"]?.count==64,
              let manifest=entries["manifest.json"],
              let object=(try? JSONSerialization.jsonObject(with:manifest)) as? [String:Any],
              let schema=object["schemaVersion"] as? Int,schema>0,
              let minimum=object["minEngineVersion"] as? String,(try? NOResourceVersion(minimum)) != nil,
              let type=object["packageType"] as? String ?? (entries["creature.json"] != nil ? "creature" : nil),
              ["creature","scene"].contains(type),
              let data=entries[type=="scene" ? "scene.json" : "creature.json"],
              let spec=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any] else { return nil }
        let mapping=["habitat":"regionalHabitat","trophic":"regionalFoodWeb","lifecycle":"authoredLifecycle",
                     "reproduction":"authoredReproduction","behavior":"authoredBehavior","physiology":"authoredDiveInterval",
                     "genetics":"authoredGenetics","social":"authoredSocial","combat":"authoredCombat",
                     "migration":"authoredLocalMigration","substrate":"authoredSubstrate","metabolism":"authoredMetabolism"]
        var features=Set(mapping.compactMap { key,value in spec[key] != nil ? value : nil })
        if (spec["social"] as? [String:Any])?["organization"] != nil { features.insert("authoredGroupOrganization") }
        if let rep=spec["reproduction"] as? [String:Any],(rep["habitat"] as? String != "water" || rep["seasonMask"] != nil || rep["eggIncubation"] != nil) { features.insert("authoredNurseries") }
        if type=="scene" && spec["ecology"] != nil { features.insert("authoredSceneEcology") }
        if type=="scene" && spec["microhabitat"] != nil { features.insert("authoredMicrohabitat") }
        if let physiology=spec["physiology"] as? [String:Any],Set(physiology.keys) != ["diveSeconds"] { features.insert("authoredRespiration") }
        return Self(schema:schema,minimum:minimum,features:features)
    }
    func blockKey(catalog: NOResourceCatalog?) -> String? {
        guard let catalog else { return schema>=2 ? "ota.refreshCompatibility" : nil }
        if let version=catalog.engineVersion,let installed=try? NOResourceVersion(version),let required=try? NOResourceVersion(minimum),installed<required { return "ota.incompatibleEngine" }
        if schema>=2 && (catalog.engineVersion==nil || catalog.capabilities==nil) { return "ota.incompatibleEngine" }
        if let capabilities=catalog.capabilities {
            if !capabilities.packSchemas.contains(schema) || !features.isSubset(of:Set(capabilities.features)) { return "ota.incompatibleEngine" }
        }
        return nil
    }
}
