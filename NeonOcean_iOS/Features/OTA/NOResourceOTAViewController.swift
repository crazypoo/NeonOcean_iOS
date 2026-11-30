import UIKit
import UniformTypeIdentifiers
import CryptoKit
import Compression
import Security
import LocalAuthentication

/// Local staging is exact signed bytes, not decoded/extracted package content.
/// Every mutating action has an explicit user entry point and server receipt.
@MainActor
final class NOResourceOTAViewController: NODeviceAwareViewController, UIDocumentPickerDelegate {
    private var record: NOResourceRecord?
    private var catalog: NOResourceCatalog?
    private var receipt: NOResourceV1.Ack?
    private var generation: UUID?
    private var task: Task<Void,Never>?
    private var token: UUID?
    private var loadFailed = false
    private var built = false
    private var offset = 0
    private var catalogRenderKey: String?
    private var requirementsCache: (digest: Data, value: NOResourcePackageRequirements?)?
    private let body = UIStackView()
    private let message = NOComponents.label("",secondary:true)
    private var drafts: [NOResourceStore.Draft] = []
    private let availabilityLabel = NOComponents.label("",secondary:true)
    private lazy var reconnectButton = NOComponents.button(NOL10n.text("ota.reconnectBLE"),symbol:"antenna.radiowaves.left.and.right") { [weak self] in self?.deviceSession.reconnect() }
    private lazy var pendingButton = NOComponents.button(NOL10n.text("ota.pendingDrafts"),symbol:"tray.full") { [weak self] in self?.showDrafts() }
    private let transferLabel = NOComponents.label("",secondary:true)
    private let progress = UIProgressView(progressViewStyle:.default)
    private lazy var createButton = NOComponents.button(NOL10n.text("creator.title"),symbol:"square.and.pencil") { [weak self] in self?.createPack() }
    private lazy var guidedButton = NOComponents.button(NOL10n.text("creator.send"),symbol:"sparkles") { [weak self] in self?.requestGuidedInstall() }
    private lazy var libraryButton = NOComponents.button(NOL10n.text("creator.library"),symbol:"books.vertical") { [weak self] in self?.showLibrary() }
    private lazy var importButton = NOComponents.button(NOL10n.text("ota.import"),symbol:"doc.badge.plus") { [weak self] in self?.pick() }
    private lazy var upload = NOComponents.button(NOL10n.text("ota.upload")) { [weak self] in
        guard let self,let record = self.record else { return }; self.run(.upload(record))
    }
    private lazy var query = NOComponents.button(NOL10n.text("ota.query")) { [weak self] in
        guard let self,let record = self.record else { return }; self.run(.query(record))
    }
    private lazy var verify = NOComponents.button(NOL10n.text("ota.verify")) { [weak self] in
        guard let self,let record = self.record else { return }; self.run(.verify(record))
    }
    private lazy var install = NOComponents.button(NOL10n.text("ota.install")) { [weak self] in
        guard let self,let record = self.record else { return }
        NOOTAPresentation.confirm(self,key:"ota.installConfirm") { [weak self] in self?.run(.install(record)) }
    }
    private lazy var cancel = NOComponents.button(NOL10n.text("ota.cancel")) { [weak self] in
        guard let self,let record = self.record else { return }
        NOOTAPresentation.confirm(self,key:"ota.cancelConfirm",destructive:true) { [weak self] in self?.run(.cancel(record)) }
    }
    private lazy var pause = NOComponents.button(NOL10n.text("ota.pause")) { [weak self] in self?.task?.cancel() }
    private lazy var remove = NOComponents.button(NOL10n.text("ota.clearLocal")) { [weak self] in self?.clear() }
    private lazy var revokeCreator = NOComponents.button(NOL10n.text("ota.creatorRevoke"),symbol:"key.slash") { [weak self] in
        guard let self else { return }
        NOOTAPresentation.confirm(self,key:"ota.creatorRevokeConfirm",destructive:true) { [weak self] in self?.run(.creatorRevoke) }
    }
    private lazy var refresh = NOComponents.button(NOL10n.text("ota.catalog"),symbol:"arrow.clockwise") { [weak self] in self?.run(.catalog) }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("ota.title")); heading(NOL10n.text("ota.title"),detail:NOL10n.text("ota.hint"))
        addDeviceStatus(); add(message); add(availabilityLabel); add(reconnectButton); add(pendingButton)
        add(NOComponents.card([transferLabel,progress,createButton,libraryButton,importButton,guidedButton,upload,query,verify,install,cancel,pause,remove]))
        add(refresh); add(revokeCreator); body.axis = .vertical; body.spacing = 12; add(body)
        reloadRecord()
        built = true; renderDevice(deviceSession.snapshot)
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if task == nil { reloadRecord(); if built { renderDevice(deviceSession.snapshot) } }
    }
    private func reloadRecord() {
        do { record = try NOResourceStore.load(); drafts = try NOResourceStore.drafts(); loadFailed = false }
        catch { loadFailed = true; message.text = NOL10n.text("ota.storage") }
    }
    private var canRun: Bool { task == nil && deviceSession.snapshot.canQueryResource && generation == deviceSession.snapshot.connectionGeneration }
    private var canStageOnline: Bool { canRun && !loadFailed && (record == nil || record?.terminal == true) }
    private func matches(_ snapshot: NODeviceSnapshot) -> Bool {
        guard let record,let details = snapshot.details else { return false }
        return record.device == (details.stableID ?? details.identifier) && record.slot == (details.authorization?.slot ?? 0)
    }
    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        if generation != snapshot.connectionGeneration {
            generation = snapshot.connectionGeneration; catalog = nil; receipt = nil; offset = 0; catalogRenderKey = nil
        }
        let active = canRun, own = matches(snapshot) && !loadFailed
        let block = snapshot.resourceBlockKey
        availabilityLabel.text = block.map(NOL10n.text) ?? (loadFailed ? NOL10n.text("ota.storage") : NOL10n.text("ota.ready"))
        reconnectButton.isHidden = !(snapshot.lanOnly || snapshot.phase != .ready)
        reconnectButton.isEnabled = task == nil && snapshot.active && snapshot.remembered != nil && !snapshot.lifeBusy && !snapshot.dashboard.loading && !snapshot.authorizationBusy && !snapshot.feedingReserved
        pendingButton.setTitle(NOL10n.text("ota.pendingDrafts") + " (\(drafts.count))",for:.normal)
        pendingButton.isEnabled = task == nil && !loadFailed && !drafts.isEmpty
        let compatibility = record.flatMap { compatibilityBlock($0.archive,digest:$0.digest) }
        let live = snapshot.resourceProgress
        let ack = (task != nil && live?.id == record?.id) ? live : receipt
        if let record {
            var text = record.name + "\n" + "\(record.archive.count) bytes · ID \(record.id)"
            if !own { text += "\n" + NOL10n.text("ota.wrongDevice") }
            if let compatibility { text += "\n" + NOL10n.text(compatibility) }
            if record.installAttempted && !record.terminal { text += "\n" + NOL10n.text("ota.installAttempted") }
            if let ack {
                text += "\n" + NOL10n.text("ota.phase." + String(ack.phase.rawValue)) + "\n\(ack.offset)/\(ack.size) bytes"
                progress.progress = Float(ack.offset)/Float(max(1,ack.size))
            } else { progress.progress = 0; text += "\n" + NOL10n.text("ota.queryHint") }
            transferLabel.text = text
        } else { transferLabel.text = NOL10n.text("ota.noArchive"); progress.progress = 0 }
        createButton.isEnabled = true // Local creation/export needs no device or authorization.
        importButton.isEnabled = task == nil && !loadFailed
        guidedButton.isEnabled = active && own && compatibility == nil && record?.terminal == false && record?.installAttempted == false && snapshot.details?.authorization?.role == .owner && record.map { NOChildLibrary.entry(filename:$0.name)?.archive == $0.archive } == true
        upload.isEnabled = active && own && compatibility == nil && record?.terminal == false && record?.installAttempted == false &&
            (receipt == nil || receipt?.phase == .receiving)
        query.isEnabled = active && own
        verify.isEnabled = active && own && receipt?.phase == .receiving && receipt?.offset == record?.archive.count
        install.isEnabled = active && own && receipt?.phase == .verified && record?.terminal == false
        cancel.isEnabled = active && own && [.receiving,.verified,.failed,.cancelled].contains(receipt?.phase ?? .empty)
        pause.isEnabled = task != nil
        remove.isEnabled = task == nil && !snapshot.lifeBusy && record != nil && !loadFailed
        refresh.isEnabled = active
        revokeCreator.isEnabled = active && catalog?.creatorAuthorization?.supported == true
        drawCatalog()
    }
    private func compatibilityBlock(_ archive: Data,digest: Data? = nil) -> String? {
        let requirements: NOResourcePackageRequirements?
        if let digest,let cached=requirementsCache,cached.digest==digest { requirements=cached.value }
        else {
            requirements=NOResourcePackageRequirements.inspect(archive)
            if let digest { requirementsCache=(digest,requirements) }
        }
        if let max=catalog?.capabilities?.maxArchive,archive.count>max { return "ota.packTooLargeForDevice" }
        return requirements?.blockKey(catalog:catalog)
    }
    // Offline signed drafts are not bound to a device until the user explicitly
    // chooses a connected owner session. Existing uncertain transfers are preserved.
    private func queue(_ name: String,archive: Data,bindIfPossible: Bool) throws -> Bool {
        guard !loadFailed,task == nil else { throw NOOTAError.storage }
        let draft = try NOResourceStore.Draft(name:name,archive:archive)
        try NOResourceStore.enqueue(draft)
        drafts = try NOResourceStore.drafts()
        let compatibility = bindIfPossible ? compatibilityBlock(archive) : nil
        if bindIfPossible,compatibility == nil,canStageOnline,let details = deviceSession.snapshot.details {
            let value = try NOResourceRecord(device:details.stableID ?? details.identifier,slot:details.authorization?.slot ?? 0,name:name,archive:archive)
            try NOResourceStore.save(value)
            record = value; receipt = nil
            try NOResourceStore.removeDraft(draft)
            drafts = try NOResourceStore.drafts()
            message.text = NOL10n.text("ota.staged")
            renderDevice(deviceSession.snapshot)
            return true
        }
        message.text = NOL10n.text("ota.draftSaved") + (compatibility.map { "\n" + NOL10n.text($0) } ?? "")
        renderDevice(deviceSession.snapshot)
        return false
    }
    private func createPack() {
        let originalGeneration = generation
        let creator = NOResourceCreatorViewController(launch:{ [weak self] in self?.requestGuidedInstall() }) { [weak self] name,archive in
            guard let self else { throw NOOTAError.unavailable }
            return try self.queue(name,archive:archive,bindIfPossible:originalGeneration != nil && self.generation == originalGeneration)
        }
        present(UINavigationController(rootViewController:creator),animated:true)
    }
    private func showLibrary() {
        let controller = NOChildLibraryViewController { [weak self] entry in
            guard let self else { throw NOOTAError.unavailable }
            _ = try self.queue(entry.filename,archive:entry.archive,bindIfPossible:true)
        }
        present(UINavigationController(rootViewController:controller),animated:true)
    }
    private func showDrafts() {
        guard task == nil,!loadFailed else { return }
        let sheet = UIAlertController(title:NOL10n.text("ota.pendingDrafts"),message:NOL10n.text("ota.draftHint"),preferredStyle:.actionSheet)
        for draft in drafts {
            sheet.addAction(UIAlertAction(title:draft.name,style:.default) { [weak self] _ in self?.chooseDraft(draft) })
        }
        sheet.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        sheet.popoverPresentationController?.sourceView = pendingButton
        sheet.popoverPresentationController?.sourceRect = pendingButton.bounds
        present(sheet,animated:true)
    }
    private func chooseDraft(_ draft: NOResourceStore.Draft) {
        let compatibility=compatibilityBlock(draft.archive)
        let alert = UIAlertController(title:draft.name,message:compatibility.map(NOL10n.text) ?? (canStageOnline ? NOL10n.text("ota.draftHint") : NOL10n.text(deviceSession.snapshot.resourceBlockKey ?? "ota.block.pending")),preferredStyle:.alert)
        let stage = UIAlertAction(title:NOL10n.text("creator.stage"),style:.default) { [weak self] _ in
            guard let self,self.canStageOnline else { return }
            do { _ = try self.queue(draft.name,archive:draft.archive,bindIfPossible:true) }
            catch { self.message.text = NOL10n.text(NOOTAPresentation.error(error)) }
        }
        stage.isEnabled = canStageOnline && compatibility == nil; alert.addAction(stage)
        alert.addAction(UIAlertAction(title:NOL10n.text("creator.removeLocal"),style:.destructive) { [weak self] _ in
            guard let self else { return }
            do { try NOResourceStore.removeDraft(draft); self.reloadRecord(); self.renderDevice(self.deviceSession.snapshot) }
            catch { self.message.text = NOL10n.text(NOOTAPresentation.error(error)) }
        })
        alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        present(alert,animated:true)
    }
    private func requestGuidedInstall() {
        guard canRun,let record,matches(deviceSession.snapshot),!record.terminal,!record.installAttempted,
              deviceSession.snapshot.details?.authorization?.role == .owner,
              let entry = NOChildLibrary.entry(filename:record.name),entry.archive == record.archive else { return }
        if let block=compatibilityBlock(record.archive,digest:record.digest) { message.text=NOL10n.text(block); return }
        let targetWorld = deviceSession.snapshot.dashboard.status?.world
        let scoped = deviceSession.snapshot.dashboard.info?.capabilities.contains("world_context_v1") == true
        if !entry.scene && scoped && targetWorld == nil { message.text = NOL10n.text("creator.installedCheck"); return }
        NOOTAPresentation.confirm(self,key:entry.scene ? "creator.confirmScene" : "creator.confirmCreature") { [weak self] in
            Task { @MainActor [weak self] in
                let context = LAContext()
                var error: NSError?
                guard context.canEvaluatePolicy(.deviceOwnerAuthentication,error:&error),
                      (try? await context.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:NOL10n.text("creator.parent"))) == true else {
                    self?.message.text = NOL10n.text("creator.parentRequired"); return
                }
                guard let self,self.record?.id == record.id,self.record?.digest == record.digest else { return }
                self.guidedInstall(record,entry:entry,targetWorld:targetWorld,scoped:scoped)
            }
        }
    }
    private func guidedInstall(_ record: NOResourceRecord,entry: NOChildLibrary.Entry,targetWorld: NOPopulationWorld?,scoped: Bool) {
        guard canRun,let generation,matches(deviceSession.snapshot),self.record?.id == record.id,self.record?.digest == record.digest,
              !record.installAttempted,!record.terminal,entry.archive == record.archive,deviceSession.snapshot.details?.authorization?.role == .owner else { return }
        if let block=compatibilityBlock(record.archive,digest:record.digest) { message.text=NOL10n.text(block); return }
        let id = UUID(),session = deviceSession
        token = id; message.text = NOL10n.text("state.loading")
        task = Task { @MainActor [weak self] in
            var installed = false
            var admissionMessage:String?
            do {
                @MainActor func check() throws {
                    try Task.checkCancellation()
                    guard session.snapshot.connectionGeneration == generation,session.snapshot.active,
                          session.snapshot.details?.authorization?.role == .owner else { throw NOOTAError.uncertain }
                }
                @MainActor func transfer(_ action: NOResourceAction,phase: NOResourceV1.Phase) async throws -> NOResourceV1.Ack {
                    try check()
                    guard case .transfer(let ack) = try await session.queryResource(action,generation:generation),
                          ack.status == .ok,ack.phase == phase,ack.offset == record.archive.count else { throw NOOTAError.uncertain }
                    return ack
                }
                _ = try await transfer(.upload(record),phase:.receiving)
                _ = try await transfer(.verify(record),phase:.verified)
                let ack = try await transfer(.install(record),phase:.installed)
                installed = true
                self?.receipt = ack
                if !entry.scene {
                    // Installation is durable. Query authoritative population before one explicit add.
                    // Never retry a mutation, including after a disconnect or revision conflict.
                    try check()
                    // Older firmware may auto-spawn on installation. Never
                    // silently add another animal when that capability is absent.
                    guard session.snapshot.dashboard.info?.capabilities.contains("population_exact_v1") == true else {
                        admissionMessage="creator.installedLegacy"
                        throw NOOTAError.uncertain
                    }
                    let command=NOPopulationCommand.catalogSpecies(entry.resourceID)
                    var reply:NOPopulationReply?
                    // Registry poll is asynchronous. Retry only the read, at
                    // most three times; the mutation is sent once.
                    for attempt in 0..<3 {
                        try check()
                        let receipt=try await session.queryScene(.population(command),generation:generation)
                        let result=try NODeviceDecoder.decode(NOPopulationReply.self,from:receipt.bytes)
                        try result.validate(for:command)
                        guard !scoped || (targetWorld != nil && result.world==targetWorld) else { throw NOOTAError.uncertain }
                        guard result.ok else { throw NOOTAError.uncertain }
                        reply=result
                        if result.species?.first?.engineLoaded==true { break }
                        if attempt<2 { try await Task.sleep(for:.seconds(1)) }
                    }
                    guard let reply,let item=reply.species?.first,item.engineLoaded==true,
                          let revision=reply.revision,let capacity=reply.capacity else {
                        admissionMessage="creator.engineNotLoaded"
                        throw NOOTAError.uncertain
                    }
                    guard capacity>0 else { admissionMessage="population.error.capacity_full";throw NOOTAError.uncertain }
                    guard item.available else { admissionMessage="population.error."+(item.habitatReason ?? "invalid");throw NOOTAError.uncertain }
                    try check()
                    let add=NOPopulationCommand.add(species:entry.resourceID,count:1,revision:revision,request:UUID(),world:reply.world)
                    let response=try await session.queryScene(.population(add),generation:generation)
                    let result=try NODeviceDecoder.decode(NOPopulationReply.self,from:response.bytes)
                    try result.validate(for:add)
                    guard result.ok,result.affected?.count==1 else {
                        if let reason=result.error,reason != "engine_uncertain" { admissionMessage="population.error."+reason }
                        throw NOOTAError.uncertain
                    }
                }
                guard let self,self.token == id else { return }
                self.message.text = NOL10n.text(entry.scene ? "creator.sceneInstalled" : "creator.swimming")
                self.transferLabel.alpha = 0.2
                UIView.animate(withDuration:0.8) { self.transferLabel.alpha = 1 }
            } catch {
                guard let self,self.token == id else { return }
                if installed,let key=admissionMessage {
                    let reason=NOL10n.text(key)
                    self.message.text=NOL10n.text("creator.installedSeparate")+" · "+(reason==key ? NOL10n.text("creator.installedCheck") : reason)
                } else { self.message.text = NOL10n.text(installed ? "creator.installedCheck" : NOOTAPresentation.error(error)) }
            }
            guard let self,self.token == id else { return }
            self.task = nil; self.token = nil; self.catalog = nil; self.catalogRenderKey = nil
            self.reloadRecord(); self.renderDevice(session.snapshot)
        }
        renderDevice(session.snapshot)
    }
    private func pick() {
        guard task == nil,!loadFailed else { return }
        let type = UTType(filenameExtension:"neonpack") ?? .data
        let picker = UIDocumentPickerViewController(forOpeningContentTypes:[type,.data],asCopy:true)
        picker.allowsMultipleSelection = false; picker.delegate = self
        present(picker,animated:true)
    }
    func documentPicker(_ controller: UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) {
        guard task == nil,!loadFailed,let url = urls.first else { return }
        do {
            let draft = try NOResourceStore.readArchive(url)
            _ = try queue(draft.name,archive:draft.archive,bindIfPossible:true)
        } catch { message.text = NOL10n.text(NOOTAPresentation.error(error)) }
        renderDevice(deviceSession.snapshot)
    }
    private func clear() {
        guard task == nil,!deviceSession.snapshot.lifeBusy,let record else { return }
        let action: @MainActor ()->Void = { [weak self] in
            guard let self,self.task == nil,!self.deviceSession.snapshot.lifeBusy else { return }
            do { try NOResourceStore.clear(); self.record = nil; self.receipt = nil; self.message.text = "" }
            catch { self.message.text = NOL10n.text("ota.storage") }
            self.renderDevice(self.deviceSession.snapshot)
        }
        if record.terminal { action() }
        else { NOOTAPresentation.confirm(self,key:"ota.discardConfirm",destructive:true,action:action) }
    }
    private func run(_ action: NOResourceAction) {
        switch action {
        case .upload,.install,.select,.cancel,.creatorRevoke,.creatorAuthorize:
            guard canRun,let generation else { return }
            Task { @MainActor [weak self] in
                guard let self,await NOParentApproval.request() else { self?.message.text = NOL10n.text("creator.parentRequired"); return }
                guard self.generation == generation,self.deviceSession.snapshot.connectionGeneration == generation else { return }
                if let original = action.record {
                    guard self.record?.id == original.id,self.record?.digest == original.digest else { return }
                }
                self.runApproved(action)
            }
        default: runApproved(action)
        }
    }
    private func runApproved(_ action: NOResourceAction) {
        guard canRun,let generation else { return }
        if action.record != nil && (loadFailed || !matches(deviceSession.snapshot)) { return }
        if case .upload(let record)=action,let block=compatibilityBlock(record.archive,digest:record.digest) { message.text=NOL10n.text(block); return }
        let id = UUID(),session = deviceSession
        token = id; message.text = NOL10n.text("state.loading")
        if case .select = action { catalog = nil }
        if case .catalog = action { catalog = nil; offset = 0 }
        task = Task { [weak self] in
            do {
                let result = try await session.queryResource(action,generation:generation)
                guard let self,self.token == id else { return }
                if session.snapshot.connectionGeneration == generation {
                    switch result {
                    case .transfer(let ack):
                        self.receipt = ack
                        self.message.text = NOL10n.text(ack.phase == .installed ? "ota.installed" : ack.phase == .verified ? "ota.verified" : "ota.phase." + String(ack.phase.rawValue))
                        if ack.phase == .installed { self.catalog = nil }
                    case .catalog(let catalog):
                        self.catalog = catalog; self.offset = 0; self.message.text = ""
                        if let authorization = catalog.creatorAuthorization,let fingerprint = authorization.fingerprint {
                            let key = try NOResourceCreator.signingKey().publicKey.rawRepresentation
                            let local = SHA256.hash(data:key).map { String(format:"%02x",$0) }.joined()
                            if local != fingerprint { self.message.text = NOL10n.text("ota.creatorConflict") }
                        }
                    case .selected:
                        self.catalog = nil
                        if case .creatorRevoke = action {
                            // Revocation discards incomplete server staging. Keep exact
                            // local bytes; restage only if no install was attempted.
                            if let old = self.record,self.matches(session.snapshot),!old.terminal,!old.installAttempted {
                                let next = try NOResourceRecord(device:old.device,slot:old.slot,name:old.name,archive:old.archive)
                                try NOResourceStore.save(next)
                                self.record = next; self.receipt = nil
                            }
                            self.message.text = NOL10n.text("ota.creatorRevoked")
                        } else { self.message.text = NOL10n.text("ota.selectionReceipt") }
                    }
                } else { self.message.text = NOL10n.text("ota.uncertain") }
            } catch {
                guard let self,self.token == id else { return }
                self.receipt = nil; self.message.text = NOL10n.text(Task.isCancelled ? "ota.paused" : NOOTAPresentation.error(error))
            }
            guard let self,self.token == id else { return }
            self.task = nil; self.token = nil; self.reloadRecord(); self.renderDevice(session.snapshot)
        }
        renderDevice(session.snapshot)
    }
    private func drawCatalog() {
        let key = catalog.map { "\($0.revision):\(offset):\(canRun):\($0.species.count):\($0.scenes?.count ?? 0):\($0.creatorAuthorization?.fingerprint ?? "-")" } ?? "empty"
        guard catalogRenderKey != key else { return }
        catalogRenderKey = key
        NOLifePresentation.clear(body)
        guard let catalog else { return }
        let items = catalog.species.map{("ota.creature",$0)} + (catalog.scenes ?? []).map{("ota.scene",$0)}
        body.addArrangedSubview(NOComponents.label(NOL10n.text("scene.revision") + " \(catalog.revision) · \(items.count)",secondary:true))
        if let engineVersion = catalog.engineVersion {
            body.addArrangedSubview(NOComponents.label(NOL10n.text("ota.engineVersion") + " " + engineVersion,secondary:true))
        }
        if let authorization = catalog.creatorAuthorization {
            body.addArrangedSubview(NOComponents.label(NOL10n.text(authorization.fingerprint == nil ? "ota.creatorNotAuthorized" : "ota.creatorAuthorized"),secondary:true))
        }
        if catalog.supportsDynamicRespiration {
            body.addArrangedSubview(NOComponents.label(NOL10n.text("ota.dynamicRespirationSupported"),secondary:true))
        }
        if catalog.supportsGroupOrganization {
            body.addArrangedSubview(NOComponents.label(NOL10n.text("ota.groupOrganizationSupported"),secondary:true))
        }
        if catalog.supportsExtendedProfiles {
            body.addArrangedSubview(NOComponents.label(NOL10n.text("ota.extendedProfilesSupported"),secondary:true))
        }
        if catalog.supportsAuthoredProfiles {
            body.addArrangedSubview(NOComponents.label(NOL10n.text("ota.authoredProfilesSupported"),secondary:true))
        }
        if catalog.supportsRegionalFoodWeb {
            body.addArrangedSubview(NOComponents.label(NOL10n.text("ota.regionalFoodWebSupported"),secondary:true))
        }
        if catalog.supportsRegionalHabitat {
            body.addArrangedSubview(NOComponents.label(NOL10n.text("ota.regionalHabitatSupported"),secondary:true))
        }
        if items.isEmpty { body.addArrangedSubview(NOComponents.label(NOL10n.text("ota.emptyCatalog"),secondary:true)) }
        for (kind,item) in items.dropFirst(offset).prefix(12) {
            var views: [UIView] = [NOComponents.label(kind == "ota.creature" ? (item.displayName ?? NOLifePresentation.species(item.id)) : NOScenePresentation.name(item.id),style:.headline),
                NOComponents.label(NOL10n.text(kind) + " · " + (item.active ?? NOL10n.text("ota.inactive")),secondary:true)]
            if !item.canActivate {
                views.append(NOComponents.label(NOL10n.text("ota.shadowed"),secondary:true))
            }
            let versions = item.versions.sorted { a,b in
                guard let x = try? NOResourceVersion(a),let y = try? NOResourceVersion(b) else { return a < b }
                return x > y
            }
            for version in versions {
                let button = NOComponents.button(version + (version == item.active ? " ✓" : "")) { [weak self] in self?.select(item,version:version) }
                button.isEnabled = canRun && item.canActivate && version != item.active; views.append(button)
            }
            if kind=="ota.creature",item.active != nil {
                let add=NOComponents.button(NOL10n.text("ota.addInstalled"),symbol:"plus.circle") { [weak self] in self?.reviewInstalled(item) }
                add.isEnabled=canRun && item.canActivate && deviceSession.snapshot.canQueryScene && deviceSession.snapshot.dashboard.info?.capabilities.contains("population_exact_v1")==true
                views.append(add)
            }
            let off = NOComponents.button(NOL10n.text("ota.deactivate")) { [weak self] in self?.select(item,version:nil) }
            off.isEnabled = canRun && item.active != nil; views.append(off)
            body.addArrangedSubview(NOComponents.card(views))
        }
        if offset > 0 {
            body.addArrangedSubview(NOComponents.button(NOL10n.text("life.previous")) { [weak self] in
                guard let self else { return }; self.offset = max(0,self.offset-12); self.drawCatalog()
            })
        }
        if offset+12 < items.count {
            body.addArrangedSubview(NOComponents.button(NOL10n.text("eco.nextLocal")) { [weak self] in
                guard let self else { return }; self.offset += 12; self.drawCatalog()
            })
        }
    }
    private func reviewInstalled(_ entry:NOResourceEntry) {
        guard canRun,let generation,entry.active != nil,deviceSession.snapshot.canQueryScene,
              deviceSession.snapshot.details?.authorization?.role == .owner,
              deviceSession.snapshot.dashboard.info?.capabilities.contains("population_exact_v1")==true else { return }
        let id=UUID(),session=deviceSession,world=session.snapshot.dashboard.status?.world
        token=id;message.text=NOL10n.text("state.loading")
        task=Task { @MainActor [weak self] in
            do {
                let command=NOPopulationCommand.catalogSpecies(entry.id)
                let response=try await session.queryScene(.population(command),generation:generation)
                let reply=try NODeviceDecoder.decode(NOPopulationReply.self,from:response.bytes)
                try reply.validate(for:command)
                guard let self,self.token==id,session.snapshot.connectionGeneration==generation else { return }
                self.task=nil;self.token=nil;self.catalogRenderKey=nil;self.renderDevice(session.snapshot)
                guard reply.ok,reply.world==world,let item=reply.species?.first,item.engineLoaded==true,
                      let revision=reply.revision,let capacity=reply.capacity else {
                    self.message.text=NOL10n.text("creator.engineNotLoaded");return
                }
                let reasons=item.habitatDiagnostic?.reasons ?? []
                let text=reasons.map { key in
                    let localized=NOL10n.text("population.error."+key)
                    return localized=="population.error."+key ? key : localized
                }.joined(separator:" · ")
                let risk=item.habitatDiagnostic?.risk ?? "unknown"
                let hint=NOL10n.text("population.capacity")+": "+String(capacity)+"\n"+NOL10n.text("habitat.risk")+": "+NOL10n.text("habitat.diagnostic."+risk)+(text.isEmpty ? "" : "\n"+text)
                guard item.available,capacity>0 else {
                    self.message.text=NOL10n.text("creator.installedSeparate")+" · "+(capacity==0 ? NOL10n.text("population.error.capacity_full") : hint)
                    return
                }
                let alert=UIAlertController(title:entry.displayName ?? NOLifePresentation.species(entry.id),message:hint,preferredStyle:.alert)
                alert.addTextField { $0.text="1";$0.keyboardType = .numberPad }
                alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
                alert.addAction(UIAlertAction(title:NOL10n.text("population.add"),style:.default) { [weak self,weak alert] _ in
                    guard let self,let count=Int(alert?.textFields?.first?.text ?? ""), (1...min(12,capacity)).contains(count) else { return }
                    self.confirmInstalledAdd(entry.id,count:count,revision:revision,world:world,generation:generation)
                })
                self.present(alert,animated:true)
            } catch {
                guard let self,self.token==id else { return }
                self.task=nil;self.token=nil;self.catalogRenderKey=nil
                self.message.text=NOL10n.text(NOLifePresentation.error(error));self.renderDevice(session.snapshot)
            }
        }
        renderDevice(session.snapshot)
    }
    private func confirmInstalledAdd(_ species:String,count:Int,revision:Int,world:NOPopulationWorld?,generation:UUID) {
        Task { @MainActor [weak self] in
            let auth=LAContext();var error:NSError?
            guard auth.canEvaluatePolicy(.deviceOwnerAuthentication,error:&error),
                  (try? await auth.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:NOL10n.text("creator.parent")))==true,
                  let self,self.canRun,self.generation==generation,self.deviceSession.snapshot.dashboard.status?.world==world,
                  self.deviceSession.snapshot.details?.authorization?.role == .owner else { return }
            let id=UUID(),session=self.deviceSession
            self.token=id;self.message.text=NOL10n.text("state.loading")
            self.task=Task { @MainActor [weak self] in
                do {
                    let command=NOPopulationCommand.add(species:species,count:count,revision:revision,request:UUID(),world:world)
                    let response=try await session.queryScene(.population(command),generation:generation)
                    let result=try NODeviceDecoder.decode(NOPopulationReply.self,from:response.bytes)
                    try result.validate(for:command)
                    guard let self,self.token==id else { return }
                    if result.ok { self.message.text=NOL10n.text("population.saved") }
                    else {
                        let key="population.error."+(result.error ?? "invalid")
                        let text=NOL10n.text(key)
                        self.message.text=text==key ? NOL10n.text("scene.uncertain") : text
                    }
                } catch {
                    guard let self,self.token==id else { return }
                    self.message.text=NOL10n.text("scene.uncertain")
                }
                guard let self,self.token==id else { return }
                self.task=nil;self.token=nil;self.catalogRenderKey=nil;self.renderDevice(session.snapshot)
            }
            self.renderDevice(session.snapshot)
        }
    }
    private func select(_ entry: NOResourceEntry,version: String?) {
        guard canRun,version == nil || entry.canActivate else { return }
        NOOTAPresentation.confirm(self,key:version == nil ? "ota.deactivateConfirm" : "ota.selectConfirm",destructive:version == nil) { [weak self] in
            self?.run(.select(entry,version:version))
        }
    }
}


// Creator keys are distinct from binding credentials and software OTA signing keys.
// The operator provisions only the exported public key on the Pi; no private key leaves Keychain.
@MainActor
enum NOResourceCreator {
    static func signingKey() throws -> Curve25519.Signing.PrivateKey {
        let base: [String:Any] = [kSecClass as String:kSecClassGenericPassword,
                                 kSecAttrService as String:"NeonOcean.ResourceCreator",
                                 kSecAttrAccount as String:"ed25519-v1"]
        var lookup = base
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary,&item)
        if status == errSecSuccess {
            guard let raw = item as? Data else { throw NOOTAError.storage }
            return try Curve25519.Signing.PrivateKey(rawRepresentation:raw)
        }
        guard status == errSecItemNotFound else { throw NOOTAError.storage }
        let key = Curve25519.Signing.PrivateKey()
        var add = base
        add[kSecValueData as String] = key.rawRepresentation
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(add as CFDictionary,nil) == errSecSuccess else { throw NOOTAError.storage }
        return key
    }

    static func publicPEM() throws -> String {
        let key = try signingKey()
        var der = Data([0x30,0x2a,0x30,0x05,0x06,0x03,0x2b,0x65,0x70,0x03,0x21,0x00])
        der.append(key.publicKey.rawRepresentation)
        return "-----BEGIN PUBLIC KEY-----\n" + der.base64EncodedString() + "\n-----END PUBLIC KEY-----\n"
    }

    static func build(payload: String,scene: Bool,version: String,dependencies: String, key: Curve25519.Signing.PrivateKey? = nil) throws -> (String,Data) {
        let raw = Data(payload.utf8)
        guard raw.count <= 16*1024,
              let object = try JSONSerialization.jsonObject(with:raw) as? [String:Any],
              let id = object["id"] as? String,
              id.range(of:"^[a-z][a-z0-9_]{0,47}$",options:.regularExpression) != nil,
              validVersion(version),
              dependencies.utf8.count <= 16*1024,
              let deps = try JSONSerialization.jsonObject(with:Data(dependencies.utf8)) as? [String:String],
              deps.count <= 16,
              deps.allSatisfy({ $0.key != id && $0.key.range(of:"^[a-z][a-z0-9_]{0,47}$",options:.regularExpression) != nil && validVersion($0.value) })
        else { throw NOOTAError.invalid }
        let fields: Set<String> = scene ? ["schemaVersion","id","name","visual","environment","rules","population","decorations"] :
            ["id","shape","color","scale","speed","food","count","school","min_y","max_y"]
        let actual = Set(object.keys)
        let extended = !scene && (object["displayName"] != nil || object["appearance"] != nil)
        let v2 = !scene && !actual.isDisjoint(with:NOResourceProfilesV2.fields)
        guard fields.isSubset(of:actual),actual.isSubset(of:scene ? fields : fields.union(["displayName","appearance","habitat","trophic"]).union(NOResourceProfilesV2.fields)) else { throw NOOTAError.invalid }
        if v2 {
            guard let shape = object["shape"] as? String else { throw NOOTAError.invalid }
            try NOResourceProfilesV2.validate(object,shape:shape)
        }
        if let rawHabitat = object["habitat"] {
            guard let habitat = rawHabitat as? [String:Any],
                  Set(habitat.keys) == Set(["biomes","temperatureC","salinityPSU","depthMeters"]) else { throw NOOTAError.invalid }
            let data = try JSONSerialization.data(withJSONObject:habitat)
            try JSONDecoder().decode(NORegionalResourceHabitat.self,from:data).validate()
        }
        if let rawTrophic = object["trophic"] {
            guard object["habitat"] != nil,let trophic = rawTrophic as? [String:Any],
                  Set(trophic.keys) == Set(["role","stocks","prey"]),
                  let shape = object["shape"] as? String,let food = object["food"] as? [String] else { throw NOOTAError.invalid }
            let bytes = try JSONSerialization.data(withJSONObject:trophic)
            try JSONDecoder().decode(NORegionalResourceTrophic.self,from:bytes).validate(id:id,shape:shape,food:food,dependencies:deps)
        }
        if let rawName = object["displayName"] {
            guard let name = rawName as? String,NOPlayfulResourceDraft.validName(name) else { throw NOOTAError.invalid }
        }
        if let rawAppearance = object["appearance"] {
            guard let appearance = rawAppearance as? [String:String],Set(appearance.keys) == ["pattern","accent","finColor"],
                  let pattern = appearance["pattern"],NOPlayfulResourceDraft.patterns.contains(pattern),
                  let accent = appearance["accent"],let fin = appearance["finColor"],
                  NOSceneSchema.color(accent),NOSceneSchema.color(fin) else { throw NOOTAError.invalid }
        }
        if scene {
            _ = try NOScenePresentation.parseConfig(payload)
        }
        let payloadName = scene ? "scene.json" : "creature.json"
        let body = try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys])
        let digest = SHA256.hash(data:body).map { String(format:"%02x",$0) }.joined()
        let manifest: [String:Any] = ["schemaVersion":v2 ? 2 : 1,"packageType":scene ? "scene" : "creature",
            "speciesId":id,"packageVersion":version,"minEngineVersion":v2 ? "2.0.0" : scene ? "1.2.0" : (object["trophic"] != nil ? "1.5.0" : (object["habitat"] != nil ? "1.4.0" : (extended ? "1.3.0" : "1.1.0"))),
            "dependencies":deps,"files":[payloadName:digest]]
        let manifestBytes = try JSONSerialization.data(withJSONObject:manifest,options:[.sortedKeys])
        let signer = try key ?? signingKey()
        let signature = try signer.signature(for:manifestBytes)
        let archive = try zip([("manifest.json",manifestBytes),(payloadName,body),("signature.bin",signature)])
        return ("\(id)-\(version).neonpack",archive)
    }

    private static func validVersion(_ text: String) -> Bool {
        let parts = text.split(separator:".",omittingEmptySubsequences:false)
        return parts.count == 3 && parts.allSatisfy {
            $0.range(of:"^(0|[1-9][0-9]{0,4})$",options:.regularExpression) != nil && (Int($0) ?? 65536) <= 65535
        } && text != "65535.65535.65535"
    }

    // Three bounded, stored ZIP entries. No external library or compression needed.
    private static func zip(_ entries: [(String,Data)]) throws -> Data {
        var archive = Data(), directory = Data()
        for (name,bytes) in entries {
            let n = Data(name.utf8)
            guard !bytes.isEmpty,bytes.count <= 16*1024,n.count <= 64 else { throw NOOTAError.invalid }
            let checksum = crc32(bytes), size = UInt32(bytes.count), offset = UInt32(archive.count)
            put32(0x04034b50,&archive); put16(20,&archive)
            put16(0,&archive); put16(0,&archive); put16(0,&archive); put16(0x21,&archive)
            put32(checksum,&archive); put32(size,&archive); put32(size,&archive)
            put16(UInt16(n.count),&archive); put16(0,&archive); archive.append(n); archive.append(bytes)
            put32(0x02014b50,&directory); put16(20,&directory); put16(20,&directory)
            put16(0,&directory); put16(0,&directory); put16(0,&directory); put16(0x21,&directory)
            put32(checksum,&directory); put32(size,&directory); put32(size,&directory)
            put16(UInt16(n.count),&directory); put16(0,&directory); put16(0,&directory)
            put16(0,&directory); put16(0,&directory); put32(0,&directory); put32(offset,&directory)
            directory.append(n)
        }
        let start = UInt32(archive.count)
        archive.append(directory)
        put32(0x06054b50,&archive); put16(0,&archive); put16(0,&archive)
        put16(UInt16(entries.count),&archive); put16(UInt16(entries.count),&archive)
        put32(UInt32(directory.count),&archive); put32(start,&archive); put16(0,&archive)
        guard archive.count <= NOResourceV1.maxArchive else { throw NOOTAError.invalid }
        return archive
    }
    private static func put16(_ n: UInt16,_ d: inout Data) {
        d.append(UInt8(truncatingIfNeeded:n)); d.append(UInt8(truncatingIfNeeded:n >> 8))
    }
    private static func put32(_ n: UInt32,_ d: inout Data) {
        put16(UInt16(truncatingIfNeeded:n),&d); put16(UInt16(truncatingIfNeeded:n >> 16),&d)
    }
    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xffffffff
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ ((crc & 1) == 1 ? 0xedb88320 : 0) }
        }
        return crc ^ 0xffffffff
    }
}

// Pure data generator; the child-facing controls never need to edit JSON.
nonisolated enum NOPlayfulResourceDraft {
    static let shapes = ["fish","shark","whale","dolphin","jelly","turtle","clownfish"]
    static let icons = ["🐟","🦈","🐋","🐬","🪼","🐢","🐠"]
    static let colors = ["#54E6FF","#FF85D4","#FFD45C","#8DFF9B","#B59BFF"]
    static let backgrounds = ["#031D35","#280C3C","#06352C","#311B24","#02070C"]
    static let species = ["neon_fish","clownfish","jellyfish","sea_turtle","dolphin","blue_whale"]
    static let patterns = ["none","stripes","spots"]
    static func validName(_ name: String) -> Bool { NOSceneSchema.validName(name) }
    static func creature(id: String, shape: Int, color: Int, size: Int, speed: Int, school: Bool,
                         name: String? = nil, pattern: Int = 0, accent: Int = 0, fin: Int = 0) throws -> String {
        guard NOSceneSchema.id(id), shapes.indices.contains(shape),colors.indices.contains(color),
              (0...2).contains(size),(0...2).contains(speed) else { throw NOOTAError.invalid }
        let food = ["flake","meat","krill","meat","plankton","shrimp","flake"][shape]
        var obj: [String:Any] = ["id":id,"shape":shapes[shape],"color":colors[color],
            "scale":[0.4,0.7,1.2][size],"speed":[30,64,100][speed],"food":[food],
            "count":0,"school":school,"min_y":130,"max_y":520]
        if let name {
            guard validName(name),patterns.indices.contains(pattern),colors.indices.contains(accent),colors.indices.contains(fin) else { throw NOOTAError.invalid }
            obj["displayName"] = name
            obj["appearance"] = ["pattern":patterns[pattern],"accent":colors[accent],"finColor":colors[fin]]
        }
        return String(decoding:try JSONSerialization.data(withJSONObject:obj,options:[.prettyPrinted,.sortedKeys]),as:UTF8.self)
    }
    static func scene(id: String,name: String,color: Int,bubbles: Int,population: [Int],dayNight: Bool) throws -> String {
        guard backgrounds.indices.contains(color),(0...2).contains(bubbles),population.count==species.count,
              population.allSatisfy({(0...12).contains($0)}) else { throw NOOTAError.invalid }
        let counts = Dictionary(uniqueKeysWithValues:zip(species,population))
        let config = NOSceneConfig(schemaVersion:1,id:id,name:name,
            visual:.init(background:backgrounds[color],glow:1,brightness:1,bubbles:[4,16,32][bubbles],seaweed:8,scale:0,dayNight:dayNight,expressions:NOSceneSchema.expressions),
            environment:.init(currentX:0,currentY:0,temperature:24,salinity:35,aeration:0.7,light:0.8),
            rules:.init(mode:"pet",breeding:true,genetics:true,predation:true,lethal:false,territory:true,symbiosis:true,environment:true),
            population:counts,decorations:[])
        try config.validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        return String(decoding:try encoder.encode(config),as:UTF8.self)
    }
}

/// Private local collection, bounded to 64 exact signed packages. Names are phone-local
/// aliases, not new protocol fields. Files are protected and excluded from backup.
@MainActor
enum NOChildLibrary {
    nonisolated struct Entry: Codable, Sendable {
        let resourceID: String
        let name: String
        let filename: String
        let archive: Data
        let scene: Bool
    }
    private static func folder() throws -> URL {
        var dir = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            .appendingPathComponent("NeonOceanCreations",isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
        return dir
    }
    private static var cachedEntries: [Entry]?
    static func entries() -> [Entry] {
        if let cachedEntries { return cachedEntries }
        guard let dir = try? folder(),let files = try? FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:[.fileSizeKey]) else { return [] }
        let loaded: [Entry] = files.filter { $0.pathExtension == "json" }.prefix(64).compactMap { url in
            guard let size = try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=400_000,
                  let data = try? Data(contentsOf:url),let entry = try? JSONDecoder().decode(Entry.self,from:data),
                  NOSceneSchema.id(entry.resourceID),entry.filename == entry.resourceID + "-1.0.0.neonpack",
                  entry.archive.count<=NOResourceV1.maxArchive,entry.archive.starts(with:[0x50,0x4b,0x03,0x04]) else { return nil }
            return entry
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        cachedEntries = loaded
        return loaded
    }
    static func entry(filename: String) -> Entry? { entries().first { $0.filename == filename } }
    static func alias(_ id: String) -> String? { entries().first { $0.resourceID == id && !$0.scene }?.name }
    static func save(_ entry: Entry) throws {
        guard NOSceneSchema.id(entry.resourceID),NOSceneSchema.name(entry.name),
              entry.filename == entry.resourceID + "-1.0.0.neonpack",entry.archive.count<=NOResourceV1.maxArchive else { throw NOOTAError.invalid }
        let url = try folder().appendingPathComponent(entry.resourceID + ".json")
        guard !FileManager.default.fileExists(atPath:url.path),entries().count<64 else { throw NOOTAError.storage }
        try JSONEncoder().encode(entry).write(to:url,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        cachedEntries = nil
    }
    static func remove(_ entry: Entry) throws {
        guard NOSceneSchema.id(entry.resourceID) else { throw NOOTAError.invalid }
        try FileManager.default.removeItem(at:folder().appendingPathComponent(entry.resourceID + ".json"))
        cachedEntries = nil
    }
}

@MainActor
private final class NOChildLibraryViewController: UITableViewController {
    private var entries: [NOChildLibrary.Entry] = []
    private let stage: @MainActor (NOChildLibrary.Entry) throws -> Void
    init(stage: @escaping @MainActor (NOChildLibrary.Entry) throws -> Void) { self.stage = stage; super.init(style:.insetGrouped) }
    required init?(coder: NSCoder) { nil }
    override func viewDidLoad() {
        super.viewDidLoad()
        title = NOL10n.text("creator.library")
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem:.close,target:self,action:#selector(close))
        entries = NOChildLibrary.entries()
        tableView.register(UITableViewCell.self,forCellReuseIdentifier:"entry")
        if entries.isEmpty { tableView.backgroundView = NOComponents.label(NOL10n.text("creator.emptyLibrary"),secondary:true) }
    }
    @objc private func close() { dismiss(animated:true) }
    override func tableView(_ tableView:UITableView,numberOfRowsInSection section:Int)->Int { entries.count }
    override func tableView(_ tableView:UITableView,cellForRowAt indexPath:IndexPath)->UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier:"entry",for:indexPath)
        let entry = entries[indexPath.row]
        var config = cell.defaultContentConfiguration(); config.text = entry.name
        config.secondaryText = NOL10n.text(entry.scene ? "ota.scene" : "ota.creature")
        cell.contentConfiguration = config; cell.accessoryType = .disclosureIndicator
        return cell
    }
    override func tableView(_ tableView:UITableView,didSelectRowAt indexPath:IndexPath) {
        tableView.deselectRow(at:indexPath,animated:true)
        let entry = entries[indexPath.row]
        let alert = UIAlertController(title:entry.name,message:nil,preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:NOL10n.text("creator.stage"),style:.default) { [weak self] _ in
            guard let self else { return }
            do { try self.stage(entry); self.dismiss(animated:true) }
            catch { self.showError(error) }
        })
        alert.addAction(UIAlertAction(title:NOL10n.text("creator.removeLocal"),style:.destructive) { [weak self] _ in
            guard let self else { return }
            do { try NOChildLibrary.remove(entry); self.entries = NOChildLibrary.entries(); self.tableView.reloadData() }
            catch { self.showError(error) }
        })
        alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        present(alert,animated:true)
    }
    private func showError(_ error: Error) {
        let alert = UIAlertController(title:NOL10n.text(NOOTAPresentation.error(error)),message:nil,preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:NOL10n.text("common.ok"),style:.default)); present(alert,animated:true)
    }
}

@MainActor
private enum NOParentApproval {
    static func request() async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication,error:&error) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:NOL10n.text("creator.parent"))) == true
    }
}

@MainActor
private final class NOResourceCreatorViewController: UIViewController {
    private let launch: @MainActor () -> Void
    private let stage: @MainActor (String,Data) throws -> Bool
    private let kind = UISegmentedControl(items:[NOL10n.text("ota.creature"),NOL10n.text("ota.scene")])
    private let payload = UITextView()
    private let version = UITextField()
    private let dependencies = UITextField()
    private let message = NOComponents.label("",secondary:true)
    private let easy = UIStackView()
    private let expert = UIStackView()
    private var expertDrafts:[Int:(payload:String,version:String,dependencies:String)]=[:]
    private var loadedExpertKind:Int?
    private let mode = UISegmentedControl(items:[NOL10n.text("creator.play"),NOL10n.text("creator.advanced")])
    private let shape = UISegmentedControl(items:NOPlayfulResourceDraft.icons)
    private let palette = UISegmentedControl(items:["🔵","🩷","🟡","🟢","🟣"])
    private let accentPalette = UISegmentedControl(items:["🔵","🩷","🟡","🟢","🟣"])
    private let finPalette = UISegmentedControl(items:["🔵","🩷","🟡","🟢","🟣"])
    private let patternChoice = UISegmentedControl(items:["○","≋","•••"])
    private let sizeChoice = UISegmentedControl(items:["●","●●","●●●"])
    private let speedChoice = UISegmentedControl(items:["🐌","🐟","⚡"])
    private let bubbles = UISegmentedControl(items:["🫧","🫧🫧","🫧🫧🫧"])
    private let temperamentChoice = UISegmentedControl(items:[NOL10n.text("creator.growth.default"),NOL10n.text("creator.temperament.calm"),NOL10n.text("creator.temperament.bold")])
    private let growthChoice = UISegmentedControl(items:[NOL10n.text("creator.growth.default"),NOL10n.text("creator.growth.short"),NOL10n.text("creator.growth.long")])
    private let school = UISwitch()
    private let dayNight = UISwitch()
    private let sceneName = UITextField()
    private let creatureName = UITextField()
    private let preview = UIImageView()
    private let previewCaption = NOComponents.label("",secondary:true)
    private var population: [UIStepper] = []
    private var populationLabels: [UILabel] = []
    private var creatureID = "fish_" + UUID().uuidString.replacingOccurrences(of:"-",with:"").lowercased()
    private var sceneID = "scene_" + UUID().uuidString.replacingOccurrences(of:"-",with:"").lowercased()
    init(launch: @escaping @MainActor () -> Void,stage: @escaping @MainActor (String,Data) throws -> Bool) {
        self.launch = launch
        self.stage = stage
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func viewDidLoad() {
        super.viewDidLoad()
        title = NOL10n.text("creator.title")
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem:.close,target:self,action:#selector(close))
        let scroll = UIScrollView()
        let stack = UIStackView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical; stack.spacing = 12
        view.addSubview(scroll); scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo:view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo:view.safeAreaLayoutGuide.trailingAnchor),
            scroll.topAnchor.constraint(equalTo:view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo:view.keyboardLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo:scroll.contentLayoutGuide.leadingAnchor,constant:16),
            stack.trailingAnchor.constraint(equalTo:scroll.contentLayoutGuide.trailingAnchor,constant:-16),
            stack.topAnchor.constraint(equalTo:scroll.contentLayoutGuide.topAnchor,constant:16),
            stack.bottomAnchor.constraint(equalTo:scroll.contentLayoutGuide.bottomAnchor,constant:-16),
            stack.widthAnchor.constraint(equalTo:scroll.frameLayoutGuide.widthAnchor,constant:-32),
            payload.heightAnchor.constraint(equalToConstant:360)
        ])
        kind.selectedSegmentIndex = 0
        kind.addTarget(self,action:#selector(changeKind),for:.valueChanged)
        payload.font = .monospacedSystemFont(ofSize:13,weight:.regular)
        payload.backgroundColor = .secondarySystemBackground
        payload.autocorrectionType = .no; payload.autocapitalizationType = .none
        payload.smartQuotesType = .no; payload.smartDashesType = .no
        for field in [version,dependencies] {
            field.borderStyle = .roundedRect; field.autocorrectionType = .no; field.autocapitalizationType = .none
            field.smartQuotesType = .no; field.smartDashesType = .no
        }
        version.text = "1.0.0"; dependencies.text = "{}"
        let stageButton = NOComponents.button(NOL10n.text("creator.stage")) { [weak self] in self?.make() }
        stageButton.isEnabled = true
        easy.axis = .vertical; easy.spacing = 14
        expert.axis = .vertical; expert.spacing = 10
        mode.selectedSegmentIndex = 0
        mode.addTarget(self,action:#selector(changeMode),for:.valueChanged)
        for control in [shape,palette,accentPalette,finPalette,patternChoice,sizeChoice,speedChoice,bubbles] {
            control.selectedSegmentIndex = 0
            control.addTarget(self,action:#selector(refreshPreview),for:.valueChanged)
            control.heightAnchor.constraint(greaterThanOrEqualToConstant:44).isActive = true
        }
        temperamentChoice.selectedSegmentIndex = 0
        temperamentChoice.accessibilityLabel = NOL10n.text("creator.temperament.title")
        growthChoice.selectedSegmentIndex = 0
        growthChoice.accessibilityLabel = NOL10n.text("creator.growth.title")
        accentPalette.selectedSegmentIndex = 2; finPalette.selectedSegmentIndex = 4
        sizeChoice.selectedSegmentIndex = 1; speedChoice.selectedSegmentIndex = 1
        bubbles.selectedSegmentIndex = 1; school.isOn = true
        shape.accessibilityLabel = NOL10n.text("creator.shape")
        palette.accessibilityLabel = NOL10n.text("creator.color")
        sizeChoice.accessibilityLabel = NOL10n.text("creator.size")
        speedChoice.accessibilityLabel = NOL10n.text("creator.speed")
        bubbles.accessibilityLabel = NOL10n.text("creator.bubbles")
        school.accessibilityLabel = NOL10n.text("creator.school")
        dayNight.accessibilityLabel = NOL10n.text("creator.dayNight")
        creatureName.borderStyle = .roundedRect
        creatureName.placeholder = NOL10n.text("creator.name")
        creatureName.text = NOL10n.text("creator.friend")
        sceneName.borderStyle = .roundedRect
        sceneName.placeholder = NOL10n.text("creator.myOcean")
        sceneName.text = NOL10n.text("creator.myOcean")
        preview.contentMode = .scaleAspectFit
        preview.layer.cornerRadius = 16; preview.clipsToBounds = true
        preview.heightAnchor.constraint(equalToConstant:150).isActive = true
        preview.isAccessibilityElement = true
        for i in NOPlayfulResourceDraft.species.indices {
            let step = UIStepper(); step.minimumValue = 0; step.maximumValue = 12; step.value = i==0 ? 4 : 0
            step.accessibilityLabel = NOLifePresentation.species(NOPlayfulResourceDraft.species[i])
            step.addTarget(self,action:#selector(refreshPreview),for:.valueChanged)
            population.append(step); populationLabels.append(NOComponents.label(""))
        }
        let send = NOComponents.button(NOL10n.text("creator.send"),symbol:"sparkles") { [weak self] in self?.make(guided:true) }
        send.isEnabled = true
        for v in [NOComponents.label(NOL10n.text("creator.hint"),secondary:true),kind,mode,preview,previewCaption,easy,expert,
                  NOComponents.button(NOL10n.text("creator.random"),symbol:"dice") { [weak self] in self?.randomize() },
                  NOComponents.button(NOL10n.text("creator.save"),symbol:"heart") { [weak self] in self?.saveCreation() },send,
                  NOComponents.button(NOL10n.text("creator.key")) { [weak self] in self?.shareKey() },
                  NOComponents.button(NOL10n.text("creator.export")) { [weak self] in self?.exportPack() },
                  stageButton,message] as [UIView] {
            stack.addArrangedSubview(v)
        }
        let profileEditor = NOComponents.button(NOL10n.text("creator.profile.editor")) { [weak self] in self?.openProfileEditor() }
        let v2Template = NOComponents.button(NOL10n.text("creator.v2Template")) { [weak self] in self?.insertV2Template() }
        for v in [NOComponents.label(NOL10n.text("creator.version")),version,
                  NOComponents.label(NOL10n.text("creator.dependencies")),dependencies,profileEditor,v2Template,payload] as [UIView] {
            expert.addArrangedSubview(v)
        }
        rebuildEasy()
        expert.isHidden = true
        message.text = NOL10n.text("ota.draftHint")
    }
    @objc private func close() { dismiss(animated:true) }
    @objc private func changeKind() {
        rebuildEasy()
        if mode.selectedSegmentIndex == 1 { syncDraft() }
    }
    @objc private func changeMode() {
        guard mode.selectedSegmentIndex == 1 else { saveExpertDraft(); loadedExpertKind=nil; applyMode(false); return }
        mode.selectedSegmentIndex = 0
        Task { @MainActor [weak self] in
            guard let self,await NOParentApproval.request() else { self?.message.text = NOL10n.text("creator.parentRequired"); return }
            guard self.viewIfLoaded?.window != nil else { return }
            self.mode.selectedSegmentIndex = 1
            self.syncDraft(); self.applyMode(true)
        }
    }
    private func applyMode(_ advanced: Bool) {
        easy.isHidden = advanced; expert.isHidden = !advanced
        preview.isHidden = advanced; previewCaption.isHidden = advanced
        if advanced { preview.stopAnimating() } else { refreshPreview() }
    }
    private func openProfileEditor() {
        do {
            guard mode.selectedSegmentIndex == 1,kind.selectedSegmentIndex == 0,
                  let object = try JSONSerialization.jsonObject(with:Data((payload.text ?? "").utf8)) as? [String:Any],
                  object["shape"] is String else { throw NOOTAError.invalid }
            let deps = try JSONSerialization.jsonObject(with:Data((dependencies.text ?? "{}").utf8)) as? [String:String]
            guard let deps else { throw NOOTAError.invalid }
            let editor = NOResourceProfileFormController(object:object,dependencies:deps) { [weak self] result in
                self?.payload.text = result
            }
            navigationController?.pushViewController(editor,animated:true)
        } catch { message.text = NOL10n.text("ota.invalid") }
    }
    private func insertV2Template() {
        do {
            guard mode.selectedSegmentIndex == 1,kind.selectedSegmentIndex == 0,
                  var object = try JSONSerialization.jsonObject(with:Data((payload.text ?? "").utf8)) as? [String:Any],
                  let shape = object["shape"] as? String else { throw NOOTAError.invalid }
            // Add missing example sections only; do not overwrite the author's work.
            if object["genetics"] == nil { object["genetics"] = ["mutationRate":0.04,"mutationStrength":0.5,"protogyny":false] }
            if object["social"] == nil { object["social"] = ["mutualists":[String](),"cooperativeHunt":false] }
            if object["migration"] == nil { object["migration"] = ["localSeasonal":false] }
            if object["metabolism"] == nil && !["phyto","seaweed","zoo","krill"].contains(shape) {
                object["metabolism"] = ["rateFactor":1.0,"assimilation":0.75,"excretionSeconds":60.0]
            }
            if object["combat"] == nil && !["phyto","seaweed","zoo","krill","coral","anemone"].contains(shape) {
                object["combat"] = ["powerFactor":1.0,"defendGroup":false]
            }
            if object["substrate"] == nil && object["habitat"] != nil && ["coral","seaweed"].contains(shape) {
                object["substrate"] = ["kind":shape == "coral" ? "reef" : "algae","growthFactor":1.0,"lightRequired":true]
            }
            try NOResourceProfilesV2.validate(object,shape:shape)
            payload.text = String(decoding:try JSONSerialization.data(withJSONObject:object,options:[.prettyPrinted,.sortedKeys]),as:UTF8.self)
        } catch { message.text = NOL10n.text("ota.invalid") }
    }
    private func saveExpertDraft() {
        if let loadedExpertKind {
            expertDrafts[loadedExpertKind]=(payload.text ?? "",version.text ?? "",dependencies.text ?? "")
        }
    }
    private func syncDraft() {
        saveExpertDraft()
        let target=kind.selectedSegmentIndex
        if let draft=expertDrafts[target] {
            payload.text=draft.payload; version.text=draft.version; dependencies.text=draft.dependencies
            loadedExpertKind=target
            return
        }
        do {
            payload.text=try easyDraft(); version.text="1.0.0"; dependencies.text="{}"
            loadedExpertKind=target
        } catch {
            loadedExpertKind=nil
            payload.text=""; version.text="1.0.0"; dependencies.text="{}"
            message.text=NOL10n.text("ota.invalid")
        }
    }
    private func easyDraft() throws -> String {
        if kind.selectedSegmentIndex == 1 {
            let name = String((sceneName.text ?? "").prefix(60))
            return try NOPlayfulResourceDraft.scene(id:sceneID,name:name.isEmpty ? NOL10n.text("creator.myOcean") : name,
                color:palette.selectedSegmentIndex,bubbles:bubbles.selectedSegmentIndex,population:population.map { Int($0.value) },dayNight:dayNight.isOn)
        }
        let rawName = (creatureName.text ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        let name = rawName.isEmpty ? NOL10n.text("creator.friend") : rawName
        let draft = try NOPlayfulResourceDraft.creature(id:creatureID,shape:shape.selectedSegmentIndex,color:palette.selectedSegmentIndex,
            size:sizeChoice.selectedSegmentIndex,speed:speedChoice.selectedSegmentIndex,school:school.isOn,
            name:name,pattern:patternChoice.selectedSegmentIndex,accent:accentPalette.selectedSegmentIndex,fin:finPalette.selectedSegmentIndex)
        guard growthChoice.selectedSegmentIndex > 0 || temperamentChoice.selectedSegmentIndex > 0 else { return draft }
        guard var object = try JSONSerialization.jsonObject(with:Data(draft.utf8)) as? [String:Any],
              let shape = object["shape"] as? String else { throw NOOTAError.invalid }
        // Optional fictional life presets. No claim of measured species ages.
        if growthChoice.selectedSegmentIndex > 0 {
            let days: Double = growthChoice.selectedSegmentIndex == 1 ? 365 : 3650
            object["lifecycle"] = ["maturityDays":days*0.2,"lifespanDays":days,"gestationDays":days*0.01,"interBirthDays":days*0.1]
        }
        if temperamentChoice.selectedSegmentIndex > 0 {
            let calm = temperamentChoice.selectedSegmentIndex == 1
            object["behavior"] = ["aggression":calm ? 0.1 : 0.65,"territoriality":calm ? 0.1 : 0.75]
        }
        try NOResourceProfilesV2.validate(object,shape:shape)
        return String(decoding:try JSONSerialization.data(withJSONObject:object,options:[.prettyPrinted,.sortedKeys]),as:UTF8.self)
    }
    private func rebuildEasy() {
        NOLifePresentation.clear(easy)
        func add(_ key: String,_ control: UIView) {
            easy.addArrangedSubview(NOComponents.label(NOL10n.text(key),style:.headline))
            easy.addArrangedSubview(control)
        }
        if kind.selectedSegmentIndex == 1 {
            add("creator.myOcean",sceneName); add("creator.color",palette); add("creator.bubbles",bubbles)
            add("creator.dayNight",dayNight)
            easy.addArrangedSubview(NOComponents.label(NOL10n.text("creator.pickFriends"),style:.headline))
            for i in population.indices {
                let row = UIStackView(arrangedSubviews:[populationLabels[i],population[i]])
                row.axis = .horizontal; row.alignment = .center; row.spacing = 8
                easy.addArrangedSubview(row)
            }
        } else {
            add("creator.name",creatureName); add("creator.shape",shape); add("creator.color",palette); add("creator.size",sizeChoice)
            add("creator.pattern",patternChoice); add("creator.accent",accentPalette); add("creator.finColor",finPalette)
            add("creator.speed",speedChoice); add("creator.school",school)
            add("creator.growth.title",growthChoice)
            add("creator.temperament.title",temperamentChoice)
            easy.addArrangedSubview(NOComponents.label(NOL10n.text("creator.growth.hint"),secondary:true))
            easy.addArrangedSubview(NOComponents.label(NOL10n.text("creator.adoptHint"),secondary:true))
        }
        refreshPreview()
    }
    private func randomize() {
        guard mode.selectedSegmentIndex == 0 else { return }
        shape.selectedSegmentIndex = Int.random(in:NOPlayfulResourceDraft.shapes.indices)
        palette.selectedSegmentIndex = Int.random(in:NOPlayfulResourceDraft.colors.indices)
        accentPalette.selectedSegmentIndex = Int.random(in:NOPlayfulResourceDraft.colors.indices)
        finPalette.selectedSegmentIndex = Int.random(in:NOPlayfulResourceDraft.colors.indices)
        patternChoice.selectedSegmentIndex = Int.random(in:NOPlayfulResourceDraft.patterns.indices)
        sizeChoice.selectedSegmentIndex = Int.random(in:0...2); speedChoice.selectedSegmentIndex = Int.random(in:0...2)
        bubbles.selectedSegmentIndex = Int.random(in:0...2); school.isOn = Bool.random()
        dayNight.isOn = Bool.random()
        if kind.selectedSegmentIndex == 1 { for step in population { step.value = Double(Int.random(in:0...8)) } }
        refreshPreview()
    }
    private func remember(_ result: (String,Data)) throws {
        guard mode.selectedSegmentIndex == 0 else { return }
        let scene = kind.selectedSegmentIndex == 1
        let raw = (scene ? sceneName.text : creatureName.text) ?? ""
        let trimmed = String(raw.unicodeScalars.prefix(60)).trimmingCharacters(in:.whitespacesAndNewlines)
        let name = trimmed.isEmpty ? NOL10n.text(scene ? "creator.myOcean" : "creator.friend") : trimmed
        let id = scene ? sceneID : creatureID
        if let old = NOChildLibrary.entry(filename:result.0) {
            guard old.archive == result.1,old.name == name else { throw NOOTAError.storage }
            return
        }
        try NOChildLibrary.save(.init(resourceID:id,name:name,filename:result.0,archive:result.1,scene:scene))
    }
    private func nextIdentity() {
        creatureID = "fish_" + UUID().uuidString.replacingOccurrences(of:"-",with:"").lowercased()
        sceneID = "scene_" + UUID().uuidString.replacingOccurrences(of:"-",with:"").lowercased()
    }
    private func saveCreation() {
        guard mode.selectedSegmentIndex == 0 else { message.text = NOL10n.text("creator.easyOnly"); return }
        do {
            let result = try buildPack(); try remember(result); nextIdentity()
            message.text = NOL10n.text("creator.saved")
            preview.transform = CGAffineTransform(scaleX:0.8,y:0.8)
            UIView.animate(withDuration:0.65,delay:0,usingSpringWithDamping:0.55,initialSpringVelocity:0.5,options:[],animations:{ self.preview.transform = .identity },completion:nil)
        } catch { message.text = NOL10n.text(NOOTAPresentation.error(error)) }
    }
    @objc private func refreshPreview() {
        let scene = kind.selectedSegmentIndex == 1
        let index = max(0,palette.selectedSegmentIndex)
        let tint = NONeonPreview.tint(scene ? NOPlayfulResourceDraft.backgrounds[index] : NOPlayfulResourceDraft.colors[index])
        let accent = NONeonPreview.tint(NOPlayfulResourceDraft.colors[max(0,accentPalette.selectedSegmentIndex)])
        let fin = NONeonPreview.tint(NOPlayfulResourceDraft.colors[max(0,finPalette.selectedSegmentIndex)])
        let canvas = CGSize(width:320,height:150)
        preview.stopAnimating()
        preview.animationImages = nil
        preview.layer.removeAnimation(forKey:"swim")
        let count = UIAccessibility.isReduceMotionEnabled ? 1 : 12
        let renderer = UIGraphicsImageRenderer(size:canvas)
        let frames = (0..<count).map { frame in
            renderer.image { ctx in
                (scene ? tint : NONeonPreview.tint("#051727")).setFill()
                ctx.fill(CGRect(origin:.zero,size:canvas))
                let phase = Double(frame)*2*Double.pi/Double(count)
                let cg = ctx.cgContext
                if scene {
                    for i in population.indices where population[i].value > 0 {
                        cg.saveGState()
                        cg.translateBy(x:55+CGFloat(i%3)*105,y:40+CGFloat(i/3)*70)
                        cg.scaleBy(x:0.55,y:0.55)
                        let shapes = ["fish","clownfish","jelly","turtle","dolphin","whale"]
                        let color = NONeonPreview.tint(NOPlayfulResourceDraft.colors[i%5])
                        NONeonPreview.draw(shapes[i],phase:phase,body:color,accent:color,fin:color,pattern:0)
                        cg.restoreGState()
                    }
                } else {
                    cg.translateBy(x:160,y:72)
                    let scale: CGFloat = [0.62,0.87,1.1][max(0,sizeChoice.selectedSegmentIndex)]
                    cg.scaleBy(x:scale,y:scale)
                    NONeonPreview.draw(NOPlayfulResourceDraft.shapes[max(0,shape.selectedSegmentIndex)],phase:phase,
                        body:tint,accent:accent,fin:fin,pattern:patternChoice.selectedSegmentIndex)
                }
            }
        }
        preview.image = frames.first
        if count>1 {
            preview.animationImages = frames
            preview.animationDuration = [2.8,1.8,0.9][max(0,speedChoice.selectedSegmentIndex)]
            preview.startAnimating()
        }
        previewCaption.text = NOL10n.text("creator.previewHint") + (scene ? "" : "\n" + NOL10n.text("creator.engineRequired"))
        preview.accessibilityLabel = previewCaption.text
        for i in population.indices {
            populationLabels[i].text = NOLifePresentation.species(NOPlayfulResourceDraft.species[i]) + " × " + String(Int(population[i].value))
        }
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        preview.stopAnimating(); preview.animationImages = nil
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if mode.selectedSegmentIndex == 0 { refreshPreview() }
    }
    private func shareKey() {
        do {
            let pem = try NOResourceCreator.publicPEM()
            let share = UIActivityViewController(activityItems:[pem],applicationActivities:nil)
            share.popoverPresentationController?.sourceView = view
            share.popoverPresentationController?.sourceRect = CGRect(x:view.bounds.midX,y:view.bounds.midY,width:1,height:1)
            present(share,animated:true)
        } catch { message.text = NOL10n.text(NOOTAPresentation.error(error)) }
    }
    private func buildPack() throws -> (String,Data) {
        do {
            let advanced = mode.selectedSegmentIndex == 1
            let draft = advanced ? (payload.text ?? "") : try easyDraft()
            return try NOResourceCreator.build(payload:draft,scene:kind.selectedSegmentIndex == 1,
                version:advanced ? (version.text ?? "") : "1.0.0",dependencies:advanced ? (dependencies.text ?? "{}") : "{}")
        } catch let error as NOOTAError { throw error }
        catch { throw NOOTAError.invalid }
    }
    private func exportPack() {
        do {
            let (name,archive) = try buildPack()
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let url = folder.appendingPathComponent(name)
            do { try archive.write(to:url,options:.atomic) }
            catch { try? FileManager.default.removeItem(at:folder); throw NOOTAError.storage }
            let share = UIActivityViewController(activityItems:[url],applicationActivities:nil)
            share.popoverPresentationController?.sourceView = view
            share.popoverPresentationController?.sourceRect = CGRect(x:view.bounds.midX,y:view.bounds.midY,width:1,height:1)
            share.completionWithItemsHandler = { _,_,_,_ in try? FileManager.default.removeItem(at:folder) }
            message.text = NOL10n.text("creator.generated")
            present(share,animated:true)
        } catch { message.text = NOL10n.text(NOOTAPresentation.error(error)) }
    }
    private func make(guided: Bool = false) {
        if guided && mode.selectedSegmentIndex != 0 { message.text = NOL10n.text("creator.easyOnly"); return }
        do {
            let result = try buildPack()
            if guided { try remember(result) }
            let bound = try stage(result.0,result.1)
            let completion = launch
            dismiss(animated:true) { if guided && bound { completion() } }
        } catch { message.text = NOL10n.text(NOOTAPresentation.error(error)) }
    }
}


/// Structured, optional profile editor. JSON remains the single draft source;
/// Cancel leaves it untouched, and Apply validates the complete resulting draft.
@MainActor
private final class NOResourceProfileFormController: UIViewController {
    private enum Kind {
        case decimal, integer, decimalPair, integerPair, ids, flag, choice([String])
    }
    private struct Field {
        let key: String
        let kind: Kind
        let value: Any
        init(_ key: String,_ kind: Kind,_ value: Any) { self.key=key; self.kind=kind; self.value=value }
    }
    private struct Section {
        let key: String
        let fields: [Field]
        init(_ key: String,_ fields: [Field]) { self.key=key; self.fields=fields }
    }
    private struct InputSection {
        let key: String
        let enabled: UISwitch
        let body: UIStackView
        let readers: [(String,() throws -> Any)]
    }
    private let source: [String:Any]
    private let dependencies: [String:String]
    private let apply: (String) -> Void
    private let stack = UIStackView()
    private let errorLabel = NOComponents.label("",secondary:true)
    private var inputs: [InputSection] = []
    init(object: [String:Any],dependencies:[String:String],apply: @escaping (String) -> Void) {
        source=object; self.dependencies=dependencies; self.apply=apply
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    private func definitions() -> [Section] {
        let shape = source["shape"] as? String ?? "fish"
        let producer = ["phyto","seaweed"].contains(shape)
        let air = NOResourceProfilesV2.Physiology.airShapes.contains(shape)
        let breathing: [Section] = air ? [Section("physiology",[Field("diveSeconds",.decimal,75.0)]),Section("respiration",[Field("recoverySeconds",.decimal,5.0),Field("activityMultiplier",.decimal,1.5),Field("juvenileCapacity",.decimal,0.75),Field("elderCapacity",.decimal,0.8)])] : ["phyto","seaweed","zoo","krill"].contains(shape) ? [] : [Section("physiology",[Field("oxygenDemandFactor",.decimal,1.0),Field("minimumOxygen",.decimal,40.0)])]
        let birth = ["phyto","seaweed","coral","anemone"].contains(shape) ? "bud" : shape == "seahorse" ? "male_brood" : ["orca","whale","dolphin","seal","humpback","pilot","sperm"].contains(shape) ? "live" : "egg"
        return [
            Section("habitat",[Field("biomes",.ids,["pacific_reef"]),Field("temperatureC",.decimalPair,[20.0,30.0]),Field("salinityPSU",.decimalPair,[30.0,40.0]),Field("depthMeters",.decimalPair,[0.0,200.0])]),
            Section("trophic",[Field("role",.choice(["producer","consumer","filter","scavenger"]),producer ? "producer" : "consumer"),Field("stocks",.ids,producer ? [] as [String] : ["zoo"]),Field("prey",.ids,[] as [String])]),
            Section("lifecycle",[Field("maturityDays",.decimal,30.0),Field("lifespanDays",.decimal,365.0),Field("gestationDays",.decimal,3.0),Field("interBirthDays",.decimal,30.0)]),
            Section("reproduction",[Field("kind",.choice(["egg","live","bud","male_brood"]),birth),Field("habitat",.choice(["water","shore","ice","freshwater","deep"]),"water"),Field("offspring",.integerPair,[1,3]),Field("parentalCare",.decimal,0.4),Field("singleEpisode",.flag,false),Field("protandry",.flag,false)]),
            Section("behavior",[Field("aggression",.decimal,0.2),Field("territoriality",.decimal,0.3)]),
        ] + breathing + [
            Section("genetics",[Field("mutationRate",.decimal,0.04),Field("mutationStrength",.decimal,0.5),Field("protogyny",.flag,false)]),
            Section("social",[Field("mutualists",.ids,[] as [String]),Field("cooperativeHunt",.flag,false)]),
            Section("organization",[Field("groupStyle",.choice(["loose","leader","family"]),"loose"),Field("groupRadius",.decimal,180.0),Field("careMode",.choice(["none","follow","guard","both"]),"both"),Field("careRadius",.decimal,150.0),Field("careStressRelief",.decimal,0.4)]),
            Section("combat",[Field("powerFactor",.decimal,1.0),Field("defendGroup",.flag,false)]),
            Section("migration",[Field("localSeasonal",.flag,false)]),
            Section("substrate",[Field("kind",.choice(["reef","grass","algae"]),shape == "coral" ? "reef" : "algae"),Field("growthFactor",.decimal,1.0),Field("lightRequired",.flag,true)]),
            Section("metabolism",[Field("rateFactor",.decimal,1.0),Field("assimilation",.decimal,0.75),Field("excretionSeconds",.decimal,60.0)])
        ]
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        title=NOL10n.text("creator.profile.editor")
        view.backgroundColor = .systemBackground
        navigationItem.rightBarButtonItem=UIBarButtonItem(title:NOL10n.text("creator.profile.apply"),style:.done,target:self,action:#selector(commit))
        let scroll=UIScrollView()
        scroll.keyboardDismissMode = .interactive
        scroll.translatesAutoresizingMaskIntoConstraints=false
        stack.translatesAutoresizingMaskIntoConstraints=false
        stack.axis = .vertical; stack.spacing=12
        view.addSubview(scroll); scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo:view.safeAreaLayoutGuide.topAnchor),scroll.bottomAnchor.constraint(equalTo:view.safeAreaLayoutGuide.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo:view.leadingAnchor),scroll.trailingAnchor.constraint(equalTo:view.trailingAnchor),
            stack.topAnchor.constraint(equalTo:scroll.contentLayoutGuide.topAnchor,constant:16),stack.bottomAnchor.constraint(equalTo:scroll.contentLayoutGuide.bottomAnchor,constant:-24),
            stack.leadingAnchor.constraint(equalTo:scroll.contentLayoutGuide.leadingAnchor,constant:16),stack.trailingAnchor.constraint(equalTo:scroll.contentLayoutGuide.trailingAnchor,constant:-16),
            stack.widthAnchor.constraint(equalTo:scroll.frameLayoutGuide.widthAnchor,constant:-32)
        ])
        stack.addArrangedSubview(NOComponents.label(NOL10n.text("creator.profile.hint"),secondary:true))
        stack.addArrangedSubview(errorLabel)
        for section in definitions() {
            let existing: [String:Any]?
            if section.key=="organization" { existing=(source["social"] as? [String:Any])?["organization"] as? [String:Any] }
            else if section.key=="respiration" {
                let profile=source["physiology"] as? [String:Any]
                existing=profile?["recoverySeconds"] != nil ? profile : nil
            } else { existing=source[section.key] as? [String:Any] }
            let toggle=UISwitch(); toggle.isOn=existing != nil
            let title=NOComponents.label(NOL10n.text("creator.profile.section."+section.key),style:.headline)
            toggle.accessibilityLabel=title.text
            toggle.addTarget(self,action:#selector(toggleSection(_:)),for:.valueChanged)
            let row=UIStackView(arrangedSubviews:[title,toggle]); row.axis = .horizontal; row.alignment = .center
            let body=UIStackView(); body.axis = .vertical; body.spacing=8; body.isHidden = !toggle.isOn
            var readers:[(String,() throws -> Any)]=[]
            for field in section.fields {
                let label=NOL10n.text("creator.profile.field."+field.key)
                body.addArrangedSubview(NOComponents.label(label,secondary:true))
                let (control,read)=makeControl(field.kind,value:existing?[field.key] ?? field.value,label:label)
                body.addArrangedSubview(control); readers.append((field.key,read))
            }
            inputs.append(.init(key:section.key,enabled:toggle,body:body,readers:readers))
            stack.addArrangedSubview(NOComponents.card([row,body]))
        }
    }
    @objc private func toggleSection(_ sender: UISwitch) {
        inputs.first(where:{$0.enabled === sender})?.body.isHidden = !sender.isOn
    }
    private func textField(_ value: String,label: String,keyboard: UIKeyboardType) -> UITextField {
        let field=UITextField()
        field.borderStyle = .roundedRect; field.text=value; field.keyboardType=keyboard
        field.autocorrectionType = .no; field.autocapitalizationType = .none
        field.accessibilityLabel=label
        return field
    }
    private func makeControl(_ kind: Kind,value: Any,label: String) -> (UIView,() throws -> Any) {
        switch kind {
        case .flag:
            let control=UISwitch(); control.isOn=value as? Bool ?? false; control.accessibilityLabel=label
            return (control,{control.isOn})
        case .choice(let options):
            let control=UISegmentedControl(items:options.map{NOL10n.text("creator.profile.option."+$0)})
            control.selectedSegmentIndex=options.firstIndex(of:value as? String ?? "") ?? 0
            control.accessibilityLabel=label
            return (control,{
                guard options.indices.contains(control.selectedSegmentIndex) else { throw NOOTAError.invalid }
                return options[control.selectedSegmentIndex]
            })
        case .decimalPair,.integerPair:
            let numbers=value as? [NSNumber] ?? []
            let first=textField(numbers.first?.stringValue ?? "",label:label+" 1",keyboard:.numbersAndPunctuation)
            let second=textField(numbers.dropFirst().first?.stringValue ?? "",label:label+" 2",keyboard:.numbersAndPunctuation)
            let row=UIStackView(arrangedSubviews:[first,second]); row.axis = .horizontal; row.distribution = .fillEqually; row.spacing=8
            return (row,{
                let a=first.text ?? "",b=second.text ?? ""
                if case .integerPair=kind {
                    guard let x=Int(a),let y=Int(b) else { throw NOOTAError.invalid }; return [x,y]
                }
                guard let x=Double(a),let y=Double(b),x.isFinite,y.isFinite else { throw NOOTAError.invalid }; return [x,y]
            })
        case .ids:
            let field=textField((value as? [String] ?? []).joined(separator:", "),label:label,keyboard:.asciiCapable)
            return (field,{
                let raw=(field.text ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
                if raw.isEmpty { return [String]() }
                let ids=raw.split(separator:",",omittingEmptySubsequences:false).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}
                guard ids.allSatisfy({ !$0.isEmpty }) else { throw NOOTAError.invalid }
                return ids
            })
        case .decimal,.integer:
            let field=textField((value as? NSNumber)?.stringValue ?? "",label:label,keyboard:.numbersAndPunctuation)
            return (field,{
                let raw=field.text ?? ""
                if case .integer=kind {
                    guard let n=Int(raw) else { throw NOOTAError.invalid }; return n
                }
                guard let n=Double(raw),n.isFinite else { throw NOOTAError.invalid }; return n
            })
        }
    }
    @objc private func commit() {
        view.endEditing(true)
        do {
            var result=source
            var organization:[String:Any]?
            var dynamicRespiration:[String:Any]?
            for section in inputs {
                if section.key=="respiration" {
                    if section.enabled.isOn { dynamicRespiration=try Dictionary(uniqueKeysWithValues:section.readers.map{($0.0,try $0.1())}) }
                    continue
                }
                if section.key=="organization" {
                    if section.enabled.isOn { organization=try Dictionary(uniqueKeysWithValues:section.readers.map{($0.0,try $0.1())}) }
                    continue
                }
                if section.enabled.isOn {
                    result[section.key]=try Dictionary(uniqueKeysWithValues:section.readers.map{($0.0,try $0.1())})
                } else { result.removeValue(forKey:section.key) }
            }
            if let dynamicRespiration {
                guard var physiology=result["physiology"] as? [String:Any],physiology["diveSeconds"] != nil else { throw NOOTAError.invalid }
                physiology.merge(dynamicRespiration){ _,new in new }; result["physiology"]=physiology
            }
            if var social=result["social"] as? [String:Any] {
                if let organization { social["organization"]=organization } else { social.removeValue(forKey:"organization") }
                result["social"]=social
            } else if organization != nil { throw NOOTAError.invalid }
            guard let shape=result["shape"] as? String,let id=result["id"] as? String,let food=result["food"] as? [String] else { throw NOOTAError.invalid }
            if let habitat=result["habitat"] {
                try JSONDecoder().decode(NORegionalResourceHabitat.self,from:JSONSerialization.data(withJSONObject:habitat)).validate()
            }
            if let trophic=result["trophic"] {
                guard result["habitat"] != nil else { throw NOOTAError.invalid }
                try JSONDecoder().decode(NORegionalResourceTrophic.self,from:JSONSerialization.data(withJSONObject:trophic)).validate(id:id,shape:shape,food:food,dependencies:dependencies)
            }
            try NOResourceProfilesV2.validate(result,shape:shape)
            let data=try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys])
            guard data.count<=16*1024 else { throw NOOTAError.invalid }
            apply(String(decoding:data,as:UTF8.self))
            navigationController?.popViewController(animated:true)
        } catch {
            errorLabel.text=NOL10n.text("creator.profile.invalid")
            let alert=UIAlertController(title:NOL10n.text("ota.invalid"),message:errorLabel.text,preferredStyle:.alert)
            alert.addAction(UIAlertAction(title:NOL10n.text("common.ok"),style:.default)); present(alert,animated:true)
        }
    }
}


/// Bounded advisory metadata inspection only. The device still authenticates
/// the complete ZIP, signature, digest, dependencies and world admission.
/// Unsupported ZIP framing is deliberately left to the existing server verifier.
nonisolated struct NOResourcePackageRequirements: Sendable {
    let schema: Int
    let minimum: String
    let features: Set<String>
    static func inspect(_ archive: Data) -> Self? {
        guard (1...NOResourceV1.maxArchive).contains(archive.count) else { return nil }
        let bytes=Array(archive)
        func u16(_ i:Int)->Int { Int(bytes[i]) | (Int(bytes[i+1]) << 8) }
        func u32(_ i:Int)->Int { u16(i) | (u16(i+2) << 16) }
        var offset=0
        var entries:[String:Data]=[:]
        while offset+4<=bytes.count && u32(offset)==0x04034b50 {
            guard entries.count<3,offset+30<=bytes.count else { return nil }
            let flags=u16(offset+6),method=u16(offset+8)
            let compressed=u32(offset+18),size=u32(offset+22)
            let nameLength=u16(offset+26),extraLength=u16(offset+28)
            let start=offset+30+nameLength+extraLength
            guard flags & ~0x0800 == 0,(method==0 || method==8),(1...16384).contains(size),
                  compressed>0,start<=bytes.count,compressed<=bytes.count-start,
                  (1...64).contains(nameLength),
                  let name=String(bytes:bytes[(offset+30)..<(offset+30+nameLength)],encoding:.utf8),
                  ["manifest.json","creature.json","scene.json","signature.bin"].contains(name),entries[name]==nil else { return nil }
            let payload=Array(bytes[start..<(start+compressed)])
            if method==0 {
                guard compressed==size else { return nil }
                entries[name]=Data(payload)
            } else {
                var output=[UInt8](repeating:0,count:size+1)
                let decoded=output.withUnsafeMutableBufferPointer { dest in
                    payload.withUnsafeBufferPointer { src in
                        compression_decode_buffer(dest.baseAddress!,dest.count,src.baseAddress!,src.count,nil,COMPRESSION_ZLIB)
                    }
                }
                guard decoded==size else { return nil }
                entries[name]=Data(output.prefix(size))
            }
            offset=start+compressed
        }
        guard offset+4<=bytes.count,u32(offset)==0x02014b50,entries.count==3,
              entries["signature.bin"]?.count==64,
              let manifest=entries["manifest.json"],
              let object=(try? JSONSerialization.jsonObject(with:manifest)) as? [String:Any],
              let schema=object["schemaVersion"] as? Int,schema>0,
              let minimum=object["minEngineVersion"] as? String,(try? NOResourceVersion(minimum)) != nil,
              let type=object["packageType"] as? String ?? (entries["creature.json"] != nil ? "creature" : nil),
              ["creature","scene"].contains(type),
              let data=entries[type=="scene" ? "scene.json" : "creature.json"],
              let spec=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any] else { return nil }
        let mapping=["habitat":"regionalHabitat","trophic":"regionalFoodWeb","lifecycle":"authoredLifecycle",
                     "reproduction":"authoredReproduction","behavior":"authoredBehavior","physiology":"authoredDiveInterval",
                     "genetics":"authoredGenetics","social":"authoredSocial","combat":"authoredCombat",
                     "migration":"authoredLocalMigration","substrate":"authoredSubstrate","metabolism":"authoredMetabolism"]
        var features=Set(mapping.compactMap { key,value in spec[key] != nil ? value : nil })
        if (spec["social"] as? [String:Any])?["organization"] != nil { features.insert("authoredGroupOrganization") }
        if let physiology=spec["physiology"] as? [String:Any],Set(physiology.keys) != ["diveSeconds"] { features.insert("authoredRespiration") }
        return Self(schema:schema,minimum:minimum,features:features)
    }
    func blockKey(catalog: NOResourceCatalog?) -> String? {
        guard let catalog else { return schema>=2 ? "ota.refreshCompatibility" : nil }
        if let version=catalog.engineVersion,let installed=try? NOResourceVersion(version),let required=try? NOResourceVersion(minimum),installed<required { return "ota.incompatibleEngine" }
        if schema>=2 && (catalog.engineVersion==nil || catalog.capabilities==nil) { return "ota.incompatibleEngine" }
        if let capabilities=catalog.capabilities {
            if !capabilities.packSchemas.contains(schema) || !features.isSubset(of:Set(capabilities.features)) { return "ota.incompatibleEngine" }
        }
        return nil
    }
}
