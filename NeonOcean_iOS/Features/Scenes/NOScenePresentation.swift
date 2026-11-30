import UIKit

nonisolated enum NOSceneResult: Sendable {
    case catalog(NOSceneCatalog), detail(NOSceneDetail), mutation(NOSceneMutation)
}
@MainActor
enum NOSceneClient {
    static func run(_ command: NOSceneCommand, session: NODeviceSession, generation: UUID,world:NOPopulationWorld?=nil) async throws -> NOSceneResult {
        let receipt = try await session.queryScene(command,generation:generation,world:world)
        do {
            switch command {
            case .list:
                let result = try NODeviceDecoder.decode(NOSceneCatalog.self,from:receipt.bytes)
                try result.validate()
                try NOSceneReceipt.checkJSON(result.revision,receipt:receipt.revision)
                return .catalog(result)
            case .get(let id), .export(let id):
                let result = try NODeviceDecoder.decode(NOSceneDetail.self,from:receipt.bytes)
                try result.validate(id:id)
                try NOSceneReceipt.checkJSON(result.revision,receipt:receipt.revision)
                return .detail(result)
            default:
                let result = try NODeviceDecoder.decode(NOSceneMutation.self,from:receipt.bytes)
                try NOSceneReceipt.checkJSON(result.revision,receipt:receipt.revision)
                guard world.map({$0==result.world}) ?? true,NOSceneSchema.id(result.active) else { throw NOSceneFailure.invalid }
                if case .activate(let id,_) = command, result.active != id { throw NOSceneFailure.invalid }
                return .mutation(result)
            }
        } catch {
            if command.expectedRevision != nil { throw NOSceneFailure.uncertain }
            throw error
        }
    }
}
@MainActor
enum NOScenePresentation {
    /// Translate built-in IDs for display only; keep server IDs and custom names intact.
    static func name(_ id: String, fallback: String? = nil) -> String {
        guard NOSceneSchema.presets.contains(id) else { return fallback ?? id }
        let key = "scene.preset." + id
        let value = NOL10n.text(key)
        return value == key ? (fallback ?? id) : value
    }
    /// User-facing scene copy; never expose protocol identifiers as descriptions.
    static func description(_ id: String) -> String {
        let key = NOSceneSchema.presets.contains(id) ? "scene.description." + id : "scene.description.custom"
        let value = NOL10n.text(key)
        return value == key ? NOL10n.text("scene.sourceUnknown") : value
    }
    static func key(_ error: Error) -> String {
        if let error = error as? NOSceneFailure {
            switch error {
            case .invalid: return "scene.invalid"
            case .conflict: return "scene.conflict"
            case .uncertain: return "scene.uncertain"
            case .unsupported: return "scene.owner"
            case .busy: return "device.error.busy"
            }
        }
        if let error = error as? NOTransactionV1.Failure {
            if error == .rejected(.conflict) { return "scene.conflict" }
            if error == .rejected(.invalid) { return "scene.rejected" }
        }
        return NOLifePresentation.error(error)
    }
    static func time(_ minute: Int) -> String { String(format:"%02d:%02d",minute/60,minute%60) }
    static func pretty<T: Encodable>(_ value: T) -> String? {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        guard var bytes = try? encoder.encode(value) else { return nil }
        if bytes.count > NOTransactionV1.maxCommand { encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]; guard let compact = try? encoder.encode(value) else { return nil }; bytes = compact }
        return String(data:bytes,encoding:.utf8)
    }
    static func parseConfig(_ text: String) throws -> NOSceneConfig {
        let bytes = Data(text.utf8)
        // Strict parser rejects duplicate keys. Exact shape rejects extra fields.
        guard bytes.count <= NOTransactionV1.maxCommand else { throw NOSceneFailure.invalid }
        let config = try NODeviceDecoder.decode(NOSceneConfig.self,from:bytes)
        try NOSceneConfig.validateShape(bytes)
        try config.validate()
        return config
    }
    static func textField(_ text: String, numeric: Bool = false) -> UITextField {
        let field = UITextField(); field.borderStyle = .roundedRect; field.text = text
        field.autocapitalizationType = .none; field.autocorrectionType = .no
        field.keyboardType = numeric ? .numbersAndPunctuation : .default
        field.heightAnchor.constraint(greaterThanOrEqualToConstant:44).isActive = true
        return field
    }
    static func jsonView(_ value: String) -> UITextView {
        let editor = UITextView()
        editor.text = value; editor.font = .monospacedSystemFont(ofSize:14,weight:.regular)
        editor.autocorrectionType = .no; editor.autocapitalizationType = .none
        editor.smartQuotesType = .no; editor.smartDashesType = .no
        editor.heightAnchor.constraint(equalToConstant:260).isActive = true
        return editor
    }
}

/// One visible page may submit a command; no hidden retry or automatic mutation.
@MainActor
class NOScenePage: NODeviceAwareViewController {
    let message = NOComponents.label("",secondary:true)
    let spinner = UIActivityIndicatorView(style:.medium)
    var sceneGeneration: UUID?
    var sceneWorld:NOPopulationWorld?
    private(set) var running = false
    private(set) var visible = false
    private var token: UUID?
    private var mutationInFlight = false
    var canRun: Bool {
        visible && !running && sceneGeneration != nil &&
        deviceSession.snapshot.connectionGeneration == sceneGeneration && deviceSession.snapshot.canQueryScene
    }
    override func viewWillAppear(_ animated: Bool) {
        visible = true
        super.viewWillAppear(animated)
    }
    override func viewWillDisappear(_ animated: Bool) {
        visible = false
        super.viewWillDisappear(animated)
    }
    func addProgress() { add(message); add(spinner); spinner.isHidden = true }
    func connectionLost() {
        sceneWorld=nil
        if mutationInFlight { message.text = NOL10n.text("scene.uncertain") }
        else if message.text != NOL10n.text("scene.uncertain") { message.text = NOL10n.text("life.connectionChanged") }
        token = nil; running = false; mutationInFlight = false
        spinner.stopAnimating(); spinner.isHidden = true
    }
    func execute(_ command: NOSceneCommand, completion: @escaping @MainActor (NOSceneResult)->Void, failed: (@MainActor (Error)->Void)? = nil) {
        guard canRun, let generation = sceneGeneration else { return }
        // Local validation before reserving the BLE lane.
        do { _ = try command.encoded() } catch { message.text = NOL10n.text("scene.invalid"); return }
        let id = UUID(), session = deviceSession
        let world=command.expectedRevision == nil ? nil : sceneWorld
        if command.expectedRevision != nil && session.snapshot.dashboard.info?.capabilities.contains("world_scene_v1")==true && world==nil { message.text=NOL10n.text("scene.conflict");return }
        token = id; running = true; mutationInFlight = command.expectedRevision != nil
        message.text = NOL10n.text("state.loading")
        spinner.isHidden = false; spinner.startAnimating()
        renderDevice(session.snapshot)
        Task { [weak self] in
            do {
                let result = try await NOSceneClient.run(command,session:session,generation:generation,world:world)
                guard let self,self.token == id,session.snapshot.connectionGeneration == generation else { return }
                switch result {
                case .catalog(let value): self.sceneWorld=value.world
                case .detail(let value): self.sceneWorld=value.world
                case .mutation(let value): self.sceneWorld=value.world
                }
                self.message.text = command.expectedRevision == nil ? "" : NOL10n.text("scene.committed")
                completion(result)
            } catch {
                guard let self,self.token == id,session.snapshot.connectionGeneration == generation else { return }
                self.message.text = NOL10n.text(NOScenePresentation.key(error))
                failed?(error)
            }
            guard let self,self.token == id,session.snapshot.connectionGeneration == generation else { return }
            self.token = nil; self.running = false; self.mutationInFlight = false
            self.spinner.stopAnimating(); self.spinner.isHidden = true
            self.renderDevice(session.snapshot)
        }
    }
    func confirm(_ key: String, destructive: Bool = false, action: @escaping @MainActor ()->Void) {
        guard canRun,presentedViewController == nil else { return }
        let expectedGeneration=sceneGeneration,expectedWorld=sceneWorld
        let alert = UIAlertController(title:NOL10n.text("binding.confirm"),message:NOL10n.text(key),preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        alert.addAction(UIAlertAction(title:NOL10n.text("binding.confirm"),style:destructive ? .destructive : .default) { [weak self] _ in
            guard let self,self.canRun,self.sceneGeneration==expectedGeneration,self.sceneWorld==expectedWorld else { return }; action()
        })
        present(alert,animated:true)
    }
}
