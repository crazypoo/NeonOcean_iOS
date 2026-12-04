import UIKit
import LocalAuthentication
import PToolsBluetooth
import PToolsTheme
import ptools

@MainActor
enum NODevicePresentation {
    static func status(_ snapshot: NODeviceSnapshot) -> String {
        NOL10n.text("ble.phase." + snapshot.phase.rawValue)
    }

    static func capabilityNames(_ capabilities: NOProtocolV1.Capabilities) -> String {
        let names: [(NOProtocolV1.Capabilities, String)] = [
            (.binding, "binding.capability"), (.feeding, "ble.cap.feeding"), (.ota, "ble.cap.ota"), (.scene, "ble.cap.scene"), (.device, "ble.cap.device"), (.software, "software.title"), (.graphics, "graphics.title"), (.ecology, "ecology.settings.title")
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
    private var observation: Task<Void, Never>?
    private lazy var connectionButton: UIButton = {
        let button = UIButton(type: .system)
        button.bounds = CGRect(x: 0, y: 0, width: 100, height: 44)
        button.accessibilityLabel = NOL10n.text("ble.manage")
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.8
        button.addAction(UIAction { [weak self] _ in self?.openDeviceManager() }, for: .touchUpInside)
        return button
    }()
    private var renderedConnectionPhase: NODevicePhase?
    private var renderedLAN = false
    private var renderedLANOnly = false

    init(deviceSession: NODeviceSession) {
        self.deviceSession = deviceSession
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    // Compatibility entry for existing feature pages; no content card is added.
    func addDeviceStatus() {
        updateConnectionNavigationItem(deviceSession.snapshot)
        installConnectionNavigationItem()
    }

    private func installConnectionNavigationItem() {
        // Use the per-page PTools item, not a global navigation item or the
        // hidden native bar; keep any other right-side actions already present.
        let manager = PTNavigationBarManager.shared
        let item = manager.item(for: self)
        guard !item.rightViews.contains(where: { $0 === connectionButton }) else { return }
        item.rightViews.append(connectionButton)
        manager.update(item: item, for: self)
    }

    private func updateConnectionNavigationItem(_ snapshot: NODeviceSnapshot) {
        let button = connectionButton
        button.accessibilityValue = NODevicePresentation.status(snapshot)
        guard renderedConnectionPhase != snapshot.phase || renderedLAN != snapshot.lanReadActive || renderedLANOnly != snapshot.lanOnly else { return }
        renderedConnectionPhase = snapshot.phase
        renderedLAN = snapshot.lanReadActive
        renderedLANOnly = snapshot.lanOnly
        let key: String
        let symbol: String
        let color: UIColor
        switch snapshot.phase {
        case .ready:
            key = snapshot.lanOnly ? "lan.nav.only" : (snapshot.lanReadActive ? "lan.nav.read" : "ble.nav.connected"); symbol = snapshot.lanReadActive ? "wifi" : "checkmark.circle.fill"; color = NOTheme.color(.success)
        case .scanning, .connecting, .pairing, .verifying, .stopping:
            key = "ble.nav.connecting"; symbol = "ellipsis.circle"; color = NOTheme.color(.warning)
        case .failed:
            key = "ble.nav.offline"; symbol = "exclamationmark.circle"; color = NOTheme.color(.danger)
        case .idle:
            key = "ble.nav.offline"; symbol = "antenna.radiowaves.left.and.right.slash"; color = NOTheme.color(.textSecondary)
        }
        var configuration = UIButton.Configuration.plain()
        configuration.title = NOL10n.text(key)
        configuration.image = UIImage(systemName: symbol)
        configuration.imagePadding = 4
        configuration.contentInsets = .init(top: 4, leading: 2, bottom: 4, trailing: 2)
        configuration.baseForegroundColor = color
        var title = AttributedString(NOL10n.text(key))
        title.font = .preferredFont(forTextStyle: .caption1)
        configuration.attributedTitle = title
        button.configuration = configuration
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.8
    }

    func openDeviceManager() {
        guard presentedViewController == nil, viewIfLoaded?.window != nil,
              navigationController?.transitionCoordinator == nil else { return }
        if let nav = navigationController,
           nav.viewControllers.first is NODeviceManagerViewController {
            // Graphics/Ecology pushed from the detail screen reuse that screen.
            nav.popToRootViewController(animated: true)
            return
        }
        let manager = NODeviceManagerViewController(deviceSession: deviceSession)
        let nav = NONavigationController(rootViewController: manager)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        installConnectionNavigationItem()
        updateConnectionNavigationItem(deviceSession.snapshot)
        observation?.cancel()
        let stream = deviceSession.snapshots()
        observation = Task { [weak self] in
            for await snapshot in stream {
                guard !Task.isCancelled, let self else { return }
                self.updateConnectionNavigationItem(snapshot)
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
        updateConnectionNavigationItem(snapshot)
    }
}

@MainActor
final class NODeviceManagerViewController: NOBaseViewController {
    private let deviceSession: NODeviceSession
    private let status = NOComponents.label("", style: .headline)
    private let radio = NOComponents.label("", secondary: true)
    private let descriptionLabel = NOComponents.label("", secondary: true)
    private let proximityLabel = NOComponents.label("", secondary: true)
    private let actions = UIStackView()
    private let results = UIStackView()
    private var rendered: NODeviceSnapshot?
    private var promptedSetup: UUID?
    private let enrollmentPanel=UIStackView()
    private var enrollmentTask:Task<Void,Never>?
    private var observation: Task<Void, Never>?

    init(deviceSession: NODeviceSession) {
        self.deviceSession = deviceSession
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }
//    deinit { observation?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("ble.manage"))
        heading(NOL10n.text("ble.manage"), detail: NOL10n.text("ble.pairHint"))
        add(NOComponents.card([status, radio, descriptionLabel, proximityLabel]))
        for stack in [enrollmentPanel, actions, results] { stack.axis = .vertical; stack.spacing = 8; add(stack) }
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
        enrollmentTask?.cancel()
        deviceSession.cancelDiscovery()
        observation?.cancel()
        observation = nil
    }

    private func openSetup() {
        guard deviceSession.snapshot.bootstrapSupported,navigationController?.topViewController === self else { return }
        navigationController?.pushViewController(NOOceanSetupViewController(deviceSession:deviceSession),animated:true)
    }
    private func clear(_ stack: UIStackView) {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }

    private func render(_ snapshot: NODeviceSnapshot) {
        renderEnrollment(snapshot)
        actions.isUserInteractionEnabled = !deviceSession.sharedEnrollmentRunning
        results.isUserInteractionEnabled = !deviceSession.sharedEnrollmentRunning
        proximityLabel.isHidden = !snapshot.lanReadActive
        if snapshot.lanOnly { proximityLabel.text = NOL10n.text("lan.only.hint") }
        else if snapshot.lanReadActive {
            let signal = snapshot.proximity.rssi.map { "\($0) dBm" } ?? "—"
            proximityLabel.text = "RSSI: " + signal + " · " + NOL10n.text(snapshot.feedingProximityAllowed ? "lan.near" : "feeding.nearRequired")
        }
        if let last = rendered,
           last.phase == snapshot.phase,last.radio == snapshot.radio,last.details == snapshot.details,last.lanReadActive == snapshot.lanReadActive,last.lanOnly == snapshot.lanOnly,last.bonjourDiscovered == snapshot.bonjourDiscovered,last.liveEvents == snapshot.liveEvents,
           last.remembered == snapshot.remembered,last.devices == snapshot.devices,last.errorKey == snapshot.errorKey,
           last.storageWarning == snapshot.storageWarning,last.active == snapshot.active,
           last.autoReconnect == snapshot.autoReconnect,last.reconnectAttempt == snapshot.reconnectAttempt,
           last.scanCompleted == snapshot.scanCompleted,last.bindingInfo == snapshot.bindingInfo,
           last.members == snapshot.members,last.family == snapshot.family,last.authorizationError == snapshot.authorizationError,
           last.authorizationBusy == snapshot.authorizationBusy,last.dashboard.loading == snapshot.dashboard.loading,
           last.feedingReserved == snapshot.feedingReserved,last.lifeBusy == snapshot.lifeBusy,
           last.softwarePending == snapshot.softwarePending,last.softwareIntentFault == snapshot.softwareIntentFault,last.dashboard.info == snapshot.dashboard.info,last.dashboard.status?.available == snapshot.dashboard.status?.available { return }
        rendered = snapshot
        status.text = NODevicePresentation.status(snapshot)
        status.textColor = NOTheme.color(snapshot.phase == .ready ? .success : .textPrimary)
        radio.text = NODevicePresentation.radio(snapshot.radio)
        descriptionLabel.text = NODevicePresentation.description(snapshot) + (snapshot.phase == .ready ? "\n" + NOL10n.text(snapshot.lanOnly ? "lan.only.hint" : (snapshot.lanReadActive ? "lan.detail.read" : "lan.detail.ble")) : "")
        clear(actions)
        clear(results)

        if snapshot.reconnectAttempt > 0 {
            let limit = snapshot.softwarePending == nil ? "/3" : ""
            actions.addArrangedSubview(NOComponents.label(NOL10n.text("binding.reconnectAttempt") + " \(snapshot.reconnectAttempt)" + limit, secondary: true))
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
            if snapshot.bootstrapSupported && snapshot.dashboard.status?.available != true {
                let setup=NOComponents.button(NOL10n.text("setup.title"),symbol:"globe") { [weak self] in self?.openSetup() }
                setup.isEnabled=snapshot.canQueryScene && snapshot.canQueryLife
                actions.addArrangedSubview(setup)
                if snapshot.dashboard.status?.available == false,snapshot.canQueryScene,snapshot.canQueryLife,let generation=snapshot.connectionGeneration,promptedSetup != generation,viewIfLoaded?.window != nil,navigationController?.topViewController === self,navigationController?.transitionCoordinator == nil,presentedViewController == nil {
                    promptedSetup=generation
                    openSetup()
                }
            }
            if snapshot.graphicsAuthorized {
                let graphicsButton = NOComponents.button(NOL10n.text("graphics.title"),symbol:"display") { [weak self] in
                    guard let self else { return }
                    self.navigationController?.pushViewController(NOGraphicsViewController(deviceSession:self.deviceSession),animated:true)
                }
                graphicsButton.isEnabled = snapshot.canQueryGraphics
                actions.addArrangedSubview(graphicsButton)
            }
            if snapshot.ecologyAuthorized {
                let ecologyButton = NOComponents.button(NOL10n.text("ecology.settings.title"),symbol:"leaf") { [weak self] in
                    guard let self else { return }
                    self.navigationController?.pushViewController(NOEcologySettingsViewController(deviceSession:self.deviceSession),animated:true)
                }
                ecologyButton.isEnabled = snapshot.canQueryEcology
                actions.addArrangedSubview(ecologyButton)
            }
            if snapshot.lanReadActive {
                actions.addArrangedSubview(NOComponents.label("Bonjour: " + NOL10n.text(snapshot.bonjourDiscovered ? "lan.discovery.yes" : "lan.discovery.no") + " · WSS: " + NOL10n.text(snapshot.liveEvents ? "lan.discovery.yes" : "lan.discovery.no"),secondary:true))
            }
            if snapshot.lanOnly {
                let reconnect = NOComponents.button(NOL10n.text("lan.reconnectBLE")) { [weak self] in self?.deviceSession.reconnect() }
                reconnect.isEnabled = !snapshot.lifeBusy && !snapshot.dashboard.loading
                actions.addArrangedSubview(reconnect)
            }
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
                let forget = NOComponents.button(NOL10n.text("ble.forget")) { [weak self] in self?.deviceSession.forget() }
                forget.isEnabled = snapshot.softwarePending == nil && !snapshot.softwareIntentFault
                actions.addArrangedSubview(forget)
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

    private func renderEnrollment(_ snapshot:NODeviceSnapshot) {
        clear(enrollmentPanel)
        let members=deviceSession.sharedEnrollmentMembers
        let busy=deviceSession.sharedEnrollmentRunning || enrollmentTask != nil
        let available=snapshot.details?.authorization?.role == .owner &&
            snapshot.dashboard.info?.capabilities.contains(NOSharedEnrollmentV1.batchCapability)==true
        guard available || !members.isEmpty || !deviceSession.sharedEnrollmentKnown.isEmpty || deviceSession.sharedEnrollmentMessage != nil else { return }
        var content:[UIView]=[
            NOComponents.label(NOL10n.text("shared.enrollment.batch.title"),style:.headline),
            NOComponents.label(NOL10n.text("shared.enrollment.batch.hint"),secondary:true),
            NOComponents.label("\(deviceSession.sharedEnrollmentApplied.count)/\(members.count) · \(NOL10n.text("shared.enrollment.batch.progress"))",secondary:true)]
        for member in members {
            let applied=deviceSession.sharedEnrollmentApplied.contains(member.info.owner)
            content.append(NOComponents.label(member.device.name+" · "+String(member.info.owner.suffix(8))+" · "+NOL10n.text(applied ? "shared.enrollment.batch.installed" : "shared.enrollment.batch.pending"),secondary:true))
            if let state=deviceSession.sharedEnrollmentCoordination[member.info.owner] {
                let allowed=["unconfigured","awaiting_membership","retired","recovery_sealed","transition_pending","paused","awaiting_cohort","awaiting_quorum","coordinating","unavailable"]
                let key=allowed.contains(state.state) ? state.state : "unavailable"
                content.append(NOComponents.label(NOL10n.text("shared.enrollment.state."+key)+" · \(state.online)",secondary:true))
            }
        }
        if let message=deviceSession.sharedEnrollmentMessage {
            content.append(NOComponents.label(NOL10n.text(message),secondary:true))
        }
        if available {
            let collect=NOComponents.button(NOL10n.text("shared.enrollment.batch.collect")) { [weak self] in
                guard let self,self.enrollmentTask==nil else { return }
                self.enrollmentTask=Task { @MainActor [weak self] in
                    guard let self else { return }
                    defer { self.enrollmentTask=nil;self.renderEnrollment(self.deviceSession.snapshot) }
                    do { try await self.deviceSession.collectSharedEnrollmentMember() }
                    catch { self.renderEnrollment(self.deviceSession.snapshot) }
                }
                self.renderEnrollment(self.deviceSession.snapshot)
            }
            collect.isEnabled = !busy && snapshot.canQueryScene && !snapshot.lanOnly
            content.append(collect)
        }
        func action(_ key:String,enabled:Bool,run:@escaping @MainActor () async -> Void)->UIView {
            let button=NOComponents.button(NOL10n.text(key)) { [weak self] in
                guard let self,self.enrollmentTask==nil else { return }
                self.enrollmentTask=Task { @MainActor [weak self] in
                    guard let self else { return }
                    defer { self.enrollmentTask=nil;self.renderEnrollment(self.deviceSession.snapshot) }
                    await run()
                }
                self.renderEnrollment(self.deviceSession.snapshot)
            }
            button.isEnabled=enabled
            return button
        }
        let eligible = !busy && snapshot.active && snapshot.softwarePending==nil && !snapshot.softwareIntentFault
        content.append(action("shared.enrollment.batch.setupKnown",enabled:eligible && (2...5).contains(deviceSession.sharedEnrollmentKnown.count)) { [weak self] in
            await self?.deviceSession.setupKnownSharedEnrollmentDevices()
        })
        content.append(action("shared.enrollment.batch.collectKnown",enabled:eligible && (2...5).contains(deviceSession.sharedEnrollmentKnown.count)) { [weak self] in
            if let self { _ = await self.deviceSession.collectKnownSharedEnrollmentDevices() }
        })
        content.append(action("shared.enrollment.batch.refresh",enabled:eligible && members.count>=2) { [weak self] in
            await self?.deviceSession.refreshSharedEnrollmentCoordination()
        })
        let recover=NOComponents.button(NOL10n.text("shared.enrollment.batch.recover")) { [weak self] in
            guard let self else { return }
            self.confirm(title:NOL10n.text("shared.enrollment.batch.recover"),message:NOL10n.text("shared.enrollment.batch.recoverHint")) { [weak self] in
                guard let self,self.enrollmentTask==nil else { return }
                self.enrollmentTask=Task { @MainActor [weak self] in
                    guard let self else { return }
                    defer { self.enrollmentTask=nil;self.renderEnrollment(self.deviceSession.snapshot) }
                    await self.deviceSession.recoverSharedEnrollmentConflict()
                }
                self.renderEnrollment(self.deviceSession.snapshot)
            }
        }
        recover.isEnabled=eligible && members.count>=2
        content.append(recover)
        let apply=NOComponents.button(NOL10n.text("shared.enrollment.batch.apply")) { [weak self] in
            guard let self,self.enrollmentTask==nil else { return }
            self.enrollmentTask=Task { @MainActor [weak self] in
                guard let self else { return }
                defer { self.enrollmentTask=nil;self.renderEnrollment(self.deviceSession.snapshot) }
                await self.deviceSession.runSharedEnrollmentBatch()
            }
            self.renderEnrollment(self.deviceSession.snapshot)
        }
        apply.isEnabled = !busy && members.count>=2 && snapshot.active && snapshot.softwarePending==nil && !snapshot.softwareIntentFault
        content.append(apply)
        let reset=NOComponents.button(NOL10n.text("shared.enrollment.batch.clear")) { [weak self] in self?.deviceSession.clearSharedEnrollmentDraft() }
        reset.isEnabled = !busy
        content.append(reset)
        if deviceSession.sharedEnrollmentRunning {
            content.append(NOComponents.button(NOL10n.text("ble.cancel")) { [weak self] in self?.enrollmentTask?.cancel() })
        }
        enrollmentPanel.addArrangedSubview(NOComponents.card(content))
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
        let enabled = !snapshot.lanOnly && snapshot.softwarePending == nil && !snapshot.softwareIntentFault && !snapshot.authorizationBusy && !snapshot.dashboard.loading && !snapshot.feedingReserved && !snapshot.lifeBusy && snapshot.active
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
                    if snapshot.family.count == 4 {
                        let allowed = snapshot.family[Int(slot.number)-1] == 2
                        let policy = NOComponents.button(NOL10n.text(allowed ? "family.disableFeed" : "family.enableFeed")) { [weak self] in
                            Task { @MainActor [weak self] in
                                let context = LAContext()
                                var error: NSError?
                                guard context.canEvaluatePolicy(.deviceOwnerAuthentication,error:&error),
                                      (try? await context.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:NOL10n.text("creator.parent"))) == true else { return }
                                guard let self,self.deviceSession.snapshot.connectionGeneration == snapshot.connectionGeneration else { return }
                                self.deviceSession.setFamilyFeeding(slot:slot.number,allowed:!allowed)
                            }
                        }
                        policy.isEnabled = enabled
                        actions.addArrangedSubview(policy)
                    }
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
            if snapshot.details?.familySupported == true {
                actions.addArrangedSubview(NOComponents.label(NOL10n.text(snapshot.familyFeedingAllowed ? "family.feedAllowed" : "family.feedBlocked"),secondary:true))
            }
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
