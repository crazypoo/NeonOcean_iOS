import UIKit

/// Loads event pages from the tail; other collections in server order. Local view/filter is bounded to 20 cards at a time.
/// Snapshot drift clears all pages; no infinite restart and no fabricated event IDs.
@MainActor
final class NOEcologyCollectionViewController<Row: NOEcologyRow>: NODeviceAwareViewController {
    private let generation: UUID
    private var pages = NOEcologyPages<Row>()
    private var requestID: UUID?
    private var observedWorld: NOPopulationWorld?
    private var loading = false
    private var attempted = false
    private var changed = false
    private var errorKey: String?
    private var visible = false
    private var built = false
    private var autoPaging = false
    private var displayOffset = 0
    private var filter = ""
    private var hideSensitive=UserDefaults.standard.bool(forKey:"neonocean.hideSensitiveEvents.v1")
    private weak var sensitiveControl: UISwitch?
    private let search = UISearchBar()
    private let searchAdapter = NOEcologySearchAdapter()
    private let summary = NOComponents.label("",secondary:true)
    private let body = UIStackView()
    private let spinner = UIActivityIndicatorView(style:.medium)
    private lazy var refresh = NOComponents.button(NOL10n.text("life.refresh"),symbol:"arrow.clockwise") { [weak self] in self?.load(reset:true) }
    private lazy var more = NOComponents.button(NOL10n.text(Row.collection == .events ? "eco.olderNetwork" : "eco.nextNetwork")) { [weak self] in self?.load(reset:false) }
    private lazy var previousPageButton = NOComponents.button(NOL10n.text("life.previous")) { [weak self] in
        guard let self else { return }; self.displayOffset = max(0,self.displayOffset-20); self.draw(self.deviceSession.snapshot)
    }
    private lazy var nextPageButton = NOComponents.button(NOL10n.text("eco.nextLocal")) { [weak self] in
        guard let self else { return }; self.displayOffset += 20; self.draw(self.deviceSession.snapshot)
    }
    private var freshnessTask: Task<Void,Never>?

    init(deviceSession: NODeviceSession, generation: UUID) {
        self.generation = generation
        super.init(deviceSession:deviceSession)
    }
    required init?(coder: NSCoder) { nil }
//    deinit { freshnessTask?.cancel() }
    override func viewDidLoad() {
        super.viewDidLoad()
        let key = "eco." + Row.collection.rawValue
        titleSet(NOL10n.text(key))
        heading(NOL10n.text(key),detail:NOL10n.text(key + "Hint"))
        addDeviceStatus()
        if Row.collection == .events {
            add(NOComponents.label(NOL10n.text("eco.eventOrder"),secondary:true))
            let control=UISwitch()
            sensitiveControl=control
            control.isOn=hideSensitive
            control.accessibilityLabel=NOL10n.text("eco.hideSensitive")
            control.addAction(UIAction { [weak self,weak control] _ in
                guard let self,let control else { return }
                self.hideSensitive=control.isOn
                UserDefaults.standard.set(control.isOn,forKey:"neonocean.hideSensitiveEvents.v1")
                self.displayOffset=0;self.draw(self.deviceSession.snapshot)
            },for:.valueChanged)
            add(NOComponents.card([NOComponents.label(NOL10n.text("eco.hideSensitive")),control,NOComponents.label(NOL10n.text("eco.hideSensitiveHint"),secondary:true)]))
        }
        search.placeholder = NOL10n.text("eco.search")
        search.autocapitalizationType = .none
        searchAdapter.changed = { [weak self] value in self?.searchChanged(value) }
        search.delegate = searchAdapter
        add(search); add(summary); add(refresh); add(spinner)
        body.axis = .vertical; body.spacing = 12; add(body)
        add(previousPageButton); add(nextPageButton); add(more)
        built = true; renderDevice(deviceSession.snapshot)
    }
    override func viewWillAppear(_ animated: Bool) {
        visible = true; super.viewWillAppear(animated)
        if Row.collection == .events {
            hideSensitive=UserDefaults.standard.bool(forKey:"neonocean.hideSensitiveEvents.v1")
            sensitiveControl?.isOn=hideSensitive
            displayOffset=0
            draw(deviceSession.snapshot)
        }
        freshnessTask?.cancel()
        freshnessTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(5)) } catch { return }
                guard let self else { return }; self.updateStamp(self.deviceSession.snapshot)
            }
        }
    }
    override func viewWillDisappear(_ animated: Bool) {
        visible = false; freshnessTask?.cancel(); freshnessTask = nil
        super.viewWillDisappear(animated)
    }
    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        let world=snapshot.dashboard.status?.world
        if snapshot.connectionGeneration != generation || observedWorld != world {
            observedWorld=world
            pages = .init(); requestID = nil; loading = false; attempted=false; displayOffset = 0; errorKey = nil; changed = false
        }
        if visible && snapshot.connectionGeneration == generation && snapshot.canQueryLife && !attempted {
            load(reset:true); return
        }
        draw(snapshot)
    }
    private func current(_ token: UUID) -> Bool {
        requestID == token && deviceSession.snapshot.connectionGeneration == generation && observedWorld == deviceSession.snapshot.dashboard.status?.world
    }
    private func load(reset: Bool) {
        guard visible, !loading, generation == deviceSession.snapshot.connectionGeneration,deviceSession.snapshot.canQueryLife else { return }
        guard reset || pages.hasMore else { return }
        if reset { pages = .init(); changed = false; displayOffset = 0; autoPaging = false }
        let token = UUID()
        attempted = true; requestID = token; loading = true; errorKey = nil
        let session = deviceSession
        draw(session.snapshot)
        Task { [weak self] in
            do {
                guard let self,self.current(token) else { return }
                do { try await self.readPage(token) }
                catch NOLifeFailure.snapshotChanged {
                    self.pages = .init(); self.displayOffset = 0; self.changed = true
                    self.draw(session.snapshot)
                    // One restart; never continue a hidden or stale screen's query.
                    if self.visible && self.current(token) && session.snapshot.canQueryLife {
                        try await self.readPage(token)
                    }
                }
                let wasAutoPaging = self.autoPaging
                if wasAutoPaging {
                    self.displayOffset = max(0,self.pages.rows.count-20)
                    self.autoPaging = false
                }
                if Row.collection == .events && !wasAutoPaging { self.displayOffset = 0 }
            } catch {
                guard let self,self.current(token) else { return }
                if let failure = error as? NOLifeFailure, failure == .snapshotChanged {
                    self.pages = .init(); self.displayOffset = 0; self.changed = true
                }
                self.errorKey = NOLifePresentation.error(error)
            }
            guard let self,self.current(token) else { return }
            self.loading = false; self.requestID = nil; self.draw(session.snapshot)
        }
    }
    private func readPage(_ token: UUID) async throws {
        let session = deviceSession
        guard current(token), visible else { return }
        if Row.collection == .events, pages.tailStart == nil {
            let raw = try await session.queryLife(.events(offset:0,limit:1),generation:generation)
            let probe = try NODeviceDecoder.decode(NOEcologyPage<Row>.self,from:raw)
            guard current(token) else { return }
            try pages.seedEventTail(probe)
            guard pages.hasMore, visible else { return }
        }
        let request = pages.request
        guard request.limit > 0, current(token), visible else { return }
        let raw = try await session.queryLife(Row.collection.command(offset:request.offset,limit:request.limit),generation:generation)
        let page = try NODeviceDecoder.decode(NOEcologyPage<Row>.self,from:raw)
        guard current(token) else { return }
        if Row.collection == .events {
            try pages.prependEventPage(page,offset:request.offset,limit:request.limit)
        } else {
            try pages.append(page,offset:request.offset,limit:request.limit)
        }
    }

    private func updateStamp(_ snapshot: NODeviceSnapshot) {
        guard snapshot.connectionGeneration == generation else { summary.text = NOL10n.text("life.connectionChanged"); return }
        summary.text = pages.stamp.map(NOLifePresentation.stamp) ?? NOL10n.text(pages.unavailable ? "device.noSnapshot" : "life.loadHint")
    }
    private func draw(_ snapshot: NODeviceSnapshot) {
        let valid = snapshot.connectionGeneration == generation
        updateStamp(snapshot)
        refresh.isEnabled = valid && snapshot.canQueryLife && !loading
        more.isHidden = !valid || !pages.hasMore || loading
        more.isEnabled = valid && snapshot.canQueryLife && !loading
        if loading { spinner.startAnimating() } else { spinner.stopAnimating() }
        spinner.isHidden = !loading
        NOLifePresentation.clear(body)
        previousPageButton.isHidden = true; nextPageButton.isHidden = true
        guard valid else { return }
        if changed { body.addArrangedSubview(NOComponents.label(NOL10n.text("life.snapshotChanged"),secondary:true)) }
        if let errorKey { body.addArrangedSubview(NOComponents.label(NOL10n.text(errorKey),secondary:true)) }
        if pages.total == 0 { body.addArrangedSubview(NOComponents.label(NOL10n.text("eco.empty"),secondary:true)) }
        if let total = pages.total { body.addArrangedSubview(NOLifePresentation.field("eco.loaded","\(pages.rows.count)/\(total)")) }
        let filtered = filteredRows()
        if filtered.isEmpty && !pages.rows.isEmpty { body.addArrangedSubview(NOComponents.label(NOL10n.text("life.noMatch"),secondary:true)) }
        displayOffset = min(displayOffset,max(0,((max(1,filtered.count)-1)/20)*20))
        let end = min(filtered.count,displayOffset+20)
        if end > displayOffset { body.addArrangedSubview(NOLifePresentation.field("eco.visible","\(displayOffset+1)–\(end)/\(filtered.count)")) }
        previousPageButton.isHidden = displayOffset == 0; nextPageButton.isHidden = end >= filtered.count
        for record in filtered.dropFirst(displayOffset).prefix(20) {
            body.addArrangedSubview(NOEcologyPresentation.card(record) { [weak self] id in
                guard let self,self.deviceSession.snapshot.connectionGeneration == self.generation else { return }
                self.navigationController?.pushViewController(NOLineageViewController(deviceSession:self.deviceSession,generation:self.generation,uuid:id,path:[]),animated:true)
            })
        }
    }
    private func filteredRows() -> [Row] {
        var filtered = pages.rows.filter { row in
            if hideSensitive,let event=row as? NOLifeEvent {
                let type=event.type.lowercased()
                if ["death","brood_loss","capture","combat","injury","strike","defense","clash","takeover","retreat","removed","removal"].contains(where:{type.contains($0)}) { return false }
            }
            return filter.isEmpty || NOEcologyPresentation.searchText(row).localizedCaseInsensitiveContains(filter)
        }
        // Pi stores events oldest-first; tail pages show newest first, including equal timestamps.
        if Row.collection == .events { filtered.reverse() }
        return filtered
    }
    override func contentScrollViewDidApproachBottom() {
        guard visible,!loading,deviceSession.snapshot.connectionGeneration == generation else { return }
        let filtered = filteredRows()
        if displayOffset + 20 < filtered.count {
            displayOffset += 20
            draw(deviceSession.snapshot)
        } else if pages.hasMore {
            autoPaging = true
            load(reset:false)
        }
    }
    // Non-generic NSObject owns the Objective-C delegate entry points.
    fileprivate func searchChanged(_ value: String) {
        filter = value.trimmingCharacters(in:.whitespacesAndNewlines)
        displayOffset = 0; draw(deviceSession.snapshot)
    }
}
@MainActor
private final class NOEcologySearchAdapter: NSObject, UISearchBarDelegate {
    var changed: (@MainActor (String) -> Void)?
    func searchBar(_ searchBar: UISearchBar,textDidChange searchText: String) { changed?(searchText) }
    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) { searchBar.resignFirstResponder() }
}
