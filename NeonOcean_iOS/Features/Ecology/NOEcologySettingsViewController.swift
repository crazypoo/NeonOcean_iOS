import UIKit
import LocalAuthentication

/// Same generation fence, local draft and bounded read-back pattern as graphics.
@MainActor
final class NOEcologySettingsViewController: NODeviceAwareViewController {
    private let lifetimeInput = UITextField()
    private let lifetimeStatus = NOComponents.label("",secondary:true)
    private var lifetimeBaseline: NOLifetimeV1.Status?
    private var lifetimeToken: UUID?
    private var lifetimeAttempted = false
    private lazy var lifetimeApply = NOComponents.button(NOL10n.text("graphics.apply"),symbol:"checkmark") { [weak self] in self?.confirmLifetime() }
    private lazy var lifetimeRefresh = NOComponents.button(NOL10n.text("ecology.settings.refresh")) { [weak self] in self?.runLifetime() }
    private let policySwitches = (0..<5).map { _ in UISwitch() }
    private weak var semiOpenRow:UIStackView?
    private let policyStatus = NOComponents.label("",secondary:true)
    private var policyBaseline: NOBalancePolicyV1.Status?
    private var policyToken: UUID?
    private var policyAttempted = false
    private lazy var policyApply = NOComponents.button(NOL10n.text("graphics.apply"),symbol:"checkmark") { [weak self] in self?.confirmPolicy() }
    private lazy var policyRefresh = NOComponents.button(NOL10n.text("ecology.settings.refresh")) { [weak self] in self?.runPolicy() }
    private let lifeMode = UISegmentedControl(items:["view","pet","natural"].map { NOL10n.text("eco.mode." + $0) })
    private let modeState = NOComponents.label("",secondary:true)
    private let modeHint = NOComponents.label("",secondary:true)
    private var modeBaseline: NOLifeModeV1.Status?
    private var modeAttempted = false
    private var modeToken: UUID?
    private lazy var modeApply = NOComponents.button(NOL10n.text("graphics.apply"),symbol:"checkmark") { [weak self] in self?.confirmMode() }
    private lazy var modeRefresh = NOComponents.button(NOL10n.text("ecology.settings.refresh")) { [weak self] in self?.runMode() }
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
        add(NOComponents.card([NOComponents.label(NOL10n.text("lifeMode.title"),style:.headline),lifeMode,modeHint,modeState,modeApply,modeRefresh]))
        lifeMode.addAction(UIAction { [weak self] _ in
            guard let self else { return }; self.updateModeControls(self.deviceSession.snapshot)
        },for:.valueChanged)
        lifeMode.selectedSegmentIndex = UISegmentedControl.noSegment
        lifetimeInput.keyboardType = .numberPad
        lifetimeInput.borderStyle = .roundedRect
        lifetimeInput.placeholder = "1–365×"
        lifetimeInput.accessibilityLabel = NOL10n.text("lifetime.title")
        lifetimeInput.addAction(UIAction { [weak self] _ in
            guard let self else { return }; self.updateLifetimeControls(self.deviceSession.snapshot)
        },for:.editingChanged)
        add(NOComponents.card([NOComponents.label(NOL10n.text("lifetime.title"),style:.headline),NOComponents.label(NOL10n.text("lifetime.hint"),secondary:true),lifetimeInput,lifetimeStatus,lifetimeApply,lifetimeRefresh]))
        var policyRows: [UIView] = [NOComponents.label(NOL10n.text("balance.policy.title"),style:.headline),NOComponents.label(NOL10n.text("balance.policy.hint"),secondary:true)]
        for (index,control) in policySwitches.enumerated() {
            let name = NOL10n.text("balance.policy.\(index)")
            control.accessibilityLabel = name
            control.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                if index==0 && self.policySwitches[index].isOn { self.policySwitches[4].isOn=false }
                if index==4 && self.policySwitches[index].isOn { self.policySwitches[0].isOn=false }
                self.updatePolicyControls(self.deviceSession.snapshot)
            },for:.valueChanged)
            let row = UIStackView(arrangedSubviews:[NOComponents.label(name),control])
            row.axis = .horizontal; row.alignment = .center; row.spacing = 8
            if index==4 { semiOpenRow=row; row.isHidden=true }
            policyRows.append(row)
        }
        policyRows.append(contentsOf:[policyStatus,policyApply,policyRefresh]); add(NOComponents.card(policyRows))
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
            modeBaseline = nil; modeAttempted = false; modeToken = nil; lifeMode.selectedSegmentIndex = UISegmentedControl.noSegment
            policyBaseline = nil; policyToken = nil; policyAttempted = false
            lifetimeBaseline = nil; lifetimeToken = nil; lifetimeAttempted = false; lifetimeInput.text = nil
        }
        if !snapshot.ecologyAuthorized { clearState() }
        updateControls(snapshot)
        updateModeControls(snapshot); updatePolicyControls(snapshot); updateLifetimeControls(snapshot)
        if visible,token == nil,modeToken == nil,policyToken == nil,lifetimeToken == nil,!attempted,snapshot.canQueryEcology,generation != nil { run(draft:nil,baseline:nil) }
        else if visible,token == nil,modeToken == nil,policyToken == nil,lifetimeToken == nil,!modeAttempted,snapshot.canQueryMode,generation != nil { runMode() }
        else if visible,token == nil,modeToken == nil,policyToken == nil,lifetimeToken == nil,!policyAttempted,snapshot.canQueryBalance,generation != nil { runPolicy() }
        else if visible,token == nil,modeToken == nil,policyToken == nil,lifetimeToken == nil,!lifetimeAttempted,snapshot.canQueryLifetime,generation != nil { runLifetime() }
    }
    private func updateControls(_ snapshot: NODeviceSnapshot) {
        let available = visible && snapshot.canQueryEcology && generation != nil && generation == snapshot.connectionGeneration && token == nil && modeToken == nil && policyToken == nil && lifetimeToken == nil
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
        guard token == nil,modeToken == nil,policyToken == nil,lifetimeToken == nil,visible,let generation,generation == session.snapshot.connectionGeneration,session.snapshot.canQueryEcology else { return }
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
    private func updateModeControls(_ snapshot: NODeviceSnapshot) {
        let supported = snapshot.details?.modeSupported == true && snapshot.ecologyAuthorized
        let ready = visible && supported && snapshot.canQueryMode && generation == snapshot.connectionGeneration && token == nil && modeToken == nil && policyToken == nil && lifetimeToken == nil
        if !supported { modeBaseline = nil; lifeMode.selectedSegmentIndex = UISegmentedControl.noSegment; modeState.text = NOL10n.text("lifeMode.unsupported") }
        let selected = lifeMode.selectedSegmentIndex
        modeHint.text = (0...2).contains(selected) ? NOL10n.text("eco.mode." + ["view","pet","natural"][selected] + ".hint") : NOL10n.text("lifeMode.hint")
        lifeMode.isEnabled = ready && modeBaseline != nil && modeBaseline?.revision != UInt32.max
        modeApply.isEnabled = lifeMode.isEnabled && (0...2).contains(selected) && Int(modeBaseline?.requested.mode ?? 255) != selected
        modeRefresh.isEnabled = ready
    }
    private func confirmMode() {
        guard let baseline = modeBaseline,let generation,let choice = UInt8(exactly:lifeMode.selectedSegmentIndex),choice<=2,choice != baseline.requested.mode,modeApply.isEnabled else { return }
        let alert = UIAlertController(title:NOL10n.text("lifeMode.title"),message:NOL10n.text(choice==2 ? "lifeMode.naturalWarning" : "lifeMode.confirm"),preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        alert.addAction(UIAlertAction(title:NOL10n.text("binding.confirm"),style:choice==2 ? .destructive : .default) { [weak self] _ in
            Task { @MainActor [weak self] in
                let context = LAContext()
                var error: NSError?
                guard context.canEvaluatePolicy(.deviceOwnerAuthentication,error:&error),
                      (try? await context.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:NOL10n.text("creator.parent"))) == true else { return }
                guard let self,self.generation==generation,self.modeBaseline==baseline,self.modeApply.isEnabled else { return }
                self.runMode(.init(mode:choice),baseline:baseline)
            }
        })
        present(alert,animated:true)
    }
    private func runMode(_ draft: NOLifeModeV1.Settings? = nil,baseline: NOLifeModeV1.Status? = nil) {
        let session = deviceSession
        guard token == nil,modeToken == nil,policyToken == nil,lifetimeToken == nil,visible,let generation,generation == session.snapshot.connectionGeneration,session.snapshot.canQueryMode else { return }
        let id = UUID()
        modeToken = id; modeAttempted = true
        modeState.text = NOL10n.text(draft == nil ? "state.loading" : "graphics.applying")
        updateModeControls(session.snapshot); updateControls(session.snapshot)
        Task { @MainActor [weak self] in
            do {
                let result = try await session.queryLifeMode(generation:generation,draft:draft,baseline:baseline)
                guard let self,self.modeToken==id,session.snapshot.connectionGeneration==generation else { return }
                let status = result.status
                self.modeBaseline = status
                self.lifeMode.selectedSegmentIndex = status.requested.mode<=2 ? Int(status.requested.mode) : status.actual.map { Int($0) } ?? UISegmentedControl.noSegment
                let names = ["view","pet","natural"]
                let actual = status.actual.map { NOL10n.text("eco.mode." + names[Int($0)]) } ?? "—"
                let label = status.requested.mode==255 ? NOL10n.text("lifeMode.followScene") : NOL10n.text(status.confirmedApplied ? "ecology.settings.applied" : "ecology.settings.persisted")
                let resultText: String
                switch result {
                case .conflict: resultText = NOL10n.text("ecology.settings.conflict")
                case .uncertain: self.modeBaseline = nil; resultText = NOL10n.text("ecology.settings.uncertain")
                default: resultText = label
                }
                self.modeState.text = NOL10n.text("lifeMode.actual") + ": " + actual + "\n" + resultText
            } catch {
                guard let self,self.modeToken==id,session.snapshot.connectionGeneration==generation else { return }
                self.modeBaseline = nil
                self.modeState.text = NOL10n.text(draft == nil ? "ecology.settings.error" : "ecology.settings.uncertain")
            }
            guard let self,self.modeToken==id else { return }
            self.modeToken = nil; self.renderDevice(session.snapshot)
        }
    }

    private var policyFlags: UInt8 {
        policySwitches.enumerated().reduce(UInt8(0)) { result,item in
            result | (item.element.isOn ? UInt8(1) << item.offset : 0)
        }
    }
    private func updatePolicyControls(_ snapshot: NODeviceSnapshot) {
        let supported = snapshot.details?.balanceSupported == true && snapshot.ecologyAuthorized
        let ready = visible && supported && snapshot.canQueryBalance && generation == snapshot.connectionGeneration && token == nil && modeToken == nil && policyToken == nil && lifetimeToken == nil
        if !supported {
            policyBaseline = nil
            policyStatus.text = NOL10n.text("lifeMode.unsupported")
        }
        let boundaryV2=snapshot.dashboard.info?.capabilities.contains("balance_boundary_v2")==true
        semiOpenRow?.isHidden = !boundaryV2
        for (index,control) in policySwitches.enumerated() { control.isEnabled = ready && policyBaseline != nil && policyBaseline?.revision != UInt32.max && (index != 4 || boundaryV2) }
        if !boundaryV2 { policySwitches[4].isOn=false }
        policyApply.isEnabled = ready && policyBaseline != nil && policyBaseline?.revision != UInt32.max && policyFlags != policyBaseline?.requested.flags
        policyRefresh.isEnabled = ready
    }
    private func confirmPolicy() {
        guard let baseline = policyBaseline,let generation,policyApply.isEnabled else { return }
        let flags = policyFlags
        guard NOBalancePolicyV1.validFlags(flags),(flags & 16)==0 || deviceSession.snapshot.dashboard.info?.capabilities.contains("balance_boundary_v2")==true else { return }
        let alert = UIAlertController(title:NOL10n.text("balance.policy.title"),message:NOL10n.text("balance.policy.confirm"),preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        alert.addAction(UIAlertAction(title:NOL10n.text("binding.confirm"),style:.default) { [weak self] _ in
            Task { @MainActor [weak self] in
                let context = LAContext()
                var error: NSError?
                guard context.canEvaluatePolicy(.deviceOwnerAuthentication,error:&error),
                      (try? await context.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:NOL10n.text("balance.policy.confirm"))) == true else { return }
                guard let self,self.generation==generation,self.policyBaseline==baseline,self.policyApply.isEnabled,self.policyFlags==flags else { return }
                self.runPolicy(.init(flags:flags),baseline:baseline)
            }
        })
        present(alert,animated:true)
    }
    private func runPolicy(_ draft: NOBalancePolicyV1.Settings? = nil,baseline: NOBalancePolicyV1.Status? = nil) {
        let session = deviceSession
        guard token == nil,modeToken == nil,policyToken == nil,lifetimeToken == nil,visible,let generation,generation == session.snapshot.connectionGeneration,session.snapshot.canQueryBalance else { return }
        let id = UUID()
        policyToken = id; policyAttempted = true
        policyStatus.text = NOL10n.text(draft == nil ? "state.loading" : "graphics.applying")
        updatePolicyControls(session.snapshot); updateModeControls(session.snapshot); updateControls(session.snapshot)
        Task { @MainActor [weak self] in
            do {
                let result = try await session.queryBalancePolicy(generation:generation,draft:draft,baseline:baseline)
                guard let self,self.policyToken==id,session.snapshot.connectionGeneration==generation else { return }
                let status = result.status
                self.policyBaseline = status
                for (index,control) in self.policySwitches.enumerated() { control.isOn = (status.requested.flags & (UInt8(1) << index)) != 0 }
                let key: String
                switch result {
                case .conflict: key = "ecology.settings.conflict"
                case .uncertain: self.policyBaseline = nil; key = "ecology.settings.uncertain"
                default: key = status.confirmedApplied ? "ecology.settings.applied" : "ecology.settings.persisted"
                }
                self.policyStatus.text = NOL10n.text(key)
            } catch {
                guard let self,self.policyToken==id,session.snapshot.connectionGeneration==generation else { return }
                self.policyBaseline = nil
                self.policyStatus.text = NOL10n.text(draft == nil ? "ecology.settings.error" : "ecology.settings.uncertain")
            }
            guard let self,self.policyToken==id else { return }
            self.policyToken = nil; self.renderDevice(session.snapshot)
        }
    }


    private var lifetimeDraft: UInt16? {
        guard let text = lifetimeInput.text,let value = UInt16(text.trimmingCharacters(in:.whitespacesAndNewlines)),(1...365).contains(value) else { return nil }
        return value
    }
    private func updateLifetimeControls(_ snapshot: NODeviceSnapshot) {
        let supported = snapshot.details?.lifetimeSupported == true && snapshot.ecologyAuthorized
        if !supported {
            lifetimeBaseline = nil; lifetimeInput.text = nil
            lifetimeStatus.text = NOL10n.text("lifeMode.unsupported")
        }
        let ready = visible && supported && snapshot.canQueryLifetime && generation == snapshot.connectionGeneration && token == nil && modeToken == nil && policyToken == nil && lifetimeToken == nil
        lifetimeInput.isEnabled = ready && lifetimeBaseline != nil && lifetimeBaseline?.revision != UInt32.max
        lifetimeApply.isEnabled = lifetimeInput.isEnabled && lifetimeDraft != nil && lifetimeDraft != lifetimeBaseline?.requested.scale
        lifetimeRefresh.isEnabled = ready
    }
    private func confirmLifetime() {
        guard let baseline = lifetimeBaseline,let generation,let scale = lifetimeDraft,lifetimeApply.isEnabled else { return }
        lifetimeInput.resignFirstResponder()
        let alert = UIAlertController(title:NOL10n.text("lifetime.title"),message:NOL10n.text("lifetime.confirm") + " " + String(scale) + "×",preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        alert.addAction(UIAlertAction(title:NOL10n.text("binding.confirm"),style:.default) { [weak self] _ in
            Task { @MainActor [weak self] in
                let context = LAContext()
                var error: NSError?
                guard context.canEvaluatePolicy(.deviceOwnerAuthentication,error:&error),
                      (try? await context.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:NOL10n.text("lifetime.confirm"))) == true else { return }
                guard let self,self.generation==generation,self.lifetimeBaseline==baseline,self.lifetimeApply.isEnabled,self.lifetimeDraft==scale else { return }
                self.runLifetime(.init(scale:scale),baseline:baseline)
            }
        })
        present(alert,animated:true)
    }
    private func runLifetime(_ draft: NOLifetimeV1.Settings? = nil,baseline: NOLifetimeV1.Status? = nil) {
        let session = deviceSession
        guard token == nil,modeToken == nil,policyToken == nil,lifetimeToken == nil,visible,let generation,generation == session.snapshot.connectionGeneration,session.snapshot.canQueryLifetime else { return }
        let id = UUID()
        lifetimeToken = id; lifetimeAttempted = true
        lifetimeStatus.text = NOL10n.text(draft == nil ? "state.loading" : "graphics.applying")
        updateLifetimeControls(session.snapshot); updateControls(session.snapshot); updateModeControls(session.snapshot); updatePolicyControls(session.snapshot)
        Task { @MainActor [weak self] in
            do {
                let result = try await session.queryLifetime(generation:generation,draft:draft,baseline:baseline)
                guard let self,self.lifetimeToken==id,session.snapshot.connectionGeneration==generation else { return }
                let status = result.status
                self.lifetimeBaseline = status
                self.lifetimeInput.text = String(status.requested.scale)
                let key: String
                switch result {
                case .conflict: key = "ecology.settings.conflict"
                case .uncertain: self.lifetimeBaseline = nil; key = "ecology.settings.uncertain"
                default: key = status.confirmedApplied ? "ecology.settings.applied" : "ecology.settings.persisted"
                }
                self.lifetimeStatus.text = NOL10n.text("lifetime.actual") + ": " + (status.actual.map { String($0) + "×" } ?? "—") + "\n" + NOL10n.text(key)
            } catch {
                guard let self,self.lifetimeToken==id,session.snapshot.connectionGeneration==generation else { return }
                self.lifetimeBaseline = nil
                self.lifetimeStatus.text = NOL10n.text(draft == nil ? "ecology.settings.error" : "ecology.settings.uncertain")
            }
            guard let self,self.lifetimeToken==id else { return }
            self.lifetimeToken = nil; self.renderDevice(session.snapshot)
        }
    }
}
