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
            (.feeding, "ble.cap.feeding"), (.ota, "ble.cap.ota"), (.scene, "ble.cap.scene"), (.device, "ble.cap.device")
        ]
        return names.filter { capabilities.contains($0.0) }.map { NOL10n.text($0.1) }.joined(separator: " · ")
    }

    static func description(_ snapshot: NODeviceSnapshot) -> String {
        if let details = snapshot.details, snapshot.phase == .ready {
            return details.name + "\n" + capabilityNames(details.capabilities)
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
            actions.addArrangedSubview(NOComponents.button(NOL10n.text("ble.disconnect")) { [weak self] in self?.deviceSession.disconnect() })
            return
        }

        if snapshot.phase == .scanning || snapshot.phase == .connecting || snapshot.phase == .verifying {
            actions.addArrangedSubview(NOComponents.button(NOL10n.text("ble.cancel")) { [weak self] in self?.deviceSession.cancelDiscovery() })
        } else if snapshot.canStart {
            actions.addArrangedSubview(NOComponents.button(NOL10n.text("ble.scan"), symbol: "magnifyingglass") { [weak self] in self?.deviceSession.scan() })
            if let record = snapshot.remembered {
                actions.addArrangedSubview(NOComponents.label(NOL10n.text("ble.remembered") + ": " + record.name, secondary: true))
                actions.addArrangedSubview(NOComponents.button(NOL10n.text("ble.reconnect")) { [weak self] in self?.deviceSession.reconnect() })
                actions.addArrangedSubview(NOComponents.button(NOL10n.text("ble.forget")) { [weak self] in self?.deviceSession.forget() })
            }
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
                let button = NOComponents.button(title) { [weak self] in self?.deviceSession.connect(to: identifier) }
                button.isEnabled = snapshot.canStart
                results.addArrangedSubview(button)
            }
        }
    }
}
