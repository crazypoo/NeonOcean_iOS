import UIKit
import PToolsTheme
import ptools
import PooToolsMotion
import PooToolsHud

/// Temporary real-hardware readiness screen, replaced by the Phase 01 app shell.
@MainActor
final class NOPreflightViewController: PTBaseViewController {
    private let hardware = NOHardwareSession()
    private let statusLabel = UILabel()
    private let motionLabel = UILabel()
    private let testButton = PTBaseButton(type: .custom)
    private let motionButton = PTBaseButton(type: .custom)
    private var loadingHUD: PTProgressHUD?
    private var loadingGeneration: UUID?
    private var motionTask: Task<Void, Never>?
    private var motionGeneration: UUID?

    private let deviceSession: NODeviceSession

    init(deviceSession: NODeviceSession) {
        self.deviceSession = deviceSession
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = NOTheme.color(.backgroundPrimary)
        pt_Title = NOL10n.text("settings.diagnostics")
        let title = UILabel()
        title.text = "NeonOcean"
        title.font = .preferredFont(forTextStyle: .largeTitle)
        title.adjustsFontForContentSizeCategory = true
        title.textAlignment = .center
        for label in [statusLabel, motionLabel] {
            label.font = .preferredFont(forTextStyle: .body)
            label.adjustsFontForContentSizeCategory = true
            label.textAlignment = .center
            label.numberOfLines = 0
        }
        statusLabel.text = NOL10n.text("diag.ready")
        motionLabel.text = NOL10n.text("diag.motionIdle")
        configure(testButton, title: NOL10n.text("diag.testLoading"), action: #selector(runLoading))
        let devices = NOComponents.button(NOL10n.text("ble.manage")) { [weak self] in
            guard let self, self.presentedViewController == nil else { return }
            let manager = NODeviceManagerViewController(deviceSession: self.deviceSession)
            let nav = NONavigationController(rootViewController: manager)
            nav.modalPresentationStyle = .fullScreen
            self.present(nav, animated: true)
        }
        configure(motionButton, title: NOL10n.text("diag.motionStart"), action: #selector(toggleMotion))
        let close = NOComponents.button(NOL10n.text("common.close")) { [weak self] in
            self?.stopHardware()
            self?.dismiss(animated: true)
        }
        let stack = UIStackView(arrangedSubviews: [title, statusLabel, testButton, devices, motionLabel, motionButton, close])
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
        statusLabel.text = NOL10n.text("diag.testing")
        testButton.performAsync({
            try await Task.sleep(for: .milliseconds(800))
        }, completion: { [weak self] success in
            guard self?.loadingGeneration == generation else { return }
            self?.loadingGeneration = nil
            self?.loadingHUD?.hide(animated: false)
            self?.loadingHUD = nil
            self?.statusLabel.text = success ? NOL10n.text("diag.testOK") : NOL10n.text("diag.testFailed")
        })
    }

    @objc private func toggleMotion() {
        if motionTask != nil { stopMotion(); return }
        do {
            let samples = try hardware.startMotion()
            let generation = UUID()
            motionGeneration = generation
            motionButton.configuration?.title = NOL10n.text("diag.motionStop")
            motionLabel.text = NOL10n.text("diag.motionWaiting")
            motionTask = Task { [weak self] in
                var lastDisplayTime = -Double.infinity
                do {
                    for try await sample in samples {
                        guard !Task.isCancelled, self?.motionGeneration == generation else { return }
                        guard sample.timestamp - lastDisplayTime >= 0.1 else { continue }
                        lastDisplayTime = sample.timestamp
                        let g = sample.gravity
                        self?.motionLabel.text = String(format: NOL10n.text("diag.gravity"), g.x, g.y, g.z)
                    }
                } catch {
                    guard !Task.isCancelled, self?.motionGeneration == generation else { return }
                    self?.motionLabel.text = NOL10n.text("diag.motionError")
                }
                guard self?.motionGeneration == generation else { return }
                self?.motionTask = nil
                self?.motionGeneration = nil
                self?.motionButton.configuration?.title = NOL10n.text("diag.motionStart")
            }
        } catch {
            motionLabel.text = NOL10n.text("diag.motionError")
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
        motionButton.configuration?.title = NOL10n.text("diag.motionStart")
        motionLabel.text = NOL10n.text("diag.motionStopped")
    }

    func stopHardware() {
        stopMotion()
        loadingGeneration = nil
        testButton.cancelLoading()
        loadingHUD?.hide(animated: false)
        loadingHUD = nil
    }
}
