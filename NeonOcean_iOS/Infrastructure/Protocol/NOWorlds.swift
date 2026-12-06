import Foundation

nonisolated enum NOWorlds {
    typealias Config=NOOceanBootstrap.Config
    static func validID(_ id:String)->Bool { id=="legacy" || UUID(uuidString:id)?.uuidString.lowercased()==id }
    struct Background: Decodable, Sendable {
        let version:Int
        let policy:String
        let state:String
        let reason:String?
        var completedTicks:Int64? = nil
        var debtSeconds:Double? = nil
        var pausedSeconds:Double? = nil
        var cpuUs:Double? = nil
        var lifeClock:Double? = nil
        var elapsed:Double? = nil
        var saveErrors:Int? = nil
        var retiring:Bool? = nil
        var livePopulation:Int? = nil
        var snapshotId:Int64? = nil
        func valid() -> Bool {
            version==1 && ["continue","sleep"].contains(policy) &&
                ["foreground","background","sleeping","limited","unavailable","creating"].contains(state) &&
                (reason.map { ["validation_required","device_budget","ecology_fault","save_failed","snapshot_unavailable","status_stale"].contains($0) } ?? true) &&
                (completedTicks.map{$0>=0} ?? true) && (saveErrors.map{$0>=0} ?? true) &&
                (retiring != true || state=="limited") && (livePopulation.map{(0...1000).contains($0)} ?? true) &&
                (snapshotId.map{$0>=0 && $0<9_007_199_254_740_992} ?? true) &&
                [debtSeconds,pausedSeconds,cpuUs,lifeClock,elapsed].compactMap{$0}.allSatisfy{$0.isFinite && $0>=0}
        }
    }
    struct BackgroundPage: Decodable, Sendable {
        struct Event: Codable, Equatable, Sendable {
            let eventId:String
            let snapshotId:Int64
            let kind:String
            let creatureId:String
            let sequence:Int64
            let lifeTime:Double
            func valid(world:String,snapshot:Int64) -> Bool {
                let prefix=world+":"
                guard eventId.hasPrefix(prefix) else { return false }
                let digest=String(eventId.dropFirst(prefix.count))
                return digest.count==64 && digest.utf8.allSatisfy{(48...57).contains($0) || (97...102).contains($0)} &&
                    snapshotId>0 && snapshotId<=snapshot && kind.hasPrefix("creature.") && kind.count<=100 &&
                    UUID(uuidString:creatureId) != nil && sequence>0 && lifeTime.isFinite && lifeTime>=0
            }
        }
        let available:Bool
        let version:Int
        let error:String?
        let worldId:String?
        let revision:Int?
        let snapshotId:Int64?
        let savedAt:Double?
        let population:Int?
        let lifeClock:Double?
        let meanHealth:Double?
        let meanAgeSeconds:Double?
        let births:Int?
        let deaths:Int?
        let events:[Event]?
        let totalEvents:Int?
        let offset:Int?
        let nextOffset:Int?
        func validate(world:String,revision expectedRevision:Int,stamp:Int64?,offset requested:Int,limit:Int) throws {
            guard available else {
                if error=="snapshot_changed" || error=="world_changed" { throw NOLifeFailure.snapshotChanged }
                throw NOLifeFailure.invalid
            }
            guard version==1,worldId==world,revision==expectedRevision,let snapshotId,snapshotId>0,stamp.map({$0==snapshotId}) ?? true,
                  let savedAt,savedAt.isFinite,savedAt>0,savedAt<253402300800,
                  let population,(0...1000).contains(population),
                  [lifeClock,meanHealth,meanAgeSeconds].compactMap({$0}).allSatisfy({$0.isFinite && $0>=0}),
                  births.map({$0>=0}) ?? true,deaths.map({$0>=0}) ?? true,
                  let totalEvents,(0...4096).contains(totalEvents),let offset,offset==requested,(0...totalEvents).contains(offset),
                  (1...20).contains(limit),let events,events.count==min(limit,totalEvents-offset),
                  Set(events.map(\.eventId)).count==events.count,events.allSatisfy({$0.valid(world:world,snapshot:snapshotId)}),
                  nextOffset == (offset+events.count<totalEvents ? offset+events.count:nil) else { throw NOLifeFailure.invalid }
        }
    }
    struct EventCursor: Codable, Equatable, Sendable {
        let epoch:String
        let position:Int64
        var valid:Bool {
            epoch.count==32 && epoch.utf8.allSatisfy{(48...57).contains($0) || (97...102).contains($0)} &&
                position>=0 && position<9_007_199_254_740_992
        }
    }
    struct EventFeed: Decodable, Sendable {
        struct Item: Decodable, Sendable {
            let position:Int64
            let event:BackgroundPage.Event
            private enum CodingKeys:String,CodingKey { case position }
            init(from decoder:Decoder) throws {
                position=try decoder.container(keyedBy:CodingKeys.self).decode(Int64.self,forKey:.position)
                event=try BackgroundPage.Event(from:decoder)
            }
        }
        let available:Bool
        let version:Int
        let error:String?
        let worldId:String?
        let revision:Int?
        let snapshotId:Int64?
        let cursor:EventCursor?
        let events:[Item]?
        let hasMore:Bool?
        let baseline:Bool?
        func validate(world:String,revision expected:Int,previous:EventCursor?,limit:Int) throws {
            guard version==1 else { throw NOLifeFailure.invalid }
            guard available else {
                guard ["history_changed","history_gap","world_changed","unavailable"].contains(error ?? "") else { throw NOLifeFailure.invalid }
                return
            }
            guard worldId==world,revision==expected,let snapshotId,snapshotId>0,let cursor,cursor.valid,
                  let events,let hasMore,let baseline,(1...20).contains(limit),events.count<=limit,
                  Set(events.map{$0.event.eventId}).count==events.count,
                  events.allSatisfy({$0.event.valid(world:world,snapshot:snapshotId)}) else { throw NOLifeFailure.invalid }
            guard let previous else {
                guard baseline,events.isEmpty,!hasMore else { throw NOLifeFailure.invalid }
                return
            }
            guard !baseline,previous.valid,previous.epoch==cursor.epoch,cursor.position>=previous.position else { throw NOLifeFailure.invalid }
            var position=previous.position
            for item in events {
                guard item.position>position,item.position<=cursor.position else { throw NOLifeFailure.invalid }
                position=item.position
            }
            if hasMore && (events.count != limit || position != cursor.position) { throw NOLifeFailure.invalid }
        }
    }
    /// Persist cursor and unread notification count as one value. This is
    /// foreground in-app delivery, not OS push or an assertion of full history.
    struct EventDeliveryState: Codable, Sendable {
        var cursor:EventCursor?=nil
        var pending:Int=0
        var needsReset:Bool=false
        // Optional for compatibility with previously persisted cursor-only state.
        var recent:[BackgroundPage.Event]?=nil
        static let recentLimit=100
        mutating func consume(_ feed:EventFeed,world:String,revision:Int,limit:Int) throws {
            try feed.validate(world:world,revision:revision,previous:cursor,limit:limit)
            guard !needsReset else { return }
            if !feed.available {
                if feed.error=="history_gap" || feed.error=="history_changed" { needsReset=true }
                return
            }
            var rows=recent ?? []
            guard rows.allSatisfy({$0.valid(world:world,snapshot:Int64.max)}) else { throw NOLifeFailure.invalid }
            var known=Set(rows.map(\.eventId))
            let incoming=(feed.events ?? []).map(\.event).filter{known.insert($0.eventId).inserted}
            rows.append(contentsOf:incoming)
            recent=Array(rows.suffix(Self.recentLimit))
            cursor=feed.cursor
            pending=min(4096,pending+incoming.count)
        }
        var valid:Bool { (cursor?.valid ?? true) && (0...4096).contains(pending) && (recent?.count ?? 0)<=Self.recentLimit && Set((recent ?? []).map(\.eventId)).count==(recent?.count ?? 0) }
        func valid(world:String) -> Bool { valid && (recent ?? []).allSatisfy{$0.valid(world:world,snapshot:Int64.max)} }
    }

    /// Device + world + manifest revision + committed page. Never implicitly
    /// switch the active aquarium or route to a similarly named resident.
    struct BackgroundEventRoute: Equatable, Sendable {
        let device:UUID
        let world:String
        let revision:Int
        let snapshot:Int64
        let eventID:String
        func resolve(device current:UUID,listing:Listing,page:BackgroundPage) -> BackgroundPage.Event? {
            guard current==device,validID(world),listing.revision==revision,!listing.busy,
                  listing.worlds.contains(where:{$0.id==world}),page.available,page.version==1,
                  page.worldId==world,page.revision==revision,page.snapshotId==snapshot,
                  EventInbox.validKey(eventID,world:world) else { return nil }
            return page.events?.first(where:{$0.eventId==eventID && $0.valid(world:world,snapshot:snapshot)})
        }
    }

    /// A local inbox only. No APNs or unseen-page delivery guarantee.
    struct EventInbox: Sendable {
        static let limit=4096
        let world:String
        private(set) var seen:[String]
        init(world:String,stored:[String]=[]) {
            self.world=world
            var unique=Set<String>()
            self.seen=Array(stored.filter { Self.validKey($0,world:world) && unique.insert($0).inserted }.suffix(Self.limit))
        }
        static func validKey(_ key:String,world:String) -> Bool {
            guard NOWorlds.validID(world),key.hasPrefix(world+":") else { return false }
            let digest=key.dropFirst(world.count+1)
            return digest.count==64 && digest.utf8.allSatisfy{(48...57).contains($0) || (97...102).contains($0)}
        }
        func unread(_ events:[BackgroundPage.Event]) -> [BackgroundPage.Event] {
            let known=Set(seen)
            return events.filter{Self.validKey($0.eventId,world:world) && !known.contains($0.eventId)}
        }
        mutating func markRead(_ events:[BackgroundPage.Event]) {
            var known=Set(seen)
            for event in events where Self.validKey(event.eventId,world:world) {
                if known.insert(event.eventId).inserted { seen.append(event.eventId) }
            }
            if seen.count>Self.limit { seen.removeFirst(seen.count-Self.limit) }
        }
    }

    struct Entry: Decodable, Sendable {
        let id:String
        let config:Config?
        let population:Int
        let savedAt:Double?
        let mode:String?
        let timeScale:Int?
        let state:String
        var name:String? = nil
        var backgroundV1:Background? = nil
    }
    struct Intent: Codable, Equatable, Sendable {
        let op:String
        let requestId:UUID
        let revision:Int
        let config:Config?
        let previewToken:String?
        let worldId:String?
    }
    struct Transition: Decodable, Sendable {
        let command:Intent
        let from:String
        let to:String?
        let state:String
    }
    struct Observation: Decodable, Sendable {
        struct Overview: Decodable, Sendable {
            let mode:String
            let targetStatus:String
            let visibleCount:Int
            let totalCount:Int
            var valid:Bool {
                guard (0...1000).contains(totalCount), (0...totalCount).contains(visibleCount) else { return false }
                switch mode {
                case "manual": return ["idle","dead","unavailable"].contains(targetStatus)
                case "follow": return targetStatus=="tracking"
                case "auto": return ["tracking","waiting"].contains(targetStatus)
                default: return false
                }
            }
        }
        let overview:Overview?
        let version:Int
        let worldId:String
        let worldEpoch:Int
        let revision:Int
        let frameReady:Bool
        let headless:Bool
        let centerX:Double
        let centerY:Double
        let zoom:Double
        func valid(world:String,epoch:Int) -> Bool {
            version==1 && worldId==world && NOWorlds.validID(worldId) &&
            worldEpoch==epoch && (0..<2147483647).contains(worldEpoch) &&
            (0..<2147483647).contains(revision) && !(headless && frameReady) &&
            centerX.isFinite && (0...1280).contains(centerX) &&
            centerY.isFinite && (0...720).contains(centerY) &&
            zoom.isFinite && (1...4).contains(zoom) && (overview?.valid ?? true)
        }
    }
    /// Five-ocean orchestration projection. The Raspberry Pi owns world
    /// creation and switching; iOS only chooses a basin and observes progress.
    struct Universe: Decodable, Sendable {
        let version: Int
        let defaultOn: Bool
        let enabledOceanIds: [String]
        let state: String
        let selectedOceanId: String?
        let selectedWorldId: String?
        let currentOceanId: String?
        let worldIds: [String: String]?
        let completedOceanIds: [String]
        let progress: Int
        let attempts: [String: Int]?
        let legacyWorldId: String?
        let error: String?

        var valid: Bool {
            let oceans = ["pacific", "atlantic", "indian", "arctic", "southern"]
            guard version == 1, defaultOn, enabledOceanIds == oceans,
                  ["disabled", "blocked", "waiting", "selection_required", "provisioning", "returning", "ready"].contains(state),
                  completedOceanIds.count <= oceans.count, Set(completedOceanIds).count == completedOceanIds.count,
                  completedOceanIds.allSatisfy(oceans.contains), progress == completedOceanIds.count,
                  selectedOceanId.map(oceans.contains) ?? true,
                  selectedWorldId.map(NOWorlds.validID) ?? true,
                  currentOceanId.map(oceans.contains) ?? true,
                  legacyWorldId.map(NOWorlds.validID) ?? true,
                  error.map({ !$0.isEmpty && $0.utf8.count <= 128 }) ?? true else { return false }
            if let worldIds {
                guard Set(worldIds.keys) == Set(oceans), worldIds.values.allSatisfy(NOWorlds.validID) else { return false }
            }
            if let attempts {
                guard Set(attempts.keys) == Set(oceans), attempts.values.allSatisfy({ (0...3).contains($0) }) else { return false }
            }
            if state == "ready" { return completedOceanIds.count == oceans.count && worldIds != nil }
            if state == "disabled" { return completedOceanIds.isEmpty && progress == 0 }
            return true
        }
    }
    struct Listing: Decodable, Sendable {
        let schemaVersion:Int
        let revision:Int
        let activeWorldId:String
        let worlds:[Entry]
        let pending:Intent?
        let last:Transition?
        let limit:Int
        var archivedWorlds:[Entry]? = nil
        var archiveLimit:Int? = nil
        var lastMaintenance:Maintenance? = nil
        var activationEpoch:Int? = nil
        var observationV1:Observation? = nil
        var universeV1:Universe? = nil
        var busy:Bool { pending != nil || last?.state=="activating" }
        func validate() throws {
            guard schemaVersion==1,(0..<2147483647).contains(revision),limit==8,(1...limit).contains(worlds.count),Set(worlds.map(\.id)).count==worlds.count,worlds.contains(where:{$0.id==activeWorldId}),worlds.contains(where:{$0.id=="legacy"}) else { throw NOSceneFailure.invalid }
            if let epoch=activationEpoch {
                guard (revision..<2147483647).contains(epoch) else { throw NOSceneFailure.invalid }
            }
            if let observationV1 {
                guard !busy,let epoch=activationEpoch,observationV1.valid(world:activeWorldId,epoch:epoch) else { throw NOSceneFailure.invalid }
            }
            if let universeV1 { guard universeV1.valid else { throw NOSceneFailure.invalid } }
            let archives=archivedWorlds ?? []
            guard archives.count <= 24,archiveLimit.map({$0==24}) ?? true,Set(archives.map(\.id)).count==archives.count,archives.allSatisfy({$0.id != "legacy" && $0.state == "archived"}),Set(archives.map(\.id)).isDisjoint(with:Set(worlds.map(\.id))) else { throw NOSceneFailure.invalid }
            for w in worlds+archives {
                guard NOWorlds.validID(w.id),(0...1000).contains(w.population),["active","paused","creating","error","archived"].contains(w.state),w.mode.map({NOSceneSchema.modes.contains($0)}) ?? true,w.timeScale.map({(1...365).contains($0)}) ?? true,w.savedAt.map({$0.isFinite && $0>0}) ?? true else { throw NOSceneFailure.invalid }
                if let background=w.backgroundV1 {
                    guard background.valid(),w.state != "archived",(background.state == "foreground") == (w.state == "active"),background.state != "background" || background.policy=="continue" else { throw NOSceneFailure.invalid }
                }
                if let name=w.name, !NOWorlds.validName(name) { throw NOSceneFailure.invalid }
                if let config=w.config { try config.validate() }
            }
        }
    }
    static func validName(_ name:String)->Bool {
        (1...40).contains(name.unicodeScalars.count) && name==name.trimmingCharacters(in:.whitespacesAndNewlines) && name.rangeOfCharacter(from:.controlCharacters)==nil
    }
    struct Maintenance: Decodable, Sendable {
        let op:String
        let requestId:UUID
        let revision:Int
        let worldId:String
        let name:String?
        var policy:String? = nil
    }
    struct Preview:Decodable,Sendable {
        let schemaVersion:Int
        let revision:Int
        let config:Config
        let previewToken:String
        let population:[String:Int]
        let count:Int
        let ready:Bool
        var scalePlan:NOOceanBootstrap.ScalePlan? = nil
        func validate(_ expected:Config) throws {
            try config.validate()
            guard schemaVersion==1,(0..<2147483647).contains(revision),config==expected,NOOceanBootstrap.validToken(previewToken),population.count<=64,population.allSatisfy({NOSceneSchema.id($0.key) && (1...20).contains($0.value)}),(0...80).contains(count),population.values.reduce(0,+)==count,(!ready || count>0) else { throw NOSceneFailure.invalid }
            if config.initialCount != nil {
                guard let scalePlan,scalePlan.valid(config:config,count:count,population:population),!ready || scalePlan.ready else { throw NOSceneFailure.invalid }
            } else if scalePlan != nil { throw NOSceneFailure.invalid }
        }
    }
    enum Command:Sendable {
        case preview(Config)
        case create(Config,token:String,request:UUID,revision:Int)
        case switchTo(String,request:UUID,revision:Int)
        case maintain(String,target:String,name:String?,request:UUID,revision:Int)
        case background(String,policy:String,request:UUID,revision:Int)
        case universeInitialize(oceanId:String,request:UUID,revision:Int)
        case universeRetry(request:UUID,revision:Int)
        var isMutation:Bool { if case .preview=self { return false };return true }
        func encoded() throws -> Data {
            struct Wire:Encodable {
                let op:String
                var config:Config?=nil
                var previewToken:String?=nil
                var requestId:String?=nil
                var revision:Int?=nil
                var worldId:String?=nil
                var oceanId:String?=nil
                var name:String?=nil
                var policy:String?=nil
            }
            let wire:Wire
            switch self {
            case .preview(let c):
                try c.validate();wire = .init(op:"world_preview",config:c)
            case .create(let c,let token,let id,let rev):
                try c.validate()
                guard NOOceanBootstrap.validToken(token),(0..<2147483647).contains(rev) else { throw NOSceneFailure.invalid }
                wire = .init(op:"world_create",config:c,previewToken:token,requestId:id.uuidString.lowercased(),revision:rev)
            case .switchTo(let target,let id,let rev):
                guard NOWorlds.validID(target),(0..<2147483647).contains(rev) else { throw NOSceneFailure.invalid }
                wire = .init(op:"world_switch",requestId:id.uuidString.lowercased(),revision:rev,worldId:target)
            case .background(let target,let policy,let id,let rev):
                guard NOWorlds.validID(target),["continue","sleep"].contains(policy),(0..<2147483647).contains(rev) else { throw NOSceneFailure.invalid }
                wire = .init(op:"world_background",requestId:id.uuidString.lowercased(),revision:rev,worldId:target,policy:policy)
            case .universeInitialize(let ocean,let id,let rev):
                guard ["pacific", "atlantic", "indian", "arctic", "southern"].contains(ocean),
                      (0..<2147483647).contains(rev) else { throw NOSceneFailure.invalid }
                wire = .init(op:"universe_initialize",requestId:id.uuidString.lowercased(),revision:rev,oceanId:ocean)
            case .universeRetry(let id,let rev):
                guard (0..<2147483647).contains(rev) else { throw NOSceneFailure.invalid }
                wire = .init(op:"universe_retry",requestId:id.uuidString.lowercased(),revision:rev)
            case .maintain(let op,let target,let name,let id,let rev):
                guard ["world_rename","world_archive","world_restore"].contains(op),NOWorlds.validID(target),(0..<2147483647).contains(rev),(op=="world_rename" ? name.map(NOWorlds.validName)==true : name==nil) else { throw NOSceneFailure.invalid }
                wire = .init(op:op,requestId:id.uuidString.lowercased(),revision:rev,worldId:target,name:name)
            }
            return try JSONEncoder().encode(wire)
        }
    }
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
