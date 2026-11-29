import Foundation
import PToolsModelCore

nonisolated struct NODeviceInfo: Decodable, Equatable, Sendable {
    let device: String
    let protocolVersion: Int
    let architecture: String
    let resourceEngine: String
    let databaseSchema: Int
    let capabilities: [String]

    enum CodingKeys: String, CodingKey {
        case device, architecture, resourceEngine, databaseSchema, capabilities
        case protocolVersion = "protocol"
    }
}

/// Optional V1 balance statistics from the same committed world snapshot.
nonisolated struct NOEcologicalBalance: Decodable, Equatable, Sendable {
    struct Sample: Decodable, Equatable, Sendable {
        let clock: Double
        let population: Int
        let species: Int
        let births: Int
        let deaths: Int
        let immigrants: Int
    }
    let stocks: [String:Double]
    let clock: Double
    let production: Double
    let recycling: Double
    let consumed: Double
    let respiration: Double
    let immigrants: Int
    let diseaseCases: Int
    let deathCauses: [String:Int]
    let speciesCounts: [String:Int]
    let history: [Sample]
    let extinct: [String]
    var foodWeb: [String:[String]]? = nil
    var stockImported: Double? = nil
    var hazardKind: String? = nil
    var hazardCount: Int? = nil
    var fecalMass: Double? = nil
    var excretions: Int? = nil
    func validate() throws {
        let base = Set(["phyto","zoo","krill","seaweed"])
        let keys = Set(stocks.keys)
        guard keys == base || keys == base.union(["forage","benthos"]),
              stocks.values.allSatisfy({ (0...1000).contains($0) }),
              [clock,production,recycling,consumed,respiration].allSatisfy(NOLifeValidation.time),
              immigrants >= 0,diseaseCases >= 0,stockImported.map(NOLifeValidation.time) ?? true,fecalMass.map(NOLifeValidation.time) ?? true,excretions.map({ $0 >= 0 }) ?? true,hazardCount.map({ $0 >= 0 }) ?? true,hazardKind.map({ ["","algal_bloom","low_oxygen"].contains($0) }) ?? true,deathCauses.count <= 16,deathCauses.values.allSatisfy({ $0 >= 0 }),
              speciesCounts.count <= 100,speciesCounts.values.allSatisfy({ (1...100).contains($0) }),
              speciesCounts.values.reduce(0,+) <= 100,extinct.count <= 128,
              history.count <= 24,history.allSatisfy({ NOLifeValidation.time($0.clock) && (0...100).contains($0.population) && (0...100).contains($0.species) && $0.births >= 0 && $0.deaths >= 0 && $0.immigrants >= 0 }),
              history.dropFirst().enumerated().allSatisfy({ history[$0.offset].clock <= $0.element.clock }),
              foodWeb.map({ $0.count <= 32 && $0.values.allSatisfy({ $0.count <= 32 && $0.allSatisfy(NOLifeValidation.validText) }) }) ?? true
        else { throw NOTransactionV1.Failure.invalidModel }
    }
}

nonisolated struct NODeviceStatus: Decodable, Equatable, Sendable {
    let available: Bool
    let snapshotId: Int64?
    let savedAt: Double?
    let recovered: Bool?
    let population: Int?
    let births: Int?
    let deaths: Int?
    let mutations: Int?
    let mode: String?
    let timeScale: Double?
    let scene: String?
    let oxygen: Double?
    let quality: Double?
    let nutrients: Double?
    let broods: Int?
    let territories: Int?
    let relations: Int?
    var balance: NOEcologicalBalance? = nil

    func validate() throws {
        guard available else { return }
        guard let snapshotId, snapshotId > 0, let savedAt, savedAt.isFinite, savedAt > 0,
              recovered != nil, let population, (0...100).contains(population),
              let births, births >= 0, let deaths, deaths >= 0, let mutations, mutations >= 0,
              let broods, broods >= 0, let territories, territories >= 0, let relations, relations >= 0,
              let mode, !mode.isEmpty, let scene, !scene.isEmpty,
              let timeScale, timeScale.isFinite, timeScale >= 0,
              let oxygen, (0...100).contains(oxygen), let quality, (0...100).contains(quality),
              let nutrients, (0...100).contains(nutrients) else { throw NOTransactionV1.Failure.invalidModel }
        try balance?.validate()
    }

    func freshness(now: Date = .now) -> NODeviceFreshness {
        guard available, let savedAt else { return .unavailable }
        let age = now.timeIntervalSince1970 - savedAt
        if age < -5 { return .clockMismatch }
        return age > 30 ? .stale : .recent
    }
}

nonisolated enum NODeviceFreshness: String, Sendable {
    case unavailable, recent, stale, clockMismatch
}

nonisolated struct NODeviceDiagnostics: Decodable, Equatable, Sendable {
    let architecture: String?
    let os: String?
    let diskFreeBytes: UInt64?
    let loadAverage: [Double]?
    let cpuTemperatureC: Double?
    let memoryKiB: Memory?
    let world: World?
    let worldError: String?
    let engine: Engine?
    struct Engine: Decodable, Equatable, Sendable {
        let fps: Double?
        let quality: String?
        let memoryBytes: UInt64?
        let savedAt: Double?
        let saveErrors: Int?
        let saveDurationMs: Double?
        let timestamp: Double?
        let scene: String?
    }
    struct Memory: Decodable, Equatable, Sendable {
        let total: UInt64?
        let available: UInt64?
        enum CodingKeys: String, CodingKey {
            case total = "MemTotal"
            case available = "MemAvailable"
        }
    }
    struct World: Decodable, Equatable, Sendable {
        let snapshotId: Int64?
        let savedAt: Double?
        let recovered: Bool?
    }
}

/// Bounded strict JSON parsing via PToolsModelCore. Validate semantic constraints separately.
nonisolated enum NODeviceDecoder {
    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try PTModelDecoder(policy: .strict, duplicateKeyPolicy: .reject,
                           limits: .init(maxInputBytes: NOTransactionV1.maxReply, maxDepth: 32,
                                         maxStringBytes: 8192, maxCollectionCount: 4096,
                                         maxObjectKeyCount: 4096, maxNumberDigits: 64))
            .decode(type, from: data)
    }
}

nonisolated struct NODashboardSnapshot: Equatable, Sendable {
    var info: NODeviceInfo?
    var status: NODeviceStatus?
    var diagnostics: NODeviceDiagnostics?
    var receivedAt: Date?
    var loading = false
    var errorKey: String?
    var infoErrorKey: String?
    var diagnosticsErrorKey: String?
}
