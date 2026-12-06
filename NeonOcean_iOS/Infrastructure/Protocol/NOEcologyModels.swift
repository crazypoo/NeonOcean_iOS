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
    var worldId:String? = nil
    var worldEpoch:Int? = nil
    let total: Int?
    let offset: Int?
    let items: [Row]?
}
nonisolated struct NOEcologyPages<Row: NOEcologyRow>: Sendable {
    private static var pageSize: Int { 20 }
    private(set) var stamp: NOLifeStamp?
    private(set) var total: Int?
    private(set) var rows: [Row] = []
    private(set) var unavailable = false
    private var keys: Set<String> = []
    private(set) var tailStart: Int?
    var nextOffset: Int { rows.count }
    var hasMore: Bool { tailStart.map { $0 > 0 } ?? (total.map { rows.count < $0 } ?? false) }
    var request: (offset: Int, limit: Int) {
        if let tailStart { return (max(0,tailStart-Self.pageSize),min(Self.pageSize,tailStart)) }
        return (rows.count,Self.pageSize)
    }

    mutating func append(_ page: NOEcologyPage<Row>, offset: Int, limit: Int) throws {
        guard tailStart == nil, offset == rows.count, (1...20).contains(limit) else { throw NOLifeFailure.invalid }
        guard page.available else {
            if stamp != nil { throw NOLifeFailure.snapshotChanged }
            unavailable = true; return
        }
        let incoming = try NOLifeStamp(id: page.snapshotId,savedAt:page.savedAt,recovered:page.recovered,worldId:page.worldId,worldEpoch:page.worldEpoch)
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
        let incoming = try NOLifeStamp(id:page.snapshotId,savedAt:page.savedAt,recovered:page.recovered,worldId:page.worldId,worldEpoch:page.worldEpoch)
        guard incoming == stamp else { throw NOLifeFailure.snapshotChanged }
        guard page.total == total, page.offset == offset, let items = page.items, items.count == limit else { throw NOLifeFailure.invalid }
        for item in items { try item.validate() }
        rows.insert(contentsOf:items,at:0)
        tailStart = offset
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
        var nutrients:Double? = nil
        var oxygen:Double? = nil
        var hungry:Int? = nil
        var consumers:Int? = nil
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
    var bodyShadow:[String:Double]? = nil
    var sixPoolShadow:[String:Double]? = nil
    var sixPoolGate:NOSixPoolGate? = nil
    var oxygenFlow:[String:Double]? = nil
    var boundaryMode:String? = nil
    var hungerPressure:[String:Int]? = nil
    var stockImported: Double? = nil
    var hazardKind: String? = nil
    var hazardCount: Int? = nil
    var fecalMass: Double? = nil
    var excretions: Int? = nil
    static let ledgerKeys: Set<String> = ["stockOpening","stockAdded","stockRemoved","detritusOpening","detritusAdded","detritusScavenged","detritusMineralized","detritusOverflow","gutOverflow","foodConsumed","foodExpired"]
    static func validateLedger(_ ledger:[String:Double], stockCurrent:Double,detritusCurrent:Double?, diagnosticGate:NOSixPoolGate?=nil) throws {
        guard Set(ledger.keys)==ledgerKeys,ledger.values.allSatisfy({$0.isFinite && $0>=0}),stockCurrent.isFinite,let waste=detritusCurrent,waste.isFinite,(0...2400).contains(waste) else { throw NOTransactionV1.Failure.invalidModel }
        let opening=ledger["stockOpening",default:0], added=ledger["stockAdded",default:0], removed=ledger["stockRemoved",default:0]
        let wasteOpening=ledger["detritusOpening",default:0], wasteAdded=ledger["detritusAdded",default:0]
        let wasteRemoved=ledger["detritusScavenged",default:0]+ledger["detritusMineralized",default:0]+ledger["detritusOverflow",default:0]
        let stockResidual=stockCurrent-(opening+added-removed)
        let detritusResidual=waste-(wasteOpening+wasteAdded-wasteRemoved)
        guard stockResidual.isFinite,detritusResidual.isFinite else { throw NOTransactionV1.Failure.invalidModel }
        if let gate=diagnosticGate {
            try gate.validate()
            guard abs(stockResidual-gate.stockResidual)<=max(1e-8,gate.tolerance*1e-4),
                  abs(detritusResidual-gate.detritusResidual)<=max(1e-8,gate.tolerance*1e-4) else { throw NOTransactionV1.Failure.invalidModel }
            if let checks=gate.poolChecks {
                for (key,residual,tolerance) in [("stock",stockResidual,max(0.001,added*1e-8)),("detritus",detritusResidual,max(0.001,wasteAdded*1e-8))] {
                    guard let row=checks[key],abs(row.residual-residual)<=max(1e-8,tolerance*1e-4),abs(row.tolerance-tolerance)<=max(1e-9,tolerance*1e-8) else { throw NOTransactionV1.Failure.invalidModel }
                }
            }
            if !gate.passed { return } // coherent failing snapshot is inspectable
        }
        guard abs(stockResidual)<=max(0.001,added*0.00000001),abs(detritusResidual)<=max(0.001,wasteAdded*0.00000001) else { throw NOTransactionV1.Failure.invalidModel }
    }
    static let materialKeys: Set<String> = ["digestOpening","digestIn","digestOut","gutOpening","gutIn","gutOut","mineralOpening","mineralIn","mineralOut","respired","gutExport","mineralExport","removedReserve","bodyInput","totalOpening","externalInput","externalOutput","digestCurrent","gutCurrent","mineralCurrent","totalCurrent","residual"]
    static func validateMaterial(_ ledger:[String:Double],stocks:Double,waste:Double,diagnosticGate:NOSixPoolGate?=nil) throws {
        guard Set(ledger.keys)==materialKeys,stocks.isFinite,waste.isFinite,stocks>=0,waste>=0,ledger.allSatisfy({ $0.value.isFinite && ($0.key=="residual" || $0.value>=0) }) else { throw NOTransactionV1.Failure.invalidModel }
        func v(_ key:String)->Double { ledger[key,default:0] }
        var poolMax=0.0
        var poolsPass=true
        for pool in ["digest","gut","mineral"] {
            let current=v(pool+"Current"), added=v(pool+"In")
            let residual=current-(v(pool+"Opening")+added-v(pool+"Out"))
            guard residual.isFinite else { throw NOTransactionV1.Failure.invalidModel }
            poolMax=max(poolMax,abs(residual))
            poolsPass=poolsPass && abs(residual)<=max(0.002,added*1e-8)
        }
        let total=stocks+waste+v("digestCurrent")+v("gutCurrent")+v("mineralCurrent")
        let residual=total-(v("totalOpening")+v("externalInput")-v("externalOutput"))
        let tolerance=max(0.005,v("externalInput")*0.00000001)
        guard total.isFinite,residual.isFinite,abs(v("totalCurrent")-total)<=tolerance,
              abs(v("residual")-residual)<=max(1e-8,tolerance*1e-4),
              v("gutCurrent")<=2500.001,v("mineralCurrent")<=100/0.014+0.001 else { throw NOTransactionV1.Failure.invalidModel }
        if let gate=diagnosticGate {
            try gate.validate()
            guard abs(gate.fiveResidual-residual)<=max(1e-8,gate.tolerance*1e-4),
                  abs(gate.poolMaxResidual-poolMax)<=max(1e-8,gate.poolTolerance*1e-4) else { throw NOTransactionV1.Failure.invalidModel }
            if let checks=gate.poolChecks {
                for key in ["digest","gut","mineral","five"] {
                    let delta=key=="five" ? residual : v(key+"Current")-(v(key+"Opening")+v(key+"In")-v(key+"Out"))
                    let limit=key=="five" ? tolerance : max(0.002,v(key+"In")*1e-8)
                    guard let row=checks[key],abs(row.residual-delta)<=max(1e-8,limit*1e-4),abs(row.tolerance-limit)<=max(1e-9,limit*1e-8) else { throw NOTransactionV1.Failure.invalidModel }
                }
            }
            if !gate.passed { return }
        }
        guard poolsPass,abs(residual)<=tolerance else { throw NOTransactionV1.Failure.invalidModel }
    }
    static let bodyShadowKeys:Set<String>=["opening","founders","births","growth","shrinkage","deaths","removals","immigration","emigration","predationTransfer","carcassTransfer","current","residual"]
    static func validateBodyShadow(_ v:[String:Double]) throws {
        guard Set(v.keys)==bodyShadowKeys,v.allSatisfy({$0.value.isFinite && ($0.key=="residual" || $0.value>=0)}) else { throw NOLifeFailure.invalid }
        let inputs=["opening","founders","births","growth","immigration"].reduce(0.0){$0+v[$1,default:0]}
        let outputs=["shrinkage","deaths","removals","emigration"].reduce(0.0){$0+v[$1,default:0]}
        let residual=v["current",default:0]-(inputs-outputs)
        guard residual.isFinite,abs(residual-v["residual",default:0])<=max(0.005,inputs*1e-8) else { throw NOLifeFailure.invalid }
        // A non-zero shadow residual is deliberately displayed, not rejected.
    }
    static let oxygenFlowKeys:Set<String>=["opening","gasExchange","aeration","photosynthesis","respiration","decomposition","weather","current","residual"]
    static func validateOxygenFlow(_ v:[String:Double]) throws {
        guard Set(v.keys)==oxygenFlowKeys,v.allSatisfy({$0.value.isFinite && ($0.key=="residual" || $0.value>=0)}),
              (0...100).contains(v["current",default:-1]),(0...100).contains(v["opening",default:-1]) else { throw NOLifeFailure.invalid }
        let incoming=["opening","gasExchange","aeration","photosynthesis"].reduce(0.0){$0+v[$1,default:0]}
        let outgoing=["respiration","decomposition","weather"].reduce(0.0){$0+v[$1,default:0]}
        let residual=v["current",default:0]-(incoming-outgoing)
        guard residual.isFinite,abs(residual-v["residual",default:0])<=max(0.000001,incoming*1e-8) else { throw NOLifeFailure.invalid }
    }
    static let sixPoolKeys:Set<String>=["opening","input","output","current","residual","digestFunding","parentTransfer","unfundedBirth","unclassifiedGrowth","unclassifiedShrinkage","deathExport","transferMismatch"]
    static func validateSixPool(_ v:[String:Double]) throws {
        guard Set(v.keys)==sixPoolKeys,v.values.allSatisfy({$0.isFinite}),
              ["opening","current","digestFunding","parentTransfer","unfundedBirth"].allSatisfy({v[$0,default:-1]>=0}) else { throw NOLifeFailure.invalid }
        let expected=v["current",default:0]-(v["opening",default:0]+v["input",default:0]-v["output",default:0])
        guard expected.isFinite,abs(expected-v["residual",default:0])<=max(0.005,abs(v["input",default:0])*1e-8) else { throw NOLifeFailure.invalid }
    }
    func validate() throws {
        if let sixPoolShadow { try Self.validateSixPool(sixPoolShadow) }
        if let sixPoolGate {
            try sixPoolGate.validate()
            try sixPoolGate.validateCompanionLedgers(shadow:sixPoolShadow,body:bodyShadow,material:materialLedger)
        }
        if let oxygenFlow { try Self.validateOxygenFlow(oxygenFlow) }
        if let bodyShadow { try Self.validateBodyShadow(bodyShadow) }
        guard boundaryMode.map({["open","semi_open","closed"].contains($0)}) ?? true,
              hungerPressure.map({ Set($0.keys)==Set(["hungry","consumers"]) && (0...100).contains($0["consumers",default:-1]) && ($0["hungry",default:-1]>=0 && $0["hungry",default:-1]<=$0["consumers",default:0]) }) ?? true,
              history.allSatisfy({ row in
                  (row.nutrients.map({(0...100).contains($0)}) ?? true) &&
                  (row.oxygen.map({(0...100).contains($0)}) ?? true) &&
                  ((row.hungry==nil)==(row.consumers==nil)) &&
                  (row.consumers.map({(0...100).contains($0)}) ?? true) &&
                  (row.hungry.map({$0>=0 && $0<=(row.consumers ?? 0)}) ?? true)
              }) else { throw NOLifeFailure.invalid }
        if let material=materialLedger {
            guard let waste=detritusCurrent else { throw NOTransactionV1.Failure.invalidModel }
            try Self.validateMaterial(material,stocks:stocks.values.reduce(0,+),waste:waste,diagnosticGate:sixPoolGate)
        }
        if let stages=parasiteStages {
            guard Set(stages.keys)==Set(["eggs","larvae","attached","cleaned","juvenile","mature"]),stages.values.allSatisfy({$0.isFinite && $0>=0}),stages["eggs",default:0]<=10,stages["larvae",default:0]<=10,let load=parasiteLoad,abs(stages["juvenile",default:0]+stages["mature",default:0]-load)<=0.001 else { throw NOTransactionV1.Failure.invalidModel }
        }
        if let ledger = resourceLedger {
            try Self.validateLedger(ledger,stockCurrent:stocks.values.reduce(0,+),detritusCurrent:detritusCurrent,diagnosticGate:sixPoolGate)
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

/// Read-only potential relationship page, independent of changing world snapshots.
nonisolated struct NOFoodWebPage: Decodable, Equatable, Sendable {
    static let biomes: Set<String> = ["legacy","pacific_reef","pacific_kelp","pacific_deep","atlantic_shelf","atlantic_reef","atlantic_deep","indian_reef","indian_seagrass","indian_deep","arctic_ice","arctic_shelf","arctic_deep","southern_ice","southern_shelf","southern_open"]
    static let kinds: Set<String> = ["predation","grazing","filter","mutualism","cleaning","competition","defense" ,"cooperation","scavenging","decomposition","parasitism","habitat"]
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
    struct EnvironmentTransition: Decodable, Equatable, Sendable {
        let kind:String
        let state:String
        let clock:Double
    }
    var environmentHistory:[EnvironmentTransition]? = nil
    var recoveryKind:String? = nil
    var recoveryUntil:Double? = nil
    var environmentPhases:[String:String]? = nil
    struct Vent: Decodable, Equatable, Sendable {
        let enabled:Bool
        let fuel:Double
        let used:Double
        let imported:Double
        let production:Double
        let reagents:[String:Double]?
        var valid:Bool {
            guard [fuel,used,imported,production].allSatisfy({$0.isFinite && $0>=0}),
                  fuel<=24,abs(used-4*production)<=max(0.00001,used*1e-10),
                  abs((enabled ? 24.0 : 0.0)+imported-used-fuel)<=max(0.00001,used*1e-10) else { return false }
            if !enabled { return fuel+used+imported+production==0 && (reagents?.isEmpty ?? true) }
            guard let r=reagents else { return true }
            let keys=["baselineProduction","carbonOpening","oxygenOpening","carbon","oxygen","carbonImported","oxygenImported","extent","sulfurProduct","waterProduct","organicEquivalent"]
            guard r.count==12,r["revision"]==1,keys.allSatisfy({r[$0].map{$0.isFinite && $0>=0} ?? false}),
                  r["carbonOpening"]==6,r["oxygenOpening"]==6,
                  let carbon=r["carbon"],let oxygen=r["oxygen"],carbon<=6,oxygen<=6,
                  let extent=r["extent"],let baseline=r["baselineProduction"],
                  let carbonImport=r["carbonImported"],let oxygenImport=r["oxygenImported"],
                  let sulfur=r["sulfurProduct"],let water=r["waterProduct"],let organic=r["organicEquivalent"] else { return false }
            let errors=[baseline+extent-production,6+carbonImport-extent-carbon,6+oxygenImport-extent-oxygen,sulfur-4*extent,water-3*extent,organic-extent]
            return errors.allSatisfy{ $0.isFinite && abs($0)<=max(0.00001,extent*1e-10) }
        }
    }
    struct BiogenicBed: Decodable, Equatable, Sendable {
        let revision:Int
        let cellCount:Int
        let reef:Double
        let sediment:Double
        let grassCover:Double
        let algaeCover:Double
        let carbonate:Double
        let suspended:Double
        let accreted:Double
        let dissolved:Double
        let deposited:Double
        let resuspended:Double
        var valid:Bool {
            guard revision==1,(0...48).contains(cellCount),(0...1).contains(grassCover),(0...1).contains(algaeCover),
                  [reef,sediment,carbonate,suspended,accreted,dissolved,deposited,resuspended].allSatisfy({$0.isFinite && $0>=0}) else { return false }
            return [carbonate+reef-24,suspended+sediment-24,accreted-dissolved-reef,deposited-resuspended-sediment].allSatisfy{ $0.isFinite && abs($0)<=0.00001 }
        }
    }
    var vent:Vent? = nil
    var biogenicBed:BiogenicBed? = nil
    func validate() throws {
        guard vent.map({$0.valid && (!$0.enabled || (!surfaceAccess && ["pacific_deep","atlantic_deep","indian_deep"].contains(biomeId)))}) ?? true,
              biogenicBed.map({$0.valid}) ?? true else { throw NOTransactionV1.Failure.invalidModel }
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
        guard (recoveryKind==nil)==(recoveryUntil==nil),
              recoveryKind.map({ $0.isEmpty || NOSceneSchema.id($0) }) ?? true,
              recoveryUntil.map({ $0.isFinite && $0>=0 && $0<=clock+600 && (recoveryKind != "" || $0==0) }) ?? true,
              environmentPhases.map({ $0.count<=3 && $0.keys.allSatisfy(NOSceneSchema.id) && $0.values.allSatisfy(NOSceneSchema.id) }) ?? true else { throw NOTransactionV1.Failure.invalidModel }
        if let history=environmentHistory {
            guard history.count<=24,history.allSatisfy({NOSceneSchema.id($0.kind) && NOSceneSchema.id($0.state) && $0.clock.isFinite && $0.clock>=0 && $0.clock<=clock}),
                  zip(history,history.dropFirst()).allSatisfy({$0.0.clock<=$0.1.clock}) else { throw NOTransactionV1.Failure.invalidModel }
        }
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


/// V3 pages are bound to one committed world snapshot. V1/V2 remain independent.
nonisolated struct NOCurrentFoodWebPage: Decodable, Sendable {
    struct Stamp: Equatable, Sendable {
        let worldId:String
        let worldEpoch:Int
        let snapshotId:Int64
        var valid:Bool { NOPopulationWorld(id:worldId,epoch:worldEpoch).valid && snapshotId>0 }
    }
    struct Edge: Decodable, Sendable {
        let source:String
        let target:String
        let kind:String
        let coResident:Bool
        let policyCandidate:Bool
        let observedContacts:Int
    }
    let available:Bool
    let schemaVersion:Int
    let revision:Int
    let graphRevision:Int
    let sourceBlob:String
    let worldId:String
    let worldEpoch:Int
    let snapshotId:Int64
    let policy:String
    let biomeId:String
    let speciesIds:[String]
    let total:Int
    let offset:Int
    let items:[Edge]
    let model:String
    var includeInteractions:Bool? = nil
    var currentGraphBlob:String? = nil
    var stamp:Stamp { .init(worldId:worldId,worldEpoch:worldEpoch,snapshotId:snapshotId) }
    func validate(offset requested:Int,limit:Int,expected:Stamp?,expectedInteractions:Bool=false,expectedGraphBlob:String?=nil) throws {
        guard available,schemaVersion==1,revision==3,graphRevision==1,stamp.valid,(includeInteractions ?? false)==expectedInteractions,
              currentGraphBlob.map({expectedInteractions && $0.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil}) ?? true,
              expectedGraphBlob.map({$0==currentGraphBlob}) ?? true,
              expected.map({$0==stamp}) ?? true,
              sourceBlob.range(of:"^[0-9a-f]{40}$",options:.regularExpression) != nil,
              ["strict","free","fantasy"].contains(policy),NOFoodWebPage.biomes.contains(biomeId),
              model=="snapshot_policy_candidates",
              speciesIds.count<=100,Set(speciesIds).count==speciesIds.count,speciesIds.allSatisfy(NOFoodWebPage.identifier),
              (0...10000).contains(total),offset==requested,(0...10000).contains(offset),(1...20).contains(limit),
              items.count==min(limit,max(0,total-offset)),
              Set(items.map{$0.source+"|"+$0.target+"|"+$0.kind}).count==items.count,
              items.allSatisfy({ e in
                  NOFoodWebPage.identifier(e.source) && NOFoodWebPage.identifier(e.target) && e.source != e.target &&
                  (["predation","filter","grazing"].contains(e.kind) || (expectedInteractions && ["mutualism","cleaning","competition"].contains(e.kind))) && (0...512).contains(e.observedContacts) &&
                  e.coResident==(speciesIds.contains(e.source) && speciesIds.contains(e.target)) &&
                  (!e.policyCandidate || e.coResident) && (e.coResident || e.observedContacts>0)
              }) else { throw NOLifeFailure.invalid }
    }
}


nonisolated struct NOSixPoolGate: Decodable, Equatable, Sendable {
    let opening:Double
    let input:Double
    let output:Double
    let current:Double
    let residual:Double
    let tolerance:Double
    let poolTolerance:Double
    let poolMaxResidual:Double
    let stockResidual:Double
    let detritusResidual:Double
    let fiveResidual:Double
    let bodyResidual:Double
    let transferMismatch:Double
    let unclassifiedGrowth:Double
    let unclassifiedShrinkage:Double
    var unclassifiedDeath:Double? = nil
    var explicitDeathExport:Double? = nil
    var bodyTolerance:Double? = nil
    var poolChecks:[String:PoolCheck]? = nil
    struct PoolCheck:Decodable,Equatable,Sendable {
        let residual:Double
        let tolerance:Double
    }
    let passed:Bool
    let mode:String
    // These independently emitted ledgers describe the same snapshot. A coherent
    // failure stays visible, but a contradictory diagnostic must not be accepted.
    func validateCompanionLedgers(shadow:[String:Double]?,body:[String:Double]?,material:[String:Double]?) throws {
        func match(_ lhs:Double,_ rhs:Double) throws {
            guard lhs.isFinite,rhs.isFinite,
                  abs(lhs-rhs)<=max(1e-8,max(abs(lhs),abs(rhs))*1e-12) else { throw NOLifeFailure.invalid }
        }
        if let shadow {
            try NOEcologicalBalance.validateSixPool(shadow)
            func v(_ key:String)->Double { shadow[key,default:.nan] }
            try match(opening,v("opening"))
            try match(current,v("current"))
            try match(unclassifiedGrowth,v("unclassifiedGrowth"))
            try match(unclassifiedShrinkage,v("unclassifiedShrinkage"))
            try match(transferMismatch,v("transferMismatch"))
            try match(input,v("input")-v("unclassifiedGrowth"))
            if let unclassifiedDeath,let explicitDeathExport {
                try match(v("deathExport"),unclassifiedDeath+explicitDeathExport)
                try match(output,v("output")-v("unclassifiedShrinkage")-unclassifiedDeath)
            }
        }
        if let body {
            try NOEcologicalBalance.validateBodyShadow(body)
            try match(bodyResidual,body["residual",default:.nan])
            if let bodyTolerance {
                let incoming=["founders","births","growth","immigration"].reduce(0.0){$0+body[$1,default:0]}
                let outgoing=["shrinkage","deaths","removals","emigration"].reduce(0.0){$0+body[$1,default:0]}
                let expected=max(0.002,max(incoming,outgoing)*1e-8)
                let openingMass=body["opening",default:0]+incoming
                let calculated=body["current",default:0]-(openingMass-outgoing)
                let rounding=max(1e-8,max(abs(openingMass),abs(outgoing))*1e-12)
                guard calculated.isFinite,
                      abs(bodyResidual-calculated)<=rounding,
                      abs(bodyTolerance-expected)<=max(1e-9,expected*1e-8) else { throw NOLifeFailure.invalid }
            }
            if let material {
                try match(opening,body["opening",default:.nan]+material["totalOpening",default:.nan])
                try match(current,body["current",default:.nan]+material["totalCurrent",default:.nan])
            }
        }
    }
    func validate() throws {
        let errors=[residual,stockResidual,detritusResidual,fiveResidual,bodyResidual,transferMismatch,unclassifiedGrowth,unclassifiedShrinkage,unclassifiedDeath ?? 0]
        let values=errors+[opening,input,output,current,tolerance,poolTolerance,poolMaxResidual,explicitDeathExport ?? 0]
        guard values.allSatisfy({$0.isFinite}),opening>=0,current>=0,poolMaxResidual>=0,(explicitDeathExport ?? 0)>=0,mode=="parallel_calibration",
              abs(tolerance-max(0.005,max(abs(input),abs(output))*1e-8))<=max(1e-9,tolerance*1e-8),
              poolTolerance>=0.002,
              abs(residual-(current-(opening+input-output)))<=max(1e-8,tolerance*1e-4) else { throw NOLifeFailure.invalid }
        if let checks=poolChecks {
            guard Set(checks.keys)==Set(["stock","detritus","digest","gut","mineral","five"]),
                  checks.values.allSatisfy({$0.residual.isFinite && $0.tolerance.isFinite && $0.tolerance>0}),
                  abs((checks["stock"]?.residual ?? .infinity)-stockResidual)<=max(1e-8,tolerance*1e-4),
                  abs((checks["detritus"]?.residual ?? .infinity)-detritusResidual)<=max(1e-8,tolerance*1e-4),
                  abs((checks["five"]?.residual ?? .infinity)-fiveResidual)<=max(1e-8,tolerance*1e-4),
                  abs((["digest","gut","mineral"].compactMap({checks[$0].map{abs($0.residual)}}).max() ?? 0) - poolMaxResidual)<=max(1e-8,poolTolerance*1e-4) else { throw NOLifeFailure.invalid }
        }
        if let bodyTolerance {
            guard bodyTolerance.isFinite,bodyTolerance>=0.002 else { throw NOLifeFailure.invalid }
        }
        let structuralErrors=[bodyResidual,transferMismatch,unclassifiedGrowth,unclassifiedShrinkage,unclassifiedDeath ?? 0]
        let bodyPass=bodyTolerance.map { limit in structuralErrors.allSatisfy { abs($0)<=limit } } ?? true
        let poolsPass=poolChecks?.values.allSatisfy({abs($0.residual)<=$0.tolerance}) ?? true
        let expected=bodyPass && poolsPass && poolMaxResidual<=poolTolerance && input >= -tolerance && output >= -tolerance && errors.allSatisfy({abs($0)<=tolerance})
        guard expected==passed else { throw NOLifeFailure.invalid }
    }
}
