import UIKit
import UniformTypeIdentifiers
import CryptoKit
import Security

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
    private lazy var createButton = NOComponents.button(NOL10n.text("creator.title"),symbol:"square.and.pencil") { [weak self] in self?.createPack() }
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
        titleSet(NOL10n.text("ota.title")); heading(NOL10n.text("ota.title"),detail:NOL10n.text("ota.hint"))
        addDeviceStatus(); add(message)
        add(NOComponents.card([transferLabel,progress,createButton,importButton,upload,query,verify,install,cancel,pause,remove]))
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
        createButton.isEnabled = true // Local creation/export needs no device or authorization.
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
    private func createPack() {
        let details = deviceSession.snapshot.details
        let device = details.map { $0.stableID ?? $0.identifier }
        let slot = details?.authorization?.slot ?? 0
        let originalGeneration = generation
        // Reuse the same authorization policy as import/upload, including trusted legacy BLE.
        let canStage = canRun && record == nil && device != nil && originalGeneration != nil
        let creator = NOResourceCreatorViewController(canStage:canStage) { [weak self] name,archive in
            guard let self,canStage,self.canRun,self.record == nil,self.generation == originalGeneration,
                  let device,let current = self.deviceSession.snapshot.details,
                  (current.stableID ?? current.identifier) == device,
                  (current.authorization?.slot ?? 0) == slot else { throw NOOTAError.uncertain }
            let value = try NOResourceRecord(device:device,slot:slot,name:name,archive:archive)
            try NOResourceStore.save(value)
            self.record = value; self.receipt = nil
            self.message.text = NOL10n.text("ota.staged")
            self.renderDevice(self.deviceSession.snapshot)
        }
        present(UINavigationController(rootViewController:creator),animated:true)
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
            var views: [UIView] = [NOComponents.label(kind == "ota.creature" ? NOLifePresentation.species(item.id) : NOScenePresentation.name(item.id),style:.headline),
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
        guard Set(object.keys) == fields else { throw NOOTAError.invalid }
        if scene {
            _ = try NOScenePresentation.parseConfig(payload)
        }
        let payloadName = scene ? "scene.json" : "creature.json"
        let body = try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys])
        let digest = SHA256.hash(data:body).map { String(format:"%02x",$0) }.joined()
        let manifest: [String:Any] = ["schemaVersion":1,"packageType":scene ? "scene" : "creature",
            "speciesId":id,"packageVersion":version,"minEngineVersion":scene ? "1.2.0" : "1.1.0",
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

@MainActor
private final class NOResourceCreatorViewController: UIViewController {
    private let canStage: Bool
    private let stage: @MainActor (String,Data) throws -> Void
    private let kind = UISegmentedControl(items:[NOL10n.text("ota.creature"),NOL10n.text("ota.scene")])
    private let payload = UITextView()
    private let version = UITextField()
    private let dependencies = UITextField()
    private let message = NOComponents.label("",secondary:true)
    init(canStage: Bool,stage: @escaping @MainActor (String,Data) throws -> Void) {
        self.canStage = canStage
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
        stageButton.isEnabled = canStage
        for v in [NOComponents.label(NOL10n.text("creator.hint"),secondary:true),kind,
                  NOComponents.label(NOL10n.text("creator.version")),version,
                  NOComponents.label(NOL10n.text("creator.dependencies")),dependencies,payload,
                  NOComponents.button(NOL10n.text("creator.key")) { [weak self] in self?.shareKey() },
                  NOComponents.button(NOL10n.text("creator.export")) { [weak self] in self?.exportPack() },
                  stageButton,message] as [UIView] {
            stack.addArrangedSubview(v)
        }
        resetTemplate()
        if !canStage { message.text = NOL10n.text("creator.offline") }
    }
    @objc private func close() { dismiss(animated:true) }
    @objc private func changeKind() { resetTemplate() }
    private func resetTemplate() {
        if kind.selectedSegmentIndex == 1 {
            payload.text = """
            {
              "schemaVersion": 1, "id": "my_scene", "name": "My Scene",
              "visual": {"background":"#080418","glow":1.3,"brightness":1,"bubbles":12,"seaweed":2,"scale":0,"dayNight":false,"expressions":["feeding","life","territory","eco","other"]},
              "environment": {"currentX":0,"currentY":0,"temperature":24,"salinity":35,"aeration":0.7,"light":0.25},
              "rules": {"mode":"pet","breeding":true,"genetics":true,"predation":true,"lethal":false,"territory":true,"symbiosis":true,"environment":true},
              "population": {"squid":4,"jellyfish":6}, "decorations":[]
            }
            """
        } else {
            payload.text = """
            {
              "id": "my_neon_fish", "shape": "fish", "color": "#FF85D4",
              "scale": 0.65, "speed": 64, "food": ["flake"],
              "count": 0, "school": true, "min_y": 130, "max_y": 520
            }
            """
        }
        dependencies.text = "{}"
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
            return try NOResourceCreator.build(payload:payload.text ?? "",scene:kind.selectedSegmentIndex == 1,
                version:version.text ?? "",dependencies:dependencies.text ?? "{}")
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
    private func make() {
        guard canStage else { return }
        do {
            let result = try buildPack()
            try stage(result.0,result.1)
            dismiss(animated:true)
        } catch { message.text = NOL10n.text(NOOTAPresentation.error(error)) }
    }
}
