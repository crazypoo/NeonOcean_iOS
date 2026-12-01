import UIKit
@preconcurrency import CoreLocation
import LocalAuthentication

/// One visible owner-only wizard. No location is transmitted or persisted.
@MainActor
final class NOOceanSetupViewController: NODeviceAwareViewController, @preconcurrency CLLocationManagerDelegate {
    private typealias B = NOOceanBootstrap
    private let additionalWorld: Bool
    private var worldRevision: Int?
    init(deviceSession: NODeviceSession, additionalWorld: Bool = false) {
        self.additionalWorld=additionalWorld
        super.init(deviceSession:deviceSession)
    }
    required init?(coder: NSCoder) { nil }
    private let locationManager = CLLocationManager()
    private var locating=false
    private var locationTimer: Task<Void,Never>?
    private var pollTask: Task<Void,Never>?
    private var visible=false
    private var built=false
    private var running=false
    private var generation: UUID?
    private var deviceID: UUID?
    private var operation: UUID?
    private var status: B.Status?
    private var catalog: B.Catalog?
    private var regions: [B.Biome]=[]
    private var ocean: B.Ocean?
    private var biome: B.Biome?
    private var preview: B.Preview?
    private var recommendations: [String]=[]
    private var pending: B.Pending?
    private var attemptedStatus=false

    private let stateLabel=NOComponents.label("",style:.headline)
    private let feedback=NOComponents.label("",secondary:true)
    private let locationLabel=NOComponents.label("",secondary:true)
    private let oceanButton=UIButton(type:.system)
    private let biomeButton=UIButton(type:.system)
    private let mode=UISegmentedControl(items:["view","pet","natural"].map { NOL10n.text("setup.mode."+$0) })
    private let scale=UITextField()
    private let initialCount=UITextField()
    private let worldCapacity=UITextField()
    private let worldCapacityLabel=NOComponents.label(NOL10n.text("setup.worldCapacity"))
    private let initialLabel=NOComponents.label(NOL10n.text("setup.initialCount"))
    private let initialHint=NOComponents.label(NOL10n.text("setup.initialCountHint"),secondary:true)
    private var supportsInitial:Bool { deviceSession.snapshot.dashboard.info?.capabilities.contains("scale_initial_v1")==true }
    private let consent=UISwitch()
    private let ventField=UISwitch()
    private let ventLabel=NOComponents.label(NOL10n.text("setup.ventField"),secondary:true)
    private let previewBody=UIStackView()
    private lazy var locationButton=NOComponents.button(NOL10n.text("setup.location"),symbol:"location") { [weak self] in self?.locate() }
    private lazy var previewButton=NOComponents.button(NOL10n.text("setup.preview"),symbol:"list.bullet") { [weak self] in self?.requestPreview() }
    private lazy var confirmButton=NOComponents.button(NOL10n.text("setup.confirm"),symbol:"checkmark.circle") { [weak self] in self?.confirm() }
    private lazy var refreshButton=NOComponents.button(NOL10n.text("device.refresh"),symbol:"arrow.clockwise") { [weak self] in self?.refresh() }
    private lazy var reconnectButton=NOComponents.button(NOL10n.text("ble.reconnect"),symbol:"antenna.radiowaves.left.and.right") { [weak self] in self?.deviceSession.reconnect() }
    private lazy var doneButton=NOComponents.button(NOL10n.text("common.close")) { [weak self] in self?.navigationController?.popViewController(animated:true) }
    private var form: UIView?

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text(additionalWorld ? "worlds.create":"setup.title"))
        heading(NOL10n.text(additionalWorld ? "worlds.create":"setup.title"),detail:NOL10n.text(additionalWorld ? "worlds.createHint":"setup.intro"))
        addDeviceStatus()
        add(NOComponents.card([stateLabel,feedback,refreshButton,reconnectButton]))
        locationManager.delegate=self
        locationManager.desiredAccuracy=kCLLocationAccuracyKilometer
        locationLabel.text=NOL10n.text("setup.locationHint")
        for button in [oceanButton,biomeButton] {
            button.showsMenuAsPrimaryAction=true
            button.heightAnchor.constraint(greaterThanOrEqualToConstant:44).isActive=true
        }
        mode.selectedSegmentIndex=1
        scale.borderStyle = .roundedRect
        scale.keyboardType = .numberPad
        scale.text="1"
        scale.accessibilityLabel=NOL10n.text("setup.scale")
        scale.heightAnchor.constraint(greaterThanOrEqualToConstant:44).isActive=true
        initialCount.borderStyle = .roundedRect
        initialCount.keyboardType = .numberPad
        initialCount.text="200"
        initialCount.accessibilityLabel=NOL10n.text("setup.initialCount")
        initialCount.heightAnchor.constraint(greaterThanOrEqualToConstant:44).isActive=true
        initialCount.addAction(UIAction { [weak self] _ in self?.invalidatePreview() },for:.editingChanged)
        worldCapacity.borderStyle = .roundedRect
        worldCapacity.keyboardType = .numberPad
        worldCapacity.text="100"
        worldCapacity.accessibilityLabel=NOL10n.text("setup.worldCapacity")
        worldCapacity.heightAnchor.constraint(greaterThanOrEqualToConstant:44).isActive=true
        worldCapacity.addAction(UIAction { [weak self] _ in self?.invalidatePreview() },for:.editingChanged)
        consent.accessibilityLabel=NOL10n.text("setup.provisional")
        ventField.accessibilityLabel=NOL10n.text("setup.ventField")
        for control in [mode,consent,ventField] {
            control.addAction(UIAction { [weak self] _ in self?.invalidatePreview() },for:.valueChanged)
        }
        scale.addAction(UIAction { [weak self] _ in self?.invalidatePreview() },for:.editingChanged)
        previewBody.axis = .vertical
        previewBody.spacing=8
        let card=NOComponents.card([
            NOComponents.label(NOL10n.text("setup.step1"),style:.headline),locationLabel,locationButton,
            NOComponents.label(NOL10n.text("setup.ocean")),oceanButton,
            NOComponents.label(NOL10n.text("setup.biome")),biomeButton,
            NOComponents.label(NOL10n.text("setup.step2"),style:.headline),mode,
            ventLabel,ventField,
            NOComponents.label(NOL10n.text("setup.scale")),scale,
            NOComponents.label(NOL10n.text("setup.scaleHint"),secondary:true),
            initialLabel,initialCount,worldCapacityLabel,worldCapacity,initialHint,
            NOComponents.label(NOL10n.text("setup.provisional"),secondary:true),consent,
            previewButton,previewBody,confirmButton
        ])
        form=card;add(card);add(doneButton)
        built=true
        renderDevice(deviceSession.snapshot)
    }

    override func viewWillAppear(_ animated:Bool) {
        visible=true
        super.viewWillAppear(animated)
        attemptedStatus=false
        renderDevice(deviceSession.snapshot)
    }
    override func viewWillDisappear(_ animated:Bool) {
        visible=false
        locating=false
        locationTimer?.cancel();locationTimer=nil
        locationManager.stopUpdatingLocation()
        pollTask?.cancel();pollTask=nil
        super.viewWillDisappear(animated)
    }

    private func pendingKey(_ id:UUID)->String { (additionalWorld ? "neonocean.world.create.pending.":"neonocean.bootstrap.pending.")+id.uuidString.lowercased() }
    private func savePending(_ value:B.Pending) -> Bool {
        guard let deviceID,let bytes=try? JSONEncoder().encode(value) else { return false }
        UserDefaults.standard.set(bytes,forKey:pendingKey(deviceID))
        pending=value
        return true
    }
    private func clearPending() {
        if let deviceID { UserDefaults.standard.removeObject(forKey:pendingKey(deviceID)) }
        pending=nil
    }
    private func localized(_ names:[String:String])->String {
        let lang=Bundle.main.preferredLocalizations.first ?? "en"
        return names[lang] ?? names[lang.hasPrefix("zh-Hant") ? "zh-Hant" : lang.hasPrefix("zh") ? "zh-Hans":"en"] ?? names["en"] ?? "—"
    }
    private var canRun: Bool {
        let s=deviceSession.snapshot
        return visible && !running && generation != nil && s.connectionGeneration==generation && s.details?.stableID==deviceID && (additionalWorld ? s.worldsSupported:s.bootstrapSupported) && s.canQueryLife && s.canQueryScene
    }
    private var draft:B.Config? {
        guard let ocean,let biome,biome.oceanId==ocean.id,let raw=scale.text,let rate=Int(raw.trimmingCharacters(in:.whitespacesAndNewlines)),(1...365).contains(rate),(0..<3).contains(mode.selectedSegmentIndex),consent.isOn else { return nil }
        let enableVent = biome.runtime?.ventFieldAvailable == true && mode.selectedSegmentIndex == 2 && ventField.isOn
        var count:Int?
        var capacity:Int?
        if supportsInitial {
            guard let raw=initialCount.text,let value=Int(raw.trimmingCharacters(in:.whitespacesAndNewlines)),(1...1000).contains(value) else { return nil }
            guard let capacityText=worldCapacity.text,let capacityValue=Int(capacityText.trimmingCharacters(in:.whitespacesAndNewlines)),(1...1000).contains(capacityValue) else { return nil }
            count=value
            capacity=capacityValue
        }
        return .init(oceanId:ocean.id,biomeId:biome.id,mode:["view","pet","natural"][mode.selectedSegmentIndex],timeScale:rate,ventField:enableVent ? true : nil,initialCount:count,worldCapacity:capacity)
    }
    override func renderDevice(_ snapshot:NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        let next=snapshot.connectionGeneration
        let id=snapshot.details?.stableID
        if next != generation || id != deviceID {
            operation=nil;running=false;generation=next;deviceID=id
            status=nil;catalog=nil;regions=[];ocean=nil;biome=nil;preview=nil;worldRevision=nil
            attemptedStatus=false
            pollTask?.cancel();pollTask=nil
            locating=false;locationTimer?.cancel();locationTimer=nil;locationManager.stopUpdatingLocation()
            recommendations=[];locationLabel.text=NOL10n.text("setup.locationHint")
            mode.selectedSegmentIndex=1;scale.text="1";initialCount.text="200";worldCapacity.text="100";consent.isOn=false;ventField.isOn=false
            pending=id.flatMap { UserDefaults.standard.data(forKey:pendingKey($0)) }.flatMap { try? JSONDecoder().decode(B.Pending.self,from:$0) }
            if let pending {
                mode.selectedSegmentIndex=["view","pet","natural"].firstIndex(of:pending.config.mode) ?? 1
                scale.text=String(pending.config.timeScale);consent.isOn=true;ventField.isOn=pending.config.ventField == true
                initialCount.text=pending.config.initialCount.map { String($0) } ?? "200"
                worldCapacity.text=pending.config.worldCapacity.map { String($0) } ?? "100"
            }
            feedback.text=""
            drawPreview()
        }
        updateControls()
        if canRun && !attemptedStatus { refresh() }
    }
    private func updateControls() {
        let s=deviceSession.snapshot
        stateLabel.text = !s.bootstrapSupported ? NOL10n.text("setup.unavailable") : NOL10n.text("setup.state."+(status?.state ?? "checking"))
        if let config=status?.config,["generating","running"].contains(status?.state ?? "") {
            let name=catalog?.oceans.first(where:{$0.id==config.oceanId}).map{localized($0.names)} ?? config.oceanId
            stateLabel.text=(stateLabel.text ?? "")+"\n"+name+" · "+NOL10n.text("setup.mode."+config.mode)+" · "+String(config.timeScale)+"×"
        }
        let editing=status?.state=="paired" && status?.ownerBound==true && canRun
        form?.isHidden=status?.state != "paired"
        locationButton.isEnabled=editing && !locating
        oceanButton.isEnabled=editing && catalog != nil
        biomeButton.isEnabled=editing && !regions.isEmpty
        scale.isEnabled=editing;mode.isEnabled=editing;consent.isEnabled=editing
        initialLabel.isHidden = !supportsInitial; initialCount.isHidden = !supportsInitial; initialHint.isHidden = !supportsInitial
        initialCount.isEnabled = editing && supportsInitial
        worldCapacityLabel.isHidden = !supportsInitial; worldCapacity.isHidden = !supportsInitial
        worldCapacity.isEnabled = editing && supportsInitial
        let ventAvailable = biome?.runtime?.ventFieldAvailable == true && mode.selectedSegmentIndex == 2
        ventField.isHidden = !ventAvailable;ventLabel.isHidden = !ventAvailable
        ventField.isEnabled = editing && ventAvailable
        refreshButton.isEnabled=canRun
        reconnectButton.isHidden=s.phase == .ready
        reconnectButton.isEnabled=s.canStart
        previewButton.isEnabled=editing && draft != nil
        confirmButton.isEnabled=editing && preview?.ready==true && preview?.config==draft
        oceanButton.setTitle(ocean.map{localized($0.names)} ?? NOL10n.text("setup.chooseOcean"),for:.normal)
        biomeButton.setTitle(biome.map{localized($0.names)} ?? NOL10n.text("setup.chooseBiome"),for:.normal)
        let choices=catalog?.oceans ?? []
        oceanButton.menu=UIMenu(children:choices.map { value in
            let title=localized(value.names)+(recommendations.contains(value.id) ? " · "+NOL10n.text("setup.recommended"):"")
            return UIAction(title:title,state:ocean?.id==value.id ? .on:.off) { [weak self] _ in self?.selectOcean(value) }
        })
        biomeButton.menu=UIMenu(children:regions.map { value in
            UIAction(title:localized(value.names)+" · "+String(value.seedCapacity)+(value.runtime.map { " · "+NOL10n.text($0.ready ? "habitat.provisional":"habitat.previewOnly") } ?? ""),state:biome?.id==value.id ? .on:.off) { [weak self] _ in
                guard let self,self.canRun,self.status?.state=="paired" else { return }
                self.biome=value;self.ventField.isOn=false;self.invalidatePreview()
            }
        })
        if pending != nil && status?.state=="paired" && feedback.text?.isEmpty != false {
            feedback.text=NOL10n.text("setup.pendingRetry")
        }
    }
    private func invalidatePreview() { preview=nil;drawPreview();updateControls() }
    private func drawPreview() {
        NOLifePresentation.clear(previewBody)
        guard let preview else { return }
        previewBody.addArrangedSubview(NOComponents.label(NOL10n.text("setup.population")+": \(preview.count)",style:.headline))
        if let plan=preview.scalePlan {
            previewBody.addArrangedSubview(NOComponents.label(NOL10n.text("setup.initialCount") + ": \(plan.requestedInitial) / \(plan.maxFeasibleInitial)",secondary:true))
            previewBody.addArrangedSubview(NOComponents.label(NOL10n.text("setup.worldCapacity") + ": \(plan.requestedCapacity) / \(plan.runtimeLimit)",secondary:true))
            previewBody.addArrangedSubview(NOComponents.label(NOL10n.text("population.reserved") + ": \(plan.birthReserve)",secondary:true))
            previewBody.addArrangedSubview(NOComponents.label(NOL10n.text("population.scale.individuals") + ": \(plan.individualCount) · " + NOL10n.text("population.scale.proxies") + ": \(plan.proxyCount)",secondary:true))
            if let reason=plan.blockedReason {
                previewBody.addArrangedSubview(NOComponents.label(NOL10n.text("setup.scaleBlocked."+reason),secondary:true))
                let useSupported=NOComponents.button(NOL10n.text("setup.useSupportedInitial") + " · \(plan.maxFeasibleInitial)") { [weak self] in
                    guard let self,self.canRun,self.status?.state=="paired" else { return }
                    self.initialCount.text=String(plan.maxFeasibleInitial)
                    self.worldCapacity.text=String(plan.runtimeLimit)
                    self.invalidatePreview()
                }
                previewBody.addArrangedSubview(useSupported)
            }
        }
        for id in preview.population.keys.sorted() {
            previewBody.addArrangedSubview(NOComponents.label(NOLifePresentation.species(id)+" · \(preview.population[id] ?? 0)",secondary:true))
        }
        previewBody.addArrangedSubview(NOComponents.label(NOL10n.text(preview.ready ? "setup.ready":"setup.blocked"),secondary:true))
    }
    private func run(_ action:@escaping @MainActor (NODeviceSession,UUID) async throws -> Void, uncertain:Bool=false) {
        guard canRun,let generation,let deviceID else { return }
        let id=UUID(),session=deviceSession
        operation=id;running=true;feedback.text=NOL10n.text("state.loading");updateControls()
        Task { [weak self] in
            guard let self else { return }
            defer {
                if self.operation==id {
                    self.operation=nil;self.running=false;self.updateControls()
                }
            }
            do { try await action(session,generation) }
            catch {
                guard self.operation==id,self.generation==generation,self.deviceID==deviceID else { return }
                self.feedback.text=NOL10n.text(uncertain ? "setup.uncertain":"setup.queryError")
            }
        }
    }
    private func current(_ g:UUID,_ session:NODeviceSession) -> Bool {
        generation==g && session.snapshot.connectionGeneration==g && session.snapshot.details?.stableID==deviceID
    }
    private func refresh() {
        guard canRun else { return }
        attemptedStatus=true
        run { [weak self] session,g in
            guard let self else { return }
            let value: B.Status
            if self.additionalWorld {
                let bytes=try await session.queryLife(.worldList,generation:g)
                let list=try NODeviceDecoder.decode(NOWorlds.Listing.self,from:bytes)
                try list.validate()
                guard self.current(g,session) else { return }
                self.worldRevision=list.revision
                value=self.additionalStatus(list)
            } else {
                let bytes=try await session.queryLife(.bootstrapStatus,generation:g)
                value=try NODeviceDecoder.decode(B.Status.self,from:bytes)
                try value.validate()
            }
            guard self.current(g,session) else { return }
            self.applyStatus(value)
            if value.state=="paired",self.catalog==nil {
                let data=try await session.queryLife(.oceanCatalog,generation:g)
                let catalog=try NODeviceDecoder.decode(B.Catalog.self,from:data)
                try catalog.validate()
                guard self.current(g,session) else { return }
                self.catalog=catalog
                if let pending=self.pending,let ocean=catalog.oceans.first(where:{$0.id==pending.config.oceanId}) {
                    try await self.loadRegions(ocean,session:session,g:g)
                }
            }
        }
    }
    private func additionalStatus(_ list:NOWorlds.Listing)->B.Status {
        let request=pending?.request
        let completed=request != nil && (list.last?.command.requestId==request && list.last?.state=="completed" || list.worlds.contains { $0.id==request?.uuidString.lowercased() && ["active","paused"].contains($0.state) && !list.busy })
        let failed=request != nil && list.last?.command.requestId==request && list.last?.state=="failed"
        let state=completed ? "running":failed ? "error":list.busy ? "generating":list.worlds.count>=list.limit ? "error":"paired"
        let config=pending?.config
        return .init(schemaVersion:1,state:state,ownerBound:true,legacyWorld:nil,requestId:request,config:config,snapshotId:nil,error:nil)
    }
    private func applyStatus(_ value:B.Status) {
        status=value
        feedback.text=""
        if value.state=="running" {
            if let pending, value.requestId != pending.request { feedback.text=NOL10n.text("setup.otherWorld") }
            clearPending();preview=nil
            pollTask?.cancel();pollTask=nil
            deviceSession.refreshDashboard()
        } else if value.state=="generating" {
            preview=nil
            if let pending,value.requestId != pending.request { feedback.text=NOL10n.text("setup.otherWorld") }
            startPolling()
        } else if value.state=="error" {
            feedback.text=NOL10n.text(additionalWorld ? "worlds.failed":"setup.deviceError")
            if additionalWorld { clearPending() }
            pollTask?.cancel();pollTask=nil
        } else {
            pollTask?.cancel();pollTask=nil
        }
        updateControls()
    }
    private func startPolling() {
        guard visible,pollTask==nil else { return }
        pollTask=Task { [weak self] in
            for _ in 0..<60 {
                do { try await Task.sleep(for:.seconds(3)) } catch { return }
                guard let self,self.visible,self.status?.state=="generating" else { return }
                if self.canRun { self.refresh() }
            }
            guard let self,!Task.isCancelled else { return }
            self.pollTask=nil
            self.feedback.text=NOL10n.text("setup.pollLimit")
        }
    }
    private func selectOcean(_ value:B.Ocean) {
        guard canRun,status?.state=="paired" else { return }
        ocean=value;regions=[];biome=nil;ventField.isOn=false;invalidatePreview()
        run { [weak self] session,g in
            try await self?.loadRegions(value,session:session,g:g)
        }
    }
    private func loadRegions(_ value:B.Ocean,session:NODeviceSession,g:UUID) async throws {
        let data=try await session.queryLife(.oceanBiomes(value.id),generation:g)
        let result=try NODeviceDecoder.decode(B.Biomes.self,from:data)
        try result.validate(ocean:value)
        guard current(g,session) else { return }
        ocean=value;regions=result.biomes
        if let pending,pending.config.oceanId==value.id {
            biome=regions.first{$0.id==pending.config.biomeId}
        } else { biome=regions.first{$0.id==value.defaultBiome} }
        feedback.text="";invalidatePreview()
    }
    private func requestPreview() {
        guard canRun, status?.state=="paired",let draft,let biome else { return }
        view.endEditing(true)
        preview=nil;drawPreview()
        run { [weak self] session,g in
            let p:B.Preview
            if self?.additionalWorld==true {
                let receipt=try await session.queryScene(.world(.preview(draft)),generation:g)
                let result=try NODeviceDecoder.decode(NOWorlds.Preview.self,from:receipt.bytes)
                try result.validate(draft)
                guard let self,self.current(g,session) else { return }
                self.worldRevision=result.revision
                p = .init(schemaVersion:1,state:"configuring",config:result.config,previewToken:result.previewToken,population:result.population,count:result.count,ready:result.ready,provisional:true,blockedReason:result.scalePlan?.blockedReason,requirements:[],scalePlan:result.scalePlan)
            } else {
                let receipt=try await session.queryScene(.bootstrapPreview(draft),generation:g)
                p=try NODeviceDecoder.decode(B.Preview.self,from:receipt.bytes)
            }
            try p.validate(expected:draft,biome:biome)
            guard let self,self.current(g,session),self.draft==draft else { return }
            self.preview=p;self.feedback.text="";self.drawPreview()
        }
    }
    private func confirm() {
        guard canRun,status?.state=="paired",let preview,preview.ready,preview.config==draft,let generation,let deviceID else { return }
        let alert=UIAlertController(title:NOL10n.text("setup.confirm"),message:NOL10n.text(additionalWorld ? "worlds.createHint":"setup.confirmHint")+"\n"+(biome.map{localized($0.names)} ?? "")+" · \(preview.config.timeScale)× · \(preview.count)",preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        alert.addAction(UIAlertAction(title:NOL10n.text("binding.confirm"),style:.default) { [weak self] _ in
            Task { @MainActor [weak self] in
                let context=LAContext()
                var error:NSError?
                guard context.canEvaluatePolicy(.deviceOwnerAuthentication,error:&error),
                      (try? await context.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:NOL10n.text("setup.confirm"))) == true else { return }
                guard let self,self.canRun,self.generation==generation,self.deviceID==deviceID,self.preview?.previewToken==preview.previewToken,self.draft==preview.config,self.status?.state=="paired" else { return }
                self.submit(preview)
            }
        })
        present(alert,animated:true)
    }
    private func submit(_ p:B.Preview) {
        let record: B.Pending
        if let pending,pending.config==p.config { record=pending }
        else { record=B.Pending(request:UUID(),config:p.config) }
        guard savePending(record) else { feedback.text=NOL10n.text("setup.queryError");return }
        // Clear the actionable preview before sending. A failure must be reconciled
        // by an explicit status read, not by automatically retrying on BLE.
        preview=nil;drawPreview();status=nil
        run({ [weak self] session,g in
            if self?.additionalWorld==true {
                guard let self,let revision=self.worldRevision else { throw NOSceneFailure.invalid }
                let receipt=try await session.queryScene(.world(.create(record.config,token:p.previewToken,request:record.request,revision:revision)),generation:g)
                let list=try NODeviceDecoder.decode(NOWorlds.Listing.self,from:receipt.bytes)
                try list.validate()
                guard self.current(g,session),list.pending?.requestId==record.request || list.last?.command.requestId==record.request else { throw NOSceneFailure.uncertain }
                self.applyStatus(self.additionalStatus(list));return
            }
            let receipt=try await session.queryScene(.bootstrapConfirm(record.config,token:p.previewToken,request:record.request),generation:g)
            let value=try NODeviceDecoder.decode(B.Status.self,from:receipt.bytes)
            try value.validate()
            guard value.requestId==record.request,value.config==record.config,["generating","running"].contains(value.state) else { throw NOSceneFailure.uncertain }
            guard let self,self.current(g,session) else { return }
            self.applyStatus(value)
        },uncertain:true)
    }

    private func locate() {
        guard canRun,status?.state=="paired",!locating else { return }
        locating=true;locationLabel.text=NOL10n.text("state.loading");updateControls()
        locationTimer?.cancel()
        locationTimer=Task { [weak self] in
            do { try await Task.sleep(for:.seconds(20)) } catch { return }
            self?.finishLocation([])
        }
        switch locationManager.authorizationStatus {
        case .notDetermined: locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse,.authorizedAlways: locationManager.requestLocation()
        default: finishLocation([])
        }
    }
    func locationManagerDidChangeAuthorization(_ manager:CLLocationManager) {
        guard locating else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways,.authorizedWhenInUse: manager.requestLocation()
        case .denied,.restricted: finishLocation([])
        default: break
        }
    }
    func locationManager(_ manager:CLLocationManager,didUpdateLocations locations:[CLLocation]) {
        guard locating,visible,let loc=locations.last,loc.horizontalAccuracy>=0,loc.horizontalAccuracy<=100_000,abs(loc.timestamp.timeIntervalSinceNow)<120 else { finishLocation([]);return }
        finishLocation(B.recommendations(latitude:loc.coordinate.latitude,longitude:loc.coordinate.longitude))
    }
    func locationManager(_ manager:CLLocationManager,didFailWithError error:Error) { finishLocation([]) }
    private func finishLocation(_ values:[String]) {
        guard locating else { return }
        locating=false;locationTimer?.cancel();locationTimer=nil
        locationManager.stopUpdatingLocation()
        recommendations=values
        let labels=values.compactMap { id in catalog?.oceans.first(where:{$0.id==id}).map{localized($0.names)} }
        locationLabel.text=labels.isEmpty ? NOL10n.text("setup.locationFallback") : NOL10n.text("setup.recommended")+": "+labels.joined(separator:" / ")+"\n"+NOL10n.text("setup.locationApprox")
        updateControls()
    }
}
