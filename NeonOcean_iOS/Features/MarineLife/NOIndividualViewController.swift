import UIKit

/// A new query for the selected UUID, independent of the list snapshot. The new
/// snapshot is labeled explicitly; an absent living record does not imply death.
@MainActor
final class NOIndividualViewController: NODeviceAwareViewController {
    private let generation: UUID
    private let uuid: String
    private var value: NOIndividual?
    private var stamp: NOLifeStamp?
    private var available: Bool?
    private var errorKey: String?
    private var loading = false
    private var attempted = false
    private var built = false
    private let body = UIStackView()
    private var creaturePreview: NOAnimatedCreatureImageView?
    private var previewVisual: NOCreatureVisual?
    private var previewSpecies: String?
    private var previewVisible = false
    private lazy var refresh = NOComponents.button(NOL10n.text("life.refresh")) { [weak self] in self?.load() }
    private lazy var lineage = NOComponents.button(NOL10n.text("life.lineage"), symbol: "point.3.connected.trianglepath.dotted") { [weak self] in
        guard let self, self.deviceSession.snapshot.connectionGeneration == self.generation else { return }
        self.navigationController?.pushViewController(NOLineageViewController(deviceSession: self.deviceSession,
            generation: self.generation, uuid: self.uuid, path: []), animated: true)
    }

    init(deviceSession: NODeviceSession, generation: UUID, uuid: String) {
        self.generation = generation; self.uuid = uuid
        super.init(deviceSession: deviceSession)
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("life.individual"))
        heading(NOL10n.text("life.individual"), detail: uuid)
        add(refresh); add(lineage)
        body.axis = .vertical; body.spacing = 12; add(body)
        built = true
        renderDevice(deviceSession.snapshot)
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        previewVisible = true
        creaturePreview?.previewEnabled = true
        creaturePreview?.updateAnimation()
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        previewVisible = false
        creaturePreview?.previewEnabled = false
        creaturePreview?.stopPreview()
    }
    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        let valid = generation == snapshot.connectionGeneration
        if !valid {
            value = nil; stamp = nil; available = nil
            creaturePreview?.stopPreview()
            creaturePreview = nil; previewVisual = nil; previewSpecies = nil
        }
        refresh.isEnabled = valid && snapshot.canQueryLife && !loading
        lineage.isEnabled = valid && !loading && !snapshot.lifeBusy
        if valid && snapshot.canQueryLife && !attempted { load(); return }
        draw(valid: valid)
    }
    private func load() {
        guard !loading, deviceSession.snapshot.canQueryLife, generation == deviceSession.snapshot.connectionGeneration else { return }
        attempted = true; loading = true; errorKey = nil; value = nil; stamp = nil; available = nil
        renderDevice(deviceSession.snapshot)
        let session = deviceSession, generation = generation, uuid = uuid
        Task { [weak self] in
            do {
                let raw = try await session.queryLife(.individual(uuid: uuid), generation: generation)
                let envelope = try NODeviceDecoder.decode(NOLifeRecordEnvelope<NOIndividual>.self, from: raw)
                let stamp = try envelope.stamp()
                if envelope.available { try envelope.record?.validate(id: uuid) }
                guard let self, session.snapshot.connectionGeneration == generation else { return }
                self.value = envelope.available ? envelope.record : nil
                self.stamp = stamp; self.available = envelope.available
            } catch {
                guard let self, session.snapshot.connectionGeneration == generation else { return }
                self.errorKey = NOLifePresentation.error(error)
            }
            guard let self, session.snapshot.connectionGeneration == generation else { return }
            self.loading = false; self.renderDevice(session.snapshot)
        }
    }
    private func draw(valid: Bool) {
        creaturePreview?.stopPreview()
        NOLifePresentation.clear(body)
        func message(_ key: String) { body.addArrangedSubview(NOComponents.label(NOL10n.text(key), secondary: true)) }
        guard valid else { message("life.connectionChanged"); return }
        if loading { message("state.loading"); return }
        if let errorKey { message(errorKey); return }
        if let stamp { body.addArrangedSubview(NOComponents.label(NOLifePresentation.stamp(stamp), secondary: true)) }
        guard let v = value else { message(available == false ? "device.noSnapshot" : available == true ? "life.individualMissing" : "life.loadHint"); return }
        let f = NOLifePresentation.self
        if previewSpecies != v.spec.id || previewVisual != v.visual {
            creaturePreview = NONeonPreview.detail(species:v.spec.id,visual:v.visual)
            previewSpecies = v.spec.id; previewVisual = v.visual
        }
        if let preview = creaturePreview {
            preview.previewEnabled = previewVisible
            body.addArrangedSubview(preview)
            preview.updateAnimation()
        }
        body.addArrangedSubview(NOComponents.card([
            NOComponents.label(v.spec.displayName ?? f.species(v.spec.id), style: .title2),
            f.field("life.sex", f.term("sex", v.sex)), f.field("life.stage", f.term("stage", v.stage)),
            f.field("life.age", f.biologicalAge(v.ageSeconds)), f.field("life.generation", String(v.generation)),
            f.field("life.protected", f.yes(v.protected)), f.field("life.brooding", f.yes(v.brooding)),
            f.field("life.resting", f.yes(v.resting)), f.field("life.action", f.behavior(v.action)),
            f.field("life.diet", v.spec.food.isEmpty ? NOL10n.text("life.none") : v.spec.food.map { f.term("food", $0) }.joined(separator: ", ")),
            f.field("life.school", f.yes(v.spec.school)),
            f.field("life.partner", v.partnerUUID.isEmpty ? NOL10n.text("life.none") : v.partnerUUID)
        ]))
        body.addArrangedSubview(NOComponents.button(NOL10n.text("education.title"),symbol:"book") { [weak self] in
            self?.navigationController?.pushViewController(NOEducationLibrary.page(species:v.spec.id,displayName:v.spec.displayName),animated:true)
        })
        if let science = NOLifeRelationships.scienceCard(species:v.spec.id) {
            body.addArrangedSubview(science)
        }
        if let relationships = NOLifeRelationships.simulationCard(species:v.spec.id,scope:v.relationshipScope) {
            body.addArrangedSubview(relationships)
        }
        let meters: [(String, Double)] = [("life.health",v.health),("life.energy",v.energy),("life.stress",v.stress),("life.satiety",v.satiety)]
        var views: [UIView] = [NOComponents.label(NOL10n.text("life.vitals"), style: .headline)]
        for (key, score) in meters {
            views.append(f.field(key, f.number(score) + "/100"))
            let bar = UIProgressView(progressViewStyle: .default); bar.progress = Float(score / 100)
            views.append(bar)
        }
        if let offset = v.thermalAcclimation {
            views.append(f.field("habitat.acclimation", f.number(offset) + " °C"))
            views.append(NOComponents.label(NOL10n.text("habitat.acclimationHint"),secondary:true))
        }
        body.addArrangedSubview(NOComponents.card(views))
        body.addArrangedSubview(f.genome(v.genome))
        body.addArrangedSubview(NOComponents.card([
            NOComponents.label(NOL10n.text("life.personality"), style: .headline),
            f.field("life.aggression", f.number(v.personality.aggression)),
            f.field("life.territoriality", f.number(v.personality.territoriality)),
            f.field("life.sociability", f.number(v.personality.sociability)),
            f.field("life.parentalCare", f.number(v.personality.parentalCare))
        ]))
        message("life.simulation")
    }
}
