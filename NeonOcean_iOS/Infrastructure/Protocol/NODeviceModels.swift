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
    var foodWebRevision: Int? = nil
    var foodWebBiome: String? = nil
    var resourceLedger: [String:Double]? = nil
    var detritusCurrent: Double? = nil
    var parasiteHosts: Int? = nil
    var parasiteLoad: Double? = nil
    var parasiteStages: [String:Double]? = nil
    var materialLedger: [String:Double]? = nil
    var stockImported: Double? = nil
    var hazardKind: String? = nil
    var hazardCount: Int? = nil
    var fecalMass: Double? = nil
    var excretions: Int? = nil
    static let ledgerKeys: Set<String> = ["stockOpening","stockAdded","stockRemoved","detritusOpening","detritusAdded","detritusScavenged","detritusMineralized","detritusOverflow","gutOverflow","foodConsumed","foodExpired"]
    static func validateLedger(_ ledger:[String:Double], stockCurrent:Double,detritusCurrent:Double?) throws {
        guard Set(ledger.keys)==ledgerKeys,ledger.values.allSatisfy({$0.isFinite && $0>=0}),stockCurrent.isFinite,let waste=detritusCurrent,waste.isFinite,(0...2400).contains(waste) else { throw NOTransactionV1.Failure.invalidModel }
        let opening=ledger["stockOpening",default:0], added=ledger["stockAdded",default:0], removed=ledger["stockRemoved",default:0]
        let wasteOpening=ledger["detritusOpening",default:0], wasteAdded=ledger["detritusAdded",default:0]
        let wasteRemoved=ledger["detritusScavenged",default:0]+ledger["detritusMineralized",default:0]+ledger["detritusOverflow",default:0]
        guard abs(stockCurrent-(opening+added-removed))<=max(0.001,added*0.00000001),abs(waste-(wasteOpening+wasteAdded-wasteRemoved))<=max(0.001,wasteAdded*0.00000001) else { throw NOTransactionV1.Failure.invalidModel }
    }
    static let materialKeys: Set<String> = ["digestOpening","digestIn","digestOut","gutOpening","gutIn","gutOut","mineralOpening","mineralIn","mineralOut","respired","gutExport","mineralExport","removedReserve","bodyInput","totalOpening","externalInput","externalOutput","digestCurrent","gutCurrent","mineralCurrent","totalCurrent","residual"]
    static func validateMaterial(_ ledger:[String:Double],stocks:Double,waste:Double) throws {
        guard Set(ledger.keys)==materialKeys,stocks.isFinite,waste.isFinite,stocks>=0,waste>=0,ledger.allSatisfy({ $0.value.isFinite && ($0.key=="residual" || $0.value>=0) }) else { throw NOTransactionV1.Failure.invalidModel }
        func v(_ key:String)->Double { ledger[key,default:0] }
        for pool in ["digest","gut","mineral"] {
            let current=v(pool+"Current"), added=v(pool+"In")
            guard abs(current-(v(pool+"Opening")+added-v(pool+"Out")))<=max(0.002,added*0.00000001) else { throw NOTransactionV1.Failure.invalidModel }
        }
        let total=stocks+waste+v("digestCurrent")+v("gutCurrent")+v("mineralCurrent")
        let residual=total-(v("totalOpening")+v("externalInput")-v("externalOutput"))
        let tolerance=max(0.005,v("externalInput")*0.00000001)
        guard total.isFinite,abs(v("totalCurrent")-total)<=tolerance,abs(residual)<=tolerance,abs(v("residual")-residual)<=tolerance,v("gutCurrent")<=2500.001,v("mineralCurrent")<=100/0.014+0.001 else { throw NOTransactionV1.Failure.invalidModel }
    }
    func validate() throws {
        if let material=materialLedger {
            guard let waste=detritusCurrent else { throw NOTransactionV1.Failure.invalidModel }
            try Self.validateMaterial(material,stocks:stocks.values.reduce(0,+),waste:waste)
        }
        if let stages=parasiteStages {
            guard Set(stages.keys)==Set(["eggs","larvae","attached","cleaned","juvenile","mature"]),stages.values.allSatisfy({$0.isFinite && $0>=0}),stages["eggs",default:0]<=10,stages["larvae",default:0]<=10,let load=parasiteLoad,abs(stages["juvenile",default:0]+stages["mature",default:0]-load)<=0.001 else { throw NOTransactionV1.Failure.invalidModel }
        }
        if let ledger = resourceLedger {
            try Self.validateLedger(ledger,stockCurrent:stocks.values.reduce(0,+),detritusCurrent:detritusCurrent)
            guard let hosts=parasiteHosts, (0...100).contains(hosts), let load=parasiteLoad,load.isFinite,(0...Double(hosts)).contains(load) else { throw NOTransactionV1.Failure.invalidModel }
        } else if detritusCurrent != nil || parasiteHosts != nil || parasiteLoad != nil { throw NOTransactionV1.Failure.invalidModel }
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
              (foodWebRevision == nil && foodWebBiome == nil || foodWebRevision == 1 && foodWebBiome.map(NOFoodWebPage.biomes.contains) == true),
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
    var regionalEnvironment: NORegionalEnvironment? = nil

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


/// Read-only potential relationship page, independent of changing world snapshots.
nonisolated struct NOFoodWebPage: Decodable, Equatable, Sendable {
    static let biomes: Set<String> = ["legacy","pacific_reef","pacific_kelp","pacific_deep","atlantic_shelf","atlantic_reef","atlantic_deep","indian_reef","indian_seagrass","indian_deep","arctic_ice","arctic_shelf","arctic_deep","southern_ice","southern_shelf","southern_open"]
    static let kinds: Set<String> = ["predation","grazing","filter","mutualism","cleaning","competition","defense","cooperation",scavenging","decomposition","parasitism","habitat"]
    struct Edge: Decodable, Equatable, Hashable, Sendable {
        let source: String
        let target: String
        let kind: String
    }
    let schemaVersion: Int
    let revision: Int
    let biomeId: String
    let total: Int
    let offset: Int
    let items: [Edge]
    let model: String
    let unsupported: [String]
    static func identifier(_ s: String) -> Bool {
        s.range(of: "^[a-z][a-z0-9_]{0,63}$", options: .regularExpression) != nil
    }
    func validate(biome: String, offset requested: Int, limit: Int, expectedRevision:Int=1) throws {
        guard schemaVersion == 1, [1,2].contains(expectedRevision),revision == expectedRevision, model == "curated_gameplay_approximation",
              Self.biomes.contains(biomeId), biomeId == biome, offset == requested,
              (0...10000).contains(total), (0...10000).contains(offset), (1...20).contains(limit),
              items.count == min(limit,max(0,total-offset)), Set(items).count == items.count,
              items.allSatisfy({ Self.identifier($0.source) && Self.identifier($0.target) && Self.kinds.contains($0.kind) && (revision==2 || !["parasitism","habitat"].contains($0.kind)) && ($0.source != $0.target || $0.kind == "cooperation") }),
              unsupported.count <= 16, unsupported.allSatisfy(Self.identifier) else { throw NOLifeFailure.invalid }
    }
}


/// Optional telemetry from the currently saved regional world; units are game proxies.
nonisolated struct NORegionalEnvironment: Decodable, Equatable, Sendable {
    struct Layer: Decodable, Equatable, Sendable {
        let id: String
        let minDepth: Double
        let maxDepth: Double
        let pressureBar: Double
    }
    let revision:Int
    let biomeId:String
    let model:String
    let clock:Double
    let event:String
    let eventUntil:Double
    let eventCount:Int
    let nextEvent:Double
    let seaIce:Double
    let daylight:Double
    let seasonal:Double
    let snowImported:Double
    let snowRecycled:Double?
    let migrationWindows:Int
    let migrationWindow:Bool
    let surfaceAccess:Bool
    let depthMin:Double
    let depthMax:Double
    let layers:[Layer]
    let temperature:Double
    let salinity:Double
    let light:Double
    let phProxy:Double?
    let currentX:Double?
    let currentY:Double?
    struct WaterLayer: Decodable, Equatable, Sendable {
        let id:String
        let minDepth:Double
        let maxDepth:Double
        let fraction:Double
        let nutrients:Double
    }
    let waterColumn:[WaterLayer]?
    let routePhase:Double?
    let iceRestAvailable:Bool?
    let airRecovering:Int?
    let airSeeking:Int?
    let iceNursery:Bool?
    let shoreNursery:Bool?
    let nurseryBroods:Int?
    let migrationRouteCount:Int?
    func validate() throws {
        guard revision==1,model=="provisional_game_environment",biomeId != "legacy",NOFoodWebPage.biomes.contains(biomeId),
              [clock,eventUntil,nextEvent,snowImported,snowRecycled ?? 0].allSatisfy({$0.isFinite && $0>=0}),
              eventCount>=0,migrationWindows>=0,["","heatwave","cold_snap","storm","low_oxygen","algal_bloom","snow_pulse"].contains(event),
              (0...0.92).contains(seaIce),(0...1).contains(daylight),(-1...1).contains(seasonal),
              (-2...40).contains(temperature),(0...45).contains(salinity),(0...1).contains(light),phProxy.map({ (7...8.3).contains($0) }) ?? true,
              (currentX==nil)==(currentY==nil),currentX.map({ (-10...10).contains($0) }) ?? true,currentY.map({ (-2...2).contains($0) }) ?? true,
              (0...11000).contains(depthMin),(0...11000).contains(depthMax),depthMax>depthMin,surfaceAccess==(depthMin==0),
              (1...3).contains(layers.count),layers.first?.minDepth==depthMin,layers.last?.maxDepth==depthMax,
              Set(layers.map(\.id)).count==layers.count else { throw NOTransactionV1.Failure.invalidModel }
        let iceRegions=Set(["arctic_ice","arctic_shelf","southern_ice","southern_shelf","southern_open"])
        let shoreRegions=Set(["pacific_reef","pacific_kelp","atlantic_reef","atlantic_shelf","indian_reef","indian_seagrass","southern_ice","southern_shelf"])
        guard iceNursery.map({$0 == (surfaceAccess && iceRegions.contains(biomeId) && seaIce>=0.35 && event != "storm")}) ?? true,
              shoreNursery.map({$0 == (shoreRegions.contains(biomeId) && event != "storm")}) ?? true,
              nurseryBroods.map({(0...100).contains($0)}) ?? true,
              migrationRouteCount.map({(0...6).contains($0)}) ?? true else { throw NOTransactionV1.Failure.invalidModel }
        guard routePhase.map({$0.isFinite && $0>=0 && $0<1}) ?? true,
              airRecovering.map({(0...100).contains($0)}) ?? true,
              airSeeking.map({(0...100).contains($0)}) ?? true,
              iceRestAvailable.map({$0 == (surfaceAccess && seaIce>=0.25)}) ?? true else { throw NOTransactionV1.Failure.invalidModel }
        if let column=waterColumn,!column.isEmpty {
            guard column.count==layers.count,abs(column.map(\.fraction).reduce(0,+)-1)<0.0001,column.map(\.nutrients).reduce(0,+)<=100.0001 else { throw NOTransactionV1.Failure.invalidModel }
            for (row,layer) in zip(column,layers) {
                guard row.id==layer.id,row.minDepth==layer.minDepth,row.maxDepth==layer.maxDepth,
                      row.fraction.isFinite,abs(row.fraction-(row.maxDepth-row.minDepth)/(depthMax-depthMin))<0.0001,
                      (0...100).contains(row.nutrients) else { throw NOTransactionV1.Failure.invalidModel }
            }
        }
        var previous=depthMin
        for layer in layers {
            guard ["surface","twilight","deep"].contains(layer.id),layer.minDepth==previous,
                  layer.maxDepth>layer.minDepth,layer.maxDepth<=depthMax,layer.pressureBar.isFinite,
                  abs(layer.pressureBar-(1+(layer.minDepth+layer.maxDepth)*0.05))<0.001 else { throw NOTransactionV1.Failure.invalidModel }
            previous=layer.maxDepth
        }
    }
}
