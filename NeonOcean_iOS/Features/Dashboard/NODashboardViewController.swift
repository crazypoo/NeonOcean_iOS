import UIKit
import PToolsTheme
import CoreImage
import CoreVideo
@preconcurrency import AVFoundation
@preconcurrency import Photos

@MainActor
final class NODashboardViewController: NODeviceAwareViewController {
    private let statusStack = UIStackView()
    private let deviceStack = UIStackView()
    private let ecologyStack = UIStackView()
    private let diagnosticStack = UIStackView()
    private lazy var refreshButton = NOComponents.button(NOL10n.text("device.refresh"), symbol: "arrow.clockwise") { [weak self] in
        self?.deviceSession.refreshDashboard()
    }
    private let progress = UIActivityIndicatorView(style: .medium)
    private lazy var liveButton = NOComponents.button(NOL10n.text("live.title"), symbol: "video") { [weak self] in
        guard let self, self.deviceSession.snapshot.lanReadActive, self.presentedViewController == nil else { return }
        let player = NOLiveViewerController(device: self.deviceSession)
        player.modalPresentationStyle = .fullScreen
        self.present(player, animated: true)
    }
    private var freshnessTask: Task<Void, Never>?
    private var lastSnapshot: NODeviceSnapshot?
    private var renderedDashboard: NODashboardSnapshot?
    private var renderedSupported: Bool?
    private var renderedReady: Bool?
    private var built = false
    private lazy var worldsButton=NOComponents.button(NOL10n.text("worlds.title"),symbol:"globe") { [weak self] in
        guard let self,self.deviceSession.snapshot.worldsSupported else { return }
        self.navigationController?.pushViewController(NOWorldsViewController(deviceSession:self.deviceSession),animated:true)
    }
    private var promptedGeneration: UUID?
    private var dashboardVisible=false
    private lazy var setupButton = NOComponents.button(NOL10n.text("setup.title"),symbol:"globe") { [weak self] in self?.openOceanSetup() }

//    deinit { freshnessTask?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("tab.dashboard"))
        heading("NeonOcean", detail: NOL10n.text("dashboard.subtitle"))
        addDeviceStatus()
        add(liveButton)
        add(NOComponents.button(NOL10n.text("eco.title"),symbol:"waveform.path") { [weak self] in
            guard let self else { return }
            self.navigationController?.pushViewController(NOEcologyViewController(deviceSession:self.deviceSession),animated:true)
        })
        progress.color = NOTheme.color(.accent)
        add(setupButton)
        add(worldsButton)
        add(refreshButton)
        add(progress)
        for (title, stack) in [
            ("device.snapshot", statusStack),
            ("dashboard.device", deviceStack),
            ("dashboard.ecology", ecologyStack),
            ("device.diagnostics", diagnosticStack)
        ] {
            stack.axis = .vertical
            stack.spacing = 8
            add(NOComponents.card([NOComponents.label(NOL10n.text(title), style: .headline), stack]))
        }
        built = true
        renderDevice(deviceSession.snapshot)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Local clock only; no BLE polling. Freshness continues aging while the page is visible.
        freshnessTask?.cancel()
        freshnessTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                guard let self, let snapshot = self.lastSnapshot else { continue }
                self.renderFreshness(snapshot.dashboard)
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        dashboardVisible=true
        offerSetup(deviceSession.snapshot)
    }
    private func offerSetup(_ snapshot: NODeviceSnapshot) {
        guard dashboardVisible,snapshot.bootstrapSupported,snapshot.dashboard.status?.available == false,snapshot.canQueryScene,snapshot.canQueryLife,let generation=snapshot.connectionGeneration,promptedGeneration != generation,viewIfLoaded?.window != nil,navigationController?.topViewController === self,presentedViewController == nil,tabBarController?.presentedViewController == nil,navigationController?.transitionCoordinator == nil else { return }
        promptedGeneration=generation
        openOceanSetup()
    }
    private func openOceanSetup() {
        guard deviceSession.snapshot.bootstrapSupported,navigationController?.topViewController === self else { return }
        navigationController?.pushViewController(NOOceanSetupViewController(deviceSession:deviceSession),animated:true)
    }

    override func viewWillDisappear(_ animated: Bool) {
        dashboardVisible=false
        super.viewWillDisappear(animated)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        freshnessTask?.cancel()
        freshnessTask = nil
    }

    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        lastSnapshot = snapshot
        guard built else { return }
        liveButton.isEnabled = snapshot.lanReadActive && snapshot.connectionGeneration != nil
        setupButton.isHidden = !snapshot.bootstrapSupported || snapshot.dashboard.status?.available == true
        setupButton.isEnabled = snapshot.canQueryScene && snapshot.canQueryLife
        worldsButton.isHidden = !snapshot.worldsSupported || snapshot.dashboard.status?.available != true
        worldsButton.isEnabled = snapshot.canQueryScene && snapshot.canQueryLife
        offerSetup(snapshot)
        let supported = snapshot.phase == .ready && snapshot.details?.capabilities.contains(.device) == true
        refreshButton.isEnabled = supported && snapshot.canQueryLife
        if snapshot.dashboard.loading { progress.startAnimating() } else { progress.stopAnimating() }
        progress.isHidden = !snapshot.dashboard.loading
        let ready = snapshot.phase == .ready
        guard renderedDashboard != snapshot.dashboard || renderedSupported != supported || renderedReady != ready else { return }
        renderedDashboard = snapshot.dashboard; renderedSupported = supported; renderedReady = ready
        renderFreshness(snapshot.dashboard)
        for stack in [deviceStack, ecologyStack, diagnosticStack] { clear(stack) }
        guard supported else {
            let key = snapshot.phase == .ready ? "device.error.unsupported" : "dashboard.unavailable"
            for stack in [deviceStack, ecologyStack, diagnosticStack] { message(key, into: stack) }
            return
        }

        let data = snapshot.dashboard
        if let info = data.info {
            row("device.name", info.device, in: deviceStack)
            row("device.architecture", info.architecture, in: deviceStack)
            row("device.engine", info.resourceEngine, in: deviceStack)
            row("device.schema", number(info.databaseSchema), in: deviceStack)
        } else { message(data.infoErrorKey ?? (data.loading ? "state.loading" : "dashboard.unavailable"), into: deviceStack) }

        if let value = data.status, value.available {
            if let habitat=value.regionalEnvironment {
                row("foodweb.region",NOL10n.text("worlds.biome."+habitat.biomeId),in:ecologyStack)
                row("habitat.temperature",(decimal(habitat.temperature) ?? "0")+" °C",in:ecologyStack)
            }
            if let slots=value.availableSlots { row("population.capacity",String(slots),in:ecologyStack) }
            if let reserved=value.reservedPopulation { row("population.reserved",String(reserved),in:ecologyStack) }
            row("device.population", number(value.population), in: ecologyStack)
            row("device.births", number(value.births), in: ecologyStack)
            row("device.deaths", number(value.deaths), in: ecologyStack)
            row("device.mutations", number(value.mutations), in: ecologyStack)
            row("device.broods", number(value.broods), in: ecologyStack)
            row("device.territories", number(value.territories), in: ecologyStack)
            row("device.relations", number(value.relations), in: ecologyStack)
            row("device.mode", value.mode, in: ecologyStack)
            row("device.scene", value.scene.map { NOScenePresentation.name($0) }, in: ecologyStack)
            row("device.timeScale", decimal(value.timeScale), in: ecologyStack)
            row("device.oxygen", score(value.oxygen), in: ecologyStack)
            row("device.quality", score(value.quality), in: ecologyStack)
            row("device.nutrients", score(value.nutrients), in: ecologyStack)
            message("device.simulatedScores", into: ecologyStack)
        } else { message(data.status?.available == false ? "device.noSnapshot" : (data.errorKey ?? (data.loading ? "state.loading" : "dashboard.unavailable")), into: ecologyStack) }

        if let d = data.diagnostics {
            row("device.architecture", d.architecture, in: diagnosticStack)
            row("device.os", d.os, in: diagnosticStack)
            row("device.disk", bytes(d.diskFreeBytes), in: diagnosticStack)
            row("device.cpu", decimal(d.cpuTemperatureC).map { $0 + " °C" }, in: diagnosticStack)
            row("device.load", d.loadAverage?.map { decimal($0) ?? "—" }.joined(separator: " / "), in: diagnosticStack)
            row("device.memoryTotal", kib(d.memoryKiB?.total), in: diagnosticStack)
            row("device.memoryAvailable", kib(d.memoryKiB?.available), in: diagnosticStack)
            if let world = d.world {
                row("device.snapshotID", number(world.snapshotId), in: diagnosticStack)
            }
            if d.worldError != nil { message("device.worldError", into: diagnosticStack) }
            if let p = d.performance {
                if p.stale == false {
                    row("device.fps", decimal(p.fps), in: diagnosticStack)
                    row("device.simDropped", decimal(p.droppedSimSeconds).map { $0 + " s" }, in: diagnosticStack)
                    row("device.simDebt", decimal(p.simDebtSeconds).map { $0 + " s" }, in: diagnosticStack)
                } else { message("device.heartbeatHint", into: diagnosticStack) }
            }
            diagnosticStack.addArrangedSubview(NOComponents.button(NOL10n.text("device.exportDiagnostics"), symbol:"square.and.arrow.up") { [weak self] in
                guard let self, self.deviceSession.snapshot.phase == .ready,
                      self.deviceSession.snapshot.dashboard.diagnostics == d,
                      let report = try? d.redactedReport() else { return }
                let sheet = UIActivityViewController(activityItems:[report], applicationActivities:nil)
                sheet.popoverPresentationController?.sourceView = self.diagnosticStack
                sheet.popoverPresentationController?.sourceRect = self.diagnosticStack.bounds
                self.present(sheet,animated:true)
            })
            if let engine = d.engine {
                row("device.fps", decimal(engine.fps), in: diagnosticStack)
                row("device.visualTier", engine.quality, in: diagnosticStack)
                row("device.engineMemory", bytes(engine.memoryBytes), in: diagnosticStack)
                row("device.saveDuration", decimal(engine.saveDurationMs).map { $0 + " ms" }, in: diagnosticStack)
                row("device.saveErrors", number(engine.saveErrors), in: diagnosticStack)
                row("device.heartbeatAt", engine.timestamp.map { stamp($0) }, in: diagnosticStack)
                message("device.heartbeatHint", into: diagnosticStack)
            }
        } else { message(data.diagnosticsErrorKey ?? (data.loading ? "state.loading" : "dashboard.unavailable"), into: diagnosticStack) }
    }

    private func renderFreshness(_ data: NODashboardSnapshot) {
        clear(statusStack)
        if let value = data.status, value.available {
            row("device.snapshotID", number(value.snapshotId), in: statusStack)
            row("device.savedAt", value.savedAt.map { stamp($0) }, in: statusStack)
            row("device.freshness", NOL10n.text("device.freshness." + value.freshness().rawValue), in: statusStack)
            if value.recovered == true { message("device.recovered", into: statusStack) }
            if let history=value.rendererRecovery {
                row("device.rendererRecovery", "#\(history.replaced) → #\(history.source) → #\(history.promoted)", in:statusStack)
            }
        } else if data.status?.available == false { message("device.noSnapshot", into: statusStack) }
        else { message(data.loading ? "state.loading" : "dashboard.unavailable", into: statusStack) }
        if let received = data.receivedAt { row("device.receivedAt", received.formatted(date: .abbreviated, time: .standard), in: statusStack) }
        if let error = data.errorKey {
            message(error, into: statusStack)
            if data.status?.available == true { message("device.previousData", into: statusStack) }
        }
    }

    private func clear(_ stack: UIStackView) {
        for view in stack.arrangedSubviews { stack.removeArrangedSubview(view); view.removeFromSuperview() }
    }
    private func row(_ key: String, _ value: String?, in stack: UIStackView) {
        stack.addArrangedSubview(NOComponents.label(NOL10n.text(key) + ": " + (value ?? "—"), secondary: true))
    }
    private func message(_ key: String, into stack: UIStackView) {
        stack.addArrangedSubview(NOComponents.label(NOL10n.text(key), secondary: true))
    }
    private func number<T: BinaryInteger>(_ value: T?) -> String? { value.map { String($0) } }
    private func decimal(_ value: Double?) -> String? {
        guard let value, value.isFinite else { return nil }
        return value.formatted(.number.precision(.fractionLength(0...2)))
    }
    private func score(_ value: Double?) -> String? { decimal(value).map { $0 + " / 100" } }
    private func bytes(_ value: UInt64?) -> String? {
        guard let value, value <= UInt64(Int64.max) else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file)
    }
    private func kib(_ value: UInt64?) -> String? {
        guard let value, value <= UInt64(Int64.max) / 1024 else { return nil }
        return bytes(value * 1024)
    }
    private func stamp(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0, seconds < 253402300800 else { return "—" }
        return Date(timeIntervalSince1970: seconds).formatted(date: .abbreviated, time: .standard)
    }
}


/// Formal foreground viewer. All video comes from the same authenticated device
/// session, with one native renderer. No ReplayKit, desktop capture or microphone.
@MainActor
final class NOLiveViewerController: UIViewController {
    private let device: NODeviceSession
    private let manager = NOWebRTCManager()
    private let status = UILabel()
    private let overlay = UILabel()
    private let metrics = UILabel()
    private let quality = UISegmentedControl(items: [
        NOL10n.text("live.auto"), NOL10n.text("live.low"), NOL10n.text("live.standard")
    ])
    private let play = UIButton(type: .system)
    private let photo = UIButton(type: .system)
    private let record = UIButton(type: .system)
    private let recorder = NOLiveRecorder()
    private var recordTask: Task<Void, Never>?
    private var finishing = false
    private var exportingPhoto = false
    private var generation: UUID?
    private var intendedDevice: UUID?
    private var wantsPlayback = false
    private var suspended = false
    private var visible = false
    private var recoveryAttempts = 0
    private var recoveryTask: Task<Void, Never>?
    private var landscape = false
    private var chrome: [UIStackView] = []
    private var normalVideoConstraints: [NSLayoutConstraint] = []
    private var fullVideoConstraints: [NSLayoutConstraint] = []
    private var hasAppeared = false
    private var showEcology = true
    private let ci = CIContext(options: [.cacheIntermediates: false])

    init(device: NODeviceSession) {
        self.device = device
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { landscape ? .landscape : .allButUpsideDown }
    override var prefersStatusBarHidden: Bool { landscape }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let video = manager.session.view
        video.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(video)
        let close = button("live.close", symbol: "xmark") { [weak self] in
            self?.stop()
            self?.dismiss(animated: true)
        }
        let rotate = button("live.fullscreen", symbol: "arrow.up.left.and.arrow.down.right") { [weak self] in self?.toggleLandscape() }
        let info = button("live.overlay", symbol: "info.circle") { [weak self] in
            guard let self else { return }
            self.showEcology.toggle()
            self.overlay.isHidden = !self.showEcology
        }
        configure(play, "live.start", "play.fill") { [weak self] in self?.togglePlayback() }
        configure(photo, "live.photo", "camera") { [weak self] in self?.savePhoto() }
        configure(record, "live.record", "record.circle") { [weak self] in self?.toggleRecording() }
        photo.isEnabled = false; record.isEnabled = false
        quality.selectedSegmentIndex = 0
        quality.accessibilityLabel = NOL10n.text("live.quality")
        quality.backgroundColor = .systemGray5
        quality.selectedSegmentTintColor = .systemGray3
        quality.setTitleTextAttributes([.foregroundColor: UIColor.black], for: .normal)
        quality.setTitleTextAttributes([.foregroundColor: UIColor.black], for: .selected)
        for label in [status,overlay,metrics] {
            label.textColor = .white
            label.font = .preferredFont(forTextStyle: .caption1)
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 2
            label.textAlignment = .center
            label.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        }
        status.text = NOL10n.text("live.idle")
        status.accessibilityTraits.insert(.updatesFrequently)
        overlay.accessibilityLabel = NOL10n.text("live.overlay")
        let evidence = button("live.evidence", symbol: "doc.text") { [weak self] in self?.exportEvidence() }
        let top = UIStackView(arrangedSubviews: [close,info,rotate,evidence])
        top.axis = .horizontal; top.distribution = .fillEqually; top.spacing = 6
        let actions = UIStackView(arrangedSubviews: [play,photo,record])
        actions.axis = .horizontal; actions.distribution = .fillEqually; actions.spacing = 6
        let bottom = UIStackView(arrangedSubviews: [status,metrics,overlay,quality,actions])
        bottom.axis = .vertical; bottom.spacing = 6
        for stack in [top,bottom] {
            stack.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(stack)
        }
        chrome = [top,bottom]
        let safe = view.safeAreaLayoutGuide
        normalVideoConstraints = [
            video.topAnchor.constraint(equalTo: top.bottomAnchor),
            video.bottomAnchor.constraint(equalTo: bottom.topAnchor)
        ]
        fullVideoConstraints = [
            video.topAnchor.constraint(equalTo: view.topAnchor),
            video.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ]
        video.isUserInteractionEnabled = true
        video.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(toggleChrome)))
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4),
            top.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            top.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            bottom.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            bottom.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            bottom.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -8),
            video.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            video.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ] + normalVideoConstraints)
        NotificationCenter.default.addObserver(self, selector: #selector(suspendViewing),
            name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resumeViewing),
            name: UIApplication.didBecomeActiveNotification, object: nil)
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        visible = true
        if !hasAppeared { hasAppeared = true; start() }
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        visible = false
        stop()
        if landscape {
            landscape = false
            setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }
    @objc private func suspendViewing() {
        suspended = true
        recoveryTask?.cancel(); recoveryTask = nil
        stopMedia()
    }
    @objc private func resumeViewing() {
        suspended = false
        if wantsPlayback && visible {
            recoveryAttempts = 0
            scheduleRecovery()
        }
    }
    @objc private func toggleChrome() {
        guard landscape, !UIAccessibility.isVoiceOverRunning else { return }
        let hidden = chrome.first?.isHidden == true
        for stack in chrome { stack.isHidden = !hidden }
    }
    private func applyFullscreen() {
        NSLayoutConstraint.deactivate(normalVideoConstraints + fullVideoConstraints)
        NSLayoutConstraint.activate(landscape ? fullVideoConstraints : normalVideoConstraints)
        for stack in chrome { stack.isHidden = false }
    }
    private func toggleLandscape() {
        landscape.toggle()
        applyFullscreen()
        setNeedsUpdateOfSupportedInterfaceOrientations()
        setNeedsStatusBarAppearanceUpdate()
        view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: landscape ? .landscape : .portrait)) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.landscape = false
                self.applyFullscreen()
                self.setNeedsUpdateOfSupportedInterfaceOrientations()
                self.setNeedsStatusBarAppearanceUpdate()
                self.status.text = NOL10n.text("live.rotationUnavailable")
            }
        }
    }
    private func configure(_ b: UIButton, _ key: String, _ symbol: String, _ action: @escaping @MainActor () -> Void) {
        var c = UIButton.Configuration.filled()
        c.title = NOL10n.text(key)
        c.image = UIImage(systemName: symbol)
        c.imagePadding = 4
        c.baseBackgroundColor = .darkGray
        c.baseForegroundColor = .white
        b.configuration = c
        b.accessibilityLabel = NOL10n.text(key)
        b.titleLabel?.adjustsFontSizeToFitWidth = true
        b.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        b.addAction(UIAction { _ in action() }, for: .touchUpInside)
    }
    private func button(_ key: String, symbol: String, action: @escaping @MainActor () -> Void) -> UIButton {
        let b = UIButton(type: .system)
        configure(b,key,symbol,action)
        return b
    }
    private func togglePlayback() {
        if wantsPlayback || manager.isRunning { stop() } else { start() }
    }
    private func start() {
        guard !manager.isRunning, !finishing, !suspended, visible,
              device.snapshot.active, device.snapshot.lanReadActive,
              let identity = device.snapshot.details?.stableID,
              device.snapshot.connectionGeneration != nil else {
            status.text = NOL10n.text("live.lanRequired"); return
        }
        intendedDevice = identity
        wantsPlayback = true
        recoveryAttempts = 0
        startVerifiedSession()
    }
    private func startVerifiedSession() {
        guard wantsPlayback, visible, !suspended, !finishing, !manager.isRunning,
              device.snapshot.active, device.snapshot.lanReadActive,
              let identity = intendedDevice, device.snapshot.details?.stableID == identity,
              let current = device.snapshot.connectionGeneration else { return }
        generation = current
        let index = quality.selectedSegmentIndex
        let encoder: NOWebRTCSession.Encoder = index == 1 ? .software : index == 2 ? .v4l2 : .auto
        let profile: NOWebRTCSession.CaptureProfile = index == 2 ? .standard : .low
        quality.isEnabled = false
        manager.start(device: device, generation: current, encoder: encoder, profile: profile) { [weak self] state, diagnostic in
            self?.update(state, diagnostic)
        }
    }
    private func stop() {
        wantsPlayback = false
        intendedDevice = nil
        recoveryTask?.cancel(); recoveryTask = nil
        stopMedia()
    }
    private func stopMedia() {
        stopRecording()
        manager.stop()
        photo.isEnabled = false
        record.isEnabled = false
        status.text = NOL10n.text(suspended ? "live.suspended" : "live.stopping")
        if !manager.isRunning && !wantsPlayback {
            quality.isEnabled = !finishing
            play.configuration?.title = NOL10n.text("live.start")
            play.accessibilityLabel = NOL10n.text("live.start")
        }
    }
    private func scheduleRecovery() {
        guard wantsPlayback, visible, !suspended, recoveryTask == nil,
              recoveryAttempts < NOWebRTCRecoveryPolicy.maxAttempts,
              let identity = intendedDevice else { return }
        let delay = NOWebRTCRecoveryPolicy.delays[recoveryAttempts]
        recoveryAttempts += 1
        quality.isEnabled = false
        status.text = NOL10n.text("live.recovering")
        play.configuration?.title = NOL10n.text("live.stop")
        recoveryTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
                // Wait for the existing device coordinator to restore authenticated LAN.
                // A new generation is allowed only for the exact same stable device ID.
                let deadline = ContinuousClock.now + .seconds(25)
                while ContinuousClock.now < deadline {
                    try Task.checkCancellation()
                    guard let self, self.wantsPlayback, self.visible, !self.suspended else { return }
                    let snapshot = self.device.snapshot
                    if let actual = snapshot.details?.stableID, actual != identity {
                        self.stop()
                        self.status.text = NOL10n.text("live.deviceChanged")
                        return
                    }
                    if snapshot.active, snapshot.lanReadActive, snapshot.details?.stableID == identity,
                       let generation = snapshot.connectionGeneration, !self.manager.isRunning, !self.finishing {
                        do {
                            let cap = try await self.device.liveCapabilities(generation: generation)
                            try Task.checkCancellation()
                            if !cap.supported || cap.aquariumSource != true {
                                self.stop()
                                self.status.text = NOL10n.text("live.unsupported")
                                return
                            }
                            if cap.mediaBusy != true && cap.sharedStarting != true {
                                self.recoveryTask = nil
                                self.startVerifiedSession()
                                return
                            }
                        } catch {
                            try Task.checkCancellation()
                            guard NOWebRTCRecoveryPolicy.isTransient(error) else {
                                self.stop()
                                self.status.text = NOL10n.text("live.failed")
                                return
                            }
                        }
                    }
                    try await Task.sleep(for: .seconds(1))
                }
                guard let self else { return }
                self.recoveryTask = nil
                if self.recoveryAttempts < NOWebRTCRecoveryPolicy.maxAttempts {
                    self.scheduleRecovery()
                } else {
                    self.stop()
                    self.quality.isEnabled = true
                    self.play.configuration?.title = NOL10n.text("live.start")
                    self.status.text = NOL10n.text("live.recoveryExhausted")
                }
            } catch { return }
        }
    }
    private func update(_ state: NOWebRTCManager.State, _ diagnostic: String) {
        let session = manager.session
        let snapshot = device.snapshot
        if let actual = snapshot.details?.stableID, let expected = intendedDevice, actual != expected {
            stop()
            status.text = NOL10n.text("live.deviceChanged")
            return
        }
        if manager.isRunning && (snapshot.connectionGeneration != generation || !snapshot.lanReadActive || !snapshot.active) {
            stopMedia()
            scheduleRecovery()
            return
        }
        let playing = state == .playing && !session.frameIsStale
        switch state {
        case .playing: status.text = NOL10n.text("live.playing")
        case .connecting: status.text = NOL10n.text(session.decodedFrames > 0 ? "live.stalled" : "live.connecting")
        case .stopping: status.text = NOL10n.text("live.stopping")
        case .idle:
            status.text = NOL10n.text(suspended ? "live.suspended" : "live.idle")
            if wantsPlayback && !suspended { scheduleRecovery() }
        case .failed(let error):
            status.text = manager.lastFailureUnsupported ? NOL10n.text("live.unsupported") : NOL10n.text("live.failed") + ": " + error
            status.accessibilityHint = diagnostic
            if wantsPlayback && manager.lastFailureRecoverable && recoveryAttempts < NOWebRTCRecoveryPolicy.maxAttempts {
                scheduleRecovery()
            } else {
                wantsPlayback = false
                intendedDevice = nil
            }
        }
        if !manager.isRunning {
            quality.isEnabled = !finishing && !wantsPlayback
        }
        // Reset outage retry budget only after a sustained playback interval.
        if playing && recoveryAttempts > 0 && session.decodedFrames >= 300 {
            recoveryAttempts = 0
        }
        play.configuration?.title = NOL10n.text(wantsPlayback || manager.isRunning ? "live.stop" : "live.start")
        play.accessibilityLabel = NOL10n.text(wantsPlayback || manager.isRunning ? "live.stop" : "live.start")
        photo.isEnabled = playing && !exportingPhoto && session.latestPhotoFrame() != nil
        record.isEnabled = !finishing && (recordTask != nil || (playing && session.latestPhotoFrame() != nil))
        if !playing && recordTask != nil { stopRecording() }
        let size = session.videoSize
        let budget = session.mediaBudget
        let tier = budget?.tier ?? 0
        let fps = session.activeFPS.map { String($0) } ?? "—"
        metrics.text = "\(Int(size.width))×\(Int(size.height)) · \(fps) FPS · \(session.activeEncoder ?? "—")" +
            (session.isSharedPlayback ? " · " + NOL10n.text("live.shared") : "") +
            (tier > 0 ? " · " + NOL10n.text("live.protection") : "")
        if let d = snapshot.dashboard.status, d.available {
            let population = d.population.map { String($0) } ?? "—"
            let oxygen = d.oxygen.map { String(format: "%.1f", $0) } ?? "—"
            overlay.text = NOL10n.text("device.population") + ": " + population + " · " +
                NOL10n.text("device.oxygen") + ": " + oxygen + " · " +
                NOL10n.text("live.snapshot") + " " + NOL10n.text("device.freshness." + d.freshness().rawValue)
        } else { overlay.text = NOL10n.text("live.noSnapshot") }
        overlay.isHidden = !showEcology
    }
    private func exportEvidence() {
        guard let report = manager.evidenceReport(), presentedViewController == nil else { return }
        let sheet = UIActivityViewController(activityItems: [report], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.safeAreaInsets.top + 24, width: 1, height: 1)
        present(sheet, animated: true)
    }
    private func savePhoto() {
        guard !exportingPhoto, let frame = manager.session.latestPhotoFrame() else { return }
        exportingPhoto = true
        photo.isEnabled = false
        let image = frame.image()
        guard let cg = ci.createCGImage(image, from: image.extent),
              let data = UIImage(cgImage: cg).jpegData(compressionQuality: 0.92) else {
            exportingPhoto = false; status.text = NOL10n.text("live.exportFailed"); return
        }
        Task { @MainActor [weak self] in
            defer { self?.exportingPhoto = false }
            do {
                try await NOLiveRecorder.authorizePhotos()
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
                }
                self?.status.text = NOL10n.text("live.saved")
            } catch { self?.status.text = NOL10n.text("live.exportFailed") }
        }
    }
    private func toggleRecording() {
        if recordTask != nil { stopRecording(); return }
        guard !finishing, let frame = manager.session.latestPhotoFrame() else { return }
        do { try recorder.start(frame) }
        catch { status.text = NOL10n.text("live.exportFailed"); return }
        record.configuration?.title = NOL10n.text("live.endRecord")
        record.accessibilityLabel = NOL10n.text("live.endRecord")
        recordTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                guard let frame = self.manager.session.latestPhotoFrame() else { self.stopRecording(); return }
                if !self.recorder.append(frame) { self.stopRecording(); return }
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
        }
    }
    private func stopRecording() {
        guard recordTask != nil else { return }
        recordTask?.cancel()
        recordTask = nil
        finishing = true
        record.configuration?.title = NOL10n.text("live.record")
        record.accessibilityLabel = NOL10n.text("live.record")
        record.isEnabled = false
        let recorder = self.recorder
        Task { @MainActor [weak self, recorder] in
            defer { self?.finishing = false; self?.quality.isEnabled = self?.manager.isRunning == false }
            do { try await recorder.finishAndSave(); self?.status.text = NOL10n.text("live.saved") }
            catch { self?.status.text = NOL10n.text("live.exportFailed") }
        }
    }
}

/// Bounded, video-only local recording of native decoded frames. No microphone,
/// no app UI captured. Fixed dimensions per file, 120 seconds maximum.
@MainActor
private final class NOLiveRecorder {
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var url: URL?
    private var size = CGSize.zero
    private var started: TimeInterval = 0
    private var lastSequence = 0
    private var lastPTS: Int64 = -1
    private var count = 0
    private let ci = CIContext(options: [.cacheIntermediates: false])
    enum Failure: Error { case invalid, denied }
    static func authorizePhotos() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw Failure.denied }
    }
    func start(_ frame: NOWebRTCPhotoFrame) throws {
        guard writer == nil else { throw Failure.invalid }
        let extent = frame.image().extent
        let w = Int(extent.width) & ~1, h = Int(extent.height) & ~1
        guard w > 0, h > 0, w <= 1280, h <= 1280 else { throw Failure.invalid }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("neon-live-" + UUID().uuidString + ".mp4")
        let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 1_000_000]
        ])
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw Failure.invalid }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ])
        writer.add(input)
        guard writer.startWriting() else { try? FileManager.default.removeItem(at: file); throw Failure.invalid }
        writer.startSession(atSourceTime: .zero)
        self.writer = writer; self.input = input; self.adaptor = adaptor; url = file
        size = CGSize(width: w, height: h); started = frame.arrival
        lastSequence = 0; lastPTS = -1; count = 0
    }
    func append(_ frame: NOWebRTCPhotoFrame) -> Bool {
        guard let writer, let input, let adaptor, writer.status == .writing else { return false }
        if ProcessInfo.processInfo.systemUptime - started >= 120 { return false }
        guard frame.sequence > lastSequence, input.isReadyForMoreMediaData else { return true }
        let image = frame.image()
        guard abs(image.extent.width-size.width) <= 1, abs(image.extent.height-size.height) <= 1,
              let pool = adaptor.pixelBufferPool else { return false }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault,pool,&buffer) == kCVReturnSuccess,
              let buffer else { return true }
        let normalized = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        ci.render(normalized, to: buffer, bounds: CGRect(origin: .zero, size: size), colorSpace: CGColorSpaceCreateDeviceRGB())
        let pts = Int64(max(0,frame.arrival-started)*1000)
        guard pts > lastPTS else { return true }
        guard adaptor.append(buffer, withPresentationTime: CMTime(value: pts,timescale: 1000)) else { return false }
        lastSequence = frame.sequence; lastPTS = pts; count += 1
        return true
    }
    func finishAndSave() async throws {
        guard let writer, let file = url else { throw Failure.invalid }
        defer {
            self.writer = nil; input = nil; adaptor = nil; url = nil
            try? FileManager.default.removeItem(at: file)
        }
        guard count >= 2, writer.status == .writing else { writer.cancelWriting(); throw Failure.invalid }
        input?.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw Failure.invalid }
        try await Self.authorizePhotos()
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .video,fileURL: file,options: nil)
        }
    }
}
