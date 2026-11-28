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
    private var dashboardTask: Task<Void, Never>?
    private var dashboardID: UUID?
    private var observers: [UUID: AsyncStream<NODeviceSnapshot>.Continuation] = [:]
    private var recordMutation = 0
    private(set) var snapshot = NODeviceSnapshot()

    init() {
        let storage = storage, key = recordKey
        Task { [weak self] in
            do {
                guard let bytes = try await storage.data(for: key) else { return }
                let record = try JSONDecoder().decode(NORememberedDevice.self, from: bytes)
                guard let self, self.recordMutation == 0 else { return }
                self.snapshot.remembered = record
                self.publish()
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
        dashboardTask?.cancel()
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
            snapshot.details = nil
            transactionLane?.invalidate()
            transactionLane = nil
            dashboardID = nil
            dashboardTask?.cancel()
            dashboardTask = nil
            snapshot.dashboard = .init()
        }
        publish()
    }

    func activate() {
        snapshot.active = true
        publish()
        // No radio access, permission prompt or reconnect on cold launch/foreground.
    }

    func suspend() {
        snapshot.active = false
        radioID = nil
        radioTask?.cancel()
        radioTask = nil
        snapshot.radio = nil
        snapshot.devices = []
        snapshot.scanCompleted = false
        disconnect()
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
                    self.disconnect()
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
        beginConnect(.init(identifier: uuid, name: name))
    }

    func reconnect() {
        guard let record = snapshot.remembered else { return }
        beginConnect(record)
    }

    private func beginConnect(_ device: NORememberedDevice) {
        guard snapshot.active, operation == nil, link == nil, snapshot.canStart else { return }
        observeRadio()
        let id = UUID()
        operationID = id
        phase(.connecting)
        operation = Task { [weak self] in
            guard let self else { return }
            await self.runConnect(id, device: device)
        }
    }

    private func runConnect(_ id: UUID, device: NORememberedDevice) async {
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
            // This encrypted read lets iOS prompt for pairing if the peripheral requires it.
            // Only the Pi/OS decides trust; the app cannot pair or whitelist programmatically.
            let bytes = try await connection.read(
                service: .init(rawValue: NOProtocolV1.feedingService),
                characteristic: .init(rawValue: NOProtocolV1.deviceInfo), timeout: 30)
            try check(id)
            let capabilities = try NOProtocolV1.decodeInfo(bytes)
            let responseLength = try await connection.maximumWriteValueLength(withResponse: true)
            let streamLength = try await connection.maximumWriteValueLength(withResponse: false)
            try check(id)
            try NODeviceContract.validate(capabilities: capabilities, characteristics: characteristics,
                                          responseLength: responseLength, streamLength: streamLength)
            // Verify subscribe barrier on the mandatory status characteristic. No command is written.
            // Release it before marking ready so Phase 03 owns future transaction subscriptions.
            let subscription = try await connection.subscribe(service: .init(rawValue: NOProtocolV1.feedingService),
                characteristic: .init(rawValue: NOProtocolV1.feedingStatus), timeout: 10)
            await subscription.cancel()
            try check(id)
            guard await connection.currentInfo().state == .ready else { throw NODeviceContract.Failure.disconnected }
            try check(id)
            recordMutation += 1
            do {
                try await storage.set(JSONEncoder().encode(device), for: recordKey)
                snapshot.remembered = device
                snapshot.storageWarning = false
            } catch {
                snapshot.storageWarning = true
                log(error)
            }
            try check(id)
            guard await connection.currentInfo().state == .ready else { throw NODeviceContract.Failure.disconnected }
            try check(id)
            link = connection
            linkID = id
            snapshot.details = .init(identifier: device.identifier, name: device.name, capabilities: capabilities,
                                     responseLength: responseLength, streamLength: streamLength, characteristicCount: characteristics.count)
            operation = nil
            operationID = nil
            candidate = nil
            if capabilities.contains(.device) {
                transactionLane = NOTransactionLane(connection: connection, writeLength: responseLength)
            }
            phase(.ready)
            watchLink(connection, id: id)
            refreshDashboard()
        } catch {
            if let candidate { await candidate.disconnect() }
            guard owns(id) else { return }
            let cancelled = Task.isCancelled || !snapshot.active || snapshot.phase == .stopping
            if !cancelled { log(error) }
            finishOperation(id, error: cancelled ? nil : Self.errorKey(for: error))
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
        }
    }

    /// One shared read-only lane. Future features must extend this owner, not open a second central.
    func refreshDashboard() {
        guard snapshot.active, snapshot.phase == .ready, dashboardTask == nil,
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
        if snapshot.phase == .scanning || snapshot.phase == .connecting || snapshot.phase == .verifying {
            disconnect()
        }
    }

    func disconnect() {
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
        }
    }

    func forget() {
        guard operation == nil, link == nil, !snapshot.phase.busy else { return }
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

    private static func errorKey(for error: Error) -> String {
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
