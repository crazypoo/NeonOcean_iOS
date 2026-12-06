import Foundation

/// V3.2 read models shared by the Raspberry authority and the iOS manager.
/// These models intentionally expose projections only: iOS never becomes an
/// ecology writer and every response carries the Pi-side safety fence.
nonisolated enum NOPlanV3 {
    static let version = 1
    static let scienceKinds: Set<String> = ["taxonomy", "distribution", "environment", "life_history", "physiology", "diet", "behavior", "education"]
    static let licenses: Set<String> = ["CC0-1.0", "CC-BY-4.0", "Public-Domain"]
    static let meshModes: Set<String> = ["offline", "lan", "mesh"]
    static let packTypes: Set<String> = ["science", "neonpack", "software"]

    static func hex64(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func validVersion(_ value: Int) -> Bool { value == version }

    enum Failure: Error, Equatable, Sendable { case invalid }

    /// Bounded JSON used for Pi-owned evidence and explanation payloads. It is
    /// preferable to [String: Any]: decoding remains strict and Sendable.
    enum JSONValue: Codable, Equatable, Sendable {
        case null
        case bool(Bool)
        case integer(Int)
        case number(Double)
        case string(String)
        case array([JSONValue])
        case object([String: JSONValue])

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() { self = .null; return }
            if let value = try? container.decode(Bool.self) { self = .bool(value); return }
            if let value = try? container.decode(Int.self) { self = .integer(value); return }
            if let value = try? container.decode(Double.self) {
                guard value.isFinite else { throw Failure.invalid }
                self = .number(value); return
            }
            if let value = try? container.decode(String.self) { self = .string(value); return }
            if let value = try? container.decode([JSONValue].self) { self = .array(value); return }
            if let value = try? container.decode([String: JSONValue].self) { self = .object(value); return }
            throw Failure.invalid
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .null: try container.encodeNil()
            case .bool(let value): try container.encode(value)
            case .integer(let value): try container.encode(value)
            case .number(let value):
                guard value.isFinite else { throw Failure.invalid }
                try container.encode(value)
            case .string(let value): try container.encode(value)
            case .array(let value): try container.encode(value)
            case .object(let value): try container.encode(value)
            }
        }
    }

    struct SciencePackRecord: Decodable, Sendable {
        let packageVersion: String
        let knowledgeVersion: String
        let entryCount: Int
        let sha256: String
        let signerFingerprint: String
        let path: String
        let installedAt: Double
        func validate() -> Bool {
            !packageVersion.isEmpty && packageVersion == knowledgeVersion && (0...512).contains(entryCount) &&
            hex64(sha256) && hex64(signerFingerprint) && path.hasPrefix("science-packs/") &&
            !path.split(separator: "/").contains("..") && installedAt.isFinite && installedAt > 0
        }
    }

    struct SciencePackStatus: Decodable, Sendable {
        let version: Int
        let state: String
        let revision: Int
        let active: SciencePackRecord?
        let retained: [SciencePackRecord]
        let ecologyWrites: Bool
        func validate() -> Bool {
            validVersion(version) && ["active", "uninstalled"].contains(state) && revision >= 0 &&
            retained.count <= 4 && retained.allSatisfy { $0.validate() } &&
            (state == "active" ? active != nil : active == nil) && ecologyWrites == false
        }
    }

    struct ScienceStatus: Decodable, Sendable {
        let version: Int
        let available: Bool
        let revision: Int
        let sources: Int
        let activeSources: Int
        let evidence: Int
        let candidates: Int
        let pendingCandidates: Int
        let approvedCandidates: Int
        let sciencePack: SciencePackStatus
        let ecologyWrites: Bool
        let networkFetch: Bool
        func validate() -> Bool {
            validVersion(version) && available && revision >= 0 &&
            [sources, activeSources, evidence, candidates, pendingCandidates, approvedCandidates].allSatisfy { $0 >= 0 } &&
            activeSources <= sources && pendingCandidates <= candidates && approvedCandidates <= candidates &&
            sciencePack.validate() && ecologyWrites == false && networkFetch == false
        }
    }

    struct ScienceSource: Decodable, Sendable {
        let sourceId: String
        let url: String
        let license: String
        let accessMode: String
        let version: String
        let withdrawn: Int
        let updatedAt: Double
        private enum CodingKeys: String, CodingKey {
            case sourceId = "source_id", url, license
            case accessMode = "access_mode", version, withdrawn
            case updatedAt = "updated_at"
        }
        var valid: Bool {
            !sourceId.isEmpty && url.hasPrefix("https://") && licenses.contains(license) &&
            ["query_only", "cache_redistribute"].contains(accessMode) && !version.isEmpty &&
            (0...1).contains(withdrawn) && updatedAt.isFinite && updatedAt > 0
        }
    }

    struct ScienceSources: Decodable, Sendable {
        let version: Int
        let sources: [ScienceSource]
        let ecologyWrites: Bool
        func validate() -> Bool { validVersion(version) && sources.count <= 256 && sources.allSatisfy(\.valid) && ecologyWrites == false }
    }

    struct ScienceEvidence: Decodable, Sendable {
        let evidenceId: String
        let sourceId: String
        let speciesId: String
        let kind: String
        let statement: String
        let confidence: Double
        let metadata: [String: JSONValue]
        let createdAt: Double
        private enum CodingKeys: String, CodingKey {
            case evidenceId = "evidence_id", sourceId = "source_id", speciesId = "species_id"
            case kind, statement, confidence, metadata
            case createdAt = "created_at"
        }
        var valid: Bool {
            !evidenceId.isEmpty && !sourceId.isEmpty && NOSceneSchema.id(speciesId) && scienceKinds.contains(kind) &&
            !statement.isEmpty && statement.utf8.count <= 8192 && confidence.isFinite && (0...1).contains(confidence) &&
            createdAt.isFinite && createdAt > 0
        }
    }

    struct ScienceEvidenceResponse: Decodable, Sendable {
        let version: Int
        let evidence: [ScienceEvidence]
        let ecologyWrites: Bool
        func validate() -> Bool { validVersion(version) && evidence.count <= 256 && evidence.allSatisfy(\.valid) && ecologyWrites == false }
    }

    struct ScienceCandidate: Decodable, Sendable {
        let candidateId: String
        let speciesId: String
        let evidenceIds: [String]
        let payload: [String: JSONValue]
        let status: String
        let decisionReason: String?
        let createdAt: Double
        let updatedAt: Double
        var valid: Bool {
            !candidateId.isEmpty && NOSceneSchema.id(speciesId) && (1...32).contains(evidenceIds.count) &&
            Set(evidenceIds).count == evidenceIds.count && ["pending", "approved", "rejected"].contains(status) &&
            decisionReason.map { !$0.isEmpty && $0.utf8.count <= 512 } ?? true &&
            createdAt.isFinite && createdAt > 0 && updatedAt.isFinite && updatedAt >= createdAt
        }
        private enum CodingKeys: String, CodingKey {
            case candidateId = "candidate_id", speciesId = "species_id", evidenceIds
            case payload, status, decisionReason = "decision_reason", createdAt = "created_at", updatedAt = "updated_at"
        }
    }

    struct ScienceCandidatesResponse: Decodable, Sendable {
        let version: Int
        let candidates: [ScienceCandidate]
        let ecologyWrites: Bool
        func validate() -> Bool { validVersion(version) && candidates.count <= 256 && candidates.allSatisfy(\.valid) && ecologyWrites == false }
    }

    struct ScienceKnowledgeEntry: Decodable, Sendable {
        let id: String
        let speciesId: String
        let kind: String
        let summary: String
        let sources: [String]
        let license: String
        let approximation: Bool
        var valid: Bool {
            !id.isEmpty && NOSceneSchema.id(speciesId) && scienceKinds.contains(kind) && !summary.isEmpty &&
            summary.utf8.count <= 4096 && !sources.isEmpty && sources.allSatisfy { $0.hasPrefix("https://") } &&
            licenses.contains(license)
        }
    }

    struct ScienceKnowledge: Decodable, Sendable {
        let version: Int
        let state: String
        let packageVersion: String?
        let entries: [ScienceKnowledgeEntry]
        let total: Int?
        let ecologyWrites: Bool
        func validate() -> Bool {
            validVersion(version) && ["active", "uninstalled"].contains(state) &&
            (state == "active" ? packageVersion != nil : packageVersion == nil) &&
            entries.count <= 512 && entries.allSatisfy(\.valid) && total.map { $0 >= entries.count } ?? true && ecologyWrites == false
        }
    }

    // MARK: - NEON-SCIENCE-AUTO-081~090

    /// The automatic science sidecar is a Pi-owned projection.  These models
    /// deliberately keep the acquisition/rights/activation boundary visible
    /// to iOS; none of them are ecology write commands.
    struct ScienceAutoStatus: Decodable, Sendable {
        let version: Int
        let available: Bool
        let defaultOn: Bool
        let paused: Bool
        let configuredSources: Int
        let registeredSources: Int
        let healthySources: Int
        let dueSources: Int
        let lastFetchSuccess: Double?
        let nextAttempt: Double?
        let eligibleRecords: Int
        let quarantinedRecords: Int
        let knowledgeRevisions: Int
        let candidateCount: Int
        let approvedCandidates: Int
        let activeCandidates: Int
        let syncState: String
        let deferReason: String?
        let lastErrorCode: String?
        let lastReason: String
        let networkFetch: Bool
        let ecologyWrites: Bool

        func validate() -> Bool {
            let counts = [configuredSources, registeredSources, healthySources, dueSources,
                          eligibleRecords, quarantinedRecords, knowledgeRevisions,
                          candidateCount, approvedCandidates, activeCandidates]
            return validVersion(version) &&
                (!available || defaultOn) &&
                counts.allSatisfy { $0 >= 0 } &&
                registeredSources <= configuredSources &&
                healthySources <= configuredSources &&
                dueSources <= configuredSources &&
                approvedCandidates <= candidateCount &&
                activeCandidates <= approvedCandidates &&
                syncState.utf8.count <= 64 && !syncState.isEmpty &&
                lastReason.utf8.count <= 256 &&
                lastFetchSuccess.map { $0.isFinite && $0 > 0 } ?? true &&
                nextAttempt.map { $0.isFinite && $0 > 0 } ?? true &&
                ecologyWrites == false
        }
    }

    struct ScienceAutoSource: Decodable, Sendable {
        let sourceId: String
        let name: String
        let domains: [String]
        let endpoint: String
        let policyUrl: String
        let policyVersion: String
        let policyState: String
        let accessMode: String
        let defaultLicense: String?
        let categories: [String]
        let enabled: Bool
        let interval: Double
        let policyChecked: Double
        let lastSuccess: Double?
        let lastAttempt: Double?
        let nextAttempt: Double
        let sourceAccepted: Int
        let sourceRejected: Int
        let lastErrorCode: String?
        let lastError: String?
        let updatedAt: Double

        private enum CodingKeys: String, CodingKey {
            case sourceId, name, domains, endpoint, policyUrl, policyVersion, policyState
            case accessMode, defaultLicense, categories, enabled, interval, policyChecked
            case lastSuccess, lastAttempt, nextAttempt, sourceAccepted, sourceRejected
            case lastErrorCode, lastError, updatedAt = "updated_at"
        }

        var valid: Bool {
            !sourceId.isEmpty && !name.isEmpty &&
                (1...8).contains(domains.count) && domains.allSatisfy { !$0.isEmpty && $0.utf8.count <= 253 } &&
                endpoint.hasPrefix("https://") && policyUrl.hasPrefix("https://") &&
                !policyVersion.isEmpty &&
                ["enabled", "review_required", "blocked", "paused", "withdrawn"].contains(policyState) &&
                ["query_only", "cache_redistribute"].contains(accessMode) &&
                (defaultLicense.map { licenses.contains($0) } ?? true) &&
                categories.count <= 16 && categories.allSatisfy { scienceKinds.contains($0) } &&
                interval.isFinite && interval > 0 && policyChecked.isFinite && policyChecked > 0 &&
                lastSuccess.map { $0.isFinite && $0 > 0 } ?? true &&
                lastAttempt.map { $0.isFinite && $0 > 0 } ?? true &&
                nextAttempt.isFinite && nextAttempt > 0 &&
                sourceAccepted >= 0 && sourceRejected >= 0 &&
                lastErrorCode.map { $0.utf8.count <= 128 } ?? true &&
                lastError.map { $0.utf8.count <= 512 } ?? true &&
                updatedAt.isFinite && updatedAt > 0
        }
    }

    struct ScienceAutoSources: Decodable, Sendable {
        let version: Int
        let sources: [ScienceAutoSource]
        let ecologyWrites: Bool

        func validate() -> Bool {
            validVersion(version) && sources.count <= 16 &&
                Set(sources.map(\.sourceId)).count == sources.count &&
                sources.allSatisfy(\.valid) && ecologyWrites == false
        }
    }

    struct ScienceAutoKnowledgeEntry: Decodable, Sendable {
        let recordId: String
        let sourceId: String
        let datasetId: String
        let speciesId: String
        let kind: String
        let statement: String
        let confidence: Double
        let metadata: [String: JSONValue]
        let citation: String
        let license: String?
        let rightsId: String?
        let createdAt: Double

        private enum CodingKeys: String, CodingKey {
            case recordId = "record_id", sourceId = "source_id", datasetId = "dataset_id"
            case speciesId = "species_id", kind, statement, confidence, metadata, citation, license
            case rightsId = "rights_id", createdAt = "created_at"
        }

        var valid: Bool {
            !recordId.isEmpty && !sourceId.isEmpty && !datasetId.isEmpty &&
                NOSceneSchema.id(speciesId) && scienceKinds.contains(kind) &&
                !statement.isEmpty && statement.utf8.count <= 8192 &&
                confidence.isFinite && (0...1).contains(confidence) && metadata.count <= 64 &&
                !citation.isEmpty && citation.utf8.count <= 2048 &&
                (license.map { licenses.contains($0) } ?? true) &&
                rightsId.map { !$0.isEmpty && $0.utf8.count <= 256 } ?? true &&
                createdAt.isFinite && createdAt > 0
        }
    }

    struct ScienceAutoKnowledge: Decodable, Sendable {
        let version: Int
        let entries: [ScienceAutoKnowledgeEntry]
        let total: Int
        let ecologyWrites: Bool

        func validate() -> Bool {
            validVersion(version) && entries.count <= 256 && entries.allSatisfy(\.valid) &&
                total >= entries.count && ecologyWrites == false
        }
    }

    struct ScienceAutoCandidate: Decodable, Sendable {
        let candidateId: String
        let speciesId: String
        let ruleType: String
        let parameters: [String: JSONValue]
        let conditions: [String: JSONValue]
        let evidenceIds: [String]
        let baselineVersion: String
        let evidenceDigest: String
        let validation: [String: JSONValue]
        let state: String
        let activationState: String
        let lastGoodVersion: String?
        let scienceCandidateId: String?
        let createdAt: Double
        let updatedAt: Double

        private enum CodingKeys: String, CodingKey {
            case candidateId = "candidate_id", speciesId = "species_id", ruleType = "rule_type"
            case parameters, conditions, evidenceIds = "evidenceids"
            case baselineVersion = "baseline_version", evidenceDigest = "evidence_digest"
            case validation, state, activationState = "activation_state"
            case lastGoodVersion = "last_good_version", scienceCandidateId = "science_candidate_id"
            case createdAt = "created_at", updatedAt = "updated_at"
        }

        var valid: Bool {
            !candidateId.isEmpty && NOSceneSchema.id(speciesId) && !ruleType.isEmpty &&
                parameters.count <= 64 && conditions.count <= 64 &&
                (1...32).contains(evidenceIds.count) && Set(evidenceIds).count == evidenceIds.count &&
                !baselineVersion.isEmpty && NOPlanV3.hex64(evidenceDigest) && validation.count <= 64 &&
                ["pending", "approved", "active", "rejected", "withdrawn"].contains(state) &&
                ["ready", "not_ready", "active", "withdrawn"].contains(activationState) &&
                lastGoodVersion.map { !$0.isEmpty } ?? true &&
                scienceCandidateId.map { !$0.isEmpty } ?? true &&
                createdAt.isFinite && createdAt > 0 && updatedAt.isFinite && updatedAt >= createdAt
        }
    }

    struct ScienceAutoCandidates: Decodable, Sendable {
        let version: Int
        let candidates: [ScienceAutoCandidate]
        let total: Int
        let ecologyWrites: Bool

        func validate() -> Bool {
            validVersion(version) && candidates.count <= 256 && candidates.allSatisfy(\.valid) &&
                total >= candidates.count && ecologyWrites == false
        }
    }

    struct ScienceAutoSyncItem: Decodable, Sendable {
        let contentDigest: String
        let sequence: Int
        let packVersion: String
        let rightsDigest: String
        let state: String
        let source: String
        let lastSeen: Double
        let errorCode: String?

        private enum CodingKeys: String, CodingKey {
            case contentDigest = "content_digest", sequence, packVersion = "pack_version"
            case rightsDigest = "rights_digest", state, source, lastSeen = "last_seen", errorCode = "error_code"
        }

        var valid: Bool {
            hex64(contentDigest) && sequence >= 0 && !packVersion.isEmpty &&
                hex64(rightsDigest) && !state.isEmpty && source.utf8.count <= 128 &&
                lastSeen.isFinite && lastSeen > 0 && errorCode.map { $0.utf8.count <= 128 } ?? true
        }
    }

    struct ScienceAutoSync: Decodable, Sendable {
        let version: Int
        let state: String?
        let transport: String?
        let content: [ScienceAutoSyncItem]
        let publicShare: Bool
        let hardwareDataUpload: Bool
        let arbitraryProxy: Bool
        let ecologyWrites: Bool

        private enum CodingKeys: String, CodingKey {
            case version, state, transport, content, publicShare, hardwareDataUpload, arbitraryProxy, ecologyWrites
        }

        func validate() -> Bool {
            validVersion(version) && content.count <= 32 && content.allSatisfy(\.valid) &&
                state.map { !$0.isEmpty && $0.utf8.count <= 64 } ?? true &&
                transport.map { !$0.isEmpty && $0.utf8.count <= 64 } ?? true &&
                !publicShare && !hardwareDataUpload && !arbitraryProxy && ecologyWrites == false
        }
    }

    struct ScienceAutoProcessed: Decodable, Sendable {
        let sourceId: String
        let status: String
        let reason: String?
        let records: Int?
        let accepted: Int?
        let rejected: Int?

        private enum CodingKeys: String, CodingKey {
            case sourceId = "sourceId", status, reason, records, accepted, rejected
        }

        var valid: Bool {
            !sourceId.isEmpty && !status.isEmpty &&
                reason.map { $0.utf8.count <= 256 } ?? true &&
                [records, accepted, rejected].compactMap { $0 }.allSatisfy { $0 >= 0 }
        }
    }

    struct ScienceAutoRunResult: Decodable, Sendable {
        let version: Int
        let state: String
        let processed: [ScienceAutoProcessed]
        let processedCount: Int?
        let projection: JSONValue?
        let status: ScienceAutoStatus?
        let reason: String?
        let ecologyWrites: Bool

        private enum CodingKeys: String, CodingKey {
            case version, state, processed, projection, status, reason, ecologyWrites
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decode(Int.self, forKey: .version)
            state = try container.decode(String.self, forKey: .state)
            projection = try container.decodeIfPresent(JSONValue.self, forKey: .projection)
            status = try container.decodeIfPresent(ScienceAutoStatus.self, forKey: .status)
            reason = try container.decodeIfPresent(String.self, forKey: .reason)
            ecologyWrites = try container.decode(Bool.self, forKey: .ecologyWrites)
            if let values = try? container.decode([ScienceAutoProcessed].self, forKey: .processed) {
                processed = values
                processedCount = nil
            } else {
                processed = []
                processedCount = try container.decodeIfPresent(Int.self, forKey: .processed)
            }
        }

        func validate() -> Bool {
            validVersion(version) &&
                ["complete", "paused", "deferred", "disabled"].contains(state) &&
                processed.count <= 8 && processed.allSatisfy(\.valid) &&
                processedCount.map { $0 >= 0 } ?? true && ecologyWrites == false &&
                (status.map { $0.validate() } ?? true)
        }
    }

    struct ScienceAutoWithdrawal: Decodable, Sendable {
        let version: Int
        let recordId: String
        let withdrawn: Bool
        let reason: String
        let ecologyWrites: Bool

        func validate(recordID: String) -> Bool {
            validVersion(version) && recordId == recordID && withdrawn &&
                !reason.isEmpty && reason.utf8.count <= 512 && ecologyWrites == false
        }
    }

    struct MeshStatus: Decodable, Sendable {
        let version: Int
        /// The current Pi mesh projection predates exposing the revision on
        /// `mesh_status`; mutation responses already include it. Keeping this
        /// optional lets iOS interoperate with both shapes while still
        /// validating the fence whenever the authority provides it.
        let revision: Int?
        let state: String
        let defaultOn: Bool
        let ecologyWrites: Bool
        let nodeId: String?
        let identityDigest: String?
        let mode: String
        let publicShare: Bool
        let peerCount: Int
        let observedPeerCount: Int
        let contentCount: Int
        let cachedContentCount: Int
        let cacheLimitBytes: Int
        let transport: String
        let hardwareDataUpload: Bool
        let arbitraryProxy: Bool
        func validate() -> Bool {
            validVersion(version) && (revision.map { $0 >= 0 } ?? true) && defaultOn && ecologyWrites == false && meshModes.contains(mode) &&
            (!publicShare || mode == "mesh") &&
            (nodeId.map { UUID(uuidString: $0)?.uuidString.lowercased() == $0 } ?? true) &&
            (identityDigest.map(hex64) ?? true) && ["offline", "lan_ready", "mesh_ready", "disabled"].contains(state) &&
            ["none", "lan_metadata_only", "mesh_transport_pending"].contains(transport) &&
            [peerCount, observedPeerCount, contentCount, cachedContentCount].allSatisfy { $0 >= 0 } &&
            (0...512 * 1024 * 1024).contains(cacheLimitBytes) &&
            peerCount <= observedPeerCount && cachedContentCount <= contentCount && !hardwareDataUpload && !arbitraryProxy
        }
    }

    struct MeshAnnounce: Decodable, Sendable {
        let version: Int
        let state: String
        let nodeId: String?
        let mode: String
        let publicShare: Bool
        let transport: String
        let hardwareDataUpload: Bool
        let arbitraryProxy: Bool
        let protocols: [String]
        let ecologyWrites: Bool?
        func validate() -> Bool {
            validVersion(version) && ["offline", "lan_ready", "mesh_ready", "disabled"].contains(state) &&
            meshModes.contains(mode) && protocols.count <= 8 && Set(protocols).count == protocols.count &&
            protocols.allSatisfy { !$0.isEmpty && $0.utf8.count <= 64 } && ecologyWrites != true &&
            !hardwareDataUpload && !arbitraryProxy
        }
    }

    struct MeshContent: Decodable, Sendable {
        let hash: String
        let packType: String
        let bytes: Int
        let version: String
        let signed: Bool
        let lastSeen: Double
        let cached: Bool
        var valid: Bool { hex64(hash) && packTypes.contains(packType) && bytes > 0 && !version.isEmpty && signed && lastSeen.isFinite && lastSeen > 0 }
    }

    struct MeshContentList: Decodable, Sendable {
        let version: Int
        let state: String?
        let content: [MeshContent]
        let ecologyWrites: Bool
        func validate() -> Bool { validVersion(version) && content.count <= 512 && content.allSatisfy(\.valid) && ecologyWrites == false }
    }

    struct MeshPeer: Decodable, Sendable {
        let peerId: String
        let identityDigest: String
        let transport: String
        let capabilities: [String]
        let contentHashes: [String]
        let firstSeen: Double
        let lastSeen: Double
        let expiresAt: Double
        let status: String
        let verified: Bool
        let active: Bool
        var valid: Bool {
            UUID(uuidString: peerId)?.uuidString.lowercased() == peerId && hex64(identityDigest) && ["lan", "mesh"].contains(transport) &&
            capabilities.count <= 8 && Set(capabilities).count == capabilities.count && contentHashes.count <= 512 &&
            Set(contentHashes).count == contentHashes.count && contentHashes.allSatisfy(NOPlanV3.hex64) &&
            0 < firstSeen && firstSeen <= lastSeen && lastSeen <= expiresAt && status == "observed" && !verified
        }
    }

    struct MeshPeers: Decodable, Sendable {
        let version: Int
        let state: String?
        let peers: [MeshPeer]
        let ecologyWrites: Bool
        func validate() -> Bool { validVersion(version) && peers.count <= 128 && peers.allSatisfy(\.valid) && ecologyWrites == false }
    }

    struct MeshReconcile: Decodable, Sendable {
        let version: Int
        let state: String?
        let peerId: String
        let localMissing: [String]
        let peerMissing: [String]
        let transferAllowed: Bool
        let ecologyWrites: Bool
        func validate() -> Bool {
            validVersion(version) && UUID(uuidString: peerId)?.uuidString.lowercased() == peerId &&
            localMissing.count <= 512 && peerMissing.count <= 512 && localMissing.allSatisfy(NOPlanV3.hex64) &&
            peerMissing.allSatisfy(NOPlanV3.hex64) && transferAllowed == false && ecologyWrites == false
        }
    }

    struct IntelligenceBudget: Decodable, Sendable {
        let maxResidents: Int
        let maxMemoryRecordsPerResident: Int
        let crossWorldImport: Bool
    }

    struct IntelligenceStatus: Decodable, Sendable {
        let version: Int
        let available: Bool
        let state: String
        let defaultOn: Bool
        let worldId: String?
        let worldEpoch: Int?
        let residentCount: Int?
        let cognitionResidents: Int?
        let adaptationResidents: Int?
        let decisionReceipts: Int?
        let budget: IntelligenceBudget?
        let nativeOwner: String
        let ecologyWrites: Bool
        func validate() -> Bool {
            validVersion(version) && ["waiting", "active"].contains(state) && defaultOn && nativeOwner == "ecology_engine" && ecologyWrites == false &&
            [residentCount, cognitionResidents, adaptationResidents, decisionReceipts].compactMap { $0 }.allSatisfy { $0 >= 0 }
        }
    }

    struct IntelligenceProfile: Decodable, Sendable {
        struct Motivation: Decodable, Sendable { let energy: Bool; let hunger: Bool; let threatAvoidance: Bool; let exploration: Bool; let reproduction: Bool }
        struct Social: Decodable, Sendable { let style: String; let cooperativeHunt: Bool; let parentalCare: Bool; let boundedRelationshipMemory: Int }
        struct Learning: Decodable, Sendable { let enabled: Bool; let worldLocal: Bool; let maxRecords: Int; let decay: String; let crossWorldImport: Bool }
        struct Constraints: Decodable, Sendable { let resourceConservation: Bool; let habitatAdmission: Bool; let lifeMode: Bool; let capacity: Bool }
        struct Simulation: Decodable, Sendable { let defaultOn: Bool; let model: String; let nativeOwner: String; let scientificStatus: String }
        let version: Int
        let speciesId: String
        let shape: String?
        let schooling: Bool
        let senses: [String]
        let motivationModel: Motivation
        let socialModel: Social
        let learningModel: Learning
        let hardConstraints: Constraints
        let simulation: Simulation
        func validate() -> Bool {
            validVersion(version) && NOSceneSchema.id(speciesId) && senses.count <= 16 && Set(senses).count == senses.count &&
            ["family", "school", "solitary"].contains(socialModel.style) && (0...8).contains(socialModel.boundedRelationshipMemory) &&
            learningModel.enabled && learningModel.worldLocal && learningModel.maxRecords == 8 && !learningModel.crossWorldImport &&
            simulation.defaultOn && simulation.nativeOwner == "ecology_engine" && simulation.scientificStatus == "simulation_approximation"
        }
    }

    struct IntelligenceCompare: Decodable, Sendable {
        let version: Int
        let profiles: [IntelligenceProfile]
        let ecologyWrites: Bool
        func validate() -> Bool { validVersion(version) && profiles.count <= 8 && profiles.allSatisfy { $0.validate() } && ecologyWrites == false }
    }

    struct IntelligenceExplain: Decodable, Sendable {
        let version: Int
        let worldId: String
        let worldEpoch: Int
        let uuid: String
        let speciesId: String?
        let action: String?
        let behaviorEvidence: JSONValue?
        let decisionEvidence: JSONValue?
        let learning: JSONValue?
        let causalClaim: Bool
        let scientificStatus: String
        let ecologyWrites: Bool
        func validate() -> Bool {
            validVersion(version) && NOWorlds.validID(worldId) && (0..<2147483647).contains(worldEpoch) &&
            NOLifeValidation.validID(uuid) && speciesId.map(NOSceneSchema.id) ?? true && !causalClaim &&
            scientificStatus == "committed_observation_only" && ecologyWrites == false
        }
    }

    struct Privacy: Decodable, Sendable {
        let hardwareUpload: Bool
        let preciseLocationUpload: Bool
        let privateFilesUpload: Bool
        let diagnosticsLocalOnly: Bool
        var valid: Bool { !hardwareUpload && !preciseLocationUpload && !privateFilesUpload && diagnosticsLocalOnly }
    }

    struct ProductStatus: Decodable, Sendable {
        let version: Int
        let worlds: NOWorlds.Listing
        let science: ScienceStatus
        let sciencePack: SciencePackStatus
        let mesh: MeshStatus
        let intelligence: IntelligenceStatus
        let privacy: Privacy
        let ecologyWrites: Bool
        func validate() throws {
            guard validVersion(version), science.validate(), sciencePack.validate(), mesh.validate(), intelligence.validate(), privacy.valid, ecologyWrites == false else { throw Failure.invalid }
            try worlds.validate()
        }
    }

    struct BackupFile: Decodable, Sendable {
        let path: String
        let bytes: Int
        let sha256: String
        var valid: Bool { !path.isEmpty && path.utf8.count <= 512 && bytes >= 0 && hex64(sha256) }
    }

    struct BackupManifest: Decodable, Sendable {
        let version: Int
        let state: String
        let worldCount: Int?
        let archivedCount: Int?
        let files: [BackupFile]?
        let includesTrustKeys: Bool?
        let includesPrivateFiles: Bool?
        let ecologyWrites: Bool
        func validate() -> Bool {
            validVersion(version) && ["valid", "blocked", "blocked_transition"].contains(state) &&
            worldCount.map { $0 >= 0 } ?? true && archivedCount.map { $0 >= 0 } ?? true &&
            files.map { $0.count <= 300 && $0.allSatisfy(\.valid) } ?? true &&
            includesTrustKeys != true && includesPrivateFiles != true && ecologyWrites == false
        }
    }

    struct LifePassport: Decodable, Sendable {
        struct Current: Decodable, Sendable { let ageSeconds: Double?; let stage: String?; let healthIndex: Double? }
        let version: Int
        let worldId: String
        let worldEpoch: Int
        let uuid: String
        let speciesId: String?
        let state: String
        let bornAt: Double?
        let deathAt: Double?
        let removedAt: Double?
        let current: Current?
        let parentsCount: Int
        let childrenCount: Int
        let generation: Int?
        let birthsTotal: Int?
        let deathsTotal: Int?
        let historyScope: String
        let ecologyWrites: Bool
        func validate() -> Bool {
            validVersion(version) && NOWorlds.validID(worldId) && (0..<2147483647).contains(worldEpoch) && NOLifeValidation.validID(uuid) &&
            speciesId.map(NOSceneSchema.id) ?? true && ["living", "deceased", "removed"].contains(state) &&
            [parentsCount, childrenCount].allSatisfy { $0 >= 0 } && generation.map { $0 >= 0 } ?? true &&
            birthsTotal.map { $0 >= 0 } ?? true && deathsTotal.map { $0 >= 0 } ?? true && historyScope == "committed_world_local" && ecologyWrites == false
        }
    }

    struct Diagnostics: Decodable, Sendable {
        let version: Int
        let scope: String
        let performance: [String: JSONValue]
        let hardwareUpload: Bool
        let privateFilesUpload: Bool
        let ecologyWrites: Bool
        func validate() -> Bool { validVersion(version) && scope == "local_redacted" && !hardwareUpload && !privateFilesUpload && ecologyWrites == false }
    }

    struct ExperimentWorld: Decodable, Sendable {
        let id: String
        let config: [String: JSONValue]?
        let population: Int
        let state: String?
        var valid: Bool { NOWorlds.validID(id) && (0...1000).contains(population) }
    }

    struct ExperimentPreview: Decodable, Sendable {
        let version: Int
        let state: String
        let worlds: [ExperimentWorld]
        let writesAllowed: Bool
        let ecologyWrites: Bool
        func validate() -> Bool { validVersion(version) && state == "preview_only" && worlds.count <= 32 && worlds.allSatisfy(\.valid) && !writesAllowed && !ecologyWrites }
    }

    struct NotificationDeliveries: Decodable, Sendable {
        let pending: Int
        let retry: Int
        let inflight: Int
        let delivered: Int
        let dead: Int
        let superseded: Int
        let expired: Int
        var valid: Bool { [pending, retry, inflight, delivered, dead, superseded, expired].allSatisfy { $0 >= 0 } }
    }

    struct NotifyStatus: Decodable, Sendable {
        let version: Int
        let available: Bool
        let provider: String
        let subscriptions: Int
        let enabledSubscriptions: Int
        let events: Int
        let deliveries: NotificationDeliveries
        let providerCredentialsOnNode: Bool
        let ecologyWrites: Bool
        func validate() -> Bool {
            validVersion(version) && available && provider == "external_apns_not_configured" &&
            subscriptions >= 0 && enabledSubscriptions >= 0 && enabledSubscriptions <= subscriptions && events >= 0 &&
            deliveries.valid && !providerCredentialsOnNode && !ecologyWrites
        }
    }

    struct NotifySubscription: Decodable, Sendable {
        let version: Int
        let subscriptionId: String
        let deviceId: String
        let worldId: String
        let worldEpoch: Int
        let platform: String
        let environment: String
        let endpointDigest: String
        let locale: String
        let eventKinds: [String]
        let enabled: Bool
        let revision: Int
        let createdAt: Double
        let updatedAt: Double
        let lastSeen: Double
        let ecologyWrites: Bool
        func validate(device: UUID, world: NOPopulationWorld) -> Bool {
            validVersion(version) && NOPlanV3.hex64(subscriptionId) &&
            UUID(uuidString: deviceId)?.uuidString.lowercased() == device.uuidString.lowercased() &&
            worldId == world.id && worldEpoch == world.epoch && platform == "ios" &&
            ["sandbox", "production"].contains(environment) && hex64(endpointDigest) &&
            supportedLocale(locale) && !eventKinds.isEmpty && eventKinds.count <= NOPushV1.supportedKinds.count &&
            Set(eventKinds).count == eventKinds.count && eventKinds.allSatisfy(NOPushV1.supportedKinds.contains) &&
            revision >= 0 && createdAt.isFinite && updatedAt >= createdAt && lastSeen >= updatedAt && ecologyWrites == false
        }
        private func supportedLocale(_ value: String) -> Bool { NOPushV1.supportedLocales.contains(value) }
    }

    struct MutationReceipt: Decodable, Sendable {
        let version: Int?
        let requestId: String?
        let ecologyWrites: Bool?
        func validate() -> Bool { ecologyWrites != true && requestId.map { UUID(uuidString: $0)?.uuidString.lowercased() == $0 } ?? true }
    }
}
