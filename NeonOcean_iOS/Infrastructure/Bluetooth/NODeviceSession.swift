import Foundation
import CoreBluetooth
import PToolsBluetooth
import PToolsLogging
import PToolsStorage

/// Scene-owned, single real BLE central and generation-owned read-only transaction lane.
/// No automatic pairing, background reconnection or application command replay.
@MainActor
final class NODeviceSession {
    private let central = PTBluetoothCentral()
    private let storage = PTUserDefaultsStorage()
    private let recordKey = "neonocean.ble.lastVerifiedDevice.v1"
    private var operation: Task<Void, Never>?
    private var operationID: UUID?
    private var radioTask: Task<Void, Never>?
    private var radioID: UUID?
    private var linkTask: Task<Void, Never>?
    private var link: PTBluetoothConnection?
    private var linkID: UUID?
    private var transactionLane: NOTransactionLane?
    private var lifeID: UUID?
    private var feedingRun: NOFeedingRun?
    private var feedingTask: Task<Void, Never>?
    private var feedingID: UUID?
    private var dashboardTask: Task<Void, Never>?
    private var dashboardID: UUID?
    private var authorizationTask: Task<Void, Never>?
    private var authorizationID: UUID?
    private var reconnectTask: Task<Void, Never>?
    private var reconnectID: UUID?
    private var reconnectBudget = 3
    private var softwareDeviceID: UUID?
    private var softwareReconnectLimit: Int { snapshot.softwareExpectedBuild == nil ? 3 : 8 }
    private var shouldReconnect: Bool { snapshot.autoReconnect || snapshot.softwareExpectedBuild != nil }
    private let autoKey = "neonocean.ble.autoReconnect.v1"
    private var observers: [UUID: AsyncStream<NODeviceSnapshot>.Continuation] = [:]
    private var recordMutation = 0
    private(set) var snapshot = NODeviceSnapshot()

    init() {
        snapshot.autoReconnect = UserDefaults.standard.bool(forKey: autoKey)
        let storage = storage, key = recordKey
        Task { [weak self] in
            do {
                guard let bytes = try await storage.data(for: key) else { return }
                let record = try JSONDecoder().decode(NORememberedDevice.self, from: bytes)
                guard let self, self.recordMutation == 0 else { return }
                self.snapshot.remembered = record
                self.publish()
                self.scheduleReconnect()
            } catch {
                guard let self, self.recordMutation == 0 else { return }
                self.snapshot.storageWarning = true
                self.publish()
            }
        }
    }

    deinit {
        operation?.cancel()
        radioTask?.cancel()
        linkTask?.cancel()
        feedingTask?.cancel()
        dashboardTask?.cancel()
        authorizationTask?.cancel()
        reconnectTask?.cancel()
        for continuation in observers.values { continuation.finish() }
        if let link { Task { await link.disconnect() } }
    }

    func snapshots() -> AsyncStream<NODeviceSnapshot> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<NODeviceSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
        observers[id] = continuation
        continuation.yield(snapshot)
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.observers.removeValue(forKey: id) }
        }
        return stream
    }

    private func publish() {
        for continuation in observers.values { continuation.yield(snapshot) }
    }

    private func phase(_ phase: NODevicePhase, error: String? = nil) {
        if snapshot.phase != phase {
            PTLogger.info("NeonOcean BLE phase: " + phase.rawValue, category: .bluetooth)
        }
        snapshot.phase = phase
        snapshot.errorKey = error
        if phase != .ready {
            if snapshot.feeding.phase.busy {
                snapshot.feeding.phase = .uncertain
                snapshot.feeding.errorKey = "feeding.error.uncertain"
            }
            feedingID = nil
            feedingTask?.cancel()
            feedingTask = nil
            feedingRun = nil
            snapshot.feedingReserved = false
            lifeID = nil
            snapshot.lifeBusy = false
            snapshot.connectionGeneration = nil
            snapshot.details = nil
            snapshot.ecologyStatus = nil
            snapshot.ecologyError = nil
            snapshot.graphicsStatus = nil
            snapshot.graphicsError = nil
            transactionLane?.invalidate()
            transactionLane = nil
            dashboardID = nil
            dashboardTask?.cancel()
            dashboardTask = nil
            snapshot.dashboard = .init()
            authorizationID = nil
            authorizationTask?.cancel()
            authorizationTask = nil
            snapshot.authorizationBusy = false
            snapshot.softwareBusy = false
            snapshot.members = []
            if phase != .pairing && phase != .verifying { snapshot.bindingInfo = nil }
            snapshot.authorizationError = nil
        }
        publish()
    }

    func activate() {
        let wasInactive = !snapshot.active
        snapshot.active = true
        if wasInactive { reconnectBudget = softwareReconnectLimit }
        publish()
        scheduleReconnect()
    }

    func suspend() {
        snapshot.active = false
        cancelReconnect()
        radioID = nil
        radioTask?.cancel()
        radioTask = nil
        snapshot.radio = nil
        snapshot.devices = []
        snapshot.scanCompleted = false
        disconnectLink()
        publish()
    }

    private func observeRadio() {
        guard radioTask == nil else { return }
        let id = UUID()
        radioID = id
        let central = central
        radioTask = Task { [weak self] in
            let states = await central.systemStates()
            for await state in states {
                guard let self, !Task.isCancelled, self.radioID == id else { return }
                self.snapshot.radio = state
                self.publish()
                if state != .poweredOn && self.snapshot.phase == .ready {
                    self.disconnectLink()
                } else if state == .poweredOn {
                    self.scheduleReconnect()
                }
            }
            guard let self, self.radioID == id else { return }
            self.radioID = nil
            self.radioTask = nil
        }
    }

    private func owns(_ id: UUID) -> Bool { operationID == id }
    private func check(_ id: UUID) throws {
        try Task.checkCancellation()
        guard owns(id), snapshot.active else { throw CancellationError() }
    }

    func scan() {
        guard snapshot.canStart, operation == nil, link == nil else { return }
        cancelReconnect()
        observeRadio()
        let id = UUID()
        operationID = id
        snapshot.devices = []
        snapshot.scanCompleted = false
        phase(.scanning)
        operation = Task { [weak self] in
            guard let self else { return }
            await self.runScan(id)
        }
    }

    private func runScan(_ id: UUID) async {
        var errorKey: String?
        do {
            try check(id)
            try await central.waitUntilPoweredOn(timeout: 10)
            try check(id)
            let stream = await central.scanResults(policy: .init(
                serviceUUIDs: [.init(rawValue: NOProtocolV1.feedingService)],
                duplicatePolicy: .discard, timeout: 8
            ))
            var results: [String: PTDiscoveredPeripheral] = [:]
            for try await device in stream {
                try check(id)
                guard UUID(uuidString: device.identifier) != nil else { continue }
                results[device.identifier] = device
                // Bound retained UI candidates; update RSSI/name only from real advertisements.
                if results.count > 64 {
                    let sorted = results.values.sorted { $0.rssi > $1.rssi }
                    results = Dictionary(uniqueKeysWithValues: sorted.prefix(64).map { ($0.identifier, $0) })
                }
                snapshot.devices = results.values.sorted {
                    $0.rssi == $1.rssi ? $0.identifier < $1.identifier : $0.rssi > $1.rssi
                }
                publish()
            }
            try check(id)
            snapshot.scanCompleted = true
        } catch {
            if !Task.isCancelled, snapshot.active {
                errorKey = Self.errorKey(for: error)
                log(error)
            }
        }
        await central.stopScan()
        guard owns(id) else { return }
        finishOperation(id, error: errorKey)
    }

    func connect(to identifier: String) {
        guard let item = snapshot.devices.first(where: { $0.identifier == identifier }),
              let uuid = UUID(uuidString: item.identifier) else { return }
        let name = item.name.flatMap { $0.isEmpty ? nil : $0 } ?? "NeonOcean"
        let expected = snapshot.remembered?.identifier == uuid ? snapshot.remembered?.stableID : nil
        cancelReconnect()
        reconnectBudget = 3
        beginConnect(.init(identifier: uuid, name: name, stableID: expected), allowClaim: true, automatic: false)
    }

    func reconnect() {
        guard let record = snapshot.remembered else { return }
        cancelReconnect()
        reconnectBudget = softwareReconnectLimit
        beginConnect(record, allowClaim: false, automatic: false)
    }

    private func beginConnect(_ device: NORememberedDevice, allowClaim: Bool, automatic: Bool) {
        guard snapshot.active, operation == nil, link == nil, snapshot.canStart else { return }
        observeRadio()
        let id = UUID()
        operationID = id
        phase(.connecting)
        operation = Task { [weak self] in
            guard let self else { return }
            await self.runConnect(id, device: device, allowClaim: allowClaim, automatic: automatic)
        }
    }

    private func runConnect(_ id: UUID, device: NORememberedDevice, allowClaim: Bool, automatic: Bool) async {
        var candidate: PTBluetoothConnection?
        do {
            try check(id)
            try await central.waitUntilPoweredOn(timeout: 10)
            try check(id)
            let connection = try await central.connect(identifier: device.identifier.uuidString, timeout: 20, reconnect: .none)
            candidate = connection
            try check(id)
            phase(.verifying)
            let characteristics = try await connection.characteristics().map {
                NOCharacteristicDescription(service: $0.serviceUUID.rawValue, characteristic: $0.characteristicUUID.rawValue, properties: $0.properties)
            }
            try check(id)
            try NODeviceContract.validateInfo(characteristics)
            let binding = characteristics.contains { $0.service == NOBindingV1.service.uppercased() }
            var stableID: UUID?
            var authorization: NOBindingV1.Authorization?
            var verifiedDevice = device
            if binding {
                try NODeviceContract.validateBinding(characteristics)
                let info = try NOBindingV1.decodeInfo(await bindingRead(connection, NOBindingV1.info))
                try check(id)
                if let expected = device.stableID, expected != info.deviceID { throw NOBindingV1.Failure.identityMismatch }
                stableID = info.deviceID
                snapshot.bindingInfo = info
                publish()
                // Only a deliberate scan-result selection may CLAIM. Auto/manual remembered
                // reconnect always reads the authenticated status, never claims a new slot.
                if allowClaim && info.windowOpen && info.phoneCount < info.maxPhones {
                    phase(.pairing)
                    do {
                        try await bindingWrite(connection, NOBindingV1.claim, timeout: 100)
                    } catch {
                        try check(id)
                        guard Self.isSecurityError(error), await connection.currentInfo().state == .ready else { throw error }
                        // A single retry after CoreBluetooth reports an ATT security error.
                        // The OS owns its passkey UI. No app PIN, no Just Works downgrade.
                        try await bindingWrite(connection, NOBindingV1.claim, timeout: 100)
                    }
                    try check(id)
                }
                phase(.verifying)
                let auth = try NOBindingV1.decodeAuthorization(await bindingRead(connection, NOBindingV1.status, timeout: 30))
                try check(id)
                guard auth.role != .none else {
                    throw info.windowOpen ? NOBindingV1.Failure.unauthorized : NOBindingV1.Failure.windowClosed
                }
                authorization = auth
                snapshot.bindingInfo = .init(deviceID: info.deviceID, windowOpen: auth.windowOpen, phoneCount: auth.phoneCount, maxPhones: info.maxPhones)
                verifiedDevice.stableID = info.deviceID
            } else if device.stableID != nil {
                throw NOBindingV1.Failure.legacyChanged
            }
            // Business Info is protected and can acquire the Pi's single business lease.
            let bytes = try await connection.read(
                service: .init(rawValue: NOProtocolV1.feedingService),
                characteristic: .init(rawValue: NOProtocolV1.deviceInfo), timeout: 30)
            try check(id)
            let advertised = try NOProtocolV1.decodeInfo(bytes)
            guard advertised.contains(.binding) == binding else { throw NOBindingV1.Failure.invalidFrame }
            let capabilities = authorization.map { NOBindingV1.effective(advertised, role: $0.role) } ?? advertised.subtracting([.software,.graphics,.ecology])
            let transport: NOAckTransport = binding ? .readStatus : .notification
            let responseLength = try await connection.maximumWriteValueLength(withResponse: true)
            let streamLength = try await connection.maximumWriteValueLength(withResponse: false)
            try check(id)
            try NODeviceContract.validate(capabilities: capabilities, characteristics: characteristics,
                                          responseLength: responseLength, streamLength: streamLength)
            // Verify subscribe barrier on the mandatory status characteristic. No command is written.
            // Release it before marking ready so Phase 03 owns future transaction subscriptions.
            if transport == .notification {
                let subscription = try await connection.subscribe(service: .init(rawValue: NOProtocolV1.feedingService),
                    characteristic: .init(rawValue: NOProtocolV1.feedingStatus), timeout: 10)
                await subscription.cancel()
            }
            try check(id)
            guard await connection.currentInfo().state == .ready else { throw NODeviceContract.Failure.disconnected }
            try check(id)
            recordMutation += 1
            do {
                try await storage.set(JSONEncoder().encode(verifiedDevice), for: recordKey)
                snapshot.remembered = verifiedDevice
                snapshot.storageWarning = false
            } catch {
                snapshot.storageWarning = true
                log(error)
            }
            try check(id)
            guard await connection.currentInfo().state == .ready else { throw NODeviceContract.Failure.disconnected }
            try check(id)
            if softwareDeviceID != stableID {
                snapshot.softwareExpectedBuild = nil
                snapshot.softwareStatus = nil
                snapshot.softwareError = nil
                softwareDeviceID = stableID
            }
            link = connection
            linkID = id
            snapshot.connectionGeneration = id
            snapshot.details = .init(identifier: device.identifier, name: device.name, capabilities: capabilities,
                                     responseLength: responseLength, streamLength: streamLength, characteristicCount: characteristics.count,
                                     stableID: stableID, authorization: authorization, transport: transport)
            operation = nil
            operationID = nil
            candidate = nil
            if capabilities.contains(.device) {
                transactionLane = NOTransactionLane(connection: connection, writeLength: responseLength, transport: transport)
            }
            snapshot.reconnectAttempt = 0
            phase(.ready)
            watchLink(connection, id: id)
            if snapshot.softwareExpectedBuild != nil {
                if capabilities.contains(.software) { refreshSoftware() }
                else { snapshot.softwareExpectedBuild = nil; snapshot.softwareError = "software.unconfirmed"; publish() }
            } else { refreshDashboard() }
        } catch {
            if let candidate { await candidate.disconnect() }
            guard owns(id) else { return }
            let cancelled = Task.isCancelled || !snapshot.active || snapshot.phase == .stopping
            if !cancelled { log(error) }
            let key = Self.errorKey(for: error)
            finishOperation(id, error: cancelled ? nil : key)
            if automatic && !cancelled && Self.retryable(error, softwareRestart: snapshot.softwareExpectedBuild != nil) { scheduleReconnect() }
            else if automatic && !cancelled { reconnectBudget = 0 }
            if reconnectTask == nil { snapshot.reconnectAttempt = 0; publish() }
        }
    }

    private func watchLink(_ connection: PTBluetoothConnection, id: UUID) {
        linkTask = Task { [weak self] in
            let states = await connection.states()
            for await state in states {
                guard !Task.isCancelled else { return }
                if state != .ready { break }
            }
            guard !Task.isCancelled, let self, self.linkID == id else { return }
            self.link = nil
            self.linkID = nil
            self.linkTask = nil
            self.phase(.failed, error: "ble.error.disconnected")
            self.scheduleReconnect()
        }
    }

    /// Exclusive feeding reservation across the existing business/authorization lanes.
    @discardableResult
    func startFeeding(food: NOFeedingV1.Food, telemetry: NOFeedingV1.Telemetry) -> Bool {
        guard snapshot.canFeed, feedingRun == nil, lifeID == nil, dashboardTask == nil, authorizationTask == nil,
              let connection = link, let generation = linkID, let details = snapshot.details,
              details.responseLength >= 14, details.streamLength >= 14 else { return false }
        let id = UUID()
        feedingID = id
        snapshot.feeding = .init(phase: .starting, food: food)
        snapshot.feedingReserved = true
        let run = NOFeedingRun(connection: connection, transport: details.transport, food: food, telemetry: telemetry) { [weak self] value in
            guard let self, self.feedingID == id, self.linkID == generation else { return }
            self.snapshot.feeding = value
            self.publish()
        }
        feedingRun = run
        publish()
        feedingTask = Task { [weak self] in
            await run.run()
            guard let self, self.feedingID == id, self.linkID == generation else { return }
            self.feedingID = nil
            self.feedingRun = nil
            self.feedingTask = nil
            self.snapshot.feedingReserved = false
            self.publish()
        }
        return true
    }

    func updateFeedingMotion(_ telemetry: NOFeedingV1.Telemetry) { feedingRun?.updateMotion(telemetry) }
    func feedingParticleExited(x: Int) -> Bool { feedingRun?.particleExited(x: x) ?? false }
    func stopFeeding() { feedingRun?.stop() }

    /// Closed Device query surface for marine life and ecology. The generation fence prevents a
    /// result from a previous aquarium from entering the current screen.
    func queryLife(_ command: NODeviceCommand, generation: UUID) async throws -> Data {
        guard snapshot.active, snapshot.phase == .ready, linkID == generation,
              let lane = transactionLane else { throw NOLifeFailure.disconnected }
        switch command {
        case .creatures, .individual, .lineage, .status, .events, .territories, .relations: break
        default: throw NOLifeFailure.unsupported
        }
        if let info = snapshot.dashboard.info, !info.capabilities.contains(command.rawValue) {
            throw NOLifeFailure.unsupported
        }
        guard snapshot.softwareExpectedBuild == nil, lifeID == nil, feedingRun == nil, dashboardTask == nil, authorizationTask == nil else { throw NOLifeFailure.busy }
        let token = UUID()
        lifeID = token; snapshot.lifeBusy = true; publish()
        defer {
            if lifeID == token { lifeID = nil; snapshot.lifeBusy = false; publish() }
        }
        let raw = try await lane.query(command)
        guard snapshot.active, snapshot.phase == .ready, linkID == generation, lifeID == token else { throw NOLifeFailure.disconnected }
        return raw
    }

    /// One shared read-only lane. Future features must extend this owner, not open a second central.
    func refreshDashboard() {
        guard snapshot.active, snapshot.phase == .ready, snapshot.softwareExpectedBuild == nil, feedingRun == nil, lifeID == nil, dashboardTask == nil, authorizationTask == nil,
              let lane = transactionLane, let connectionID = linkID else { return }
        let id = UUID()
        dashboardID = id
        snapshot.dashboard.loading = true
        snapshot.dashboard.errorKey = nil
        snapshot.dashboard.infoErrorKey = nil
        snapshot.dashboard.diagnosticsErrorKey = nil
        publish()
        dashboardTask = Task { [weak self] in
            guard let self else { return }
            await self.runDashboard(lane: lane, id: id, connectionID: connectionID)
        }
    }

    private func dashboardCurrent(_ id: UUID, _ connectionID: UUID) -> Bool {
        !Task.isCancelled && snapshot.active && snapshot.phase == .ready &&
            dashboardID == id && linkID == connectionID
    }

    private func runDashboard(lane: NOTransactionLane, id: UUID, connectionID: UUID) async {
        defer {
            if dashboardID == id {
                dashboardTask = nil
                dashboardID = nil
                snapshot.dashboard.loading = false
                publish()
            }
        }
        // Status first, so the user sees the ecological snapshot without waiting for optional diagnostics.
        do {
            let raw = try await lane.query(.status)
            let value = try NODeviceDecoder.decode(NODeviceStatus.self, from: raw)
            try value.validate()
            guard dashboardCurrent(id, connectionID) else { return }
            snapshot.dashboard.status = value
            snapshot.dashboard.receivedAt = Date()
            publish()
        } catch {
            guard dashboardCurrent(id, connectionID) else { return }
            snapshot.dashboard.errorKey = Self.queryErrorKey(error)
            PTLogger.warning("NeonOcean Device status query failed", category: .bluetooth)
            publish()
            // Busy/failed status is not a reason to send more requests automatically.
            return
        }
        do {
            let raw = try await lane.query(.info)
            let value = try NODeviceDecoder.decode(NODeviceInfo.self, from: raw)
            guard value.protocolVersion == 1 else { throw NOTransactionV1.Failure.invalidModel }
            guard dashboardCurrent(id, connectionID) else { return }
            snapshot.dashboard.info = value
            publish()
        } catch {
            guard dashboardCurrent(id, connectionID) else { return }
            snapshot.dashboard.info = nil
            snapshot.dashboard.infoErrorKey = Self.queryErrorKey(error)
            publish()
            return
        }
        guard dashboardCurrent(id, connectionID) else { return }
        // The Info response enumerates supported JSON commands.
        guard snapshot.dashboard.info?.capabilities.contains("diagnostics") == true else {
            snapshot.dashboard.diagnostics = nil
            snapshot.dashboard.diagnosticsErrorKey = "device.error.unsupported"
            publish()
            return
        }
        do {
            let raw = try await lane.query(.diagnostics)
            let value = try NODeviceDecoder.decode(NODeviceDiagnostics.self, from: raw)
            guard dashboardCurrent(id, connectionID) else { return }
            snapshot.dashboard.diagnostics = value
            publish()
        } catch {
            guard dashboardCurrent(id, connectionID) else { return }
            snapshot.dashboard.diagnostics = nil
            snapshot.dashboard.diagnosticsErrorKey = Self.queryErrorKey(error)
            PTLogger.warning("NeonOcean Device diagnostics query failed", category: .bluetooth)
            publish()
        }
    }

    private static func queryErrorKey(_ error: Error) -> String {
        if let failure = error as? NOTransactionV1.Failure {
            switch failure {
            case .rejected(.busy), .queueFull: return "device.error.busy"
            case .rejected(.invalid), .unsupported: return "device.error.unsupported"
            case .rejected(.io): return "device.error.io"
            case .timedOut, .disconnected: return "device.error.interrupted"
            default: return "device.error.protocol"
            }
        }
        if error is PTBluetoothError || error is CancellationError { return "device.error.interrupted" }
        return "device.error.protocol"
    }

    func cancelDiscovery() {
        if snapshot.phase == .scanning || snapshot.phase == .connecting || snapshot.phase == .pairing || snapshot.phase == .verifying {
            setAutoReconnect(false)
            disconnectLink()
        }
    }

    func disconnect() {
        snapshot.softwareExpectedBuild = nil
        setAutoReconnect(false)
        disconnectLink()
    }

    private func disconnectLink() {
        if let operation {
            phase(.stopping)
            operation.cancel()
            return
        }
        guard let connection = link else {
            phase(.idle)
            return
        }
        linkTask?.cancel()
        linkTask = nil
        linkID = nil
        link = nil
        let id = UUID()
        operationID = id
        phase(.stopping)
        operation = Task { [weak self] in
            await connection.disconnect()
            self?.finishOperation(id, error: nil)
            self?.scheduleReconnect()
        }
    }

    func forget() {
        guard operation == nil, link == nil, !snapshot.phase.busy else { return }
        snapshot.softwareExpectedBuild = nil
        snapshot.softwareStatus = nil
        softwareDeviceID = nil
        setAutoReconnect(false)
        let id = UUID()
        operationID = id
        recordMutation += 1
        phase(.stopping)
        let storage = storage, key = recordKey
        operation = Task { [weak self] in
            var error: String?
            do { try await storage.removeValue(for: key) }
            catch { error = "ble.error.storage" }
            guard let self, self.owns(id) else { return }
            if error == nil { self.snapshot.remembered = nil }
            self.snapshot.storageWarning = error != nil
            self.finishOperation(id, error: error)
        }
    }

    private func finishOperation(_ id: UUID, error: String?) {
        guard owns(id) else { return }
        operation = nil
        operationID = nil
        phase(error == nil ? .idle : .failed, error: error)
    }

    private func log(_ error: Error) {
        // Do not log device name, identifier, payload, or raw error description.
        PTLogger.warning("NeonOcean BLE operation failed: " + Self.errorKey(for: error), category: .bluetooth)
    }

    func setAutoReconnect(_ enabled: Bool) {
        snapshot.autoReconnect = enabled
        UserDefaults.standard.set(enabled, forKey: autoKey)
        if enabled { reconnectBudget = softwareReconnectLimit; scheduleReconnect() }
        else { cancelReconnect() }
        publish()
    }

    private func cancelReconnect() {
        reconnectID = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        snapshot.reconnectAttempt = 0
    }

    private func scheduleReconnect() {
        guard snapshot.active, shouldReconnect, snapshot.canStart,
              reconnectBudget > 0, operation == nil, reconnectTask == nil,
              let device = snapshot.remembered, device.stableID != nil,
              snapshot.radio != .unauthorized, snapshot.radio != .unsupported,
              snapshot.radio != .poweredOff else { return }
        let attempt = max(1, softwareReconnectLimit + 1 - reconnectBudget)
        let delays = [2,5,10,15,20,30,30,30]
        let delay = delays[min(attempt - 1, delays.count - 1)]
        let token = UUID()
        reconnectID = token
        snapshot.reconnectAttempt = attempt
        publish()
        reconnectTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, self.reconnectID == token else { return }
            self.reconnectID = nil
            self.reconnectTask = nil
            guard self.snapshot.active, self.shouldReconnect, self.snapshot.canStart,
                  self.operation == nil, self.snapshot.remembered == device,
                  self.snapshot.radio != .poweredOff, self.snapshot.radio != .unauthorized, self.snapshot.radio != .unsupported else {
                self.snapshot.reconnectAttempt = 0; self.publish(); return
            }
            self.reconnectBudget -= 1
            self.beginConnect(device, allowClaim: false, automatic: true)
        }
    }

    private static func retryable(_ error: Error, softwareRestart: Bool = false) -> Bool {
        // Never automatically retry an authorization, identity or malformed protocol error.
        guard let error = error as? PTBluetoothError else { return false }
        switch error {
        case .timeout, .peripheralNotFound: return true
        case .operationFailed: return softwareRestart && !Self.isSecurityError(error)
        default: return false
        }
    }

    private static func isSecurityError(_ error: Error) -> Bool {
        let ns = error as NSError
        return ns.domain == CBATTErrorDomain &&
            [CBATTError.Code.insufficientAuthentication.rawValue, CBATTError.Code.insufficientEncryption.rawValue,
             CBATTError.Code.insufficientEncryptionKeySize.rawValue].contains(ns.code)
    }

    private func bindingRead(_ connection: PTBluetoothConnection, _ characteristic: String, timeout: TimeInterval = 10) async throws -> Data {
        try await connection.read(service: .init(rawValue: NOBindingV1.service), characteristic: .init(rawValue: characteristic), timeout: timeout)
    }

    private func bindingWrite(_ connection: PTBluetoothConnection, _ bytes: Data, timeout: TimeInterval = 10) async throws {
        try await connection.write(bytes, service: .init(rawValue: NOBindingV1.service),
                                   characteristic: .init(rawValue: NOBindingV1.control), withResponse: true, timeout: timeout)
    }

    // Reuse the authorization lane so feeding/dashboard/life and firmware commands never interleave.
    func refreshGraphics() { manageGraphics(nil) }
    func updateGraphics(_ settings: NOGraphicsV1.Settings) { manageGraphics(settings) }
    private func manageGraphics(_ settings: NOGraphicsV1.Settings?) {
        guard snapshot.canManageGraphics, authorizationTask == nil, feedingRun == nil, lifeID == nil, dashboardTask == nil,
              let connection = link, let generation = linkID else { return }
        let token = UUID()
        authorizationID = token
        snapshot.authorizationBusy = true
        snapshot.graphicsError = nil
        publish()
        authorizationTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.authorizationID == token {
                    self.authorizationTask = nil
                    self.authorizationID = nil
                    self.snapshot.authorizationBusy = false
                    self.publish()
                }
            }
            do {
                let auth = try NOBindingV1.decodeAuthorization(await self.bindingRead(connection, NOBindingV1.status))
                guard self.authorizationCurrent(token, generation), auth.role == .owner else { throw NOBindingV1.Failure.unauthorized }
                if let settings {
                    try await connection.write(settings.encode(), service: .init(rawValue: NOGraphicsV1.service), characteristic: .init(rawValue: NOGraphicsV1.control), withResponse: true, timeout: 10)
                }
                for attempt in 0..<12 {
                    guard self.authorizationCurrent(token, generation) else { return }
                    let value = try NOGraphicsV1.decode(await connection.read(service: .init(rawValue: NOGraphicsV1.service), characteristic: .init(rawValue: NOGraphicsV1.status), timeout: 10))
                    guard self.authorizationCurrent(token, generation) else { return }
                    self.snapshot.graphicsStatus = value
                    if let settings {
                        var expected = settings
                        expected.revision += 1
                        guard value.requested == expected else { throw NOGraphicsV1.Failure.unconfirmed }
                        if value.applied { return }
                    } else { return }
                    if attempt == 11 { throw NOGraphicsV1.Failure.unconfirmed }
                    try await Task.sleep(for: .milliseconds(500))
                }
            } catch {
                guard self.authorizationCurrent(token, generation) else { return }
                self.snapshot.graphicsError = "graphics.error"
            }
        }
    }

    func refreshEcology() { manageEcology(nil) }
    func updateEcology(_ settings: NOEcologySettingsV1.Settings) { manageEcology(settings) }
    private func manageEcology(_ settings: NOEcologySettingsV1.Settings?) {
        guard snapshot.canManageEcology, authorizationTask == nil, feedingRun == nil, lifeID == nil, dashboardTask == nil,
              let connection = link, let generation = linkID else { return }
        let token = UUID()
        authorizationID = token
        snapshot.authorizationBusy = true
        snapshot.ecologyError = nil
        publish()
        authorizationTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.authorizationID == token {
                    self.authorizationTask = nil
                    self.authorizationID = nil
                    self.snapshot.authorizationBusy = false
                    self.publish()
                }
            }
            do {
                let auth = try NOBindingV1.decodeAuthorization(await self.bindingRead(connection, NOBindingV1.status))
                guard self.authorizationCurrent(token, generation), auth.role == .owner else { throw NOBindingV1.Failure.unauthorized }
                if let settings {
                    try await connection.write(settings.encode(), service: .init(rawValue: NOEcologySettingsV1.service), characteristic: .init(rawValue: NOEcologySettingsV1.control), withResponse: true, timeout: 10)
                }
                for attempt in 0..<12 {
                    guard self.authorizationCurrent(token, generation) else { return }
                    let value = try NOEcologySettingsV1.decode(await connection.read(service: .init(rawValue: NOEcologySettingsV1.service), characteristic: .init(rawValue: NOEcologySettingsV1.status), timeout: 10))
                    guard self.authorizationCurrent(token, generation) else { return }
                    self.snapshot.ecologyStatus = value
                    if let settings {
                        var expected = settings
                        expected.revision += 1
                        guard value.requested == expected else { throw NOEcologySettingsV1.Failure.unconfirmed }
                        if value.applied { return }
                    } else { return }
                    if attempt == 11 { throw NOEcologySettingsV1.Failure.unconfirmed }
                    try await Task.sleep(for: .milliseconds(500))
                }
            } catch {
                guard self.authorizationCurrent(token, generation) else { return }
                self.snapshot.ecologyError = "ecology.error"
            }
        }
    }

    private enum SoftwareAction { case refresh, check, install }
    func refreshSoftware() { manageSoftware(.refresh) }
    func checkSoftware() { manageSoftware(.check) }
    func installSoftware() { manageSoftware(.install) }

    private func manageSoftware(_ action: SoftwareAction) {
        guard snapshot.canManageSoftware, authorizationTask == nil, feedingRun == nil, lifeID == nil, dashboardTask == nil,
              let connection = link, let generation = linkID, let stable = snapshot.details?.stableID else { return }
        if case .check = action, snapshot.softwareExpectedBuild != nil { return }
        if case .install = action {
            guard snapshot.softwareExpectedBuild == nil, snapshot.softwareStatus?.phase == .available else { return }
        }
        let token = UUID()
        authorizationID = token
        snapshot.authorizationBusy = true
        snapshot.softwareBusy = true
        snapshot.softwareError = nil
        softwareDeviceID = stable
        publish()
        authorizationTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.authorizationID == token {
                    self.authorizationTask = nil
                    self.authorizationID = nil
                    self.snapshot.authorizationBusy = false
                    self.snapshot.softwareBusy = false
                    self.publish()
                }
            }
            do {
                let auth = try NOBindingV1.decodeAuthorization(await self.bindingRead(connection, NOBindingV1.status))
                guard self.authorizationCurrent(token, generation), auth.role == .owner else {
                    throw NOBindingV1.Failure.unauthorized
                }
                switch action {
                case .refresh: break
                case .check:
                    try await connection.write(NOSoftwareV1.check, service: .init(rawValue: NOSoftwareV1.service), characteristic: .init(rawValue: NOSoftwareV1.control), withResponse: true, timeout: 10)
                case .install:
                    let before = try NOSoftwareV1.decode(await connection.read(service: .init(rawValue: NOSoftwareV1.service), characteristic: .init(rawValue: NOSoftwareV1.status), timeout: 10))
                    guard self.authorizationCurrent(token, generation), before.phase == .available,
                          before.candidateBuild == self.snapshot.softwareStatus?.candidateBuild else { throw NOSoftwareV1.Failure.unconfirmed }
                    // Record the expected build before writing: link loss before the ACK is ambiguous.
                    self.snapshot.softwareExpectedBuild = before.candidateBuild
                    self.reconnectBudget = 8
                    self.publish()
                    try await connection.write(NOSoftwareV1.install, service: .init(rawValue: NOSoftwareV1.service), characteristic: .init(rawValue: NOSoftwareV1.control), withResponse: true, timeout: 10)
                }
                for attempt in 0..<100 {
                    guard self.authorizationCurrent(token, generation) else { return }
                    let value = try NOSoftwareV1.decode(await connection.read(service: .init(rawValue: NOSoftwareV1.service), characteristic: .init(rawValue: NOSoftwareV1.status), timeout: 10))
                    guard self.authorizationCurrent(token, generation) else { return }
                    self.snapshot.softwareStatus = value
                    if let expected = self.snapshot.softwareExpectedBuild, !value.phase.busy {
                        self.snapshot.softwareExpectedBuild = nil
                        self.reconnectBudget = 3
                        if !value.confirms(build: expected) {
                            self.snapshot.softwareError = "software.unconfirmed"
                        }
                    }
                    self.publish()
                    if !value.phase.busy { return }
                    if attempt == 99 { throw NOSoftwareV1.Failure.timeout }
                    try await Task.sleep(for: .seconds(2))
                }
            } catch {
                guard self.authorizationCurrent(token, generation) else { return }
                // Keep expected build on an ambiguous transport failure; Refresh will confirm actual state.
                self.snapshot.softwareError = self.snapshot.softwareExpectedBuild == nil ? "software.error" : "software.unconfirmed"
                self.publish()
            }
        }
    }

    private enum AuthorizationAction { case refresh, open, remove(UInt8) }

    func refreshAuthorization() { manageAuthorization(.refresh) }
    func openBindingWindow() { manageAuthorization(.open) }
    func removeAuthorization(slot: UInt8) { manageAuthorization(.remove(slot)) }

    private func manageAuthorization(_ action: AuthorizationAction) {
        guard snapshot.active, snapshot.phase == .ready, snapshot.softwareExpectedBuild == nil, feedingRun == nil, lifeID == nil, dashboardTask == nil,
              authorizationTask == nil, let connection = link, let generation = linkID,
              let auth = snapshot.details?.authorization else { return }
        switch action {
        case .refresh: break
        case .open: guard auth.role == .owner else { return }
        case .remove(let slot):
            guard (auth.role == .member && slot == auth.slot) ||
                (auth.role == .owner && snapshot.members.contains(where: { $0.number == slot && $0.role == .member })) else { return }
            // A self-revoke may disconnect before didWriteValueFor arrives. Never auto-rebind.
            if slot == auth.slot { setAutoReconnect(false) }
        }
        let token = UUID()
        authorizationID = token
        snapshot.authorizationBusy = true
        snapshot.authorizationError = nil
        publish()
        authorizationTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.authorizationID == token {
                    self.authorizationTask = nil
                    self.authorizationID = nil
                    self.snapshot.authorizationBusy = false
                    self.publish()
                }
            }
            do {
                // Re-read live role before any privileged write. Server remains authoritative.
                let before = try NOBindingV1.decodeAuthorization(await self.bindingRead(connection, NOBindingV1.status))
                guard self.authorizationCurrent(token, generation), before.role == auth.role, before.slot == auth.slot else {
                    throw NOBindingV1.Failure.unauthorized
                }
                switch action {
                case .refresh: break
                case .open:
                    guard before.role == .owner else { throw NOBindingV1.Failure.denied }
                    try await self.bindingWrite(connection, NOBindingV1.open)
                case .remove(let slot):
                    if before.role == .owner {
                        let slots = try NOBindingV1.decodeMembers(await self.bindingRead(connection, NOBindingV1.members))
                        guard self.authorizationCurrent(token, generation),
                              slots.contains(where: { $0.number == slot && $0.role == .member }) else { throw NOBindingV1.Failure.denied }
                    } else if before.role != .member || slot != before.slot { throw NOBindingV1.Failure.denied }
                    try await self.bindingWrite(connection, try NOBindingV1.remove(slot: slot))
                    if slot == before.slot {
                        // GATT success means the registry removal was accepted; bond cleanup is asynchronous.
                        guard self.authorizationCurrent(token, generation) else { return }
                        self.recordMutation += 1
                        self.snapshot.remembered = nil
                        do { try await self.storage.removeValue(for: self.recordKey) }
                        catch { self.snapshot.storageWarning = true }
                        if self.authorizationCurrent(token, generation) { self.disconnectLink() }
                        return
                    }
                }
                guard self.authorizationCurrent(token, generation) else { return }
                let info = try NOBindingV1.decodeInfo(await self.bindingRead(connection, NOBindingV1.info))
                let current = try NOBindingV1.decodeAuthorization(await self.bindingRead(connection, NOBindingV1.status))
                guard self.authorizationCurrent(token, generation), info.deviceID == self.snapshot.details?.stableID,
                      current.role == before.role, current.slot == before.slot else { throw NOBindingV1.Failure.unauthorized }
                let members = current.role == .owner ? try NOBindingV1.decodeMembers(await self.bindingRead(connection, NOBindingV1.members)) : []
                guard self.authorizationCurrent(token, generation) else { return }
                self.snapshot.bindingInfo = info
                self.snapshot.details?.authorization = current
                self.snapshot.members = members
            } catch {
                guard self.authorizationCurrent(token, generation) else { return }
                self.snapshot.members = []
                self.snapshot.authorizationError = "binding.error.action"
                self.publish()
                if let failure = error as? NOBindingV1.Failure, failure == .unauthorized {
                    self.setAutoReconnect(false)
                    self.disconnectLink()
                }
            }
        }
    }

    private func authorizationCurrent(_ token: UUID, _ generation: UUID) -> Bool {
        !Task.isCancelled && snapshot.active && snapshot.phase == .ready &&
            authorizationID == token && linkID == generation
    }

    private static func errorKey(for error: Error) -> String {
        if Self.isSecurityError(error) { return "binding.error.unauthorized" }
        if let error = error as? NOBindingV1.Failure {
            switch error {
            case .identityMismatch, .legacyChanged: return "binding.error.identity"
            case .windowClosed: return "binding.error.closed"
            case .unauthorized, .denied: return "binding.error.unauthorized"
            case .invalidFrame: return "ble.error.contract"
            }
        }
        if error is NOProtocolV1.DecodeError { return "ble.error.protocol" }
        if let failure = error as? NODeviceContract.Failure {
            switch failure {
            case .disconnected: return "ble.error.disconnected"
            default: return "ble.error.contract"
            }
        }
        let ns = error as NSError
        if ns.domain == CBATTErrorDomain,
           [CBATTError.Code.insufficientAuthentication.rawValue, CBATTError.Code.insufficientAuthorization.rawValue,
            CBATTError.Code.insufficientEncryption.rawValue, CBATTError.Code.insufficientEncryptionKeySize.rawValue].contains(ns.code) {
            return "ble.error.trust"
        }
        if let error = error as? PTBluetoothError {
            switch error {
            case .poweredOff: return "ble.error.poweredOff"
            case .unavailable: return "ble.error.unavailable"
            case .timeout: return "ble.error.timeout"
            case .peripheralNotFound: return "ble.error.notFound"
            case .characteristicUnavailable: return "ble.error.contract"
            case .cancelled: return "ble.error.cancelled"
            case .operationFailed: return "ble.error.connection"
            }
        }
        return "ble.error.connection"
    }
}
