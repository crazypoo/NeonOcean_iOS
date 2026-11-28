import UIKit
@MainActor
final class NOCombatSettingsViewController: NODeviceAwareViewController {
    private let intensity = UISegmentedControl(items:(0..<4).map { NOL10n.text("combat.intensity.\($0)") })
    private let stats = NOComponents.label("",secondary:true)
    private let feedback = NOComponents.label("",secondary:true)
    private let spinner = UIActivityIndicatorView(style:.medium)
    private var generation: UUID?
    private var baseline: NOCombatV1.Status?
    private var token: UUID?
    private var visible = false
    private var built = false
    private var attempted = false
    private var writing = false
    private lazy var reloadButton = NOComponents.button(NOL10n.text("ecology.settings.refresh"),symbol:"arrow.clockwise") { [weak self] in self?.run(nil) }
    private lazy var applyButton = NOComponents.button(NOL10n.text("graphics.apply"),symbol:"checkmark") { [weak self] in
        guard let self,let d = self.draft,d != self.baseline?.requested else { return }
        self.run(d)
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("combat.title"))
        heading(NOL10n.text("combat.title"),detail:NOL10n.text("combat.note"))
        addDeviceStatus()
        intensity.accessibilityLabel = NOL10n.text("combat.title")
        intensity.addAction(UIAction { [weak self] _ in
            guard let self else { return }; self.renderDevice(self.deviceSession.snapshot)
        },for:.valueChanged)
        add(NOComponents.card([intensity,applyButton,reloadButton,spinner,feedback,stats]))
        clearState()
        built = true; renderDevice(deviceSession.snapshot)
    }
    override func viewWillAppear(_ animated: Bool) {
        visible = true; super.viewWillAppear(animated); renderDevice(deviceSession.snapshot)
    }
    override func viewWillDisappear(_ animated: Bool) {
        visible = false; super.viewWillDisappear(animated)
    }
    private var draft: NOCombatV1.Settings? {
        guard let value = UInt8(exactly:intensity.selectedSegmentIndex),value <= 3 else { return nil }
        return .init(intensity:value)
    }
    private func clearState() {
        baseline = nil; intensity.selectedSegmentIndex = UISegmentedControl.noSegment
        stats.text = NOL10n.text("ecology.settings.unknown")
    }
    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        if generation != snapshot.connectionGeneration {
            if writing { feedback.text = NOL10n.text("ecology.settings.uncertain") }
            generation = snapshot.connectionGeneration
            token = nil; writing = false; attempted = false; clearState()
        }
        if !snapshot.ecologyAuthorized || snapshot.details?.combatSupported != true { clearState() }
        let available = visible && snapshot.canQueryCombat && generation != nil && generation == snapshot.connectionGeneration && token == nil
        intensity.isEnabled = available && baseline != nil && baseline?.revision != UInt32.max
        applyButton.isEnabled = intensity.isEnabled && draft != nil && draft != baseline?.requested
        reloadButton.isEnabled = available
        if token != nil { spinner.startAnimating() } else { spinner.stopAnimating() }
        spinner.isHidden = token == nil
        if available && !attempted { run(nil) }
    }
    private func run(_ draft: NOCombatV1.Settings?) {
        let session = deviceSession
        guard visible,token == nil,let generation,session.snapshot.connectionGeneration == generation,session.snapshot.canQueryCombat else { return }
        let original = baseline
        if draft != nil && original == nil { return }
        let id = UUID()
        token = id; attempted = true; writing = draft != nil
        feedback.text = NOL10n.text(writing ? "graphics.applying" : "state.loading")
        renderDevice(session.snapshot)
        Task { [weak self] in
            do {
                let result = try await session.queryCombat(generation:generation,draft:draft,baseline:original)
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
                self.feedback.text = NOL10n.text(draft == nil ? "ecology.settings.error" : "ecology.settings.uncertain")
            }
            guard let self,self.token == id else { return }
            self.token = nil; self.writing = false; self.renderDevice(session.snapshot)
        }
    }
    private func show(_ status: NOCombatV1.Status) {
        baseline = status; intensity.selectedSegmentIndex = Int(status.requested.intensity)
        guard status.fresh else { stats.text = NOL10n.text("ecology.settings.unknown"); return }
        func line(_ key:String,_ value:String)->String { NOL10n.text(key) + ": " + value }
        stats.text = [line("graphics.revision",String(status.revision)),
                      line("combat.effective",NOL10n.text(status.enabled ? "graphics.on" : "graphics.off")),
                      line("combat.strikes",String(status.strikes)),line("combat.defenses",String(status.defenses)),
                      line("combat.interventions",String(status.interventions))].joined(separator:"\n")
    }
}
