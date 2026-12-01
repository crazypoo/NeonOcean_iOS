import UIKit

/// Full-schema editing using bounded data-only JSON, plus common visual/environment
/// controls. Existing ID stays fixed. The server decides custom vs OTA ownership.
@MainActor
final class NOSceneEditorViewController: NOScenePage {
    private let catalog: NOSceneCatalog
    private let sceneID: String?
    private var revision: UInt32?
    private var source: NOSceneConfig?
    private var attempted = false
    private var built = false
    private let missing = NOComponents.label("",secondary:true)
    private let form = UIStackView()
    private let json = NOScenePresentation.jsonView("")
    private var controls: [UIControl] = []
    private var actions: [UIControl] = []
    private var fields: [String:UITextField] = [:]
    private var switches: [String:UISwitch] = [:]
    private var mode = UISegmentedControl(items:NOSceneSchema.modes.map{NOL10n.text("eco.mode." + $0)})
    private lazy var reload = NOComponents.button(NOL10n.text("scene.reload")) { [weak self] in self?.load() }

    init(deviceSession: NODeviceSession,generation: UUID,catalog: NOSceneCatalog,id: String?) {
        self.catalog = catalog; self.sceneID = id
        super.init(deviceSession:deviceSession); sceneGeneration = generation; sceneWorld=catalog.world
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text(sceneID == nil ? "scene.import" : "scene.editor"))
        heading(NOL10n.text(sceneID == nil ? "scene.import" : "scene.editor"),detail:sceneID.map { id in NOScenePresentation.name(id,fallback:catalog.scenes.first(where:{$0.id == id})?.name) } ?? NOL10n.text("scene.importHint"))
        addProgress(); add(missing)
        if sceneID != nil {
            add(reload)
            form.axis = .vertical; form.spacing = 12; add(form)
        }
        add(NOComponents.label(NOL10n.text("scene.jsonHint"),secondary:true)); add(json)
        if sceneID == nil {
            revision = catalog.revision
            addAction("scene.paste") { [weak self] in
                guard let self,let value = UIPasteboard.general.string,value.utf8.count <= NOTransactionV1.maxCommand else { return }
                self.json.text = value
            }
            addAction("scene.import") { [weak self] in self?.importDraft() }
        } else {
            addAction("scene.applyFields") { [weak self] in self?.applyFields() }
            addAction("scene.applyJSON") { [weak self] in self?.applyJSON() }
            addAction("scene.preview") { [weak self] in self?.sendDraft(preview:true) }
            addAction("scene.cancelPreview") { [weak self] in self?.cancelPreview() }
            if let sceneID,!NOSceneSchema.presets.contains(sceneID) {
                addAction("scene.save") { [weak self] in self?.sendDraft(preview:false) }
            }
            addAction("scene.clone") { [weak self] in self?.clone() }
            addAction("scene.export") { [weak self] in self?.export() }
        }
        built = true; renderDevice(deviceSession.snapshot)
    }
    private func addAction(_ key: String,action: @escaping @MainActor ()->Void) {
        let button = NOComponents.button(NOL10n.text(key),action:action)
        actions.append(button); add(button)
    }
    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        let valid = sceneGeneration == snapshot.connectionGeneration
        if !valid { connectionLost(); revision = nil; source = nil; json.text = ""; NOLifePresentation.clear(form) }
        reload.isEnabled = valid && canRun
        for action in actions { action.isEnabled = canRun && revision != nil }
        for control in controls { control.isEnabled = valid && !running && revision != nil }
        json.isEditable = valid && !running && revision != nil
        if sceneID != nil && canRun && !attempted { load() }
    }
    private func load() {
        guard let sceneID,canRun else { return }
        attempted = true
        revision = nil
        execute(.get(sceneID)) { [weak self] result in
            guard let self,case .detail(let detail) = result else { return }
            self.revision = detail.revision
            self.source = detail.scene
            self.json.text = NOScenePresentation.pretty(detail.scene) ?? ""
            self.rebuild(detail.scene)
            self.missing.text = detail.missingSpecies.isEmpty ? NOL10n.text("scene.resourcesOK") : NOL10n.text("scene.missing") + ": " + detail.missingSpecies.map(NOLifePresentation.species).joined(separator:", ")
        }
    }
    private func rebuild(_ value: NOSceneConfig) {
        NOLifePresentation.clear(form); fields.removeAll(); switches.removeAll(); controls.removeAll()
        func field(_ key: String,_ value: String,numeric: Bool = true) -> UIView {
            let input = NOScenePresentation.textField(value,numeric:numeric)
            fields[key] = input; controls.append(input)
            return NOComponents.card([NOComponents.label(NOL10n.text("scene.field." + key),secondary:true),input])
        }
        func flag(_ key: String,_ value: Bool) -> UIView {
            let input = UISwitch(); input.isOn = value
            switches[key] = input; controls.append(input)
            let row = UIStackView(arrangedSubviews:[NOComponents.label(NOL10n.text("scene.field." + key)),input])
            row.axis = .horizontal; row.alignment = .center; row.spacing = 8
            return row
        }
        form.addArrangedSubview(NOComponents.label(NOL10n.text("scene.fieldsHint"),secondary:true))
        if NOSceneSchema.presets.contains(value.id) {
            form.addArrangedSubview(NOLifePresentation.field("scene.field.name",NOScenePresentation.name(value.id,fallback:value.name)))
        }
        let nameField = field("name",value.name,numeric:false)
        nameField.isHidden = NOSceneSchema.presets.contains(value.id)
        form.addArrangedSubview(nameField)
        form.addArrangedSubview(NOComponents.label(NOL10n.text("scene.visual"),style:.headline))
        form.addArrangedSubview(field("background",value.visual.background,numeric:false))
        for (k,v) in [("glow",value.visual.glow),("brightness",value.visual.brightness),("bubbles",Double(value.visual.bubbles)),("seaweed",Double(value.visual.seaweed)),("scale",Double(value.visual.scale))] {
            form.addArrangedSubview(field(k,v.rounded() == v ? String(Int(v)) : String(v)))
        }
        form.addArrangedSubview(flag("dayNight",value.visual.dayNight))
        for key in NOSceneSchema.expressions { form.addArrangedSubview(flag("expression_" + key,value.visual.expressions.contains(key))) }
        form.addArrangedSubview(NOComponents.label(NOL10n.text("scene.environment"),style:.headline))
        for (key,v) in [("currentX",value.environment.currentX),("currentY",value.environment.currentY),("temperature",value.environment.temperature),("salinity",value.environment.salinity),("aeration",value.environment.aeration),("light",value.environment.light)] {
            form.addArrangedSubview(field(key,String(v)))
        }
        form.addArrangedSubview(NOComponents.label(NOL10n.text("scene.rules"),style:.headline))
        mode.selectedSegmentIndex = NOSceneSchema.modes.firstIndex(of:value.rules.mode) ?? 0
        controls.append(mode); form.addArrangedSubview(mode)
        for (key,v) in [("breeding",value.rules.breeding),("genetics",value.rules.genetics),("predation",value.rules.predation),("lethal",value.rules.lethal),("territory",value.rules.territory),("symbiosis",value.rules.symbiosis),("environment",value.rules.environment)] {
            form.addArrangedSubview(flag(key,v))
        }
        form.addArrangedSubview(NOComponents.label(NOL10n.text("scene.populationHint"),secondary:true))
        if catalog.supportsMicrohabitat {
            form.addArrangedSubview(flag("microhabitat",value.microhabitat != nil))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let substrates = (try? encoder.encode(value.microhabitat?.substrates ?? [])) ?? Data("[]".utf8)
            let shelters = (try? encoder.encode(value.microhabitat?.shelters ?? [])) ?? Data("[]".utf8)
            form.addArrangedSubview(field("microSubstrates",String(decoding:substrates,as:UTF8.self),numeric:false))
            form.addArrangedSubview(field("microShelters",String(decoding:shelters,as:UTF8.self),numeric:false))
        }
    }
    private func draft() throws -> NOSceneConfig {
        let value = try NOScenePresentation.parseConfig(json.text ?? "")
        if let sceneID, value.id != sceneID { throw NOSceneFailure.invalid }
        return value
    }
    private func applyFields() {
        do {
            var value = try draft()
            func str(_ key:String) throws -> String {
                guard let text = fields[key]?.text else { throw NOSceneFailure.invalid }; return text
            }
            func num(_ key:String) throws -> Double {
                guard let v = Double(try str(key)),v.isFinite else { throw NOSceneFailure.invalid }; return v
            }
            func int(_ key:String) throws -> Int {
                guard let v = Int(try str(key)) else { throw NOSceneFailure.invalid }; return v
            }
            func flag(_ key:String) -> Bool { switches[key]?.isOn == true }
            value.name = try str("name")
            value.visual = .init(background:try str("background"),glow:try num("glow"),brightness:try num("brightness"),
                                 bubbles:try int("bubbles"),seaweed:try int("seaweed"),scale:try int("scale"),
                                 dayNight:flag("dayNight"),expressions:NOSceneSchema.expressions.filter{flag("expression_" + $0)})
            value.environment = .init(currentX:try num("currentX"),currentY:try num("currentY"),temperature:try num("temperature"),salinity:try num("salinity"),aeration:try num("aeration"),light:try num("light"))
            guard NOSceneSchema.modes.indices.contains(mode.selectedSegmentIndex) else { throw NOSceneFailure.invalid }
            value.rules = .init(mode:NOSceneSchema.modes[mode.selectedSegmentIndex],breeding:flag("breeding"),genetics:flag("genetics"),predation:flag("predation"),lethal:flag("lethal"),territory:flag("territory"),symbiosis:flag("symbiosis"),environment:flag("environment"))
            if catalog.supportsMicrohabitat {
                if flag("microhabitat") {
                    let decoder = JSONDecoder()
                    let substrates = try decoder.decode([NOSceneConfig.Microhabitat.Substrate].self,from:Data(str("microSubstrates").utf8))
                    let shelters = try decoder.decode([NOSceneConfig.Microhabitat.Shelter].self,from:Data(str("microShelters").utf8))
                    value.microhabitat = .init(substrates:substrates,shelters:shelters)
                    value.schemaVersion = 2
                    if value.ecology == nil { value.ecology = .init(lightFactor:1,currentFactor:1,reefGrowthFactor:1,sedimentTrapFactor:1,vegetationGrowthFactor:1,erosionFactor:1) }
                } else if value.microhabitat != nil || source?.microhabitat != nil {
                    // An explicit empty V2 object clears metadata without omitting the patch key.
                    value.microhabitat = .init()
                }
            }
            try value.validate()
            json.text = NOScenePresentation.pretty(value) ?? ""
            message.text = NOL10n.text("scene.draftUpdated")
        } catch { message.text = NOL10n.text("scene.invalid") }
    }
    private func applyJSON() {
        do { let value = try draft(); rebuild(value); message.text = NOL10n.text("scene.draftUpdated") }
        catch { message.text = NOL10n.text("scene.invalid") }
    }
    private func sendDraft(preview: Bool) {
        do {
            guard let revision,let sceneID else { return }
            var value = try draft()
            guard preview || !NOSceneSchema.presets.contains(sceneID) else { throw NOSceneFailure.invalid }
            if !preview {
                guard value.microhabitat == nil || catalog.supportsMicrohabitat else { throw NOSceneFailure.unsupported }
                if source?.microhabitat != nil && value.microhabitat == nil {
                    guard value.schemaVersion == 2,catalog.supportsMicrohabitat else { throw NOSceneFailure.invalid }
                    value.microhabitat = .init()
                }
            }
            let submitted = value
            let command: NOSceneCommand = preview ? .preview(submitted,revision:revision) : .patch(submitted,revision:revision)
            confirm(preview ? "scene.previewConfirm" : "scene.saveConfirm") { [weak self] in
                self?.execute(command) { [weak self] result in
                    guard let self,case .mutation(let receipt) = result else { return }
                    // A preview increments the server revision, even though the saved scene is unchanged.
                    self.revision = receipt.revision
                    if !preview { self.source = submitted; self.revision = nil }
                    self.message.text = NOL10n.text(preview ? "scene.previewSent" : "scene.savedReload")
                } failed: { [weak self] _ in self?.revision = nil }
            }
        } catch { message.text = NOL10n.text("scene.invalid") }
    }
    private func cancelPreview() {
        guard let revision else { return }
        confirm("scene.cancelConfirm") { [weak self] in
            self?.execute(.cancelPreview(revision:revision)) { [weak self] result in
                if case .mutation(let receipt) = result { self?.revision = receipt.revision }
            } failed: { [weak self] _ in self?.revision = nil }
        }
    }
    private func clone() {
        guard canRun,let sceneID,let revision,revision == catalog.revision,presentedViewController == nil else {
            message.text = NOL10n.text("scene.catalogReload"); return
        }
        let alert = UIAlertController(title:NOL10n.text("scene.clone"),message:NOL10n.text("scene.cloneHint"),preferredStyle:.alert)
        alert.addTextField { $0.placeholder = "my_scene"; $0.autocapitalizationType = .none; $0.autocorrectionType = .no }
        alert.addTextField { $0.placeholder = NOL10n.text("scene.field.name") }
        alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        alert.addAction(UIAlertAction(title:NOL10n.text("binding.confirm"),style:.default) { [weak self,weak alert] _ in
            guard let self,let id = alert?.textFields?.first?.text,let name = alert?.textFields?.last?.text,
                  !self.catalog.scenes.contains(where:{$0.id == id}),NOSceneSchema.id(id),NOSceneSchema.name(name) else {
                self?.message.text = NOL10n.text("scene.invalid"); return
            }
            self.execute(.clone(source:sceneID,newID:id,name:name,revision:revision)) { [weak self] _ in
                self?.revision = nil; self?.message.text = NOL10n.text("scene.catalogReload")
            } failed: { [weak self] _ in self?.revision = nil }
        })
        present(alert,animated:true)
    }
    private func export() {
        guard let sceneID else { return }
        execute(.export(sceneID)) { [weak self] result in
            guard let self,case .detail(let detail) = result,let text = NOScenePresentation.pretty(detail.scene) else { return }
            UIPasteboard.general.string = text
            self.message.text = NOL10n.text("scene.copied")
            if self.revision != detail.revision { self.revision = nil; self.message.text = NOL10n.text("scene.exportChanged") }
        }
    }
    private func importDraft() {
        do {
            guard let revision else { return }
            let value = try draft()
            guard !catalog.scenes.contains(where:{$0.id == value.id}),!NOSceneSchema.presets.contains(value.id) else { throw NOSceneFailure.invalid }
            guard value.microhabitat == nil || catalog.supportsMicrohabitat else { throw NOSceneFailure.unsupported }
            confirm("scene.importConfirm") { [weak self] in
                self?.execute(.importScene(value,revision:revision)) { [weak self] _ in
                    self?.revision = nil; self?.message.text = NOL10n.text("scene.catalogReload")
                } failed: { [weak self] _ in self?.revision = nil }
            }
        } catch { message.text = NOL10n.text("scene.invalid") }
    }
}
