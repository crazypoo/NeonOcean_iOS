import UIKit

/// Software OTA is a Pi-owned network download and managed release activation,
/// not an archive upload or an arbitrary URL installer.
@MainActor
final class NOSoftwareOTAViewController: NODeviceAwareViewController {
    private var built = false
    private var running = false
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
        setTitle(NOL10n.text("software.title")); heading(NOL10n.text("software.title"),detail:NOL10n.text("software.hint"))
        addDeviceStatus()
        add(NOComponents.card([statusLabel,message,indicator,refresh,check,install,recover,stop]))
        add(NOComponents.label(NOL10n.text("software.noPercent"),secondary:true))
        built = true; renderDevice(deviceSession.snapshot)
    }
    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        let status = snapshot.softwareStatus,pending = snapshot.softwarePending
        var lines: [String] = []
        if let status {
            lines.append(NOL10n.text("software.phase." + String(status.phase.rawValue)))
            lines.append(NOL10n.text("software.current") + " \(status.current)")
            lines.append(NOL10n.text("software.candidate") + " " + (status.candidate == 0 ? "—" : String(status.candidate)))
            lines.append(NOL10n.text("software.highest") + " \(status.highest)")
            if status.error != .none { lines.append(NOL10n.text("software.error." + String(status.error.rawValue))) }
        } else { lines.append(NOL10n.text(snapshot.softwareAuthorized ? "software.refreshHint" : "software.unavailable")) }
        if let pending {
            lines.append(NOL10n.text("software.target") + " \(pending.oldBuild) → \(pending.targetBuild)")
            if Date.now >= pending.deadline { lines.append(NOL10n.text("software.deadline")) }
        }
        statusLabel.text = lines.joined(separator:"\n")
        if let key = snapshot.softwareMessage,!running { message.text = NOL10n.text(key) }
        let enabled = snapshot.canQuerySoftware && !running
        refresh.isEnabled = enabled
        check.isEnabled = enabled && !snapshot.softwareIntentFault && pending == nil && status?.phase.restarting != true
        install.isEnabled = enabled && !snapshot.softwareIntentFault && pending == nil && status?.canInstall == true
        recover.isHidden = pending == nil; recover.isEnabled = pending != nil && !snapshot.lifeBusy
        stop.isHidden = pending == nil && !snapshot.softwareIntentFault
        stop.isEnabled = !snapshot.lifeBusy && (pending != nil || (snapshot.softwareIntentFault && snapshot.softwareAuthorized && status != nil && status?.phase.restarting == false && status?.phase != .checking))
        if running || snapshot.lifeBusy && pending != nil { indicator.startAnimating() } else { indicator.stopAnimating() }
    }
    private func run(_ action: Action) {
        guard !running,deviceSession.snapshot.canQuerySoftware else { return }
        running = true; message.text = NOL10n.text("state.loading")
        let session = deviceSession
        renderDevice(session.snapshot)
        Task { [weak self] in
            do {
                switch action {
                case .refresh: try await session.softwareRefresh()
                case .check: try await session.softwareCheck()
                case .install(let status): try await session.softwareInstall(expected:status)
                }
                self?.message.text = session.snapshot.softwareMessage.map(NOL10n.text) ?? ""
            } catch { self?.message.text = NOL10n.text(NOOTAPresentation.error(error)) }
            guard let self else { return }; self.running = false; self.renderDevice(session.snapshot)
        }
    }
}
