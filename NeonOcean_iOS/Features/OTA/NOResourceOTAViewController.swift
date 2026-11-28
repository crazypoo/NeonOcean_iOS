import UIKit
import UniformTypeIdentifiers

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
    private let body = UIStackView()
    private let message = NOComponents.label("",secondary:true)
    private let transferLabel = NOComponents.label("",secondary:true)
    private let progress = UIProgressView(progressViewStyle:.default)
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
    private lazy var refresh = NOComponents.button(NOL10n.text("ota.catalog"),symbol:"arrow.clockwise") { [weak self] in self?.run(.catalog) }

    override func viewDidLoad() {
        super.viewDidLoad()
        setTitle(NOL10n.text("ota.title")); heading(NOL10n.text("ota.title"),detail:NOL10n.text("ota.hint"))
        addDeviceStatus(); add(message)
        add(NOComponents.card([transferLabel,progress,importButton,upload,query,verify,install,cancel,pause,remove]))
        add(refresh); body.axis = .vertical; body.spacing = 12; add(body)
        reloadRecord()
        built = true; renderDevice(deviceSession.snapshot)
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if task == nil { reloadRecord(); if built { renderDevice(deviceSession.snapshot) } }
    }
    private func reloadRecord() {
        do { record = try NOResourceStore.load(); loadFailed = false }
        catch { loadFailed = true; message.text = NOL10n.text("ota.storage") }
    }
    private var canRun: Bool { task == nil && !loadFailed && deviceSession.snapshot.canQueryResource && generation == deviceSession.snapshot.connectionGeneration }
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
        let active = canRun, own = matches(snapshot)
        let live = snapshot.resourceProgress
        let ack = (task != nil && live?.id == record?.id) ? live : receipt
        if let record {
            var text = record.name + "\n" + "\(record.archive.count) bytes · ID \(record.id)"
            if !own { text += "\n" + NOL10n.text("ota.wrongDevice") }
            if record.installAttempted && !record.terminal { text += "\n" + NOL10n.text("ota.installAttempted") }
            if let ack {
                text += "\n" + NOL10n.text("ota.phase." + String(ack.phase.rawValue)) + "\n\(ack.offset)/\(ack.size) bytes"
                progress.progress = Float(ack.offset)/Float(max(1,ack.size))
            } else { progress.progress = 0; text += "\n" + NOL10n.text("ota.queryHint") }
            transferLabel.text = text
        } else { transferLabel.text = NOL10n.text("ota.noArchive"); progress.progress = 0 }
        importButton.isEnabled = active && record == nil
        upload.isEnabled = active && own && record?.terminal == false && record?.installAttempted == false &&
            (receipt == nil || receipt?.phase == .receiving)
        query.isEnabled = active && own
        verify.isEnabled = active && own && receipt?.phase == .receiving && receipt?.offset == record?.archive.count
        install.isEnabled = active && own && receipt?.phase == .verified && record?.terminal == false
        cancel.isEnabled = active && own && [.receiving,.verified,.failed,.cancelled].contains(receipt?.phase ?? .empty)
        pause.isEnabled = task != nil
        remove.isEnabled = task == nil && !snapshot.lifeBusy && record != nil && !loadFailed
        refresh.isEnabled = active
        drawCatalog()
    }
    private func pick() {
        guard canRun,record == nil else { return }
        let type = UTType(filenameExtension:"neonpack") ?? .data
        let picker = UIDocumentPickerViewController(forOpeningContentTypes:[type,.data],asCopy:true)
        picker.allowsMultipleSelection = false; picker.delegate = self
        present(picker,animated:true)
    }
    func documentPicker(_ controller: UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) {
        guard canRun,record == nil,let url = urls.first,let details = deviceSession.snapshot.details else { return }
        do {
            record = try NOResourceStore.importFile(url,device:details.stableID ?? details.identifier,slot:details.authorization?.slot ?? 0)
            receipt = nil; message.text = NOL10n.text("ota.staged")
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
        guard canRun,let generation else { return }
        if action.record != nil && !matches(deviceSession.snapshot) { return }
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
                    case .selected:
                        self.catalog = nil; self.message.text = NOL10n.text("ota.selectionReceipt")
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
        let key = catalog.map { "\($0.revision):\(offset):\(canRun):\($0.species.count):\($0.scenes?.count ?? 0)" } ?? "empty"
        guard catalogRenderKey != key else { return }
        catalogRenderKey = key
        NOLifePresentation.clear(body)
        guard let catalog else { return }
        let items = catalog.species.map{("ota.creature",$0)} + (catalog.scenes ?? []).map{("ota.scene",$0)}
        body.addArrangedSubview(NOComponents.label(NOL10n.text("scene.revision") + " \(catalog.revision) · \(items.count)",secondary:true))
        if items.isEmpty { body.addArrangedSubview(NOComponents.label(NOL10n.text("ota.emptyCatalog"),secondary:true)) }
        for (kind,item) in items.dropFirst(offset).prefix(12) {
            var views: [UIView] = [NOComponents.label(item.id,style:.headline),
                NOComponents.label(NOL10n.text(kind) + " · " + (item.active ?? NOL10n.text("ota.inactive")),secondary:true)]
            let versions = item.versions.sorted { a,b in
                guard let x = try? NOResourceVersion(a),let y = try? NOResourceVersion(b) else { return a < b }
                return x > y
            }
            for version in versions {
                let button = NOComponents.button(version + (version == item.active ? " ✓" : "")) { [weak self] in self?.select(item,version:version) }
                button.isEnabled = canRun && version != item.active; views.append(button)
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
    private func select(_ entry: NOResourceEntry,version: String?) {
        guard canRun else { return }
        NOOTAPresentation.confirm(self,key:version == nil ? "ota.deactivateConfirm" : "ota.selectConfirm",destructive:version == nil) { [weak self] in
            self?.run(.select(entry,version:version))
        }
    }
}
