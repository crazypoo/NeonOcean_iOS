import UIKit

@MainActor
final class NOScenesViewController: NOScenePage {
    private var catalog: NOSceneCatalog?
    private var attempted = false
    private var built = false
    private var offset = 0
    private let body = UIStackView()
    private lazy var reload = NOComponents.button(NOL10n.text("scene.reload"),symbol:"arrow.clockwise") { [weak self] in self?.load() }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("tab.scenes"))
        heading(NOL10n.text("scenes.heading"),detail:NOL10n.text("scene.hint"))
        addDeviceStatus(); addProgress(); add(reload)
        body.axis = .vertical; body.spacing = 12; add(body)
        built = true; renderDevice(deviceSession.snapshot)
    }
    override func viewWillAppear(_ animated: Bool) {
        attempted = false
        // Child pages may have committed a revision; never keep using the old catalog.
        catalog = nil; offset = 0
        super.viewWillAppear(animated)
    }
    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        if sceneGeneration != snapshot.connectionGeneration {
            if sceneGeneration != nil { connectionLost() }
            sceneGeneration = snapshot.connectionGeneration; catalog = nil; attempted = false; offset = 0
        }
        reload.isEnabled = canRun
        if visible && canRun && !attempted { load(); return }
        draw(snapshot)
    }
    private func load() {
        attempted = true
        catalog = nil; offset = 0
        execute(.list) { [weak self] result in
            if case .catalog(let value) = result { self?.catalog = value }
        }
    }
    private func mutate(_ command: NOSceneCommand, confirmation: String, destructive: Bool = false) {
        confirm(confirmation,destructive:destructive) { [weak self] in
            guard let self else { return }
            self.execute(command) { [weak self] _ in self?.catalog = nil } failed: { [weak self] _ in self?.catalog = nil }
        }
    }
    private func draw(_ snapshot: NODeviceSnapshot) {
        NOLifePresentation.clear(body)
        guard snapshot.sceneAuthorized else {
            body.addArrangedSubview(NOComponents.label(NOL10n.text(snapshot.phase == .ready ? "scene.owner" : "state.connectFirst"),secondary:true)); return
        }
        guard let catalog,let generation = sceneGeneration else {
            body.addArrangedSubview(NOComponents.label(NOL10n.text("scene.reloadHint"),secondary:true)); return
        }
        let f = NOLifePresentation.self
        body.addArrangedSubview(NOComponents.card([
            f.field("scene.revision",String(catalog.revision)),
            f.field("scene.configured",NOScenePresentation.name(catalog.active,fallback:catalog.scenes.first(where:{$0.id == catalog.active})?.name)),
            f.field("scene.actual",snapshot.dashboard.status?.scene.map { id in NOScenePresentation.name(id,fallback:catalog.scenes.first(where:{$0.id == id})?.name) } ?? "—"),
            NOComponents.label(NOL10n.text("scene.actualHint"),secondary:true)
        ]))
        body.addArrangedSubview(f.field("scene.catalogCount",String(catalog.scenes.count)))
        for item in catalog.scenes.dropFirst(offset).prefix(20) {
            let detail = item.id + "\n" + NOL10n.text(NOSceneSchema.presets.contains(item.id) ? "scene.builtin" : "scene.sourceUnknown")
            let row = NOComponents.row(title:NOScenePresentation.name(item.id,fallback:item.name),detail:detail,symbol:"water.waves") { [weak self] in
                guard let self,self.canRun else { return }
                self.navigationController?.pushViewController(NOSceneEditorViewController(deviceSession:self.deviceSession,generation:generation,catalog:catalog,id:item.id),animated:true)
            }
            let activate = NOComponents.button(NOL10n.text("scene.activate")) { [weak self] in
                self?.mutate(.activate(item.id,revision:catalog.revision),confirmation:"scene.activateConfirm")
            }
            var views: [UIView] = [row,activate]
            if !NOSceneSchema.presets.contains(item.id),item.id != catalog.active,!catalog.schedule.contains(where:{$0.id == item.id}) {
                views.append(NOComponents.button(NOL10n.text("scene.delete")) { [weak self] in
                    self?.mutate(.delete(item.id,revision:catalog.revision),confirmation:"scene.deleteConfirm",destructive:true)
                })
            }
            let card = NOComponents.card(views); card.isUserInteractionEnabled = canRun
            card.alpha = canRun ? 1 : 0.55
            body.addArrangedSubview(card)
        }
        if offset > 0 {
            let previous = NOComponents.button(NOL10n.text("life.previous")) { [weak self] in
                guard let self else { return }; self.offset = max(0,self.offset-20); self.draw(self.deviceSession.snapshot)
            }
            previous.isEnabled = canRun; body.addArrangedSubview(previous)
        }
        if offset + 20 < catalog.scenes.count {
            let next = NOComponents.button(NOL10n.text("eco.nextLocal")) { [weak self] in
                guard let self else { return }; self.offset += 20; self.draw(self.deviceSession.snapshot)
            }
            next.isEnabled = canRun; body.addArrangedSubview(next)
        }
        let schedule = NOComponents.button(NOL10n.text("scene.schedule") + " · \(catalog.schedule.count)") { [weak self] in
            guard let self,self.canRun else { return }
            self.navigationController?.pushViewController(NOSceneScheduleViewController(deviceSession:self.deviceSession,generation:generation,catalog:catalog),animated:true)
        }
        schedule.isEnabled = canRun; body.addArrangedSubview(schedule)
        let importButton = NOComponents.button(NOL10n.text("scene.import")) { [weak self] in
            guard let self,self.canRun else { return }
            self.navigationController?.pushViewController(NOSceneEditorViewController(deviceSession:self.deviceSession,generation:generation,catalog:catalog,id:nil),animated:true)
        }
        importButton.isEnabled = canRun; body.addArrangedSubview(importButton)
        let cancel = NOComponents.button(NOL10n.text("scene.cancelPreview")) { [weak self] in
            self?.mutate(.cancelPreview(revision:catalog.revision),confirmation:"scene.cancelConfirm")
        }
        cancel.isEnabled = canRun; body.addArrangedSubview(cancel)
    }
}
