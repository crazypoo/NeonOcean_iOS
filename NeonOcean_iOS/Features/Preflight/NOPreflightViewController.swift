import UIKit
import PToolsTheme
import ptools
import PToolsBluetooth
import PooToolsMotion
import PooToolsHud

/// Temporary real-hardware readiness screen, replaced by the Phase 01 app shell.
@MainActor
final class NOPreflightViewController: PTBaseViewController {
    private let hardware = NOHardwareSession()
    private let statusLabel = UILabel()
    private let bleLabel = UILabel()
    private let motionLabel = UILabel()
    private let testButton = PTBaseButton(type: .custom)
    private let scanButton = PTBaseButton(type: .custom)
    private let motionButton = PTBaseButton(type: .custom)
    private var loadingHUD: PTProgressHUD?
    private var loadingGeneration: UUID?
    private var scanTask: Task<Void, Never>?
    private var motionTask: Task<Void, Never>?
    private var scanGeneration: UUID?
    private var motionGeneration: UUID?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = NOTheme.color(.backgroundPrimary)
        pt_Title = NOL10n.text("settings.diagnostics")
        let title = UILabel()
        title.text = "NeonOcean"
        title.font = .preferredFont(forTextStyle: .largeTitle)
        title.adjustsFontForContentSizeCategory = true
        title.textAlignment = .center
        for label in [statusLabel, bleLabel, motionLabel] {
            label.font = .preferredFont(forTextStyle: .body)
            label.adjustsFontForContentSizeCategory = true
            label.textAlignment = .center
            label.numberOfLines = 0
        }
        statusLabel.text = "PTools SwiftPM · Ready"
        bleLabel.text = "Bluetooth: not started"
        motionLabel.text = "Motion: not started"
        configure(testButton, title: "Test PTools loading", action: #selector(runLoading))
        configure(scanButton, title: "Scan real aquarium (8s)", action: #selector(runScan))
        configure(motionButton, title: "Start phone motion", action: #selector(toggleMotion))
        let close = NOComponents.button(NOL10n.text("common.close")) { [weak self] in
            self?.stopHardware()
            self?.dismiss(animated: true)
        }
        let stack = UIStackView(arrangedSubviews: [title, statusLabel, testButton, bleLabel, scanButton, motionLabel, motionButton, close])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 32),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -32),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -24),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -48)
        ])
    }

    private func configure(_ button: PTBaseButton, title: String, action: Selector) {
        var configuration = UIButton.Configuration.filled()
        configuration.title = title
        button.configuration = configuration
        button.addTarget(self, action: action, for: .touchUpInside)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
    }

    @objc private func runLoading() {
        guard loadingHUD == nil else { return }
        let generation = UUID()
        loadingGeneration = generation
        loadingHUD = NOComponents.showLoading(in: view, title: NOL10n.text("state.loading"))
        statusLabel.text = "Testing PTools loading…"
        testButton.performAsync({
            try await Task.sleep(for: .milliseconds(800))
        }, completion: { [weak self] success in
            guard self?.loadingGeneration == generation else { return }
            self?.loadingGeneration = nil
            self?.loadingHUD?.hide(animated: false)
            self?.loadingHUD = nil
            self?.statusLabel.text = success ? "PTools loading test completed" : "PTools loading test cancelled or failed"
        })
    }

    @objc private func runScan() {
        guard scanTask == nil else { return }
        let generation = UUID()
        scanGeneration = generation
        bleLabel.text = "Scanning for real NeonOcean BLE devices…"
        scanButton.isEnabled = false
        let hardware = hardware
        scanTask = Task { [weak self] in
            var devices: [String: String] = [:]
            do {
                let results = await hardware.scan()
                for try await device in results {
                    guard !Task.isCancelled, self?.scanGeneration == generation else { return }
                    devices[device.identifier] = device.name ?? device.identifier
                    self?.bleLabel.text = devices.values.sorted().joined(separator: "\n")
                }
                guard !Task.isCancelled, self?.scanGeneration == generation else { return }
                self?.bleLabel.text = devices.isEmpty ? "No aquarium found. Check Pi BLE advertisement." : devices.values.sorted().joined(separator: "\n")
            } catch {
                guard !Task.isCancelled, self?.scanGeneration == generation else { return }
                self?.bleLabel.text = "Bluetooth: " + error.localizedDescription
            }
            guard self?.scanGeneration == generation else { return }
            self?.scanTask = nil
            self?.scanGeneration = nil
            self?.scanButton.isEnabled = true
        }
    }

    @objc private func toggleMotion() {
        if motionTask != nil { stopMotion(); return }
        do {
            let samples = try hardware.startMotion()
            let generation = UUID()
            motionGeneration = generation
            motionButton.configuration?.title = "Stop phone motion"
            motionLabel.text = "Waiting for device motion…"
            motionTask = Task { [weak self] in
                var lastDisplayTime = -Double.infinity
                do {
                    for try await sample in samples {
                        guard !Task.isCancelled, self?.motionGeneration == generation else { return }
                        guard sample.timestamp - lastDisplayTime >= 0.1 else { continue }
                        lastDisplayTime = sample.timestamp
                        let g = sample.gravity
                        self?.motionLabel.text = String(format: "Gravity: %.2f, %.2f, %.2f g", g.x, g.y, g.z)
                    }
                } catch {
                    guard !Task.isCancelled, self?.motionGeneration == generation else { return }
                    self?.motionLabel.text = "Motion: " + error.localizedDescription
                }
                guard self?.motionGeneration == generation else { return }
                self?.motionTask = nil
                self?.motionGeneration = nil
                self?.motionButton.configuration?.title = "Start phone motion"
            }
        } catch {
            motionLabel.text = "Motion: " + error.localizedDescription
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopHardware()
    }

    func stopMotion() {
        motionGeneration = nil
        motionTask?.cancel()
        motionTask = nil
        hardware.stopMotion()
        motionButton.configuration?.title = "Start phone motion"
        motionLabel.text = "Motion: stopped"
    }

    func stopHardware() {
        stopMotion()
        scanGeneration = nil
        scanTask?.cancel()
        scanTask = nil
        scanButton.isEnabled = true
        bleLabel.text = "Bluetooth: stopped"
        loadingGeneration = nil
        testButton.cancelLoading()
        loadingHUD?.hide(animated: false)
        loadingHUD = nil
    }
}
