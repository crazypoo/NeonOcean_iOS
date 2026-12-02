import UIKit
import LocalAuthentication
import PToolsTheme

/// Independent status query; does not implicitly request diagnostics or poll the radio.
@MainActor
final class NOEcologyViewController: NODeviceAwareViewController {
    private let body = UIStackView()
    private let summary = NOComponents.label("", secondary: true)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var generation: UUID?
    private var requestID: UUID?
    private var value: NODeviceStatus?
    private var errorKey: String?
    private var loading = false
    private var attempted = false
    private var built = false
    private var visible = false
    private var observedWorld:NOPopulationWorld?
    private var freshnessTask: Task<Void,Never>?
    private lazy var refresh = NOComponents.button(NOL10n.text("life.refresh"), symbol: "arrow.clockwise") { [weak self] in self?.load() }
    private var links: [UIView] = []
    private lazy var settingsButton = NOComponents.button(NOL10n.text("ecology.settings.title"),symbol:"slider.horizontal.3") { [weak self] in
        guard let self,self.deviceSession.snapshot.ecologyAuthorized else { return }
        self.navigationController?.pushViewController(NOEcologySettingsViewController(deviceSession:self.deviceSession),animated:true)
    }
    private lazy var populationButton = NOComponents.button(NOL10n.text("population.title"),symbol:"plus.minus") { [weak self] in
        guard let self,self.deviceSession.snapshot.sceneAuthorized else { return }
        self.navigationController?.pushViewController(NOPopulationViewController(deviceSession:self.deviceSession),animated:true)
    }

//    deinit { freshnessTask?.cancel() }
    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("eco.title"))
        heading(NOL10n.text("eco.title"), detail: NOL10n.text("eco.hint"))
        addDeviceStatus()
        add(summary); add(refresh); add(spinner)
        body.axis = .vertical; body.spacing = 12; add(body)
        let events = NOComponents.row(title: NOL10n.text("eco.events"), detail: NOL10n.text("eco.eventsHint"), symbol: "clock.arrow.circlepath") { [weak self] in
            self?.open(NOLifeEvent.self)
        }
        let territories = NOComponents.row(title: NOL10n.text("eco.territories"), detail: NOL10n.text("eco.territoriesHint"), symbol: "map") { [weak self] in
            self?.open(NOTerritoryRecord.self)
        }
        let relations = NOComponents.row(title: NOL10n.text("eco.relations"), detail: NOL10n.text("eco.relationsHint"), symbol: "person.2") { [weak self] in
            self?.open(NOSocialRecord.self)
        }
        links = [events,territories,relations]
        add(NOComponents.card(links)); add(settingsButton); add(populationButton)
        built = true
        renderDevice(deviceSession.snapshot)
    }
    override func viewWillAppear(_ animated: Bool) {
        visible = true
        super.viewWillAppear(animated)
        freshnessTask?.cancel()
        freshnessTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                guard let self else { return }
                self.updateStamp()
                if self.value?.freshness() != .recent { self.load() }
            }
        }
    }
    override func viewWillDisappear(_ animated: Bool) {
        visible = false
        freshnessTask?.cancel(); freshnessTask = nil
        super.viewWillDisappear(animated)
    }
    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        if generation != snapshot.connectionGeneration || observedWorld != snapshot.dashboard.status?.world {
            observedWorld=snapshot.dashboard.status?.world
            generation = snapshot.connectionGeneration
            requestID = nil; loading = false; attempted = false; value = nil; errorKey = nil
        }
        if visible && snapshot.canQueryLife && !attempted { load(); return }
        draw(snapshot)
    }
    private func load() {
        guard visible, !loading, let generation, deviceSession.snapshot.canQueryLife else { return }
        attempted = true; loading = true; errorKey = nil
        let token = UUID()
        requestID = token
        let session = deviceSession
        draw(session.snapshot)
        Task { [weak self] in
            do {
                let raw = try await session.queryLife(.status, generation: generation)
                let data = try NODeviceDecoder.decode(NODeviceStatus.self, from: raw)
                try data.validate()
                if data.available {
                    _ = try NOLifeStamp(id:data.snapshotId,savedAt:data.savedAt,recovered:data.recovered,worldId:data.worldId,worldEpoch:data.worldEpoch)
                    if let world=session.snapshot.dashboard.status?.world,data.world != world { throw NOLifeFailure.snapshotChanged }
                }
                guard let self, self.current(token,generation) else { return }
                self.value = data
            } catch {
                guard let self, self.current(token,generation) else { return }
                self.errorKey = NOLifePresentation.error(error)
            }
            guard let self, self.current(token,generation) else { return }
            self.loading = false; self.requestID = nil; self.draw(session.snapshot)
        }
    }
    private func current(_ token: UUID, _ generation: UUID) -> Bool {
        requestID == token && self.generation == generation && deviceSession.snapshot.connectionGeneration == generation
    }
    private func open<Row: NOEcologyRow>(_ type: Row.Type) {
        guard let generation, deviceSession.snapshot.connectionGeneration == generation else { return }
        navigationController?.pushViewController(NOEcologyCollectionViewController<Row>(deviceSession:deviceSession,generation:generation),animated:true)
    }
    private func updateStamp() {
        if let v = value, v.available,
           let stamp = try? NOLifeStamp(id:v.snapshotId,savedAt:v.savedAt,recovered:v.recovered,worldId:v.worldId,worldEpoch:v.worldEpoch) {
            summary.text = NOLifePresentation.stamp(stamp)
        } else {
            summary.text = NOL10n.text(value?.available == false ? "device.noSnapshot" : generation == nil ? "dashboard.unavailable" : "life.loadHint")
        }
    }
    private func draw(_ snapshot: NODeviceSnapshot) {
        updateStamp()
        refresh.isEnabled = snapshot.canQueryLife && !loading
        settingsButton.isEnabled = snapshot.ecologyAuthorized && !loading
        populationButton.isEnabled = snapshot.sceneAuthorized && snapshot.details?.authorization?.role == .owner
        let capable = snapshot.phase == .ready && snapshot.details?.capabilities.contains(.device) == true
        for (index, collection) in NOEcologyCollection.allCases.enumerated() {
            links[index].isUserInteractionEnabled = capable && !loading && (snapshot.dashboard.info?.capabilities.contains(collection.rawValue) ?? true)
            links[index].alpha = links[index].isUserInteractionEnabled ? 1 : 0.45
        }
        if loading { spinner.startAnimating() } else { spinner.stopAnimating() }
        spinner.isHidden = !loading
        NOLifePresentation.clear(body)
        if let errorKey {
            body.addArrangedSubview(NOComponents.label(NOL10n.text(errorKey),secondary:true))
            if value?.available == true { body.addArrangedSubview(NOComponents.label(NOL10n.text("device.previousData"),secondary:true)) }
        }
        guard let v = value, v.available else { return }
        let f = NOLifePresentation.self
        func count(_ key: String, _ number: Int?) -> UILabel { f.field(key,number.map { String($0) } ?? "—") }
        let mode = v.mode ?? ""
        let modeKey = "eco.mode." + mode
        let localized = NOL10n.text(modeKey)
        let modeName = localized == modeKey ? mode : localized
        let descKey = modeKey + ".hint"
        let hint = NOL10n.text(descKey)
        var modeViews: [UIView] = [
            NOComponents.label(NOL10n.text("device.mode"),style:.headline),
            f.field("device.mode",modeName),
            f.field("device.timeScale",v.timeScale.map(f.number) ?? "—"),
            f.field("device.scene",v.scene.map { NOScenePresentation.name($0) } ?? "—")
        ]
        if let region=v.regionalEnvironment {
            modeViews.append(f.field("foodweb.region",NOL10n.text("worlds.biome."+region.biomeId)))
            modeViews.append(f.field("habitat.temperature",f.number(region.temperature)+" °C"))
        }
        if let slots=v.availableSlots { modeViews.append(count("population.capacity",slots)) }
        if let reserved=v.reservedPopulation { modeViews.append(count("population.reserved",reserved)) }
        if let oxygen=v.oxygen { modeViews.append(f.field("device.oxygen",f.number(oxygen)+"/100")) }
        if hint != descKey { modeViews.append(NOComponents.label(hint,secondary:true)) }
        body.addArrangedSubview(NOComponents.card(modeViews))
        body.addArrangedSubview(NOComponents.card([
            NOComponents.label(NOL10n.text("eco.lifeCounters"),style:.headline),
            count("device.population",v.population), count("device.births",v.births), count("device.deaths",v.deaths),
            count("device.mutations",v.mutations), count("device.broods",v.broods),
            count("device.territories",v.territories), count("device.relations",v.relations)
        ]))
        var meters: [UIView] = [NOComponents.label(NOL10n.text("dashboard.ecology"),style:.headline)]
        for (key,score) in [("device.oxygen",v.oxygen),("device.quality",v.quality),("device.nutrients",v.nutrients)] {
            guard let score else { continue }
            meters.append(f.field(key,f.number(score) + "/100"))
            let bar = UIProgressView(progressViewStyle:.default)
            bar.progress = Float(score / 100)
            bar.progressTintColor = NOTheme.color(.accent)
            meters.append(bar)
        }
        meters.append(NOComponents.label(NOL10n.text("device.simulatedScores"),secondary:true))
        body.addArrangedSubview(NOComponents.card(meters))
        if let habitat = v.regionalEnvironment { drawHabitat(habitat) }
        if let balance = v.balance { drawBalance(balance) }
    }
    private func drawHabitat(_ value: NORegionalEnvironment) {
        let f=NOLifePresentation.self
        var rows:[UIView]=[NOComponents.label(NOL10n.text("habitat.title"),style:.headline),NOComponents.label(NOL10n.text("habitat.hint"),secondary:true)]
        rows.append(f.field("foodweb.region",NOL10n.text("worlds.biome."+value.biomeId)))
        rows.append(f.field("habitat.temperature",f.number(value.temperature)+" °C"))
        rows.append(f.field("habitat.salinity",f.number(value.salinity)+" PSU"))
        rows.append(f.field("habitat.light",f.number(value.light*100)+"%"))
        if let ph=value.phProxy { rows.append(f.field("habitat.phProxy",f.number(ph))) }
        if let x=value.currentX,let y=value.currentY { rows.append(f.field("habitat.current",f.number(x)+", "+f.number(y)+" px/s")) }
        rows.append(f.field("habitat.ice",f.number(value.seaIce*100)+"%"))
        rows.append(f.field("habitat.daylight",f.number(value.daylight*100)+"%"))
        rows.append(f.field("habitat.seasonal",f.number(value.seasonal)))
        rows.append(f.field("habitat.clock",f.number(value.clock/3600)+" h"))
        rows.append(f.field("habitat.surface",NOL10n.text(value.surfaceAccess ? "habitat.yes":"habitat.no")))
        rows.append(f.field("habitat.migration",NOL10n.text(value.migrationWindow ? "habitat.yes":"habitat.no")))
        rows.append(f.field("habitat.migrationWindows",String(value.migrationWindows)))
        rows.append(f.field("habitat.event",NOL10n.text("habitat.event."+(value.event.isEmpty ? "none":value.event))))
        rows.append(f.field("habitat.eventCount",String(value.eventCount)))
        func transitionLabel(_ kind:String) -> String {
            let key="habitat.event."+kind
            let localized=NOL10n.text(key)
            return localized==key ? kind : localized
        }
        if let kind=value.recoveryKind,!kind.isEmpty,let until=value.recoveryUntil {
            rows.append(f.field("habitat.recovery",transitionLabel(kind)+" · "+f.number(max(0,until-value.clock)/60)+" min"))
        }
        if let phases=value.environmentPhases {
            for key in ["day","season","ice"] {
                if let phase=phases[key] { rows.append(f.field("habitat.phase."+key,transitionLabel(phase))) }
            }
        }
        if let history=value.environmentHistory,!history.isEmpty {
            rows.append(NOComponents.label(NOL10n.text("habitat.history"),style:.headline))
            for record in history.reversed() {
                let key="habitat.transition."+record.state
                let state=NOL10n.text(key)
                rows.append(NOComponents.label(transitionLabel(record.kind)+" · "+(state==key ? record.state : state)+" · "+f.number(record.clock/3600)+" h",secondary:true))
            }
        }
        rows.append(f.field("habitat.snowImported",f.number(value.snowImported)))
        rows.append(f.field("habitat.snowRecycled",f.number(value.snowRecycled ?? 0)))
        if let phase=value.routePhase { rows.append(f.field("habitat.routePhase",f.number(phase*100)+"%")) }
        if let rest=value.iceRestAvailable { rows.append(f.field("habitat.iceRest",NOL10n.text(rest ? "habitat.yes":"habitat.no"))) }
        if let seeking=value.airSeeking { rows.append(f.field("habitat.airSeeking",String(seeking))) }
        if let recovering=value.airRecovering { rows.append(f.field("habitat.airRecovering",String(recovering))) }
        if let ice=value.iceNursery { rows.append(f.field("habitat.iceNursery",NOL10n.text(ice ? "habitat.yes":"habitat.no"))) }
        if let shore=value.shoreNursery { rows.append(f.field("habitat.shoreNursery",NOL10n.text(shore ? "habitat.yes":"habitat.no"))) }
        if let broods=value.nurseryBroods { rows.append(f.field("habitat.nurseryBroods",String(broods))) }
        if let count=value.migrationRouteCount {
            rows.append(f.field("habitat.migrationRouteCount",String(count)))
            rows.append(NOComponents.label(NOL10n.text("habitat.migrationOffline"),secondary:true))
        }
        if let vent=value.vent,vent.enabled {
            rows.append(NOComponents.label(NOL10n.text("habitat.ventModel"),style:.headline))
            rows.append(f.field("habitat.ventFuel",f.number(vent.fuel)))
            rows.append(f.field("habitat.ventProduction",f.number(vent.production)))
            if let reagents=vent.reagents,let carbon=reagents["carbon"],let oxygen=reagents["oxygen"] {
                rows.append(f.field("habitat.ventReagents",f.number(carbon)+" / "+f.number(oxygen)))
            }
            rows.append(NOComponents.label(NOL10n.text("habitat.structureHint"),secondary:true))
        }
        if let bed=value.biogenicBed {
            rows.append(NOComponents.label(NOL10n.text("habitat.bedModel"),style:.headline))
            rows.append(f.field("habitat.reefMass",f.number(bed.reef)))
            rows.append(f.field("habitat.sedimentMass",f.number(bed.sediment)))
            rows.append(f.field("habitat.grassCover",f.number(bed.grassCover*100)+"%"))
            rows.append(f.field("habitat.algaeCover",f.number(bed.algaeCover*100)+"%"))
            rows.append(NOComponents.label(NOL10n.text("habitat.structureHint"),secondary:true))
        }
        for layer in value.layers {
            rows.append(f.field("habitat.layer."+layer.id,f.number(layer.minDepth)+"–"+f.number(layer.maxDepth)+" m · "+f.number(layer.pressureBar)+" bar"))
            if let row=value.waterColumn?.first(where:{$0.id==layer.id}) { rows.append(f.field("habitat.layerNutrients",f.number(row.nutrients))) }
        }
        body.addArrangedSubview(NOComponents.card(rows))
    }
    private func drawBalance(_ value: NOEcologicalBalance) {
        let f = NOLifePresentation.self
        var resources: [UIView] = [NOComponents.label(NOL10n.text("balance.title"),style:.headline),NOComponents.label(NOL10n.text("balance.note"),secondary:true)]
        for key in ["phyto","zoo","krill","seaweed","forage","benthos"] {
            guard let stock = value.stocks[key] else { continue }
            resources.append(f.field("balance.stock." + key,f.number(stock) + "/1000"))
            let bar = UIProgressView(progressViewStyle:.default)
            bar.progress = Float(stock/1000)
            bar.progressTintColor = NOTheme.color(.accent)
            resources.append(bar)
        }
        resources.append(contentsOf:[f.field("balance.production",f.number(value.production)),f.field("balance.consumed",f.number(value.consumed)),f.field("balance.recycling",f.number(value.recycling)),f.field("balance.respiration",f.number(value.respiration)),f.field("balance.immigrants",String(value.immigrants)),f.field("balance.diseaseCases",String(value.diseaseCases))])
        if let fecal = value.fecalMass { resources.append(f.field("balance.fecalMass",f.number(fecal))) }
        if let count = value.excretions { resources.append(f.field("balance.excretions",String(count))) }
        if let imported = value.stockImported { resources.append(f.field("balance.stockImported",f.number(imported))) }
        if let count = value.hazardCount { resources.append(f.field("balance.hazards",String(count))) }
        if let kind = value.hazardKind,!kind.isEmpty { resources.append(NOComponents.label(NOL10n.text("balance.hazard." + kind),secondary:true)) }
        body.addArrangedSubview(NOComponents.card(resources))
        if let ledger=value.resourceLedger,let waste=value.detritusCurrent,let hosts=value.parasiteHosts,let load=value.parasiteLoad {
            var rows:[UIView]=[NOComponents.label(NOL10n.text("foodweb.ledger"),style:.headline),NOComponents.label(NOL10n.text("foodweb.ledgerHint"),secondary:true)]
            rows.append(f.field("foodweb.stockCurrent",f.number(value.stocks.values.reduce(0,+))))
            rows.append(f.field("foodweb.detritusCurrent",f.number(waste)))
            for key in ["stockOpening","stockAdded","stockRemoved","detritusOpening","detritusAdded","detritusScavenged","detritusMineralized","detritusOverflow","gutOverflow","foodConsumed","foodExpired"] {
                if let n=ledger[key] { rows.append(f.field("foodweb.ledger."+key,f.number(n))) }
            }
            rows.append(f.field("foodweb.parasiteHosts",String(hosts)))
            rows.append(f.field("foodweb.parasiteLoad",f.number(load)))
            body.addArrangedSubview(NOComponents.card(rows))
        }
        if let stages=value.parasiteStages {
            var rows:[UIView]=[NOComponents.label(NOL10n.text("foodweb.stages"),style:.headline),NOComponents.label(NOL10n.text("foodweb.stagesHint"),secondary:true)]
            for key in ["eggs","larvae","juvenile","mature","attached","cleaned"] {
                if let n=stages[key] { rows.append(f.field("foodweb.stage."+key,f.number(n))) }
            }
            body.addArrangedSubview(NOComponents.card(rows))
        }
        if let material=value.materialLedger {
            var rows:[UIView]=[NOComponents.label(NOL10n.text("foodweb.material"),style:.headline),NOComponents.label(NOL10n.text("foodweb.materialHint"),secondary:true)]
            for key in ["digestOpening","digestIn","digestOut","digestCurrent","gutOpening","gutIn","gutOut","gutCurrent","mineralOpening","mineralIn","mineralOut","mineralCurrent","totalOpening","externalInput","externalOutput","totalCurrent","residual","respired","mineralExport","gutExport","bodyInput","removedReserve"] {
                if let n=material[key] { rows.append(f.field("foodweb.material."+key,key=="residual" ? String(format:"%.6f",n) : f.number(n))) }
            }
            if let resource=value.resourceLedger,let waste=value.detritusCurrent {
                let stockResidual=value.stocks.values.reduce(0,+)-(resource["stockOpening",default:0]+resource["stockAdded",default:0]-resource["stockRemoved",default:0])
                let wasteRemoved=resource["detritusScavenged",default:0]+resource["detritusMineralized",default:0]+resource["detritusOverflow",default:0]
                let wasteResidual=waste-(resource["detritusOpening",default:0]+resource["detritusAdded",default:0]-wasteRemoved)
                rows.append(f.field("foodweb.poolResidual.stock",String(format:"%.6f",stockResidual)))
                rows.append(f.field("foodweb.poolResidual.detritus",String(format:"%.6f",wasteResidual)))
            }
            for key in ["digest","gut","mineral"] {
                let residual=material[key+"Current",default:0]-(material[key+"Opening",default:0]+material[key+"In",default:0]-material[key+"Out",default:0])
                rows.append(f.field("foodweb.poolResidual."+key,String(format:"%.6f",residual)))
            }
            body.addArrangedSubview(NOComponents.card(rows))
        }
        if let flow=value.oxygenFlow {
            var rows:[UIView]=[NOComponents.label(NOL10n.text("foodweb.oxygenFlow"),style:.headline),NOComponents.label(NOL10n.text("foodweb.oxygenFlowHint"),secondary:true)]
            for key in ["opening","gasExchange","aeration","photosynthesis","respiration","decomposition","weather","current","residual"] {
                if let n=flow[key] { rows.append(f.field("foodweb.oxygenFlow."+key,key=="residual" ? String(format:"%.6f",n) : f.number(n))) }
            }
            body.addArrangedSubview(NOComponents.card(rows))
        }
        if let gate=value.sixPoolGate {
            var rows:[UIView]=[NOComponents.label(NOL10n.text("foodweb.sixPoolGate"),style:.headline),NOComponents.label(NOL10n.text("foodweb.sixPoolGateHint"),secondary:true),f.field("foodweb.sixPoolGate.result",NOL10n.text(gate.passed ? "foodweb.sixPoolGate.pass":"foodweb.sixPoolGate.fail"))]
            for (key,n) in [("residual",gate.residual),("tolerance",gate.tolerance),("poolMaxResidual",gate.poolMaxResidual),("poolTolerance",gate.poolTolerance),("stockResidual",gate.stockResidual),("detritusResidual",gate.detritusResidual),("fiveResidual",gate.fiveResidual),("bodyResidual",gate.bodyResidual),("transferMismatch",gate.transferMismatch),("unclassifiedGrowth",gate.unclassifiedGrowth),("unclassifiedShrinkage",gate.unclassifiedShrinkage),("unclassifiedDeath",gate.unclassifiedDeath ?? 0),("explicitDeathExport",gate.explicitDeathExport ?? 0)] {
                rows.append(f.field("foodweb.sixPoolGate."+key,String(format:"%.8f",n)))
            }
            if let checks=gate.poolChecks {
                for key in ["stock","detritus","digest","gut","mineral","five"] {
                    if let check=checks[key] {
                        rows.append(f.field("foodweb.poolResidual."+key,String(format:"%.8f / %.8f",check.residual,check.tolerance)))
                    }
                }
            }
            body.addArrangedSubview(NOComponents.card(rows))
        }
        if let six=value.sixPoolShadow {
            var rows:[UIView]=[NOComponents.label(NOL10n.text("foodweb.sixPool"),style:.headline),NOComponents.label(NOL10n.text("foodweb.sixPoolHint"),secondary:true)]
            for key in ["opening","input","output","current","residual","digestFunding","parentTransfer","unfundedBirth","unclassifiedGrowth","unclassifiedShrinkage","deathExport","transferMismatch"] {
                if let n=six[key] { rows.append(f.field("foodweb.sixPool."+key,String(format:"%.6f",n))) }
            }
            if ["residual","transferMismatch","unclassifiedGrowth","unclassifiedShrinkage"].contains(where:{abs(six[$0,default:0])>max(0.005,abs(six["input",default:0])*1e-8)}) {
                rows.append(NOComponents.label(NOL10n.text("foodweb.shadowWarning"),secondary:true))
            }
            body.addArrangedSubview(NOComponents.card(rows))
        }
        if let shadow=value.bodyShadow {
            var rows:[UIView]=[NOComponents.label(NOL10n.text("foodweb.shadow"),style:.headline),NOComponents.label(NOL10n.text("foodweb.shadowHint"),secondary:true)]
            for key in ["opening","founders","births","growth","shrinkage","deaths","removals","immigration","emigration","predationTransfer","carcassTransfer","current","residual"] {
                if let n=shadow[key] { rows.append(f.field("foodweb.shadow."+key,key=="residual" ? String(format:"%.6f",n) : f.number(n))) }
            }
            let incoming=["founders","births","growth","immigration"].reduce(0.0){$0+shadow[$1,default:0]}
            if abs(shadow["residual",default:0])>max(0.005,incoming*1e-8) {
                rows.append(NOComponents.label(NOL10n.text("foodweb.shadowWarning"),secondary:true))
            }
            body.addArrangedSubview(NOComponents.card(rows))
        }
        if let mode=value.boundaryMode {
            body.addArrangedSubview(f.field("foodweb.boundary",NOL10n.text("foodweb.boundary."+mode)))
        }
        if let pressure=value.hungerPressure {
            body.addArrangedSubview(f.field("foodweb.hunger",String(pressure["hungry",default:0])+" / "+String(pressure["consumers",default:0])))
        }
        var population: [UIView] = [NOComponents.label(NOL10n.text("balance.population"),style:.headline)]
        for key in value.speciesCounts.keys.sorted() {
            population.append(NOComponents.label(NOLifePresentation.species(key) + ": " + String(value.speciesCounts[key] ?? 0),secondary:true))
        }
        if !value.extinct.isEmpty {
            population.append(NOComponents.label(NOL10n.text("balance.absent") + ": " + value.extinct.map(NOLifePresentation.species).joined(separator:", "),secondary:true))
        }
        for key in value.deathCauses.keys.sorted() {
            let k = "balance.death." + key
            let name = NOL10n.text(k)
            population.append(NOComponents.label((name == k ? key : name) + ": " + String(value.deathCauses[key] ?? 0),secondary:true))
        }
        body.addArrangedSubview(NOComponents.card(population))
        if !value.history.isEmpty {
            var history: [UIView] = [NOComponents.label(NOL10n.text("balance.history"),style:.headline)]
            for sample in value.history.suffix(12) {
                history.append(NOComponents.label(f.number(sample.clock/3600) + "h · " + String(sample.population) + " · +" + String(sample.births) + " / −" + String(sample.deaths),secondary:true))
                if let n=sample.nutrients,let o=sample.oxygen {
                    history.append(NOComponents.label(NOL10n.text("habitat.oxygenIndex")+" "+f.number(o)+" · "+NOL10n.text("foodweb.nutrientIndex")+" "+f.number(n),secondary:true))
                }
                if let h=sample.hungry,let c=sample.consumers { history.append(f.field("foodweb.hunger",String(h)+" / "+String(c))) }
                let bar = UIProgressView(progressViewStyle:.default)
                bar.progress = Float(sample.population)/100
                history.append(bar)
            }
            body.addArrangedSubview(NOComponents.card(history))
        }
        if value.foodWebRevision == 1, let biome = value.foodWebBiome {
            let button = NOComponents.button(NOL10n.text("foodweb.open"),symbol:"point.3.connected.trianglepath.dotted") { [weak self] in
                guard let self, self.deviceSession.snapshot.canQueryLife else { return }
                self.navigationController?.pushViewController(NOFoodWebViewController(deviceSession:self.deviceSession,biome:biome),animated:true)
            }
            button.isEnabled = deviceSession.snapshot.canQueryLife && !loading
            body.addArrangedSubview(NOComponents.card([NOComponents.label(NOL10n.text("foodweb.hint"),secondary:true),button]))
        } else if let web = value.foodWeb {
            let aliases = ["phyto":"phytoplankton","zoo":"zooplankton","fish":"neon_fish","whale":"blue_whale","humpback":"humpback_whale","pilot":"pilot_whale","sperm":"sperm_whale","jelly":"jellyfish","turtle":"sea_turtle","seal":"seal","anemone":"sea_anemone","hermit":"hermit_crab","snail":"sea_snail"]
            var rows: [UIView] = [NOComponents.label(NOL10n.text("balance.foodWeb"),style:.headline),NOComponents.label(NOL10n.text("balance.foodWebHint"),secondary:true)]
            for predator in web.keys.sorted() {
                guard let prey = web[predator],!prey.isEmpty else { continue }
                let target = NOLifePresentation.species(aliases[predator] ?? predator)
                let sources = prey.map { NOLifePresentation.species(aliases[$0] ?? $0) }.joined(separator:", ")
                rows.append(NOComponents.label(sources + " → " + target,secondary:true))
            }
            body.addArrangedSubview(NOComponents.card(rows))
        }
    }
}


@MainActor
private final class NOPopulationViewController: NODeviceAwareViewController, UISearchBarDelegate {
    private let body = UIStackView()
    private let status = NOComponents.label("",secondary:true)
    private var catalog: NOPopulationReply?
    private var catalogRows:[NOPopulationSpecies]=[]
    private var searchText=""
    private var availableOnly=false
    private var favoritesOnly=false
    private var biomeFilter=""
    private var shapeFilter=""
    private var appliedFilter:NOPopulationFilter?
    private var supportsFilters:Bool { deviceSession.snapshot.dashboard.info?.capabilities.contains("population_filter_v1")==true }
    private let catalogSearch=UISearchBar()
    private var selected: String?
    private var detail: NOPopulationReply?
    private var generation: UUID?
    private var token: UUID?
    private var uncertainCommand:NOPopulationCommand? { deviceSession.pendingPopulationRequest?.query }
    private var pendingFault:Bool { deviceSession.populationIntentFault }
    private var built = false
    private var busy: Bool { token != nil }
    private lazy var refreshButton = NOComponents.button(NOL10n.text("life.refresh"),symbol:"arrow.clockwise") { [weak self] in
        guard let self else { return }
        if let selected=self.selected { self.run(.list(selected)) } else { self.loadFiltered() }
    }
    private lazy var backButton = NOComponents.button(NOL10n.text("population.catalog")) { [weak self] in
        guard let self,!self.busy else { return }
        self.selected = nil; self.detail = nil
        if self.catalog != nil { self.draw() } else { self.run(.catalog) }
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("population.title"))
        heading(NOL10n.text("population.title"),detail:NOL10n.text("population.hint"))
        catalogSearch.placeholder=NOL10n.text(supportsFilters ? "population.searchAll":"population.searchLoaded")
        catalogSearch.delegate=self
        catalogSearch.autocapitalizationType = .none
        addDeviceStatus(); add(status); add(refreshButton); add(backButton); add(catalogSearch)
        body.axis = .vertical; body.spacing = 12; add(body)
        built = true; renderDevice(deviceSession.snapshot)
        loadFiltered()
    }
    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        if generation != snapshot.connectionGeneration {
            if busy { status.text = NOL10n.text("scene.uncertain") }
            generation = snapshot.connectionGeneration
            token = nil; catalog = nil; catalogRows.removeAll(); detail = nil; selected = nil; appliedFilter=nil
        }
        draw()
    }
    private var canRun: Bool {
        !busy && generation != nil && deviceSession.snapshot.canQueryScene &&
            deviceSession.snapshot.details?.authorization?.role == .owner
    }
    private func run(_ command: NOPopulationCommand) {
        guard canRun,let generation else { return }
        if command.isMutation && (uncertainCommand != nil || pendingFault) { status.text = NOL10n.text("scene.uncertain"); return }
        let id = UUID(),session = deviceSession
        token = id; status.text = NOL10n.text("state.loading"); draw()
        Task { [weak self] in
            do {
                let receipt = try await session.queryScene(.population(command),generation:generation)
                let result = try NODeviceDecoder.decode(NOPopulationReply.self,from:receipt.bytes)
                try result.validate(for:command)
                guard let self,self.token == id,self.generation == generation else { return }
                self.token = nil
                if !result.ok {
                    let key = "population.error." + (result.error ?? "invalid")
                    let localized = NOL10n.text(key)
                    self.status.text = localized == key ? NOL10n.text("scene.uncertain") : localized
                    if command.isMutation { self.catalog = nil; self.detail = nil; self.selected = nil }
                    self.draw(); return
                }
                switch command {
                case .catalog,.catalogPage,.catalogSpecies,.catalogFilter:
                    let append:Bool
                    switch command { case .catalogPage: append=true; case .catalogFilter(_,let after): append=after != nil; default: append=false }
                    if append {
                        guard self.catalog?.world==result.world,self.catalog?.revision==result.revision else {
                            self.catalogRows.removeAll();self.catalog=nil;self.status.text=NOL10n.text("life.snapshotChanged");self.draw();return
                        }
                    } else { self.catalogRows.removeAll();self.speciesNames.removeAll() }
                    let existing=Set(self.catalogRows.map(\.id))
                    self.catalogRows.append(contentsOf:(result.species ?? []).filter{!existing.contains($0.id)})
                    for item in result.species ?? [] { self.speciesNames[item.id] = item.displayName }
                    self.catalog = result; self.selected = nil; self.detail = nil
                case .list(let sid),.listPage(let sid,_): self.selected = sid; self.detail = result
                case .receipt:
                    self.status.text = NOL10n.text("population.saved"); self.loadFiltered(); return
                case .companion(let sid,_,_,_,_,_,_,_):
                    self.status.text = NOL10n.text("population.saved"); self.run(.list(sid)); return
                case .add,.remove,.habitatPolicy,.expand:
                    // No automatic mutation retry. Refresh authoritative state after success.
                    self.catalog = nil; self.detail = nil; self.selected = nil
                    self.status.text = NOL10n.text("population.saved"); self.loadFiltered(); return
                }
                self.status.text = ""; self.draw()
            } catch {
                guard let self,self.token == id,self.generation == generation else { return }
                self.token = nil
                if command.isMutation {
                    self.status.text = NOL10n.text("scene.uncertain")
                    self.catalog = nil; self.detail = nil; self.selected = nil
                } else { self.status.text = NOL10n.text(NOScenePresentation.key(error)) }
                self.draw()
            }
        }
    }
    func searchBar(_ searchBar:UISearchBar,textDidChange searchText:String) {
        self.searchText=String(searchText.prefix(64));if !supportsFilters { draw() }
    }
    func searchBarSearchButtonClicked(_ searchBar:UISearchBar) {
        searchBar.resignFirstResponder();loadFiltered()
    }
    private func loadFiltered() {
        guard canRun else { return }
        if !supportsFilters { appliedFilter=nil;run(.catalog);return }
        let query=String(searchText.trimmingCharacters(in:.whitespacesAndNewlines).unicodeScalars.prefix(64))
        let ids=(NOEducationLibrary.catalog?.entries.keys.sorted() ?? []).filter {
            !query.isEmpty && NOLifePresentation.species($0).localizedCaseInsensitiveContains(query)
        }
        let filter=NOPopulationFilter(query:query,matchingIds:Array(ids.prefix(120)),availableOnly:availableOnly,favoritesOnly:favoritesOnly,shape:shapeFilter,biome:biomeFilter)
        appliedFilter=filter;run(.catalogFilter(filter,after:nil))
    }
    private func chooseCatalogFilter(_ byBiome:Bool) {
        guard canRun,supportsFilters else { return }
        let alert=UIAlertController(title:NOL10n.text(byBiome ? "population.filterBiome":"population.filterShape"),message:nil,preferredStyle:.alert)
        let values=byBiome ? NOFoodWebPage.biomes.sorted().filter{$0 != "legacy"} : NOCreatureVisual.shapes.sorted()
        for id in [""]+values {
            let title=id.isEmpty ? NOL10n.text("population.showAll") : byBiome ? regionName(id) : NOEcologyPresentation.bodyType(id)
            alert.addAction(UIAlertAction(title:title,style:.default) { [weak self] _ in
                guard let self else { return }
                if byBiome { self.biomeFilter=id } else { self.shapeFilter=id }
                self.loadFiltered()
            })
        }
        alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        present(alert,animated:true)
    }
    private var speciesNames: [String:String] = [:]
    private func regionName(_ id: String) -> String {
        if id == "legacy" { return NOL10n.text("foodweb.global") }
        let key = "worlds.biome." + id
        let value = NOL10n.text(key)
        return value == key ? id : value
    }
    private func chooseHabitatPolicy(revision: Int, current: String, world: NOPopulationWorld?) {
        guard canRun else { return }
        let dialog = UIAlertController(title:NOL10n.text("habitat.policy"),message:NOL10n.text("habitat.policyHint"),preferredStyle:.alert)
        for policy in ["strict","free","fantasy"] where policy != current {
            dialog.addAction(UIAlertAction(title:NOL10n.text("habitat.policy."+policy),style:.default) { [weak self] _ in
                guard let self,self.canRun else { return }
                self.confirmHabitatPolicy(policy,revision:revision,world:world)
            })
        }
        dialog.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        present(dialog,animated:true)
    }

    private func habitatReasonText(_ reason:String) -> String {
        let key="population.error."+reason
        let value=NOL10n.text(key)
        return value==key ? reason : value
    }
    private func confirmHabitatPolicy(_ policy:String,revision:Int,world:NOPopulationWorld?) {
        guard canRun,let current=catalog,current.revision==revision,current.world==world else { return }
        let preview=current.policyImpact?[policy]
        let lines=preview?.sorted(by:{$0.key<$1.key}).map { id,count in
            (speciesNames[id] ?? id)+" × "+String(count)
        } ?? []
        let message:String
        if let preview {
            message=NOL10n.text("habitat.previewHint")+"\n"+NOL10n.text("habitat.previewCount")+": "+String(preview.values.reduce(0,+))+(lines.isEmpty ? "" : "\n"+lines.joined(separator:"\n"))
        } else {
            message=NOL10n.text("habitat.previewUnavailable")
        }
        let alert=UIAlertController(title:NOL10n.text("habitat.policy."+policy),message:message,preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        alert.addAction(UIAlertAction(title:NOL10n.text("population.applyPolicy"),style:.default) { [weak self] _ in
            guard let self,self.canRun,self.catalog?.revision==revision,self.catalog?.world==world else { return }
            self.run(.habitatPolicy(policy,revision:revision,request:UUID(),world:world))
        })
        present(alert,animated:true)
    }
    private func draw() {
        refreshButton.isEnabled = canRun
        backButton.isHidden = selected == nil; backButton.isEnabled = canRun
        catalogSearch.isHidden=selected != nil
        catalogSearch.placeholder=NOL10n.text(supportsFilters ? "population.searchAll":"population.searchLoaded")
        NOLifePresentation.clear(body)
        if uncertainCommand != nil || pendingFault {
            if let pending=uncertainCommand {
                let lookup = NOComponents.button(NOL10n.text("population.checkReceipt")) { [weak self] in self?.run(pending) }
                lookup.isEnabled = canRun; body.addArrangedSubview(lookup)
            }
            let clear = NOComponents.button(NOL10n.text("population.dismissReceipt")) { [weak self] in
                guard let self else { return }
                let alert=UIAlertController(title:NOL10n.text("population.dismissReceipt"),message:NOL10n.text("population.dismissReceiptHint"),preferredStyle:.alert)
                alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
                alert.addAction(UIAlertAction(title:NOL10n.text("binding.confirm"),style:.destructive) { [weak self] _ in self?.deviceSession.dismissPopulationIntent(); self?.run(.catalog) })
                self.present(alert,animated:true)
            }
            clear.isEnabled=canRun; body.addArrangedSubview(clear)
        }
        if let sid = selected,let detail,let revision = detail.revision {
            body.addArrangedSubview(NOComponents.label(speciesNames[sid] ?? NOLifePresentation.species(sid),style:.headline))
            for individual in detail.individuals ?? [] {
                let f = NOLifePresentation.self
                let text = [f.term("sex",individual.sex),f.term("stage",individual.stage),f.behavior(individual.action)].joined(separator:" · ") + "\n" +
                    individual.uuid.uuidString + "\n" +
                    [("life.health",individual.health),("life.energy",individual.energy),("life.satiety",individual.satiety),("life.stress",individual.stress)].map { NOL10n.text($0.0) + " " + f.number($0.1) }.joined(separator:" · ")
                let button = NOComponents.button(NOL10n.text("population.remove"),symbol:"minus.circle") { [weak self] in
                    self?.confirmRemoval(sid,individual:individual,revision:revision,world:detail.world)
                }
                button.isEnabled = canRun && uncertainCommand == nil && !pendingFault && individual.protected != true
                var rows:[UIView]=[NOComponents.label(individual.companionName.flatMap { $0.isEmpty ? nil : $0 } ?? (speciesNames[sid] ?? f.species(sid)),style:.headline),NOComponents.label(text,secondary:true)]
                if let cognitive = individual.cognition, cognitive.supported {
                    let detail = NOL10n.text("cognition.tier."+cognitive.tier) + " · " +
                        NOL10n.text(cognitive.enabled ? "cognition.enabled" : "cognition.disabled") + " · " +
                        NOL10n.text("cognition.records") + " " + String(cognitive.recordCount)
                    rows.append(NOComponents.label(NOL10n.text("cognition.model") + ": " + detail,secondary:true))
                }
                if let world=detail.world, deviceSession.snapshot.dashboard.info?.capabilities.contains("population_companion_v1")==true {
                    let edit=NOComponents.button(NOL10n.text("companion.edit"),symbol:"heart") { [weak self] in self?.editCompanion(sid,individual:individual,revision:revision,world:world) }
                    edit.isEnabled=canRun && uncertainCommand == nil && !pendingFault
                    rows.append(f.field("companion.favorite",f.yes(individual.favorite == true)))
                    rows.append(f.field("life.protected",f.yes(individual.protected == true)))
                    rows.append(edit)
                }
                rows.append(button)
                body.addArrangedSubview(NOComponents.card(rows))
            }
            if let next = detail.next.flatMap(UUID.init(uuidString:)) {
                let button = NOComponents.button(NOL10n.text("eco.nextLocal")) { [weak self] in self?.run(.listPage(sid,next)) }
                button.isEnabled = canRun; body.addArrangedSubview(button)
            }
        } else if let catalog,let revision = catalog.revision,let capacity = catalog.capacity {
            body.addArrangedSubview(NOComponents.label(NOL10n.text("population.capacity") + ": \(capacity)",style:.headline))
            if let scale = catalog.capacityV1 {
                body.addArrangedSubview(NOComponents.label(NOL10n.text("device.population") + ": \(scale.residentCount) / \(scale.runtimeLimit)"))
                body.addArrangedSubview(NOComponents.label(NOL10n.text("population.scale.visible") + ": \(scale.visibleCount)"))
                body.addArrangedSubview(NOComponents.label(NOL10n.text("population.reserved") + ": \(scale.reservedBirths)"))
                if let individual=scale.individualCount,let proxy=scale.proxyCount {
                    body.addArrangedSubview(NOComponents.label(NOL10n.text("population.scale.individuals") + ": \(individual) · " + NOL10n.text("population.scale.proxies") + ": \(proxy)",secondary:true))
                }
                if scale.initialCount>0 {
                    body.addArrangedSubview(NOComponents.label(NOL10n.text("setup.initialCount") + ": \(scale.initialCount)",secondary:true))
                }
                let expansion=NOComponents.button(NOL10n.text("population.scale.expansion"),symbol:"arrow.up.right") { [weak self] in
                    guard let self else { return }
                    if self.deviceSession.snapshot.dashboard.info?.capabilities.contains("population_expand_v1")==true,let world=catalog.world {
                        self.askExpansion(capacity:scale.available,revision:revision,world:world)
                    } else {
                        let message=NOL10n.text("population.scale.expansionHint")+"\n"+NOL10n.text("population.capacity")+": \(scale.available)\n"+NOL10n.text("population.scale.gated")
                        let alert=UIAlertController(title:NOL10n.text("population.scale.expansion"),message:message,preferredStyle:.alert)
                        alert.addAction(UIAlertAction(title:NOL10n.text("common.close"),style:.cancel))
                        self.present(alert,animated:true)
                    }
                }
                expansion.isEnabled=canRun && uncertainCommand == nil && !pendingFault
                body.addArrangedSubview(expansion)
                if !scale.expandedCapacityEnabled {
                    body.addArrangedSubview(NOComponents.label(NOL10n.text("population.scale.gated"),secondary:true))
                }
            }
            if let policy = catalog.habitatPolicy {
                let mode = NOComponents.button(NOL10n.text("habitat.policy") + ": " + NOL10n.text("habitat.policy."+policy),symbol:"globe") { [weak self] in
                    self?.chooseHabitatPolicy(revision:revision,current:policy,world:catalog.world)
                }
                mode.isEnabled = canRun && uncertainCommand == nil && !pendingFault
                body.addArrangedSubview(mode)
                body.addArrangedSubview(NOComponents.label(NOL10n.text("habitat.policyHint"),secondary:true))
            }
            if let biome = catalog.habitatBiome {
                let temperature = catalog.habitatTemperature.map { " · " + NOLifePresentation.number($0) + " °C" } ?? ""
                body.addArrangedSubview(NOComponents.label(NOL10n.text("habitat.current") + ": " + regionName(biome) + temperature,secondary:true))
            }
            let filter=NOComponents.button(NOL10n.text(availableOnly ? "population.showAll":"population.availableOnly")) { [weak self] in
                guard let self else { return };self.availableOnly.toggle();if self.supportsFilters { self.loadFiltered() } else { self.draw() }
            }
            body.addArrangedSubview(filter)
            filter.isEnabled=canRun
            if supportsFilters {
                let favorite=NOComponents.button(NOL10n.text(favoritesOnly ? "population.showAll":"population.favoritesOnly")) { [weak self] in
                    guard let self else { return };self.favoritesOnly.toggle();self.loadFiltered()
                }
                let region=NOComponents.button(NOL10n.text("population.filterBiome")+(biomeFilter.isEmpty ? "" : ": "+regionName(biomeFilter))) { [weak self] in self?.chooseCatalogFilter(true) }
                let shape=NOComponents.button(NOL10n.text("population.filterShape")+(shapeFilter.isEmpty ? "" : ": "+NOEcologyPresentation.bodyType(shapeFilter))) { [weak self] in self?.chooseCatalogFilter(false) }
                for button in [favorite,region,shape] { button.isEnabled=canRun;body.addArrangedSubview(button) }
            }
            let matches=supportsFilters ? catalogRows : catalogRows.filter { item in
                (!availableOnly || item.available) && (searchText.isEmpty || item.id.localizedCaseInsensitiveContains(searchText) || (item.displayName ?? NOLifePresentation.species(item.id)).localizedCaseInsensitiveContains(searchText))
            }
            if matches.isEmpty { body.addArrangedSubview(NOComponents.label(NOL10n.text(supportsFilters ? "population.noGlobalMatch":"population.noLoadedMatch"),secondary:true)) }
            for item in matches {
                let open = NOComponents.button("\(item.displayName ?? NOLifePresentation.species(item.id)) · \(item.count)") { [weak self] in self?.run(.list(item.id)) }
                open.isEnabled = canRun
                let add = NOComponents.button(NOL10n.text("population.add"),symbol:"plus.circle") { [weak self] in
                    self?.askCount(item.id,capacity:capacity,revision:revision,world:catalog.world)
                }
                add.isEnabled = canRun && uncertainCommand == nil && !pendingFault && item.available && capacity > 0
                var rows: [UIView] = [open]
                if !item.available {
                    let reason = item.habitatReason ?? "unknown"
                    rows.append(NOComponents.label(habitatReasonText(reason),secondary:true))
                } else if capacity == 0 {
                    rows.append(NOComponents.label(NOL10n.text("population.error.capacity_full"),secondary:true))
                }
                if let warning = item.habitatWarning {
                    rows.append(NOComponents.label(NOL10n.text("habitat.risk") + ": " + habitatReasonText(warning),secondary:true))
                }
                if let diagnostic=item.habitatDiagnostic {
                    let f=NOLifePresentation.self
                    let riskKey="habitat.diagnostic."+diagnostic.risk
                    let riskValue=NOL10n.text(riskKey)
                    rows.append(f.field("habitat.risk",riskValue==riskKey ? diagnostic.risk : riskValue))
                    if !diagnostic.reasons.isEmpty {
                        rows.append(NOComponents.label(diagnostic.reasons.map(habitatReasonText).joined(separator:" · "),secondary:true))
                    }
                    for (key,label,unit) in [("temperatureC","habitat.temperature"," °C"),("salinityPSU","habitat.salinity"," PSU"),("depthMeters","habitat.depth"," m"),("oxygenIndex","habitat.oxygenIndex"," /100"),("lightIndex","habitat.lightIndex"," /1")] {
                        if let current=diagnostic.current[key] {
                            let range=diagnostic.ranges[key].map { " · "+f.number($0[0])+"–"+f.number($0[1])+unit } ?? ""
                            rows.append(f.field(label,f.number(current)+unit+range))
                        }
                    }
                    if let optimal=diagnostic.ranges["preferredTemperatureC"] {
                        rows.append(f.field("habitat.preferredTemperature",f.number(optimal[0])+"–"+f.number(optimal[1])+" °C"))
                    }
                }
                if let recommendations = item.recommendedBiomes, !recommendations.isEmpty {
                    rows.append(NOComponents.label(NOL10n.text("habitat.recommended") + ": " + recommendations.map { self.regionName($0) }.joined(separator:", "),secondary:true))
                }
                rows.append(add)
                body.addArrangedSubview(NOComponents.card(rows))
            }
            if let next = catalog.next {
                let button = NOComponents.button(NOL10n.text("eco.nextLocal")) { [weak self] in
                    guard let self else { return }
                    if let filter=self.appliedFilter { self.run(.catalogFilter(filter,after:next)) } else { self.run(.catalogPage(next)) }
                }
                button.isEnabled = canRun; body.addArrangedSubview(button)
            }
        }
    }
    private func askExpansion(capacity:Int,revision:Int,world:NOPopulationWorld) {
        let limit=min(12,max(0,capacity-20))
        let reviewed:Set<String>=["phytoplankton","zooplankton","seaweed","coral","shrimp","hermit_crab","sea_snail","starfish","clownfish","seahorse","neon_fish","crab","kelp","marine_diatoms","krill","pacific_sardine","sea_urchin","deep_sea_brittle_star","cold_water_coral","atlantic_herring","atlantic_sea_scallop","sea_cucumber","seagrass","ice_algae","arctic_copepod","arctic_cod","capelin","northern_shrimp","antarctic_krill","crystal_krill","antarctic_silverfish"]
        let rows=Array(catalogRows.filter { $0.available && reviewed.contains($0.id) }.prefix(6))
        guard limit>0,!rows.isEmpty else {
            status.text=NOL10n.text("population.scale.expansionUnavailable");draw();return
        }
        let alert=UIAlertController(title:NOL10n.text("population.scale.expansion"),message:NOL10n.text("population.scale.batchHint")+" · \(limit)",preferredStyle:.alert)
        for row in rows {
            alert.addTextField { field in
                field.placeholder=row.displayName ?? NOLifePresentation.species(row.id)
                field.accessibilityLabel=field.placeholder
                field.keyboardType = .numberPad
            }
        }
        alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        alert.addAction(UIAlertAction(title:NOL10n.text("setup.confirm"),style:.default) { [weak self,weak alert] _ in
            guard let self,let fields=alert?.textFields,self.canRun,self.catalog?.revision==revision,self.catalog?.world==world else { return }
            var additions:[String:Int]=[:]
            for (row,field) in zip(rows,fields) {
                let text=field.text?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
                if text.isEmpty || text=="0" { continue }
                guard let count=Int(text),(1...limit).contains(count) else {
                    self.status.text=NOL10n.text("population.scale.expansionUnavailable");self.draw();return
                }
                additions[row.id]=count
            }
            guard NOPopulationCommand.validExpansion(additions),additions.values.reduce(0,+)<=limit else {
                self.status.text=NOL10n.text("population.scale.expansionUnavailable");self.draw();return
            }
            self.run(.expand(additions:additions,revision:revision,request:UUID(),world:world))
        })
        present(alert,animated:true)
    }
    private func askCount(_ species: String,capacity: Int,revision: Int,world: NOPopulationWorld?) {
        guard canRun else { return }
        let dialog = UIAlertController(title:NOL10n.text("population.add"),message:speciesNames[species] ?? NOLifePresentation.species(species),preferredStyle:.alert)
        dialog.addTextField { field in field.text = "1"; field.keyboardType = .numberPad }
        dialog.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        dialog.addAction(UIAlertAction(title:NOL10n.text("binding.confirm"),style:.default) { [weak self,weak dialog] _ in
            guard let self,self.canRun,self.catalog?.revision==revision,self.catalog?.world==world,capacity>0,let count = Int(dialog?.textFields?.first?.text ?? ""), (1...min(12,capacity)).contains(count) else { return }
            self.run(.add(species:species,count:count,revision:revision,request:UUID(),world:world))
        })
        present(dialog,animated:true)
    }
    private func editCompanion(_ species:String,individual:NOPopulationIndividual,revision:Int,world:NOPopulationWorld) {
        guard canRun,let generation else { return }
        let alert=UIAlertController(title:NOL10n.text("companion.edit"),message:NOL10n.text("companion.protectionHint"),preferredStyle:.alert)
        alert.addTextField { field in field.text=individual.companionName;field.placeholder=NOL10n.text("companion.name") }
        func submit(_ favorite:Bool,_ protected:Bool) {
            guard self.canRun,self.generation==generation,self.detail?.world==world,self.detail?.revision==revision else { return }
            let name=(alert.textFields?.first?.text ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            guard NOPopulationCommand.validCompanionName(name) else { self.status.text=NOL10n.text("companion.invalidName");return }
            self.run(.companion(species:species,uuid:individual.uuid,name:name,favorite:favorite,protected:protected,revision:revision,request:UUID(),world:world))
        }
        alert.addAction(UIAlertAction(title:NOL10n.text("binding.confirm"),style:.default) { _ in submit(individual.favorite == true,individual.protected == true) })
        alert.addAction(UIAlertAction(title:NOL10n.text(individual.favorite == true ? "companion.unfavorite" : "companion.favorite"),style:.default) { _ in submit(individual.favorite != true,individual.protected == true) })
        alert.addAction(UIAlertAction(title:NOL10n.text(individual.protected == true ? "companion.unprotect" : "companion.protect"),style:individual.protected == true ? .destructive : .default) { _ in submit(individual.favorite == true,individual.protected != true) })
        alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        present(alert,animated:true)
    }
    private func confirmRemoval(_ species: String,individual: NOPopulationIndividual,revision: Int,world: NOPopulationWorld?) {
        guard canRun,let generation else { return }
        let dialog = UIAlertController(title:NOL10n.text("population.remove"),message:NOL10n.text("population.parentRemovalHint"),preferredStyle:.alert)
        dialog.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        dialog.addAction(UIAlertAction(title:NOL10n.text("binding.confirm"),style:.destructive) { [weak self] _ in
            Task { @MainActor [weak self] in
                let auth=LAContext();var error:NSError?
                guard auth.canEvaluatePolicy(.deviceOwnerAuthentication,error:&error),
                      (try? await auth.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:NOL10n.text("population.parentRemovalHint")))==true,
                      let self,self.canRun,self.generation==generation,self.detail?.world==world,self.detail?.revision==revision,
                      self.detail?.individuals?.contains(where:{$0.uuid==individual.uuid && $0.protected != true})==true else { return }
                self.run(.remove(species:species,uuid:individual.uuid,revision:revision,request:UUID(),world:world))
            }
        })
        present(dialog,animated:true)
    }
}


@MainActor
private final class NOFoodWebViewController: NODeviceAwareViewController {
    private let body = UIStackView()
    private let status = NOComponents.label("",secondary:true)
    private let initialBiome: String
    private var biome: String
    private var generation: UUID?
    private var page: NOFoodWebPage?
    private var currentPage:NOCurrentFoodWebPage?
    private var currentMode=false
    private var token: UUID?
    private var built = false
    private var attempted = false
    private lazy var region = NOComponents.button(NOL10n.text("foodweb.region"),symbol:"globe") { [weak self] in self?.chooseRegion() }
    private lazy var refreshButton = NOComponents.button(NOL10n.text("life.refresh"),symbol:"arrow.clockwise") { [weak self] in
        guard let self,self.canRun else { return }
        self.currentPage=nil;self.load(0)
    }
    init(deviceSession: NODeviceSession, biome: String) {
        self.initialBiome = biome
        self.biome = biome
        super.init(deviceSession:deviceSession)
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("foodweb.open"))
        heading(NOL10n.text("foodweb.open"),detail:NOL10n.text("foodweb.hint"))
        addDeviceStatus(); add(status); add(region); add(refreshButton)
        body.axis = .vertical; body.spacing = 10; add(body)
        built = true
        renderDevice(deviceSession.snapshot)
    }
    private var canRun: Bool {
        token == nil && generation != nil && deviceSession.snapshot.connectionGeneration == generation && deviceSession.snapshot.canQueryLife && deviceSession.snapshot.dashboard.info?.capabilities.contains("food_web") == true
    }
    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        if generation != snapshot.connectionGeneration {
            generation = snapshot.connectionGeneration
            page = nil; currentPage=nil; token = nil; attempted = false; biome = initialBiome
            currentMode=snapshot.dashboard.info?.capabilities.contains("food_web_current")==true
            status.text = ""
        }
        draw()
        if canRun && !attempted { load(0) }
    }
    private func regionName(_ id: String) -> String {
        if id == "legacy" { return NOL10n.text("foodweb.global") }
        let key = "worlds.biome." + id
        let value = NOL10n.text(key)
        return value == key ? id : value
    }
    private func name(_ id: String) -> String {
        if ["detritus","microbial_decomposers","nutrients","sunlight","marine_snow","fish_ectoparasites","reef_shelter","vegetation_shelter","anemone_shelter"].contains(id) {
            return NOL10n.text("foodweb.node."+id)
        }
        return NOLifePresentation.species(id)
    }
    private func chooseRegion() {
        guard canRun else { return }
        let menu = UIAlertController(title:NOL10n.text("foodweb.region"),message:nil,preferredStyle:.alert)
        if deviceSession.snapshot.dashboard.info?.capabilities.contains("food_web_current")==true {
            menu.addAction(UIAlertAction(title:NOL10n.text("foodweb.current"),style:.default) { [weak self] _ in
                guard let self,self.canRun else { return }
                self.currentMode=true;self.currentPage=nil;self.page=nil;self.load(0)
            })
        }
        for id in NOFoodWebPage.biomes.sorted() {
            menu.addAction(UIAlertAction(title:regionName(id),style:.default) { [weak self] _ in
                guard let self,self.canRun else { return }
                self.currentMode=false;self.currentPage=nil;self.biome = id; self.page = nil; self.load(0)
            })
        }
        menu.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        present(menu,animated:true)
    }
    private func draw() {
        region.isEnabled = canRun; refreshButton.isEnabled = canRun
        NOLifePresentation.clear(body)
        if currentMode {
            body.addArrangedSubview(NOComponents.label(NOL10n.text("foodweb.current"),style:.headline))
            guard let page=currentPage else { return }
            body.addArrangedSubview(NOComponents.label(regionName(page.biomeId)+" · "+NOL10n.text("habitat.policy."+page.policy)+" · #"+String(page.snapshotId),secondary:true))
            body.addArrangedSubview(NOComponents.label(NOL10n.text("foodweb.currentHint"),secondary:true))
            for edge in page.items {
                body.addArrangedSubview(NOComponents.card([
                    NOComponents.label(name(edge.source)+" → "+name(edge.target),style:.headline),
                    NOComponents.label(NOL10n.text("foodweb.kind."+edge.kind),secondary:true),
                    NOLifePresentation.field("foodweb.coResident",NOL10n.text(edge.coResident ? "habitat.yes":"habitat.no")),
                    NOLifePresentation.field("foodweb.candidate",NOL10n.text(edge.policyCandidate ? "habitat.yes":"habitat.no")),
                    NOLifePresentation.field("foodweb.observed",String(edge.observedContacts))
                ]))
            }
            body.addArrangedSubview(NOComponents.label(String(page.items.isEmpty ? 0 : page.offset+1)+"–"+String(page.offset+page.items.count)+" / "+String(page.total),secondary:true))
            if page.offset>0 { let prev=NOComponents.button(NOL10n.text("foodweb.previous")) { [weak self] in self?.load(max(0,page.offset-20)) };prev.isEnabled=canRun;body.addArrangedSubview(prev) }
            if page.offset+page.items.count<page.total { let next=NOComponents.button(NOL10n.text("eco.nextLocal")) { [weak self] in self?.load(page.offset+page.items.count) };next.isEnabled=canRun;body.addArrangedSubview(next) }
            return
        }
        body.addArrangedSubview(NOComponents.label(regionName(biome),style:.headline))
        guard let page else { return }
        let lower = page.items.isEmpty ? 0 : page.offset+1
        body.addArrangedSubview(NOComponents.label("\(lower)–\(page.offset+page.items.count) / \(page.total)",secondary:true))
        for edge in page.items {
            let label = NOL10n.text("foodweb.kind."+edge.kind)
            let arrow = ["mutualism","cleaning","competition","cooperation"].contains(edge.kind) ? " ↔ " : " → "
            body.addArrangedSubview(NOComponents.card([NOComponents.label(label,style:.headline),NOComponents.label(name(edge.source)+arrow+name(edge.target),secondary:true)]))
        }
        if page.offset > 0 {
            let prev = NOComponents.button(NOL10n.text("foodweb.previous")) { [weak self] in self?.load(max(0,page.offset-20)) }
            prev.isEnabled = canRun; body.addArrangedSubview(prev)
        }
        if page.offset+page.items.count < page.total {
            let next = NOComponents.button(NOL10n.text("eco.nextLocal")) { [weak self] in self?.load(page.offset+page.items.count) }
            next.isEnabled = canRun; body.addArrangedSubview(next)
        }
    }
    private func load(_ offset: Int) {
        guard canRun,let generation else { return }
        let id=UUID(),session=deviceSession,selected=biome
        let useCurrent=currentMode
        let interactions=session.snapshot.dashboard.info?.capabilities.contains("food_web_current_interactions")==true
        let stamp=currentPage?.stamp
        let graphBlob=currentPage?.currentGraphBlob
        let extended=session.snapshot.dashboard.info?.capabilities.contains("food_web_extended")==true
        let command:NODeviceCommand=useCurrent ? .foodWebCurrent(offset:offset,limit:20,stamp:stamp,includeInteractions:interactions) : (extended ? .foodWebExtended(biome:selected,offset:offset,limit:20) : .foodWeb(biome:selected,offset:offset,limit:20))
        attempted=true; token=id; status.text=NOL10n.text("state.loading"); draw()
        Task { [weak self] in
            do {
                let raw=try await session.queryLife(command,generation:generation)
                if useCurrent {
                    let value=try NODeviceDecoder.decode(NOCurrentFoodWebPage.self,from:raw)
                    try value.validate(offset:offset,limit:20,expected:stamp,expectedInteractions:interactions,expectedGraphBlob:graphBlob)
                    guard let self,self.token==id,self.generation==generation,session.snapshot.connectionGeneration==generation,self.currentMode else { return }
                    self.currentPage=value;self.status.text=""
                } else {
                    let value=try NODeviceDecoder.decode(NOFoodWebPage.self,from:raw)
                    try value.validate(biome:selected,offset:offset,limit:20,expectedRevision:extended ? 2 : 1)
                    guard let self,self.token==id,self.generation==generation,session.snapshot.connectionGeneration==generation,self.biome==selected,!self.currentMode else { return }
                    self.page=value;self.status.text=""
                }
            } catch {
                guard let self,self.token==id,self.generation==generation else { return }
                if useCurrent {
                    self.currentPage=nil
                    self.status.text=NOL10n.text("foodweb.currentRefresh")
                } else { self.status.text=NOL10n.text(NOLifePresentation.error(error)) }
            }
            guard let self,self.token==id,self.generation==generation else { return }
            self.token=nil;self.draw()
        }
    }
}
