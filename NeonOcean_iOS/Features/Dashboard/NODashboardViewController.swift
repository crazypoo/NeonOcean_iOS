import UIKit
import PToolsTheme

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
