import UIKit

/// Shared presentation and cache helpers for the Pi-owned V3.2 projections.
/// The cache is deliberately app-local and contains only signed/validated
/// knowledge projections; it is never sent back to the aquarium.
@MainActor
enum NOPlanV3UI {
    static func query<T: Decodable>(_ type: T.Type, session: NODeviceSession, command: NODeviceCommand, generation: UUID) async throws -> T {
        let bytes = try await session.queryLife(command, generation: generation)
        return try NODeviceDecoder.decode(type, from: bytes)
    }

    static func clear(_ stack: UIStackView) {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }

    static func date(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "—" }
        return Date(timeIntervalSince1970: value).formatted(date: .abbreviated, time: .standard)
    }

    static func bool(_ value: Bool) -> String { NOL10n.text(value ? "common.yes" : "common.no") }

    /// Protocol projections intentionally use stable machine values. Keep
    /// those values out of the user-facing platform screens while retaining a
    /// readable fallback for a value introduced by a newer Pi build.
    static func value(_ domain: String, _ raw: String) -> String {
        let key = "platform.value.\(domain).\(raw)"
        let localized = NOL10n.text(key)
        return localized == key ? humanized(raw) : localized
    }

    static func universeState(_ raw: String) -> String {
        localized("universe.state.\(raw)", fallback: humanized(raw))
    }

    static func world(_ raw: String) -> String {
        if raw == "legacy" { return localized("worlds.legacy", fallback: humanized(raw)) }
        for prefix in ["universe.ocean.", "worlds.biome."] {
            let localized = NOL10n.text(prefix + raw)
            if localized != prefix + raw { return localized }
        }
        return value("world", raw)
    }

    static func worldState(_ raw: String) -> String {
        localized("worlds.state.\(raw)", fallback: humanized(raw))
    }

    static func scienceKind(_ raw: String) -> String {
        localized("science.kind.\(raw)", fallback: humanized(raw))
    }

    static func scienceAutoValue(_ domain: String, _ raw: String) -> String {
        localized("science.auto.value.\(domain).\(raw)", fallback: humanized(raw))
    }

    static func key(_ prefix: String, _ raw: String) -> String {
        localized(prefix + raw, fallback: humanized(raw))
    }

    private static func localized(_ key: String, fallback: String) -> String {
        let localized = NOL10n.text(key)
        return localized == key ? fallback : localized
    }

    private static func humanized(_ raw: String) -> String {
        raw.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .localizedCapitalized
    }

    static func json(_ value: NOPlanV3.JSONValue?, indent: String = "") -> String {
        guard let value else { return "—" }
        switch value {
        case .null: return "null"
        case .bool(let value): return value ? "true" : "false"
        case .integer(let value): return String(value)
        case .number(let value): return value.formatted(.number.precision(.fractionLength(0...4)))
        case .string(let value): return value
        case .array(let values):
            return values.map { json($0, indent: indent + "  ") }.joined(separator: ", ")
        case .object(let values):
            return values.keys.sorted().compactMap { key in
                guard let value = values[key] else { return nil }
                return key + ": " + json(value, indent: indent + "  ")
            }.joined(separator: "\n")
        }
    }

    static func open(_ raw: String, from owner: UIViewController) {
        guard let components = URLComponents(string: raw), components.scheme == "https", components.user == nil, components.password == nil, let url = components.url else { return }
        let alert = UIAlertController(title: NOL10n.text("science.external"), message: components.host, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NOL10n.text("common.cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: NOL10n.text("common.ok"), style: .default) { _ in UIApplication.shared.open(url) })
        owner.present(alert, animated: true)
    }
}

nonisolated enum NOPlanV3KnowledgeCache {
    private static let name = "science-knowledge-v1.json"

    private static var url: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("NeonOcean", isDirectory: true).appendingPathComponent(name)
    }

    static func load() -> Data? {
        guard let url, let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber, size.intValue <= 4 * 1024 * 1024 else { return nil }
        return try? Data(contentsOf: url, options: [.mappedIfSafe])
    }

    static func save(_ data: Data) {
        guard data.count <= 4 * 1024 * 1024, let url else { return }
        let directory = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            // Offline fallback is optional. A failed local cache must not
            // affect the Pi-owned query or the current aquarium.
        }
    }
}

nonisolated enum NOPlanV3ScienceAutoCache {
    private static let directory = "science-auto-v1"
    private static let maxBytes = 4 * 1024 * 1024

    private static func url(_ endpoint: String) -> URL? {
        guard ["status", "sources", "knowledge", "candidates", "sync"].contains(endpoint),
              let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("NeonOcean", isDirectory: true)
            .appendingPathComponent(directory, isDirectory: true)
            .appendingPathComponent(endpoint + ".json")
    }

    static func load(_ endpoint: String) -> Data? {
        guard let url = url(endpoint),
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber, size.intValue <= maxBytes else { return nil }
        return try? Data(contentsOf: url, options: [.mappedIfSafe])
    }

    static func save(_ endpoint: String, data: Data) {
        guard data.count <= maxBytes, let url = url(endpoint) else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            // A cache failure must never turn a successful Pi query into an
            // app error; it only removes the optional offline fallback.
        }
    }
}

@MainActor
final class NOScienceKnowledgeViewController: NODeviceAwareViewController {
    private let speciesID: String?
    private let search = UISearchBar()
    private let rows = UIStackView()
    private let message = NOComponents.label("", secondary: true)
    private lazy var kindButton = NOComponents.button(NOL10n.text("science.kind.all"), symbol: "line.3.horizontal.decrease.circle") { [weak self] in self?.chooseKind() }
    private lazy var refresh = NOComponents.button(NOL10n.text("device.refresh"), symbol: "arrow.clockwise") { [weak self] in self?.reload() }
    private var knowledge: NOPlanV3.ScienceKnowledge?
    private var candidates: NOPlanV3.ScienceCandidatesResponse?
    private var evidence: NOPlanV3.ScienceEvidenceResponse?
    private var generation: UUID?
    private var visible = false
    private var attempted = false
    private var loading = false
    private var selectedKind: String?
    private var offline = false
    private var autoStatus: NOPlanV3.ScienceAutoStatus?
    private var autoSources: NOPlanV3.ScienceAutoSources?
    private var autoKnowledge: NOPlanV3.ScienceAutoKnowledge?
    private var autoCandidates: NOPlanV3.ScienceAutoCandidates?
    private var autoSync: NOPlanV3.ScienceAutoSync?
    private var autoOffline = false

    private var supportsLegacy: Bool {
        deviceSession.snapshot.dashboard.info?.capabilities.contains("science_knowledge_v1") == true
    }

    private var supportsAuto: Bool {
        deviceSession.snapshot.dashboard.info?.capabilities.contains("science_auto_v1") == true
    }

    private var canMutateAuto: Bool {
        let snapshot = deviceSession.snapshot
        return supportsAuto && snapshot.sceneAuthorized && snapshot.details?.authorization?.role == .owner
    }

    init(deviceSession: NODeviceSession, speciesID: String? = nil) {
        self.speciesID = speciesID
        super.init(deviceSession: deviceSession)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("science.title"))
        heading(NOL10n.text("science.title"), detail: NOL10n.text("science.hint"))
        addDeviceStatus()
        search.placeholder = NOL10n.text("life.search")
        search.autocapitalizationType = .none
        search.delegate = self
        rows.axis = .vertical
        rows.spacing = 10
        add(message); add(search); add(kindButton); add(refresh)
        add(NOComponents.button(NOL10n.text("science.offlineLibrary"), symbol: "book") { [weak self] in
            guard let self else { return }
            self.navigationController?.pushViewController(NOEducationIndexViewController(), animated: true)
        })
        add(rows)
        renderDevice(deviceSession.snapshot)
    }

    override func viewWillAppear(_ animated: Bool) {
        visible = true
        super.viewWillAppear(animated)
        if !attempted { load() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        visible = false
        super.viewWillDisappear(animated)
    }

    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        if generation != snapshot.connectionGeneration {
            generation = snapshot.connectionGeneration
            attempted = false
            knowledge = nil
            candidates = nil
            evidence = nil
            offline = false
            autoStatus = nil
            autoSources = nil
            autoKnowledge = nil
            autoCandidates = nil
            autoSync = nil
            autoOffline = false
        }
        refresh.isEnabled = snapshot.canQueryLife && !loading
        kindButton.isEnabled = !loading
        if visible && !attempted && snapshot.canQueryLife { load() }
        draw()
    }

    private func load() {
        guard !loading, let generation, deviceSession.snapshot.canQueryLife,
              generation == deviceSession.snapshot.connectionGeneration else { return }
        attempted = true
        loading = true
        offline = false
        message.text = NOL10n.text("science.loading")
        draw()
        let session = deviceSession
        Task { [weak self] in
            guard let self else { return }
            do {
                if self.supportsAuto {
                    await self.loadAuto(session: session, generation: generation)
                }
                if self.supportsLegacy {
                    let raw = try await session.queryLife(.scienceKnowledge(speciesId: self.speciesID, kind: nil, limit: 512), generation: generation)
                    let value = try NODeviceDecoder.decode(NOPlanV3.ScienceKnowledge.self, from: raw)
                    guard value.validate(), session.snapshot.connectionGeneration == generation else { throw NOPlanV3.Failure.invalid }
                    NOPlanV3KnowledgeCache.save(raw)
                    self.knowledge = value
                    if self.speciesID == nil {
                        self.candidates = try? await NOPlanV3UI.query(NOPlanV3.ScienceCandidatesResponse.self, session: session, command: .scienceCandidates(speciesId: nil, status: nil), generation: generation)
                        self.evidence = try? await NOPlanV3UI.query(NOPlanV3.ScienceEvidenceResponse.self, session: session, command: .scienceEvidence(speciesId: nil), generation: generation)
                    }
                }
            } catch {
                if self.supportsLegacy {
                    if let data = NOPlanV3KnowledgeCache.load(),
                       let value = try? JSONDecoder().decode(NOPlanV3.ScienceKnowledge.self, from: data), value.validate() {
                        self.knowledge = value
                        self.offline = true
                    } else {
                        self.knowledge = nil
                    }
                }
            }
            guard self.visible, self.generation == generation, session.snapshot.connectionGeneration == generation else { return }
            self.loading = false
            let hasProjection = self.knowledge != nil || self.autoStatus != nil || self.autoKnowledge != nil
            self.message.text = !hasProjection ? NOL10n.text("science.unavailable") : (self.offline || self.autoOffline) ? NOL10n.text("science.offline") : NOL10n.text("science.synced")
            self.draw()
        }
    }

    private func reload() {
        attempted = false
        load()
    }

    private func loadAuto(session: NODeviceSession, generation: UUID) async {
        autoOffline = false
        do {
            let raw = try await session.queryLife(.scienceAutoStatus, generation: generation)
            let value = try NODeviceDecoder.decode(NOPlanV3.ScienceAutoStatus.self, from: raw)
            guard value.validate() else { throw NOPlanV3.Failure.invalid }
            autoStatus = value
            NOPlanV3ScienceAutoCache.save("status", data: raw)
        } catch {
            if let data = NOPlanV3ScienceAutoCache.load("status"),
               let value = try? JSONDecoder().decode(NOPlanV3.ScienceAutoStatus.self, from: data), value.validate() {
                autoStatus = value
                autoOffline = true
            }
        }
        if deviceSession.snapshot.dashboard.info?.capabilities.contains("science_auto_sources_v1") == true {
            do {
                let raw = try await session.queryLife(.scienceAutoSources, generation: generation)
                let value = try NODeviceDecoder.decode(NOPlanV3.ScienceAutoSources.self, from: raw)
                guard value.validate() else { throw NOPlanV3.Failure.invalid }
                autoSources = value
                NOPlanV3ScienceAutoCache.save("sources", data: raw)
            } catch {
                if let data = NOPlanV3ScienceAutoCache.load("sources"),
                   let value = try? JSONDecoder().decode(NOPlanV3.ScienceAutoSources.self, from: data), value.validate() {
                    autoSources = value
                    autoOffline = true
                }
            }
        }
        if deviceSession.snapshot.dashboard.info?.capabilities.contains("science_auto_knowledge_v1") == true {
            do {
                let raw = try await session.queryLife(.scienceAutoKnowledge(speciesId: speciesID, kind: nil, limit: 256), generation: generation)
                let value = try NODeviceDecoder.decode(NOPlanV3.ScienceAutoKnowledge.self, from: raw)
                guard value.validate() else { throw NOPlanV3.Failure.invalid }
                autoKnowledge = value
                NOPlanV3ScienceAutoCache.save("knowledge", data: raw)
            } catch {
                if let data = NOPlanV3ScienceAutoCache.load("knowledge"),
                   let value = try? JSONDecoder().decode(NOPlanV3.ScienceAutoKnowledge.self, from: data), value.validate() {
                    autoKnowledge = value
                    autoOffline = true
                }
            }
        }
        if deviceSession.snapshot.dashboard.info?.capabilities.contains("science_auto_candidates_v1") == true {
            do {
                let raw = try await session.queryLife(.scienceAutoCandidates(speciesId: speciesID, state: nil, limit: 256), generation: generation)
                let value = try NODeviceDecoder.decode(NOPlanV3.ScienceAutoCandidates.self, from: raw)
                guard value.validate() else { throw NOPlanV3.Failure.invalid }
                autoCandidates = value
                NOPlanV3ScienceAutoCache.save("candidates", data: raw)
            } catch {
                if let data = NOPlanV3ScienceAutoCache.load("candidates"),
                   let value = try? JSONDecoder().decode(NOPlanV3.ScienceAutoCandidates.self, from: data), value.validate() {
                    autoCandidates = value
                    autoOffline = true
                }
            }
        }
        if deviceSession.snapshot.dashboard.info?.capabilities.contains("science_auto_sync_v1") == true {
            do {
                let raw = try await session.queryLife(.scienceAutoSync, generation: generation)
                let value = try NODeviceDecoder.decode(NOPlanV3.ScienceAutoSync.self, from: raw)
                guard value.validate() else { throw NOPlanV3.Failure.invalid }
                autoSync = value
                NOPlanV3ScienceAutoCache.save("sync", data: raw)
            } catch {
                if let data = NOPlanV3ScienceAutoCache.load("sync"),
                   let value = try? JSONDecoder().decode(NOPlanV3.ScienceAutoSync.self, from: data), value.validate() {
                    autoSync = value
                    autoOffline = true
                }
            }
        }
    }

    private func chooseKind() {
        let sheet = UIAlertController(title: NOL10n.text("science.kind.title"), message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: NOL10n.text("science.kind.all"), style: .default) { [weak self] _ in self?.selectedKind = nil; self?.draw() })
        for kind in NOPlanV3.scienceKinds.sorted() {
            sheet.addAction(UIAlertAction(title: NOPlanV3UI.scienceKind(kind), style: .default) { [weak self] _ in self?.selectedKind = kind; self?.draw() })
        }
        sheet.addAction(UIAlertAction(title: NOL10n.text("common.cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = kindButton
        sheet.popoverPresentationController?.sourceRect = kindButton.bounds
        present(sheet, animated: true)
    }

    private func draw() {
        NOLifePresentation.clear(rows)
        kindButton.setTitle(selectedKind.map(NOPlanV3UI.scienceKind) ?? NOL10n.text("science.kind.all"), for: .normal)
        drawAutoOverview()
        drawAutoKnowledge()
        guard let knowledge else {
            if !loading && autoStatus == nil && autoKnowledge == nil { rows.addArrangedSubview(NOComponents.label(NOL10n.text("science.empty"), secondary: true)) }
            return
        }
        var header = [NOL10n.text("science.package") + ": " + (knowledge.packageVersion ?? NOL10n.text("science.uninstalled")),
                      NOL10n.text("science.entries") + ": " + String(knowledge.entries.count) + (knowledge.total.map { "/" + String($0) } ?? "")]
        if let candidates, let evidence {
            header.append(NOL10n.text("science.reviewed") + ": " + String(candidates.candidates.count) + " / " + String(evidence.evidence.count))
        }
        rows.addArrangedSubview(NOComponents.card([NOComponents.label(NOL10n.text("science.summary"), style: .headline), NOComponents.label(header.joined(separator: "\n"), secondary: true)]))
        let term = (search.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let values = knowledge.entries.filter {
            (selectedKind == nil || $0.kind == selectedKind) &&
            (term.isEmpty || $0.speciesId.localizedCaseInsensitiveContains(term) || $0.summary.localizedCaseInsensitiveContains(term) || $0.kind.localizedCaseInsensitiveContains(term))
        }.sorted { ($0.speciesId, $0.kind) < ($1.speciesId, $1.kind) }
        for entry in values {
            let title = NOLifePresentation.species(entry.speciesId) + " · " + NOPlanV3UI.scienceKind(entry.kind)
            let detail = entry.summary + "\n" + NOL10n.text(entry.approximation ? "science.approximation" : "science.verified") + " · " + entry.license
            rows.addArrangedSubview(NOComponents.row(title: title, detail: detail, symbol: "book.closed") { [weak self] in
                self?.navigationController?.pushViewController(NOScienceKnowledgeDetailViewController(entry: entry), animated: true)
            })
        }
        if values.isEmpty { rows.addArrangedSubview(NOComponents.label(NOL10n.text("life.noMatch"), secondary: true)) }
    }

    private func drawAutoOverview() {
        guard let status = autoStatus else { return }
        var lines = [
            NOL10n.text("science.auto.state") + ": " + (status.paused ? NOL10n.text("science.auto.paused") : NOL10n.text("science.auto.active")),
            NOL10n.text("science.auto.sources") + ": " + String(status.registeredSources) + "/" + String(status.configuredSources) + " · " + NOL10n.text("science.auto.healthy") + " " + String(status.healthySources),
            NOL10n.text("science.auto.due") + ": " + String(status.dueSources),
            NOL10n.text("science.auto.records") + ": " + String(status.eligibleRecords) + " · " + NOL10n.text("science.auto.quarantined") + " " + String(status.quarantinedRecords),
            NOL10n.text("science.auto.revisions") + ": " + String(status.knowledgeRevisions),
            NOL10n.text("science.auto.candidates") + ": " + String(status.candidateCount) + " · " + NOL10n.text("science.auto.activeCandidates") + " " + String(status.activeCandidates),
            NOL10n.text("science.auto.lastFetch") + ": " + (status.lastFetchSuccess.map(NOPlanV3UI.date) ?? "—"),
            NOL10n.text("science.auto.nextAttempt") + ": " + (status.nextAttempt.map(NOPlanV3UI.date) ?? "—"),
            NOL10n.text("science.auto.networkFetch") + ": " + NOPlanV3UI.bool(status.networkFetch),
            NOL10n.text("science.auto.reason") + ": " + NOPlanV3UI.scienceAutoValue("reason", status.lastReason)
        ]
        if let deferReason = status.deferReason { lines.append(NOL10n.text("science.auto.defer") + ": " + NOPlanV3UI.scienceAutoValue("deferReason", deferReason)) }
        if let lastError = status.lastErrorCode { lines.append(NOL10n.text("science.auto.error") + ": " + NOPlanV3UI.scienceAutoValue("error", lastError)) }
        lines.append(NOL10n.text("science.auto.syncState") + ": " + NOPlanV3UI.scienceAutoValue("syncState", status.syncState))
        var values: [UIView] = [NOComponents.label(NOL10n.text("science.auto.title"), style: .headline), NOComponents.label(lines.joined(separator: "\n"), secondary: true)]
        if autoOffline { values.append(NOComponents.label(NOL10n.text("science.auto.cached"), secondary: true)) }
        let links = UIStackView(); links.axis = .vertical; links.spacing = 8
        if autoSources != nil {
            links.addArrangedSubview(NOComponents.button(NOL10n.text("science.auto.openSources"), symbol: "list.bullet.rectangle") { [weak self] in
                guard let self else { return }
                self.navigationController?.pushViewController(NOScienceAutoSourcesViewController(deviceSession: self.deviceSession, initial: self.autoSources), animated: true)
            })
        }
        if autoCandidates != nil {
            links.addArrangedSubview(NOComponents.button(NOL10n.text("science.auto.openCandidates"), symbol: "checkmark.seal") { [weak self] in
                guard let self else { return }
                self.navigationController?.pushViewController(NOScienceAutoCandidatesViewController(deviceSession: self.deviceSession, speciesID: self.speciesID, initial: self.autoCandidates), animated: true)
            })
        }
        if autoSync != nil {
            links.addArrangedSubview(NOComponents.button(NOL10n.text("science.auto.openSync"), symbol: "arrow.triangle.2.circlepath") { [weak self] in
                guard let self else { return }
                self.navigationController?.pushViewController(NOScienceAutoSyncViewController(deviceSession: self.deviceSession, initial: self.autoSync), animated: true)
            })
        }
        if canMutateAuto {
            links.addArrangedSubview(NOComponents.button(status.paused ? NOL10n.text("science.auto.resume") : NOL10n.text("science.auto.pause"), symbol: status.paused ? "play.fill" : "pause.fill") { [weak self] in self?.toggleAuto() })
            links.addArrangedSubview(NOComponents.button(NOL10n.text("science.auto.runNow"), symbol: "bolt.fill") { [weak self] in self?.runAutoNow() })
        } else {
            values.append(NOComponents.label(NOL10n.text("science.auto.readOnly"), secondary: true))
        }
        if !links.arrangedSubviews.isEmpty { values.append(links) }
        rows.addArrangedSubview(NOComponents.card(values))
    }

    private func drawAutoKnowledge() {
        guard let autoKnowledge else { return }
        let term = (search.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let values = autoKnowledge.entries.filter {
            (selectedKind == nil || $0.kind == selectedKind) &&
            (term.isEmpty || $0.speciesId.localizedCaseInsensitiveContains(term) || $0.statement.localizedCaseInsensitiveContains(term) || $0.kind.localizedCaseInsensitiveContains(term))
        }.sorted { ($0.speciesId, $0.kind, $0.recordId) < ($1.speciesId, $1.kind, $1.recordId) }
        rows.addArrangedSubview(NOComponents.label(NOL10n.text("science.auto.knowledge"), style: .headline))
        for entry in values {
            let title = NOLifePresentation.species(entry.speciesId) + " · " + NOPlanV3UI.scienceKind(entry.kind)
            let detail = entry.statement + "\n" + NOL10n.text("science.auto.confidence") + ": " + entry.confidence.formatted(.percent.precision(.fractionLength(0))) + " · " + entry.sourceId
            rows.addArrangedSubview(NOComponents.row(title: title, detail: detail, symbol: "sparkles") { [weak self] in
                guard let self else { return }
                self.navigationController?.pushViewController(NOScienceAutoKnowledgeDetailViewController(deviceSession: self.deviceSession, entry: entry), animated: true)
            })
        }
        if values.isEmpty { rows.addArrangedSubview(NOComponents.label(NOL10n.text("life.noMatch"), secondary: true)) }
    }

    private func toggleAuto() {
        guard let generation, let status = autoStatus, canMutateAuto, !loading else { return }
        loading = true; message.text = NOL10n.text("science.auto.working"); draw()
        let session = deviceSession
        Task { [weak self] in
            guard let self else { return }
            do {
                if status.paused { _ = try await session.scienceAutoResume(generation: generation) }
                else { _ = try await session.scienceAutoPause(generation: generation) }
                guard self.generation == generation else { return }
                self.loading = false; self.attempted = false; self.load()
            } catch {
                self.loading = false
                self.message.text = NOL10n.text("science.auto.operationFailed")
                self.draw()
            }
        }
    }

    private func runAutoNow() {
        guard let generation, canMutateAuto, !loading else { return }
        loading = true; message.text = NOL10n.text("science.auto.working"); draw()
        let session = deviceSession
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await session.scienceAutoRun(maxSources: 2, generation: generation)
                guard self.generation == generation else { return }
                self.loading = false; self.attempted = false; self.load()
            } catch {
                self.loading = false
                self.message.text = NOL10n.text("science.auto.operationFailed")
                self.draw()
            }
        }
    }
}

extension NOScienceKnowledgeViewController: UISearchBarDelegate {
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) { draw() }
    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) { searchBar.resignFirstResponder() }
}

@MainActor
final class NOScienceKnowledgeDetailViewController: NOBaseViewController {
    private let entry: NOPlanV3.ScienceKnowledgeEntry

    init(entry: NOPlanV3.ScienceKnowledgeEntry) {
        self.entry = entry
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("science.detail"))
        heading(NOLifePresentation.species(entry.speciesId), detail: NOPlanV3UI.scienceKind(entry.kind))
        add(NOComponents.card([
            NOComponents.label(entry.summary),
            NOComponents.label(NOL10n.text(entry.approximation ? "science.approximationHint" : "science.verifiedHint"), secondary: true),
            NOComponents.label(NOL10n.text("science.license") + ": " + entry.license, secondary: true)
        ]))
        var sources: [UIView] = [NOComponents.label(NOL10n.text("science.sources"), style: .headline)]
        for source in entry.sources {
            sources.append(NOComponents.button(source, symbol: "arrow.up.right.square") { [weak self] in
                guard let self else { return }
                NOPlanV3UI.open(source, from: self)
            })
        }
        add(NOComponents.card(sources))
        add(NOComponents.button(NOL10n.text("science.offlineLibrary"), symbol: "book") { [weak self] in
            guard let self else { return }
            self.navigationController?.pushViewController(NOEducationLibrary.page(species: entry.speciesId, displayName: nil), animated: true)
        })
    }
}

@MainActor
final class NOScienceAutoSourcesViewController: NODeviceAwareViewController {
    private let rows = UIStackView()
    private let message = NOComponents.label("", secondary: true)
    private lazy var refresh = NOComponents.button(NOL10n.text("device.refresh"), symbol: "arrow.clockwise") { [weak self] in self?.reload() }
    private var generation: UUID?
    private var loaded = false
    private var loading = false
    private var sources: NOPlanV3.ScienceAutoSources?

    init(deviceSession: NODeviceSession, initial: NOPlanV3.ScienceAutoSources? = nil) {
        sources = initial
        loaded = initial != nil
        super.init(deviceSession: deviceSession)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("science.auto.sources"))
        heading(NOL10n.text("science.auto.sources"), detail: NOL10n.text("science.auto.sourcesHint"))
        addDeviceStatus()
        rows.axis = .vertical; rows.spacing = 10
        add(message); add(refresh); add(rows)
        renderDevice(deviceSession.snapshot)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if sources == nil { loaded = false }
        load()
    }

    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        if generation != snapshot.connectionGeneration {
            generation = snapshot.connectionGeneration
            loaded = false
            sources = nil
        }
        refresh.isEnabled = snapshot.canQueryLife && !loading
        if viewIfLoaded?.window != nil && !loaded { load() }
        draw()
    }

    private func load() {
        guard !loading, !loaded, let generation,
              deviceSession.snapshot.canQueryLife,
              generation == deviceSession.snapshot.connectionGeneration else { return }
        loaded = true; loading = true; message.text = NOL10n.text("science.loading")
        let session = deviceSession
        Task { [weak self] in
            guard let self else { return }
            do {
                let value = try await session.scienceAutoSources(generation: generation)
                guard self.generation == generation else { return }
                self.sources = value
                self.message.text = NOL10n.text("science.synced")
            } catch {
                self.message.text = NOL10n.text("science.auto.unavailable")
            }
            self.loading = false
            self.draw()
        }
    }

    private func reload() {
        loaded = false
        load()
    }

    private func draw() {
        NOLifePresentation.clear(rows)
        guard let sources else {
            if !loading { rows.addArrangedSubview(NOComponents.label(NOL10n.text("science.auto.noSources"), secondary: true)) }
            return
        }
        for source in sources.sources {
            var details = [
                NOL10n.text("science.auto.policyState") + ": " + NOPlanV3UI.scienceAutoValue("policyState", source.policyState),
                NOL10n.text("science.auto.enabled") + ": " + NOPlanV3UI.bool(source.enabled),
                NOL10n.text("science.auto.policyVersion") + ": " + source.policyVersion,
                NOL10n.text("science.auto.defaultLicense") + ": " + (source.defaultLicense ?? "—"),
                NOL10n.text("science.auto.accessMode") + ": " + NOPlanV3UI.scienceAutoValue("accessMode", source.accessMode),
                NOL10n.text("science.auto.categories") + ": " + source.categories.map(NOPlanV3UI.scienceKind).joined(separator: ", "),
                NOL10n.text("science.auto.accepted") + ": " + String(source.sourceAccepted) + " · " + NOL10n.text("science.auto.rejected") + " " + String(source.sourceRejected),
                NOL10n.text("science.auto.lastAttempt") + ": " + NOPlanV3UI.date(source.lastAttempt ?? 0),
                NOL10n.text("science.auto.policyChecked") + ": " + NOPlanV3UI.date(source.policyChecked),
                NOL10n.text("science.auto.nextAttempt") + ": " + NOPlanV3UI.date(source.nextAttempt)
            ]
            if let lastError = source.lastErrorCode { details.append(NOL10n.text("science.auto.error") + ": " + NOPlanV3UI.scienceAutoValue("error", lastError)) }
            var values: [UIView] = [NOComponents.label(source.name, style: .headline), NOComponents.label(details.joined(separator: "\n"), secondary: true)]
            values.append(NOComponents.label(NOL10n.text("science.auto.domains") + ": " + source.domains.joined(separator: ", "), secondary: true))
            values.append(NOComponents.button(NOL10n.text("science.auto.openPolicy"), symbol: "doc.text") { [weak self] in
                guard let self else { return }
                NOPlanV3UI.open(source.policyUrl, from: self)
            })
            values.append(NOComponents.button(NOL10n.text("science.auto.openEndpoint"), symbol: "arrow.up.right.square") { [weak self] in
                guard let self else { return }
                NOPlanV3UI.open(source.endpoint, from: self)
            })
            if deviceSession.snapshot.sceneAuthorized && deviceSession.snapshot.details?.authorization?.role == .owner &&
                deviceSession.snapshot.dashboard.info?.capabilities.contains("science_auto_v1") == true &&
                !["blocked", "withdrawn"].contains(source.policyState) {
                let paused = !source.enabled || source.policyState == "paused"
                values.append(NOComponents.button(paused ? NOL10n.text("science.auto.resumeSource") : NOL10n.text("science.auto.pauseSource"), symbol: paused ? "play.fill" : "pause.fill") { [weak self] in
                    self?.toggle(sourceID: source.sourceId, paused: paused)
                })
            }
            rows.addArrangedSubview(NOComponents.card(values))
        }
    }

    private func toggle(sourceID: String, paused: Bool) {
        guard let generation, !loading else { return }
        loading = true; message.text = NOL10n.text("science.auto.working"); draw()
        let session = deviceSession
        Task { [weak self] in
            guard let self else { return }
            do {
                self.sources = paused ? try await session.scienceAutoResumeSource(sourceID, generation: generation) : try await session.scienceAutoPauseSource(sourceID, generation: generation)
                self.message.text = NOL10n.text("science.synced")
            } catch {
                self.message.text = NOL10n.text("science.auto.operationFailed")
            }
            self.loading = false
            self.draw()
        }
    }
}

@MainActor
final class NOScienceAutoCandidatesViewController: NODeviceAwareViewController {
    private let speciesID: String?
    private let rows = UIStackView()
    private let message = NOComponents.label("", secondary: true)
    private lazy var refresh = NOComponents.button(NOL10n.text("device.refresh"), symbol: "arrow.clockwise") { [weak self] in self?.reload() }
    private var generation: UUID?
    private var loading = false
    private var loaded = false
    private var candidates: NOPlanV3.ScienceAutoCandidates?

    init(deviceSession: NODeviceSession, speciesID: String?, initial: NOPlanV3.ScienceAutoCandidates? = nil) {
        self.speciesID = speciesID
        candidates = initial
        loaded = initial != nil
        super.init(deviceSession: deviceSession)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("science.auto.candidates"))
        heading(NOL10n.text("science.auto.candidates"), detail: NOL10n.text("science.auto.candidatesHint"))
        addDeviceStatus()
        rows.axis = .vertical; rows.spacing = 10
        add(message); add(refresh); add(rows)
        renderDevice(deviceSession.snapshot)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if candidates == nil { loaded = false }
        load()
    }

    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        if generation != snapshot.connectionGeneration {
            generation = snapshot.connectionGeneration
            loaded = false; candidates = nil
        }
        refresh.isEnabled = snapshot.canQueryLife && !loading
        if viewIfLoaded?.window != nil && !loaded { load() }
        draw()
    }

    private func load() {
        guard !loading, !loaded, let generation, deviceSession.snapshot.canQueryLife,
              generation == deviceSession.snapshot.connectionGeneration else { return }
        loaded = true; loading = true; message.text = NOL10n.text("science.loading")
        let session = deviceSession
        Task { [weak self] in
            guard let self else { return }
            do {
                self.candidates = try await session.scienceAutoCandidates(speciesID: self.speciesID, state: nil, limit: 256, generation: generation)
                self.message.text = NOL10n.text("science.synced")
            } catch { self.message.text = NOL10n.text("science.auto.unavailable") }
            self.loading = false; self.draw()
        }
    }

    private func reload() {
        loaded = false
        load()
    }

    private func draw() {
        NOLifePresentation.clear(rows)
        rows.addArrangedSubview(NOComponents.label(NOL10n.text("science.auto.candidateDisclaimer"), secondary: true))
        guard let candidates else {
            if !loading { rows.addArrangedSubview(NOComponents.label(NOL10n.text("science.auto.noCandidates"), secondary: true)) }
            return
        }
        for candidate in candidates.candidates {
            let title = NOLifePresentation.species(candidate.speciesId) + " · " + candidate.ruleType
            let detail = NOL10n.text("science.auto.state") + ": " + NOPlanV3UI.scienceAutoValue("candidateState", candidate.state) +
                " · " + NOL10n.text("science.auto.activation") + ": " + NOPlanV3UI.scienceAutoValue("activationState", candidate.activationState) +
                "\n" + NOL10n.text("science.auto.evidenceCount") + ": " + String(candidate.evidenceIds.count) +
                " · " + NOL10n.text("science.auto.baseline") + ": " + candidate.baselineVersion
            rows.addArrangedSubview(NOComponents.row(title: title, detail: detail, symbol: candidate.activationState == "active" ? "checkmark.seal.fill" : "checkmark.seal") { [weak self] in
                guard let self else { return }
                let validation = NOPlanV3UI.json(.object(candidate.validation))
                NOComponents.alert(from: self, title: candidate.ruleType, message: detail + "\n\n" + NOL10n.text("science.auto.validation") + ":\n" + validation)
            })
        }
        if candidates.candidates.isEmpty { rows.addArrangedSubview(NOComponents.label(NOL10n.text("science.auto.noCandidates"), secondary: true)) }
    }
}

@MainActor
final class NOScienceAutoSyncViewController: NODeviceAwareViewController {
    private let rows = UIStackView()
    private let message = NOComponents.label("", secondary: true)
    private lazy var refresh = NOComponents.button(NOL10n.text("device.refresh"), symbol: "arrow.clockwise") { [weak self] in self?.reload() }
    private var generation: UUID?
    private var loading = false
    private var loaded = false
    private var sync: NOPlanV3.ScienceAutoSync?

    init(deviceSession: NODeviceSession, initial: NOPlanV3.ScienceAutoSync? = nil) {
        sync = initial
        loaded = initial != nil
        super.init(deviceSession: deviceSession)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("science.auto.sync"))
        heading(NOL10n.text("science.auto.sync"), detail: NOL10n.text("science.auto.syncHint"))
        addDeviceStatus()
        rows.axis = .vertical; rows.spacing = 10
        add(message); add(refresh); add(rows)
        renderDevice(deviceSession.snapshot)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if sync == nil { loaded = false }
        load()
    }

    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        if generation != snapshot.connectionGeneration {
            generation = snapshot.connectionGeneration
            loaded = false; sync = nil
        }
        refresh.isEnabled = snapshot.canQueryLife && !loading
        if viewIfLoaded?.window != nil && !loaded { load() }
        draw()
    }

    private func load() {
        guard !loading, !loaded, let generation, deviceSession.snapshot.canQueryLife,
              generation == deviceSession.snapshot.connectionGeneration else { return }
        loaded = true; loading = true; message.text = NOL10n.text("science.loading")
        let session = deviceSession
        Task { [weak self] in
            guard let self else { return }
            do {
                self.sync = try await session.scienceAutoSync(generation: generation)
                self.message.text = NOL10n.text("science.synced")
            } catch { self.message.text = NOL10n.text("science.auto.unavailable") }
            self.loading = false; self.draw()
        }
    }

    private func reload() {
        loaded = false
        load()
    }

    private func draw() {
        NOLifePresentation.clear(rows)
        guard let sync else {
            if !loading { rows.addArrangedSubview(NOComponents.label(NOL10n.text("science.auto.noSync"), secondary: true)) }
            return
        }
        let summary = [
            NOL10n.text("science.auto.state") + ": " + (sync.state.map { NOPlanV3UI.scienceAutoValue("syncState", $0) } ?? "—"),
            NOL10n.text("science.auto.transport") + ": " + (sync.transport.map { NOPlanV3UI.scienceAutoValue("transport", $0) } ?? "—"),
            NOL10n.text("science.auto.content") + ": " + String(sync.content.count),
            NOL10n.text("science.auto.publicShare") + ": " + NOPlanV3UI.bool(sync.publicShare)
        ]
        rows.addArrangedSubview(NOComponents.card([NOComponents.label(NOL10n.text("science.auto.sync"), style: .headline), NOComponents.label(summary.joined(separator: "\n"), secondary: true)]))
        for item in sync.content {
            let detail = NOL10n.text("science.auto.sequence") + ": " + String(item.sequence) + " · " + NOL10n.text("science.auto.packVersion") + ": " + item.packVersion +
                "\n" + NOL10n.text("science.auto.source") + ": " + item.source + " · " + NOL10n.text("science.auto.lastSeen") + ": " + NOPlanV3UI.date(item.lastSeen)
            rows.addArrangedSubview(NOComponents.row(title: NOPlanV3UI.scienceAutoValue("contentState", item.state), detail: detail, symbol: "arrow.triangle.2.circlepath", action: {}))
        }
        if sync.content.isEmpty { rows.addArrangedSubview(NOComponents.label(NOL10n.text("science.auto.noContent"), secondary: true)) }
    }
}

@MainActor
final class NOScienceAutoKnowledgeDetailViewController: NOBaseViewController {
    private let deviceSession: NODeviceSession
    private let entry: NOPlanV3.ScienceAutoKnowledgeEntry

    init(deviceSession: NODeviceSession, entry: NOPlanV3.ScienceAutoKnowledgeEntry) {
        self.deviceSession = deviceSession
        self.entry = entry
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("science.auto.record"))
        heading(NOLifePresentation.species(entry.speciesId), detail: NOPlanV3UI.scienceKind(entry.kind))
        add(NOComponents.card([
            NOComponents.label(entry.statement),
            NOComponents.label(NOL10n.text("science.auto.source") + ": " + entry.sourceId + " · " + entry.datasetId, secondary: true),
            NOComponents.label(NOL10n.text("science.auto.confidence") + ": " + entry.confidence.formatted(.percent.precision(.fractionLength(0))), secondary: true),
            NOComponents.label(NOL10n.text("science.auto.license") + ": " + (entry.license ?? "—"), secondary: true),
            NOComponents.label(NOL10n.text("science.auto.rights") + ": " + (entry.rightsId ?? "—"), secondary: true)
        ]))
        add(NOComponents.card([
            NOComponents.label(NOL10n.text("science.auto.citation"), style: .headline),
            NOComponents.label(entry.citation, secondary: true)
        ]))
        if entry.citation.hasPrefix("https://") {
            add(NOComponents.button(NOL10n.text("science.auto.openCitation"), symbol: "arrow.up.right.square") { [weak self] in
                guard let self else { return }
                NOPlanV3UI.open(self.entry.citation, from: self)
            })
        }
        if deviceSession.snapshot.sceneAuthorized && deviceSession.snapshot.details?.authorization?.role == .owner &&
            deviceSession.snapshot.dashboard.info?.capabilities.contains("science_auto_v1") == true {
            add(NOComponents.button(NOL10n.text("science.auto.withdraw"), symbol: "exclamationmark.triangle") { [weak self] in self?.withdraw() })
        }
    }

    private func withdraw() {
        let alert = UIAlertController(title: NOL10n.text("science.auto.withdraw"), message: NOL10n.text("science.auto.withdrawHint"), preferredStyle: .alert)
        alert.addTextField { field in
            field.text = NOL10n.text("science.auto.withdrawDefaultReason")
        }
        alert.addAction(UIAlertAction(title: NOL10n.text("common.cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: NOL10n.text("common.ok"), style: .destructive) { [weak self, weak alert] _ in
            guard let self, let reason = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty,
                  let generation = self.deviceSession.snapshot.connectionGeneration else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    try await self.deviceSession.scienceAutoWithdrawRecord(self.entry.recordId, reason: reason, generation: generation)
                    NOComponents.alert(from: self, title: NOL10n.text("science.auto.withdraw"), message: NOL10n.text("science.auto.withdrawSuccess"))
                } catch {
                    NOComponents.alert(from: self, title: NOL10n.text("science.auto.withdraw"), message: NOL10n.text("science.auto.operationFailed"))
                }
            }
        })
        present(alert, animated: true)
    }
}

@MainActor
final class NOIntelligenceViewController: NODeviceAwareViewController {
    private let search = UISearchBar()
    private let rows = UIStackView()
    private lazy var compare = NOComponents.button(NOL10n.text("intelligence.compare"), symbol: "square.grid.2x2") { [weak self] in self?.runCompare() }
    private var selected = Set<String>()
    private var species: [String] = []
    private var generation: UUID?

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("intelligence.title"))
        heading(NOL10n.text("intelligence.title"), detail: NOL10n.text("intelligence.hint"))
        addDeviceStatus()
        search.placeholder = NOL10n.text("life.search")
        search.autocapitalizationType = .none
        search.delegate = self
        rows.axis = .vertical; rows.spacing = 10
        add(search); add(compare); add(rows)
        species = NOEducationLibrary.catalog?.entries.keys.sorted() ?? []
        renderDevice(deviceSession.snapshot)
        draw()
    }

    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        if generation != snapshot.connectionGeneration {
            generation = snapshot.connectionGeneration
            selected.removeAll()
        }
        compare.isEnabled = selected.count >= 1 && selected.count <= 8 && snapshot.canQueryLife
        draw()
    }

    private func draw() {
        NOLifePresentation.clear(rows)
        let term = (search.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let values = species.filter { term.isEmpty || $0.localizedCaseInsensitiveContains(term) || NOLifePresentation.species($0).localizedCaseInsensitiveContains(term) }
        rows.addArrangedSubview(NOComponents.label(NOL10n.text("intelligence.selected") + ": " + String(selected.count) + "/8", secondary: true))
        for id in values {
            let button = NOComponents.button((selected.contains(id) ? "✓ " : "") + NOLifePresentation.species(id), symbol: selected.contains(id) ? "checkmark.circle.fill" : "brain.head.profile") { [weak self] in
                guard let self else { return }
                if self.selected.contains(id) { self.selected.remove(id) }
                else if self.selected.count < 8 { self.selected.insert(id) }
                self.draw()
            }
            button.accessibilityValue = selected.contains(id) ? NOL10n.text("intelligence.selectedValue") : NOL10n.text("intelligence.notSelectedValue")
            rows.addArrangedSubview(button)
            rows.addArrangedSubview(NOComponents.button(NOL10n.text("intelligence.profile"), symbol: "chevron.right") { [weak self] in
                guard let self, let generation = self.generation else { return }
                self.navigationController?.pushViewController(NOIntelligenceProfileViewController(deviceSession: self.deviceSession, generation: generation, speciesID: id), animated: true)
            })
        }
        if values.isEmpty { rows.addArrangedSubview(NOComponents.label(NOL10n.text("life.noMatch"), secondary: true)) }
    }

    private func runCompare() {
        guard let generation, !selected.isEmpty, selected.count <= 8, deviceSession.snapshot.canQueryLife else { return }
        let ids = selected.sorted()
        compare.isEnabled = false
        let session = deviceSession
        Task { [weak self] in
            do {
                let value: NOPlanV3.IntelligenceCompare = try await NOPlanV3UI.query(NOPlanV3.IntelligenceCompare.self, session: session, command: .intelligenceCompare(ids), generation: generation)
                guard value.validate(), session.snapshot.connectionGeneration == generation else { throw NOPlanV3.Failure.invalid }
                self?.navigationController?.pushViewController(NOIntelligenceCompareViewController(profiles: value.profiles), animated: true)
            } catch {
                guard let self else { return }
                NOComponents.alert(from: self, title: NOL10n.text("intelligence.title"), message: NOL10n.text("intelligence.unavailable"))
            }
            self?.compare.isEnabled = true
        }
    }
}

extension NOIntelligenceViewController: UISearchBarDelegate {
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) { draw() }
    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) { searchBar.resignFirstResponder() }
}

@MainActor
final class NOIntelligenceProfileViewController: NODeviceAwareViewController {
    private let generation: UUID
    private let speciesID: String
    private let rows = UIStackView()

    init(deviceSession: NODeviceSession, generation: UUID, speciesID: String) {
        self.generation = generation; self.speciesID = speciesID
        super.init(deviceSession: deviceSession)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("intelligence.profile"))
        heading(NOLifePresentation.species(speciesID), detail: NOL10n.text("intelligence.profileHint"))
        addDeviceStatus(); rows.axis = .vertical; rows.spacing = 10; add(rows)
        load()
    }

    private func load() {
        guard deviceSession.snapshot.canQueryLife, deviceSession.snapshot.connectionGeneration == generation else { return }
        let session = deviceSession
        let requestedSpecies = speciesID
        let requestedGeneration = generation
        Task { [weak self] in
            do {
                let value: NOPlanV3.IntelligenceProfile = try await NOPlanV3UI.query(NOPlanV3.IntelligenceProfile.self, session: session, command: .intelligenceProfile(requestedSpecies), generation: requestedGeneration)
                guard value.validate() else { throw NOPlanV3.Failure.invalid }
                guard let self, session.snapshot.connectionGeneration == requestedGeneration else { return }
                self.draw(value)
            } catch {
                self?.rows.addArrangedSubview(NOComponents.label(NOL10n.text("intelligence.unavailable"), secondary: true))
            }
        }
    }

    private func draw(_ value: NOPlanV3.IntelligenceProfile) {
        NOLifePresentation.clear(rows)
        rows.addArrangedSubview(NOComponents.card([
            NOComponents.label(NOL10n.text("intelligence.senses") + ": " + value.senses.map { NOPlanV3UI.value("sense", $0) }.joined(separator: ", "), secondary: true),
            NOComponents.label(NOL10n.text("intelligence.schooling") + ": " + NOPlanV3UI.bool(value.schooling), secondary: true),
            NOComponents.label(NOL10n.text("intelligence.social") + ": " + NOPlanV3UI.value("socialStyle", value.socialModel.style), secondary: true),
            NOComponents.label(NOL10n.text("intelligence.cooperative") + ": " + NOPlanV3UI.bool(value.socialModel.cooperativeHunt), secondary: true),
            NOComponents.label(NOL10n.text("intelligence.parentalCare") + ": " + NOPlanV3UI.bool(value.socialModel.parentalCare), secondary: true)
        ]))
        rows.addArrangedSubview(NOComponents.card([
            NOComponents.label(NOL10n.text("intelligence.motivation"), style: .headline),
            NOComponents.label(NOL10n.text("intelligence.energy") + ": " + NOPlanV3UI.bool(value.motivationModel.energy), secondary: true),
            NOComponents.label(NOL10n.text("intelligence.hunger") + ": " + NOPlanV3UI.bool(value.motivationModel.hunger), secondary: true),
            NOComponents.label(NOL10n.text("intelligence.exploration") + ": " + NOPlanV3UI.bool(value.motivationModel.exploration), secondary: true),
            NOComponents.label(NOL10n.text("intelligence.reproduction") + ": " + NOPlanV3UI.bool(value.motivationModel.reproduction), secondary: true)
        ]))
        rows.addArrangedSubview(NOComponents.card([
            NOComponents.label(NOL10n.text("intelligence.learning"), style: .headline),
            NOComponents.label(NOL10n.text("intelligence.learningBound") + ": " + String(value.learningModel.maxRecords), secondary: true),
            NOComponents.label(NOL10n.text("intelligence.learningDecay") + ": " + NOPlanV3UI.value("learningDecay", value.learningModel.decay), secondary: true),
            NOComponents.label(NOL10n.text("intelligence.crossWorld") + ": " + NOPlanV3UI.bool(value.learningModel.crossWorldImport), secondary: true),
            NOComponents.label(NOL10n.text("intelligence.approximation"), secondary: true)
        ]))
        rows.addArrangedSubview(NOComponents.card([
            NOComponents.label(NOL10n.text("intelligence.constraints"), style: .headline),
            NOComponents.label(NOL10n.text("intelligence.resourceConservation") + ": " + NOPlanV3UI.bool(value.hardConstraints.resourceConservation), secondary: true),
            NOComponents.label(NOL10n.text("intelligence.habitatAdmission") + ": " + NOPlanV3UI.bool(value.hardConstraints.habitatAdmission), secondary: true),
            NOComponents.label(NOL10n.text("intelligence.lifeMode") + ": " + NOPlanV3UI.bool(value.hardConstraints.lifeMode), secondary: true),
            NOComponents.label(NOL10n.text("intelligence.capacity") + ": " + NOPlanV3UI.bool(value.hardConstraints.capacity), secondary: true)
        ]))
    }
}

@MainActor
final class NOIntelligenceCompareViewController: NOBaseViewController {
    private let profiles: [NOPlanV3.IntelligenceProfile]

    init(profiles: [NOPlanV3.IntelligenceProfile]) {
        self.profiles = profiles
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("intelligence.compare"))
        heading(NOL10n.text("intelligence.compare"), detail: NOL10n.text("intelligence.compareHint"))
        for profile in profiles {
            add(NOComponents.card([
                NOComponents.label(NOLifePresentation.species(profile.speciesId), style: .headline),
                NOComponents.label(NOL10n.text("intelligence.senses") + ": " + profile.senses.map { NOPlanV3UI.value("sense", $0) }.joined(separator: ", "), secondary: true),
                NOComponents.label(NOL10n.text("intelligence.social") + ": " + NOPlanV3UI.value("socialStyle", profile.socialModel.style), secondary: true),
                NOComponents.label(NOL10n.text("intelligence.cooperative") + ": " + NOPlanV3UI.bool(profile.socialModel.cooperativeHunt), secondary: true),
                NOComponents.label(NOL10n.text("intelligence.learningBound") + ": " + String(profile.learningModel.maxRecords), secondary: true)
            ]))
        }
    }
}

@MainActor
final class NOIntelligenceExplainViewController: NODeviceAwareViewController {
    private let generation: UUID
    private let uuid: String
    private let rows = UIStackView()

    init(deviceSession: NODeviceSession, generation: UUID, uuid: String) {
        self.generation = generation; self.uuid = uuid
        super.init(deviceSession: deviceSession)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("intelligence.explain"))
        heading(NOL10n.text("intelligence.explain"), detail: uuid)
        addDeviceStatus(); rows.axis = .vertical; rows.spacing = 10; add(rows)
        load()
    }

    private func load() {
        guard deviceSession.snapshot.canQueryLife, deviceSession.snapshot.connectionGeneration == generation else { return }
        let session = deviceSession
        let requestedUUID = uuid
        let requestedGeneration = generation
        Task { [weak self] in
            do {
                let value: NOPlanV3.IntelligenceExplain = try await NOPlanV3UI.query(NOPlanV3.IntelligenceExplain.self, session: session, command: .intelligenceExplain(requestedUUID), generation: requestedGeneration)
                guard value.validate(), let self else { throw NOPlanV3.Failure.invalid }
                self.draw(value)
            } catch {
                self?.rows.addArrangedSubview(NOComponents.label(NOL10n.text("intelligence.unavailable"), secondary: true))
            }
        }
    }

    private func draw(_ value: NOPlanV3.IntelligenceExplain) {
        NOLifePresentation.clear(rows)
        let action = value.action.map { NOLifePresentation.behavior($0) } ?? NOL10n.text("intelligence.noAction")
        rows.addArrangedSubview(NOComponents.card([
            NOComponents.label(NOL10n.text("intelligence.observedAction") + ": " + action, style: .headline),
            NOComponents.label(NOL10n.text("intelligence.scientificStatus") + ": " + NOPlanV3UI.value("scientificStatus", value.scientificStatus), secondary: true),
            NOComponents.label(NOL10n.text("intelligence.noCausalClaim"), secondary: true)
        ]))
        if let behavior = value.behaviorEvidence {
            rows.addArrangedSubview(NOComponents.card([NOComponents.label(NOL10n.text("intelligence.behaviorEvidence"), style: .headline), NOComponents.label(NOPlanV3UI.json(behavior), secondary: true)]))
        }
        if let decision = value.decisionEvidence {
            rows.addArrangedSubview(NOComponents.card([NOComponents.label(NOL10n.text("intelligence.decisionEvidence"), style: .headline), NOComponents.label(NOPlanV3UI.json(decision), secondary: true)]))
        }
        if let learning = value.learning {
            rows.addArrangedSubview(NOComponents.card([NOComponents.label(NOL10n.text("intelligence.learning"), style: .headline), NOComponents.label(NOPlanV3UI.json(learning), secondary: true)]))
        }
    }
}

@MainActor
final class NOBackupManifestViewController: NODeviceAwareViewController {
    private let rows = UIStackView()
    private var generation: UUID?

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("product.backup"))
        heading(NOL10n.text("product.backup"), detail: NOL10n.text("product.backupHint"))
        addDeviceStatus(); rows.axis = .vertical; rows.spacing = 10; add(rows)
        generation = deviceSession.snapshot.connectionGeneration
        load()
    }

    private func load() {
        guard let generation, deviceSession.snapshot.canQueryLife else { return }
        let session = deviceSession
        Task { [weak self] in
            do {
                let value: NOPlanV3.BackupManifest = try await NOPlanV3UI.query(NOPlanV3.BackupManifest.self, session: session, command: .productBackupManifest, generation: generation)
                guard value.validate(), let self else { throw NOPlanV3.Failure.invalid }
                self.draw(value)
            } catch {
                self?.rows.addArrangedSubview(NOComponents.label(NOL10n.text("product.unavailable"), secondary: true))
            }
        }
    }

    private func draw(_ value: NOPlanV3.BackupManifest) {
        NOPlanV3UI.clear(rows)
        rows.addArrangedSubview(NOComponents.card([
            NOComponents.label(NOL10n.text("product.backup.state") + ": " + NOPlanV3UI.value("backupState", value.state), style: .headline),
            NOComponents.label(NOL10n.text("product.worldCount") + ": " + (value.worldCount.map(String.init) ?? "—"), secondary: true),
            NOComponents.label(NOL10n.text("product.archiveCount") + ": " + (value.archivedCount.map(String.init) ?? "—"), secondary: true),
            NOComponents.label(NOL10n.text("product.backupReadOnly"), secondary: true)
        ]))
        guard let files = value.files else { return }
        for file in files {
            rows.addArrangedSubview(NOComponents.card([
                NOComponents.label(file.path, style: .headline),
                NOComponents.label(NOL10n.text("product.bytes") + ": " + String(file.bytes) + "\nSHA-256: " + file.sha256, secondary: true)
            ]))
        }
    }
}

@MainActor
final class NOExperimentPreviewViewController: NODeviceAwareViewController {
    private let rows = UIStackView()
    private var generation: UUID?

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("product.experiment"))
        heading(NOL10n.text("product.experiment"), detail: NOL10n.text("product.experimentHint"))
        addDeviceStatus(); rows.axis = .vertical; rows.spacing = 10; add(rows)
        generation = deviceSession.snapshot.connectionGeneration
        load()
    }

    private func load() {
        guard let generation, deviceSession.snapshot.canQueryLife else { return }
        let session = deviceSession
        Task { [weak self] in
            do {
                let value: NOPlanV3.ExperimentPreview = try await NOPlanV3UI.query(NOPlanV3.ExperimentPreview.self, session: session, command: .productExperimentPreview, generation: generation)
                guard value.validate(), let self else { throw NOPlanV3.Failure.invalid }
                self.draw(value)
            } catch {
                self?.rows.addArrangedSubview(NOComponents.label(NOL10n.text("product.unavailable"), secondary: true))
            }
        }
    }

    private func draw(_ value: NOPlanV3.ExperimentPreview) {
        NOPlanV3UI.clear(rows)
        rows.addArrangedSubview(NOComponents.card([
            NOComponents.label(NOL10n.text("product.experiment.state") + ": " + NOPlanV3UI.value("experimentState", value.state), style: .headline),
            NOComponents.label(NOL10n.text("product.experimentWrites") + ": " + NOPlanV3UI.bool(value.writesAllowed), secondary: true),
            NOComponents.label(NOL10n.text("product.experimentReadOnly"), secondary: true)
        ]))
        for world in value.worlds {
            var values = [NOL10n.text("product.population") + ": " + String(world.population)]
            if let state = world.state { values.append(NOL10n.text("worlds.state") + ": " + NOPlanV3UI.worldState(state)) }
            if let config = world.config { values.append(NOPlanV3UI.json(.object(config))) }
            rows.addArrangedSubview(NOComponents.card([NOComponents.label(NOPlanV3UI.world(world.id), style: .headline), NOComponents.label(values.joined(separator: "\n"), secondary: true)]))
        }
    }
}

@MainActor
final class NOLifePassportViewController: NODeviceAwareViewController {
    private let generation: UUID
    private let uuid: String
    private let rows = UIStackView()

    init(deviceSession: NODeviceSession, generation: UUID, uuid: String) {
        self.generation = generation; self.uuid = uuid
        super.init(deviceSession: deviceSession)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("product.passport"))
        heading(NOL10n.text("product.passport"), detail: uuid)
        addDeviceStatus(); rows.axis = .vertical; rows.spacing = 10; add(rows)
        load()
    }

    private func load() {
        guard deviceSession.snapshot.canQueryLife, deviceSession.snapshot.connectionGeneration == generation else { return }
        let session = deviceSession
        let requestedUUID = uuid
        let requestedGeneration = generation
        Task { [weak self] in
            do {
                let value: NOPlanV3.LifePassport = try await NOPlanV3UI.query(NOPlanV3.LifePassport.self, session: session, command: .productLifePassport(requestedUUID), generation: requestedGeneration)
                guard value.validate(), let self else { throw NOPlanV3.Failure.invalid }
                self.draw(value)
            } catch {
                self?.rows.addArrangedSubview(NOComponents.label(NOL10n.text("product.unavailable"), secondary: true))
            }
        }
    }

    private func draw(_ value: NOPlanV3.LifePassport) {
        NOPlanV3UI.clear(rows)
        var summary = [NOL10n.text("product.state") + ": " + NOPlanV3UI.value("lifeState", value.state),
                       NOL10n.text("product.world") + ": " + NOPlanV3UI.world(value.worldId),
                       NOL10n.text("product.generation") + ": " + (value.generation.map(String.init) ?? "—"),
                       NOL10n.text("product.parents") + ": " + String(value.parentsCount),
                       NOL10n.text("product.children") + ": " + String(value.childrenCount)]
        if let species = value.speciesId { summary.insert(NOLifePresentation.species(species), at: 0) }
        if let current = value.current {
            summary.append(NOL10n.text("life.age") + ": " + (current.ageSeconds.map(NOLifePresentation.biologicalAge) ?? "—"))
            summary.append(NOL10n.text("life.stage") + ": " + (current.stage.map { NOLifePresentation.term("stage", $0) } ?? "—"))
            if let health = current.healthIndex { summary.append(NOL10n.text("life.health") + ": " + health.formatted(.number.precision(.fractionLength(0...2)))) }
        }
        summary.append(NOL10n.text("product.historyScope") + ": " + NOPlanV3UI.value("historyScope", value.historyScope))
        rows.addArrangedSubview(NOComponents.card([NOComponents.label(NOL10n.text("product.passport"), style: .headline), NOComponents.label(summary.joined(separator: "\n"), secondary: true)]))
        rows.addArrangedSubview(NOComponents.card([
            NOComponents.label(NOL10n.text("product.timeline"), style: .headline),
            NOComponents.label(NOL10n.text("product.bornAt") + ": " + (value.bornAt.map(NOPlanV3UI.date) ?? "—"), secondary: true),
            NOComponents.label(NOL10n.text("product.deathAt") + ": " + (value.deathAt.map(NOPlanV3UI.date) ?? "—"), secondary: true),
            NOComponents.label(NOL10n.text("product.removedAt") + ": " + (value.removedAt.map(NOPlanV3UI.date) ?? "—"), secondary: true),
            NOComponents.label(NOL10n.text("product.births") + ": " + (value.birthsTotal.map(String.init) ?? "—") + " · " + NOL10n.text("product.deaths") + ": " + (value.deathsTotal.map(String.init) ?? "—"), secondary: true)
        ]))
        rows.addArrangedSubview(NOComponents.label(NOL10n.text("product.passportReadOnly"), secondary: true))
    }
}

@MainActor
final class NOMeshViewController: NODeviceAwareViewController {
    private let rows = UIStackView()
    private let message = NOComponents.label("", secondary: true)
    private var generation: UUID?
    private var status: NOPlanV3.MeshStatus?
    private var peers: NOPlanV3.MeshPeers?
    private var content: NOPlanV3.MeshContentList?
    private var loadTask: Task<Void, Never>?
    private var configureTask: Task<Void, Never>?
    private var configureBusy = false
    private let cacheOptions = [0, 16 * 1024 * 1024, 64 * 1024 * 1024, 256 * 1024 * 1024, 512 * 1024 * 1024]

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("mesh.title"))
        heading(NOL10n.text("mesh.title"), detail: NOL10n.text("mesh.hint"))
        addDeviceStatus(); rows.axis = .vertical; rows.spacing = 10
        add(message); add(NOComponents.button(NOL10n.text("device.refresh"), symbol: "arrow.clockwise") { [weak self] in self?.load() }); add(rows)
        generation = deviceSession.snapshot.connectionGeneration
        load()
    }

    override func viewWillDisappear(_ animated: Bool) {
        loadTask?.cancel(); loadTask = nil
        // A mesh SET may already have crossed the transaction lane. Let the
        // bounded read-back finish; leaving this screen is not evidence that
        // the Pi rolled the mutation back.
        super.viewWillDisappear(animated)
    }

    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard generation != snapshot.connectionGeneration else { return }
        generation = snapshot.connectionGeneration
        status = nil; peers = nil; content = nil
        if isViewLoaded, view.window != nil { load() }
    }

    private func load() {
        guard loadTask == nil, let generation, deviceSession.snapshot.canQueryLife else { return }
        let session = deviceSession
        message.text = NOL10n.text("mesh.loading")
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.loadTask = nil }
            do {
                let status: NOPlanV3.MeshStatus = try await NOPlanV3UI.query(NOPlanV3.MeshStatus.self, session: session, command: .meshStatus, generation: generation)
                guard status.validate() else { throw NOPlanV3.Failure.invalid }
                self.status = status
                self.peers = try? await NOPlanV3UI.query(NOPlanV3.MeshPeers.self, session: session, command: .meshPeers, generation: generation)
                self.content = try? await NOPlanV3UI.query(NOPlanV3.MeshContentList.self, session: session, command: .meshContentList, generation: generation)
                guard session.snapshot.connectionGeneration == generation else { return }
                self.message.text = NOL10n.text("mesh.synced")
                self.draw()
            } catch {
                self.message.text = NOL10n.text("mesh.unavailable")
                self.draw()
            }
        }
    }

    private func draw() {
        NOPlanV3UI.clear(rows)
        guard let status else { rows.addArrangedSubview(NOComponents.label(NOL10n.text("mesh.empty"), secondary: true)); return }
        var overview = [
            NOComponents.label(NOL10n.text("mesh.state") + ": " + NOPlanV3UI.value("meshState", status.state), style: .headline),
            NOComponents.label(NOL10n.text("mesh.mode") + ": " + NOPlanV3UI.value("meshMode", status.mode) + " · " + NOL10n.text("mesh.transport") + ": " + NOPlanV3UI.value("meshTransport", status.transport), secondary: true),
            NOComponents.label(NOL10n.text("mesh.publicShare") + ": " + NOPlanV3UI.bool(status.publicShare), secondary: true),
            NOComponents.label(NOL10n.text("mesh.identity") + ": " + (status.identityDigest.map { String($0.prefix(12)) + "…" } ?? "—"), secondary: true),
            NOComponents.label(NOL10n.text("mesh.cache") + ": " + cacheTitle(status.cacheLimitBytes), secondary: true),
            NOComponents.label(NOL10n.text("mesh.privacyBoundary"), secondary: true)
        ]
        if let revision = status.revision {
            overview.append(NOComponents.label(NOL10n.text("mesh.revision") + ": " + String(revision), secondary: true))
        }
        rows.addArrangedSubview(NOComponents.card(overview))
        if status.publicShare {
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("mesh.publicShareWarning"), secondary: true))
        }
        drawConfiguration(for: status)
        if let peers {
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("mesh.peers") + ": " + String(peers.peers.count), style: .headline))
            for peer in peers.peers {
                let row = NOComponents.row(title: String(peer.peerId.prefix(8)) + "…", detail: NOPlanV3UI.value("meshTransport", peer.transport) + " · " + NOL10n.text(peer.active ? "mesh.active" : "mesh.expired") + " · " + NOL10n.text("mesh.unverified"), symbol: "person.2") { [weak self] in self?.reconcile(peer) }
                rows.addArrangedSubview(row)
            }
        }
        if let content {
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("mesh.content") + ": " + String(content.content.count), style: .headline))
            for item in content.content {
                rows.addArrangedSubview(NOComponents.label(NOPlanV3UI.value("packType", item.packType) + " · " + item.version + " · " + String(item.bytes) + " " + NOL10n.text("product.bytes") + "\n" + String(item.hash.prefix(16)) + "…", secondary: true))
            }
        }
        rows.addArrangedSubview(NOComponents.label(NOL10n.text("mesh.transportPending"), secondary: true))
    }

    private var canConfigure: Bool {
        let snapshot = deviceSession.snapshot
        return snapshot.sceneAuthorized && snapshot.details?.authorization?.role == .owner &&
            snapshot.dashboard.info?.capabilities.contains("mesh_config_v1") == true
    }

    private func cacheTitle(_ bytes: Int) -> String {
        guard let index = cacheOptions.firstIndex(of: bytes) else { return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
        return NOL10n.text(["mesh.cache.none", "mesh.cache.16", "mesh.cache.64", "mesh.cache.256", "mesh.cache.512"][index])
    }

    private func switchRow(_ title: String, control: UISwitch) -> UIView {
        let label = NOComponents.label(title)
        label.isAccessibilityElement = false
        control.accessibilityLabel = title
        let stack = UIStackView(arrangedSubviews: [label, control])
        stack.axis = .horizontal; stack.alignment = .center; stack.spacing = 12
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        return stack
    }

    private func drawConfiguration(for status: NOPlanV3.MeshStatus) {
        guard canConfigure else {
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("mesh.readOnly"), secondary: true))
            return
        }
        let modes = ["offline", "lan", "mesh"]
        let mode = UISegmentedControl(items: modes.map { NOPlanV3UI.value("meshMode", $0) })
        mode.selectedSegmentIndex = modes.firstIndex(of: status.mode) ?? 0
        mode.accessibilityLabel = NOL10n.text("mesh.mode")
        let sharing = UISwitch()
        sharing.isOn = status.publicShare
        sharing.accessibilityHint = NOL10n.text("mesh.publicShareHint")
        let cache = UISegmentedControl(items: ["mesh.cache.none", "mesh.cache.16", "mesh.cache.64", "mesh.cache.256", "mesh.cache.512"].map(NOL10n.text))
        cache.selectedSegmentIndex = cacheOptions.firstIndex(of: status.cacheLimitBytes) ?? 2
        cache.accessibilityLabel = NOL10n.text("mesh.cache")
        let apply = NOComponents.button(NOL10n.text("mesh.apply"), symbol: "checkmark") { [weak self, weak mode, weak sharing, weak cache] in
            guard let self, let mode, let sharing, let cache,
                  modes.indices.contains(mode.selectedSegmentIndex),
                  cacheOptions.indices.contains(cache.selectedSegmentIndex) else { return }
            self.configureMesh(mode: modes[mode.selectedSegmentIndex], publicShare: sharing.isOn,
                               cacheLimitBytes: cacheOptions[cache.selectedSegmentIndex])
        }
        let updateSharing = { [weak mode, weak sharing, weak apply] in
            let mesh = mode?.selectedSegmentIndex == 2
            sharing?.isEnabled = mesh && !self.configureBusy
            if !mesh { sharing?.setOn(false, animated: true) }
            apply?.isEnabled = !self.configureBusy
        }
        mode.addAction(UIAction { _ in updateSharing() }, for: .valueChanged)
        sharing.addAction(UIAction { _ in updateSharing() }, for: .valueChanged)
        updateSharing()
        rows.addArrangedSubview(NOComponents.card([
            NOComponents.label(NOL10n.text("mesh.configure"), style: .headline),
            NOComponents.label(NOL10n.text("mesh.configureHint"), secondary: true),
            mode,
            switchRow(NOL10n.text("mesh.publicShare"), control: sharing),
            cache,
            apply
        ]))
    }

    private func configureMesh(mode: String, publicShare: Bool, cacheLimitBytes: Int) {
        guard !configureBusy, let generation, deviceSession.snapshot.canQueryLife else { return }
        configureBusy = true
        message.text = NOL10n.text("mesh.configuring")
        let session = deviceSession
        configureTask = Task { @MainActor [weak self] in
            defer {
                self?.configureTask = nil
                self?.configureBusy = false
            }
            do {
                let value = try await session.configureMesh(mode: mode, publicShare: publicShare, cacheLimitBytes: cacheLimitBytes, generation: generation)
                guard let self, self.generation == generation, session.snapshot.connectionGeneration == generation else { return }
                self.status = value
                self.message.text = NOL10n.text("mesh.configured")
                if self.viewIfLoaded?.window != nil {
                    self.draw()
                    self.load()
                }
            } catch {
                guard let self else { return }
                if self.viewIfLoaded?.window != nil {
                    self.message.text = NOL10n.text("mesh.configureFailed")
                    self.draw()
                }
            }
        }
    }

    private func reconcile(_ peer: NOPlanV3.MeshPeer) {
        guard let generation, deviceSession.snapshot.canQueryLife else { return }
        let session = deviceSession
        Task { [weak self] in
            do {
                let value: NOPlanV3.MeshReconcile = try await NOPlanV3UI.query(NOPlanV3.MeshReconcile.self, session: session, command: .meshContentReconcile(peerId: peer.peerId, contentHashes: peer.contentHashes), generation: generation)
                guard value.validate(), let self else { throw NOPlanV3.Failure.invalid }
                let message = NOL10n.text("mesh.reconcile") + "\n" + NOL10n.text("mesh.localMissing") + ": " + String(value.localMissing.count) + "\n" + NOL10n.text("mesh.peerMissing") + ": " + String(value.peerMissing.count) + "\n" + NOL10n.text("mesh.transferAllowed") + ": " + NOPlanV3UI.bool(value.transferAllowed)
                NOComponents.alert(from: self, title: NOL10n.text("mesh.title"), message: message)
            } catch {
                guard let self else { return }
                NOComponents.alert(from: self, title: NOL10n.text("mesh.title"), message: NOL10n.text("mesh.reconcileFailed"))
            }
        }
    }
}

@MainActor
final class NOPushRouteViewController: NOBaseViewController {
    private let route: NOPushV1.Route

    init(route: NOPushV1.Route) {
        self.route = route
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("push.route.title"))
        heading(NOL10n.text("push.route.title"), detail: NOL10n.text("push.route.hint"))
        add(NOComponents.card([
            NOComponents.label(NOL10n.text("push.route.world") + ": " + NOPlanV3UI.world(route.worldId), style: .headline),
            NOComponents.label(NOL10n.text("push.route.event") + ": " + NOL10n.text(NOPushV1.localizationKey(for: route.kind)), secondary: true),
            NOComponents.label(NOL10n.text("push.route.sequence") + ": " + String(route.sequence), secondary: true),
            NOComponents.label(NOL10n.text("push.route.snapshot") + ": " + String(route.snapshotId), secondary: true),
            NOComponents.label(NOL10n.text("push.route.readOnly"), secondary: true)
        ]))
        add(NOComponents.label(NOL10n.text("push.route.refreshHint"), secondary: true))
    }
}
