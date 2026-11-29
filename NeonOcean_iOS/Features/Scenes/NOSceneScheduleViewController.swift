import UIKit

@MainActor
final class NOSceneScheduleViewController: NOScenePage {
    private let catalog: NOSceneCatalog
    private var entries: [NOSceneScheduleEntry]
    private var revision: UInt32?
    private let body = UIStackView()
    private let time = NOScenePresentation.textField("07:00")
    private var selected = 0
    private let chosen = NOComponents.label("",secondary:true)
    private var built = false
    private lazy var choose = NOComponents.button(NOL10n.text("scene.choose")) { [weak self] in self?.chooseScene() }
    private lazy var insert = NOComponents.button(NOL10n.text("scene.scheduleAdd")) { [weak self] in self?.insertEntry() }
    private lazy var commit = NOComponents.button(NOL10n.text("scene.scheduleSave")) { [weak self] in self?.save() }
    private lazy var clear = NOComponents.button(NOL10n.text("scene.scheduleClear")) { [weak self] in self?.entries = []; self?.draw() }

    init(deviceSession: NODeviceSession,generation: UUID,catalog: NOSceneCatalog) {
        self.catalog = catalog; entries = catalog.schedule; revision = catalog.revision
        super.init(deviceSession:deviceSession); sceneGeneration = generation; sceneWorld=catalog.world
    }
    required init?(coder:NSCoder) { nil }
    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("scene.schedule"))
        heading(NOL10n.text("scene.schedule"),detail:NOL10n.text("scene.scheduleHint"))
        addProgress(); add(time); add(chosen); add(choose); add(insert)
        body.axis = .vertical; body.spacing = 12; add(body); add(clear); add(commit)
        built = true; renderDevice(deviceSession.snapshot)
    }
    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        if sceneGeneration != snapshot.connectionGeneration { connectionLost(); revision = nil; entries = [] }
        draw()
    }
    private func draw() {
        let enabled = canRun && revision != nil
        choose.isEnabled = enabled && !catalog.scenes.isEmpty; insert.isEnabled = choose.isEnabled && entries.count < 24
        clear.isEnabled = enabled; commit.isEnabled = enabled; time.isEnabled = enabled
        chosen.text = catalog.scenes.indices.contains(selected) ? NOScenePresentation.name(catalog.scenes[selected].id,fallback:catalog.scenes[selected].name) : "—"
        NOLifePresentation.clear(body)
        for item in entries.sorted(by:{$0.minute < $1.minute}) {
            let button = NOComponents.button(NOL10n.text("scene.remove")) { [weak self] in
                self?.entries.removeAll(where:{$0.minute == item.minute}); self?.draw()
            }
            button.isEnabled = enabled
            body.addArrangedSubview(NOComponents.card([NOComponents.label(NOScenePresentation.time(item.minute) + " · " + NOScenePresentation.name(item.id,fallback:catalog.scenes.first(where:{$0.id == item.id})?.name)),button]))
        }
    }
    private func chooseScene() {
        guard canRun,presentedViewController == nil else { return }
        // Bounded native picker rather than hundreds of UIAlertActions.
        let picker = NOSceneChoiceController(entries:catalog.scenes,selected:selected) { [weak self] index in
            self?.selected = index; self?.draw()
        }
        NOComponents.sheet(from:self,content:picker)
    }
    private func insertEntry() {
        guard canRun,catalog.scenes.indices.contains(selected),entries.count < 24 else { return }
        let parts = (time.text ?? "").split(separator:":",omittingEmptySubsequences:false)
        guard parts.count == 2,let h = Int(parts[0]),let m = Int(parts[1]),(0..<24).contains(h),(0..<60).contains(m),
              !entries.contains(where:{$0.minute == h*60+m}) else { message.text = NOL10n.text("scene.invalid"); return }
        entries.append(.init(minute:h*60+m,id:catalog.scenes[selected].id)); draw()
    }
    private func save() {
        do {
            guard let revision else { return }
            try NOSceneCatalog.validateSchedule(entries,catalog:Set(catalog.scenes.map(\.id)))
            let command = NOSceneCommand.schedule(entries,revision:revision)
            confirm("scene.scheduleConfirm") { [weak self] in
                self?.execute(command) { [weak self] _ in self?.revision = nil; self?.message.text = NOL10n.text("scene.catalogReload") }
                    failed: { [weak self] _ in self?.revision = nil }
            }
        } catch { message.text = NOL10n.text("scene.invalid") }
    }
}
@MainActor
private final class NOSceneChoiceController: NOBaseViewController, UIPickerViewDataSource, UIPickerViewDelegate {
    private let entries: [NOSceneEntry]
    private let selected: Int
    private let choose: @MainActor (Int)->Void
    private let picker = UIPickerView()
    init(entries:[NOSceneEntry],selected:Int,choose:@escaping @MainActor (Int)->Void) {
        self.entries = entries; self.selected = selected; self.choose = choose
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder:NSCoder) { nil }
    override func viewDidLoad() {
        super.viewDidLoad()
        heading(NOL10n.text("scene.choose"))
        picker.delegate = self; picker.dataSource = self
        picker.heightAnchor.constraint(equalToConstant:216).isActive = true
        add(picker)
        if entries.indices.contains(selected) { picker.selectRow(selected,inComponent:0,animated:false) }
        add(NOComponents.button(NOL10n.text("binding.confirm")) { [weak self] in
            guard let self else { return }
            let index = self.picker.selectedRow(inComponent:0)
            if self.entries.indices.contains(index) { self.choose(index) }
            self.dismiss(animated:true)
        })
        add(NOComponents.button(NOL10n.text("common.close")) { [weak self] in self?.dismiss(animated:true) })
    }
    func numberOfComponents(in pickerView:UIPickerView)->Int { 1 }
    func pickerView(_ pickerView:UIPickerView,numberOfRowsInComponent component:Int)->Int { entries.count }
    func pickerView(_ pickerView:UIPickerView,titleForRow row:Int,forComponent component:Int)->String? { entries.indices.contains(row) ? NOScenePresentation.name(entries[row].id,fallback:entries[row].name) : nil }
}
