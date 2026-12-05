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
    private var speciesFilter:String?
    private lazy var speciesButton=NOComponents.button(NOL10n.text("observe.species.all"),symbol:"line.3.horizontal.decrease.circle") { [weak self] in self?.chooseSpecies() }
    private lazy var fullRoster=NOComponents.button(NOL10n.text("observe.roster.title"),symbol:"list.bullet") { [weak self] in
        guard let self,let generation=self.generation,self.deviceSession.snapshot.dashboard.info?.capabilities.contains("observe_roster_v1")==true else { return }
        self.navigationController?.pushViewController(NOObserveRosterViewController(deviceSession:self.deviceSession,generation:generation,species:nil),animated:true)
    }
    private lazy var sharedStatusButton=NOComponents.button(NOL10n.text("shared.title"),symbol:"network") { [weak self] in
        guard let self,let generation=self.generation,self.deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_status_v1")==true else { return }
        self.navigationController?.pushViewController(NOSharedStatusViewController(deviceSession:self.deviceSession,generation:generation),animated:true)
    }
    private let summary = NOComponents.label("", secondary: true)
    private let rows = UIStackView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private lazy var reload = NOComponents.button(NOL10n.text("life.refresh"), symbol: "arrow.clockwise") { [weak self] in self?.load(reset: true) }
    private lazy var companionAlbum = NOComponents.button(NOL10n.text("companion.album"),symbol:"heart") { [weak self] in
        guard let self,let generation=self.generation,self.deviceSession.snapshot.dashboard.info?.capabilities.contains("companions")==true else { return }
        self.navigationController?.pushViewController(NOCompanionAlbumViewController(deviceSession:self.deviceSession,generation:generation),animated:true)
    }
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
        add(companionAlbum);add(fullRoster);add(sharedStatusButton)
        search.placeholder = NOL10n.text("life.search")
        search.autocapitalizationType = .none
        search.delegate = self
        add(search); add(speciesButton); add(summary); add(reload); add(spinner)
        speciesButton.accessibilityHint=NOL10n.text("observe.species.hint")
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
            list = .init(); speciesFilter=nil; requestID = nil; loading = false; errorKey = nil; changed = false; attempted = false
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

    private func chooseSpecies() {
        let ids=Set(list.rows.map(\.species)).sorted()
        guard !ids.isEmpty else { return }
        let sheet=UIAlertController(title:NOL10n.text("observe.species.title"),message:NOL10n.text("observe.species.hint"),preferredStyle:.actionSheet)
        sheet.addAction(UIAlertAction(title:NOL10n.text("observe.species.all"),style:.default) { [weak self] _ in
            guard let self else { return }
            self.speciesFilter=nil;self.draw(self.deviceSession.snapshot)
        })
        for id in ids {
            sheet.addAction(UIAlertAction(title:NOLifePresentation.species(id),style:.default) { [weak self] _ in
                guard let self else { return }
                self.speciesFilter=id;self.draw(self.deviceSession.snapshot)
            })
        }
        sheet.addAction(UIAlertAction(title:NOL10n.text("common.cancel"),style:.cancel))
        sheet.popoverPresentationController?.sourceView=speciesButton
        sheet.popoverPresentationController?.sourceRect=speciesButton.bounds
        present(sheet,animated:true)
    }
    private func draw(_ snapshot: NODeviceSnapshot) {
        let ready = snapshot.phase == .ready && snapshot.details?.capabilities.contains(.device) == true
        sharedStatusButton.isHidden = snapshot.dashboard.info?.capabilities.contains("shared_status_v1") != true
        sharedStatusButton.isEnabled = snapshot.canQueryLife && !loading
        fullRoster.isHidden = snapshot.dashboard.info?.capabilities.contains("observe_roster_v1") != true
        fullRoster.isEnabled = snapshot.canQueryLife && !loading
        companionAlbum.isHidden = snapshot.dashboard.info?.capabilities.contains("companions") != true
        companionAlbum.isEnabled = snapshot.canQueryLife && !loading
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
        speciesButton.isEnabled = !list.rows.isEmpty && !loading
        speciesButton.setTitle(speciesFilter.map{NOLifePresentation.species($0)} ?? NOL10n.text("observe.species.all"),for:.normal)
        let filtered = list.rows.filter {
            (speciesFilter==nil || $0.species==speciesFilter) &&
            (term.isEmpty || $0.uuid.localizedCaseInsensitiveContains(term) ||
             $0.species.localizedCaseInsensitiveContains(term) || ($0.displayName ?? NOLifePresentation.species($0.species)).localizedCaseInsensitiveContains(term))
        }
        if speciesFilter != nil {
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("observe.species.hint")+" · "+String(filtered.count)+"/"+String(list.rows.count),secondary:true))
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


@MainActor
private final class NOCompanionAlbumViewController:NODeviceAwareViewController {
    private let generation:UUID
    private let rows=UIStackView()
    private var offset=0
    private var busy=false
    private var stamp:NOLifeStamp?
    init(deviceSession:NODeviceSession,generation:UUID) {
        self.generation=generation
        super.init(deviceSession:deviceSession)
    }
    required init?(coder:NSCoder) { nil }
    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("companion.album"))
        heading(NOL10n.text("companion.album"),detail:NOL10n.text("companion.albumHint"))
        add(NOComponents.button(NOL10n.text("life.refresh")) { [weak self] in self?.load(reset:true) })
        rows.axis = .vertical;rows.spacing=12;add(rows)
        load(reset:true)
    }
    override func renderDevice(_ snapshot:NODeviceSnapshot) {
        super.renderDevice(snapshot)
        if generation != snapshot.connectionGeneration && isViewLoaded {
            NOLifePresentation.clear(rows)
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("life.connectionChanged"),secondary:true))
        }
    }
    private func load(reset:Bool) {
        guard !busy,generation==deviceSession.snapshot.connectionGeneration,deviceSession.snapshot.canQueryLife else { return }
        if reset { offset=0;stamp=nil }
        busy=true
        let requestOffset=offset,session=deviceSession,generation=generation
        Task { [weak self] in
            guard let self else { return }
            defer { self.busy=false }
            do {
                let data=try await session.queryLife(.companions(offset:requestOffset,limit:10),generation:generation)
                let page=try NODeviceDecoder.decode(NOCompanionPage.self,from:data)
                let incoming=try page.validate(offset:requestOffset)
                guard session.snapshot.connectionGeneration==generation else { return }
                NOLifePresentation.clear(self.rows)
                guard let incoming else { self.rows.addArrangedSubview(NOComponents.label(NOL10n.text("device.noSnapshot")));return }
                if let stamp=self.stamp,stamp != incoming {
                    self.offset=0;self.stamp=nil
                    self.rows.addArrangedSubview(NOComponents.label(NOL10n.text("life.snapshotChanged"),secondary:true));return
                }
                self.stamp=incoming
                self.rows.addArrangedSubview(NOComponents.label(NOLifePresentation.stamp(incoming),secondary:true))
                for item in page.items ?? [] {
                    let name=item.name.isEmpty ? NOLifePresentation.species(item.species) : item.name
                    self.rows.addArrangedSubview(NOComponents.row(title:name,detail:NOL10n.text("companion.state."+item.state),symbol:"heart") { [weak self] in
                        guard let self,self.deviceSession.snapshot.connectionGeneration==generation else { return }
                        if item.state=="living" {
                            self.navigationController?.pushViewController(NOIndividualViewController(deviceSession:session,generation:generation,uuid:item.uuid),animated:true)
                        } else {
                            self.navigationController?.pushViewController(NOLineageViewController(deviceSession:session,generation:generation,uuid:item.uuid,path:[]),animated:true)
                        }
                    })
                }
                if page.total==0 { self.rows.addArrangedSubview(NOComponents.label(NOL10n.text("life.empty"),secondary:true)) }
                if requestOffset>0 { self.rows.addArrangedSubview(NOComponents.button(NOL10n.text("life.previous")) { [weak self] in
                    guard let self else { return };self.offset=max(0,requestOffset-10);self.load(reset:false)
                }) }
                if requestOffset+10 < (page.total ?? 0) { self.rows.addArrangedSubview(NOComponents.button(NOL10n.text("life.more")) { [weak self] in
                    guard let self else { return };self.offset=requestOffset+10;self.load(reset:false)
                }) }
            } catch {
                guard session.snapshot.connectionGeneration==generation else { return }
                NOLifePresentation.clear(self.rows)
                self.rows.addArrangedSubview(NOComponents.label(NOL10n.text(NOLifePresentation.error(error)),secondary:true))
            }
        }
    }
}


/// Server-filtered view over the complete committed roster, independent of the
/// legacy 100-row list. Never assembles pages from different snapshots.
@MainActor
private final class NOObserveRosterViewController:NODeviceAwareViewController {
    private let generation:UUID
    private let world:NOPopulationWorld?
    private let species:String?
    private var stamp:NOScaleRosterPage.Stamp?
    private var offset=0
    private var busy=false
    private var invalidated=false
    private var built=false
    private let rows=UIStackView()
    init(deviceSession:NODeviceSession,generation:UUID,species:String?) {
        self.generation=generation;self.world=deviceSession.snapshot.dashboard.status?.world;self.species=species
        super.init(deviceSession:deviceSession)
    }
    required init?(coder:NSCoder) { nil }
    private var valid:Bool {
        !invalidated && deviceSession.snapshot.connectionGeneration==generation && deviceSession.snapshot.dashboard.status?.world==world
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(species.map(NOLifePresentation.species) ?? NOL10n.text("observe.roster.title"))
        heading(species.map(NOLifePresentation.species) ?? NOL10n.text("observe.roster.title"),detail:NOL10n.text("observe.roster.hint"))
        rows.axis = .vertical;rows.spacing=12;add(rows);built=true
        load(0,reset:true)
    }
    override func renderDevice(_ snapshot:NODeviceSnapshot) {
        super.renderDevice(snapshot)
        if !valid {
            invalidated=true;stamp=nil
            if built { showMessage("life.connectionChanged",retry:false) }
        }
    }
    private func showMessage(_ key:String,retry:Bool) {
        NOLifePresentation.clear(rows)
        rows.addArrangedSubview(NOComponents.label(NOL10n.text(key),secondary:true))
        if retry { rows.addArrangedSubview(NOComponents.button(NOL10n.text("life.refresh")) { [weak self] in self?.load(0,reset:true) }) }
    }
    private func load(_ requested:Int,reset:Bool) {
        guard valid,!busy,deviceSession.snapshot.canQueryLife else { return }
        if reset { stamp=nil;offset=0 }
        let session=deviceSession,expected=stamp,kind=species==nil ? "species":"individuals",species=species
        busy=true;showMessage("state.loading",retry:false)
        Task { [weak self] in
            guard let self else { return }
            defer { self.busy=false }
            do {
                let raw=try await session.queryLife(.observeRoster(kind:kind,species:species,offset:requested,limit:20,stamp:expected),generation:self.generation)
                guard self.valid else { return }
                NOLifePresentation.clear(self.rows)
                var next:Int?
                if let species {
                    let page=try NODeviceDecoder.decode(NOScaleRosterPage.self,from:raw)
                    try page.validate(offset:requested,limit:20,expected:expected)
                    guard let stamp=page.stamp,stamp.worldId==self.world?.id,stamp.worldEpoch==self.world?.epoch,let items=page.items,items.allSatisfy({$0.species==species}) else { throw NOLifeFailure.invalid }
                    self.stamp=stamp;next=page.nextOffset
                    self.rows.addArrangedSubview(NOComponents.label(NOL10n.text("life.loaded")+" "+String(requested+items.count)+"/"+String(page.total ?? 0),secondary:true))
                    for item in items {
                        let id=item.uuid.uuidString.lowercased()
                        let row=NOComponents.row(title:NOLifePresentation.species(item.species),detail:id,symbol:"fish") { [weak self] in
                            guard let self,self.valid else { return }
                            self.navigationController?.pushViewController(NOIndividualViewController(deviceSession:session,generation:self.generation,uuid:id),animated:true)
                        }
                        row.accessibilityHint=NOL10n.text("life.individual")
                        self.rows.addArrangedSubview(row)
                    }
                } else {
                    let page=try NODeviceDecoder.decode(NOObserveSpeciesPage.self,from:raw)
                    let stamp=try page.validate(offset:requested,limit:20,expected:expected)
                    guard stamp.worldId==self.world?.id,stamp.worldEpoch==self.world?.epoch,let items=page.items else { throw NOLifeFailure.invalid }
                    self.stamp=stamp;next=page.nextOffset
                    self.rows.addArrangedSubview(NOComponents.label(NOL10n.text("life.loaded")+" "+String(requested+items.count)+"/"+String(page.total ?? 0),secondary:true))
                    for item in items {
                        self.rows.addArrangedSubview(NOComponents.row(title:NOLifePresentation.species(item.species),detail:String(item.count),symbol:"fish") { [weak self] in
                            guard let self,self.valid else { return }
                            self.navigationController?.pushViewController(NOObserveRosterViewController(deviceSession:session,generation:self.generation,species:item.species),animated:true)
                        })
                    }
                }
                self.offset=requested
                self.rows.addArrangedSubview(NOComponents.button(NOL10n.text("life.refresh")) { [weak self] in self?.load(0,reset:true) })
                if requested>0 { self.rows.addArrangedSubview(NOComponents.button(NOL10n.text("life.previous")) { [weak self] in self?.load(max(0,requested-20),reset:false) }) }
                if let next { self.rows.addArrangedSubview(NOComponents.button(NOL10n.text("life.more")) { [weak self] in self?.load(next,reset:false) }) }
            } catch {
                guard self.valid else { return }
                self.stamp=nil;self.showMessage(NOLifePresentation.error(error),retry:true)
            }
        }
    }
}


/// Snapshot-only status; a successful read is not proof of current live
/// membership after the user leaves the screen. Never exposes peer keys.
@MainActor
private final class NOSharedStatusViewController:NODeviceAwareViewController {
    private let generation:UUID
    private let world:NOPopulationWorld?
    private var invalidated=false
    private var built=false
    private var busy=false
    private var value:NOSharedStatusV1?
    private var readAt:Date?
    private var failed=false
    private var visible=false
    private var pollTask:Task<Void,Never>?
    private var visibilityToken=UUID()
    private var readUptime:TimeInterval?
    private var fresh:Bool { readUptime.map { ProcessInfo.processInfo.systemUptime-$0<=12 } ?? false }
    private var foreground:Bool { visible && UIApplication.shared.applicationState == .active }
    private let rows=UIStackView()
    private let controlMessage=NOComponents.label("",secondary:true)
    private var controlling=false
    private weak var sharedPrompt:UIAlertController?
    private var hadOwnerAccess=false
    private var controlSupported:Bool {
        world != nil && deviceSession.snapshot.details?.authorization?.role == .owner &&
        deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_control_v1")==true
    }
    private lazy var controlButton=NOComponents.button(NOL10n.text("shared.control.title"),symbol:"gearshape") { [weak self] in self?.openControl() }
    private var lifecycleSupported:Bool { controlSupported && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_lifecycle_v1")==true }
    private lazy var lifecycleButton=NOComponents.button(NOL10n.text("shared.lifecycle.title"),symbol:"fish") { [weak self] in self?.chooseDeparture() }
    private var activitySupported:Bool { controlSupported && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_activity_v1")==true }
    private lazy var activityButton=NOComponents.button(NOL10n.text("shared.activity.title"),symbol:"clock.arrow.circlepath") { [weak self] in self?.openActivity() }
    private var replaySupported:Bool { controlSupported && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_event_replay_v1")==true }
    private lazy var replayButton=NOComponents.button(NOL10n.text("shared.replay.title"),symbol:"list.bullet") { [weak self] in self?.openReplay() }
    private var layoutSupported:Bool { controlSupported && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_layout_v1")==true }
    private lazy var layoutButton=NOComponents.button(NOL10n.text("shared.calibration.title"),symbol:"display.2") { [weak self] in self?.openCalibration() }
    private lazy var escrowButton=NOComponents.button(NOL10n.text("shared.control.escrowDetails"),symbol:"list.bullet.rectangle") { [weak self] in self?.showEscrow() }
    private lazy var refreshButton=NOComponents.button(NOL10n.text("life.refresh"),symbol:"arrow.clockwise") { [weak self] in self?.load() }
    init(deviceSession:NODeviceSession,generation:UUID) {
        self.generation=generation;self.world=deviceSession.snapshot.dashboard.status?.world
        super.init(deviceSession:deviceSession)
    }
    required init?(coder:NSCoder) { nil }
    private var valid:Bool {
        !invalidated && deviceSession.snapshot.connectionGeneration==generation &&
        deviceSession.snapshot.dashboard.status?.world==world && deviceSession.snapshot.phase == .ready
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("shared.title"))
        heading(NOL10n.text("shared.title"),detail:NOL10n.text("shared.hint"))
        controlMessage.numberOfLines=0
        rows.axis = .vertical;rows.spacing=12;add(rows);add(refreshButton);add(escrowButton);add(lifecycleButton);add(activityButton);add(replayButton);add(layoutButton);add(controlButton);add(controlMessage)
        NotificationCenter.default.addObserver(self,selector:#selector(appBecameActive),name:UIApplication.didBecomeActiveNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(appResigningActive),name:UIApplication.willResignActiveNotification,object:nil)
        hadOwnerAccess=controlSupported
        built=true;draw()
    }
    override func viewDidAppear(_ animated:Bool) {
        super.viewDidAppear(animated)
        visible=true
        startPolling()
    }
    override func viewWillDisappear(_ animated:Bool) {
        super.viewWillDisappear(animated)
        visible=false
        stopPolling()
    }
    @objc private func appBecameActive() { startPolling() }
    @objc private func appResigningActive() { stopPolling() }
    private func startPolling() {
        guard foreground,pollTask==nil,!invalidated else { return }
        pollTask=Task { [weak self] in
            while !Task.isCancelled {
                // Tick independently of a slow transport query; refreshStatus
                // itself enforces single-flight and visibility fencing.
                self?.load()
                do { try await Task.sleep(for:.seconds(5)) } catch { return }
                if self==nil { return }
            }
        }
    }
    private func dismissSharedPrompt() {
        controlling=false
        guard let prompt=sharedPrompt else { return }
        sharedPrompt=nil
        // Do not cancel an unrelated presentation or an already dispatched
        // scene mutation. Only invalidate a pending confirmation/history sheet.
        if presentedViewController === prompt { prompt.dismiss(animated:false) }
    }
    // Old transport completions must never clear a newer owner's operation.
    private func finishSharedOperation(token:UUID,refresh:Bool=false) {
        guard visibilityToken==token else { return }
        controlling=false;draw()
        if refresh { load() }
    }
    private func stopPolling() {
        pollTask?.cancel();pollTask=nil
        visibilityToken=UUID()
        dismissSharedPrompt()
        value=nil;readAt=nil;readUptime=nil;failed=false;controlMessage.text=nil
        if built { draw() }
    }
    override func renderDevice(_ snapshot:NODeviceSnapshot) {
        super.renderDevice(snapshot)
        if hadOwnerAccess && !controlSupported {
            visibilityToken=UUID();controlMessage.text=nil
            dismissSharedPrompt()
        }
        hadOwnerAccess=controlSupported
        if snapshot.connectionGeneration != generation || (snapshot.dashboard.status?.world != nil && snapshot.dashboard.status?.world != world) {
            invalidated=true;stopPolling()
        } else if !valid {
            visibilityToken=UUID();value=nil;readAt=nil;readUptime=nil;controlMessage.text=nil
            dismissSharedPrompt()
        }
        if built { draw() }
    }
    private func draw() {
        NOLifePresentation.clear(rows)
        refreshButton.isEnabled=foreground && valid && !busy && !controlling && deviceSession.snapshot.canQueryLife
        escrowButton.isHidden = !controlSupported
        escrowButton.isEnabled=foreground && valid && !busy && !controlling && deviceSession.snapshot.canQueryLife
        lifecycleButton.isHidden = !lifecycleSupported
        lifecycleButton.isEnabled=foreground && valid && !busy && !controlling && deviceSession.snapshot.canQueryLife
        activityButton.isHidden = !activitySupported
        activityButton.isEnabled=foreground && valid && !busy && !controlling && deviceSession.snapshot.canQueryLife
        replayButton.isHidden = !replaySupported
        replayButton.isEnabled=foreground && valid && !busy && !controlling && deviceSession.snapshot.canQueryLife
        layoutButton.isHidden = !layoutSupported
        layoutButton.isEnabled=foreground && valid && !busy && !controlling && deviceSession.snapshot.canQueryLife
        controlButton.isHidden = !controlSupported
        controlButton.isEnabled=foreground && valid && !busy && !controlling && deviceSession.snapshot.canQueryLife
        guard valid else {
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("life.connectionChanged"),secondary:true));return
        }
        if busy && !fresh { rows.addArrangedSubview(NOComponents.label(NOL10n.text("state.loading"),secondary:true));return }
        guard foreground,fresh,let value,value.available else {
            rows.addArrangedSubview(NOComponents.label(NOL10n.text(failed ? "shared.failed":"shared.unavailable"),secondary:true));return
        }
        rows.addArrangedSubview(NOComponents.label(NOL10n.text(value.state=="independent" ? "shared.independent":"shared.observation"),style:.headline))
        rows.addArrangedSubview(NOLifePresentation.field("shared.members",String(value.members ?? 0)))
        rows.addArrangedSubview(NOLifePresentation.field("shared.visitors",String(value.visitors ?? 0)+"/32"))
        if let roster=value.rosterStatus {
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("shared.roster.title"),style:.headline))
            rows.addArrangedSubview(NOLifePresentation.field("shared.roster.approved",String(roster.approved)))
            rows.addArrangedSubview(NOLifePresentation.field("shared.roster.compatible",String(roster.compatibleOnline)))
            rows.addArrangedSubview(NOLifePresentation.field("shared.roster.matching",String(roster.matching)))
            rows.addArrangedSubview(NOLifePresentation.field("shared.roster.different",String(roster.different)))
            rows.addArrangedSubview(NOLifePresentation.field("shared.roster.legacy",String(roster.legacy)))
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("shared.roster.hint"),secondary:true))
        }
        for (index,region) in (value.regions ?? []).enumerated() {
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("shared.region")+" "+String(index+1),style:.headline))
            rows.addArrangedSubview(NOLifePresentation.field("shared.compatibility",NOL10n.text(region.compatible ? "shared.match":"shared.restricted")))
            rows.addArrangedSubview(NOLifePresentation.field("shared.visitors",String(region.visitors)))
        }
        if let layout=value.displayLayout {
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("shared.layout.title"),style:.headline))
            let preview=NOSharedLayoutPreview(layout:layout)
            preview.heightAnchor.constraint(equalToConstant:160).isActive=true
            rows.addArrangedSubview(preview)
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("shared.layout.hint"),secondary:true))
            if let agreement=value.displayTileAgreement {
                rows.addArrangedSubview(NOLifePresentation.field("shared.tile.title",NOL10n.text(agreement ? "shared.tile.agreed":"shared.tile.waiting")))
                if let presented=value.displayTilePresented {
                    rows.addArrangedSubview(NOLifePresentation.field("shared.tile.presented",NOL10n.text(presented ? "shared.tile.drawn":"shared.tile.notDrawn")))
                }
                rows.addArrangedSubview(NOComponents.label(NOL10n.text("shared.tile.hint"),secondary:true))
            }
        }
        if let feed=value.eventFeed,!feed.events.isEmpty {
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("shared.events.title"),style:.headline))
            for event in feed.events.reversed() {
                let time=Date(timeIntervalSince1970:event.sampledAt).formatted(date:.omitted,time:.standard)
                let name=NOL10n.text("shared.events."+event.kind)
                let detail=event.kind=="layout_changed" ? NOL10n.text(event.after==1 ? "shared.events.layoutReady":"shared.events.layoutUnavailable") : String(event.before)+" → "+String(event.after)
                rows.addArrangedSubview(NOComponents.label(time+" · "+name+" · "+detail,secondary:true))
            }
        }
        if let readAt { rows.addArrangedSubview(NOLifePresentation.field("shared.readAt",readAt.formatted(date:.omitted,time:.standard))) }
    }
    private func openReplay() {
        guard foreground,valid,replaySupported,!busy,!controlling,deviceSession.snapshot.canQueryLife,let world else { return }
        controlling=true;controlMessage.text=nil;draw()
        loadReplay(world:world,token:visibilityToken,after:nil)
    }
    private func loadReplay(world:NOPopulationWorld,token:UUID,after:NOSharedEventReplayV1.Cursor?) {
        guard foreground,valid,replaySupported,visibilityToken==token else { finishSharedOperation(token:token);return }
        Task { [weak self] in
            guard let self else { return }
            do {
                let reply=try await deviceSession.queryScene(.sharedEventReplay(after:after,world:world),generation:generation)
                let page=try NODeviceDecoder.decode(NOSharedEventReplayV1.self,from:reply.bytes)
                try page.validate(world:world,after:after)
                guard foreground,valid,replaySupported,visibilityToken==token else { finishSharedOperation(token:token);return }
                guard page.available,let events=page.events,let cursor=page.cursor else { throw NOSceneFailure.invalid }
                var lines=[NOL10n.text("shared.replay.hint")]
                if page.reset==true { lines.append(NOL10n.text("shared.replay.reset")) }
                if page.truncated==true { lines.append(NOL10n.text("shared.replay.truncated")) }
                if events.isEmpty { lines.append(NOL10n.text("shared.replay.empty")) }
                for event in events {
                    let time=Date(timeIntervalSince1970:event.sampledAt).formatted(date:.abbreviated,time:.shortened)
                    let detail:String
                    if event.kind=="observation_gap" { detail=NOL10n.text("shared.replay.gap") }
                    else if event.kind=="layout_changed" {
                        detail=NOL10n.text("shared.events.layout_changed")+" · "+NOL10n.text(event.after==1 ? "shared.events.layoutReady":"shared.events.layoutUnavailable")
                    } else { detail=NOL10n.text("shared.events."+event.kind)+" · "+String(event.before)+" → "+String(event.after) }
                    lines.append(time+" · "+detail)
                }
                let sheet=UIAlertController(title:NOL10n.text("shared.replay.title"),message:lines.joined(separator:"\n\n"),preferredStyle:.alert)
                if page.more==true {
                    sheet.addAction(UIAlertAction(title:NOL10n.text("shared.lifecycle.nextPage"),style:.default) { [weak self] _ in
                        guard let self,self.visibilityToken==token else { return }
                        self.sharedPrompt=nil
                        self.loadReplay(world:world,token:token,after:cursor)
                    })
                }
                sheet.addAction(UIAlertAction(title:NOL10n.text("shared.control.cancel"),style:.cancel) { [weak self] _ in
                    guard let self,self.visibilityToken==token else { return }
                    self.sharedPrompt=nil;self.controlling=false;self.draw()
                })
                sharedPrompt=sheet;present(sheet,animated:true)
            } catch {
                guard visibilityToken==token else { return }
                controlling=false
                if foreground,valid,replaySupported,visibilityToken==token { controlMessage.text=NOL10n.text("shared.replay.failed") }
                draw()
            }
        }
    }
    private func openCalibration() {
        guard foreground,valid,layoutSupported,!busy,!controlling,deviceSession.snapshot.canQueryLife,let world else { return }
        controlling=true;controlMessage.text=nil;draw()
        let token=visibilityToken
        Task { [weak self] in
            guard let self else { return }
            do {
                let reply=try await deviceSession.queryScene(.sharedLayout(update:nil,world:world),generation:generation)
                let model=try NODeviceDecoder.decode(NOSharedLayoutV1.self,from:reply.bytes)
                try model.validate(world:world)
                editCalibration(model,index:0,edits:[],world:world,token:token)
            } catch { finishCalibration(token:token,message:"shared.calibration.failed") }
        }
    }
    private func finishCalibration(token:UUID,message:String?=nil) {
        guard visibilityToken==token else { return }
        sharedPrompt=nil;controlling=false
        if foreground,valid,layoutSupported,let message { controlMessage.text=NOL10n.text(message) }
        draw()
    }
    private func editCalibration(_ model:NOSharedLayoutV1,index:Int,edits:[NOSharedLayoutV1.Edit],world:NOPopulationWorld,token:UUID) {
        guard foreground,valid,layoutSupported,visibilityToken==token else { finishCalibration(token:token);return }
        guard index<model.screens.count else {
            let alert=UIAlertController(title:NOL10n.text("shared.calibration.title"),message:NOL10n.text("shared.calibration.confirm"),preferredStyle:.alert)
            alert.addAction(UIAlertAction(title:NOL10n.text("shared.control.cancel"),style:.cancel) { [weak self] _ in self?.finishCalibration(token:token) })
            alert.addAction(UIAlertAction(title:NOL10n.text("shared.calibration.save"),style:.default) { [weak self] _ in
                guard let self,self.visibilityToken==token else { return }
                self.sharedPrompt=nil
                self.saveCalibration(model,edits:edits,world:world,token:token)
            })
            sharedPrompt=alert;present(alert,animated:true);return
        }
        let row=model.screens[index]
        let title=NOL10n.text(row.local ? "shared.calibration.local":"shared.calibration.remote")+" "+String(index+1)+" · "+String(row.slot.prefix(8))
        let alert=UIAlertController(title:title,message:NOL10n.text("shared.calibration.measure"),preferredStyle:.alert)
        let values:[([Int]?,String)]=[(row.geometry?.originMm,"origin"),(row.geometry?.activeMm,"active"),
                                     (row.geometry?.bezelMm,"bezel"),(row.geometry?.pixels,"pixels")]
        for (value,key) in values {
            alert.addTextField { field in
                field.placeholder=NOL10n.text("shared.calibration."+key)
                field.text=value?.map { String($0) }.joined(separator:",")
                field.autocorrectionType = .no
                field.keyboardType = .numbersAndPunctuation
            }
        }
        alert.addAction(UIAlertAction(title:NOL10n.text("shared.control.cancel"),style:.cancel) { [weak self] _ in self?.finishCalibration(token:token) })
        alert.addAction(UIAlertAction(title:NOL10n.text("shared.calibration.next"),style:.default) { [weak self,weak alert] _ in
            guard let self,self.visibilityToken==token else { return }
            func parse(_ text:String?)->[Int] {
                let parts=(text ?? "").replacingOccurrences(of:"，",with:",").split(separator:",",omittingEmptySubsequences:false)
                let values=parts.compactMap { Int($0.trimmingCharacters(in:.whitespacesAndNewlines)) }
                return values.count==parts.count ? values : []
            }
            let fields=alert?.textFields ?? []
            guard fields.count==4 else { self.finishCalibration(token:token,message:"shared.calibration.invalid");return }
            let geometry=NOSharedLayoutV1.Geometry(originMm:parse(fields[0].text),activeMm:parse(fields[1].text),bezelMm:parse(fields[2].text),pixels:parse(fields[3].text))
            guard geometry.valid else { self.finishCalibration(token:token,message:"shared.calibration.invalid");return }
            self.sharedPrompt=nil
            let next=edits+[.init(slot:row.slot,geometry:geometry)]
            Task { @MainActor [weak self] in
                try? await Task.sleep(for:.milliseconds(350))
                self?.editCalibration(model,index:index+1,edits:next,world:world,token:token)
            }
        })
        sharedPrompt=alert;present(alert,animated:true)
    }
    private func saveCalibration(_ model:NOSharedLayoutV1,edits:[NOSharedLayoutV1.Edit],world:NOPopulationWorld,token:UUID) {
        guard foreground,valid,layoutSupported,visibilityToken==token else { finishCalibration(token:token);return }
        Task { [weak self] in
            guard let self else { return }
            do {
                let update=NOSharedLayoutV1.Update(revision:model.revision,rosterRevision:model.rosterRevision,screens:edits)
                let reply=try await deviceSession.queryScene(.sharedLayout(update:update,world:world),generation:generation)
                let saved=try NODeviceDecoder.decode(NOSharedLayoutV1.self,from:reply.bytes)
                try saved.validate(world:world)
                guard saved.revision != nil,saved.rosterRevision==model.rosterRevision,
                      saved.screens.allSatisfy({ row in edits.contains { $0.slot==row.slot && $0.geometry==row.geometry } })
                else { throw NOSceneFailure.uncertain }
                finishCalibration(token:token,message:"shared.calibration.saved")
                if visibilityToken==token { load() }
            } catch { finishCalibration(token:token,message:"shared.calibration.failed") }
        }
    }
    private func openActivity() {
        guard foreground,valid,activitySupported,!busy,!controlling,deviceSession.snapshot.canQueryLife,let world else { return }
        controlling=true;controlMessage.text=nil;draw()
        let extended=deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_encounter_history_v1")==true
        let breeding=extended && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_breeding_history_v1")==true
        let interactions=extended && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_interaction_history_v1")==true
        let contacts=extended && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_contact_history_v1")==true
        let contactSpecies=contacts && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_contact_species_v2")==true
        let nativeCapture=contactSpecies && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_native_capture_history_v1")==true
        loadActivity(world:world,token:visibilityToken,before:nil,extended:extended,breeding:breeding,interactions:interactions,contacts:contacts,contactSpecies:contactSpecies,nativeCapture:nativeCapture)
    }
    private func loadActivity(world:NOPopulationWorld,token:UUID,before:NOSharedActivityV1.Cursor?,extended:Bool,breeding:Bool,interactions:Bool,contacts:Bool,contactSpecies:Bool,nativeCapture:Bool) {
        guard foreground,valid,activitySupported,visibilityToken==token else { finishSharedOperation(token:token);return }
        guard (deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_encounter_history_v1")==true)==extended,
              (extended && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_breeding_history_v1")==true)==breeding,
              (extended && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_interaction_history_v1")==true)==interactions,
              (extended && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_contact_history_v1")==true)==contacts,
                       (contacts && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_contact_species_v2")==true)==contactSpecies,
                       (contactSpecies && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_native_capture_history_v1")==true)==nativeCapture else {
            controlMessage.text=NOL10n.text("shared.activity.unavailable")
            finishSharedOperation(token:token);return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                let command:NOSceneCommand=extended ? .sharedEncounterHistory(before:before,world:world,includeBreeding:breeding,includeInteractions:interactions,includeContacts:contacts,includeContactSpecies:contactSpecies,includeNativeCapture:nativeCapture) : .sharedActivity(before:before,world:world)
                let reply=try await deviceSession.queryScene(command,generation:generation)
                let page=try NODeviceDecoder.decode(NOSharedActivityV1.self,from:reply.bytes)
                try page.validate(world:world,before:before)
                guard foreground,valid,activitySupported,visibilityToken==token else { finishSharedOperation(token:token);return }
                guard (deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_encounter_history_v1")==true)==extended,
                      (extended && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_breeding_history_v1")==true)==breeding,
                      (extended && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_interaction_history_v1")==true)==interactions,
                      (extended && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_contact_history_v1")==true)==contacts,
                       (contacts && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_contact_species_v2")==true)==contactSpecies,
                       (contactSpecies && deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_native_capture_history_v1")==true)==nativeCapture,
                      page.available,let events=page.events,breeding || events.allSatisfy({$0.mother==nil && $0.offspring==nil}),
                      interactions || events.allSatisfy({!$0.isExtendedInteraction}),
                      contacts || events.allSatisfy({!$0.isIndependentContact}),
                      nativeCapture || events.allSatisfy({$0.nativeOutcome==nil &&  $0.resource?.captureShare==nil && $0.cooperativeDetail==nil && $0.defenseResult==nil && $0.counterResult==nil}),
                       events.allSatisfy({!$0.isIndependentContact || ($0.contactTargetSpecies != nil)==contactSpecies}) else { throw NOSceneFailure.invalid }
                var lines:[String]=[]
                for event in events {
                    let name=NOL10n.text(event.nativeOutcome.map { "shared.activity.nativeOutcome."+$0 } ?? ("shared.activity."+event.kind))
                    let time=Date(timeIntervalSince1970:event.issuedAt).formatted(date:.abbreviated,time:.shortened)
                    var subject=""
                    if let resident=event.resident {
                        subject=NOLifePresentation.species(resident.species)+" · "+String(resident.subject.uuidString.prefix(8))
                        if !event.isIndependentContact { subject+=" · #"+String(resident.generation) }
                    } else if let resource=event.resource {
                        subject=NOL10n.text("shared.activity."+resource.kind)+" · "+resource.mass.formatted(.number.precision(.fractionLength(0...6)))
                        if let share=resource.captureShare {
                            subject+="\n"+NOL10n.text("shared.activity.cooperativePlan")+" "+String(share.planRequest.prefix(12))
                            subject+=" · "+NOL10n.text("shared.activity.nutritionShare")+" "+String(share.shareId.prefix(12))
                            subject+="\n"+NOL10n.text("shared.activity.captureActor")+" "+String(share.actor.uuidString.prefix(8))
                            subject+=" · "+NOL10n.text("shared.activity.encounterTarget")+" "+String(share.victim.uuidString.prefix(8))
                            subject+=" · "+NOL10n.text("shared.activity.actionId")+" "+String(share.actionId.prefix(12))
                        }
                    }
                    if let purpose=event.contactPurpose,let role=event.contactRole {
                        subject+=" · "+NOL10n.text("shared.activity.contactPurpose."+purpose)+" · "+NOL10n.text("shared.activity.contactRole."+role)
                    }
                    if let target=event.encounterTarget {
                        let species=event.contactTargetSpecies.map { NOLifePresentation.species($0)+" · " } ?? ""
                        subject+=" · "+NOL10n.text("shared.activity.encounterTarget")+" "+species+String(target.uuidString.prefix(8))
                    }
                    if let mother=event.mother { subject+=" · "+NOL10n.text("shared.activity.mother")+" "+String(mother.uuidString.prefix(8)) }
                    if let offspring=event.offspring { subject+=" · "+NOL10n.text("shared.activity.offspring")+" "+String(offspring.uuidString.prefix(8)) }
                    if let detail=event.cooperativeDetail {
                        subject+="\n"+NOL10n.text("shared.activity.cooperativePlan")+" "+String(detail.planRequest.prefix(12))
                        subject+="\n"+NOL10n.text("shared.activity.cooperativeShares")+" ("+String(detail.shares.count)+")"
                        for share in detail.shares {
                            let mass=(Double(share.units)/1_000_000).formatted(.number.precision(.fractionLength(0...6)))
                            subject+="\n"+String(share.actor.uuidString.prefix(8))+" · "+String(share.owner.prefix(8))+" · "+mass+" · "+NOL10n.text("shared.activity.shareStatus."+share.status)
                            subject+="\n"+NOL10n.text("shared.activity.nutritionShare")+" "+String(share.shareId.prefix(12))
                        }
                    }
                    if let defense=event.defenseResult {
                        subject+="\n"+NOL10n.text("shared.activity.defenseResult")+" · "+NOL10n.text("shared.activity.threat")+" "+String(defense.threat.uuidString.prefix(8))
                        for contribution in defense.contributions {
                            let prevented=(Double(contribution.units)/1_000_000).formatted(.number.precision(.fractionLength(0...6)))
                            subject+="\n"+String(contribution.subject.uuidString.prefix(8))+" · "+NOL10n.text("shared.activity.preventedDamage")+" "+prevented
                        }
                        let status=event.counterResult?.status ?? defense.counterState
                        subject+="\n"+NOL10n.text("shared.activity.counterResult")+" · "+NOL10n.text("shared.activity.counterStatus."+status)
                        if let before=event.counterResult?.before ?? defense.counter?.before,let after=event.counterResult?.after ?? defense.counter?.after {
                            subject+=" · "+before.formatted(.number.precision(.fractionLength(0...6)))+" → "+after.formatted(.number.precision(.fractionLength(0...6)))
                        }
                    }
                    lines.append(time+" · "+name+"\n"+subject+" · "+String(event.peer.prefix(8)))
                }
                let hint=NOL10n.text(contacts ? "shared.activity.contactHint" : (interactions ? "shared.activity.interactionHint" : (breeding ? "shared.activity.breedingHint" : (extended ? "shared.activity.encounterHint":"shared.activity.hint"))))
                let message=lines.isEmpty ? NOL10n.text("shared.activity.empty") : hint+"\n\n"+lines.joined(separator:"\n\n")
                let sheet=UIAlertController(title:NOL10n.text("shared.activity.title"),message:message,preferredStyle:.alert)
                if let next=page.next {
                    sheet.addAction(UIAlertAction(title:NOL10n.text("shared.lifecycle.nextPage"),style:.default) { [weak self] _ in
                        guard let self,self.visibilityToken==token else { return }
                        self.sharedPrompt=nil
                        self.loadActivity(world:world,token:token,before:next,extended:extended,breeding:breeding,interactions:interactions,contacts:contacts,contactSpecies:contactSpecies,nativeCapture:nativeCapture)
                    })
                }
                if before != nil {
                    sheet.addAction(UIAlertAction(title:NOL10n.text("shared.lifecycle.firstPage"),style:.default) { [weak self] _ in
                        guard let self,self.visibilityToken==token else { return }
                        self.sharedPrompt=nil
                        self.loadActivity(world:world,token:token,before:nil,extended:extended,breeding:breeding,interactions:interactions,contacts:contacts,contactSpecies:contactSpecies,nativeCapture:nativeCapture)
                    })
                }
                sheet.addAction(UIAlertAction(title:NOL10n.text("shared.control.cancel"),style:.cancel) { [weak self] _ in
                    guard let self,self.visibilityToken==token else { return }
                    self.sharedPrompt=nil;self.controlling=false;self.draw()
                })
                sharedPrompt=sheet
                present(sheet,animated:true)
            } catch {
                guard visibilityToken==token else { return }
                controlling=false
                if foreground,valid,visibilityToken==token,activitySupported { controlMessage.text=NOL10n.text("shared.activity.unavailable") }
                draw()
            }
        }
    }
    private func chooseDeparture() {
        guard foreground,valid,lifecycleSupported,!busy,!controlling,deviceSession.snapshot.canQueryLife,let world else { return }
        controlling=true;controlMessage.text=nil;draw()
        loadDeparturePage(world:world,token:visibilityToken,before:nil)
    }
    private func loadDeparturePage(world:NOPopulationWorld,token:UUID,before:NOSharedHistoryV1.Cursor?) {
        guard foreground,valid,lifecycleSupported,visibilityToken==token else { finishSharedOperation(token:token);return }
        Task { [weak self] in
            guard let self else { return }
            do {
                let departures:[NOSharedControlV1.Escrow.Departure]
                let next:NOSharedHistoryV1.Cursor?
                if deviceSession.snapshot.dashboard.info?.capabilities.contains("shared_history_v1")==true {
                    let reply=try await deviceSession.queryScene(.sharedHistory(before:before,world:world),generation:generation)
                    let page=try NODeviceDecoder.decode(NOSharedHistoryV1.self,from:reply.bytes)
                    try page.validate(world:world,before:before)
                    guard page.available,let rows=page.departures else { throw NOSceneFailure.invalid }
                    departures=rows;next=page.next
                } else {
                    guard before==nil else { throw NOSceneFailure.invalid }
                    let reply=try await deviceSession.queryScene(.sharedControl(paused:nil,revision:nil,world:world),generation:generation)
                    let setting=try NODeviceDecoder.decode(NOSharedControlV1.self,from:reply.bytes)
                    try setting.validate(world:world)
                    departures=setting.paused ? [] : setting.escrow?.recentExports ?? []
                    next=nil
                }
                guard foreground,valid,lifecycleSupported,visibilityToken==token else { finishSharedOperation(token:token);return }
                guard !departures.isEmpty || before != nil else {
                    controlling=false;controlMessage.text=NOL10n.text("shared.lifecycle.noDepartures");draw();return
                }
                let sheet=UIAlertController(title:NOL10n.text("shared.lifecycle.title"),message:NOL10n.text("shared.lifecycle.hint"),preferredStyle:.actionSheet)
                for departure in departures {
                    let title=NOLifePresentation.species(departure.species)+" · "+String(departure.subject.uuidString.prefix(8))
                    sheet.addAction(UIAlertAction(title:title,style:.default) { [weak self] _ in
                        guard let self,self.visibilityToken==token else { return }
                        self.sharedPrompt=nil
                        self.queryDeparture(departure,world:world,token:token)
                    })
                }
                if let next {
                    sheet.addAction(UIAlertAction(title:NOL10n.text("shared.lifecycle.nextPage"),style:.default) { [weak self] _ in
                        guard let self,self.visibilityToken==token else { return }
                        self.sharedPrompt=nil
                        self.loadDeparturePage(world:world,token:token,before:next)
                    })
                }
                if before != nil {
                    sheet.addAction(UIAlertAction(title:NOL10n.text("shared.lifecycle.firstPage"),style:.default) { [weak self] _ in
                        guard let self,self.visibilityToken==token else { return }
                        self.sharedPrompt=nil
                        self.loadDeparturePage(world:world,token:token,before:nil)
                    })
                }
                sheet.addAction(UIAlertAction(title:NOL10n.text("shared.control.cancel"),style:.cancel) { [weak self] _ in
                    guard let self,self.visibilityToken==token else { return }
                    self.sharedPrompt=nil;self.controlling=false;self.draw()
                })
                sheet.popoverPresentationController?.sourceView=lifecycleButton
                sheet.popoverPresentationController?.sourceRect=lifecycleButton.bounds
                sharedPrompt=sheet
                present(sheet,animated:true)
            } catch {
                guard visibilityToken==token else { return }
                controlling=false
                if foreground,valid,visibilityToken==token { controlMessage.text=NOL10n.text("shared.lifecycle.unavailable") }
                draw()
            }
        }
    }
    private func queryDeparture(_ departure:NOSharedControlV1.Escrow.Departure,world:NOPopulationWorld,token:UUID) {
        guard foreground,valid,lifecycleSupported,visibilityToken==token else { finishSharedOperation(token:token);return }
        Task { [weak self] in
            guard let self else { return }
            defer { finishSharedOperation(token:token) }
            do {
                let reply=try await deviceSession.queryScene(.sharedLifecycle(id:departure.id,world:world),generation:generation)
                let result=try NODeviceDecoder.decode(NOSharedLifecycleV1.self,from:reply.bytes)
                try result.validate(world:world,departure:departure)
                guard foreground,valid,visibilityToken==token,lifecycleSupported else { return }
                var lines=[NOL10n.text("shared.readAt")+" "+Date().formatted(date:.omitted,time:.standard),
                           NOLifePresentation.species(departure.species)+" · "+String(departure.subject.uuidString.prefix(8))]
                if result.available,let state=result.state {
                    lines.append(NOL10n.text("shared.lifecycle."+state))
                    if let death=result.death {
                        let key="eco.cause."+death.cause
                        let localized=NOL10n.text(key)
                        lines.append(NOL10n.text("shared.lifecycle.cause")+": "+(localized==key ? death.cause : localized))
                    }
                } else { lines.append(NOL10n.text("shared.lifecycle.unavailable")) }
                controlMessage.text=lines.joined(separator:"\n")
            } catch {
                if foreground,valid,visibilityToken==token { controlMessage.text=NOL10n.text("shared.lifecycle.unavailable") }
            }
        }
    }
    private func showEscrow() {
        guard foreground,valid,controlSupported,!busy,!controlling,deviceSession.snapshot.canQueryLife,let world else { return }
        controlling=true;controlMessage.text=nil;draw()
        let token=visibilityToken
        Task { [weak self] in
            guard let self else { return }
            defer { finishSharedOperation(token:token) }
            do {
                let reply=try await deviceSession.queryScene(.sharedControl(paused:nil,revision:nil,world:world),generation:generation)
                let setting=try NODeviceDecoder.decode(NOSharedControlV1.self,from:reply.bytes)
                try setting.validate(world:world)
                guard foreground,valid,controlSupported,visibilityToken==token else { return }
                let date=Date().formatted(date:.omitted,time:.standard)
                let details=escrowHint(setting) ?? NOL10n.text("shared.control.escrowUnknown")
                controlMessage.text=NOL10n.text("shared.readAt")+" "+date+"\n"+details
            } catch {
                if foreground,valid,visibilityToken==token { controlMessage.text=NOL10n.text("shared.control.failed") }
            }
        }
    }
    private func openControl() {
        guard foreground,valid,controlSupported,!busy,!controlling,deviceSession.snapshot.canQueryLife,let world else { return }
        controlling=true;controlMessage.text=nil;draw()
        let token=visibilityToken
        Task { [weak self] in
            guard let self else { return }
            do {
                let reply=try await deviceSession.queryScene(.sharedControl(paused:nil,revision:nil,world:world),generation:generation)
                let setting=try NODeviceDecoder.decode(NOSharedControlV1.self,from:reply.bytes)
                try setting.validate(world:world)
                guard foreground,valid,controlSupported,visibilityToken==token else {
                    finishSharedOperation(token:token);return
                }
                let title=NOL10n.text(setting.paused ? "shared.control.resume":"shared.control.pause")
                let hint=NOL10n.text("shared.control.hint")
                let detail=escrowHint(setting)
                let alert=UIAlertController(title:title,message:detail.map { hint+"\n\n"+$0 } ?? hint,preferredStyle:.alert)
                alert.addAction(UIAlertAction(title:NOL10n.text("shared.control.cancel"),style:.cancel) { [weak self] _ in
                    guard let self,self.visibilityToken==token else { return }
                    self.sharedPrompt=nil;self.controlling=false;self.draw()
                })
                alert.addAction(UIAlertAction(title:title,style:.default) { [weak self] _ in
                    guard let self,self.visibilityToken==token else { return }
                    self.sharedPrompt=nil
                    self.applyControl(setting,world:world,token:token)
                })
                sharedPrompt=alert
                present(alert,animated:true)
            } catch {
                guard visibilityToken==token else { return }
                controlling=false
                if valid && foreground && visibilityToken==token { controlMessage.text=NOL10n.text("shared.control.failed") }
                draw()
            }
        }
    }
    private func escrowHint(_ setting:NOSharedControlV1) -> String? {
        guard let escrow=setting.escrow else { return nil }
        guard escrow.available,let pending=escrow.pendingExports else { return NOL10n.text("shared.control.escrowUnknown") }
        var lines=[pending>0 ? String(format:NOL10n.text("shared.control.escrowPending"),pending) : NOL10n.text("shared.control.escrowClear")]
        if let breakdown=escrow.resourceBreakdown {
            for kind in ["stock","organic","mineral"] {
                guard let counts=breakdown[kind] else { continue }
                lines.append(String(format:NOL10n.text("shared.control.resourceCounts"),
                    NOL10n.text("shared.control.resource."+kind),counts.pending,counts.delivered,counts.refunded))
            }
        }
        if let counts=escrow.carcassTransfers {
            lines.append(String(format:NOL10n.text("shared.control.resourceCounts"),NOL10n.text("shared.lifecycle.carcass"),counts.pending,counts.delivered,counts.refunded))
        }
        if let counts=escrow.contactBreakdown {
            lines.append(String(format:NOL10n.text("shared.control.contactCounts"),counts.pending,counts.confirmedHits,counts.confirmedMisses,counts.unverified))
            if let unknown=counts.unknownExpired,unknown>0 {
                lines.append(String(format:NOL10n.text("shared.control.contactUnknownExpired"),unknown))
            }
        }
        if let retained=escrow.retainedResourceEvents {
            lines.append(String(format:NOL10n.text("shared.control.retainedHistory"),retained))
        }
        if let retained=escrow.retainedResidentEvents {
            lines.append(String(format:NOL10n.text("shared.control.retainedResidentHistory"),retained))
        }
        if let peers=escrow.peerBreakdown {
            for peer in peers.keys.sorted() {
                guard let counts=peers[peer] else { continue }
                let name=peer=="retained-other" ? NOL10n.text("shared.control.retiredPeers") :
                    NOL10n.text("shared.control.peer")+" "+String(peer.prefix(12))
                lines.append(String(format:NOL10n.text("shared.control.resourceCounts"),
                    name,counts.pending,counts.delivered,counts.refunded))
            }
        }
        if let unverified=escrow.unverifiedReceipts,unverified>0 {
            lines.append(String(format:NOL10n.text("shared.control.escrowUnverified"),unverified))
        }
        return lines.joined(separator:"\n")
    }
    private func applyControl(_ setting:NOSharedControlV1,world:NOPopulationWorld,token:UUID) {
        guard foreground,valid,controlSupported,visibilityToken==token else { finishSharedOperation(token:token);return }
        Task { [weak self] in
            guard let self else { return }
            defer { finishSharedOperation(token:token,refresh:true) }
            do {
                let reply=try await deviceSession.queryScene(.sharedControl(paused:!setting.paused,revision:setting.revision,world:world),generation:generation)
                let updated=try NODeviceDecoder.decode(NOSharedControlV1.self,from:reply.bytes)
                try updated.validate(world:world)
                guard updated.paused != setting.paused,updated.revision==setting.revision+1 else { throw NOSceneFailure.uncertain }
                guard foreground,valid,controlSupported,visibilityToken==token else { return }
                value=nil;readAt=nil;readUptime=nil
                let message=NOL10n.text(updated.paused ? "shared.control.paused":"shared.control.resumed")
                controlMessage.text=escrowHint(updated).map { message+"\n"+$0 } ?? message
            } catch {
                if foreground,valid,visibilityToken==token { controlMessage.text=NOL10n.text("shared.control.failed") }
            }
        }
    }
    private func load() {
        Task { [weak self] in await self?.refreshStatus() }
    }
    private func refreshStatus() async {
        guard built,foreground,valid,!busy,!controlling,deviceSession.snapshot.canQueryLife else {
            if built && visible && !fresh { draw() }
            return
        }
        let token=visibilityToken
        busy=true;failed=false;draw()
        defer { busy=false;if built && visible { draw() } }
        do {
            let raw=try await deviceSession.queryLife(.sharedStatus,generation:generation)
            let status=try NODeviceDecoder.decode(NOSharedStatusV1.self,from:raw)
            try status.validate()
            guard !Task.isCancelled,foreground,valid,visibilityToken==token else { return }
            value=status;readAt=Date();readUptime=ProcessInfo.processInfo.systemUptime
        } catch {
            if foreground,valid,visibilityToken==token,!Task.isCancelled {
                failed=true;value=nil;readAt=nil;readUptime=nil
            }
        }
    }
}

@MainActor
private final class NOSharedLayoutPreview:UIView {
    private let geometry:NOSharedStatusV1.DisplayLayout
    init(layout:NOSharedStatusV1.DisplayLayout) {
        self.geometry=layout
        super.init(frame:.zero)
        backgroundColor = .secondarySystemBackground
        layer.cornerRadius=12
        isAccessibilityElement=true
        accessibilityLabel=NOL10n.text("shared.layout.title")
        accessibilityValue=String(layout.screens.count)+" "+NOL10n.text("shared.layout.screens")
        accessibilityHint=NOL10n.text("shared.layout.hint")
        contentMode = .redraw
    }
    required init?(coder:NSCoder) { nil }
    override func draw(_ rect:CGRect) {
        guard let context=UIGraphicsGetCurrentContext() else { return }
        let extent=CGSize(width:CGFloat(geometry.extent[0]),height:CGFloat(geometry.extent[1]))
        let area=bounds.insetBy(dx:12,dy:12)
        guard area.width>0,area.height>0 else { return }
        let scale=min(area.width/extent.width,area.height/extent.height)
        let origin=CGPoint(x:area.midX-extent.width*scale/2,y:area.midY-extent.height*scale/2)
        // The paired status has already validated the indices and active
        // overlap. Draw only reported physical seams, never guessed links.
        if let seams=geometry.seams {
            context.saveGState()
            context.setStrokeColor(UIColor.secondaryLabel.cgColor)
            context.setLineWidth(1.5)
            context.setLineDash(phase:0,lengths:[3,2])
            for seam in seams {
                let a=geometry.screens[seam.first].rect
                let b=geometry.screens[seam.second].rect
                let middle=CGFloat((seam.span[0]+seam.span[1])/2)*scale
                if seam.axis=="horizontal" {
                    context.move(to:CGPoint(x:origin.x+CGFloat(a[0]+a[2])*scale,y:origin.y+middle))
                    context.addLine(to:CGPoint(x:origin.x+CGFloat(b[0])*scale,y:origin.y+middle))
                } else {
                    context.move(to:CGPoint(x:origin.x+middle,y:origin.y+CGFloat(a[1]+a[3])*scale))
                    context.addLine(to:CGPoint(x:origin.x+middle,y:origin.y+CGFloat(b[1])*scale))
                }
                context.strokePath()
            }
            context.restoreGState()
        }
        for screen in geometry.screens {
            let r=screen.rect
            let box=CGRect(x:origin.x+CGFloat(r[0])*scale,y:origin.y+CGFloat(r[1])*scale,
                           width:CGFloat(r[2])*scale,height:CGFloat(r[3])*scale)
            context.setFillColor((screen.local ? UIColor.systemTeal : UIColor.systemBlue).cgColor)
            context.fill(box)
            if screen.local && box.width>=20 && box.height>=20 {
                context.setStrokeColor(UIColor.white.cgColor)
                context.setLineWidth(2)
                context.stroke(box.insetBy(dx:3,dy:3))
            }
        }
    }
}
