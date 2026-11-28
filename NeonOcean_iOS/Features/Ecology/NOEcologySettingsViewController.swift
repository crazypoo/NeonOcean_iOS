import UIKit

/// Same generation fence, local draft and bounded read-back pattern as graphics.
@MainActor
final class NOEcologySettingsViewController: NODeviceAwareViewController {
    private let activity = UISegmentedControl(items:(0..<3).map { NOL10n.text("ecology.settings.activity.\($0)") })
    private let breeding = UISegmentedControl(items:(0..<3).map { NOL10n.text("ecology.settings.breeding.\($0)") })
    private let competition = UISegmentedControl(items:(0..<3).map { NOL10n.text("ecology.settings.competition.\($0)") })
    private lazy var combatButton = NOComponents.button(NOL10n.text("combat.title"),symbol:"bolt.shield") { [weak self] in
        guard let self else { return }
        self.navigationController?.pushViewController(NOCombatSettingsViewController(deviceSession:self.deviceSession),animated:true)
    }
    private let stats = NOComponents.label("",secondary:true)
    private let saved = NOComponents.label("",secondary:true)
    private let feedback = NOComponents.label("",secondary:true)
    private let spinner = UIActivityIndicatorView(style:.medium)
    private var generation: UUID?
    private var baseline: NOEcologySettingsV1.Status?
    private var token: UUID?
    private var writing = false
    private var built = false
    private var visible = false
    private var attempted = false
    private lazy var reloadButton = NOComponents.button(NOL10n.text("ecology.settings.refresh"),symbol:"arrow.clockwise") { [weak self] in self?.run(draft:nil,baseline:nil) }
    private lazy var applyButton = NOComponents.button(NOL10n.text("graphics.apply"),symbol:"checkmark") { [weak self] in self?.apply() }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("ecology.settings.title"))
        heading(NOL10n.text("ecology.settings.title"),detail:NOL10n.text("ecology.settings.note"))
        addDeviceStatus()
        add(NOComponents.card([
            NOComponents.label(NOL10n.text("graphics.requested"),style:.headline),
            NOComponents.label(NOL10n.text("ecology.settings.activity"),secondary:true),activity,
            NOComponents.label(NOL10n.text("ecology.settings.breeding"),secondary:true),breeding,
            NOComponents.label(NOL10n.text("ecology.settings.competition"),secondary:true),competition,
            applyButton,reloadButton,spinner,feedback,saved
        ]))
        add(NOComponents.card([NOComponents.label(NOL10n.text("ecology.settings.statistics"),style:.headline),stats]))
        add(combatButton)
        for (key,control) in [("activity",activity),("breeding",breeding),("competition",competition)] {
            control.accessibilityLabel = NOL10n.text("ecology.settings." + key)
            control.addAction(UIAction { [weak self] _ in
                guard let self else { return }; self.updateControls(self.deviceSession.snapshot)
            },for:.valueChanged)
        }
        clearState()
        built = true; renderDevice(deviceSession.snapshot)
    }
    override func viewWillAppear(_ animated: Bool) {
        visible = true; super.viewWillAppear(animated); renderDevice(deviceSession.snapshot)
    }
    override func viewWillDisappear(_ animated: Bool) {
        visible = false; super.viewWillDisappear(animated)
    }
    private var draft: NOEcologySettingsV1.Settings? {
        guard let a = UInt8(exactly:activity.selectedSegmentIndex),a < 3,
              let b = UInt8(exactly:breeding.selectedSegmentIndex),b < 3,
              let c = UInt8(exactly:competition.selectedSegmentIndex),c < 3 else { return nil }
        return .init(activity:a,breeding:b,competition:c)
    }
    private func clearState() {
        baseline = nil
        for control in [activity,breeding,competition] { control.selectedSegmentIndex = UISegmentedControl.noSegment }
        saved.text = NOL10n.text("graphics.notRead")
        stats.text = NOL10n.text("ecology.settings.unknown")
    }
    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        if generation != snapshot.connectionGeneration {
            if writing { feedback.text = NOL10n.text("ecology.settings.uncertain") }
            else if generation != nil { feedback.text = NOL10n.text("life.connectionChanged") }
            generation = snapshot.connectionGeneration
            token = nil; writing = false; attempted = false; clearState()
        }
        if !snapshot.ecologyAuthorized { clearState() }
        updateControls(snapshot)
        if visible,token == nil,!attempted,snapshot.canQueryEcology,generation != nil { run(draft:nil,baseline:nil) }
    }
    private func updateControls(_ snapshot: NODeviceSnapshot) {
        let available = visible && snapshot.canQueryEcology && generation != nil && generation == snapshot.connectionGeneration && token == nil
        combatButton.isHidden = snapshot.details?.combatSupported != true
        combatButton.isEnabled = available && snapshot.canQueryCombat
        let editable = available && baseline != nil && baseline?.revision != UInt32.max
        for control in [activity,breeding,competition] { control.isEnabled = editable }
        reloadButton.isEnabled = available
        applyButton.isEnabled = editable && draft != nil && draft != baseline?.requested
        if token != nil { spinner.startAnimating() } else { spinner.stopAnimating() }
        spinner.isHidden = token == nil
        if token == nil && snapshot.phase == .ready && !snapshot.ecologyAuthorized {
            feedback.text = NOL10n.text("ecology.settings.unavailable")
        } else if token == nil && snapshot.phase != .ready && feedback.text != NOL10n.text("ecology.settings.uncertain") {
            feedback.text = NOL10n.text("state.connectFirst")
        }
    }
    private func apply() {
        guard let draft,let baseline,draft != baseline.requested else { return }
        run(draft:draft,baseline:baseline)
    }
    private func run(draft: NOEcologySettingsV1.Settings?,baseline: NOEcologySettingsV1.Status?) {
        let session = deviceSession
        guard token == nil,visible,let generation,generation == session.snapshot.connectionGeneration,session.snapshot.canQueryEcology else { return }
        attempted = true
        let id = UUID(); token = id; writing = draft != nil
        feedback.text = NOL10n.text(writing ? "graphics.applying" : "state.loading")
        updateControls(session.snapshot)
        Task { [weak self] in
            do {
                let result = try await session.queryEcologySettings(generation:generation,draft:draft,baseline:baseline)
                guard let self,self.token == id,session.snapshot.connectionGeneration == generation else { return }
                self.show(result.status)
                let key: String
                switch result {
                case .read: key = "ecology.settings.read"
                case .applied: key = "ecology.settings.applied"
                case .persisted: key = "ecology.settings.persisted"
                case .conflict: key = "ecology.settings.conflict"
                case .uncertain: self.baseline = nil; key = "ecology.settings.uncertain"
                }
                self.feedback.text = NOL10n.text(key)
            } catch {
                guard let self,self.token == id,session.snapshot.connectionGeneration == generation else { return }
                self.clearState()
                let key: String
                switch error as? NOEcologySettingsV1.Failure {
                case .some(.unsupported): key = "ecology.settings.unavailable"
                case .some(.busy): key = "device.error.busy"
                case .some(.exhaustedRevision): key = "graphics.exhausted"
                case .some(.conflict): key = "ecology.settings.conflict"
                case .some(.uncertain): key = "ecology.settings.uncertain"
                default: key = draft == nil ? "ecology.settings.error" : "ecology.settings.uncertain"
                }
                self.feedback.text = NOL10n.text(key)
            }
            guard let self,self.token == id else { return }
            self.token = nil; self.writing = false; self.renderDevice(session.snapshot)
        }
    }
    private func show(_ status: NOEcologySettingsV1.Status) {
        baseline = status
        activity.selectedSegmentIndex = Int(status.requested.activity)
        breeding.selectedSegmentIndex = Int(status.requested.breeding)
        competition.selectedSegmentIndex = Int(status.requested.competition)
        func line(_ key: String,_ value: String) -> String { NOL10n.text(key) + ": " + value }
        saved.text = [line("graphics.revision",String(status.revision)),
                      line("graphics.rendererAck",NOL10n.text(status.confirmedApplied ? "graphics.ackYes" : "graphics.ackNo"))].joined(separator:"\n")
        guard let mode = status.mode else { stats.text = NOL10n.text("ecology.settings.unknown"); return }
        stats.text = [NOL10n.text("ecology.settings.mode.\(mode)"),
                      line("ecology.settings.breeding",NOL10n.text(status.breedingEnabled ? "graphics.on" : "graphics.off")),
                      line("ecology.settings.competition",NOL10n.text(status.territoryEnabled ? "graphics.on" : "graphics.off")),
                      line("ecology.settings.pairs",String(status.pairs)),
                      line("ecology.settings.broods",String(status.broods)),
                      line("ecology.settings.births",String(status.births)),
                      line("ecology.settings.clashes",String(status.clashes))].joined(separator:"\n")
    }
}
