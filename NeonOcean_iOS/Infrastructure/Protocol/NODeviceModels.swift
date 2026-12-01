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

nonisolated struct NORendererRecovery: Decodable, Equatable, Sendable {
    let source: Int64
    let replaced: Int64
    let promoted: Int64
    enum CodingKeys: String, CodingKey {
        case source = "from", replaced = "head", promoted
    }
    func validate(snapshot: Int64) throws {
        guard source > 0, source < replaced, replaced < promoted, promoted <= snapshot else {
            throw NOTransactionV1.Failure.invalidModel
        }
    }
}

nonisolated struct NODeviceStatus: Decodable, Equatable, Sendable {
    let available: Bool
    let snapshotId: Int64?
    let savedAt: Double?
    let recovered: Bool?
    var worldId:String? = nil
    var worldEpoch:Int? = nil
    var world:NOPopulationWorld? { NOPopulationWorld.decode(id:worldId,epoch:worldEpoch) }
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
    var regionalEnvironment: NORegionalEnvironment? = nil
    var rendererRecovery: NORendererRecovery? = nil
    var reservedPopulation:Int? = nil
    var availableSlots:Int? = nil

    func validate() throws {
        guard available else { return }
        guard (worldId==nil && worldEpoch==nil) || world != nil else { throw NOTransactionV1.Failure.invalidModel }
        guard let snapshotId, snapshotId > 0, let savedAt, savedAt.isFinite, savedAt > 0,
              recovered != nil, let population, (0...100).contains(population),
              let births, births >= 0, let deaths, deaths >= 0, let mutations, mutations >= 0,
              let broods, broods >= 0, let territories, territories >= 0, let relations, relations >= 0,
              let mode, !mode.isEmpty, let scene, !scene.isEmpty,
              let timeScale, timeScale.isFinite, timeScale >= 0,
              let oxygen, (0...100).contains(oxygen), let quality, (0...100).contains(quality),
              let nutrients, (0...100).contains(nutrients) else { throw NOTransactionV1.Failure.invalidModel }
        guard (reservedPopulation==nil)==(availableSlots==nil),reservedPopulation.map({(0...100).contains($0) && $0+population<=100}) ?? true,
              availableSlots.map({(0...100).contains($0) && $0+population+(reservedPopulation ?? 0)<=100}) ?? true else { throw NOTransactionV1.Failure.invalidModel }
        try rendererRecovery?.validate(snapshot:snapshotId)
        try balance?.validate()
        try regionalEnvironment?.validate()
        if let column=regionalEnvironment?.waterColumn,!column.isEmpty,abs(column.map(\.nutrients).reduce(0,+)-nutrients)>0.0001 { throw NOTransactionV1.Failure.invalidModel }
        if let region=regionalEnvironment, let biome=balance?.foodWebBiome,region.biomeId != biome { throw NOTransactionV1.Failure.invalidModel }
        if let mineral=balance?.materialLedger?["mineralCurrent"], abs(mineral-nutrients/0.014)>0.002 { throw NOTransactionV1.Failure.invalidModel }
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
    let performance: Performance?
    struct Performance: Decodable, Equatable, Sendable {
        let stale: Bool?
        let sampleAgeSeconds: Double?
        let fps: Double?
        let population: Int?
        let thermalLevel: Int?
        let memoryLevel: Int?
        let memoryBytes: UInt64?
        let completedSimSteps: UInt64?
        let droppedSimSeconds: Double?
        let droppedFrameSeconds: Double?
        let droppedWorkerSeconds: Double?
        let uninitializedSeconds: Double?
        let simDebtSeconds: Double?
        let saveErrors: Int?
        let saveDurationMs: Double?
        let tickMs: Double?
        let internalScale: Double?
        let atlasPages: Int?
        let spriteCache: Int?
        var displayV1: Display?
    }
    struct Display: Decodable, Equatable, Sendable {
        let version: Int
        let backend: String?
        let reportedScreen: [Int]?
        let activeModes: [[Int]]?
        let sessionAvailable: Bool?
        let renderSuspended: Bool?
        let window: [Int]?
        let render: [Int]?
        let world: [Int]?
        let dpi: Int?
        let headless: Bool?
        let connected: Bool?
        let settled: Bool?

        static func dimensions(_ pair: [Int]?) -> String? {
            guard let pair, pair.count == 2, pair.allSatisfy({ (1...16384).contains($0) }) else { return nil }
            return "\(pair[0]) × \(pair[1])"
        }
    }
    /// Strict numeric allowlist: never serializes arbitrary device text or identifiers.
    func redactedReport() throws -> String {
        var report: [String: Any] = ["schemaVersion": 1]
        func add(_ key: String, _ value: Double?) {
            if let value, value.isFinite, value >= 0 { report[key] = value }
        }
        add("diskFreeBytes", diskFreeBytes.map(Double.init))
        if let value = cpuTemperatureC, value.isFinite { report["cpuTemperatureC"] = value }
        add("memoryTotalKiB", memoryKiB?.total.map(Double.init))
        add("memoryAvailableKiB", memoryKiB?.available.map(Double.init))
        if let performance {
            report["sampleStale"] = performance.stale != false
            if performance.stale == false {
                add("sampleAgeSeconds", performance.sampleAgeSeconds)
                add("fps", performance.fps)
                add("population", performance.population.map(Double.init))
                add("thermalLevel", performance.thermalLevel.map(Double.init))
                add("memoryLevel", performance.memoryLevel.map(Double.init))
                add("memoryBytes", performance.memoryBytes.map(Double.init))
                add("completedSimSteps", performance.completedSimSteps.map(Double.init))
                add("droppedSimSeconds", performance.droppedSimSeconds)
                add("droppedFrameSeconds", performance.droppedFrameSeconds)
                add("droppedWorkerSeconds", performance.droppedWorkerSeconds)
                add("uninitializedSeconds", performance.uninitializedSeconds)
                add("simDebtSeconds", performance.simDebtSeconds)
                add("saveErrors", performance.saveErrors.map(Double.init))
                add("saveDurationMs", performance.saveDurationMs)
                add("tickMs", performance.tickMs)
                add("internalScale", performance.internalScale)
                add("atlasPages", performance.atlasPages.map(Double.init))
                add("spriteCache", performance.spriteCache.map(Double.init))
            }
        } else {
            report["sampleStale"] = true // legacy telemetry is not freshness-validated
        }
        let bytes = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        return String(decoding: bytes, as: UTF8.self)
    }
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
    var worldDelta = NOWorldDelta.Cache()
    var receivedAt: Date?
    var loading = false
    var errorKey: String?
    var infoErrorKey: String?
    var diagnosticsErrorKey: String?
}




/// Read-only presentation projection. The server retains ecological authority.
nonisolated struct NOWorldDelta: Decodable, Equatable, Sendable {
    struct Cursor: Codable, Equatable, Sendable {
        let session: String
        let vector: [String]
        var valid: Bool {
            let parts = session.split(separator: ":", omittingEmptySubsequences: false)
            return parts.count == 2 && parts.allSatisfy {
                !$0.isEmpty && $0.utf8.count <= 20 && $0.utf8.allSatisfy { (48...57).contains($0) }
            } && vector.count == 3 && vector.allSatisfy {
                guard let n = Int64($0), n >= -1 else { return false }
                return String(n) == $0
            }
        }
    }
    struct Vitals: Decodable, Equatable, Sendable {
        let reset: Bool
        let ids: [String]
        let removed: [String]
        let masks: [Int]
        let width: Int
        let rows: [Double]
    }
    struct Ages: Decodable, Equatable, Sendable {
        let reset: Bool
        let ready: Bool
        let ids: [String]
        let masks: [Int]
        let width: Int
        let rows: [Double]
    }
    let available: Bool
    let version: Int
    let cursor: Cursor?
    let fields: [Int]?
    let environment: [Double]?
    let nutrients: Double?
    let stocks: [String:Double]?
    let vitals: Vitals?
    let ages: Ages?
    let worldId: String?
    let worldEpoch: Int?
    var world: NOPopulationWorld? { NOPopulationWorld.decode(id:worldId,epoch:worldEpoch) }

    struct Cache: Equatable, Sendable {
        private(set) var cursor: Cursor?
        private(set) var world: NOPopulationWorld?
        private(set) var residents: [String:[Double]] = [:]
        private(set) var ages: [String:[Double]] = [:]
        private(set) var environment: [Double] = []
        private(set) var nutrients: Double?
        private(set) var stocks: [String:Double] = [:]
        private(set) var fields: [Int] = []

        mutating func apply(_ reply: NOWorldDelta, expectedWorld: NOPopulationWorld?) throws {
            guard reply.version == 1 else { throw NOLifeFailure.invalid }
            guard reply.available else { throw NOLifeFailure.unsupported }
            guard (reply.worldId == nil) == (reply.worldEpoch == nil),
                  (reply.worldId == nil || reply.world != nil),
                  expectedWorld == nil || reply.world == expectedWorld,
                  let next=reply.cursor, next.valid, next.vector.allSatisfy({ (Int64($0) ?? -1) >= 0 }),
                  let vital=reply.vitals, let age=reply.ages, let fieldMasks=reply.fields,
                  fieldMasks.count == 6, fieldMasks.allSatisfy({ (0...0x7fffffff).contains($0) }),
                  let env=reply.environment, env.count == 6, env.allSatisfy({ $0.isFinite }),
                  (0...100).contains(env[0]), (0...100).contains(env[1]),
                  let nutrient=reply.nutrients, (0...100).contains(nutrient),
                  let stock=reply.stocks, Set(stock.keys)==Set(["phyto","zoo","krill","seaweed","forage","benthos"]),
                  stock.values.allSatisfy({ (0...1000).contains($0) }),
                  vital.width == 8, age.width == 4,
                  vital.ids.count <= 100, vital.removed.count <= 256, age.ids.count <= 100,
                  Set(vital.ids).count == vital.ids.count, Set(vital.removed).count == vital.removed.count,
                  Set(age.ids).count == age.ids.count,
                  (vital.ids + vital.removed + age.ids).allSatisfy(NOLifeValidation.validID),
                  Set(vital.ids).isDisjoint(with: Set(vital.removed)),
                  vital.masks.count == vital.ids.count, vital.masks.allSatisfy({ (1...0x3fff).contains($0) }),
                  age.masks.count == age.ids.count, age.masks.allSatisfy({ (1...15).contains($0) }),
                  vital.rows.count == vital.ids.count*8, age.rows.count == age.ids.count*4,
                  vital.rows.allSatisfy({ $0.isFinite }), age.rows.allSatisfy({ $0.isFinite && $0 >= 0 })
            else { throw NOLifeFailure.invalid }
            let same = cursor?.session == next.session && world == reply.world
            if !same && !vital.reset { throw NOLifeFailure.snapshotChanged }
            if same, let previous=cursor {
                guard zip(previous.vector,next.vector).allSatisfy({ (Int64($0.0) ?? -1) <= (Int64($0.1) ?? -1) }) else {
                    throw NOLifeFailure.snapshotChanged
                }
            }
            var nextResidents = vital.reset ? [:] : residents
            var nextAges = age.reset || !same || !age.ready ? [:] : ages
            for id in vital.removed { nextResidents.removeValue(forKey:id); nextAges.removeValue(forKey:id) }
            for (i,id) in vital.ids.enumerated() {
                nextResidents[id] = Array(vital.rows[(i*8)..<(i*8+8)])
            }
            if age.ready {
                for (i,id) in age.ids.enumerated() where nextResidents[id] != nil {
                    nextAges[id] = Array(age.rows[(i*4)..<(i*4+4)])
                }
            }
            nextAges = nextAges.filter { nextResidents[$0.key] != nil }
            guard nextResidents.count <= 100 else { throw NOLifeFailure.invalid }
            // Publish only after the entire receipt passes validation.
            residents=nextResidents; ages=nextAges; cursor=next; world=reply.world
            environment=env; nutrients=nutrient; stocks=stock; fields=fieldMasks
        }
    }
}
