import UIKit

/// Software OTA is a Pi-owned network download and managed release activation,
/// not an archive upload or an arbitrary URL installer.
@MainActor
final class NOSoftwareOTAViewController: NODeviceAwareViewController {
    private var built = false
    private var running = false
    private var visible = false
    private var attemptedGeneration: UUID?
    private var renderedGeneration: UUID?
    private let blockLabel = NOComponents.label("",secondary:true)
    private lazy var connectionHelp = NOComponents.button(NOL10n.text("ble.manage"),symbol:"antenna.radiowaves.left.and.right") { [weak self] in self?.openDeviceManager() }
    private let statusLabel = NOComponents.label("",secondary:true)
    private let message = NOComponents.label("",secondary:true)
    private let indicator = UIActivityIndicatorView(style:.medium)
    private lazy var refresh = NOComponents.button(NOL10n.text("software.refresh")) { [weak self] in self?.run(.refresh) }
    private lazy var check = NOComponents.button(NOL10n.text("software.check")) { [weak self] in self?.run(.check) }
    private lazy var install = NOComponents.button(NOL10n.text("software.install")) { [weak self] in
        guard let self,let status = self.deviceSession.snapshot.softwareStatus,status.canInstall else { return }
        NOOTAPresentation.confirm(self,key:"software.installConfirm",destructive:true) { [weak self] in self?.run(.install(status)) }
    }
    private lazy var recover = NOComponents.button(NOL10n.text("software.resume")) { [weak self] in self?.deviceSession.resumeSoftwareRecovery() }
    private lazy var stop = NOComponents.button(NOL10n.text("software.stop")) { [weak self] in
        guard let self else { return }
        NOOTAPresentation.confirm(self,key:"software.stopConfirm",destructive:true) { [weak self] in self?.deviceSession.stopSoftwareRecovery() }
    }
    private enum Action { case refresh, check, install(NOSoftwareV1.Status) }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("software.title")); heading(NOL10n.text("software.title"),detail:NOL10n.text("software.hint"))
        addDeviceStatus()
        add(NOComponents.card([statusLabel,blockLabel,message,indicator,refresh,check,install,recover,stop,connectionHelp]))
        add(NOComponents.label(NOL10n.text("software.noPercent"),secondary:true))
        built = true; renderDevice(deviceSession.snapshot)
    }
    override func viewWillAppear(_ animated: Bool) {
        visible = true
        super.viewWillAppear(animated)
        renderDevice(deviceSession.snapshot)
    }
    override func viewWillDisappear(_ animated: Bool) {
        visible = false
        super.viewWillDisappear(animated)
    }
    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        if renderedGeneration != snapshot.connectionGeneration {
            renderedGeneration = snapshot.connectionGeneration
            attemptedGeneration = nil
            if !running { message.text = "" }
        }
        let status = snapshot.softwareStatus,pending = snapshot.softwarePending
        var lines: [String] = []
        if let status {
            lines.append(NOL10n.text("software.phase." + String(status.phase.rawValue)))
            lines.append(NOL10n.text("software.current") + " \(status.current)")
            lines.append(NOL10n.text("software.candidate") + " " + (status.candidate == 0 ? "—" : String(status.candidate)))
            lines.append(NOL10n.text("software.highest") + " \(status.highest)")
            if status.error != .none { lines.append(NOL10n.text("software.error." + String(status.error.rawValue))) }
        } else if snapshot.softwareAuthorized { lines.append(NOL10n.text("software.refreshHint")) }
        else { lines.append(NOL10n.text("software.unavailable")) }
        if let pending {
            lines.append(NOL10n.text("software.target") + " \(pending.oldBuild) → \(pending.targetBuild)")
            if Date.now >= pending.deadline { lines.append(NOL10n.text("software.deadline")) }
        }
        let capabilities=snapshot.dashboard.info?.capabilities ?? []
        let launcherBlocked=capabilities.contains("launcher_config_guard_v1") && !capabilities.contains("launcher_config_ready_v1")
        if launcherBlocked { lines.append(NOL10n.text("software.launcherUpdateRequired")) }
        statusLabel.text = lines.joined(separator:"\n")
        if let key = snapshot.softwareMessage,!running { message.text = NOL10n.text(key) }
        let reason = snapshot.softwareQueryBlock
        blockLabel.text = reason.map { NOL10n.text($0.localizationKey) }
        blockLabel.isHidden = reason == nil
        connectionHelp.isHidden = snapshot.softwareAuthorizationBlock == nil && reason != .wrongDevice
        connectionHelp.isEnabled = !running
        let enabled = snapshot.canQuerySoftware && !running
        refresh.isEnabled = enabled
        check.isEnabled = enabled && !snapshot.lanOnly && !snapshot.softwareIntentFault && pending == nil && status?.phase.restarting != true
        install.isEnabled = enabled && !launcherBlocked && !snapshot.lanOnly && !snapshot.softwareIntentFault && pending == nil && status?.canInstall == true
        recover.isHidden = pending == nil; recover.isEnabled = pending != nil && !snapshot.lifeBusy
        stop.isHidden = pending == nil && !snapshot.softwareIntentFault
        stop.isEnabled = !snapshot.lifeBusy && (pending != nil || (snapshot.softwareIntentFault && snapshot.softwareAuthorized && status != nil && status?.phase.restarting == false && status?.phase != .checking))
        if running || snapshot.lifeBusy && pending != nil { indicator.startAnimating() } else { indicator.stopAnimating() }
        // One read-only probe per connection after the initial dashboard releases its lane.
        // Do not auto CHECK/download or interfere with a pending recovery monitor.
        if visible,enabled,pending == nil,status == nil,let generation = snapshot.connectionGeneration,
           attemptedGeneration != generation {
            attemptedGeneration = generation
            run(.refresh)
        }
    }
    private func run(_ action: Action) {
        guard !running,deviceSession.snapshot.canQuerySoftware else { return }
        attemptedGeneration = deviceSession.snapshot.connectionGeneration
        running = true; message.text = NOL10n.text("state.loading")
        let session = deviceSession
        let generation = session.snapshot.connectionGeneration
        renderDevice(session.snapshot)
        Task { [weak self] in
            do {
                switch action {
                case .refresh: try await session.softwareRefresh()
                case .check: try await session.softwareCheck()
                case .install(let status): try await session.softwareInstall(expected:status)
                }
                if session.snapshot.connectionGeneration == generation { self?.message.text = session.snapshot.softwareMessage.map(NOL10n.text) ?? "" }
            } catch {
                if session.snapshot.connectionGeneration == generation { self?.message.text = NOL10n.text(NOOTAPresentation.error(error)) }
            }
            guard let self else { return }; self.running = false; self.renderDevice(session.snapshot)
        }
    }
}
