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
    private let aspectV2 = UISegmentedControl(items:["graphics.fit","graphics.expand"].map { NOL10n.text($0) })
    private let orientationV2 = UISegmentedControl(items:["0°","90°","−90°"])
    private let presentationFeedback = NOComponents.label("",secondary:true)
    private var presentationBaseline: NODisplayV2.Status?
    private var presentationToken: UUID?
    private lazy var presentationLoad = NOComponents.button(NOL10n.text("graphics.refresh"),symbol:"arrow.clockwise") { [weak self] in self?.runPresentation(write:false) }
    private lazy var presentationApply = NOComponents.button(NOL10n.text("graphics.apply"),symbol:"checkmark") { [weak self] in self?.runPresentation(write:true) }
    private let ceilingStepper=UIStepper()
    private let ceilingLabel=NOComponents.label("",secondary:true)
    private let ceilingFeedback=NOComponents.label("",secondary:true)
    private var ceilingBaseline: NORenderCeilingV2.Status?
    private var ceilingToken: UUID?
    private lazy var ceilingLoad=NOComponents.button(NOL10n.text("graphics.refresh"),symbol:"arrow.clockwise") { [weak self] in self?.runCeiling(write:false) }
    private lazy var ceilingApply=NOComponents.button(NOL10n.text("graphics.apply"),symbol:"checkmark") { [weak self] in self?.runCeiling(write:true) }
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
        presentationFeedback.numberOfLines = 0
        aspectV2.selectedSegmentIndex = UISegmentedControl.noSegment
        orientationV2.selectedSegmentIndex = UISegmentedControl.noSegment
        for control in [aspectV2,orientationV2] {
            control.addAction(UIAction { [weak self] _ in
                guard let self else { return }; self.updatePresentation(self.deviceSession.snapshot)
            },for:.valueChanged)
        }
        add(NOComponents.card([
            NOComponents.label(NOL10n.text("graphics.presentationTitle"),style:.headline),
            NOComponents.label(NOL10n.text("graphics.presentationHint"),secondary:true),
            aspectV2,orientationV2,presentationLoad,presentationApply,presentationFeedback
        ]))
        ceilingStepper.minimumValue=0; ceilingStepper.maximumValue=26; ceilingStepper.stepValue=1
        ceilingStepper.accessibilityLabel=NOL10n.text("graphics.ceilingTitle")
        ceilingStepper.addAction(UIAction { [weak self] _ in
            guard let self else { return }; self.updateCeiling(self.deviceSession.snapshot)
        },for:.valueChanged)
        ceilingFeedback.numberOfLines=0
        add(NOComponents.card([
            NOComponents.label(NOL10n.text("graphics.ceilingTitle"),style:.headline),
            NOComponents.label(NOL10n.text("graphics.ceilingHint"),secondary:true),
            ceilingLabel,ceilingStepper,ceilingLoad,ceilingApply,ceilingFeedback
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
            presentationToken=nil; presentationBaseline=nil
            ceilingToken=nil; ceilingBaseline=nil; ceilingStepper.value=0
            ceilingFeedback.text=NOL10n.text("graphics.notRead")
            aspectV2.selectedSegmentIndex=UISegmentedControl.noSegment; orientationV2.selectedSegmentIndex=UISegmentedControl.noSegment
            presentationFeedback.text=NOL10n.text("graphics.notRead")
        }
        if !snapshot.graphicsAuthorized { clearState() }
        updateControls(snapshot)
        renderDisplay(snapshot)
        updatePresentation(snapshot)
        updateCeiling(snapshot)
        if visible,token == nil,!attempted,snapshot.canQueryGraphics,generation != nil { load() }
    }
    private var ceilingDraft: UInt16 {
        let index=Int(ceilingStepper.value)
        return index==0 ? 0 : UInt16((index+14)*32)
    }
    private func updateCeiling(_ snapshot: NODeviceSnapshot) {
        let supported=snapshot.graphicsAuthorized && snapshot.dashboard.info?.capabilities.contains("render_ceiling_v2")==true
        if !supported { ceilingBaseline=nil; ceilingFeedback.text=NOL10n.text("graphics.presentationUnavailable") }
        let ready=visible && supported && snapshot.canQueryGraphics && token==nil && presentationToken==nil && ceilingToken==nil
        ceilingLoad.isEnabled=ready
        ceilingStepper.isEnabled=ready && ceilingBaseline != nil && ceilingBaseline?.revision != UInt32.max
        ceilingApply.isEnabled=ceilingStepper.isEnabled && ceilingDraft != ceilingBaseline?.width
        ceilingLabel.text=ceilingDraft==0 ? NOL10n.text("graphics.ceilingPreset") : NORenderCeilingV2.dimensions(ceilingDraft)
        ceilingStepper.accessibilityValue=ceilingLabel.text
    }
    private func runCeiling(write: Bool) {
        let session=deviceSession
        guard ceilingToken==nil,token==nil,presentationToken==nil,visible,let generation,generation==session.snapshot.connectionGeneration else { return }
        let width: UInt16?=write ? ceilingDraft : nil
        let baseline=ceilingBaseline
        let id=UUID(); ceilingToken=id
        ceilingFeedback.text=NOL10n.text("state.loading")
        updateCeiling(session.snapshot)
        Task { [weak self] in
            do {
                let result=try await session.queryRenderCeiling(generation:generation,width:width,baseline:baseline)
                guard let self,self.ceilingToken==id,session.snapshot.connectionGeneration==generation else { return }
                self.ceilingBaseline=result
                self.ceilingStepper.value=result.width==0 ? 0 : Double(Int(result.width)/32-14)
                let key: String
                if let width,let baseline {
                    if result.revision==baseline.revision+1,result.width==width { key=result.applied ? "graphics.applied" : "graphics.persisted" }
                    else { key=result.revision==baseline.revision ? "graphics.uncertain" : "graphics.conflict" }
                } else { key="graphics.read" }
                self.ceilingFeedback.text=NOL10n.text(key)+"\n"+NOL10n.text("graphics.effective")+": "+(result.applied ? NORenderCeilingV2.dimensions(result.actualWidth) : "—")
            } catch {
                guard let self,self.ceilingToken==id,session.snapshot.connectionGeneration==generation else { return }
                self.ceilingBaseline=nil
                self.ceilingFeedback.text=NOL10n.text(write ? "graphics.uncertain" : "graphics.presentationUnavailable")
            }
            guard let self,self.ceilingToken==id else { return }
            self.ceilingToken=nil; self.renderDevice(session.snapshot)
        }
    }
    private func updatePresentation(_ snapshot: NODeviceSnapshot) {
        let caps=snapshot.dashboard.info?.capabilities ?? []
        let supported=snapshot.graphicsAuthorized && (caps.contains("display_v2_lan") || caps.contains("display_v2_ble"))
        let available=visible && supported && snapshot.canQueryGraphics && token==nil && presentationToken==nil && ceilingToken==nil
        if !supported { presentationBaseline=nil; presentationFeedback.text=NOL10n.text("graphics.presentationUnavailable") }
        presentationLoad.isEnabled=available
        let editable=available && presentationBaseline?.pending==false && (presentationBaseline?.revision ?? UInt32.max)<UInt32.max-1
        aspectV2.isEnabled=editable; orientationV2.isEnabled=editable
        presentationApply.isEnabled=editable && (aspectV2.selectedSegmentIndex != Int(presentationBaseline?.aspect ?? 255) || orientationV2.selectedSegmentIndex != Int(presentationBaseline?.orientation ?? 255))
    }
    private func runPresentation(write: Bool) {
        let session=deviceSession
        guard presentationToken==nil,token==nil,ceilingToken==nil,visible,let generation,generation==session.snapshot.connectionGeneration else { return }
        var frame: Data?
        if write {
            guard let baseline=presentationBaseline,let a=UInt8(exactly:aspectV2.selectedSegmentIndex),let o=UInt8(exactly:orientationV2.selectedSegmentIndex),
                  let data=try? NODisplayV2.encode(aspect:a,orientation:o,baseline:baseline) else { return }
            frame=data
        }
        let id=UUID(); presentationToken=id
        presentationFeedback.text=NOL10n.text("state.loading")
        updatePresentation(session.snapshot)
        let submitted=frame
        Task { [weak self] in
            do {
                let result=try await session.queryDisplay(generation:generation,frame:submitted)
                guard let self,self.presentationToken==id,session.snapshot.connectionGeneration==generation else { return }
                self.presentationBaseline=result
                self.aspectV2.selectedSegmentIndex=Int(result.aspect)
                self.orientationV2.selectedSegmentIndex=Int(result.orientation)
                let key: String
                if let submitted,let request=try? NODisplayV2.request(submitted) {
                    switch NODisplayV2.outcome(result,request:request) {
                    case .applied: key="graphics.applied"
                    case .pending: key="graphics.presentationPending"
                    case .rolledBack: key="graphics.presentationRollback"
                    case .conflict: key="graphics.conflict"
                    case .uncertain: key="graphics.uncertain"
                    }
                } else {
                    key=result.pending ? "graphics.presentationPending" : result.applied ? "graphics.read" : "graphics.persisted"
                }
                self.presentationFeedback.text=NOL10n.text(key)
            } catch {
                guard let self,self.presentationToken==id,session.snapshot.connectionGeneration==generation else { return }
                self.presentationBaseline=nil
                self.presentationFeedback.text=NOL10n.text(write ? "graphics.uncertain" : "graphics.presentationUnavailable")
            }
            guard let self,self.presentationToken==id else { return }
            self.presentationToken=nil; self.renderDevice(session.snapshot)
        }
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
            line("graphics.activeModes",display.sessionAvailable == true ? display.activeModes?.compactMap { NODeviceDiagnostics.Display.dimensions($0) }.joined(separator:", ") : nil),
            line("graphics.renderSuspended",display.renderSuspended.map { NOL10n.text($0 ? "graphics.on" : "graphics.off") }),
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
