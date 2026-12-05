import Foundation
import CryptoKit

nonisolated enum NOSceneFailure: Error, Equatable, Sendable {
    case invalid, conflict, uncertain, unsupported, busy
}

nonisolated enum NOSceneSchema {
    static let presets: Set<String> = ["mixed_ocean","classic","coral_reef","open_ocean","deep_ocean","polar_ocean","seabed"]
    static let expressions = ["feeding","life","territory","eco","other"]
    static let kinds = ["cave","shell","weed","rock","coral","wreck","chest","anemone"]
    static let shelters: Set<String> = ["cave","shell","weed","anemone"]
    static let modes = ["view","pet","natural"]
    static func id(_ value: String) -> Bool {
        value.range(of: "\\A[a-z][a-z0-9_]{0,47}\\z", options:.regularExpression) != nil
    }
    static func color(_ value: String) -> Bool {
        value.range(of:"\\A#[0-9a-fA-F]{6}\\z",options:.regularExpression) != nil
    }
    static func validName(_ name: String) -> Bool {
        (1...60).contains(name.unicodeScalars.count) && name == name.trimmingCharacters(in:.whitespacesAndNewlines) &&
        !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || CharacterSet.illegalCharacters.contains($0) || ($0.properties.generalCategory == .format) }
    }
    static func name(_ value: String) -> Bool { (1...80).contains(value.unicodeScalars.count) }
}

nonisolated struct NOSceneConfig: Codable, Equatable, Sendable {
    struct Visual: Codable, Equatable, Sendable {
        var background: String
        var glow: Double
        var brightness: Double
        var bubbles: Int
        var seaweed: Int
        var scale: Int
        var dayNight: Bool
        var expressions: [String]
        func validate() throws {
            guard NOSceneSchema.color(background), (0...2).contains(glow), (0.2...1).contains(brightness),
                  (0...64).contains(bubbles), (0...32).contains(seaweed), (0...2).contains(scale),
                  Set(expressions).count == expressions.count,
                  expressions.allSatisfy({NOSceneSchema.expressions.contains($0)}) else { throw NOSceneFailure.invalid }
        }
    }
    struct Environment: Codable, Equatable, Sendable {
        var currentX: Double
        var currentY: Double
        var temperature: Double
        var salinity: Double
        var aeration: Double
        var light: Double
        func validate() throws {
            guard (-35...35).contains(currentX), (-20...20).contains(currentY), (0...40).contains(temperature),
                  (0...45).contains(salinity), (0...1).contains(aeration), (0...1).contains(light) else { throw NOSceneFailure.invalid }
        }
    }
    struct Rules: Codable, Equatable, Sendable {
        var mode: String
        var breeding: Bool
        var genetics: Bool
        var predation: Bool
        var lethal: Bool
        var territory: Bool
        var symbiosis: Bool
        var environment: Bool
        func validate() throws {
            guard NOSceneSchema.modes.contains(mode) else { throw NOSceneFailure.invalid }
        }
    }
    struct Decoration: Codable, Equatable, Sendable {
        var id: String
        var kind: String
        var x: Double
        var y: Double
        var scale: Double
        var rotation: Double
        var z: Int
        var color: String
        var radius: Double
        func validate() throws {
            guard NOSceneSchema.id(id), !id.hasPrefix("anemone_"), NOSceneSchema.kinds.contains(kind),
                  NOSceneSchema.color(color), (0...1).contains(x), (0...1).contains(y),
                  (0.2...3).contains(scale), (-180...180).contains(rotation), (-10...10).contains(z),
                  NOSceneSchema.shelters.contains(kind) ? (20...180).contains(radius) : radius == 0 else { throw NOSceneFailure.invalid }
        }
    }
    struct Ecology: Codable, Equatable, Sendable {
        var lightFactor: Double
        var currentFactor: Double
        var reefGrowthFactor: Double
        var sedimentTrapFactor: Double
        var vegetationGrowthFactor: Double
        var erosionFactor: Double
        var primaryProductionFactor: Double? = nil
        var recyclingFactor: Double? = nil
        var foodWebFactor: Double? = nil
        func validate() throws {
            guard (0.5...1.5).contains(lightFactor),(0.5...1.5).contains(currentFactor),
                  [reefGrowthFactor,sedimentTrapFactor,vegetationGrowthFactor,erosionFactor].allSatisfy({ (0.25...2).contains($0) }) else { throw NOSceneFailure.invalid }
            let extras=[primaryProductionFactor,recyclingFactor,foodWebFactor].compactMap{$0}
            guard (extras.isEmpty || extras.count==3),extras.allSatisfy({(0.5...1.5).contains($0)}) else { throw NOSceneFailure.invalid }
        }
    }
    struct Microhabitat: Codable, Equatable, Sendable {
        struct Substrate: Codable, Equatable, Sendable {
            var region: Int
            var kind: String
        }
        struct Shelter: Codable, Equatable, Sendable {
            var id: String
            var entrance: Double
            var slots: Int
        }
        var version: Int = 1
        var substrates: [Substrate] = []
        var shelters: [Shelter] = []
        func validate(decorations: [Decoration]) throws {
            let ids = Set(decorations.filter { ["cave","shell","weed","anemone","coral"].contains($0.kind) }.map(\.id))
            guard version == 1, substrates.count <= 24, shelters.count <= 32,
                  Set(substrates.map(\.region)).count == substrates.count,
                  substrates.allSatisfy({ (0..<24).contains($0.region) && ["sand","sediment","reef","rock"].contains($0.kind) }),
                  Set(shelters.map(\.id)).count == shelters.count,
                  shelters.allSatisfy({ ids.contains($0.id) && (1...45).contains($0.entrance) && (1...8).contains($0.slots) }) else { throw NOSceneFailure.invalid }
        }
    }
    var schemaVersion: Int
    var id: String
    var name: String
    var visual: Visual
    var environment: Environment
    var rules: Rules
    var population: [String:Int]
    var decorations: [Decoration]
    var ecology: Ecology? = nil
    var microhabitat: Microhabitat? = nil
    func validate() throws {
        guard (schemaVersion == 1 && ecology == nil && microhabitat == nil) || (schemaVersion == 2 && ecology != nil), NOSceneSchema.id(id), NOSceneSchema.name(name),
              population.count <= 64, population.keys.allSatisfy(NOSceneSchema.id),
              population.values.allSatisfy({(0...100).contains($0)}),
              population.values.reduce(0,+) <= 100, decorations.count <= 32,
              Set(decorations.map(\.id)).count == decorations.count else { throw NOSceneFailure.invalid }
        try visual.validate(); try environment.validate(); try rules.validate(); try ecology?.validate()
        for item in decorations { try item.validate() }
        try microhabitat?.validate(decorations:decorations)
        guard try JSONEncoder().encode(self).count <= NOTransactionV1.maxCommand else { throw NOSceneFailure.invalid }
    }
    /// Imported JSON is data-only. Reject unknown/missing object keys instead of silently dropping them.
    static func validateShape(_ bytes: Data) throws {
        guard bytes.count <= NOTransactionV1.maxCommand,
              let obj = try JSONSerialization.jsonObject(with:bytes) as? [String:Any] else { throw NOSceneFailure.invalid }
        func exact(_ value: Any?, _ keys: [String]) -> Bool {
            guard let dictionary = value as? [String:Any] else { return false }
            return Set(dictionary.keys) == Set(keys)
        }
        let fields=["schemaVersion","id","name","visual","environment","rules","population","decorations"]
        let modern=obj["schemaVersion"] as? Int == 2
        let micro = obj["microhabitat"]
        guard micro == nil || modern else { throw NOSceneFailure.invalid }
        if let micro {
            guard exact(micro,["version","substrates","shelters"]),
                  let value = micro as? [String:Any],
                  let substrates = value["substrates"] as? [[String:Any]],
                  let shelters = value["shelters"] as? [[String:Any]],
                  substrates.allSatisfy({exact($0,["region","kind"])}),
                  shelters.allSatisfy({exact($0,["id","entrance","slots"])}) else { throw NOSceneFailure.invalid }
        }
        guard exact(obj,modern ? fields+["ecology"]+(micro == nil ? [] : ["microhabitat"]) : fields),
              !modern || exact(obj["ecology"],["lightFactor","currentFactor","reefGrowthFactor","sedimentTrapFactor","vegetationGrowthFactor","erosionFactor"]) || exact(obj["ecology"],["lightFactor","currentFactor","reefGrowthFactor","sedimentTrapFactor","vegetationGrowthFactor","erosionFactor","primaryProductionFactor","recyclingFactor","foodWebFactor"]),
              exact(obj["visual"],["background","glow","brightness","bubbles","seaweed","scale","dayNight","expressions"]),
              exact(obj["environment"],["currentX","currentY","temperature","salinity","aeration","light"]),
              exact(obj["rules"],["mode","breeding","genetics","predation","lethal","territory","symbiosis","environment"]),
              let decorations = obj["decorations"] as? [[String:Any]],
              decorations.allSatisfy({exact($0,["id","kind","x","y","scale","rotation","z","color","radius"])}) else { throw NOSceneFailure.invalid }
    }
}

nonisolated struct NOSceneEntry: Codable, Equatable, Sendable {
    let id: String
    let name: String
}
nonisolated struct NOSceneScheduleEntry: Codable, Equatable, Sendable {
    let minute: Int
    let id: String
}
nonisolated struct NOSceneCatalog: Decodable, Equatable, Sendable {
    var worldId: String? = nil
    var worldEpoch: Int? = nil
    var world: NOPopulationWorld? { NOPopulationWorld.decode(id:worldId,epoch:worldEpoch) }
    let revision: UInt32
    let active: String
    let scenes: [NOSceneEntry]
    let schedule: [NOSceneScheduleEntry]
    var microhabitatVersion: Int? = nil
    var supportsMicrohabitat: Bool { microhabitatVersion == 1 }
    func validate() throws {
        guard (worldId==nil && worldEpoch==nil) || world != nil else { throw NOSceneFailure.invalid }
        guard microhabitatVersion == nil || microhabitatVersion == 1 else { throw NOSceneFailure.invalid }
        guard NOSceneSchema.id(active), scenes.count <= 2048,
              scenes.allSatisfy({NOSceneSchema.id($0.id) && NOSceneSchema.name($0.name)}),
              Set(scenes.map(\.id)).count == scenes.count else { throw NOSceneFailure.invalid }
        // A previously active or scheduled OTA scene may be absent after package deactivation.
        try Self.validateSchedule(schedule)
    }
    static func validateSchedule(_ entries: [NOSceneScheduleEntry], catalog: Set<String>? = nil) throws {
        guard entries.count <= 24, Set(entries.map(\.minute)).count == entries.count,
              entries.allSatisfy({(0..<1440).contains($0.minute) && NOSceneSchema.id($0.id) &&
                  (catalog?.contains($0.id) ?? true)}) else { throw NOSceneFailure.invalid }
    }
}
nonisolated struct NOSceneDetail: Decodable, Sendable {
    var worldId: String? = nil
    var worldEpoch: Int? = nil
    var world: NOPopulationWorld? { NOPopulationWorld.decode(id:worldId,epoch:worldEpoch) }
    let revision: UInt32
    let scene: NOSceneConfig
    let missingSpecies: [String]
    func validate(id: String) throws {
        try scene.validate()
        guard (worldId==nil && worldEpoch==nil) || world != nil else { throw NOSceneFailure.invalid }
        guard scene.id == id, Set(missingSpecies).count == missingSpecies.count,
              missingSpecies.allSatisfy({NOSceneSchema.id($0) && (scene.population[$0] ?? 0) > 0}) else { throw NOSceneFailure.invalid }
    }
}
nonisolated struct NOSceneMutation: Decodable, Sendable {
    var worldId: String? = nil
    var worldEpoch: Int? = nil
    var world: NOPopulationWorld? { NOPopulationWorld.decode(id:worldId,epoch:worldEpoch) }
    let revision: UInt32
    let active: String
}
/// Public certificate roster enrollment over the authenticated owner BLE lane.
nonisolated enum NOSharedEnrollmentV1 {
    static let capability = "shared_enrollment_v1"
    static let batchCapability = "shared_enrollment_batch_v1"
    static let recoveryCapability = "shared_enrollment_recovery_v1"
    static func hex(_ value:String) -> Bool { NOSharedLifecycleV1.validHex(value) }
    static func certificate(_ value:String) -> Bool {
        let trimmed=value.trimmingCharacters(in:.whitespacesAndNewlines)
        return (1...8192).contains(value.utf8.count) &&
               trimmed.hasPrefix("-----BEGIN CERTIFICATE-----\n") &&
               trimmed.hasSuffix("-----END CERTIFICATE-----") &&
               !trimmed.contains("PRIVATE KEY")
    }

    static func fingerprint(_ certificate:String) -> String? {
        guard self.certificate(certificate) else { return nil }
        let body=certificate.replacingOccurrences(of:"-----BEGIN CERTIFICATE-----",with:"")
            .replacingOccurrences(of:"-----END CERTIFICATE-----",with:"")
            .components(separatedBy:.whitespacesAndNewlines).joined()
        guard let der=Data(base64Encoded:body),!der.isEmpty else { return nil }
        return SHA256.hash(data:der).map{String(format:"%02x",$0)}.joined()
    }

    struct Coordination: Codable, Equatable, Sendable {
        let state:String
        let online:Int
        let epoch:String?
    }

    struct SealVote: Codable, Equatable, Sendable {
        let `public`:String
        let signature:String
        var valid:Bool { NOSharedEnrollmentV1.hex(self.public) && signature.utf8.count==128 && signature.allSatisfy{ "0123456789abcdef".contains($0) } }
    }

    struct RecoveryCertificate: Codable, Equatable, Sendable {
        struct Proposal: Codable, Equatable, Sendable {
            let version:Int
            let old:[String]
            let new:[String]
            let parent:String
            let abandoned:[String:String?]
        }
        let proposal:Proposal
        let votes:[String:SealVote]
        var valid:Bool {
            let old=proposal.old
            guard proposal.version==2,old==proposal.new,(2...5).contains(old.count),
                  old==Array(Set(old)).sorted(),old.allSatisfy(NOSharedEnrollmentV1.hex),
                  NOSharedEnrollmentV1.hex(proposal.parent),
                  Set(proposal.abandoned.keys)==Set(old),Set(votes.keys)==Set(old),
                  votes.values.allSatisfy(\.valid) else { return false }
            let choices=proposal.abandoned.values.compactMap{$0}
            return !choices.isEmpty && choices.allSatisfy(NOSharedEnrollmentV1.hex) &&
                   !Set(choices).contains(where:{choice in choices.filter{$0==choice}.count>old.count/2})
        }
    }

    struct Recovery: Codable, Equatable, Sendable {
        let parent:String
        let members:[String]
        let choice:String?
        let sealed:Bool
        let vote:SealVote?
        let certificate:RecoveryCertificate?
        var valid:Bool {
            NOSharedEnrollmentV1.hex(parent) && (2...5).contains(members.count) &&
            members==Array(Set(members)).sorted() && members.allSatisfy(NOSharedEnrollmentV1.hex) &&
            (choice.map(NOSharedEnrollmentV1.hex) ?? true) &&
            (vote.map{$0.valid && sealed} ?? true) && (certificate.map(\.valid) ?? true)
        }
    }

    struct RecoveryReply: Decodable, Sendable {
        let version:Int
        let owner:String
        let recovery:Recovery
        let worldId:String
        let worldEpoch:Int
        func validate(_ info:Info) throws {
            guard version==1,owner==info.owner,worldId==info.worldId,worldEpoch==info.worldEpoch,
                  recovery.valid else { throw NOSceneFailure.invalid }
        }
    }

    struct Info: Codable, Equatable, Sendable {
        let version:Int
        let owner:String
        let certificate:String
        let coordination:Coordination?
        let recovery:Recovery?
        let peerPins:[String:String]?
        let policyRevision:String?
        let enabled:Bool
        let address:String
        let network:String
        let port:Int
        let worldId:String
        let worldEpoch:Int

        var world:NOPopulationWorld { .init(id:worldId,epoch:worldEpoch) }

        func validate(world expected:NOPopulationWorld) throws {
            guard version==1,world.valid,world==expected,NOSharedEnrollmentV1.hex(owner),
                  NOSharedEnrollmentV1.certificate(certificate),
                  policyRevision.map(NOSharedEnrollmentV1.hex) ?? true,
                  !enabled || policyRevision != nil,
                  coordination.map({(0...5).contains($0.online) && ($0.epoch.map(NOSharedEnrollmentV1.hex) ?? true)}) ?? true,
                  recovery.map(\.valid) ?? true,
                  peerPins.map({$0.count<=4 && $0[owner]==nil && $0.allSatisfy{NOSharedEnrollmentV1.hex($0.key) && NOSharedEnrollmentV1.hex($0.value)}}) ?? true,
                  (7...15).contains(address.utf8.count),(9...18).contains(network.utf8.count),
                  (1...65535).contains(port) else { throw NOSceneFailure.invalid }
        }
    }

    struct Receipt: Decodable, Equatable, Sendable {
        let version:Int
        let owner:String
        let policyRevision:String
        let enabled:Bool
        let changed:Bool
        let members:Int
        let restartRequired:Bool
        let worldId:String
        let worldEpoch:Int

        func validate(owner expected:String,members count:Int,world:NOPopulationWorld) throws {
            guard version==1,owner==expected,NOSharedEnrollmentV1.hex(policyRevision),
                  enabled,members==count,(2...5).contains(members),restartRequired,
                  worldId==world.id,worldEpoch==world.epoch else { throw NOSceneFailure.invalid }
        }
    }

    /// The caller collects each record over its own owner-authorized BLE
    /// connection. No discovered address or arbitrary LAN packet is trusted.
    struct Group: Sendable {
        let devices:[Info]
        init(devices:[Info]) throws {
            guard (2...5).contains(devices.count),
                  Set(devices.map(\.owner)).count==devices.count,
                  Set(devices.map(\.certificate)).count==devices.count,
                  Set(devices.map(\.address)).count==devices.count,
                  Set(devices.map(\.network)).count==1 else { throw NOSceneFailure.invalid }
            for device in devices { try device.validate(world:device.world) }
            self.devices=devices.sorted { $0.owner<$1.owner }
        }

        func targetPins(for owner:String) throws -> [String:String] {
            guard devices.contains(where:{$0.owner==owner}) else { throw NOSceneFailure.conflict }
            var pins:[String:String]=[:]
            for device in devices where device.owner != owner {
                guard let pin=NOSharedEnrollmentV1.fingerprint(device.certificate) else { throw NOSceneFailure.invalid }
                pins[device.owner]=pin
            }
            return pins
        }

        /// One-touch initial setup never expands or revives an established
        /// policy. A partially completed first setup may be resumed only
        /// when every already published policy exactly equals the target.
        func permitsInitialSetup() throws -> Bool {
            for device in devices {
                guard let pins=device.peerPins else { return false }
                if device.policyRevision==nil && !device.enabled && pins.isEmpty { continue }
                if device.enabled,pins == (try targetPins(for:device.owner)) { continue }
                return false
            }
            return true
        }

        /// A batch never substitutes a fresh CAS revision for the explicitly
        /// collected baseline. Readback can prove an uncertain write succeeded.
        func needsApply(local:Info) throws -> Bool {
            guard let selected=devices.first(where:{$0.owner==local.owner}),
                  selected.certificate==local.certificate,selected.network==local.network,
                  let pins=local.peerPins,selected.peerPins != nil else { throw NOSceneFailure.conflict }
            if local.enabled,pins == (try targetPins(for:local.owner)) { return false }
            guard local.policyRevision==selected.policyRevision,
                  pins==selected.peerPins,local.enabled==selected.enabled else { throw NOSceneFailure.conflict }
            return true
        }

        func command(for local:Info) throws -> NOSceneCommand {
            try local.validate(world:local.world)
            guard let selected=devices.first(where:{$0.owner==local.owner}),
                  selected.certificate==local.certificate,
                  selected.network==local.network else { throw NOSceneFailure.conflict }
            return .sharedEnrollmentApply(owner:local.owner,revision:local.policyRevision,
                certificates:devices.filter{$0.owner != local.owner}.map(\.certificate),world:local.world)
        }
    }
}

nonisolated enum NOSceneCommand: Sendable {
    case list, get(String), export(String)
    case population(NOPopulationCommand)
    case worldSetting(kind:String,frame:Data?,world:NOPopulationWorld?)
    case sharedControl(paused:Bool?,revision:Int?,world:NOPopulationWorld)
    case sharedEnrollmentInfo(world:NOPopulationWorld)
    case sharedEnrollmentApply(owner:String,revision:String?,certificates:[String],world:NOPopulationWorld)
    case sharedEnrollmentSeal(owner:String,revision:String,parent:String,choice:String?,world:NOPopulationWorld)
    case sharedEnrollmentInstall(owner:String,revision:String,certificate:NOSharedEnrollmentV1.RecoveryCertificate,world:NOPopulationWorld)
    case sharedLifecycle(id:String,world:NOPopulationWorld)
    case sharedHistory(before:NOSharedHistoryV1.Cursor?,world:NOPopulationWorld)
    case sharedActivity(before:NOSharedActivityV1.Cursor?,world:NOPopulationWorld)
    case sharedEncounterHistory(before:NOSharedActivityV1.Cursor?,world:NOPopulationWorld,includeBreeding:Bool=false,includeInteractions:Bool=false,includeContacts:Bool=false,includeContactSpecies:Bool=false,includeNativeCapture:Bool=false)
    case sharedLayout(update:NOSharedLayoutV1.Update?,world:NOPopulationWorld)
    case sharedEventReplay(after:NOSharedEventReplayV1.Cursor?,world:NOPopulationWorld)
    case observeCamera(mode:String,uuid:String?,world:NOPopulationWorld)
    case observeCameraStatus(request:String,world:NOPopulationWorld)
    case world(NOWorlds.Command)
    case bootstrapPreview(NOOceanBootstrap.Config)
    case bootstrapConfirm(NOOceanBootstrap.Config, token: String, request: UUID)
    case clone(source: String, newID: String, name: String, revision: UInt32)
    case patch(NOSceneConfig, revision: UInt32)
    case save(NOSceneConfig, revision: UInt32)
    case importScene(NOSceneConfig, revision: UInt32)
    case preview(NOSceneConfig, revision: UInt32)
    case cancelPreview(revision: UInt32)
    case activate(String, revision: UInt32)
    case delete(String, revision: UInt32)
    case schedule([NOSceneScheduleEntry], revision: UInt32)

    var requiresBLE: Bool {
        switch self {
        case .sharedEnrollmentInfo,.sharedEnrollmentApply,.sharedEnrollmentSeal,.sharedEnrollmentInstall: true
        default: false
        }
    }

    var isMutation: Bool {
        switch self { case .sharedEnrollmentApply,.sharedEnrollmentSeal,.sharedEnrollmentInstall: return true; default: break }
        if case .population(let command) = self { return command.isMutation }
        if case .worldSetting(_,let frame,_) = self { return frame != nil }
        if case .sharedControl(let paused,_,_) = self { return paused != nil }
        if case .sharedLayout(let update,_) = self { return update != nil }
        if case .observeCamera = self { return true }
        if case .bootstrapConfirm = self { return true }
        if case .world(let command) = self { return command.isMutation }
        return expectedRevision != nil
    }

    var expectedRevision: UInt32? {
        switch self {
        case .list,.get,.export,.population,.bootstrapPreview,.bootstrapConfirm,.world,.worldSetting,.observeCamera,.observeCameraStatus,.sharedControl,.sharedEnrollmentInfo,.sharedEnrollmentApply,.sharedEnrollmentSeal,.sharedEnrollmentInstall,.sharedLifecycle,.sharedHistory,.sharedActivity,.sharedEncounterHistory,.sharedLayout,.sharedEventReplay: nil
        case .clone(_,_,_,let r),.patch(_,let r),.save(_,let r),.importScene(_,let r),.preview(_,let r),
             .cancelPreview(let r),.activate(_,let r),.delete(_,let r),.schedule(_,let r): r
        }
    }

    func encoded() throws -> Data {
        struct Patch: Encodable {
            var name: String?
            var visual: NOSceneConfig.Visual?
            var environment: NOSceneConfig.Environment?
            var rules: NOSceneConfig.Rules?
            var population: [String:Int]?
            var decorations: [NOSceneConfig.Decoration]?
            var schemaVersion: Int? = nil
            var ecology: NOSceneConfig.Ecology? = nil
            var microhabitat: NOSceneConfig.Microhabitat? = nil
        }
        struct Request: Encodable {
            let op: String
            var id: String? = nil
            var newId: String? = nil
            var name: String? = nil
            var revision: UInt32? = nil
            var patch: Patch? = nil
            var scene: NOSceneConfig? = nil
            var entries: [NOSceneScheduleEntry]? = nil
        }
        if expectedRevision == UInt32.max { throw NOSceneFailure.invalid }
        let request: Request
        switch self {
        case .population(let command): return try command.encoded()
        case .worldSetting(let kind,let frame,let world):
            guard ["ecology","mode","combat","balance","lifetime"].contains(kind),(frame == nil && world == nil) || (frame != nil && world?.valid == true) else { throw NOSceneFailure.invalid }
            var payload:[String:Any]=["op":"world_setting","kind":kind]
            if let frame,let world {
                payload["frame"]=frame.map { String(format:"%02x",$0) }.joined()
                payload["worldId"]=world.id;payload["worldEpoch"]=world.epoch
            }
            return try JSONSerialization.data(withJSONObject:payload,options:.sortedKeys)
        case .sharedEventReplay(let after,let world):
            guard world.valid,after?.valid != false else { throw NOSceneFailure.invalid }
            var payload:[String:Any]=["op":"shared_event_replay_v1","worldId":world.id,"worldEpoch":world.epoch]
            if let after { payload["after"]=["stream":after.stream,"sequence":after.sequence] }
            return try JSONSerialization.data(withJSONObject:payload,options:.sortedKeys)
        case .sharedLayout(let update,let world):
            guard world.valid else { throw NOSceneFailure.invalid }
            var payload:[String:Any]=["op":"shared_layout_v1","worldId":world.id,"worldEpoch":world.epoch]
            if let update {
                guard update.valid else { throw NOSceneFailure.invalid }
                payload["revision"]=update.revision.map { $0 as Any } ?? NSNull()
                payload["rosterRevision"]=update.rosterRevision
                payload["screens"]=update.screens.map { screen in
                    ["slot":screen.slot,"originMm":screen.geometry.originMm,"activeMm":screen.geometry.activeMm,
                     "bezelMm":screen.geometry.bezelMm,"pixels":screen.geometry.pixels] as [String:Any]
                }
            }
            return try JSONSerialization.data(withJSONObject:payload,options:.sortedKeys)
        case .sharedEncounterHistory(let before,let world,let includeBreeding,let includeInteractions,let includeContacts,let includeContactSpecies,let includeNativeCapture):
            guard world.valid,before?.valid != false,!includeContactSpecies || includeContacts, !includeNativeCapture || (includeContacts && includeContactSpecies) else { throw NOSceneFailure.invalid }
            var payload:[String:Any]=["op":"shared_encounter_history_v1","worldId":world.id,"worldEpoch":world.epoch]
            if includeBreeding { payload["includeBreeding"]=true }
            if includeInteractions { payload["includeInteractions"]=true }
            if includeContacts { payload["includeContacts"]=true }
            if includeContactSpecies { payload["includeContactSpecies"]=true }
            if includeNativeCapture { payload["includeNativeCapture"]=true }
            if let before { payload["before"]=["id":before.id,"issuedAt":before.issuedAt] }
            return try JSONSerialization.data(withJSONObject:payload,options:.sortedKeys)
        case .sharedActivity(let before,let world):
            guard world.valid,before?.valid != false else { throw NOSceneFailure.invalid }
            var payload:[String:Any]=["op":"shared_activity_v1","worldId":world.id,"worldEpoch":world.epoch]
            if let before { payload["before"]=["id":before.id,"issuedAt":before.issuedAt] }
            return try JSONSerialization.data(withJSONObject:payload,options:.sortedKeys)
        case .sharedHistory(let before,let world):
            guard world.valid,before?.valid != false else { throw NOSceneFailure.invalid }
            var payload:[String:Any]=["op":"shared_history_v1","worldId":world.id,"worldEpoch":world.epoch]
            if let before { payload["before"]=["id":before.id,"sourceHead":before.sourceHead] }
            return try JSONSerialization.data(withJSONObject:payload,options:.sortedKeys)
        case .sharedLifecycle(let id,let world):
            guard world.valid,NOSharedLifecycleV1.validHex(id) else { throw NOSceneFailure.invalid }
            return try JSONSerialization.data(withJSONObject:["op":"shared_lifecycle_v1","worldId":world.id,"worldEpoch":world.epoch,"id":id],options:.sortedKeys)
        case .sharedEnrollmentInfo(let world):
            guard world.valid else { throw NOSceneFailure.invalid }
            return try JSONSerialization.data(withJSONObject:["op":"shared_enrollment_info_v1","worldId":world.id,"worldEpoch":world.epoch],options:.sortedKeys)
        case .sharedEnrollmentApply(let owner,let revision,let certificates,let world):
            guard world.valid,NOSharedEnrollmentV1.hex(owner),
                  revision.map(NOSharedEnrollmentV1.hex) ?? true,
                  (1...4).contains(certificates.count),Set(certificates).count==certificates.count,
                  certificates.allSatisfy(NOSharedEnrollmentV1.certificate) else { throw NOSceneFailure.invalid }
            let payload:[String:Any]=["op":"shared_enrollment_apply_v1","worldId":world.id,"worldEpoch":world.epoch,
                "owner":owner,"expectedPolicyRevision":revision.map{$0 as Any} ?? NSNull(),"certificates":certificates]
            let data=try JSONSerialization.data(withJSONObject:payload,options:.sortedKeys)
            guard data.count<=16384 else { throw NOSceneFailure.invalid }
            return data
        case .sharedEnrollmentSeal(let owner,let revision,let parent,let choice,let world):
            guard world.valid,[owner,revision,parent].allSatisfy(NOSharedEnrollmentV1.hex),
                  choice.map(NOSharedEnrollmentV1.hex) ?? true else { throw NOSceneFailure.invalid }
            let payload:[String:Any]=["op":"shared_enrollment_recovery_seal_v1","worldId":world.id,"worldEpoch":world.epoch,
                "owner":owner,"expectedPolicyRevision":revision,"parent":parent,"choice":choice.map{$0 as Any} ?? NSNull()]
            return try JSONSerialization.data(withJSONObject:payload,options:.sortedKeys)
        case .sharedEnrollmentInstall(let owner,let revision,let certificate,let world):
            guard world.valid,[owner,revision].allSatisfy(NOSharedEnrollmentV1.hex),certificate.valid,
                  certificate.proposal.old.contains(owner) else { throw NOSceneFailure.invalid }
            let evidence=try JSONSerialization.jsonObject(with:JSONEncoder().encode(certificate))
            let payload:[String:Any]=["op":"shared_enrollment_recovery_install_v1","worldId":world.id,"worldEpoch":world.epoch,
                "owner":owner,"expectedPolicyRevision":revision,"certificate":evidence]
            let data=try JSONSerialization.data(withJSONObject:payload,options:.sortedKeys)
            guard data.count<=16384 else { throw NOSceneFailure.invalid }
            return data
        case .sharedControl(let paused,let revision,let world):
            guard world.valid,(paused==nil && revision==nil) || (paused != nil && revision.map({(0...2147483646).contains($0)})==true) else { throw NOSceneFailure.invalid }
            var payload:[String:Any]=["op":"shared_control_v1","worldId":world.id,"worldEpoch":world.epoch]
            if let paused,let revision { payload["paused"]=paused;payload["revision"]=revision }
            return try JSONSerialization.data(withJSONObject:payload,options:.sortedKeys)
        case .observeCameraStatus(let request,let world):
            guard world.valid,NOObserveCameraReceipt.validRequest(request) else { throw NOSceneFailure.invalid }
            return try JSONSerialization.data(withJSONObject:["op":"observe_camera_status_v1","worldId":world.id,"worldEpoch":world.epoch,"request":request],options:.sortedKeys)
        case .observeCamera(let mode,let uuid,let world):
            guard world.valid,["manual","auto","follow"].contains(mode),
                  mode=="follow" ? (uuid.map{NOLifeValidation.validID($0)} ?? false) : uuid==nil else { throw NOSceneFailure.invalid }
            var payload:[String:Any]=["op":"observe_camera_v1","worldId":world.id,"worldEpoch":world.epoch,"mode":mode]
            if let uuid { payload["uuid"]=uuid }
            return try JSONSerialization.data(withJSONObject:payload,options:.sortedKeys)
        case .world(let command): return try command.encoded()
        case .bootstrapPreview(let config): return try NOOceanBootstrap.encode(config:config,token:nil,request:nil)
        case .bootstrapConfirm(let config,let token,let request): return try NOOceanBootstrap.encode(config:config,token:token,request:request)
        case .list: request = .init(op:"list")
        case .get(let id): request = .init(op:"get",id:id)
        case .export(let id): request = .init(op:"export",id:id)
        case .clone(let source,let newID,let name,let revision):
            guard source != newID, NOSceneSchema.id(newID), !NOSceneSchema.presets.contains(newID), NOSceneSchema.name(name) else { throw NOSceneFailure.invalid }
            request = .init(op:"clone",id:source,newId:newID,name:name,revision:revision)
        case .patch(let config,let revision):
            try config.validate()
            guard !NOSceneSchema.presets.contains(config.id) else { throw NOSceneFailure.invalid }
            request = .init(op:"patch",id:config.id,revision:revision,
                            patch:.init(name:config.name,visual:config.visual,environment:config.environment,rules:config.rules,population:config.population,decorations:config.decorations,schemaVersion:config.schemaVersion==2 ? 2 : nil,ecology:config.ecology,microhabitat:config.microhabitat))
        case .save(let config,let revision):
            try config.validate()
            guard !NOSceneSchema.presets.contains(config.id) else { throw NOSceneFailure.invalid }
            request = .init(op:"save",revision:revision,scene:config)
        case .importScene(let config,let revision):
            try config.validate()
            guard !NOSceneSchema.presets.contains(config.id) else { throw NOSceneFailure.invalid }
            request = .init(op:"import",revision:revision,scene:config)
        case .preview(let config,let revision):
            try config.validate()
            // Renderer only consumes visual and decorations of preview. No ecology/rule changes.
            request = .init(op:"preview",id:config.id,revision:revision,
                            patch:.init(visual:config.visual,decorations:config.decorations))
        case .cancelPreview(let revision): request = .init(op:"cancel_preview",revision:revision)
        case .activate(let id,let revision): request = .init(op:"activate",id:id,revision:revision)
        case .delete(let id,let revision):
            guard !NOSceneSchema.presets.contains(id) else { throw NOSceneFailure.invalid }
            request = .init(op:"delete",id:id,revision:revision)
        case .schedule(let entries,let revision):
            try NOSceneCatalog.validateSchedule(entries)
            request = .init(op:"schedule",revision:revision,entries:entries.sorted{$0.minute < $1.minute})
        }
        if let id = request.id, !NOSceneSchema.id(id) { throw NOSceneFailure.invalid }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(request)
        guard (1...NOTransactionV1.maxCommand).contains(bytes.count) else { throw NOSceneFailure.invalid }
        return bytes
    }
}

nonisolated struct NOObserveCameraReceipt: Decodable, Sendable {
    let version:Int
    let worldId:String
    let worldEpoch:Int
    let request:String
    let queued:Bool
    static func validRequest(_ request:String)->Bool {
        request.utf8.count==32 && request.utf8.allSatisfy{(48...57).contains($0) || (97...102).contains($0)}
    }
    func validate(world:NOPopulationWorld) throws {
        guard version==1,queued,world.valid,world.id==worldId,world.epoch==worldEpoch,
              Self.validRequest(request) else { throw NOSceneFailure.uncertain }
    }
}
nonisolated struct NOObserveCameraStatus: Decodable, Sendable {
    let version:Int
    let worldId:String
    let worldEpoch:Int
    let request:String
    let rendered:Bool
    func validate(world:NOPopulationWorld,request expected:String) throws {
        guard version==1,world.valid,world.id==worldId,world.epoch==worldEpoch,request==expected,
              NOObserveCameraReceipt.validRequest(request) else { throw NOSceneFailure.uncertain }
    }
}
nonisolated struct NOWorldSettingReply: Decodable, Sendable {
    let worldId:String
    let worldEpoch:Int
    let status:String
    func decoded(expected:NOPopulationWorld?=nil) throws -> (Data,NOPopulationWorld) {
        let bytes=Array(status.utf8)
        guard let world=NOPopulationWorld.decode(id:worldId,epoch:worldEpoch),expected.map({$0==world}) ?? true,
              !bytes.isEmpty,bytes.count<=64,bytes.count%2==0,
              bytes.allSatisfy({(48...57).contains($0) || (97...102).contains($0)}) else { throw NOSceneFailure.uncertain }
        var data=Data()
        for i in stride(from:0,to:bytes.count,by:2) {
            guard let value=UInt8(String(decoding:bytes[i..<i+2],as:UTF8.self),radix:16) else { throw NOSceneFailure.invalid }
            data.append(value)
        }
        return (data,world)
    }
}
nonisolated struct NOTransactionReceipt: Sendable {
    let bytes: Data
    let revision: UInt32
}
nonisolated enum NOTransactionEndpoint: Equatable, Sendable {
    case device, scene
    var prefixes: [String] {
        switch self {
        case .device: ["8d7e0030","8d7e0031","8d7e0032","8d7e0033"]
        case .scene: ["8d7e0020","8d7e0021","8d7e0022","8d7e0023"]
        }
    }
    var fixedRevision: UInt32? { self == .device ? 0 : nil }
}
nonisolated enum NOSceneReceipt {
    static func check(_ actual: UInt32, expected: UInt32?) throws {
        if let expected {
            guard expected < UInt32.max, actual == expected + 1 else { throw NOSceneFailure.uncertain }
        }
    }
    static func checkJSON(_ json: UInt32, receipt: UInt32) throws {
        guard json == receipt else { throw NOSceneFailure.invalid }
    }
}


// The Scene framing/owner policy is reused; population revision is independent of scene revision.
nonisolated struct NOPopulationWorld: Codable, Equatable, Sendable {
    let id: String
    let epoch: Int
    static func decode(id:String?,epoch:Int?) -> Self? {
        guard let id,let epoch else { return nil }
        let value=Self(id:id,epoch:epoch)
        return value.valid ? value : nil
    }
    var valid: Bool {
        (id == "legacy" || UUID(uuidString:id)?.uuidString.lowercased() == id) && (0..<2147483647).contains(epoch)
    }
}
/// The recovery record stores no credentials and cannot be replayed as a write.
nonisolated struct NOPopulationPending: Codable, Equatable, Sendable {
    let device:UUID
    let ownerSlot:UInt8
    let request:UUID
    let world:NOPopulationWorld
    var valid:Bool { (1...4).contains(ownerSlot) && world.valid }
    var query:NOPopulationCommand { .receipt(request,world:world) }
}
nonisolated struct NOPopulationFilter: Encodable, Equatable, Sendable {
    var query:String=""
    var matchingIds:[String]=[]
    var availableOnly=false
    var favoritesOnly=false
    var shape:String=""
    var biome:String=""
    var valid:Bool {
        [query,shape,biome].allSatisfy{$0.unicodeScalars.count<=64 && $0.rangeOfCharacter(from:.controlCharacters)==nil}
        && matchingIds.count<=120 && Set(matchingIds).count==matchingIds.count && matchingIds.allSatisfy(NOSceneSchema.id)
    }
}
nonisolated enum NOPopulationCommand: Sendable {
    static func validCompanionName(_ name:String)->Bool {
        name.unicodeScalars.count<=32 && name==name.trimmingCharacters(in:.whitespacesAndNewlines) && name.rangeOfCharacter(from:.controlCharacters)==nil
    }
    case catalog, catalogPage(String), catalogSpecies(String), list(String), listPage(String, UUID)
    case catalogFilter(NOPopulationFilter,after:String?)
    case add(species: String,count: Int,revision: Int,request: UUID,world: NOPopulationWorld? = nil)
    case expand(additions:[String:Int],revision:Int,request:UUID,world:NOPopulationWorld)
    static func validExpansion(_ additions:[String:Int])->Bool {
        !additions.isEmpty && additions.count<=12 && additions.allSatisfy { NOSceneSchema.id($0.key) && (1...12).contains($0.value) } && additions.values.reduce(0,+)<=12
    }
    case remove(species: String,uuid: UUID,revision: Int,request: UUID,world: NOPopulationWorld? = nil)
    case habitatPolicy(String,revision: Int,request: UUID,world: NOPopulationWorld? = nil)
    case companion(species:String,uuid:UUID,name:String,favorite:Bool,protected:Bool,revision:Int,request:UUID,world:NOPopulationWorld)
    case receipt(UUID, world: NOPopulationWorld)
    var world: NOPopulationWorld? {
        switch self {
        case .add(_,_,_,_,let world),.remove(_,_,_,_,let world),.habitatPolicy(_,_,_,let world): return world
        case .receipt(_,let world),.companion(_,_,_,_,_,_,_,let world),.expand(_,_,_,let world): return world
        default: return nil
        }
    }
    var requestID: UUID? {
        switch self {
        case .add(_,_,_,let request,_),.remove(_,_,_,let request,_),.habitatPolicy(_,_,let request,_),.receipt(let request,_),.companion(_,_,_,_,_,_,let request,_),.expand(_,_,let request,_): return request
        default: return nil
        }
    }
    var isMutation: Bool {
        switch self { case .add,.remove,.habitatPolicy,.companion,.expand: true; default: false }
    }
    func encoded() throws -> Data {
        struct Request: Encodable {
            let op: String
            var speciesId: String? = nil
            var count: Int? = nil
            var additions:[String:Int]? = nil
            var revision: Int? = nil
            var request: String? = nil
            var uuid: String? = nil
            var after: String? = nil
            var filters:NOPopulationFilter? = nil
            var policy: String? = nil
            var name:String? = nil
            var favorite:Bool? = nil
            var protected:Bool? = nil
            var worldId: String? = nil
            var worldEpoch: Int? = nil
        }
        var value: Request
        switch self {
        case .catalog: value = .init(op:"population_catalog")
        case .catalogPage(let after):
            guard NOSceneSchema.id(after) else { throw NOSceneFailure.invalid }
            value = .init(op:"population_catalog",after:after)
        case .catalogSpecies(let id): value = .init(op:"population_catalog",speciesId:id)
        case .catalogFilter(let filters,let after):
            guard filters.valid,after.map(NOSceneSchema.id) ?? true else { throw NOSceneFailure.invalid }
            value = .init(op:"population_catalog",after:after,filters:filters)
        case .list(let id): value = .init(op:"population_list",speciesId:id)
        case .listPage(let id,let after): value = .init(op:"population_list",speciesId:id,after:after.uuidString.lowercased())
        case .add(let id,let count,let rev,let req,_):
            guard (1...12).contains(count) else { throw NOSceneFailure.invalid }
            value = .init(op:"population_add",speciesId:id,count:count,revision:rev,request:req.uuidString.lowercased())
        case .expand(let additions,let rev,let req,_):
            guard Self.validExpansion(additions) else { throw NOSceneFailure.invalid }
            value = .init(op:"population_expand",additions:additions,revision:rev,request:req.uuidString.lowercased())
        case .habitatPolicy(let policy,let rev,let req,_):
            guard NOPopulationReply.policies.contains(policy) else { throw NOSceneFailure.invalid }
            value = .init(op:"population_policy",revision:rev,request:req.uuidString.lowercased(),policy:policy)
        case .remove(let id,let uid,let rev,let req,_):
            value = .init(op:"population_remove",speciesId:id,revision:rev,request:req.uuidString.lowercased(),uuid:uid.uuidString.lowercased())
        case .companion(let id,let uid,let name,let favorite,let protected,let rev,let req,_):
            guard Self.validCompanionName(name) else { throw NOSceneFailure.invalid }
            value = .init(op:"population_companion",speciesId:id,revision:rev,request:req.uuidString.lowercased(),uuid:uid.uuidString.lowercased(),name:name,favorite:favorite,protected:protected)
        case .receipt(let request,_): value = .init(op:"population_receipt",request:request.uuidString.lowercased())
        }
        if let world {
            guard world.valid else { throw NOSceneFailure.invalid }
            value.worldId = world.id; value.worldEpoch = world.epoch
        }
        guard value.speciesId.map(NOSceneSchema.id) ?? true,
              value.revision.map({(0..<2147483647).contains($0)}) ?? true else { throw NOSceneFailure.invalid }
        return try JSONEncoder().encode(value)
    }
}
nonisolated struct NOHabitatDiagnostic: Decodable, Sendable {
    let reasons:[String]
    let risk:String
    let current:[String:Double]
    let ranges:[String:[Double]]
    func valid() -> Bool {
        reasons.count<=12 && Set(reasons).count==reasons.count && reasons.allSatisfy(NOSceneSchema.id) &&
        NOSceneSchema.id(risk) && current.count<=8 && current.values.allSatisfy({$0.isFinite && abs($0)<=11000}) &&
        ranges.count<=8 && ranges.values.allSatisfy({$0.count==2 && $0.allSatisfy({$0.isFinite && abs($0)<=11000}) && $0[0]<=$0[1]})
    }
}
nonisolated struct NOPopulationSpecies: Decodable, Sendable {
    let id: String
    let count: Int
    let available: Bool
    let managed: Bool
    let displayName: String?
    var habitatReason: String? = nil
    var habitatWarning: String? = nil
    var recommendedBiomes: [String]? = nil
    var habitatDiagnostic: NOHabitatDiagnostic? = nil
    var engineLoaded: Bool? = nil
    var favorite:Bool? = nil
    var shape:String? = nil
}
// Unknown or malformed optional cognition metadata must not invalidate
// the canonical population page or authorize any mutation.
nonisolated struct NOCognitionSummary: Decodable, Sendable {
    let version: Int
    let tier: String
    let evidence: String
    let enabled: Bool
    let recordCount: Int
    private enum CodingKeys: String, CodingKey { case version,tier,evidence,enabled,recordCount }
    init(from decoder: Decoder) throws {
        let c = try? decoder.container(keyedBy:CodingKeys.self)
        version = (try? c?.decode(Int.self,forKey:.version)) ?? 0
        tier = (try? c?.decode(String.self,forKey:.tier)) ?? ""
        evidence = (try? c?.decode(String.self,forKey:.evidence)) ?? ""
        enabled = (try? c?.decode(Bool.self,forKey:.enabled)) ?? false
        recordCount = (try? c?.decode(Int.self,forKey:.recordCount)) ?? -1
    }
    var supported: Bool {
        version == 1 && ["response_only","lightweight","advanced","independent","social","experience"].contains(tier) &&
        evidence == "game_approximation" && (0...8).contains(recordCount) && (tier != "response_only" || recordCount == 0)
    }
}
nonisolated struct NOPopulationIndividual: Decodable, Sendable {
    let uuid: UUID
    let sex: String
    let stage: String
    let age: Double
    let health: Double
    let energy: Double
    let satiety: Double
    let stress: Double
    let action: String
    var companionName:String? = nil
    var favorite:Bool? = nil
    var protected:Bool? = nil
    var cognition:NOCognitionSummary? = nil
}
// Additive SCALE capacity diagnostics. Exploration is not authorization to expand.
nonisolated struct NOPopulationCapacityV1: Decodable, Sendable {
    nonisolated struct Coordinates: Decodable, Sendable {
        let width: Int
        let height: Int
        let unit: String
    }
    let revision: Int
    let recommendedInitial: Int
    let initialCount: Int
    let runtimeLimit: Int
    let renderLimit: Int
    let residentCount: Int
    let visibleCount: Int
    let reservedBirths: Int
    let visitorLimit: Int
    var visitorCount: Int? = nil
    var lineageCount: Int? = nil
    var lineageLimit: Int? = nil
    var foodLimit: Int? = nil
    var individualCount:Int? = nil
    var proxyCount:Int? = nil
    var proxyGroups:[String:Int]? = nil
    var residentSlots:Int? = nil
    let available: Int
    let nativeExplorationMax: Int
    let expandedCapacityEnabled: Bool
    let worldCoordinates: Coordinates

    func valid(legacyAvailable: Int) -> Bool {
        // V1 is diagnostic-only until device-side capacity admission is certified.
        guard revision == 1 && recommendedInitial == 200 && runtimeLimit == 100 &&
        renderLimit == 100 && (0...runtimeLimit).contains(initialCount) &&
        (0...runtimeLimit).contains(residentCount) &&
        (0...residentCount).contains(visibleCount) &&
        (0...(runtimeLimit-residentCount)).contains(reservedBirths) &&
        visitorLimit == 0 && (0...(runtimeLimit-residentCount-reservedBirths)).contains(available) &&
        available == legacyAvailable && (0...1000).contains(nativeExplorationMax) &&
        !expandedCapacityEnabled && worldCoordinates.width == 1280 &&
        worldCoordinates.height == 720 && worldCoordinates.unit == "logicalPixel" else { return false }
        // Older capacityV1 devices omit the additive audit fields.
        guard visitorCount.map({$0 == 0}) ?? true, foodLimit.map({$0 == 180}) ?? true,
              (lineageCount == nil) == (lineageLimit == nil) else { return false }
        let classification=[individualCount,proxyCount,residentSlots]
        if classification.contains(where:{$0 != nil}) || proxyGroups != nil {
            guard let individualCount,let proxyCount,let residentSlots,let proxyGroups,
                  residentSlots==residentCount,(0...residentCount).contains(individualCount),
                  proxyCount==residentCount-individualCount,
                  Set(proxyGroups.keys).isSubset(of:["phyto","zoo","krill","seaweed","forage","benthos"]),
                  proxyGroups.values.allSatisfy({$0>0 && $0<=residentCount}),
                  proxyGroups.values.reduce(0,+)==proxyCount else { return false }
        }
        if let count = lineageCount, let limit = lineageLimit {
            guard limit == 4096, (residentCount...limit).contains(count),
                  reservedBirths <= limit - count else { return false }
            return available == min(runtimeLimit-residentCount-reservedBirths,limit-count-reservedBirths)
        }
        return true
    }
}
nonisolated struct NOPopulationReply: Decodable, Sendable {
    let ok: Bool
    let error: String?
    let revision: Int?
    let capacity: Int?
    var capacityV1: NOPopulationCapacityV1? = nil
    let species: [NOPopulationSpecies]?
    let individuals: [NOPopulationIndividual]?
    let affected: [UUID]?
    let next: String?
    var worldId: String? = nil
    var worldEpoch: Int? = nil
    var world: NOPopulationWorld? {
        guard let worldId,let worldEpoch else { return nil }
        return .init(id:worldId,epoch:worldEpoch)
    }
    var habitatPolicy: String? = nil
    var habitatBiome: String? = nil
    var habitatTemperature: Double? = nil
    // All live species, not just the current catalog page. Counts are an advisory snapshot.
    var policyImpact: [String:[String:Int]]? = nil
    static let policies: Set<String> = ["strict","free","fantasy"]
    static let reasons: Set<String> = ["ok","species_unavailable","region_mismatch","surface_required","light_required","custom_habitat","temperature_low","temperature_high","salinity_low","salinity_high","depth_mismatch","regional_world_required","catalog_unavailable","initialize_world_first"]
    func validate(for command: NOPopulationCommand) throws {
        guard ok else { return }
        guard (worldId == nil) == (worldEpoch == nil),world.map({$0.valid}) ?? true else { throw NOSceneFailure.invalid }
        if let expected = command.world,world != expected { throw NOSceneFailure.uncertain }
        guard let revision,(0..<2147483647).contains(revision) else { throw NOSceneFailure.invalid }
        switch command {
        case .catalog,.catalogPage,.catalogSpecies,.catalogFilter:
            if case .catalogSpecies(let id)=command {
                guard next==nil,(species?.count ?? 0)<=1,species?.allSatisfy({$0.id==id}) == true else { throw NOSceneFailure.invalid }
            }
            guard habitatPolicy.map(Self.policies.contains) ?? true,
                  habitatBiome.map(NOFoodWebPage.biomes.contains) ?? true,
                  habitatTemperature.map({$0.isFinite && (-2...40).contains($0)}) ?? true,
                  policyImpact.map({ impact in
                      Set(impact.keys)==Self.policies && impact.values.allSatisfy { row in
                          row.count<=100 && row.keys.allSatisfy(NOSceneSchema.id) && row.values.allSatisfy { (1...100).contains($0) } && row.values.reduce(0,+)<=100
                      }
                  }) ?? true,
                  let capacity,(0...100).contains(capacity),capacityV1.map({$0.valid(legacyAvailable:capacity)}) ?? true,
                  let species,species.count <= 12,
                  next.map({ $0 == species.last?.id && NOSceneSchema.id($0) }) ?? true,
                  Set(species.map(\.id)).count == species.count,
                  species.allSatisfy({NOSceneSchema.id($0.id) && (0...100).contains($0.count) && ($0.displayName.map { (1...60).contains($0.unicodeScalars.count) && $0.rangeOfCharacter(from:.controlCharacters) == nil } ?? true)}),
                  species.allSatisfy({ item in
                      (item.habitatReason.map { NOSceneSchema.id($0) && (($0 == "ok") == item.available) } ?? true) &&
                      (item.habitatWarning.map { item.available && NOSceneSchema.id($0) && $0 != "ok" } ?? true) &&
                      (item.habitatDiagnostic.map { $0.valid() } ?? true) &&
                      (item.recommendedBiomes.map { $0.count <= 15 && Set($0).count == $0.count && $0.allSatisfy(NOFoodWebPage.biomes.contains) } ?? true)
                  }),
                  species.reduce(0,{$0+$1.count}) <= 100 else { throw NOSceneFailure.invalid }
        case .list,.listPage:
            guard let individuals,individuals.count <= 8,Set(individuals.map(\.uuid)).count == individuals.count,
                  next.map({ UUID(uuidString:$0) == individuals.last?.uuid && UUID(uuidString:$0) != nil }) ?? true,
                  individuals.allSatisfy({ $0.age.isFinite && $0.age >= 0 &&
                      [$0.health,$0.energy,$0.satiety,$0.stress].allSatisfy({(0...100).contains($0)}) && ($0.companionName.map(NOPopulationCommand.validCompanionName) ?? true) })
            else { throw NOSceneFailure.invalid }
        case .add(_,let n,let old,_,_):
            guard revision == old+1,let affected,affected.count == n,Set(affected).count == n else { throw NOSceneFailure.uncertain }
        case .expand(let additions,let old,_,_):
            guard NOPopulationCommand.validExpansion(additions),revision==old+1,let affected,affected.count==additions.values.reduce(0,+),Set(affected).count==affected.count else { throw NOSceneFailure.uncertain }
        case .habitatPolicy(let policy,let old,_,_):
            guard revision == old+1,habitatPolicy == policy,affected == [] else { throw NOSceneFailure.uncertain }
        case .receipt:
            guard let affected,affected.count <= 12,Set(affected).count == affected.count else { throw NOSceneFailure.invalid }
        case .remove(_,let id,let old,_,_),.companion(_,let id,_,_,_,let old,_,_):
            guard revision == old+1,affected == [id] else { throw NOSceneFailure.uncertain }
        }
    }
}


nonisolated struct NOSharedControlV1: Decodable, Sendable {
    struct Escrow: Decodable, Sendable {
        struct ResourceCounts: Decodable, Sendable {
            let pending:Int
            let delivered:Int
            let refunded:Int
            let unverified:Int
            func valid(limit:Int) -> Bool {
                [pending,delivered,refunded,unverified].allSatisfy { (0...limit).contains($0) } &&
                    unverified<=pending && pending+delivered+refunded<=limit
            }
        }
        struct Departure: Decodable, Sendable {
            let id:String
            let subject:UUID
            let species:String
            let generation:Int
            let sourceHead:Int
            var valid:Bool { NOSharedLifecycleV1.validHex(id) && (1...128).contains(species.utf8.count) &&
                (0...2147483645).contains(generation) && sourceHead>0 }
        }
        struct ContactCounts: Decodable, Sendable {
            let pending:Int
            let confirmedHits:Int
            let confirmedMisses:Int
            let unverified:Int
            let unknownExpired:Int?
            var valid:Bool {
                [pending,confirmedHits,confirmedMisses,unverified,unknownExpired ?? 0].allSatisfy { (0...2147483647).contains($0) } && unverified<=pending
            }
        }
        let recentExports:[Departure]?
        let carcassTransfers:ResourceCounts?
        let contactBreakdown:ContactCounts?
        let available:Bool
        let pendingExports:Int?
        let verifiedDeliveries:Int?
        let refundedExports:Int?
        let unverifiedReceipts:Int?
        let historyCapacity:Int?
        let retainedResourceEvents:Int?
        let retainedResidentEvents:Int?
        let resourceBreakdown:[String:ResourceCounts]?
        let peerBreakdown:[String:ResourceCounts]?
        var valid:Bool {
            if !available {
                return pendingExports==nil && verifiedDeliveries==nil && refundedExports==nil &&
                    unverifiedReceipts==nil && historyCapacity==nil && retainedResourceEvents==nil && retainedResidentEvents==nil && resourceBreakdown==nil && peerBreakdown==nil && recentExports==nil && carcassTransfers==nil && contactBreakdown==nil
            }
            guard (historyCapacity==nil)==(resourceBreakdown==nil),contactBreakdown?.valid != false else { return false }
            let activeLimit=historyCapacity ?? 128
            guard (128...8320).contains(activeLimit), retainedResourceEvents==nil || resourceBreakdown != nil else { return false }
            let resourceLimit=retainedResourceEvents ?? 8192
            let residentLimit=retainedResidentEvents ?? 128
            guard (0...2147483647).contains(resourceLimit), (0...2147483647).contains(residentLimit) else { return false }
            let limit=(retainedResourceEvents == nil && retainedResidentEvents == nil) ? activeLimit : (resourceBreakdown == nil ? 0 : resourceLimit)+residentLimit
            guard let pendingExports,let verifiedDeliveries,let refundedExports,let unverifiedReceipts,
                  [pendingExports,verifiedDeliveries,refundedExports,unverifiedReceipts].allSatisfy({(0...limit).contains($0)}),
                  unverifiedReceipts<=pendingExports,pendingExports+verifiedDeliveries+refundedExports<=limit else { return false }
            if let recentExports {
                guard recentExports.count<=min(6,verifiedDeliveries),
                      Set(recentExports.map { $0.id }).count==recentExports.count,
                      Set(recentExports.map { $0.subject }).count==recentExports.count,
                      recentExports.allSatisfy({$0.valid}) else { return false }
            }
            if let carcassTransfers {
                guard let organic=resourceBreakdown?["organic"],carcassTransfers.valid(limit:resourceLimit),
                      carcassTransfers.pending<=organic.pending,carcassTransfers.delivered<=organic.delivered,
                      carcassTransfers.refunded<=organic.refunded,carcassTransfers.unverified<=organic.unverified else { return false }
            }
            if let peerBreakdown {
                let hex=CharacterSet(charactersIn:"0123456789abcdef")
                guard peerBreakdown.count<=5,
                      peerBreakdown.keys.filter({$0 != "retained-other"}).count<=4,
                      peerBreakdown.keys.allSatisfy({$0=="retained-other" || ($0.utf8.count==64 && $0.unicodeScalars.allSatisfy { hex.contains($0) })}),
                      peerBreakdown.values.allSatisfy({$0.valid(limit:limit)}) else { return false }
                let peers=peerBreakdown.values.reduce((pending:0,delivered:0,refunded:0,unverified:0)) { a,b in
                    (a.pending+b.pending,a.delivered+b.delivered,a.refunded+b.refunded,a.unverified+b.unverified)
                }
                guard peers.pending==pendingExports,peers.delivered==verifiedDeliveries,
                      peers.refunded==refundedExports,peers.unverified==unverifiedReceipts else { return false }
            }
            guard let resourceBreakdown else { return pendingExports+verifiedDeliveries+refundedExports<=residentLimit }
            guard Set(resourceBreakdown.keys)==Set(["stock","organic","mineral"]),
                  resourceBreakdown.values.allSatisfy({ $0.valid(limit:resourceLimit) }) else { return false }
            let totals=resourceBreakdown.values.reduce((pending:0,delivered:0,refunded:0,unverified:0)) { a,b in
                (a.pending+b.pending,a.delivered+b.delivered,a.refunded+b.refunded,a.unverified+b.unverified)
            }
            return totals.pending<=pendingExports && totals.delivered<=verifiedDeliveries &&
                totals.refunded<=refundedExports && totals.unverified<=unverifiedReceipts &&
                totals.pending+totals.delivered+totals.refunded<=resourceLimit &&
                (pendingExports-totals.pending)+(verifiedDeliveries-totals.delivered)+(refundedExports-totals.refunded)<=residentLimit
        }
    }
    let version:Int
    let paused:Bool
    let revision:Int
    let worldId:String
    let worldEpoch:Int
    let ecologyWrites:Bool
    let escrow:Escrow?
    func validate(world:NOPopulationWorld) throws {
        guard version==1,!ecologyWrites,world.valid,world.id==worldId,world.epoch==worldEpoch,
              (0...2147483646).contains(revision),escrow?.valid != false else { throw NOSceneFailure.invalid }
    }
}


nonisolated struct NOSharedLifecycleV1: Decodable,Sendable {
    struct Death: Decodable,Sendable {
        let at:Double
        let age:Double
        let cause:String
        var valid:Bool { at.isFinite && age.isFinite && at>=0 && age>=0 && (1...64).contains(cause.utf8.count) }
    }
    let version:Int
    let worldId:String
    let worldEpoch:Int
    let id:String
    let ecologyWrites:Bool
    let available:Bool
    let subject:UUID?
    let generation:Int?
    let state:String?
    let death:Death?
    static func validHex(_ s:String)->Bool {
        s.utf8.count==64 && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    func validate(world:NOPopulationWorld,departure:NOSharedControlV1.Escrow.Departure) throws {
        guard version==1,world.valid,worldId==world.id,worldEpoch==world.epoch,
              id==departure.id,Self.validHex(id),!ecologyWrites else { throw NOSceneFailure.invalid }
        if !available {
            guard subject==nil,generation==nil,state==nil,death==nil else { throw NOSceneFailure.invalid }
            return
        }
        guard subject==departure.subject,generation==departure.generation,
              let state,["alive","dead","departed","superseded","unknown"].contains(state),
              state=="dead" ? death?.valid==true : death==nil else { throw NOSceneFailure.invalid }
    }
}


nonisolated struct NOSharedHistoryV1: Decodable,Sendable {
    struct Cursor: Decodable,Sendable,Equatable {
        let id:String
        let sourceHead:Int
        var valid:Bool { NOSharedLifecycleV1.validHex(id) && (1...9007199254740991).contains(sourceHead) }
        func precedes(_ other:Cursor)->Bool {
            sourceHead>other.sourceHead || (sourceHead==other.sourceHead && id<other.id)
        }
    }
    let version:Int
    let worldId:String
    let worldEpoch:Int
    let ecologyWrites:Bool
    let available:Bool
    let departures:[NOSharedControlV1.Escrow.Departure]?
    let next:Cursor?
    func validate(world:NOPopulationWorld,before:Cursor?) throws {
        guard version==1,world.valid,worldId==world.id,worldEpoch==world.epoch,!ecologyWrites,before?.valid != false else { throw NOSceneFailure.invalid }
        if !available {
            guard departures==nil,next==nil else { throw NOSceneFailure.invalid }
            return
        }
        guard let departures,departures.count<=6,departures.allSatisfy({$0.valid}),
              Set(departures.map { $0.id }).count==departures.count,
              Set(departures.map { $0.subject }).count==departures.count else { throw NOSceneFailure.invalid }
        let keys=departures.map { Cursor(id:$0.id,sourceHead:$0.sourceHead) }
        var previous=before
        for key in keys {
            guard key.valid,previous?.precedes(key) != false else { throw NOSceneFailure.invalid }
            previous=key
        }
        if let next {
            guard next.valid,departures.count==6,next==keys.last else { throw NOSceneFailure.invalid }
        }
    }
}


/// Committed local transaction history. Offer time is not completion time;
/// the keyset is not a push subscription cursor or current ownership proof.
nonisolated struct NOSharedActivityV1: Decodable,Sendable {
    struct Cursor: Decodable,Sendable,Equatable {
        let id:String
        let issuedAt:Double
        var valid:Bool { NOSharedLifecycleV1.validHex(id) && issuedAt.isFinite && (0...253402300799).contains(issuedAt) }
        func precedes(_ other:Cursor)->Bool {
            issuedAt>other.issuedAt || (issuedAt==other.issuedAt && id<other.id)
        }
    }
    struct Event: Decodable,Sendable {
        struct Resident: Decodable,Sendable {
            let subject:UUID
            let species:String
            let generation:Int
        }
        struct Resource: Decodable,Sendable {
            struct CaptureShare: Decodable,Sendable {
                let planRequest:String
                let shareId:String
                let actionId:String
                let actor:UUID
                let victim:UUID
                var valid:Bool {
                    NOSharedLifecycleV1.validHex(planRequest) && NOSharedLifecycleV1.validHex(shareId) &&
                    NOSharedLifecycleV1.validHex(actionId) && actor != victim
                }
            }
            let kind:String
            let mass:Double
            let captureShare:CaptureShare?
        }
        let id:String
        let request:String
        let kind:String
        let peer:String
        let issuedAt:Double
        let resident:Resident?
        let resource:Resource?
        let mother:UUID?
        let offspring:UUID?
        let encounterTarget:UUID?
        let contactPurpose:String?
        let contactRole:String?
        let contactTargetSpecies:String?
        struct CooperativeDetail: Decodable,Sendable {
            struct Share: Decodable,Sendable {
                let shareId:String
                let actor:UUID
                let owner:String
                let units:Int
                let status:String
                var valid:Bool {
                    NOSharedLifecycleV1.validHex(shareId) && NOSharedLifecycleV1.validHex(owner) &&
                    (0...25_000_000).contains(units) &&
                    (units==0 ? status=="no_allocation" : ["reserved","in_transit","settled","refunded","unavailable"].contains(status))
                }
            }
            let planRequest:String
            let aggregate:String
            let shares:[Share]
            var valid:Bool {
                NOSharedLifecycleV1.validHex(planRequest) && NOSharedLifecycleV1.validHex(aggregate) &&
                (1...15).contains(shares.count) && shares.allSatisfy { $0.valid } &&
                Set(shares.map(\.shareId)).count==shares.count && Set(shares.map(\.actor)).count==shares.count &&
                shares.reduce(0) { $0+$1.units }<=25_000_000
            }
        }
        struct DefenseResult: Decodable,Sendable {
            struct Contribution: Decodable,Sendable {
                let subject:UUID
                let units:Int
            }
            struct LocalCounter: Decodable,Sendable {
                let subject:UUID
                let before:Double
                let after:Double
            }
            let protected:UUID
            let threat:UUID
            let contributions:[Contribution]
            let counterState:String
            let counter:LocalCounter?
            var units:Int { contributions.reduce(0) { $0+$1.units } }
            var valid:Bool {
                guard protected != threat, (1...3).contains(contributions.count),
                    contributions.allSatisfy({ (0...22_400_000).contains($0.units) && $0.subject != protected && $0.subject != threat }),
                    Set(contributions.map(\.subject)).count==contributions.count,units<=22_400_000 else { return false }
                switch counterState {
                case "applied":
                    guard let counter,counter.subject==threat,counter.before.isFinite,counter.after.isFinite,
                        (0...100).contains(counter.before),(0...counter.before).contains(counter.after) else { return false }
                    return abs(counter.after-max(min(counter.before,45),counter.before-min(4,Double(units)/2_000_000)))<=0.000001
                case "remote_unexecuted","not_requested": return counter==nil
                default:return false
                }
            }
        }
        struct CounterResult: Decodable,Sendable {
            let aggregate:String
            let subject:UUID
            let owner:String
            let scope:String
            let authorization:String
            let units:Int
            let issuedAt:Double
            let expiresAt:Double
            let at:Double
            let status:String
            let before:Double?
            let after:Double?
            var valid:Bool {
                guard [aggregate,owner,scope,authorization].allSatisfy({ NOSharedLifecycleV1.validHex($0) }),
                    (0...22_400_000).contains(units),issuedAt.isFinite,expiresAt.isFinite,at.isFinite,
                    issuedAt>=0,at>=issuedAt,expiresAt==issuedAt+120 else { return false }
                switch status {
                case "applied":
                    guard at<expiresAt,let before,let after,before.isFinite,after.isFinite,
                        (0.001...100).contains(before),(0...before).contains(after) else { return false }
                    return abs(after-max(min(before,45),before-min(4,Double(units)/2_000_000)))<=0.000001
                case "expired": return at>=expiresAt && before==nil && after==nil
                case "unavailable": return at<expiresAt && before==nil && after==nil
                case "legacy_unconfirmed": return at==issuedAt && before==nil && after==nil
                default:return false
                }
            }
        }
        let nativeOutcome:String?
        let cooperativeDetail:CooperativeDetail?
        let defenseResult:DefenseResult?
        let counterResult:CounterResult?
        var isIndependentContact:Bool { ["contact_attempted","contact_hit","contact_miss"].contains(kind) }
        var isExtendedInteraction:Bool { ["resident_defended","resident_school_joined","resident_territory_won","resident_territory_lost"].contains(kind) }
        var cursor:Cursor { .init(id:id,issuedAt:issuedAt) }
        var valid:Bool {
            guard cursor.valid,NOSharedLifecycleV1.validHex(request),NOSharedLifecycleV1.validHex(peer) else { return false }
            if let defense=defenseResult {
                guard defense.valid,isIndependentContact,["capture","guard"].contains(contactPurpose ?? ""),kind=="contact_hit",
                    defense.protected==encounterTarget,["injured","killed"].contains(nativeOutcome ?? "") else { return false }
                if let counter=counterResult {
                    guard counter.valid,defense.counterState=="remote_unexecuted",counter.subject==defense.threat,
                        counter.units==defense.units,cooperativeDetail?.aggregate==nil || cooperativeDetail?.aggregate==counter.aggregate,
                        contactRole != "source" || (resident?.subject==counter.subject && contactPurpose=="capture") else { return false }
                }
            } else if counterResult != nil { return false }
            if let detail=cooperativeDetail {
                guard detail.valid, detail.planRequest==request, contactPurpose=="capture",contactRole=="target",
                    let nativeOutcome, ["injured","killed","not_executed"].contains(nativeOutcome),
                    let resident,detail.shares.contains(where:{$0.actor==resident.subject && $0.owner==peer}),
                    let encounterTarget,detail.shares.allSatisfy({$0.actor != encounterTarget}),
                    nativeOutcome=="killed" || detail.shares.allSatisfy({$0.units==0}) else { return false }
            }
            let breeding=["resident_conception","resident_birth","resident_brood_loss"].contains(kind)
            if breeding {
                guard let resident,let mother,mother != resident.subject else { return false }
                if kind=="resident_birth" {
                    guard let offspring,offspring != resident.subject,offspring != mother else { return false }
                } else if offspring != nil { return false }
            } else if mother != nil || offspring != nil { return false }
            if isExtendedInteraction || isIndependentContact {
                guard let resident,let encounterTarget,encounterTarget != resident.subject else { return false }
            } else if encounterTarget != nil { return false }
            if isIndependentContact {
                guard let resident,resource==nil,resident.generation==0,let contactPurpose,let contactRole,
                      ["pursuit","defense","capture","guard"].contains(contactPurpose),["source","target"].contains(contactRole),
                      kind != "contact_attempted" || contactRole=="source" else { return false }
                if contactPurpose=="capture" || contactPurpose=="guard" {
                    guard let nativeOutcome,["unconfirmed","not_admitted","not_executed","injured","killed"].contains(nativeOutcome),
                          resident.species==(contactPurpose=="guard" ? "humpback_whale":"orca"),contactTargetSpecies != nil,
                          contactPurpose != "guard" || contactRole=="source" else { return false }
                    if kind=="contact_miss" { guard ["not_admitted","not_executed"].contains(nativeOutcome) else { return false } }
                    else if kind=="contact_attempted" { guard nativeOutcome=="unconfirmed" else { return false } }
                    else { guard ["unconfirmed","injured","killed"].contains(nativeOutcome) else { return false } }
                } else if nativeOutcome != nil { return false }
                guard let targetSpecies=contactTargetSpecies else {
                    return resident.species==(contactPurpose=="pursuit" ? "orca":"humpback_whale")
                }
                if contactPurpose=="defense" { return resident.species=="humpback_whale" && targetSpecies=="orca" }
                let sharks:Set<String> = ["shark","tiger_shark","greenland_shark"]
                let turtles:Set<String> = ["sea_turtle","green_sea_turtle","hawksbill_turtle"]
                let pinnipeds:Set<String> = ["seal","gray_seal","harp_seal","ringed_seal","bearded_seal","hooded_seal",
                    "hawaiian_monk_seal","leopard_seal","crabeater_seal","weddell_seal","southern_elephant_seal","california_sea_lion"]
                if contactPurpose=="capture" || contactPurpose=="guard" { return pinnipeds.contains(targetSpecies) }
                if resident.species=="orca" { return pinnipeds.contains(targetSpecies) || sharks.contains(targetSpecies) || turtles.contains(targetSpecies) }
                return sharks.contains(resident.species) && (pinnipeds.contains(targetSpecies) || turtles.contains(targetSpecies))
            }
            guard contactPurpose==nil,contactRole==nil,contactTargetSpecies==nil,nativeOutcome==nil else { return false }
            switch kind {
            case "resident_export","resident_import","resident_delivery","resident_refusal","resident_refund",
                 "resident_encounter","resident_injured","resident_killed","resident_courtship","resident_conception","resident_birth","resident_brood_loss",
                 "resident_defended","resident_school_joined","resident_territory_won","resident_territory_lost":
                guard let resident,resource==nil,(0...2147483646).contains(resident.generation) else { return false }
                return (1...64).contains(resident.species.utf8.count) && resident.species.utf8.allSatisfy {
                    (97...122).contains($0) || (48...57).contains($0) || $0==95
                }
            case "resource_debit","resource_credit","resource_settle","resource_cancel","resource_refuse","resource_refund":
                guard let resource,resident==nil else { return false }
                if let share=resource.captureShare {
                    guard resource.kind=="organic",share.valid else { return false }
                }
                return ["stock","organic","mineral"].contains(resource.kind) && resource.mass.isFinite && resource.mass>0 && resource.mass<=1e9
            default: return false
            }
        }
    }
    let version:Int
    let worldId:String
    let worldEpoch:Int
    let ecologyWrites:Bool
    let available:Bool
    let events:[Event]?
    let next:Cursor?
    func validate(world:NOPopulationWorld,before:Cursor?) throws {
        guard version==1,world.valid,worldId==world.id,worldEpoch==world.epoch,!ecologyWrites,before?.valid != false else { throw NOSceneFailure.invalid }
        if !available {
            guard events==nil,next==nil else { throw NOSceneFailure.invalid }
            return
        }
        guard let events,events.count<=6,events.allSatisfy({$0.valid}),
              Set(events.map(\.id)).count==events.count else { throw NOSceneFailure.invalid }
        var previous=before
        for event in events {
            guard previous?.precedes(event.cursor) != false else { throw NOSceneFailure.invalid }
            previous=event.cursor
        }
        if let next {
            guard events.count==6,next==events.last?.cursor else { throw NOSceneFailure.invalid }
        }
    }
}


/// Owner-local measured screen geometry; never an ecology or trust update.
nonisolated struct NOSharedLayoutV1: Decodable,Sendable {
    struct Geometry: Codable,Sendable,Equatable {
        let originMm:[Int]
        let activeMm:[Int]
        let bezelMm:[Int]
        let pixels:[Int]
        var valid:Bool {
            func inRange(_ a:[Int],_ n:Int,_ range:ClosedRange<Int>)->Bool {
                a.count==n && a.allSatisfy { range.contains($0) }
            }
            guard inRange(originMm,2,-10000...10000),inRange(activeMm,2,20...2000),
                  inRange(bezelMm,4,0...100),inRange(pixels,2,160...8192) else { return false }
            let ratio=(Double(pixels[0])/Double(pixels[1]))/(Double(activeMm[0])/Double(activeMm[1]))
            return abs(ratio-1)<=0.05
        }
    }
    struct Screen: Decodable,Sendable {
        let slot:String
        let local:Bool
        let geometry:Geometry?
    }
    struct Edit: Sendable {
        let slot:String
        let geometry:Geometry
    }
    struct Update: Sendable {
        let revision:String?
        let rosterRevision:String
        let screens:[Edit]
        var valid:Bool {
            guard revision.map(NOSharedLifecycleV1.validHex) != false,NOSharedLifecycleV1.validHex(rosterRevision),
                  (2...5).contains(screens.count),Set(screens.map(\.slot)).count==screens.count else { return false }
            return screens.allSatisfy { NOSharedLifecycleV1.validHex($0.slot) && $0.geometry.valid }
        }
    }
    let version:Int
    let worldId:String
    let worldEpoch:Int
    let ecologyWrites:Bool
    let rosterRevision:String
    let revision:String?
    let screens:[Screen]
    func validate(world:NOPopulationWorld) throws {
        guard version==1,world.valid,worldId==world.id,worldEpoch==world.epoch,!ecologyWrites,
              NOSharedLifecycleV1.validHex(rosterRevision),revision.map(NOSharedLifecycleV1.validHex) != false,
              (2...5).contains(screens.count),screens.filter({$0.local}).count==1,
              Set(screens.map(\.slot)).count==screens.count,
              screens.allSatisfy({NOSharedLifecycleV1.validHex($0.slot) && $0.geometry?.valid != false})
        else { throw NOSceneFailure.invalid }
    }
}


/// Durable sampled observation replay, not authoritative ecological events.
nonisolated struct NOSharedEventReplayV1: Decodable,Sendable {
    struct Cursor: Decodable,Sendable,Equatable {
        let stream:String
        let sequence:Int
        var valid:Bool {
            stream.utf8.count==32 && stream.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
            && (0...9007199254740991).contains(sequence)
        }
    }
    struct Event: Decodable,Sendable {
        let id:String
        let sequence:Int
        let kind:String
        let before:Int
        let after:Int
        let sampledAt:Double
        var valid:Bool {
            let limit=["layout_changed","observation_gap"].contains(kind) ? 1 : 4
            return NOSharedLifecycleV1.validHex(id) && (1...9007199254740991).contains(sequence)
                && ["members_changed","regions_changed","layout_changed","observation_gap"].contains(kind)
                && sampledAt.isFinite && sampledAt>0 && (0...limit).contains(before) && (0...limit).contains(after)
                && (kind != "observation_gap" || (before==0 && after==1))
        }
    }
    let version:Int
    let worldId:String
    let worldEpoch:Int
    let ecologyWrites:Bool
    let available:Bool
    let stream:String?
    let events:[Event]?
    let cursor:Cursor?
    let head:Int?
    let reset:Bool?
    let truncated:Bool?
    let more:Bool?
    func validate(world:NOPopulationWorld,after:Cursor?) throws {
        guard version==1,world.valid,worldId==world.id,worldEpoch==world.epoch,!ecologyWrites,after?.valid != false else { throw NOSceneFailure.invalid }
        if !available {
            guard stream==nil,events==nil,cursor==nil,head==nil,reset==nil,truncated==nil,more==nil else { throw NOSceneFailure.invalid }
            return
        }
        guard let stream,let events,let cursor,let head,let reset,let truncated,let more,
              cursor.valid,cursor.stream==stream,(cursor.sequence...9007199254740991).contains(head),
              reset==(after.map{$0.stream != stream} ?? false),more==(cursor.sequence<head),
              events.count<=16,events.allSatisfy({$0.valid}),Set(events.map(\.id)).count==events.count else { throw NOSceneFailure.invalid }
        if let first=events.first {
            guard events.last?.sequence==cursor.sequence else { throw NOSceneFailure.invalid }
            for (index,event) in events.enumerated() {
                guard event.sequence==first.sequence+index else { throw NOSceneFailure.invalid }
            }
            if let after,!reset {
                guard first.sequence>after.sequence,
                      truncated || first.sequence==after.sequence+1 else { throw NOSceneFailure.invalid }
            } else if !truncated && first.sequence != 1 { throw NOSceneFailure.invalid }
        } else {
            guard !more,!truncated,cursor.sequence==(reset ? 0 : after?.sequence ?? 0) else { throw NOSceneFailure.invalid }
        }
        if more && events.count != 16 { throw NOSceneFailure.invalid }
    }
}
