import UIKit
import SpriteKit
import PooToolsMotion
import PToolsTheme

/// Full-screen modal entered through the existing center TabBar action.
@MainActor
final class NOFeedingEntryViewController: NODeviceAwareViewController {
    private let motion = PTDeviceMotionSession()
    private let tank = NOFeedingScene()
    private let canvas = SKView()
    private let selector = UISegmentedControl(items: NOFeedingV1.Food.allCases.map { NOL10n.text($0.key) })
    private let stateLabel = NOComponents.label("", style: .headline)
    private let countLabel = NOComponents.label("", secondary: true)
    private let motionLabel = NOComponents.label("", secondary: true)
    private let errorLabel = NOComponents.label("", secondary: true)
    private var sampleTask: Task<Void, Never>?
    private var sampleID: UUID?
    private var latestInput: NOFeedingMotionInput?
    private var lastMotionDisplay: TimeInterval = 0
    private var arming = false
    private var visible = false
    private var localError: String?
    private var initialOrientation: UIInterfaceOrientation?
    private var lastRenderedPhase: NOFeedingPhase = .idle
    private lazy var startButton = NOComponents.button(NOL10n.text("feeding.start"), symbol: "play.fill") { [weak self] in self?.start() }
    private lazy var stopButton = NOComponents.button(NOL10n.text("feeding.stop"), symbol: "stop.fill") { [weak self] in self?.stop() }
    private lazy var closeButton = NOComponents.button(NOL10n.text("common.close")) { [weak self] in self?.close() }

//    deinit { sampleTask?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("feeding.title"))
        heading(NOL10n.text("feeding.title"), detail: NOL10n.text("feeding.instructions"))
        addDeviceStatus()
        selector.selectedSegmentIndex = 0
        selector.addAction(UIAction { [weak self] _ in self?.selectFood() }, for: .valueChanged)
        add(selector)
        canvas.backgroundColor = .clear
        canvas.preferredFramesPerSecond = 60
        canvas.ignoresSiblingOrder = true
        canvas.isAccessibilityElement = true
        canvas.accessibilityLabel = NOL10n.text("feeding.canvas")
        canvas.heightAnchor.constraint(equalTo: canvas.widthAnchor, multiplier: 340.0 / 320.0).isActive = true
        add(canvas)
        tank.onExit = { [weak self] x in self?.deviceSession.feedingParticleExited(x: x) ?? false }
        canvas.presentScene(tank)
        tank.fill(food: .flake)
        add(NOComponents.card([stateLabel, countLabel, motionLabel, errorLabel]))
        add(startButton)
        add(stopButton)
        add(closeButton)
        renderDevice(deviceSession.snapshot)
    }

    override func viewWillAppear(_ animated: Bool) {
        visible = true
        canvas.isPaused = !arming && !deviceSession.snapshot.feedingReserved
        super.viewWillAppear(animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        visible = false
        canvas.isPaused = true
        stop()
        super.viewWillDisappear(animated)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Never reinterpret in-flight physics coordinates during a rotation.
        if let initialOrientation, currentOrientation != initialOrientation,
           arming || deviceSession.snapshot.feedingReserved {
            localError = "feeding.error.rotation"
            stop()
            renderDevice(deviceSession.snapshot)
        }
    }

    private var currentOrientation: UIInterfaceOrientation {
        view.window?.windowScene?.interfaceOrientation ?? .unknown
    }

    private var selectedFood: NOFeedingV1.Food {
        let index = selector.selectedSegmentIndex
        guard NOFeedingV1.Food.allCases.indices.contains(index) else { return .flake }
        return NOFeedingV1.Food.allCases[index]
    }

    private func selectFood() {
        guard !arming, !deviceSession.snapshot.feedingReserved else { return }
        tank.fill(food: selectedFood)
    }

    private func start() {
        guard visible, UIApplication.shared.applicationState == .active,
              !arming, deviceSession.snapshot.canFeed, currentOrientation != .unknown else { return }
        localError = nil
        lastMotionDisplay = 0
        let food = selectedFood
        tank.fill(food: food)
        let orientation = currentOrientation
        initialOrientation = orientation
        let token = UUID()
        sampleID = token
        arming = true
        renderDevice(deviceSession.snapshot)
        do {
            let stream = try motion.start(configuration: .init(sampleRate: 60, calibrateOnFirstSample: true, stopInBackground: true))
            sampleTask = Task { [weak self] in
                do {
                    for try await sample in stream {
                        guard let self, !Task.isCancelled, self.sampleID == token else { return }
                        guard self.visible, UIApplication.shared.applicationState == .active,
                              self.currentOrientation == orientation else {
                            self.localError = "feeding.error.rotation"
                            self.stop()
                            self.renderDevice(self.deviceSession.snapshot)
                            return
                        }
                        guard let input = NOFeedingMotion.map(sample, orientation: orientation) else { continue }
                        self.latestInput = input
                        if self.arming {
                            self.arming = false
                            guard self.deviceSession.startFeeding(food: food, telemetry: input.telemetry) else {
                                self.localError = "feeding.error.busy"
                                self.stop()
                                self.renderDevice(self.deviceSession.snapshot)
                                return
                            }
                        }
                        self.deviceSession.updateFeedingMotion(input.telemetry)
                        self.tank.apply(input)
                        if sample.timestamp - self.lastMotionDisplay >= 0.1 {
                            self.lastMotionDisplay = sample.timestamp
                            self.motionLabel.text = NOL10n.text("feeding.tilt") + ": \(input.telemetry.tilt)° · " +
                                NOL10n.text("feeding.shake") + ": \(input.telemetry.shake)/100"
                        }
                    }
                    guard let self, self.sampleID == token else { return }
                    self.localError = "feeding.error.motion"
                    self.stop()
                    self.renderDevice(self.deviceSession.snapshot)
                } catch {
                    guard let self, self.sampleID == token else { return }
                    self.localError = "feeding.error.motion"
                    self.stop()
                    self.renderDevice(self.deviceSession.snapshot)
                }
            }
        } catch {
            localError = "feeding.error.motion"
            stop()
            renderDevice(deviceSession.snapshot)
        }
    }

    private func stopSensor() {
        sampleID = nil
        sampleTask?.cancel()
        sampleTask = nil
        motion.stop()
        arming = false
        initialOrientation = nil
        latestInput = nil
        tank.freeze()
    }

    private func stop() {
        stopSensor()
        deviceSession.stopFeeding()
        if isViewLoaded { renderDevice(deviceSession.snapshot) }
    }

    func stopForLifecycle() { stop(); canvas.isPaused = true }

    private func close() {
        if arming || deviceSession.snapshot.feedingReserved { stop(); return }
        stopSensor()
        dismiss(animated: true)
    }

    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard isViewLoaded else { return }
        let value = snapshot.feeding
        if value.phase == .active, visible, sampleID != nil {
            canvas.isPaused = false
            tank.enable()
            if let latestInput { tank.apply(latestInput) }
        } else if !arming && value.phase != .starting {
            stopSensor()
            canvas.isPaused = true
        }
        if lastRenderedPhase == .ending, value.phase == .completed {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        lastRenderedPhase = value.phase
        let key = arming ? "feeding.phase.calibrating" : "feeding.phase." + value.phase.rawValue
        stateLabel.text = NOL10n.text(key)
        countLabel.text = [
            NOL10n.text("feeding.exited") + ": \(value.exited)/\(NOFeedingLedger.charge)",
            NOL10n.text("feeding.observed") + ": \(value.observed)",
            NOL10n.text("feeding.accepted") + ": \(value.accepted)",
            NOL10n.text("feeding.notAccepted") + ": \(max(0, value.observed - value.accepted))",
            NOL10n.text("feeding.pending") + ": \(max(0, value.exited - value.observed))"
        ].joined(separator: "\n")
        errorLabel.text = (localError ?? value.errorKey ?? (snapshot.feedingProximityAllowed ? nil : (snapshot.lanOnly ? "lan.only.hint" : "feeding.nearRequired"))).map { NOL10n.text($0) }
        errorLabel.isHidden = errorLabel.text == nil
        startButton.isEnabled = snapshot.canFeed && !arming
        selector.isEnabled = !arming && !snapshot.feedingReserved
        stopButton.isEnabled = arming || (snapshot.feedingReserved && value.phase.busy)
        closeButton.isEnabled = !snapshot.feedingReserved && !arming
        if sampleID == nil { motionLabel.text = NOL10n.text("feeding.motionStopped") }
    }
}
