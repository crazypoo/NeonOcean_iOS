import UIKit

/// Requested values are a local draft until a single, revisioned SET is accepted.
/// Actual values are independent renderer heartbeat measurements, not draft values.
@MainActor
final class NOGraphicsViewController: NODeviceAwareViewController {
    private let quality = UISegmentedControl(items:NOGraphicsV1.Quality.allCases.map { NOL10n.text($0.key) })
    private let resolution = UISegmentedControl(items:NOGraphicsV1.Resolution.allCases.map { "\($0.eighths * 90)p" })
    private let atlas = UISwitch()
    private let dynamic = UISwitch()
    private let selectedResolution = NOComponents.label("",secondary:true)
    private let saved = NOComponents.label("",secondary:true)
    private let actual = NOComponents.label("",secondary:true)
    private let displayStatus = NOComponents.label("",secondary:true)
    private lazy var displayRefresh = NOComponents.button(NOL10n.text("graphics.displayRefresh"),symbol:"arrow.clockwise") { [weak self] in self?.deviceSession.refreshDashboard() }
    private let feedback = NOComponents.label("",secondary:true)
    private let spinner = UIActivityIndicatorView(style:.medium)
    private var generation: UUID?
    private var baseline: NOGraphicsV1.Status?
    private var token: UUID?
    private var writing = false
    private var built = false
    private var visible = false
    private var attempted = false

    private lazy var reloadButton = NOComponents.button(NOL10n.text("graphics.refresh"),symbol:"arrow.clockwise") { [weak self] in self?.load() }
    private lazy var applyButton = NOComponents.button(NOL10n.text("graphics.apply"),symbol:"checkmark") { [weak self] in self?.apply() }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("graphics.title"))
        heading(NOL10n.text("graphics.title"),detail:NOL10n.text("graphics.hint"))
        addDeviceStatus()
        add(NOComponents.card([
            NOComponents.label(NOL10n.text("graphics.requested"),style:.headline),
            NOComponents.label(NOL10n.text("graphics.quality"),secondary:true),quality,
            NOComponents.label(NOL10n.text("graphics.resolution"),secondary:true),resolution,selectedResolution,
            NOComponents.label(NOL10n.text("graphics.resolutionHint"),secondary:true),
            switchRow("graphics.atlas",control:atlas),
            switchRow("graphics.dynamic",control:dynamic),
            NOComponents.label(NOL10n.text("graphics.dynamicHint"),secondary:true),
            applyButton,reloadButton,spinner,feedback,saved
        ]))
        add(NOComponents.card([
            NOComponents.label(NOL10n.text("graphics.effective"),style:.headline),actual,
            NOComponents.label(NOL10n.text("graphics.thermalHint"),secondary:true)
        ]))
        displayStatus.numberOfLines = 0
        displayStatus.adjustsFontForContentSizeCategory = true
        add(NOComponents.card([
            NOComponents.label(NOL10n.text("graphics.displayTitle"),style:.headline),
            displayStatus,displayRefresh,
            NOComponents.label(NOL10n.text("graphics.displayHint"),secondary:true)
        ]))
        quality.accessibilityLabel = NOL10n.text("graphics.quality")
        resolution.accessibilityLabel = NOL10n.text("graphics.resolution")
        for control: UIControl in [quality,resolution,atlas,dynamic] {
            control.addAction(UIAction { [weak self] _ in
                guard let self else { return }; self.updateControls(self.deviceSession.snapshot)
            },for:.valueChanged)
        }
        quality.selectedSegmentIndex = UISegmentedControl.noSegment
        resolution.selectedSegmentIndex = UISegmentedControl.noSegment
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
        // An already submitted SET finishes its bounded read-back even if the user
        // leaves this page; cancelling must never imply that the Pi rolled back.
    }
    private func switchRow(_ key: String,control: UISwitch) -> UIView {
        let label = NOComponents.label(NOL10n.text(key))
        label.isAccessibilityElement = false
        control.accessibilityLabel = NOL10n.text(key)
        let row = UIStackView(arrangedSubviews:[label,control])
        row.axis = .horizontal; row.alignment = .center; row.spacing = 12
        control.setContentHuggingPriority(.required,for:.horizontal)
        control.setContentCompressionResistancePriority(.required,for:.horizontal)
        return row
    }
    private var draft: NOGraphicsV1.Settings? {
        guard let q = UInt8(exactly:quality.selectedSegmentIndex),let tier = NOGraphicsV1.Quality(rawValue:q),
              let r = UInt8(exactly:resolution.selectedSegmentIndex),let pixels = NOGraphicsV1.Resolution(rawValue:r) else { return nil }
        return .init(quality:tier,atlas:atlas.isOn,dynamic:dynamic.isOn,resolution:pixels)
    }
    private func clearState() {
        baseline = nil
        quality.selectedSegmentIndex = UISegmentedControl.noSegment
        resolution.selectedSegmentIndex = UISegmentedControl.noSegment
        atlas.isOn = false; dynamic.isOn = false
        saved.text = NOL10n.text("graphics.notRead")
        actual.text = NOL10n.text("graphics.unknown")
    }
    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        if generation != snapshot.connectionGeneration {
            if writing { feedback.text = NOL10n.text("graphics.uncertain") }
            else if generation != nil { feedback.text = NOL10n.text("life.connectionChanged") }
            generation = snapshot.connectionGeneration
            token = nil; writing = false; attempted = false; clearState()
        }
        if !snapshot.graphicsAuthorized { clearState() }
        updateControls(snapshot)
        renderDisplay(snapshot)
        if visible,token == nil,!attempted,snapshot.canQueryGraphics,generation != nil { load() }
    }
    private func renderDisplay(_ snapshot: NODeviceSnapshot) {
        displayRefresh.isEnabled = visible && snapshot.phase == .ready && token == nil && !snapshot.dashboard.loading
        guard snapshot.phase == .ready, snapshot.graphicsAuthorized,
              snapshot.dashboard.diagnostics?.performance?.stale == false,
              let display = snapshot.dashboard.diagnostics?.performance?.displayV1,
              display.version == 1 else {
            displayStatus.text = NOL10n.text("graphics.displayUnknown")
            return
        }
        func line(_ key: String, _ value: String?) -> String { NOL10n.text(key) + ": " + (value ?? "—") }
        let connected: String
        if display.settled == true, let state = display.connected {
            connected = NOL10n.text(state ? "graphics.displayConnected" : "graphics.displayDisconnected")
        } else {
            connected = NOL10n.text("graphics.displayUnknown")
        }
        displayStatus.text = [
            line("graphics.displayScreen",NODeviceDiagnostics.Display.dimensions(display.reportedScreen)),
            line("graphics.displayWindow",NODeviceDiagnostics.Display.dimensions(display.window)),
            line("graphics.displayRender",NODeviceDiagnostics.Display.dimensions(display.render)),
            line("graphics.displayConnector",connected),
            line("graphics.displayBackend",display.backend.flatMap { ["X11","Wayland","x11","wayland","headless"].contains($0) ? $0 : nil })
        ].joined(separator:"\n")
    }
    private func updateControls(_ snapshot: NODeviceSnapshot) {
        let available = visible && snapshot.canQueryGraphics && generation != nil && generation == snapshot.connectionGeneration && token == nil
        selectedResolution.text = draft?.resolution.dimensions ?? "—"
        let editable = available && baseline != nil && baseline?.revision != UInt32.max
        quality.isEnabled = editable; resolution.isEnabled = editable; atlas.isEnabled = editable; dynamic.isEnabled = editable
        reloadButton.isEnabled = available
        applyButton.isEnabled = editable && draft != nil && draft != baseline?.requested
        if token != nil { spinner.startAnimating() } else { spinner.stopAnimating() }
        spinner.isHidden = token == nil
        if token == nil && snapshot.phase == .ready && !snapshot.graphicsAuthorized {
            feedback.text = NOL10n.text("graphics.unavailable")
        } else if token == nil && snapshot.phase != .ready && feedback.text != NOL10n.text("graphics.uncertain") {
            feedback.text = NOL10n.text("state.connectFirst")
        }
    }
    private func load() { run(draft:nil,baseline:nil) }
    private func apply() {
        guard let draft,let baseline,draft != baseline.requested else { return }
        run(draft:draft,baseline:baseline)
    }
    private func run(draft: NOGraphicsV1.Settings?,baseline: NOGraphicsV1.Status?) {
        let session = deviceSession
        guard token == nil,visible,let generation,generation == session.snapshot.connectionGeneration,session.snapshot.canQueryGraphics else { return }
        attempted = true
        let id = UUID(); token = id; writing = draft != nil
        feedback.text = NOL10n.text(writing ? "graphics.applying" : "state.loading")
        updateControls(session.snapshot)
        Task { [weak self] in
            do {
                let result = try await session.queryGraphics(generation:generation,draft:draft,baseline:baseline)
                guard let self,self.token == id,session.snapshot.connectionGeneration == generation else { return }
                self.show(result.status)
                let key: String
                switch result {
                case .read: key = "graphics.read"
                case .applied: key = "graphics.applied"
                case .persisted: key = "graphics.persisted"
                case .conflict: key = "graphics.conflict"
                case .uncertain: self.baseline = nil; key = "graphics.uncertain"
                }
                self.feedback.text = NOL10n.text(key)
            } catch {
                guard let self,self.token == id,session.snapshot.connectionGeneration == generation else { return }
                self.clearState()
                if let failure = error as? NOGraphicsV1.Failure {
                    switch failure {
                    case .unsupported: self.feedback.text = NOL10n.text("graphics.unavailable")
                    case .busy: self.feedback.text = NOL10n.text("device.error.busy")
                    case .exhaustedRevision: self.feedback.text = NOL10n.text("graphics.exhausted")
                    case .conflict: self.feedback.text = NOL10n.text("graphics.conflict")
                    case .uncertain: self.feedback.text = NOL10n.text("graphics.uncertain")
                    default: self.feedback.text = NOL10n.text(draft == nil ? "graphics.readFailed" : "graphics.uncertain")
                    }
                } else {
                    self.feedback.text = NOL10n.text(draft == nil ? "graphics.readFailed" : "graphics.uncertain")
                }
            }
            guard let self,self.token == id else { return }
            self.token = nil; self.writing = false; self.renderDevice(session.snapshot)
        }
    }
    private func show(_ status: NOGraphicsV1.Status) {
        baseline = status
        quality.selectedSegmentIndex = Int(status.requested.quality.rawValue)
        resolution.selectedSegmentIndex = Int(status.requested.resolution.rawValue)
        atlas.isOn = status.requested.atlas; dynamic.isOn = status.requested.dynamic
        func flag(_ value: Bool) -> String { NOL10n.text(value ? "graphics.on" : "graphics.off") }
        func line(_ key: String,_ value: String) -> String { NOL10n.text(key) + ": " + value }
        saved.text = [
            line("graphics.revision",String(status.revision)),
            line("graphics.rendererAck",NOL10n.text(status.confirmedApplied ? "graphics.ackYes" : "graphics.ackNo"))
        ].joined(separator:"\n")
        guard status.hasEffectiveState else {
            actual.text = NOL10n.text("graphics.unknown"); return
        }
        actual.text = [
            line("graphics.quality",status.actualQuality.map { NOL10n.text($0.key) } ?? "—"),
            line("graphics.resolution",status.effectiveDimensions ?? "—"),
            line("graphics.atlas",flag(status.actualAtlas)),
            line("graphics.dynamic",flag(status.actualDynamic)),
            line("graphics.temperature",status.temperatureC.map { String(format:"%.1f °C",$0) } ?? "—"),
            line("graphics.fps",String(format:"%.1f",status.fps)),
            line("graphics.thermal",NOL10n.text("graphics.thermal." + String(status.thermalLevel)))
        ].joined(separator:"\n")
    }
}
