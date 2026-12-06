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

@MainActor
final class NOScienceKnowledgeViewController: NODeviceAwareViewController {
    private let speciesID: String?
    private let search = UISearchBar()
    private let rows = UIStackView()
    private let message = NOComponents.label("", secondary: true)
    private lazy var kindButton = NOComponents.button(NOL10n.text("science.kind.all"), symbol: "line.3.horizontal.decrease.circle") { [weak self] in self?.chooseKind() }
    private lazy var refresh = NOComponents.button(NOL10n.text("device.refresh"), symbol: "arrow.clockwise") { [weak self] in self?.load() }
    private var knowledge: NOPlanV3.ScienceKnowledge?
    private var candidates: NOPlanV3.ScienceCandidatesResponse?
    private var evidence: NOPlanV3.ScienceEvidenceResponse?
    private var generation: UUID?
    private var visible = false
    private var attempted = false
    private var loading = false
    private var selectedKind: String?
    private var offline = false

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
                let raw = try await session.queryLife(.scienceKnowledge(speciesId: self.speciesID, kind: nil, limit: 512), generation: generation)
                let value = try NODeviceDecoder.decode(NOPlanV3.ScienceKnowledge.self, from: raw)
                guard value.validate(), session.snapshot.connectionGeneration == generation else { throw NOPlanV3.Failure.invalid }
                NOPlanV3KnowledgeCache.save(raw)
                self.knowledge = value
                if self.speciesID == nil {
                    self.candidates = try? await NOPlanV3UI.query(NOPlanV3.ScienceCandidatesResponse.self, session: session, command: .scienceCandidates(speciesId: nil, status: nil), generation: generation)
                    self.evidence = try? await NOPlanV3UI.query(NOPlanV3.ScienceEvidenceResponse.self, session: session, command: .scienceEvidence(speciesId: nil), generation: generation)
                }
            } catch {
                if let data = NOPlanV3KnowledgeCache.load(),
                   let value = try? JSONDecoder().decode(NOPlanV3.ScienceKnowledge.self, from: data), value.validate() {
                    self.knowledge = value
                    self.offline = true
                } else {
                    self.knowledge = nil
                }
            }
            guard self.visible, self.generation == generation, session.snapshot.connectionGeneration == generation else { return }
            self.loading = false
            self.message.text = self.knowledge == nil ? NOL10n.text("science.unavailable") : self.offline ? NOL10n.text("science.offline") : NOL10n.text("science.synced")
            self.draw()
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
        guard let knowledge else {
            if !loading { rows.addArrangedSubview(NOComponents.label(NOL10n.text("science.empty"), secondary: true)) }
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

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("mesh.title"))
        heading(NOL10n.text("mesh.title"), detail: NOL10n.text("mesh.hint"))
        addDeviceStatus(); rows.axis = .vertical; rows.spacing = 10
        add(message); add(NOComponents.button(NOL10n.text("device.refresh"), symbol: "arrow.clockwise") { [weak self] in self?.load() }); add(rows)
        generation = deviceSession.snapshot.connectionGeneration
        load()
    }

    private func load() {
        guard let generation, deviceSession.snapshot.canQueryLife else { return }
        let session = deviceSession
        message.text = NOL10n.text("mesh.loading")
        Task { [weak self] in
            guard let self else { return }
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
        rows.addArrangedSubview(NOComponents.card([
            NOComponents.label(NOL10n.text("mesh.state") + ": " + NOPlanV3UI.value("meshState", status.state), style: .headline),
            NOComponents.label(NOL10n.text("mesh.mode") + ": " + NOPlanV3UI.value("meshMode", status.mode) + " · " + NOL10n.text("mesh.transport") + ": " + NOPlanV3UI.value("meshTransport", status.transport), secondary: true),
            NOComponents.label(NOL10n.text("mesh.publicShare") + ": " + NOPlanV3UI.bool(status.publicShare), secondary: true),
            NOComponents.label(NOL10n.text("mesh.identity") + ": " + (status.identityDigest.map { String($0.prefix(12)) + "…" } ?? "—"), secondary: true),
            NOComponents.label(NOL10n.text("mesh.privacyBoundary"), secondary: true)
        ]))
        if status.publicShare {
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("mesh.publicShareWarning"), secondary: true))
        }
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
