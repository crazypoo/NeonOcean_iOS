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
    private var freshnessTask:Task<Void,Never>?
    private var expectedWorld:NOPopulationWorld?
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
        NotificationCenter.default.addObserver(self, selector: #selector(reduceMotionChanged(_:)), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        built = true
        renderDevice(deviceSession.snapshot)
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        previewVisible = true
        if attempted && !loading { load() }
        freshnessTask?.cancel()
        freshnessTask=Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(15)) } catch { return }
                guard let self,self.previewVisible else { return }
                self.load()
            }
        }
        updatePreviewMotion()
    }
    @objc private func reduceMotionChanged(_ notification: Notification) {
        updatePreviewMotion()
    }
    private func updatePreviewMotion() {
        guard let preview = creaturePreview else { return }
        preview.previewEnabled = previewVisible && !UIAccessibility.isReduceMotionEnabled
        if preview.previewEnabled { preview.updateAnimation() } else { preview.stopPreview() }
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        previewVisible = false
        freshnessTask?.cancel();freshnessTask=nil
        creaturePreview?.previewEnabled = false
        creaturePreview?.stopPreview()
    }
    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        let valid = generation == snapshot.connectionGeneration
        if let expectedWorld, snapshot.dashboard.status?.world != expectedWorld {
            value=nil;stamp=nil;available=nil;attempted=false
            creaturePreview?.stopPreview();creaturePreview=nil;previewVisual=nil;previewSpecies=nil
        }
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
        attempted = true; loading = true; errorKey = nil
        expectedWorld=deviceSession.snapshot.dashboard.status?.world
        renderDevice(deviceSession.snapshot)
        let session = deviceSession, generation = generation, uuid = uuid, world=expectedWorld
        Task { [weak self] in
            do {
                let raw = try await session.queryLife(.individual(uuid: uuid), generation: generation)
                let envelope = try NODeviceDecoder.decode(NOLifeRecordEnvelope<NOIndividual>.self, from: raw)
                let stamp = try envelope.stamp()
                if envelope.available { try envelope.record?.validate(id: uuid) }
                guard let self, session.snapshot.connectionGeneration == generation else { return }
                if let world,session.snapshot.dashboard.status?.world != world || (envelope.available && stamp?.world != world) { throw NOLifeFailure.snapshotChanged }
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
        if loading { message("state.loading"); if value==nil { return } }
        if let errorKey { message(errorKey); if value==nil { return } }
        if let stamp,Date().timeIntervalSince1970-stamp.savedAt>30 { message("life.staleSnapshot") }
        if let stamp { body.addArrangedSubview(NOComponents.label(NOLifePresentation.stamp(stamp), secondary: true)) }
        guard let v = value else { message(available == false ? "device.noSnapshot" : available == true ? "life.individualMissing" : "life.loadHint"); return }
        let f = NOLifePresentation.self
        if previewSpecies != v.spec.id || previewVisual != v.visual {
            creaturePreview = NONeonPreview.detail(species:v.spec.id,visual:v.visual)
            previewSpecies = v.spec.id; previewVisual = v.visual
        }
        if let preview = creaturePreview {
            preview.previewEnabled = previewVisible && !UIAccessibility.isReduceMotionEnabled
            preview.isAccessibilityElement=true
            preview.accessibilityLabel=v.spec.displayName ?? NOLifePresentation.species(v.spec.id)
            body.addArrangedSubview(preview)
            preview.updateAnimation()
        }
        body.addArrangedSubview(NOComponents.card([
            NOComponents.label(v.companionName.flatMap { $0.isEmpty ? nil : $0 } ?? v.spec.displayName ?? f.species(v.spec.id), style: .title2),
            f.field("life.sex", f.term("sex", v.sex)), f.field("life.stage", f.term("stage", v.lifeSummary?.stage ?? v.stage)),
            f.field("life.age", f.biologicalAge(v.ageSeconds)), f.field("life.generation", String(v.generation)),
            f.field("life.protected", f.yes(v.protected)), f.field("life.brooding", f.yes(v.brooding)),
            f.field("life.resting", f.yes(v.resting)), f.field("life.action", f.behavior(v.action)),
            f.field("life.diet", v.spec.food.isEmpty ? NOL10n.text("life.none") : v.spec.food.map { f.term("food", $0) }.joined(separator: ", ")),
            f.field("life.school", f.yes(v.spec.school)),
            f.field("life.partner", v.partnerUUID.isEmpty ? NOL10n.text("life.none") : v.partnerUUID)
        ]))
        if let archive=v.observeV1 {
            body.addArrangedSubview(f.observationArchive(archive))
        }
        if let summary=v.lifeSummary {
            body.addArrangedSubview(NOComponents.card([
                NOComponents.label(NOL10n.text("companion.growth"),style:.headline),
                f.field("companion.ageScale","\(summary.ageScale)×"),
                f.field("companion.reproductionScale",f.number(summary.reproductionScale)+"×"),
                f.field("companion.remaining",f.biologicalAge(summary.remainingLow)+" – "+f.biologicalAge(summary.remainingHigh)),
                f.field("companion.reference",NOL10n.text("companion.reference."+summary.referenceKind)),
                f.field("companion.ageEvidence",NOL10n.text("companion.evidence."+(summary.ageEvidence ?? "unknown"))),
                f.field("companion.temperatureEvidence",NOL10n.text("companion.evidence."+(summary.temperatureEvidence ?? "unknown"))),
                f.field("companion.dietEvidence",NOL10n.text("companion.evidence."+(summary.dietEvidence ?? "unknown"))),
                f.field("companion.dietStage",NOL10n.text("companion.dietStage."+summary.dietStage)),
                f.field("companion.stageStocks",summary.stageFoodStocks.map { $0.isEmpty ? NOL10n.text("life.none") : $0.map { NOL10n.text("balance.stock."+$0) }.joined(separator:", ") } ?? NOL10n.text("life.unknown")),
                f.field("companion.stageHunt",summary.stageHuntAllowed.map(f.yes) ?? NOL10n.text("life.unknown")),
                f.field("companion.milkDependent",summary.milkDependent.map(f.yes) ?? NOL10n.text("life.unknown")),
                f.field("companion.nursingStage",summary.nursingFraction.map { NOL10n.text($0 == 1 ? "companion.nursing.milkOnly" : ($0 > 0 ? "companion.nursing.mixed" : "companion.nursing.independent")) } ?? NOL10n.text("life.unknown")),
                f.field("companion.reproductionStrategy",summary.reproductionStrategy.map { NOL10n.text("companion.reproduction."+$0) } ?? NOL10n.text("life.unknown")),
                f.field("companion.reproductionEvidence",NOL10n.text("companion.evidence."+(summary.reproductionEvidence ?? "unknown"))),
                NOComponents.label(NOL10n.text("companion.estimateHint"),secondary:true)
            ]))
        }
        if let seconds=v.companionSeconds {
            body.addArrangedSubview(NOComponents.card([f.field("companion.time",f.biologicalAge(seconds)),f.field("companion.favorite",f.yes(v.favorite == true)),NOComponents.label(NOL10n.text("companion.timeHint"),secondary:true)]))
        }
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
            bar.isAccessibilityElement = false // The adjacent text already exposes the exact value.
            views.append(bar)
        }
        if let offset = v.thermalAcclimation {
            views.append(f.field("habitat.acclimation", f.number(offset) + " °C"))
            views.append(NOComponents.label(NOL10n.text("habitat.acclimationHint"),secondary:true))
        }
        if let history=v.healthHistory {
            views.append(f.field("companion.recoveredHealth",f.number(history.recovery)))
            for reason in history.damage.keys.sorted() {
                if let amount=history.damage[reason],amount>0 {
                    views.append(f.field("companion.cause."+reason,f.number(amount)))
                }
            }
        }
        body.addArrangedSubview(NOComponents.card(views))
        let showCare = !UserDefaults.standard.bool(forKey:"neonocean.hideCareSuggestions")
        var care:[UIView]=[NOComponents.label(NOL10n.text("companion.care"),style:.headline)]
        if showCare {
            let risk=v.healthHistory?.primaryRisk
            let reason = risk ?? (v.environmentRisk == true ? "environment" : v.satiety<20 ? "starvation" : v.health<70 ? "health" : "stable")
            care.append(NOComponents.label(NOL10n.text("companion.care."+reason),secondary:true))
            care.append(NOComponents.label(NOL10n.text("companion.careHint"),secondary:true))
        }
        care.append(NOComponents.button(NOL10n.text(showCare ? "companion.hideCare" : "companion.showCare")) { [weak self] in
            UserDefaults.standard.set(showCare,forKey:"neonocean.hideCareSuggestions");self?.draw(valid:true)
        })
        body.addArrangedSubview(NOComponents.card(care))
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
