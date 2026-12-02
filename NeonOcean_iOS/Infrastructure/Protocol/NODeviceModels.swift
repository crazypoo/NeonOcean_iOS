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
