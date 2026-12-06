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
    let world: NOPopulationWorld?
    init(id: Int64?, savedAt: Double?, recovered: Bool?,worldId:String?=nil,worldEpoch:Int?=nil) throws {
        guard let id, id > 0, let savedAt, savedAt.isFinite, savedAt > 0, savedAt < 253402300800,
              let recovered else { throw NOLifeFailure.invalid }
        guard (worldId == nil) == (worldEpoch == nil) else { throw NOLifeFailure.invalid }
        if let worldId,let worldEpoch {
            let context=NOPopulationWorld(id:worldId,epoch:worldEpoch)
            guard context.valid else { throw NOLifeFailure.invalid }
            self.world=context
        } else { self.world=nil }
        self.id = id; self.savedAt = savedAt; self.recovered = recovered
    }
}
/// Read-only renderer snapshot. Neither scale nor growth is a real animal measurement.
nonisolated struct NOCreatureVisual: Codable, Equatable, Sendable {
    struct Appearance: Codable, Equatable, Sendable {
        let pattern: String
        let accent: String
        let finColor: String
        func validate() throws {
            guard ["none","stripes","spots"].contains(pattern),
                  NOSceneSchema.color(accent),NOSceneSchema.color(finColor) else { throw NOLifeFailure.invalid }
        }
    }
    static let shapes: Set<String> = ["anemone","angelfish","angler","brittle","clam","clownfish","coelacanth","coral","crab","crabeater","cucumber","dolphin","dugong","eel","fish","flatfish","hermit","humpback","jelly","krill","lobster","manta","narwhal","octopus","orca","otter","penguin","phyto","pilot","seahorse","seal","seaweed","shark","shrimp","snail","sperm","squid","starfish","tube_worm","turtle","urchin","walrus","whale","whale_shark","zoo"]
    let revision: Int
    let shape: String
    let color: String
    let scale: Double
    let growth: Double
    var appearance: Appearance? = nil
    func validate() throws {
        guard revision == 2,Self.shapes.contains(shape),NOSceneSchema.color(color),
              scale.isFinite,(0.1...2.0).contains(scale),growth.isFinite,(0.15...1.5).contains(growth) else { throw NOLifeFailure.invalid }
        try appearance?.validate()
    }
}
nonisolated struct NOSharedPoseCatalog: Decodable, Sendable {
    struct Stroke: Decodable, Sendable {
        let layer: String
        let width: Double
        let points: [[Double]]
    }
    let version: Int
    let frames: Int
    let shapes: [String:[[Stroke]]]
    func validate() throws {
        guard version == 2,frames == 12,Set(shapes.keys) == NOCreatureVisual.shapes else { throw NOLifeFailure.invalid }
        for frames in shapes.values {
            guard frames.count == 12 else { throw NOLifeFailure.invalid }
            for strokes in frames {
                guard (1...256).contains(strokes.count) else { throw NOLifeFailure.invalid }
                for s in strokes {
                    guard ["body","stripe","fin","stripes","spots"].contains(s.layer),
                          s.width.isFinite,(0.1...10).contains(s.width),(2...256).contains(s.points.count),
                          s.points.allSatisfy({ $0.count == 2 && $0.allSatisfy { $0.isFinite && abs($0) < 104 } }) else { throw NOLifeFailure.invalid }
                }
            }
        }
    }
}
nonisolated struct NOSpeciesVisualCatalog: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
        let shape: String
        let color: String
        let scale: Double
        var visual: NOCreatureVisual { .init(revision:2,shape:shape,color:color,scale:scale,growth:1) }
    }
    let version: Int
    let species: [String:Entry]
    func validate() throws {
        guard version == 2,(1...512).contains(species.count) else { throw NOLifeFailure.invalid }
        for (id,entry) in species {
            guard NOSceneSchema.id(id) else { throw NOLifeFailure.invalid }
            try entry.visual.validate()
        }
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
    var visual: NOCreatureVisual? = nil
    func validate() throws {
        guard NOLifeValidation.validID(uuid), [species,sex,stage].allSatisfy(NOLifeValidation.validText),
              displayName.map({NOSceneSchema.validName($0)}) ?? true,
              NOLifeValidation.time(age), NOLifeValidation.score(health), (0...4096).contains(generation) else { throw NOLifeFailure.invalid }
        try visual?.validate()
    }
}
nonisolated struct NOCreaturePage: Decodable, Sendable {
    let available: Bool
    let snapshotId: Int64?
    let savedAt: Double?
    let recovered: Bool?
    var worldId:String? = nil
    var worldEpoch:Int? = nil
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
        let incoming = try NOLifeStamp(id: page.snapshotId, savedAt: page.savedAt, recovered: page.recovered,worldId:page.worldId,worldEpoch:page.worldEpoch)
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
/// Optional context attached to the very same committed individual snapshot.
nonisolated struct NOLifeRelationshipScope: Decodable, Sendable {
    let schemaVersion: Int
    let revision: Int
    let sourceBlob: String
    let biomeId: String
    let speciesIds: [String]

    func validate(species: String) throws {
        guard schemaVersion == 1, revision > 0,
              sourceBlob.range(of:"^[0-9a-f]{40}$",options:.regularExpression) != nil,
              NOFoodWebPage.biomes.contains(biomeId),
              (1...100).contains(speciesIds.count),
              Set(speciesIds).count == speciesIds.count,
              speciesIds.allSatisfy(NOSceneSchema.id),
              speciesIds.contains(species) else { throw NOLifeFailure.invalid }
    }
    func compatibleMembers(graph: NOLifeRelationshipGraph, species: String) -> Set<String>? {
        guard (try? validate(species:species)) != nil,
              revision == graph.revision, sourceBlob == NOLifeRelationshipGraph.sourceBlob,
              Set(speciesIds).isSubset(of:Set(graph.diet.keys)) else { return nil }
        return Set(speciesIds)
    }
}

nonisolated struct NOCompanionPage:Decodable,Sendable {
    struct Entry:Decodable,Sendable {
        let uuid:String
        let species:String
        let name:String
        let state:String
        var valid:Bool {
            NOLifeValidation.validID(uuid) && NOSceneSchema.id(species) && NOPopulationCommand.validCompanionName(name) && ["living","deceased","migrated","removed","unknown"].contains(state)
        }
    }
    let available:Bool
    let snapshotId:Int64?
    let savedAt:Double?
    let recovered:Bool?
    let worldId:String?
    let worldEpoch:Int?
    let total:Int?
    let offset:Int?
    let items:[Entry]?
    func validate(offset expected:Int, limit:Int = 10) throws -> NOLifeStamp? {
        guard available else { return nil }
        guard (1...20).contains(limit),let total,(0...100).contains(total),offset==expected,let items,items.count==min(limit,max(0,total-expected)),items.allSatisfy({$0.valid}),Set(items.map(\.uuid)).count==items.count else { throw NOLifeFailure.invalid }
        return try NOLifeStamp(id:snapshotId,savedAt:savedAt,recovered:recovered,worldId:worldId,worldEpoch:worldEpoch)
    }
}
nonisolated struct NOHealthHistory: Decodable, Sendable {
    let damage:[String:Double]
    let burden:[String:Double]
    let recovery:Double
    let last:String
    static let causes:Set<String>=["heat","cold","salinity","hypoxia","water_quality","starvation","disease","predation","combat","air_deprivation","stress","acclimation","acidification","age"]
    func validate() throws {
        guard recovery.isFinite,(0...1e9).contains(recovery),last.isEmpty || Self.causes.contains(last),
              damage.allSatisfy({Self.causes.contains($0.key) && $0.value.isFinite && (0...1e9).contains($0.value)}),
              burden.allSatisfy({Self.causes.contains($0.key) && $0.value.isFinite && (0...100).contains($0.value)}) else { throw NOLifeFailure.invalid }
    }
    var primaryRisk:String? { burden.filter{$0.value>0.05}.sorted{ $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.first?.key }
}
nonisolated struct NOLifeSummary: Decodable, Sendable {
    let stage:String
    let ageScale:Int
    let reproductionScale:Double
    let remainingLow:Double
    let remainingHigh:Double
    let referenceKind:String
    let dietStage:String
    var ageEvidence:String? = nil
    var dietEvidence:String? = nil
    var temperatureEvidence:String? = nil
    var stageFoodStocks:[String]? = nil
    var stageHuntAllowed:Bool? = nil
    var milkDependent:Bool? = nil
    var nursingFraction:Double? = nil
    var reproductionStrategy:String? = nil
    var reproductionEvidence:String? = nil
    func validate() throws {
        guard ["juvenile","subadult","adult","elder"].contains(stage),(1...365).contains(ageScale),
              reproductionScale==Double(min(30,ageScale)),remainingLow.isFinite,remainingHigh.isFinite,
              remainingLow>=0,remainingLow<=remainingHigh,remainingHigh<=1e15,
              ["representative","species_model"].contains(referenceKind),["juvenile_mixed","standard"].contains(dietStage),
              ageEvidence.map({["source_context","game_approximation"].contains($0)}) ?? true,
              dietEvidence.map({["stage_proxy","adult_proxy","standard"].contains($0)}) ?? true,
              temperatureEvidence.map({$0=="game_approximation"}) ?? true,
              reproductionStrategy.map({["egg","live","bud","male_brood","aplacental_live_birth","aplacental_histotrophy","egg_ice_seasonal"].contains($0)}) ?? true,
              reproductionEvidence.map({["source_context","game_approximation"].contains($0)}) ?? true,
              (milkDependent != true || (["juvenile","subadult"].contains(stage) && stageHuntAllowed == false && stageFoodStocks == [])),
              nursingFraction.map({ $0.isFinite && (0...1).contains($0) && milkDependent == ($0 == 1) && ($0 == 0 || ["juvenile","subadult"].contains(stage)) }) ?? true,
              stageFoodStocks.map({ $0.count<=6 && Set($0).count==$0.count && $0.allSatisfy { ["phyto","zoo","krill","seaweed","forage","benthos"].contains($0) } }) ?? true else { throw NOLifeFailure.invalid }
    }
}
nonisolated struct NOObserveArchive: Decodable, Sendable {
    struct Current: Decodable, Sendable {
        let ageSeconds:Double
        let healthIndex:Double
        let stage:String
        let growthFactor:Double?
    }
    struct Event: Decodable, Sendable {
        let kind:String
        let sequence:Int64
        let lifeTime:Double
        var recordedAt:Double? = nil
        var occurredAt:Double? = nil
    }
    struct GrowthHistory: Decodable, Sendable {
        struct Sample: Decodable, Sendable {
            let snapshotId:Int64
            let savedAt:Double
            let lifeClock:Double
            let ageSeconds:Double
            let stage:String
            let healthIndex:Double
            let growthFactor:Double?
        }
        let scope:String
        let complete:Bool
        let samples:[Sample]
        func validate(clock:Double, longitudinal:Bool = false) throws {
            guard scope==(longitudinal ? "retained_committed_growth" : "retained_snapshot_samples"),!complete,samples.count<=(longitudinal ? 12 : 3) else { throw NOLifeFailure.invalid }
            for (index,sample) in samples.enumerated() {
                guard sample.snapshotId>0,sample.snapshotId<9_007_199_254_740_992,
                      sample.savedAt.isFinite,(0...253_402_300_799).contains(sample.savedAt),
                      sample.lifeClock.isFinite,(0...clock).contains(sample.lifeClock),
                      sample.ageSeconds.isFinite,(0...1e15).contains(sample.ageSeconds),
                      ["juvenile","subadult","adult","elder"].contains(sample.stage),
                      NOLifeValidation.score(sample.healthIndex),
                      sample.growthFactor.map({$0.isFinite && (0...10).contains($0)}) ?? true else { throw NOLifeFailure.invalid }
                if index>0 {
                    let previous=samples[index-1]
                    guard sample.snapshotId>previous.snapshotId,sample.lifeClock>=previous.lifeClock,
                          sample.ageSeconds>=previous.ageSeconds else { throw NOLifeFailure.invalid }
                }
            }
        }
    }
    struct Learning: Decodable, Sendable {
        struct Item: Decodable, Sendable {
            let kind:String
            let retainedCount:Int
        }
        let scope:String
        let complete:Bool
        let items:[Item]
        static let kinds:Set<String>=Set(["visit","food","danger","team","observed"]+["fish","mammal","shark"].flatMap { prey in ["attack","drive","intercept"].map { "orca_"+prey+"_"+$0 } })
        func validate() throws {
            guard scope=="retained_world_local_memory",!complete,items.count<=8,
                  Set(items.map(\.kind)).count==items.count,
                  items.allSatisfy({Self.kinds.contains($0.kind) && (1...2040).contains($0.retainedCount)}) else { throw NOLifeFailure.invalid }
            guard items.reduce(0,{$0+$1.retainedCount})<=2040 else { throw NOLifeFailure.invalid }
        }
    }
    struct MigrationHistory:Decodable,Sendable {
        struct Item:Decodable,Sendable {
            let snapshotId:Int64
            let direction:String
            let recordedAt:Double
            let lifeTime:Double?
            let reason:String
        }
        let scope:String
        let complete:Bool
        let items:[Item]
        func validate(clock:Double,shared:Bool=false) throws {
            let expectedScope = shared ? "disposable_shared_ownership_transfers" : "committed_local_ownership_transfers"
            let reasons = shared ? ["shared_offline"] : ["manual","seasonal"]
            guard scope==expectedScope,!complete,items.count<=12,(!shared || !items.isEmpty),
                  items.allSatisfy({$0.snapshotId>0 && $0.snapshotId<9_007_199_254_740_992 &&
                      ["arrival","departure"].contains($0.direction) && reasons.contains($0.reason) &&
                      $0.recordedAt.isFinite && (0...253_402_300_799).contains($0.recordedAt) &&
                      ($0.lifeTime.map({$0.isFinite && (0...clock).contains($0)}) ?? true)}) else { throw NOLifeFailure.invalid }
            for (newer,older) in zip(items,items.dropFirst()) {
                guard newer.snapshotId>older.snapshotId else { throw NOLifeFailure.invalid }
            }
        }
    }
    struct BehaviorEvidence:Decodable,Sendable {
        let scope:String
        let action:String
        let causal:Bool
        let energy:Double
        let stress:Double
        let satiety:Double
        func validate() throws {
            guard scope=="committed_action_context",!causal,
                  ["cruise","anchored","escape","pursuit","surface","retreat","feed","courtship","territory","challenge","follow","guard","scavenge","rest","combat_retreat","combat_rest","defend","intervene","nursery"].contains(action),
                  [energy,stress,satiety].allSatisfy(NOLifeValidation.score) else { throw NOLifeFailure.invalid }
        }
    }
    struct DecisionEvidence:Decodable,Sendable {
        let scope:String
        let action:String
        let reason:String
        let tick:Int64
        static let reasons:[String:Set<String>]=["anchored":["anchored"],"nearby_threat":["escape"],"eligible_prey":["pursuit"],"surface_route":["surface"],"air_due":["surface"],"territory_retreat":["retreat"],"compatible_food":["feed"],"active_pair":["courtship"],"territory_goal":["territory","challenge"],"parental_guard":["guard"],"combat_goal":["combat_retreat","combat_rest","defend","intervene"],"nursery_goal":["nursery"],"baseline_cruise":["cruise"],"nursing_follow":["follow"],"parent_follow":["follow"],"child_guidance":["follow"],"local_ecology_goal":["territory","challenge","retreat","scavenge","guard","follow"],"seasonal_steering":["cruise"],"ice_rest":["cruise"],"environment_refuge":["cruise"],"cognitive_goal":["cruise"],"local_micro_route":["cruise"]]
        func validate(action expected:String?) throws {
            guard scope=="selected_steering_branch",action==expected,tick>=0,tick<9_007_199_254_740_992,
                  Self.reasons[reason]?.contains(action)==true else { throw NOLifeFailure.invalid }
        }
    }
    struct MigrationRoute:Decodable,Sendable {
        struct Item:Decodable,Sendable {
            let ordinal:Int64
            let sourceBiome:String
            let targetBiome:String
            let recordedAt:Double
            let reason:String
        }
        let scope:String
        let complete:Bool
        let items:[Item]
        func validate() throws {
            guard scope=="retained_committed_route",!complete,(1...24).contains(items.count),
                  items.allSatisfy({$0.ordinal>0 && $0.ordinal<9_007_199_254_740_992 && NOFoodWebPage.biomes.contains($0.sourceBiome) && NOFoodWebPage.biomes.contains($0.targetBiome) && $0.sourceBiome != $0.targetBiome && $0.recordedAt.isFinite && (0...253_402_300_799).contains($0.recordedAt) && ["manual","seasonal"].contains($0.reason)}) else { throw NOLifeFailure.invalid }
            for (prior,next) in zip(items,items.dropFirst()) {
                guard next.ordinal==prior.ordinal+1,prior.targetBiome==next.sourceBiome else { throw NOLifeFailure.invalid }
            }
        }
    }
    let decisionEvidence:DecisionEvidence?
    let migrationRoute:MigrationRoute?
    let behaviorEvidence:BehaviorEvidence?
    let migrationHistory:MigrationHistory?
    let sharedMigrationHistory:MigrationHistory?
    let growthHistory:GrowthHistory?
    let longGrowthHistory:GrowthHistory?
    let learning:Learning?
    let version:Int
    let scope:String
    let lifeClock:Double
    let state:String
    let bornAt:Double?
    let deathAt:Double?
    let removedAt:Double?
    let ageAtDeath:Double?
    let arrivedFromWorld:Bool
    let departedToWorld:Bool
    let current:Current?
    let events:[Event]
    let retainedTotal:Int
    let historyComplete:Bool

    static let kinds:Set<String>=["creature.life.birth","creature.life.arrival","creature.life.milestone","creature.life.courtship","creature.life.brood","creature.life.mutation","creature.life.rest","creature.life.sex_change","creature.life.egg_handoff"]
    func validate() throws {
        guard version==1, scope=="retained_committed_simulation", !historyComplete,
              lifeClock.isFinite, (0...1e15).contains(lifeClock),
              ["living","deceased","migrated","removed","unknown"].contains(state),
              events.count<=12, (events.count...4096).contains(retainedTotal),
              [bornAt,deathAt,removedAt].compactMap({$0}).allSatisfy({$0.isFinite && (0...lifeClock).contains($0)}),
              ageAtDeath.map({$0.isFinite && (0...1e15).contains($0)}) ?? true,
              (state=="deceased") == (deathAt != nil),
              (state=="migrated" || state=="removed") == (removedAt != nil),
              (state=="migrated") == (removedAt != nil && departedToWorld),
              !(deathAt != nil && removedAt != nil),
              events.allSatisfy({Self.kinds.contains($0.kind) && $0.sequence>0 && $0.lifeTime.isFinite && (0...lifeClock).contains($0.lifeTime)}) else { throw NOLifeFailure.invalid }
        try growthHistory?.validate(clock:lifeClock)
        try longGrowthHistory?.validate(clock:min(lifeClock,deathAt ?? lifeClock,removedAt ?? lifeClock),longitudinal:true)
        try learning?.validate()
        try migrationHistory?.validate(clock:lifeClock)
        try sharedMigrationHistory?.validate(clock:lifeClock,shared:true)
        try behaviorEvidence?.validate()
        try decisionEvidence?.validate(action:behaviorEvidence?.action)
        try migrationRoute?.validate()
        if behaviorEvidence != nil && state != "living" { throw NOLifeFailure.invalid }
        if let current {
            guard state=="living",current.ageSeconds.isFinite,(0...1e15).contains(current.ageSeconds),
                  NOLifeValidation.score(current.healthIndex),["juvenile","subadult","adult","elder"].contains(current.stage),
                  current.growthFactor.map({$0.isFinite && (0...10).contains($0)}) ?? true else { throw NOLifeFailure.invalid }
        }
    }
}

nonisolated struct NOObserveHistoryPage: Decodable, Sendable {
    struct RecordedCalendar:Decodable,Sendable {
        let timezone:String
        let basis:String
        let asOf:Double
        let known:Int
        let unknown:Int
        let counts:[String:Int]
        func validate(total:Int,savedAt:Double,expectedTimezone:String="UTC",expectedBasis:String="first_retained_commit") throws {
            guard timezone==expectedTimezone,TimeZone(identifier:timezone) != nil,basis==expectedBasis,asOf==savedAt,asOf.isFinite,(0...253_402_300_799).contains(asOf),
                  (0...total).contains(known),unknown==total-known,Set(counts.keys)==Set(["day","week","month"]),
                  let day=counts["day"],let week=counts["week"],let month=counts["month"],
                  0<=day,day<=week,day<=month,week<=known,month<=known else { throw NOLifeFailure.invalid }
        }
    }
    let recordedCalendar:RecordedCalendar?
    let occurrenceCalendar:RecordedCalendar?
    let available:Bool
    let version:Int
    let error:String?
    let scope:String?
    let uuid:String?
    let kind:String?
    let snapshotId:Int64?
    let savedAt:Double?
    let recovered:Bool?
    let worldId:String?
    let worldEpoch:Int?
    let offset:Int?
    let limit:Int?
    let total:Int?
    let nextOffset:Int?
    let events:[NOObserveArchive.Event]?
    let lifeClock:Double?
    let simulationWindows:[String:Int]?
    let historyComplete:Bool?

    func validate(uuid expectedID:String, world:NOPopulationWorld?, kind expectedKind:String,
                  snapshot:Int64?, offset requested:Int, limit pageSize:Int,timezone:String="UTC") throws -> NOLifeStamp {
        guard available else {
            if error=="snapshot_changed" || error=="world_changed" { throw NOLifeFailure.snapshotChanged }
            throw NOLifeFailure.invalid
        }
        let stamp=try NOLifeStamp(id:snapshotId,savedAt:savedAt,recovered:recovered,worldId:worldId,worldEpoch:worldEpoch)
        guard version==1,scope=="retained_committed_simulation",historyComplete==false,!stamp.recovered,
              stamp.world==world,snapshot.map({$0==stamp.id}) ?? (requested==0),
              uuid==expectedID,kind==expectedKind,expectedKind=="all" || NOObserveArchive.kinds.contains(expectedKind),
              offset==requested,limit==pageSize,(1...12).contains(pageSize),
              let total,(0...4096).contains(total),(0...total).contains(requested),
              let events,events.count==min(pageSize,total-requested),
              nextOffset==(requested+events.count<total ? requested+events.count:nil),
              let lifeClock,lifeClock.isFinite,(0...1e15).contains(lifeClock),
              let windows=simulationWindows,Set(windows.keys)==Set(["1","7","30"]),
              let day=windows["1"],let week=windows["7"],let month=windows["30"],
              0<=day,day<=week,week<=month,month<=total,
              events.allSatisfy({NOObserveArchive.kinds.contains($0.kind) && (expectedKind=="all" || $0.kind==expectedKind) && $0.sequence>0 && $0.lifeTime.isFinite && (0...lifeClock).contains($0.lifeTime)})
        else { throw NOLifeFailure.invalid }
        try recordedCalendar?.validate(total:total,savedAt:stamp.savedAt,expectedTimezone:timezone)
        try occurrenceCalendar?.validate(total:total,savedAt:stamp.savedAt,expectedTimezone:timezone,expectedBasis:"runtime_event_creation")
        guard events.allSatisfy({ event in
            guard let at=event.recordedAt else { return true }
            return recordedCalendar != nil && at.isFinite && (0...stamp.savedAt).contains(at)
        }), events.filter({$0.recordedAt != nil}).count <= (recordedCalendar?.known ?? 0) else { throw NOLifeFailure.invalid }
        guard events.allSatisfy({ event in
            guard let at=event.occurredAt else { return true }
            return occurrenceCalendar != nil && at.isFinite && (0...stamp.savedAt).contains(at) && (event.recordedAt.map{at<=$0} ?? true)
        }),events.filter({$0.occurredAt != nil}).count <= (occurrenceCalendar?.known ?? 0) else { throw NOLifeFailure.invalid }
        return stamp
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
    var visual: NOCreatureVisual? = nil
    var relationshipScope: NOLifeRelationshipScope? = nil
    var thermalAcclimation: Double? = nil
    var lifeSummary:NOLifeSummary? = nil
    var healthHistory:NOHealthHistory? = nil
    var companionName:String? = nil
    var favorite:Bool? = nil
    var companionSeconds:Double? = nil
    var environmentRisk:Bool? = nil
    var observeV1:NOObserveArchive? = nil
    enum CodingKeys: String, CodingKey {
        case uuid, spec, sex, stage, health, generation, protected, energy, stress, satiety
        case parents, genome, personality, brooding, resting, action, pos, visual, relationshipScope
        case ageSeconds = "age_seconds"
        case partnerUUID = "partner_uuid"
        case thermalAcclimation = "thermal_acclimation"
        case lifeSummary,favorite,observeV1
        case healthHistory = "health_history",companionName = "companion_name",companionSeconds = "companion_seconds",environmentRisk = "environment_risk"
    }
    func validate(id: String) throws {
        try NOCreatureSummary(uuid: uuid, species: spec.id, sex: sex, age: ageSeconds, stage: stage,
                              health: health, generation: generation, protected: protected,displayName:spec.displayName,visual:visual).validate()
        guard uuid == id, NOLifeValidation.validText(spec.shape), spec.food.count <= 20,
              spec.food.allSatisfy(NOLifeValidation.validText), NOLifeValidation.validText(action),
              [energy,stress,satiety].allSatisfy(NOLifeValidation.score),
              [personality.aggression,personality.territoriality,personality.sociability,personality.parentalCare].allSatisfy({ (0...1).contains($0) }),
              NOLifeValidation.ids(parents,max:2,excluding:uuid),
              partnerUUID.isEmpty || (NOLifeValidation.validID(partnerUUID) && partnerUUID != uuid),
              pos.coordinates.count == 2, pos.coordinates.allSatisfy(\.isFinite) else { throw NOLifeFailure.invalid }
        try genome.validate()
        guard thermalAcclimation.map({$0.isFinite && (-1.5...1.5).contains($0)}) ?? true else { throw NOLifeFailure.invalid }
        try relationshipScope?.validate(species:spec.id)
        try lifeSummary?.validate();try healthHistory?.validate()
        try observeV1?.validate()
        if let observeV1 { guard observeV1.state=="living" else { throw NOLifeFailure.invalid } }
        guard companionName.map(NOPopulationCommand.validCompanionName) ?? true,companionSeconds.map({$0.isFinite && (0...1e15).contains($0)}) ?? true else { throw NOLifeFailure.invalid }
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
    var removedAt:Double? = nil
    var migrationTo:String? = nil
    var migrationFrom:String? = nil
    var ageAtDeath:Double? = nil
    var ageAtRemoval:Double? = nil
    var companionName:String? = nil
    var favorite:Bool? = nil
    var companionSeconds:Double? = nil
    let sex: String
    let genome: NOLifeGenome
    var observeV1:NOObserveArchive? = nil
    enum CodingKeys: String, CodingKey {
        case uuid, parents, children, generation, sex, genome, observeV1
        case speciesID = "species_id", bornAt = "born_at", deathAt = "death_at", deathCause = "death_cause"
        case removedAt = "removed_at",migrationTo = "migration_to",migrationFrom = "migration_from"
        case ageAtDeath = "age_at_death",ageAtRemoval = "age_at_removal",companionName = "companion_name",favorite,companionSeconds = "companion_seconds"
    }
    func validate(id: String) throws {
        guard uuid == id, NOLifeValidation.validID(uuid), [speciesID,sex].allSatisfy(NOLifeValidation.validText),
              (0...4096).contains(generation), NOLifeValidation.ids(parents,max:2,excluding:uuid),
              NOLifeValidation.ids(children,max:4096,excluding:uuid),
              Set(parents.map { $0.lowercased() }).isDisjoint(with: children.map { $0.lowercased() }),
              bornAt.map(NOLifeValidation.time) ?? true, deathAt.map(NOLifeValidation.time) ?? true,
              deathAt.map({ $0 >= (bornAt ?? 0) }) ?? true,
              removedAt.map(NOLifeValidation.time) ?? true,
              [ageAtDeath,ageAtRemoval,companionSeconds].compactMap({$0}).allSatisfy({$0.isFinite && (0...1e15).contains($0)}),
              companionName.map(NOPopulationCommand.validCompanionName) ?? true else { throw NOLifeFailure.invalid }
        try genome.validate()
        try observeV1?.validate()
        if let observeV1 {
            guard observeV1.bornAt==bornAt, observeV1.deathAt==deathAt, observeV1.removedAt==removedAt else { throw NOLifeFailure.invalid }
        }
    }
}
nonisolated struct NOLifeRecordEnvelope<Record: Decodable & Sendable>: Decodable, Sendable {
    let available: Bool
    let snapshotId: Int64?
    let savedAt: Double?
    let recovered: Bool?
    var worldId:String? = nil
    var worldEpoch:Int? = nil
    let record: Record?
    func stamp() throws -> NOLifeStamp? {
        guard available else { return nil }
        return try .init(id: snapshotId, savedAt: savedAt, recovered: recovered,worldId:worldId,worldEpoch:worldEpoch)
    }
}


/// Offline editorial data, deliberately independent of simulation and pack payloads.
nonisolated struct NOEducationCatalog: Decodable, Sendable {
    typealias Localized = [String:String]
    enum Kind: String, Decodable, Sendable { case species, group, pendingSpecies }
    struct Source: Decodable, Sendable {
        let organization: String
        let title: String
        let url: String
        let role: String
        let checkedAt: String
        let use: String
        var safeURL: URL? {
            let hosts = ["www.fisheries.noaa.gov","oceanservice.noaa.gov","oceanexplorer.noaa.gov","ocean.si.edu","www.antarctica.gov.au","soe.dcceew.gov.au","www.dfo-mpo.gc.ca","wdfw.wa.gov","www.aquariumofpacific.org","nas.er.usgs.gov","assets.publishing.service.gov.uk","www.ccamlr.org","dugong.cms.int","fishery-aquaculture-market-observatory.ec.europa.eu","www.montereybayaquarium.org","www.fao.org","australian.museum","www.australian.museum","www.gov.nt.ca","arcticgenomics.org","researcharchive.calacademy.org","doi.org","www.marinemammals.in","www.nhm.at","www.cms.int","www.floridamuseum.ufl.edu","www.canada.ca","www.fws.gov","pmc.ncbi.nlm.nih.gov","helcom.fi","www.adfg.alaska.gov","bie.ala.org.au","asmfc.org"]
            guard let c = URLComponents(string:url),c.scheme == "https",c.user == nil,c.password == nil,c.port == nil,
                  let host = c.host,hosts.contains(host) else { return nil }
            return c.url
        }
    }
    struct Group: Decodable, Sendable {
        let title: Localized
        let fact: Localized
        let sources: [String]
    }
    struct Entry: Decodable, Sendable {
        let group: String
        let kind: Kind
        let scientificName: String?
        let source: String?
        let taxonomySource: String?
        let facts: [String:Localized]?
        let factSources: [String:[String]]?
        let taxonomyNote: Localized?
        let scopeNote: Localized?
    }
    let schemaVersion: Int
    let edition: String
    let sources: [String:Source]
    let groups: [String:Group]
    let entries: [String:Entry]
    static let fields = ["habitat","diet","reproduction","lifespan","curiosity","conservation"]
    static func localized(_ value: Localized,language: String) -> String {
        let normalized = language.replacingOccurrences(of:"_",with:"-").lowercased()
        let key = normalized.hasPrefix("zh") ? (normalized.contains("hant") || normalized.contains("-tw") || normalized.contains("-hk") || normalized.contains("-mo") ? "zh-Hant" : "zh-Hans") : "en"
        return value[key] ?? value["en"] ?? ""
    }
    func validate(expectedIDs: Set<String>? = nil) throws {
        func valid(_ value: Localized) -> Bool {
            Set(value.keys) == ["en","zh-Hans","zh-Hant"] && value.values.allSatisfy { !$0.isEmpty && $0.count <= 500 }
        }
        func date(_ value: String) -> Bool {
            value.range(of:"^[0-9]{4}-[0-9]{2}-[0-9]{2}$",options:.regularExpression) != nil
        }
        let roles:Set<String> = ["group-reference","species-profile","taxonomy","conservation","research"]
        guard schemaVersion == 1,date(edition),(1...512).contains(entries.count),
              (1...256).contains(sources.count),(1...128).contains(groups.count),
              expectedIDs.map({$0 == Set(entries.keys)}) ?? true else { throw NOLifeFailure.invalid }
        for source in sources.values {
            guard source.safeURL != nil,date(source.checkedAt),source.checkedAt <= edition,
                  roles.contains(source.role),!source.organization.isEmpty,!source.title.isEmpty,!source.use.isEmpty else { throw NOLifeFailure.invalid }
        }
        var referencedSources = Set<String>()
        for group in groups.values {
            guard valid(group.title),valid(group.fact),!group.sources.isEmpty,
                  Set(group.sources).count == group.sources.count,
                  group.sources.allSatisfy({sources[$0] != nil}) else { throw NOLifeFailure.invalid }
            referencedSources.formUnion(group.sources)
        }
        for (id,entry) in entries {
            guard NOSceneSchema.id(id),groups[entry.group] != nil else { throw NOLifeFailure.invalid }
            if entry.kind == .species {
                guard let name = entry.scientificName,name.range(of:"^[A-Z][a-z]+ [a-z-]+$",options:.regularExpression) != nil,
                      let source = entry.source,sources[source] != nil,
                      let tax = entry.taxonomySource,let taxSource = sources[tax],
                      ["taxonomy","species-profile","research"].contains(taxSource.role),
                      let facts = entry.facts,!facts.isEmpty,let citations = entry.factSources,
                      Set(citations.keys) == Set(facts.keys),
                      Set(facts.keys).isSubset(of:Set(Self.fields)),facts.values.allSatisfy(valid),
                      citations.values.allSatisfy({!$0.isEmpty && Set($0).count == $0.count && $0.allSatisfy({sources[$0] != nil})}),
                      entry.taxonomyNote.map(valid) ?? true else { throw NOLifeFailure.invalid }
                referencedSources.insert(source)
                referencedSources.insert(tax)
                for ids in citations.values { referencedSources.formUnion(ids) }
                if let conservation = facts["conservation"] {
                    let value = (conservation["en"] ?? "").lowercased()
                    let scopes = ["iucn","esa","cites","cms","mmpa","california","helcom","u.s. atlantic"]
                    guard scopes.contains(where:{value.contains($0)}) else { throw NOLifeFailure.invalid }
                }
            } else {
                guard entry.scientificName == nil,entry.source == nil,entry.facts == nil,
                      entry.taxonomySource == nil,entry.factSources == nil,entry.taxonomyNote == nil,
                      entry.scopeNote.map(valid) ?? true else { throw NOLifeFailure.invalid }
            }
        }
        guard referencedSources == Set(sources.keys) else { throw NOLifeFailure.invalid }
    }
}


/// Versioned offline simulation graph, exported from Raspberry's canonical food_web_v1.
/// This is never authoritative for the connected world, custom packs or wild animals.
nonisolated struct NOLifeRelationshipGraph: Decodable, Sendable {
    static let sourceBlob = "9e02f68aa3c0553d0300010ffa83863edca73427"
    let schemaVersion: Int
    let revision: Int
    let model: String
    let diet: [String:[String]]
    let feedingKind: [String:String]
    let mutualism: [[String]]
    let cleaning: [[String]]
    let competition: [[String]]
    let scavengers: [String]
    let defense: [String:[String]]
    let cooperative: [String]

    func validate(expectedIDs: Set<String>? = nil) throws {
        let ids = Set(diet.keys)
        guard schemaVersion == 1, revision > 0, model == "curated_gameplay_approximation",
              (1...512).contains(ids.count), ids.allSatisfy(NOSceneSchema.id),
              expectedIDs.map({$0 == ids}) ?? true, Set(feedingKind.keys) == ids else { throw NOLifeFailure.invalid }
        func validList(_ list: [String],excluding id: String? = nil) -> Bool {
            list.count <= 512 && Set(list).count == list.count &&
                list.allSatisfy { ids.contains($0) && $0 != id }
        }
        for (id,prey) in diet where !validList(prey,excluding:id) { throw NOLifeFailure.invalid }
        for (id,targets) in defense where !ids.contains(id) || !validList(targets,excluding:id) { throw NOLifeFailure.invalid }
        for pairs in [mutualism,cleaning,competition] {
            guard pairs.count <= 4096 else { throw NOLifeFailure.invalid }
            for pair in pairs where pair.count != 2 || !validList(pair) { throw NOLifeFailure.invalid }
        }
        guard validList(scavengers), validList(cooperative),
              feedingKind.values.allSatisfy(NOLifeValidation.validText) else { throw NOLifeFailure.invalid }
    }
    func reverseDiet() -> [String:[String]] {
        var reverse: [String:[String]] = [:]
        for (consumer, prey) in diet {
            for id in prey { reverse[id,default:[]].append(consumer) }
        }
        return reverse.mapValues { $0.sorted() }
    }
    func partners(_ pairs: [[String]], species: String) -> [String] {
        guard diet[species] != nil else { return [] }
        return Array(Set(pairs.compactMap { pair -> String? in
            guard pair.count == 2 else { return nil }
            return pair[0] == species ? pair[1] : (pair[1] == species ? pair[0] : nil)
        })).sorted()
    }
    static let bundled: Self? = {
        let raw = #"""
{"schemaVersion":1,"revision":1,"model":"curated_gameplay_approximation","diet":{"phytoplankton":[],"ice_algae":[],"marine_diatoms":[],"marine_dinoflagellates":[],"seaweed":[],"kelp":[],"seagrass":[],"zooplankton":["phytoplankton","ice_algae","marine_diatoms","marine_dinoflagellates"],"arctic_copepod":["phytoplankton","ice_algae","marine_diatoms","marine_dinoflagellates"],"krill":["phytoplankton","ice_algae","marine_diatoms","marine_dinoflagellates"],"antarctic_krill":["phytoplankton","ice_algae","marine_diatoms","marine_dinoflagellates"],"crystal_krill":["phytoplankton","ice_algae","marine_diatoms","marine_dinoflagellates"],"neon_fish":["zooplankton","arctic_copepod","krill","antarctic_krill","crystal_krill"],"clownfish":["zooplankton","arctic_copepod","krill","antarctic_krill","crystal_krill"],"seychelles_anemonefish":["zooplankton","arctic_copepod","krill","antarctic_krill","crystal_krill"],"seahorse":["zooplankton","arctic_copepod","krill","antarctic_krill","crystal_krill"],"pacific_sardine":["zooplankton","arctic_copepod","krill","antarctic_krill","crystal_krill"],"atlantic_herring":["zooplankton","arctic_copepod","krill","antarctic_krill","crystal_krill"],"atlantic_mackerel":["zooplankton","arctic_copepod","krill","antarctic_krill","crystal_krill"],"indian_mackerel":["zooplankton","arctic_copepod","krill","antarctic_krill","crystal_krill"],"arctic_cod":["zooplankton","arctic_copepod","krill","antarctic_krill","crystal_krill"],"antarctic_silverfish":["zooplankton","arctic_copepod","krill","antarctic_krill","crystal_krill"],"capelin":["zooplankton","arctic_copepod","krill","antarctic_krill","crystal_krill"],"blue_whale":["krill","antarctic_krill","crystal_krill"],"humpback_whale":["krill","antarctic_krill","crystal_krill","neon_fish","clownfish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin"],"north_atlantic_right_whale":["zooplankton","arctic_copepod","krill"],"bowhead_whale":["zooplankton","arctic_copepod","krill"],"reef_manta_ray":["zooplankton","krill"],"oceanic_manta":["zooplankton","krill"],"whale_shark":["zooplankton","krill"],"crabeater_seal":["krill","antarctic_krill","crystal_krill"],"giant_clam":["zooplankton","arctic_copepod","phytoplankton","ice_algae","marine_diatoms","marine_dinoflagellates"],"atlantic_sea_scallop":["zooplankton","arctic_copepod","phytoplankton","ice_algae","marine_diatoms","marine_dinoflagellates"],"coral":["zooplankton","arctic_copepod","phytoplankton","ice_algae","marine_diatoms","marine_dinoflagellates"],"cold_water_coral":["zooplankton","arctic_copepod","phytoplankton","ice_algae","marine_diatoms","marine_dinoflagellates"],"orca":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","queen_angelfish","stoplight_parrotfish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","giant_trevally","longnose_butterflyfish","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid","seal","hawaiian_monk_seal","ringed_seal","leopard_seal","crabeater_seal","california_sea_lion","gray_seal","bearded_seal","harp_seal","hooded_seal","weddell_seal","southern_elephant_seal","walrus","emperor_penguin","adelie_penguin","chinstrap_penguin","gentoo_penguin","blue_whale","humpback_whale","sperm_whale","pilot_whale","dolphin","beluga","bowhead_whale","north_atlantic_right_whale","narwhal","harbor_porpoise","pacific_white_sided_dolphin","indian_ocean_humpback_dolphin","indian_ocean_bottlenose","shark","greenland_shark","tiger_shark","sea_turtle","green_sea_turtle","hawksbill_turtle","sea_otter"],"shark":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","queen_angelfish","stoplight_parrotfish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","giant_trevally","longnose_butterflyfish","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid","seal","hawaiian_monk_seal","ringed_seal","leopard_seal","crabeater_seal","california_sea_lion","gray_seal","bearded_seal","harp_seal","hooded_seal","weddell_seal","southern_elephant_seal","walrus","green_sea_turtle","sea_turtle","hawksbill_turtle"],"tiger_shark":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","queen_angelfish","stoplight_parrotfish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","giant_trevally","longnose_butterflyfish","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid","seal","hawaiian_monk_seal","ringed_seal","leopard_seal","crabeater_seal","california_sea_lion","gray_seal","bearded_seal","harp_seal","hooded_seal","weddell_seal","southern_elephant_seal","walrus","green_sea_turtle","sea_turtle","hawksbill_turtle"],"greenland_shark":["neon_fish","clownfish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","giant_trevally","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid","seal","hawaiian_monk_seal","ringed_seal","leopard_seal","crabeater_seal","california_sea_lion","gray_seal","bearded_seal","harp_seal","hooded_seal","weddell_seal","southern_elephant_seal","walrus"],"dolphin":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","queen_angelfish","stoplight_parrotfish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","giant_trevally","longnose_butterflyfish","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid"],"pilot_whale":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","queen_angelfish","stoplight_parrotfish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","giant_trevally","longnose_butterflyfish","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid"],"sperm_whale":["neon_fish","clownfish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","giant_trevally","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid"],"beluga":["neon_fish","clownfish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","giant_trevally","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid"],"narwhal":["neon_fish","clownfish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","giant_trevally","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid"],"harbor_porpoise":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","queen_angelfish","stoplight_parrotfish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","giant_trevally","longnose_butterflyfish","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid"],"pacific_white_sided_dolphin":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","queen_angelfish","stoplight_parrotfish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","giant_trevally","longnose_butterflyfish","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid"],"indian_ocean_humpback_dolphin":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","queen_angelfish","stoplight_parrotfish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","giant_trevally","longnose_butterflyfish","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid"],"indian_ocean_bottlenose":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","queen_angelfish","stoplight_parrotfish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","giant_trevally","longnose_butterflyfish","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid"],"seal":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","queen_angelfish","stoplight_parrotfish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","giant_trevally","longnose_butterflyfish","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"hawaiian_monk_seal":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","queen_angelfish","stoplight_parrotfish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","giant_trevally","longnose_butterflyfish","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"ringed_seal":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","queen_angelfish","stoplight_parrotfish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","giant_trevally","longnose_butterflyfish","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"california_sea_lion":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","queen_angelfish","stoplight_parrotfish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","giant_trevally","longnose_butterflyfish","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"gray_seal":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","queen_angelfish","stoplight_parrotfish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","giant_trevally","longnose_butterflyfish","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"bearded_seal":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","queen_angelfish","stoplight_parrotfish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","giant_trevally","longnose_butterflyfish","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"harp_seal":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","queen_angelfish","stoplight_parrotfish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","giant_trevally","longnose_butterflyfish","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"hooded_seal":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","queen_angelfish","stoplight_parrotfish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","giant_trevally","longnose_butterflyfish","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"weddell_seal":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","queen_angelfish","stoplight_parrotfish","powder_blue_tang","regal_angelfish","moorish_idol","humphead_wrasse","giant_trevally","longnose_butterflyfish","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"southern_elephant_seal":["neon_fish","clownfish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","atlantic_cod","pacific_bluefin_tuna","atlantic_bluefin_tuna","atlantic_goliath_grouper","pacific_halibut","chum_salmon","black_rockfish","haddock","european_hake","garibaldi","california_sheephead","giant_trevally","shorthorn_sculpin","arctic_char","antarctic_toothfish","mackerel_icefish","wolf_eel","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"leopard_seal":["neon_fish","clownfish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill","emperor_penguin","adelie_penguin","chinstrap_penguin","gentoo_penguin","crabeater_seal","weddell_seal","ringed_seal"],"walrus":["sea_snail","atlantic_sea_scallop","crab","hermit_crab","japanese_spider_crab","american_lobster","caribbean_spiny_lobster","sea_urchin","starfish"],"sea_otter":["sea_snail","atlantic_sea_scallop","crab","hermit_crab","japanese_spider_crab","american_lobster","caribbean_spiny_lobster","sea_urchin","starfish"],"emperor_penguin":["neon_fish","clownfish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"adelie_penguin":["neon_fish","clownfish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"chinstrap_penguin":["neon_fish","clownfish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"gentoo_penguin":["neon_fish","clownfish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"sea_turtle":["jellyfish","moon_jelly","seaweed","kelp","seagrass"],"green_sea_turtle":["seagrass","seaweed","kelp"],"dugong":["seagrass"],"hawksbill_turtle":["sea_anemone","jellyfish","moon_jelly"],"squid":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","shrimp","giant_tiger_prawn","northern_shrimp","krill","antarctic_krill","crystal_krill"],"giant_squid":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","shrimp","giant_tiger_prawn","northern_shrimp","krill","antarctic_krill","crystal_krill"],"antarctic_squid":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","shrimp","giant_tiger_prawn","northern_shrimp","krill","antarctic_krill","crystal_krill"],"octopus":["shrimp","giant_tiger_prawn","northern_shrimp","crab","hermit_crab","japanese_spider_crab","american_lobster","caribbean_spiny_lobster","sea_snail","queen_conch","giant_clam","atlantic_sea_scallop","neon_fish"],"giant_pacific_octopus":["shrimp","giant_tiger_prawn","northern_shrimp","crab","hermit_crab","japanese_spider_crab","american_lobster","caribbean_spiny_lobster","sea_snail","queen_conch","giant_clam","atlantic_sea_scallop","neon_fish"],"common_octopus":["shrimp","giant_tiger_prawn","northern_shrimp","crab","hermit_crab","japanese_spider_crab","american_lobster","caribbean_spiny_lobster","sea_snail","queen_conch","giant_clam","atlantic_sea_scallop","neon_fish"],"shrimp":["phytoplankton","ice_algae","marine_diatoms","marine_dinoflagellates","zooplankton","arctic_copepod"],"giant_tiger_prawn":["phytoplankton","ice_algae","marine_diatoms","marine_dinoflagellates","zooplankton","arctic_copepod"],"northern_shrimp":["phytoplankton","ice_algae","marine_diatoms","marine_dinoflagellates","zooplankton","arctic_copepod"],"crab":["shrimp","giant_tiger_prawn","northern_shrimp","sea_snail","queen_conch","giant_clam","atlantic_sea_scallop"],"japanese_spider_crab":["shrimp","giant_tiger_prawn","northern_shrimp","sea_snail","queen_conch","giant_clam","atlantic_sea_scallop"],"american_lobster":["shrimp","giant_tiger_prawn","northern_shrimp","sea_snail","queen_conch","giant_clam","atlantic_sea_scallop"],"caribbean_spiny_lobster":["shrimp","giant_tiger_prawn","northern_shrimp","sea_snail","queen_conch","giant_clam","atlantic_sea_scallop"],"hermit_crab":["seaweed","kelp","phytoplankton","ice_algae","marine_diatoms","marine_dinoflagellates"],"sea_snail":["seaweed","kelp","phytoplankton","ice_algae","marine_diatoms","marine_dinoflagellates"],"queen_conch":["seaweed","kelp","phytoplankton","ice_algae","marine_diatoms","marine_dinoflagellates"],"sea_urchin":["seaweed","kelp","phytoplankton","ice_algae","marine_diatoms","marine_dinoflagellates"],"starfish":["sea_snail","queen_conch","giant_clam","atlantic_sea_scallop"],"crown_of_thorns":["coral"],"deep_sea_brittle_star":[],"sea_cucumber":[],"tube_worm":[],"jellyfish":["zooplankton","arctic_copepod","krill","antarctic_krill","crystal_krill"],"moon_jelly":["zooplankton","arctic_copepod","krill","antarctic_krill","crystal_krill"],"sea_anemone":["shrimp","giant_tiger_prawn","northern_shrimp","zooplankton","arctic_copepod"],"pacific_bluefin_tuna":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","shrimp","giant_tiger_prawn","northern_shrimp","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"atlantic_bluefin_tuna":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","shrimp","giant_tiger_prawn","northern_shrimp","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"atlantic_cod":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","shrimp","giant_tiger_prawn","northern_shrimp","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"atlantic_goliath_grouper":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","shrimp","giant_tiger_prawn","northern_shrimp","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"pacific_halibut":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","shrimp","giant_tiger_prawn","northern_shrimp","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"chum_salmon":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","shrimp","giant_tiger_prawn","northern_shrimp","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"black_rockfish":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","shrimp","giant_tiger_prawn","northern_shrimp","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"haddock":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","shrimp","giant_tiger_prawn","northern_shrimp","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"european_hake":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","shrimp","giant_tiger_prawn","northern_shrimp","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"giant_trevally":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","shrimp","giant_tiger_prawn","northern_shrimp","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"shorthorn_sculpin":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","shrimp","giant_tiger_prawn","northern_shrimp","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"arctic_char":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","shrimp","giant_tiger_prawn","northern_shrimp","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"antarctic_toothfish":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","shrimp","giant_tiger_prawn","northern_shrimp","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"mackerel_icefish":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","shrimp","giant_tiger_prawn","northern_shrimp","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"west_indian_ocean_coelacanth":["squid","giant_squid","shrimp","neon_fish","deep_sea_anglerfish"],"deep_sea_anglerfish":["neon_fish","clownfish","seychelles_anemonefish","seahorse","pacific_sardine","atlantic_herring","atlantic_mackerel","indian_mackerel","arctic_cod","antarctic_silverfish","capelin","shrimp","giant_tiger_prawn","northern_shrimp","squid","giant_squid","antarctic_squid","krill","antarctic_krill","crystal_krill"],"wolf_eel":["crab","hermit_crab","japanese_spider_crab","american_lobster","caribbean_spiny_lobster","sea_snail","queen_conch","giant_clam","atlantic_sea_scallop","sea_urchin","shrimp","giant_tiger_prawn","northern_shrimp"],"california_sheephead":["crab","hermit_crab","japanese_spider_crab","american_lobster","caribbean_spiny_lobster","sea_snail","queen_conch","giant_clam","atlantic_sea_scallop","sea_urchin","shrimp","giant_tiger_prawn","northern_shrimp"],"humphead_wrasse":["crab","hermit_crab","japanese_spider_crab","american_lobster","caribbean_spiny_lobster","sea_snail","queen_conch","giant_clam","atlantic_sea_scallop","sea_urchin","shrimp","giant_tiger_prawn","northern_shrimp","crown_of_thorns"],"garibaldi":["zooplankton","arctic_copepod","seaweed","kelp"],"queen_angelfish":["zooplankton","arctic_copepod","seaweed","kelp"],"regal_angelfish":["zooplankton","arctic_copepod","seaweed","kelp"],"moorish_idol":["zooplankton","arctic_copepod","seaweed","kelp"],"longnose_butterflyfish":["zooplankton","arctic_copepod","seaweed","kelp"],"stoplight_parrotfish":["seaweed","kelp","phytoplankton","ice_algae","marine_diatoms","marine_dinoflagellates"],"powder_blue_tang":["seaweed","kelp","phytoplankton","ice_algae","marine_diatoms","marine_dinoflagellates"]},"feedingKind":{"phytoplankton":"producer","ice_algae":"producer","marine_diatoms":"producer","marine_dinoflagellates":"producer","seaweed":"producer","kelp":"producer","seagrass":"producer","zooplankton":"grazing","arctic_copepod":"grazing","krill":"grazing","antarctic_krill":"grazing","crystal_krill":"grazing","neon_fish":"predation","clownfish":"predation","seychelles_anemonefish":"predation","seahorse":"predation","pacific_sardine":"predation","atlantic_herring":"predation","atlantic_mackerel":"predation","indian_mackerel":"predation","arctic_cod":"predation","antarctic_silverfish":"predation","capelin":"predation","blue_whale":"filter","humpback_whale":"filter","north_atlantic_right_whale":"filter","bowhead_whale":"filter","reef_manta_ray":"filter","oceanic_manta":"filter","whale_shark":"filter","crabeater_seal":"filter","giant_clam":"filter","atlantic_sea_scallop":"filter","coral":"filter","cold_water_coral":"filter","orca":"predation","shark":"predation","tiger_shark":"predation","greenland_shark":"predation","dolphin":"predation","pilot_whale":"predation","sperm_whale":"predation","beluga":"predation","narwhal":"predation","harbor_porpoise":"predation","pacific_white_sided_dolphin":"predation","indian_ocean_humpback_dolphin":"predation","indian_ocean_bottlenose":"predation","seal":"predation","hawaiian_monk_seal":"predation","ringed_seal":"predation","california_sea_lion":"predation","gray_seal":"predation","bearded_seal":"predation","harp_seal":"predation","hooded_seal":"predation","weddell_seal":"predation","southern_elephant_seal":"predation","leopard_seal":"predation","walrus":"predation","sea_otter":"predation","emperor_penguin":"predation","adelie_penguin":"predation","chinstrap_penguin":"predation","gentoo_penguin":"predation","sea_turtle":"predation","green_sea_turtle":"grazing","dugong":"grazing","hawksbill_turtle":"grazing","squid":"predation","giant_squid":"predation","antarctic_squid":"predation","octopus":"predation","giant_pacific_octopus":"predation","common_octopus":"predation","shrimp":"grazing","giant_tiger_prawn":"grazing","northern_shrimp":"grazing","crab":"predation","japanese_spider_crab":"predation","american_lobster":"predation","caribbean_spiny_lobster":"predation","hermit_crab":"grazing","sea_snail":"grazing","queen_conch":"grazing","sea_urchin":"grazing","starfish":"predation","crown_of_thorns":"predation","deep_sea_brittle_star":"detritus","sea_cucumber":"detritus","tube_worm":"unsupported","jellyfish":"predation","moon_jelly":"predation","sea_anemone":"predation","pacific_bluefin_tuna":"predation","atlantic_bluefin_tuna":"predation","atlantic_cod":"predation","atlantic_goliath_grouper":"predation","pacific_halibut":"predation","chum_salmon":"predation","black_rockfish":"predation","haddock":"predation","european_hake":"predation","giant_trevally":"predation","shorthorn_sculpin":"predation","arctic_char":"predation","antarctic_toothfish":"predation","mackerel_icefish":"predation","west_indian_ocean_coelacanth":"predation","deep_sea_anglerfish":"predation","wolf_eel":"predation","california_sheephead":"predation","humphead_wrasse":"predation","garibaldi":"grazing","queen_angelfish":"grazing","regal_angelfish":"grazing","moorish_idol":"grazing","longnose_butterflyfish":"grazing","stoplight_parrotfish":"grazing","powder_blue_tang":"grazing"},"mutualism":[["clownfish","sea_anemone"],["seychelles_anemonefish","sea_anemone"]],"cleaning":[["shrimp","neon_fish"],["shrimp","clownfish"],["shrimp","seychelles_anemonefish"]],"competition":[["sea_urchin","sea_snail"],["sea_urchin","queen_conch"],["atlantic_cod","haddock"],["atlantic_herring","atlantic_mackerel"],["powder_blue_tang","regal_angelfish"]],"scavengers":["shrimp","giant_tiger_prawn","northern_shrimp","crab","hermit_crab","japanese_spider_crab","american_lobster","caribbean_spiny_lobster","starfish","deep_sea_brittle_star","sea_cucumber"],"defense":{"humpback_whale":["orca"],"sperm_whale":["orca"],"pilot_whale":["orca"]},"cooperative":["orca"]}
"""#
        guard let graph = try? JSONDecoder().decode(Self.self,from:Data(raw.utf8)),
              (try? graph.validate()) != nil else { return nil }
        return graph
    }()
}
