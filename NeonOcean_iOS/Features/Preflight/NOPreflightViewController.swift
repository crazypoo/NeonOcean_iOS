import UIKit
import PToolsTheme
import ptools
import PooToolsMotion
import PooToolsHud

/// Temporary real-hardware readiness screen, replaced by the Phase 01 app shell.
@MainActor
final class NOPreflightViewController: NODeviceAwareViewController {
    private let hardware = NOHardwareSession()
    private let statusLabel = UILabel()
    private let motionLabel = UILabel()
    private let testButton = PTBaseButton(type: .custom)
    private let motionButton = PTBaseButton(type: .custom)
    private var loadingHUD: PTProgressHUD?
    private var loadingGeneration: UUID?
    private var motionTask: Task<Void, Never>?
    private var motionGeneration: UUID?
#if DEBUG
    private var liveTask: Task<Void, Never>?
    private var liveDisplayTask: Task<Void, Never>?
    private var livePeer: NOLiveTestPeer?
    private var liveLabel: UILabel?
#endif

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
        configure(motionButton, title: NOL10n.text("diag.motionStart"), action: #selector(toggleMotion))
        let close = NOComponents.button(NOL10n.text("common.close")) { [weak self] in
            self?.stopHardware()
            self?.dismiss(animated: true)
        }
#if DEBUG
        // Keep the real capture controls above the expanding diagnostic label and
        // other hardware tests. The marker distinguishes this build from SMPTE-only builds.
        add(NOComponents.label("LiveView PERF-016–020 · DEBUG", style: .headline))
        add(NOComponents.button("Aquarium / Software (low)") { [weak self] in
            self?.toggleLiveTest(source: .aquarium, encoder: .software)
        })
        add(NOComponents.button("Aquarium / Auto (low)") { [weak self] in
            self?.toggleLiveTest(source: .aquarium, encoder: .auto)
        })
        add(NOComponents.button("Aquarium / V4L2 (standard)") { [weak self] in
            self?.toggleLiveTest(source: .aquarium, encoder: .v4l2, profile: .standard)
        })
        add(NOComponents.button("Start / stop H.264 test") { [weak self] in self?.toggleLiveTest() })
        add(NOComponents.button("Reduce capture load") { [weak self] in self?.livePeer?.reduceCaptureLoad() })
        let peer = NOLiveTestPeer()
        livePeer = peer
        peer.view.heightAnchor.constraint(equalToConstant: 180).isActive = true
        add(peer.view)
        let info = NOComponents.label("WebRTC lab test — LAN only", secondary: true)
        info.numberOfLines = 0
        liveLabel = info
        add(info)
#endif
        for item in [title, statusLabel, testButton, motionLabel, motionButton, close] as [UIView] { add(item) }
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

#if DEBUG
    private func toggleLiveTest(source: NOLiveTestPeer.Source = .test,
                                encoder: NOLiveTestPeer.Encoder = .auto,
                                profile: NOLiveTestPeer.CaptureProfile = .low) {
        if let liveTask { liveTask.cancel(); return }
        guard let peer = livePeer, let generation = deviceSession.snapshot.connectionGeneration,
              deviceSession.snapshot.lanReadActive else {
            liveLabel?.text = "Verified LAN connection required"; return
        }
        liveLabel?.text = "Negotiating \(source.rawValue)…"
        let session = deviceSession
        liveDisplayTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.liveLabel?.text = peer.diagnosticText
                peer.view.alpha = peer.frameIsStale ? 0.3 : 1
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
        }
        liveTask = Task { [weak self] in
            defer {
                self?.liveDisplayTask?.cancel()
                self?.liveDisplayTask = nil
                self?.liveTask = nil
                peer.view.alpha = 0.3
            }
            do {
                try await peer.run(device: session, generation: generation, source: source, encoder: encoder, profile: profile)
                self?.liveLabel?.text = "Stopped\n" + peer.diagnosticText
            } catch {
                self?.liveLabel?.text = peer.errorText(error) + "\n" + peer.diagnosticText
            }
        }
    }
#endif
    func stopLiveTest() {
#if DEBUG
        liveTask?.cancel()
#endif
    }
    func stopHardware() {
        stopLiveTest()
        stopMotion()
        loadingGeneration = nil
        testButton.cancelLoading()
        loadingHUD?.hide(animated: false)
        loadingHUD = nil
    }
}
