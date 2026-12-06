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
    private var cameraBusy=false
    private var cameraMessage:String?
    private let body = UIStackView()
    private var creaturePreview: NOAnimatedCreatureImageView?
    private var previewVisual: NOCreatureVisual?
    private var previewSpecies: String?
    private var previewVisible = false
    private var freshnessTask:Task<Void,Never>?
    private let expectedWorld:NOPopulationWorld?
    private var invalidated=false
    private var valid:Bool { !invalidated && generation==deviceSession.snapshot.connectionGeneration && expectedWorld==deviceSession.snapshot.dashboard.status?.world }
    private lazy var refresh = NOComponents.button(NOL10n.text("life.refresh")) { [weak self] in self?.load() }
    private lazy var lineage = NOComponents.button(NOL10n.text("life.lineage"), symbol: "point.3.connected.trianglepath.dotted") { [weak self] in
        guard let self, self.valid else { return }
        self.navigationController?.pushViewController(NOLineageViewController(deviceSession: self.deviceSession,
            generation: self.generation, uuid: self.uuid, path: []), animated: true)
    }

    init(deviceSession: NODeviceSession, generation: UUID, uuid: String) {
        self.generation = generation; self.uuid = uuid
        self.expectedWorld=deviceSession.snapshot.dashboard.status?.world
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
        if !valid {
            invalidated=true;cameraMessage=nil;errorKey=nil;loading=false
            freshnessTask?.cancel();freshnessTask=nil
            value = nil; stamp = nil; available = nil
            creaturePreview?.stopPreview()
            creaturePreview = nil; previewVisual = nil; previewSpecies = nil
        }
        refresh.isEnabled = valid && snapshot.canQueryLife && !loading
        lineage.isEnabled = valid && !loading && !snapshot.lifeBusy
        if valid && snapshot.canQueryLife && !attempted { load(); return }
        draw(valid: valid)
    }
    private func followOnDisplay() {
        guard !cameraBusy,valid,deviceSession.snapshot.canQueryScene,deviceSession.snapshot.details?.authorization?.role == .owner else { return }
        cameraBusy=true;cameraMessage=nil
        draw(valid:true)
        Task { [weak self] in
            guard let self else { return }
            defer { self.cameraBusy=false;self.draw(valid:self.valid) }
            do {
                let rendered=try await self.deviceSession.queueObservationCamera(mode:"follow",uuid:self.uuid,generation:self.generation)
                guard self.valid else { return }
                self.cameraMessage=rendered ? "observe.camera.rendered" : "observe.camera.queued"
            } catch {
                if self.valid { self.cameraMessage="observe.camera.unconfirmed" }
            }
        }
    }
    private func load() {
        guard !loading, valid, deviceSession.snapshot.canQueryLife else { return }
        attempted = true; loading = true; errorKey = nil
        renderDevice(deviceSession.snapshot)
        let session = deviceSession, generation = generation, uuid = uuid, world=expectedWorld
        Task { [weak self] in
            do {
                let raw = try await session.queryLife(.individual(uuid: uuid), generation: generation)
                let envelope = try NODeviceDecoder.decode(NOLifeRecordEnvelope<NOIndividual>.self, from: raw)
                let stamp = try envelope.stamp()
                if envelope.available { try envelope.record?.validate(id: uuid) }
                guard let self,self.valid else { return }
                if envelope.available && stamp?.world != world { throw NOLifeFailure.snapshotChanged }
                self.value = envelope.available ? envelope.record : nil
                self.stamp = stamp; self.available = envelope.available
            } catch {
                guard let self,self.valid else { return }
                self.errorKey = NOLifePresentation.error(error)
            }
            guard let self,self.valid else { return }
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
        if deviceSession.snapshot.dashboard.info?.capabilities.contains("product_passport_v1") == true {
            body.addArrangedSubview(NOComponents.button(NOL10n.text("product.passport"), symbol: "person.text.rectangle") { [weak self] in
                guard let self, self.valid else { return }
                self.navigationController?.pushViewController(NOLifePassportViewController(deviceSession: self.deviceSession, generation: self.generation, uuid: self.uuid), animated: true)
            })
        }
        if deviceSession.snapshot.dashboard.info?.capabilities.contains("intelligence_explain_v1") == true {
            body.addArrangedSubview(NOComponents.button(NOL10n.text("intelligence.explain"), symbol: "brain.head.profile") { [weak self] in
                guard let self, self.valid else { return }
                self.navigationController?.pushViewController(NOIntelligenceExplainViewController(deviceSession: self.deviceSession, generation: self.generation, uuid: self.uuid), animated: true)
            })
        }
        if deviceSession.snapshot.details?.authorization?.role == .owner,
           deviceSession.snapshot.dashboard.info?.capabilities.contains("observe_camera_v1")==true {
            let follow=NOComponents.button(NOL10n.text("observe.camera.follow"),symbol:"eye") { [weak self] in self?.followOnDisplay() }
            follow.isEnabled = !cameraBusy && deviceSession.snapshot.canQueryScene
            follow.accessibilityHint=NOL10n.text("observe.camera.hint")
            body.addArrangedSubview(follow)
            if let cameraMessage { body.addArrangedSubview(NOComponents.label(NOL10n.text(cameraMessage),secondary:true)) }
        }
        if let archive=v.observeV1 {
            body.addArrangedSubview(f.observationArchive(archive))
        }
        if deviceSession.snapshot.dashboard.info?.capabilities.contains("observe_history_v1")==true {
            body.addArrangedSubview(NOComponents.button(NOL10n.text("observe.history.title"),symbol:"clock") { [weak self] in
                guard let self else { return }
                self.navigationController?.pushViewController(NOObserveHistoryViewController(deviceSession:self.deviceSession,generation:self.generation,uuid:self.uuid),animated:true)
            })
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


/// Paged retained records, not a new biological timeline or an album of
/// fabricated images. A changed snapshot requires an explicit restart.
@MainActor
final class NOObserveHistoryViewController:NODeviceAwareViewController {
    private let generation:UUID
    private let uuid:String
    private let expectedWorld:NOPopulationWorld?
    private let rows=UIStackView()
    private var kind="all"
    private var calendarTimezone:String?
    private var stamp:NOLifeStamp?
    private var page:NOObserveHistoryPage?
    private var busy=false
    private var invalidated=false
    private var built=false
    private var errorKey:String?
    private var filters:[String] { ["all"]+NOObserveArchive.kinds.sorted() }
    init(deviceSession:NODeviceSession,generation:UUID,uuid:String) {
        self.generation=generation;self.uuid=uuid
        self.expectedWorld=deviceSession.snapshot.dashboard.status?.world
        super.init(deviceSession:deviceSession)
    }
    required init?(coder:NSCoder) { nil }
    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("observe.history.title"))
        heading(NOL10n.text("observe.history.title"),detail:NOL10n.text("observe.history.hint"))
        rows.axis = .vertical;rows.spacing=12
        add(rows)
        built=true
        draw()
        load(offset:0,reset:true)
    }
    private var valid:Bool {
        !invalidated && deviceSession.snapshot.connectionGeneration==generation &&
        deviceSession.snapshot.dashboard.status?.world==expectedWorld
    }
    override func renderDevice(_ snapshot:NODeviceSnapshot) {
        super.renderDevice(snapshot)
        if !valid {
            invalidated=true
            page=nil;stamp=nil;errorKey=nil
        }
        if built { draw() }
    }
    private func titleFor(_ value:String)->String {
        value=="all" ? NOL10n.text("observe.history.all") : NOL10n.text("observe.archive.event."+String(value.dropFirst("creature.life.".count)))
    }
    private func chooseKind() {
        guard valid,!busy else { return }
        let sheet=UIAlertController(title:NOL10n.text("observe.history.filter"),message:nil,preferredStyle:.actionSheet)
        for value in filters {
            sheet.addAction(UIAlertAction(title:titleFor(value),style:.default) { [weak self] _ in
                guard let self,self.valid,!self.busy else { return }
                self.kind=value;self.load(offset:0,reset:true)
            })
        }
        sheet.addAction(UIAlertAction(title:NOL10n.text("common.cancel"),style:.cancel))
        sheet.popoverPresentationController?.sourceView=view
        sheet.popoverPresentationController?.sourceRect=CGRect(x:view.bounds.midX,y:view.bounds.midY,width:1,height:1)
        present(sheet,animated:true)
    }
    private func load(offset:Int,reset:Bool) {
        guard valid,!busy,deviceSession.snapshot.canQueryLife else { return }
        if reset {
            stamp=nil;page=nil
            calendarTimezone=deviceSession.snapshot.dashboard.info?.capabilities.contains("observe_calendar_zone_v1")==true ? TimeZone.current.identifier : nil
        }
        busy=true;errorKey=nil
        let session=deviceSession,generation=generation,world=expectedWorld,uuid=uuid,kind=kind,sid=stamp?.id,zone=calendarTimezone
        draw()
        Task { [weak self] in
            defer {
                if let self { self.busy=false;self.draw() }
            }
            do {
                let raw=try await session.queryLife(.observeHistory(uuid:uuid,world:world,snapshotId:sid,offset:offset,limit:12,kind:kind,timezone:zone),generation:generation)
                let incoming=try NODeviceDecoder.decode(NOObserveHistoryPage.self,from:raw)
                let incomingStamp=try incoming.validate(uuid:uuid,world:world,kind:kind,snapshot:sid,offset:offset,limit:12,timezone:zone ?? "UTC")
                guard let self,self.valid,self.kind==kind else { return }
                self.page=incoming;self.stamp=incomingStamp
            } catch {
                guard let self,self.valid else { return }
                self.errorKey=NOLifePresentation.error(error)
                if error as? NOLifeFailure == .snapshotChanged { self.page=nil;self.stamp=nil }
            }
        }
    }
    override func contentScrollViewDidApproachBottom() {
        guard valid,!busy,let next=page?.nextOffset else { return }
        load(offset:next,reset:false)
    }
    private func draw() {
        NOLifePresentation.clear(rows)
        guard valid else {
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("life.connectionChanged"),secondary:true));return
        }
        let filter=NOComponents.button(NOL10n.text("observe.history.filter")+" · "+titleFor(kind),symbol:"line.3.horizontal.decrease.circle") { [weak self] in self?.chooseKind() }
        filter.isEnabled = !busy;rows.addArrangedSubview(filter)
        let refresh=NOComponents.button(NOL10n.text("life.refresh")) { [weak self] in self?.load(offset:0,reset:true) }
        refresh.isEnabled = !busy && deviceSession.snapshot.canQueryLife;rows.addArrangedSubview(refresh)
        if busy { rows.addArrangedSubview(NOComponents.label(NOL10n.text("state.loading"),secondary:true)) }
        if let errorKey { rows.addArrangedSubview(NOComponents.label(NOL10n.text(errorKey),secondary:true)) }
        guard let page,let stamp,let windows=page.simulationWindows,let offset=page.offset,let total=page.total,let events=page.events else { return }
        let f=NOLifePresentation.self
        rows.addArrangedSubview(NOComponents.label(f.stamp(stamp),secondary:true))
        rows.addArrangedSubview(NOComponents.label(NOL10n.text("observe.history.windows"),style:.headline))
        for days in ["1","7","30"] {
            rows.addArrangedSubview(f.field("observe.history.days."+days,String(windows[days] ?? 0)))
        }
        if let calendar=page.recordedCalendar {
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("observe.calendar.zoneTitle")+" · "+calendar.timezone,style:.headline))
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("observe.calendar.zoneHint"),secondary:true))
            for period in ["day","week","month"] {
                rows.addArrangedSubview(f.field("observe.calendar.zone."+period,String(calendar.counts[period] ?? 0)))
            }
            rows.addArrangedSubview(f.field("observe.calendar.unknown",String(calendar.unknown)))
        }
        if let calendar=page.occurrenceCalendar {
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("observe.occurrence.title")+" · "+calendar.timezone,style:.headline))
            rows.addArrangedSubview(NOComponents.label(NOL10n.text("observe.occurrence.hint"),secondary:true))
            for period in ["day","week","month"] {
                rows.addArrangedSubview(f.field("observe.calendar.zone."+period,String(calendar.counts[period] ?? 0)))
            }
            rows.addArrangedSubview(f.field("observe.calendar.unknown",String(calendar.unknown)))
        }
        rows.addArrangedSubview(NOComponents.label(NOL10n.text("life.loaded")+" "+String(offset+events.count)+"/"+String(total),secondary:true))
        if events.isEmpty { rows.addArrangedSubview(NOComponents.label(NOL10n.text("observe.archive.empty"),secondary:true)) }
        for event in events {
            rows.addArrangedSubview(f.field("observe.archive.event."+String(event.kind.dropFirst("creature.life.".count)),f.age(event.lifeTime)))
            if let time=event.occurredAt {
                rows.addArrangedSubview(f.field("observe.occurrence.time",Date(timeIntervalSince1970:time).formatted(date:.abbreviated,time:.standard)))
            } else if page.occurrenceCalendar != nil {
                rows.addArrangedSubview(NOComponents.label(NOL10n.text("observe.occurrence.unknown"),secondary:true))
            }
            if let time=event.recordedAt {
                rows.addArrangedSubview(f.field("observe.calendar.recorded",Date(timeIntervalSince1970:time).formatted(date:.abbreviated,time:.standard)))
            } else if page.recordedCalendar != nil {
                rows.addArrangedSubview(NOComponents.label(NOL10n.text("observe.calendar.missing"),secondary:true))
            }
        }
        if offset>0 {
            let previous=NOComponents.button(NOL10n.text("life.previous")) { [weak self] in self?.load(offset:max(0,offset-12),reset:false) }
            previous.isEnabled = !busy && deviceSession.snapshot.canQueryLife;rows.addArrangedSubview(previous)
        }
        if let next=page.nextOffset {
            let more=NOComponents.button(NOL10n.text("life.more")) { [weak self] in self?.load(offset:next,reset:false) }
            more.isEnabled = !busy && deviceSession.snapshot.canQueryLife;rows.addArrangedSubview(more)
        }
    }
}
