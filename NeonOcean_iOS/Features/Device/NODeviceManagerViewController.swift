import UIKit
import PToolsBluetooth
import PToolsTheme

@MainActor
enum NODevicePresentation {
    static func status(_ snapshot: NODeviceSnapshot) -> String {
        NOL10n.text("ble.phase." + snapshot.phase.rawValue)
    }

    static func capabilityNames(_ capabilities: NOProtocolV1.Capabilities) -> String {
        let names: [(NOProtocolV1.Capabilities, String)] = [
            (.binding, "binding.capability"), (.software, "software.title"), (.graphics, "graphics.title"), (.ecology, "ecology.settings.title"), (.feeding, "ble.cap.feeding"), (.ota, "ble.cap.ota"), (.scene, "ble.cap.scene"), (.device, "ble.cap.device")
        ]
        return names.filter { capabilities.contains($0.0) }.map { NOL10n.text($0.1) }.joined(separator: " · ")
    }

    static func description(_ snapshot: NODeviceSnapshot) -> String {
        if let details = snapshot.details, snapshot.phase == .ready {
            let role = details.authorization.map { "\n" + NOL10n.text("binding.role." + ($0.role == .owner ? "owner" : "member")) } ?? ""
            return details.name + "\n" + capabilityNames(details.capabilities) + role
        }
        if let error = snapshot.errorKey { return NOL10n.text(error) }
        return NOL10n.text("ble.connectHint")
    }

    static func radio(_ state: PTBluetoothSystemState?) -> String {
        let key = state.map { "ble.radio." + $0.rawValue } ?? "ble.radio.notStarted"
        return NOL10n.text(key)
    }
}

/// All root screens read the same scene-owned snapshot. No new central per page.
@MainActor
class NODeviceAwareViewController: NOBaseViewController {
    let deviceSession: NODeviceSession
    private let connectionTitle = NOComponents.label("", style: .headline)
    private let connectionDetail = NOComponents.label("", secondary: true)
    private var observation: Task<Void, Never>?

    init(deviceSession: NODeviceSession) {
        self.deviceSession = deviceSession
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    deinit { observation?.cancel() }

    func addDeviceStatus() {
        add(NOComponents.card([
            connectionTitle, connectionDetail,
            NOComponents.button(NOL10n.text("ble.manage"), symbol: "antenna.radiowaves.left.and.right") { [weak self] in
                self?.openDeviceManager()
            }
        ]))
        renderDevice(deviceSession.snapshot)
    }

    func openDeviceManager() {
        guard presentedViewController == nil else { return }
        let manager = NODeviceManagerViewController(deviceSession: deviceSession)
        let nav = NONavigationController(rootViewController: manager)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        observation?.cancel()
        let stream = deviceSession.snapshots()
        observation = Task { [weak self] in
            for await snapshot in stream {
                guard !Task.isCancelled, let self else { return }
                self.renderDevice(snapshot)
            }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        observation?.cancel()
        observation = nil
    }

    func renderDevice(_ snapshot: NODeviceSnapshot) {
        connectionTitle.text = NODevicePresentation.status(snapshot)
        connectionTitle.textColor = NOTheme.color(snapshot.phase == .ready ? .success : .textPrimary)
        connectionDetail.text = NODevicePresentation.description(snapshot)
    }
}

@MainActor
final class NODeviceManagerViewController: NOBaseViewController {
    private let deviceSession: NODeviceSession
    private let status = NOComponents.label("", style: .headline)
    private let radio = NOComponents.label("", secondary: true)
    private let descriptionLabel = NOComponents.label("", secondary: true)
    private let actions = UIStackView()
    private let results = UIStackView()
    private var graphicsReadGeneration: UUID?
    private var observation: Task<Void, Never>?

    init(deviceSession: NODeviceSession) {
        self.deviceSession = deviceSession
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }
    deinit { observation?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad()
        setTitle(NOL10n.text("ble.manage"))
        heading(NOL10n.text("ble.manage"), detail: NOL10n.text("ble.pairHint"))
        add(NOComponents.card([status, radio, descriptionLabel]))
        for stack in [actions, results] { stack.axis = .vertical; stack.spacing = 8; add(stack) }
        add(NOComponents.button(NOL10n.text("common.close")) { [weak self] in
            self?.deviceSession.cancelDiscovery()
            self?.dismiss(animated: true)
        })
        render(deviceSession.snapshot)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        observation?.cancel()
        let stream = deviceSession.snapshots()
        observation = Task { [weak self] in
            for await snapshot in stream {
                guard !Task.isCancelled, let self else { return }
                self.render(snapshot)
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        deviceSession.cancelDiscovery()
        observation?.cancel()
        observation = nil
    }

    private func clear(_ stack: UIStackView) {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }

    private func render(_ snapshot: NODeviceSnapshot) {
        status.text = NODevicePresentation.status(snapshot)
        status.textColor = NOTheme.color(snapshot.phase == .ready ? .success : .textPrimary)
        radio.text = NODevicePresentation.radio(snapshot.radio)
        descriptionLabel.text = NODevicePresentation.description(snapshot)
        clear(actions)
        clear(results)

        if let expected = snapshot.softwareExpectedBuild {
            actions.addArrangedSubview(NOComponents.label(NOL10n.text("software.waiting") + " \(expected)", secondary: true))
        }
        if snapshot.reconnectAttempt > 0 {
            actions.addArrangedSubview(NOComponents.label(NOL10n.text("binding.reconnectAttempt") + " \(snapshot.reconnectAttempt)/\(snapshot.softwareExpectedBuild == nil ? 3 : 8)", secondary: true))
        }
        if snapshot.remembered?.stableID != nil, snapshot.phase == .ready || snapshot.canStart {
            actions.addArrangedSubview(NOComponents.button(NOL10n.text(snapshot.autoReconnect ? "binding.autoOn" : "binding.autoOff")) { [weak self] in
                self?.deviceSession.setAutoReconnect(!snapshot.autoReconnect)
            })
        }
        if snapshot.storageWarning {
            actions.addArrangedSubview(NOComponents.label(NOL10n.text("ble.error.storage"), secondary: true))
        }
        if snapshot.radio == .unauthorized {
            actions.addArrangedSubview(NOComponents.button(NOL10n.text("ble.openSettings")) {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            })
        }

        if let details = snapshot.details, snapshot.phase == .ready {
            let info = [
                NOL10n.text("ble.protocol") + " 1",
                NOL10n.text("ble.capabilities") + ": " + NODevicePresentation.capabilityNames(details.capabilities),
                NOL10n.text("ble.writeLimit") + ": \(details.responseLength) B",
                NOL10n.text("ble.streamLimit") + ": \(details.streamLength) B",
                NOL10n.text("ble.characteristics") + ": \(details.characteristicCount)"
            ].joined(separator: "\n")
            actions.addArrangedSubview(NOComponents.card([NOComponents.label(info, secondary: true)]))
            actions.addArrangedSubview(NOComponents.label(NOL10n.text(details.transport == .readStatus ? "binding.transport.read" : "binding.transport.notify"), secondary: true))
            if let auth = details.authorization { renderAuthorization(auth, snapshot: snapshot) }
            if details.capabilities.contains(.graphics), details.authorization?.role == .owner {
                renderGraphics(snapshot)
                if snapshot.canManageGraphics, snapshot.graphicsStatus == nil,
                   let generation = snapshot.connectionGeneration, graphicsReadGeneration != generation {
                    graphicsReadGeneration = generation
                    deviceSession.refreshGraphics()
                }
            }
            if details.capabilities.contains(.ecology), details.authorization?.role == .owner { renderEcologySettings(snapshot) }
            if details.capabilities.contains(.software), details.authorization?.role == .owner { renderSoftware(snapshot) }
            actions.addArrangedSubview(NOComponents.button(NOL10n.text("ble.disconnect")) { [weak self] in self?.deviceSession.disconnect() })
            return
        }

        if snapshot.phase == .scanning || snapshot.phase == .connecting || snapshot.phase == .pairing || snapshot.phase == .verifying {
            actions.addArrangedSubview(NOComponents.button(NOL10n.text("ble.cancel")) { [weak self] in self?.deviceSession.cancelDiscovery() })
        } else if snapshot.canStart {
            actions.addArrangedSubview(NOComponents.button(NOL10n.text("ble.scan"), symbol: "magnifyingglass") { [weak self] in self?.deviceSession.scan() })
            if let record = snapshot.remembered {
                actions.addArrangedSubview(NOComponents.label(NOL10n.text("ble.remembered") + ": " + record.name, secondary: true))
                actions.addArrangedSubview(NOComponents.button(NOL10n.text("ble.reconnect")) { [weak self] in self?.deviceSession.reconnect() })
                actions.addArrangedSubview(NOComponents.button(NOL10n.text("ble.forget")) { [weak self] in self?.deviceSession.forget() })
            }
        }
        if let binding = snapshot.bindingInfo, snapshot.phase != .ready {
            actions.addArrangedSubview(NOComponents.label(binding.deviceID.uuidString, secondary: true))
            actions.addArrangedSubview(NOComponents.label(NOL10n.text(binding.windowOpen ? "binding.window.open" : "binding.window.closed"), secondary: true))
        }
        if snapshot.scanCompleted && snapshot.devices.isEmpty {
            results.addArrangedSubview(NOComponents.label(NOL10n.text("ble.noDevices"), secondary: true))
        }
        if !snapshot.devices.isEmpty {
            results.addArrangedSubview(NOComponents.label(NOL10n.text("ble.results"), style: .headline))
            if snapshot.phase == .scanning {
                results.addArrangedSubview(NOComponents.label(NOL10n.text("ble.waitScan"), secondary: true))
            }
            for device in snapshot.devices {
                let identifier = device.identifier
                let name = device.name.flatMap { $0.isEmpty ? nil : $0 } ?? NOL10n.text("ble.unnamed")
                let title = "\(name) · \(identifier.suffix(8)) · \(device.rssi) dBm"
                let button = NOComponents.button(title) { [weak self] in
                    self?.confirm(title: NOL10n.text("binding.connectTitle"), message: NOL10n.text("binding.connectMessage")) { [weak self] in
                        self?.deviceSession.connect(to: identifier)
                    }
                }
                button.isEnabled = snapshot.canStart
                results.addArrangedSubview(button)
            }
        }
    }

    private func renderGraphics(_ snapshot: NODeviceSnapshot) {
        var content: [UIView] = [NOComponents.label(NOL10n.text("graphics.title"), style: .headline)]
        let enabled = snapshot.canManageGraphics
        let refresh = NOComponents.button(NOL10n.text("graphics.refresh")) { [weak self] in self?.deviceSession.refreshGraphics() }
        refresh.isEnabled = enabled
        content.append(refresh)
        if let value = snapshot.graphicsStatus {
            let settings = value.requested
            let qualityNames = (0..<4).map { NOL10n.text("graphics.quality.\($0)") }
            content.append(NOComponents.label(NOL10n.text("graphics.quality")))
            let quality = UISegmentedControl(items: qualityNames)
            quality.selectedSegmentIndex = Int(settings.quality)
            content.append(quality)
            content.append(NOComponents.label(NOL10n.text("graphics.resolution")))
            let resolution = UISegmentedControl(items: NOGraphicsV1.resolutions)
            resolution.selectedSegmentIndex = Int(settings.resolution)
            content.append(resolution)
            let atlas = UISwitch()
            atlas.isOn = settings.atlas
            let dynamic = UISwitch()
            dynamic.isOn = settings.dynamic
            for (label, toggle) in [("graphics.atlas",atlas),("graphics.dynamic",dynamic)] {
                let row = UIStackView(arrangedSubviews: [NOComponents.label(NOL10n.text(label)),toggle])
                row.axis = .horizontal
                row.alignment = .center
                content.append(row)
            }
            let apply = NOComponents.button(NOL10n.text("graphics.apply")) { [weak self, weak quality, weak resolution, weak atlas, weak dynamic] in
                guard let quality, let resolution, let atlas, let dynamic,
                      (0..<4).contains(quality.selectedSegmentIndex), (0..<4).contains(resolution.selectedSegmentIndex) else { return }
                var draft = settings
                draft.quality = UInt8(quality.selectedSegmentIndex)
                draft.resolution = UInt8(resolution.selectedSegmentIndex)
                draft.atlas = atlas.isOn
                draft.dynamic = dynamic.isOn
                self?.deviceSession.updateGraphics(draft)
            }
            for control in [quality,resolution,atlas,dynamic,apply] as [UIControl] { control.isEnabled = enabled }
            content.append(apply)
            let actualQuality = value.actualQuality.map { qualityNames[Int($0)] } ?? "—"
            let actualResolution = value.actualScaleEighths.map { "\(Int($0)*160) × \(Int($0)*90)" } ?? "—"
            let temperature = value.temperature.map { String(format:"%.1f°C",$0) } ?? "—"
            content.append(NOComponents.label(NOL10n.text("graphics.actual") + ": " + actualQuality + " · " + actualResolution + " · " + String(format:"%.1f FPS",value.fps) + " · " + temperature, secondary: true))
            let atlasActual = NOL10n.text(value.actualAtlas ? "graphics.on" : "graphics.off")
            let dynamicActual = NOL10n.text(value.actualDynamic ? "graphics.on" : "graphics.off")
            content.append(NOComponents.label(NOL10n.text("graphics.atlas") + ": " + atlasActual + " · " + NOL10n.text("graphics.dynamic") + ": " + dynamicActual, secondary: true))
            content.append(NOComponents.label(NOL10n.text(value.applied ? "graphics.applied" : "graphics.pending"), secondary: true))
            if value.thermal > 0 { content.append(NOComponents.label(NOL10n.text("graphics.thermal"), secondary: true)) }
        }
        if let error = snapshot.graphicsError { content.append(NOComponents.label(NOL10n.text(error), secondary: true)) }
        actions.addArrangedSubview(NOComponents.card(content))
    }

    private func renderEcologySettings(_ snapshot: NODeviceSnapshot) {
        var content: [UIView] = [NOComponents.label(NOL10n.text("ecology.settings.title"), style: .headline)]
        let enabled = snapshot.canManageEcology
        let refresh = NOComponents.button(NOL10n.text("ecology.settings.refresh")) { [weak self] in self?.deviceSession.refreshEcology() }
        refresh.isEnabled = enabled
        content.append(refresh)
        if let value = snapshot.ecologyStatus {
            let settings = value.requested
            let activity = UISegmentedControl(items: (0..<3).map { NOL10n.text("ecology.settings.activity.\($0)") })
            let breeding = UISegmentedControl(items: (0..<3).map { NOL10n.text("ecology.settings.breeding.\($0)") })
            let competition = UISegmentedControl(items: (0..<3).map { NOL10n.text("ecology.settings.competition.\($0)") })
            activity.selectedSegmentIndex = Int(settings.activity)
            breeding.selectedSegmentIndex = Int(settings.breeding)
            competition.selectedSegmentIndex = Int(settings.competition)
            for (key, control) in [("activity",activity),("breeding",breeding),("competition",competition)] {
                content.append(NOComponents.label(NOL10n.text("ecology.settings." + key)))
                control.isEnabled = enabled
                content.append(control)
            }
            let apply = NOComponents.button(NOL10n.text("graphics.apply")) { [weak self, weak activity, weak breeding, weak competition] in
                guard let activity, let breeding, let competition,
                      (0..<3).contains(activity.selectedSegmentIndex), (0..<3).contains(breeding.selectedSegmentIndex),
                      (0..<3).contains(competition.selectedSegmentIndex) else { return }
                var draft = settings
                draft.activity = UInt8(activity.selectedSegmentIndex)
                draft.breeding = UInt8(breeding.selectedSegmentIndex)
                draft.competition = UInt8(competition.selectedSegmentIndex)
                self?.deviceSession.updateEcology(draft)
            }
            apply.isEnabled = enabled
            content.append(apply)
            if let mode = value.mode {
                content.append(NOComponents.label(NOL10n.text("ecology.settings.mode.\(mode)") + " · " + NOL10n.text("ecology.settings.breeding") + ": " + NOL10n.text(value.breedingEnabled ? "graphics.on" : "graphics.off") + " · " + NOL10n.text("ecology.settings.competition") + ": " + NOL10n.text(value.territoryEnabled ? "graphics.on" : "graphics.off"), secondary: true))
                let stats = [("pairs",value.pairs),("broods",value.broods),("births",value.births),("clashes",value.clashes)].map { NOL10n.text("ecology.settings." + $0.0) + ": \($0.1)" }.joined(separator: " · ")
                content.append(NOComponents.label(stats, secondary: true))
            }
            content.append(NOComponents.label(NOL10n.text(value.applied ? "graphics.applied" : "graphics.pending"), secondary: true))
            content.append(NOComponents.label(NOL10n.text("ecology.settings.note"), secondary: true))
        }
        if snapshot.ecologyError != nil { content.append(NOComponents.label(NOL10n.text("ecology.settings.error"), secondary: true)) }
        actions.addArrangedSubview(NOComponents.card(content))
    }

    private func renderSoftware(_ snapshot: NODeviceSnapshot) {
        var content: [UIView] = [NOComponents.label(NOL10n.text("software.title"), style: .headline)]
        if let value = snapshot.softwareStatus {
            content.append(NOComponents.label(NOL10n.text("software.phase.\(value.phase.rawValue)")))
            content.append(NOComponents.label(NOL10n.text("software.current") + ": \(value.currentBuild)", secondary: true))
            if value.candidateBuild > 0 {
                content.append(NOComponents.label(NOL10n.text("software.candidate") + ": \(value.candidateBuild)", secondary: true))
            }
            if value.error > 0 {
                content.append(NOComponents.label(NOL10n.text("software.errorCode") + ": \(value.error)", secondary: true))
            }
        }
        if let error = snapshot.softwareError { content.append(NOComponents.label(NOL10n.text(error), secondary: true)) }
        content.append(NOComponents.label(NOL10n.text("software.note"), secondary: true))
        let refresh = NOComponents.button(NOL10n.text("software.refresh")) { [weak self] in self?.deviceSession.refreshSoftware() }
        refresh.isEnabled = snapshot.canManageSoftware
        content.append(refresh)
        let check = NOComponents.button(NOL10n.text("software.check"), symbol: "arrow.clockwise") { [weak self] in self?.deviceSession.checkSoftware() }
        check.isEnabled = snapshot.canManageSoftware && snapshot.softwareExpectedBuild == nil && snapshot.softwareStatus?.phase.busy != true
        content.append(check)
        if snapshot.softwareStatus?.phase == .available {
            let install = NOComponents.button(NOL10n.text("software.install"), symbol: "arrow.down.circle") { [weak self] in
                self?.confirm(title: NOL10n.text("software.install"), message: NOL10n.text("software.confirm")) { [weak self] in
                    self?.deviceSession.installSoftware()
                }
            }
            install.isEnabled = snapshot.canManageSoftware && snapshot.softwareExpectedBuild == nil
            content.append(install)
        }
        actions.addArrangedSubview(NOComponents.card(content))
    }

    private func renderAuthorization(_ auth: NOBindingV1.Authorization, snapshot: NODeviceSnapshot) {
        let role = NOL10n.text(auth.role == .owner ? "binding.role.owner" : "binding.role.member")
        let window = NOL10n.text(auth.windowOpen ? "binding.window.open" : "binding.window.closed")
        let stable = snapshot.details?.stableID?.uuidString ?? "—"
        actions.addArrangedSubview(NOComponents.card([
            NOComponents.label(NOL10n.text("binding.authorization"), style: .headline),
            NOComponents.label(role + " · " + NOL10n.text("binding.slot") + " \(auth.slot)", secondary: true),
            NOComponents.label(NOL10n.text("binding.deviceID") + ": " + stable, secondary: true),
            NOComponents.label(NOL10n.text("binding.phoneCount") + " \(auth.phoneCount)/4", secondary: true),
            NOComponents.label(window + "\n" + NOL10n.text("binding.window.note"), secondary: true)
        ]))
        if let error = snapshot.authorizationError { actions.addArrangedSubview(NOComponents.label(NOL10n.text(error), secondary: true)) }
        let enabled = !snapshot.authorizationBusy && !snapshot.dashboard.loading && !snapshot.feedingReserved && !snapshot.lifeBusy && snapshot.softwareExpectedBuild == nil && snapshot.active
        let refresh = NOComponents.button(NOL10n.text("binding.refresh")) { [weak self] in self?.deviceSession.refreshAuthorization() }
        refresh.isEnabled = enabled
        actions.addArrangedSubview(refresh)
        if auth.role == .owner {
            let open = NOComponents.button(NOL10n.text("binding.open")) { [weak self] in self?.deviceSession.openBindingWindow() }
            open.isEnabled = enabled && auth.phoneCount < 4
            actions.addArrangedSubview(open)
            actions.addArrangedSubview(NOComponents.label(NOL10n.text("binding.ownerReset"), secondary: true))
            if snapshot.members.isEmpty {
                actions.addArrangedSubview(NOComponents.label(NOL10n.text("binding.membersHint"), secondary: true))
            }
            for slot in snapshot.members {
                let title = NOL10n.text("binding.slot") + " \(slot.number) · " + NOL10n.text("binding.role." + (slot.role == .owner ? "owner" : slot.role == .member ? "member" : "none"))
                actions.addArrangedSubview(NOComponents.label(title))
                if slot.role == .member {
                    let button = NOComponents.button(NOL10n.text("binding.remove") + " \(slot.number)") { [weak self] in
                        self?.confirm(title: NOL10n.text("binding.remove"), message: NOL10n.text("binding.removeMessage") + " \(slot.number)", destructive: true) { [weak self] in
                            self?.deviceSession.removeAuthorization(slot: slot.number)
                        }
                    }
                    button.isEnabled = enabled
                    actions.addArrangedSubview(button)
                }
            }
        } else {
            let leave = NOComponents.button(NOL10n.text("binding.leave")) { [weak self] in
                self?.confirm(title: NOL10n.text("binding.leave"), message: NOL10n.text("binding.leaveMessage"), destructive: true) { [weak self] in
                    self?.deviceSession.removeAuthorization(slot: auth.slot)
                }
            }
            leave.isEnabled = enabled
            actions.addArrangedSubview(leave)
        }
    }

    private func confirm(title: String, message: String, destructive: Bool = false, action: @escaping @MainActor () -> Void) {
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NOL10n.text("ble.cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: NOL10n.text("binding.confirm"), style: destructive ? .destructive : .default) { _ in action() })
        present(alert, animated: true)
    }

}
