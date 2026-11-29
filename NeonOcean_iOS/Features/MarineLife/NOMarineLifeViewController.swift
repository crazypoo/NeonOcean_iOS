import UIKit
import PToolsTheme

@MainActor
final class NOMarineLifeViewController: NODeviceAwareViewController {
    private var list = NOCreatureList()
    private var generation: UUID?
    private var requestID: UUID?
    private var loading = false
    private var errorKey: String?
    private var changed = false
    private var built = false
    private var visible = false
    private var attempted = false
    private let search = UISearchBar()
    private let summary = NOComponents.label("", secondary: true)
    private let rows = UIStackView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private lazy var reload = NOComponents.button(NOL10n.text("life.refresh"), symbol: "arrow.clockwise") { [weak self] in self?.load(reset: true) }
    private lazy var more = NOComponents.button(NOL10n.text("life.more")) { [weak self] in self?.load(reset: false) }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("tab.life"))
        heading(NOL10n.text("life.heading"), detail: NOL10n.text("life.savedHint"))
        addDeviceStatus()
        add(NOComponents.button(NOL10n.text("eco.title"),symbol:"waveform.path") { [weak self] in
            guard let self else { return }
            self.navigationController?.pushViewController(NOEcologyViewController(deviceSession:self.deviceSession),animated:true)
        })
        add(NOComponents.button(NOL10n.text("education.title"),symbol:"book") { [weak self] in
            self?.navigationController?.pushViewController(NOEducationIndexViewController(),animated:true)
        })
        search.placeholder = NOL10n.text("life.search")
        search.autocapitalizationType = .none
        search.delegate = self
        add(search); add(summary); add(reload); add(spinner)
        rows.axis = .vertical; rows.spacing = 12
        add(rows); add(more)
        built = true
        renderDevice(deviceSession.snapshot)
    }

    override func viewWillAppear(_ animated: Bool) {
        visible = true
        super.viewWillAppear(animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        visible = false
        super.viewWillDisappear(animated)
    }

    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        if generation != snapshot.connectionGeneration {
            generation = snapshot.connectionGeneration
            list = .init(); requestID = nil; loading = false; errorKey = nil; changed = false; attempted = false
        }
        if visible && snapshot.canQueryLife && !attempted { load(reset: true); return }
        draw(snapshot)
    }

    private func load(reset: Bool) {
        guard !loading, let generation, deviceSession.snapshot.canQueryLife,
              generation == deviceSession.snapshot.connectionGeneration else { return }
        if !reset && !list.hasMore { return }
        if reset { list = .init(); changed = false }
        let id = UUID()
        attempted = true; requestID = id; loading = true; errorKey = nil
        let offset = list.rows.count
        let session = deviceSession
        draw(session.snapshot)
        Task { [weak self] in
            do {
                let raw = try await session.queryLife(.creatures(offset: offset, limit: 10), generation: generation)
                let page = try NODeviceDecoder.decode(NOCreaturePage.self, from: raw)
                guard let self, self.current(id, generation) else { return }
                do { try self.list.append(page, requestedOffset: offset, limit: 10) }
                catch NOLifeFailure.snapshotChanged {
                    self.list = .init()
                    self.changed = true
                    self.draw(session.snapshot)
                    // One bounded restart; never mix pages or silently loop.
                    let raw = try await session.queryLife(.creatures(offset: 0, limit: 10), generation: generation)
                    let first = try NODeviceDecoder.decode(NOCreaturePage.self, from: raw)
                    guard self.current(id, generation) else { return }
                    try self.list.append(first, requestedOffset: 0, limit: 10)
                }
            } catch {
                guard let self, self.current(id, generation) else { return }
                self.errorKey = NOLifePresentation.error(error)
            }
            guard let self, self.current(id, generation) else { return }
            self.loading = false; self.requestID = nil
            self.draw(session.snapshot)
        }
    }

    private func current(_ id: UUID, _ generation: UUID) -> Bool {
        requestID == id && self.generation == generation && deviceSession.snapshot.connectionGeneration == generation
    }

    private func draw(_ snapshot: NODeviceSnapshot) {
        let ready = snapshot.phase == .ready && snapshot.details?.capabilities.contains(.device) == true
        reload.isEnabled = snapshot.canQueryLife && !loading
        more.isHidden = !list.hasMore
        more.isEnabled = snapshot.canQueryLife && !loading
        if loading { spinner.startAnimating() } else { spinner.stopAnimating() }
        spinner.isHidden = !loading
        summary.text = list.stamp.map(NOLifePresentation.stamp) ?? NOL10n.text(ready ? "life.loadHint" : "dashboard.unavailable")
        NOLifePresentation.clear(rows)
        if changed { rows.addArrangedSubview(NOComponents.label(NOL10n.text("life.snapshotChanged"), secondary: true)) }
        if let errorKey { rows.addArrangedSubview(NOComponents.label(NOL10n.text(errorKey), secondary: true)) }
        if list.unavailable { rows.addArrangedSubview(NOComponents.label(NOL10n.text("device.noSnapshot"), secondary: true)) }
        if list.total == 0 { rows.addArrangedSubview(NOComponents.label(NOL10n.text("life.empty"), secondary: true)) }
        if let total = list.total {
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("life.loaded") + " \(list.rows.count)/\(total)", secondary: true))
        }
        let term = (search.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = list.rows.filter {
            term.isEmpty || $0.uuid.localizedCaseInsensitiveContains(term) ||
            $0.species.localizedCaseInsensitiveContains(term) || ($0.displayName ?? NOLifePresentation.species($0.species)).localizedCaseInsensitiveContains(term)
        }
        if !term.isEmpty && filtered.isEmpty && !list.rows.isEmpty {
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("life.noMatch"), secondary: true))
        }
        let groups = Dictionary(grouping: filtered, by: \.species)
        for key in groups.keys.sorted() {
            guard let group = groups[key] else { continue }
            var views: [UIView] = [NOComponents.label((group.first?.displayName ?? NOLifePresentation.species(key)) + " · \(group.count)", style: .headline)]
            for item in group {
                let detail = NOLifePresentation.term("sex", item.sex) + " · " + NOLifePresentation.term("stage", item.stage) +
                    "\n" + NOL10n.text("life.health") + " " + NOLifePresentation.number(item.health) + "/100 · " +
                    NOL10n.text("life.generation") + " \(item.generation)\n" + NOLifePresentation.biologicalAge(item.age) + "\n" + item.uuid
                let row = NOComponents.row(title: item.displayName ?? NOLifePresentation.species(item.species), detail: detail, symbol: "fish", image:NONeonPreview.thumbnail(species:item.species,visual:item.visual)) { [weak self] in
                    guard let self, let generation = self.generation, self.deviceSession.snapshot.connectionGeneration == generation else { return }
                    self.navigationController?.pushViewController(NOIndividualViewController(deviceSession: self.deviceSession,
                        generation: generation, uuid: item.uuid), animated: true)
                }
                row.isUserInteractionEnabled = !loading && !snapshot.lifeBusy
                views.append(row)
            }
            rows.addArrangedSubview(NOComponents.card(views))
        }
    }
}

extension NOMarineLifeViewController: UISearchBarDelegate {
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) { draw(deviceSession.snapshot) }
    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) { searchBar.resignFirstResponder() }
}
