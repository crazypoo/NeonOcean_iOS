import Foundation
import CryptoKit
import Security

/// Closed read-only command set. No arbitrary JSON or mutation API.
nonisolated enum NODeviceCommand: Sendable {
    case info, status, diagnostics, sharedStatus
    case worldDelta(NOWorldDelta.Cursor?)
    case scaleRoster(offset:Int,limit:Int,stamp:NOScaleRosterPage.Stamp?)
    case bootstrapStatus, oceanCatalog, oceanBiomes(String), worldList
    case scienceStatus, scienceSources
    case scienceEvidence(speciesId:String?)
    case scienceCandidates(speciesId:String?, status:String?)
    case scienceKnowledge(speciesId:String?, kind:String?, limit:Int)
    case sciencePackStatus
    case scienceAutoStatus, scienceAutoSources
    case scienceAutoKnowledge(speciesId:String?, kind:String?, limit:Int)
    case scienceAutoCandidates(speciesId:String?, state:String?, limit:Int)
    case scienceAutoSync
    case meshStatus, meshAnnounce, meshContentList, meshPeers
    case meshContentReconcile(peerId:String, contentHashes:[String])
    case intelligenceStatus, intelligenceProfile(String), intelligenceCompare([String]), intelligenceExplain(String)
    case productStatus, productBackupManifest, productLifePassport(String), productDiagnostics, productExperimentPreview
    case notifyStatus
    case backgroundSummary(worldId:String,revision:Int,snapshotId:Int64?,offset:Int,limit:Int)
    case backgroundEvents(worldId:String,revision:Int,cursor:NOWorlds.EventCursor?,limit:Int)
    case foodWeb(biome: String, offset: Int, limit: Int)
    case foodWebExtended(biome: String, offset: Int, limit: Int)
    case foodWebCurrent(offset:Int,limit:Int,stamp:NOCurrentFoodWebPage.Stamp?,includeInteractions:Bool=false)
    case observeRoster(kind:String,species:String?,offset:Int,limit:Int,stamp:NOScaleRosterPage.Stamp?)
    case creatures(offset: Int, limit: Int)
    case companions(offset:Int,limit:Int)
    case events(offset: Int, limit: Int)
    case territories(offset: Int, limit: Int)
    case relations(offset: Int, limit: Int)
    case individual(uuid: String)
    case lineage(uuid: String)
    case observeHistory(uuid:String,world:NOPopulationWorld?,snapshotId:Int64?,offset:Int,limit:Int,kind:String,timezone:String?=nil)
    var rawValue: String {
        switch self {
        case .foodWeb: "food_web"
        case .foodWebExtended: "food_web_extended"
        case .foodWebCurrent: "food_web_current"
        case .worldList: "world_list"
        case .backgroundSummary: "background_summary_v1"
        case .backgroundEvents: "background_events_v1"
        case .bootstrapStatus: "bootstrap_status"
        case .oceanCatalog: "ocean_catalog"
        case .oceanBiomes: "ocean_biomes"
        case .scienceStatus: "science_status"
        case .scienceSources: "science_sources"
        case .scienceEvidence: "science_evidence"
        case .scienceCandidates: "science_candidates"
        case .scienceKnowledge: "science_knowledge"
        case .sciencePackStatus: "science_pack_status"
        case .scienceAutoStatus: "science_auto_status"
        case .scienceAutoSources: "science_auto_sources"
        case .scienceAutoKnowledge: "science_auto_knowledge"
        case .scienceAutoCandidates: "science_auto_candidates"
        case .scienceAutoSync: "science_auto_sync"
        case .meshStatus: "mesh_status"
        case .meshAnnounce: "mesh_announce"
        case .meshContentList: "mesh_content_list"
        case .meshPeers: "mesh_peers"
        case .meshContentReconcile: "mesh_content_reconcile"
        case .intelligenceStatus: "intelligence_status"
        case .intelligenceProfile: "intelligence_profile"
        case .intelligenceCompare: "intelligence_compare"
        case .intelligenceExplain: "intelligence_explain"
        case .productStatus: "product_status"
        case .productBackupManifest: "product_backup_manifest"
        case .productLifePassport: "product_life_passport"
        case .productDiagnostics: "product_diagnostics"
        case .productExperimentPreview: "product_experiment_preview"
        case .notifyStatus: "notify_status"
        case .worldDelta: "world_delta"
        case .scaleRoster: "scale_roster_v1"
        case .info: "info"
        case .status: "status"
        case .sharedStatus: "shared_status_v1"
        case .diagnostics: "diagnostics"
        case .observeRoster: "observe_roster_v1"
        case .creatures: "creatures"
        case .companions: "companions"
        case .events: "events"
        case .territories: "territories"
        case .relations: "relations"
        case .individual: "individual"
        case .lineage: "lineage"
        case .observeHistory: "observe_history_v1"
        }
    }
    var capability: String {
        switch self {
        case .worldDelta: "world_delta_v1"
        case .scienceStatus: "science_v1"
        case .scienceSources: "science_source_v1"
        case .scienceEvidence: "science_evidence_v1"
        case .scienceCandidates: "science_candidate_v1"
        case .scienceKnowledge: "science_knowledge_v1"
        case .sciencePackStatus: "science_pack_v1"
        case .scienceAutoStatus: "science_auto_v1"
        case .scienceAutoSources: "science_auto_sources_v1"
        case .scienceAutoKnowledge: "science_auto_knowledge_v1"
        case .scienceAutoCandidates: "science_auto_candidates_v1"
        case .scienceAutoSync: "science_auto_sync_v1"
        case .meshStatus,.meshAnnounce: "mesh_v1"
        case .meshContentList: "mesh_content_v1"
        case .meshPeers: "mesh_peer_v1"
        case .meshContentReconcile: "mesh_reconcile_v1"
        case .intelligenceStatus,.intelligenceProfile,.intelligenceCompare: "intelligence_v1"
        case .intelligenceExplain: "intelligence_explain_v1"
        case .productStatus,.productDiagnostics,.productExperimentPreview: "product_v1"
        case .productBackupManifest: "product_backup_v1"
        case .productLifePassport: "product_passport_v1"
        case .notifyStatus: "notify_v1"
        default: rawValue
        }
    }
    func encoded() throws -> Data {
        struct Request: Encodable {
            let op: String
            var offset: Int? = nil
            var limit: Int? = nil
            var uuid: String? = nil
            var oceanId: String? = nil
            var biomeId: String? = nil
            var snapshotId:Int64? = nil
            var worldId:String? = nil
            var worldEpoch:Int? = nil
            var revision:Int? = nil
            var includeInteractions:Bool? = nil
            var cursor:NOWorldDelta.Cursor? = nil
            var eventCursor:NOWorlds.EventCursor? = nil
            var kind:String? = nil
            var species:String? = nil
            var speciesId:String? = nil
            var peerId:String? = nil
            var status:String? = nil
            var speciesIds:[String]? = nil
            var contentHashes:[String]? = nil
            var timezone:String? = nil
        }
        var request = Request(op: rawValue)
        switch self {
        case .creatures(let offset, let limit),.companions(let offset,let limit), .events(let offset, let limit),
             .territories(let offset, let limit), .relations(let offset, let limit):
            let maximum: Int
            switch self {
            case .creatures,.companions: maximum = 100
            case .events: maximum = 512
            case .territories: maximum = 64
            case .relations: maximum = 768
            default: throw NOLifeFailure.invalid
            }
            guard (0...maximum).contains(offset), (1...20).contains(limit) else { throw NOLifeFailure.invalid }
            request.offset = offset; request.limit = limit
        case .foodWeb(let biome, let offset, let limit), .foodWebExtended(let biome, let offset, let limit):
            guard NOFoodWebPage.biomes.contains(biome), (0...10000).contains(offset), (1...20).contains(limit) else { throw NOLifeFailure.invalid }
            request.biomeId = biome; request.offset = offset; request.limit = limit
        case .foodWebCurrent(let offset,let limit,let stamp,let includeInteractions):
            guard (0...10000).contains(offset),(1...20).contains(limit),stamp.map({$0.valid}) ?? (offset==0) else { throw NOLifeFailure.invalid }
            request.offset=offset;request.limit=limit
            request.snapshotId=stamp?.snapshotId;request.worldId=stamp?.worldId;request.worldEpoch=stamp?.worldEpoch
            request.includeInteractions=includeInteractions ? true : nil
        case .worldDelta(let cursor):
            guard cursor?.valid ?? true else { throw NOLifeFailure.invalid }
            request.cursor = cursor
        case .observeRoster(let kind,let species,let offset,let limit,let stamp):
            guard ["species","individuals"].contains(kind),species.map({kind=="individuals" && NOSceneSchema.id($0)}) ?? true,
                  (0...1000).contains(offset),(1...20).contains(limit),
                  stamp.map({$0.valid}) ?? (offset==0) else { throw NOLifeFailure.invalid }
            request.kind=kind;request.species=species;request.offset=offset;request.limit=limit
            request.snapshotId=stamp?.snapshotId;request.worldId=stamp?.worldId;request.worldEpoch=stamp?.worldEpoch
        case .scaleRoster(let offset,let limit,let stamp):
            guard (0...1000).contains(offset),(1...20).contains(limit),
                  stamp.map({$0.valid}) ?? (offset == 0) else { throw NOLifeFailure.invalid }
            request.offset=offset;request.limit=limit
            request.snapshotId=stamp?.snapshotId;request.worldId=stamp?.worldId;request.worldEpoch=stamp?.worldEpoch
        case .backgroundEvents(let id,let revision,let cursor,let limit):
            guard NOWorlds.validID(id),(0..<2147483647).contains(revision),(1...20).contains(limit),cursor?.valid ?? true else { throw NOLifeFailure.invalid }
            request.worldId=id;request.revision=revision;request.eventCursor=cursor;request.limit=limit
        case .backgroundSummary(let id,let revision,let stamp,let offset,let limit):
            guard NOWorlds.validID(id),(0..<2147483647).contains(revision),(0...4096).contains(offset),(1...20).contains(limit),
                  stamp.map({$0>0}) ?? (offset==0) else { throw NOLifeFailure.invalid }
            request.worldId=id;request.revision=revision;request.snapshotId=stamp;request.offset=offset;request.limit=limit
        case .oceanBiomes(let id):
            guard NOOceanBootstrap.oceans.contains(id) else { throw NOLifeFailure.invalid }
            request.oceanId = id
        case .observeHistory(let uuid,let world,let sid,let offset,let limit,let kind,let timezone):
            guard NOLifeValidation.validID(uuid),world.map({$0.valid}) ?? true,
                  (0...4096).contains(offset),(1...12).contains(limit),
                  sid.map({$0>0 && $0<9_007_199_254_740_992}) ?? (offset==0),
                  kind=="all" || NOObserveArchive.kinds.contains(kind) else { throw NOLifeFailure.invalid }
            request.uuid=uuid;request.worldId=world?.id;request.worldEpoch=world?.epoch
            guard timezone.map({$0.count<=64 && TimeZone(identifier:$0) != nil}) ?? true else { throw NOLifeFailure.invalid }
            request.snapshotId=sid;request.offset=offset;request.limit=limit;request.kind=kind;request.timezone=timezone
        case .individual(let uuid), .lineage(let uuid):
            guard NOLifeValidation.validID(uuid) else { throw NOLifeFailure.invalid }
            request.uuid = uuid // preserve exact server key casing
        case .scienceEvidence(let speciesId):
            guard speciesId.map(NOSceneSchema.id) ?? true else { throw NOLifeFailure.invalid }
            request.speciesId = speciesId
        case .scienceCandidates(let speciesId,let status):
            guard speciesId.map(NOSceneSchema.id) ?? true,
                  status.map({ ["pending","approved","rejected"].contains($0) }) ?? true else { throw NOLifeFailure.invalid }
            request.speciesId = speciesId; request.status = status
        case .scienceKnowledge(let speciesId,let kind,let limit):
            guard speciesId.map(NOSceneSchema.id) ?? true,
                  kind.map(NOPlanV3.scienceKinds.contains) ?? true,
                  (1...512).contains(limit) else { throw NOLifeFailure.invalid }
            request.speciesId = speciesId; request.kind = kind; request.limit = limit
        case .scienceAutoKnowledge(let speciesId,let kind,let limit):
            guard speciesId.map(NOSceneSchema.id) ?? true,
                  kind.map(NOPlanV3.scienceKinds.contains) ?? true,
                  (1...256).contains(limit) else { throw NOLifeFailure.invalid }
            request.speciesId = speciesId; request.kind = kind; request.limit = limit
        case .scienceAutoCandidates(let speciesId,let state,let limit):
            guard speciesId.map(NOSceneSchema.id) ?? true,
                  state.map({ ["pending","approved","active","rejected","withdrawn"].contains($0) }) ?? true,
                  (1...256).contains(limit) else { throw NOLifeFailure.invalid }
            request.speciesId = speciesId; request.status = state; request.limit = limit
        case .meshContentReconcile(let peerId,let contentHashes):
            guard NOLifeValidation.validID(peerId),contentHashes.count<=128,
                  Set(contentHashes).count==contentHashes.count,
                  contentHashes.allSatisfy(NOPlanV3.hex64) else { throw NOLifeFailure.invalid }
            request.peerId = peerId; request.contentHashes = contentHashes
        case .intelligenceProfile(let speciesId):
            guard NOSceneSchema.id(speciesId) else { throw NOLifeFailure.invalid }
            request.speciesId = speciesId
        case .intelligenceCompare(let speciesIds):
            guard (1...12).contains(speciesIds.count),Set(speciesIds).count==speciesIds.count,
                  speciesIds.allSatisfy(NOSceneSchema.id) else { throw NOLifeFailure.invalid }
            request.speciesIds = speciesIds
        case .intelligenceExplain(let uuid):
            guard NOLifeValidation.validID(uuid) else { throw NOLifeFailure.invalid }
            request.uuid = uuid
        case .productLifePassport(let uuid):
            guard NOLifeValidation.validID(uuid) else { throw NOLifeFailure.invalid }
            request.uuid = uuid
        default: break
        }
        return try JSONEncoder().encode(request)
    }
}


/// Durable observation roster. Wider counts are allowed only in this versioned
/// read model; this does not authorize a larger live world or widen legacy V1.
nonisolated struct NOScaleRosterPage: Decodable, Sendable {
    nonisolated struct Stamp: Equatable, Sendable {
        let snapshotId:Int64
        let worldId:String?
        let worldEpoch:Int?
        var valid:Bool {
            snapshotId>0 && (worldId == nil) == (worldEpoch == nil) &&
            (worldId.map{NOWorlds.validID($0)} ?? true) &&
            (worldEpoch.map{(0..<2147483647).contains($0)} ?? true)
        }
    }
    nonisolated struct Item: Decodable, Equatable, Sendable {
        let uuid:UUID
        let species:String
        let kind:String
    }
    let available:Bool
    let version:Int?
    let error:String?
    let snapshotId:Int64?
    let worldId:String?
    let worldEpoch:Int?
    let total:Int?
    let individualCount:Int?
    let proxyCount:Int?
    let offset:Int?
    let items:[Item]?
    let nextOffset:Int?
    var stamp:Stamp? {
        snapshotId.map{Stamp(snapshotId:$0,worldId:worldId,worldEpoch:worldEpoch)}
    }
    func validate(offset requested:Int,limit:Int,expected:Stamp?) throws {
        guard available else {
            if error=="snapshot_changed" { throw NOLifeFailure.snapshotChanged }
            throw NOLifeFailure.invalid
        }
        guard version==1,let stamp,stamp.valid,expected.map({$0==stamp}) ?? true,
              let total,(0...1000).contains(total),let individualCount,(0...total).contains(individualCount),
              let proxyCount,proxyCount==total-individualCount,let offset,offset==requested,(0...total).contains(offset),
              (1...20).contains(limit),let items,items.count==min(limit,total-offset),
              Set(items.map(\.uuid)).count==items.count,
              items.allSatisfy({NOSceneSchema.id($0.species) && ["individual","proxy"].contains($0.kind)}),
              nextOffset == (offset+items.count<total ? offset+items.count:nil)
        else { throw NOLifeFailure.invalid }
    }

    /// Accumulate only complete pages from one durable snapshot; no partial
    /// roster is exposed as a complete replacement for local identities.
    nonisolated struct Accumulator: Sendable {
        private(set) var stamp:Stamp?
        private(set) var total:Int?
        private(set) var individualCount:Int?
        private(set) var proxyCount:Int?
        private var rows:[Item]=[]
        private var seen:Set<UUID>=[]
        private var finished=false
        var nextOffset:Int { rows.count }
        var complete:[Item]? { finished ? rows : nil }
        mutating func append(_ page:NOScaleRosterPage,limit:Int) throws {
            guard !finished else { throw NOLifeFailure.invalid }
            try page.validate(offset:rows.count,limit:limit,expected:stamp)
            guard let items=page.items,let total=page.total,let individuals=page.individualCount,let proxies=page.proxyCount,
                  self.total.map({$0==total}) ?? true,
                  individualCount.map({$0==individuals}) ?? true,
                  proxyCount.map({$0==proxies}) ?? true,
                  items.allSatisfy({!seen.contains($0.uuid)}) else { throw NOLifeFailure.invalid }
            let closing=rows+items
            if page.nextOffset==nil {
                guard closing.count==total,closing.filter({$0.kind=="proxy"}).count==proxies else { throw NOLifeFailure.invalid }
            }
            stamp=page.stamp;self.total=total;individualCount=individuals;proxyCount=proxies
            rows=closing;seen.formUnion(items.map(\.uuid));finished=page.nextOffset==nil
        }
    }
}


nonisolated struct NOObserveSpeciesPage:Decodable,Sendable {
    struct Item:Decodable,Sendable {
        let species:String
        let count:Int
    }
    let available:Bool
    let version:Int?
    let error:String?
    let kind:String?
    let snapshotId:Int64?
    let worldId:String?
    let worldEpoch:Int?
    let total:Int?
    let population:Int?
    let offset:Int?
    let items:[Item]?
    let nextOffset:Int?
    func validate(offset requested:Int,limit:Int,expected:NOScaleRosterPage.Stamp?) throws -> NOScaleRosterPage.Stamp {
        guard available else {
            if error=="snapshot_changed" { throw NOLifeFailure.snapshotChanged }
            throw NOLifeFailure.invalid
        }
        guard version==1,kind=="species",let snapshotId,let total,let population,(0...1000).contains(population),
              (0...population).contains(total),let offset,offset==requested,(0...total).contains(offset),
              (1...20).contains(limit),let items,items.count==min(limit,total-offset),
              Set(items.map(\.species)).count==items.count,
              items.allSatisfy({NOSceneSchema.id($0.species) && (1...max(1,population)).contains($0.count)}),
              items.reduce(0,{$0+$1.count})<=population,
              nextOffset==(offset+items.count<total ? offset+items.count:nil) else { throw NOLifeFailure.invalid }
        let stamp=NOScaleRosterPage.Stamp(snapshotId:snapshotId,worldId:worldId,worldEpoch:worldEpoch)
        guard stamp.valid,expected.map({$0==stamp}) ?? true else { throw NOLifeFailure.snapshotChanged }
        return stamp
    }
}


/// Independent shared-ocean handshake, not an existing paired-device command.
/// No transport, automatic trust, or ecological mutations are enabled here.
nonisolated enum NOSharedContract {
    static let service="_neonshare._tcp"
    static let version=1
    static let maxPeers=4
    static let maxVisitors=32
    static let maxFrameBytes=16384
    static let leaseSeconds=15
    static let discovery=["v":"1","role":"guest_observe"]
    enum Failure:Error { case invalid }
    struct Offer:Codable,Sendable,Equatable {
        let version:Int
        let capabilities:[String]
        let maxVisitors:Int
        let maxFrameBytes:Int
        let leaseSeconds:Int
        func validate() throws {
            guard version==NOSharedContract.version,capabilities.count<=8,
                  Set(capabilities).count==capabilities.count,
                  capabilities.allSatisfy({ !$0.isEmpty && $0.utf8.count<=32 && $0.utf8.allSatisfy{ (97...122).contains($0) || (48...57).contains($0) || $0==95 } }),
                  (1...NOSharedContract.maxVisitors).contains(maxVisitors),
                  (256...NOSharedContract.maxFrameBytes).contains(maxFrameBytes),
                  (1...NOSharedContract.leaseSeconds).contains(leaseSeconds) else { throw Failure.invalid }
        }
    }
    static var offer:Offer { Offer(version:version,capabilities:["observe_v1"],maxVisitors:maxVisitors,maxFrameBytes:maxFrameBytes,leaseSeconds:leaseSeconds) }
    static func hex64(_ value:String) -> Bool {
        value.utf8.count==64 && value.utf8.allSatisfy{ (48...57).contains($0) || (97...102).contains($0) }
    }
    static func identity(_ publicKey:Data) throws -> String {
        guard publicKey.count==32 else { throw Failure.invalid }
        return SHA256.hash(data:publicKey).map{String(format:"%02x",$0)}.joined()
    }
    static func negotiate(_ a:Offer,_ b:Offer) throws -> Offer {
        try a.validate();try b.validate()
        guard a.capabilities.contains("observe_v1"),b.capabilities.contains("observe_v1") else { throw Failure.invalid }
        return Offer(version:version,capabilities:["observe_v1"],maxVisitors:min(a.maxVisitors,b.maxVisitors),maxFrameBytes:min(a.maxFrameBytes,b.maxFrameBytes),leaseSeconds:min(a.leaseSeconds,b.leaseSeconds))
    }
    static func transcript(initiator:String,responder:String,initiatorNonce:String,responderNonce:String,signer:String,agreed:Offer) throws -> Data {
        try agreed.validate()
        guard [initiator,responder,initiatorNonce,responderNonce,signer].allSatisfy(hex64),
              initiator != responder,initiatorNonce != responderNonce,[initiator,responder].contains(signer),
              agreed.capabilities==["observe_v1"] else { throw Failure.invalid }
        return Data(["NeonOcean-SHARED-V1",initiator,responder,initiatorNonce,responderNonce,signer,"guest_observe","observe_v1",String(agreed.maxVisitors),String(agreed.maxFrameBytes),String(agreed.leaseSeconds)].joined(separator:"\n").utf8)
    }
    static func verify(publicKey:Data,peer:String,transcript:Data,signature:Data,pinnedKey:Data?) -> Bool {
        guard publicKey.count==32,signature.count==64,(1...2048).contains(transcript.count),pinnedKey==publicKey,
              (try? identity(publicKey))==peer,let key=try? Curve25519.Signing.PublicKey(rawRepresentation:publicKey) else { return false }
        return key.isValidSignature(signature,for:transcript)
    }
}


/// Shared-ocean key is independent of BLE binding, resource signatures and
/// other application secrets. ThisDeviceOnly prevents device backup migration.
/// No key material is sent in discovery metadata.
nonisolated enum NOSharedIdentity {
    enum Failure:Error { case keychain(OSStatus), invalidKey }
    private static var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"NeonOcean.Shared.Identity.v1",
         kSecAttrAccount as String:"ed25519"]
    }
    private static func read() throws -> Curve25519.Signing.PrivateKey? {
        var request=query
        request[kSecReturnData as String]=true
        request[kSecMatchLimit as String]=kSecMatchLimitOne
        var item:CFTypeRef?
        let status=SecItemCopyMatching(request as CFDictionary,&item)
        if status==errSecItemNotFound { return nil }
        guard status==errSecSuccess else { throw Failure.keychain(status) }
        guard let raw=item as? Data,raw.count==32 else { throw Failure.invalidKey }
        return try Curve25519.Signing.PrivateKey(rawRepresentation:raw)
    }
    static func loadOrCreate() throws -> Curve25519.Signing.PrivateKey {
        if let existing=try read() { return existing }
        let key=Curve25519.Signing.PrivateKey()
        var request=query
        request[kSecValueData as String]=key.rawRepresentation
        request[kSecAttrAccessible as String]=kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status=SecItemAdd(request as CFDictionary,nil)
        if status==errSecDuplicateItem,let existing=try read() { return existing }
        guard status==errSecSuccess else { throw Failure.keychain(status) }
        return key
    }
}


/// English: Redacted paired-device status. Counts represent ephemeral guest
/// projections, never a merged resident roster or ecological authority.
/// Español: Estado redactado del dispositivo emparejado. Los conteos representan
/// proyecciones efímeras de visitantes, nunca un registro residente fusionado ni autoridad ecológica.
/// 中文：脱敏的配对设备状态。计数只表示临时访客投影，永远不是合并的常驻生物名册或生态权限。
nonisolated struct NOSharedStatusV1: Decodable, Sendable {
    struct Region: Decodable, Sendable {
        let region:String
        let compatible:Bool
        let visitors:Int
    }
    struct DisplayLayout: Decodable, Sendable {
        struct Screen: Decodable, Sendable {
            let local:Bool
            let rect:[Double]
        }
        struct Seam: Decodable, Sendable {
            let first:Int
            let second:Int
            let axis:String
            let span:[Double]
        }
        let extent:[Double]
        let screens:[Screen]
        let seams:[Seam]?
        func validate(members:Int, regions:Int) throws {
            func unit(_ x:Double)->Bool { x.isFinite && (0...1).contains(x) }
            guard extent.count==2,extent.allSatisfy({unit($0) && $0>0}),
                  (2...5).contains(screens.count),screens.count<=members+1,
                  screens.count==regions+1,screens.filter(\.local).count==1 else { throw NOLifeFailure.invalid }
            for (index,screen) in screens.enumerated() {
                let r=screen.rect
                guard r.count==4,r.allSatisfy(unit),r[2]>0,r[3]>0,
                      r[0]+r[2]<=extent[0]+0.000001,r[1]+r[3]<=extent[1]+0.000001 else { throw NOLifeFailure.invalid }
                for previous in screens.prefix(index) {
                    let p=previous.rect
                    if min(r[0]+r[2],p[0]+p[2])-max(r[0],p[0])>0.000001 &&
                        min(r[1]+r[3],p[1]+p[3])-max(r[1],p[1])>0.000001 { throw NOLifeFailure.invalid }
                }
            }
            if let seams {
                guard seams.count<=10 else { throw NOLifeFailure.invalid }
                var seen=Set<Int>()
                for seam in seams {
                    guard screens.indices.contains(seam.first),screens.indices.contains(seam.second),
                          seam.first != seam.second,["horizontal","vertical"].contains(seam.axis),
                          seam.span.count==2,seam.span.allSatisfy(unit),seam.span[1]>seam.span[0] else { throw NOLifeFailure.invalid }
                    let key=min(seam.first,seam.second)*5+max(seam.first,seam.second)
                    guard seen.insert(key).inserted else { throw NOLifeFailure.invalid }
                    let a=screens[seam.first].rect,b=screens[seam.second].rect
                    let dim=seam.axis=="horizontal" ? 0 : 1
                    let cross=1-dim
                    let low=max(a[cross],b[cross]),high=min(a[cross]+a[cross+2],b[cross]+b[cross+2])
                    guard high>low,b[dim]-(a[dim]+a[dim+2]) >= -0.000001,
                          abs(seam.span[0]-low)<=0.000001,abs(seam.span[1]-high)<=0.000001 else { throw NOLifeFailure.invalid }
                }
            }
        }
    }
    struct EventFeed: Decodable, Sendable {
        struct Event: Decodable, Sendable {
            let sequence:Int
            let id:String
            let kind:String
            let before:Int
            let after:Int
            let sampledAt:Double
        }
        let stream:String
        let events:[Event]
        func validate() throws {
            guard stream.utf8.count==32,stream.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                  events.count<=8,Set(events.map(\.id)).count==events.count else { throw NOLifeFailure.invalid }
            var previous:Int?
            for event in events {
                guard (1...9007199254740991).contains(event.sequence),NOSharedContract.hex64(event.id),
                      ["members_changed","regions_changed","layout_changed"].contains(event.kind),
                      event.sampledAt.isFinite,event.sampledAt>0 else { throw NOLifeFailure.invalid }
                let limit=event.kind=="layout_changed" ? 1 : 4
                guard (0...limit).contains(event.before),(0...limit).contains(event.after),
                      previous.map({event.sequence==$0+1}) ?? true else { throw NOLifeFailure.invalid }
                previous=event.sequence
            }
        }
    }
    struct RosterStatus: Decodable, Sendable {
        let approved:Int
        let compatibleOnline:Int
        let matching:Int
        let different:Int
        let legacy:Int
        func validate(members:Int) throws {
            guard (1...4).contains(approved),
                  (0...min(approved,members)).contains(compatibleOnline),
                  [matching,different,legacy].allSatisfy({(0...4).contains($0)}),
                  matching+different+legacy==compatibleOnline else { throw NOLifeFailure.invalid }
        }
    }
    let rosterStatus:RosterStatus?
    let eventFeed:EventFeed?
    let displayLayout:DisplayLayout?
    let displayTileAgreement:Bool?
    let displayTilePresented:Bool?
    let closure46:NOSharedClosure46V1?
    let available:Bool
    let version:Int
    let ecologyWrites:Bool
    let state:String?
    let members:Int?
    let visitors:Int?
    let visitorLimit:Int?
    let regions:[Region]?
    func validate() throws {
        guard version==1,!ecologyWrites else { throw NOLifeFailure.invalid }
        if !available {
            guard state==nil,members==nil,visitors==nil,visitorLimit==nil,regions==nil,displayLayout==nil,eventFeed==nil,rosterStatus==nil,displayTileAgreement==nil,displayTilePresented==nil,closure46==nil else { throw NOLifeFailure.invalid }
            return
        }
        guard let state,let members,let visitors,visitorLimit==32,let regions,
              (0...4).contains(members),(0...32).contains(visitors),
              state==(members==0 ? "independent":"observation_only"),regions.count<=members,
              Set(regions.map(\.region)).count==regions.count,
              regions.allSatisfy({NOSharedContract.hex64($0.region) && (0...8).contains($0.visitors)}),
              regions.reduce(0,{$0+$1.visitors})==visitors else { throw NOLifeFailure.invalid }
        try rosterStatus?.validate(members:members)
        try eventFeed?.validate()
        try closure46?.validate()
        if displayTileAgreement != nil && displayLayout == nil { throw NOLifeFailure.invalid }
        if displayTilePresented != nil && displayTileAgreement == nil { throw NOLifeFailure.invalid }
        if displayTilePresented == true && displayTileAgreement != true { throw NOLifeFailure.invalid }
        if displayTileAgreement == true {
            guard let rosterStatus,rosterStatus.compatibleOnline==regions.count,rosterStatus.matching==regions.count,regions.count==members else { throw NOLifeFailure.invalid }
        }
        if let displayLayout {
            guard regions.allSatisfy(\.compatible) else { throw NOLifeFailure.invalid }
            try displayLayout.validate(members:members,regions:regions.count)
        }
    }
}
