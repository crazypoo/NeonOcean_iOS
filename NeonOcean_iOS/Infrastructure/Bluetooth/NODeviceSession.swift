import CryptoKit
import Foundation
import CoreBluetooth
import PToolsBluetooth
import PToolsLogging
import PToolsStorage
import UserNotifications

/// Scene-owned, single real BLE central and generation-owned read-only transaction lane.
/// Retain verified connections during suspension; foreground-only recovery and no command replay.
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
    private var proximityTask: Task<Void, Never>?
    private var lanHealthTask: Task<Void, Never>?
    private var lanEventsTask: Task<Void, Never>?
    private var lanEventsID: UUID?
    private var lanEventSocket: URLSessionWebSocketTask?
    private var backgrounded = false
    private var resumePreviousDevice: UUID?
    private var resumeCheckTask: Task<Void,Never>?
    private var resumeCheckID: UUID?
    private var bonjour: NOBonjourDiscovery?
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
    private var softwareMonitor: Task<Void,Never>?
    private var softwareMonitorID: UUID?
    private var softwareRecoveryEnabled = true
    private var softwareReconnectAttempts = 0
    private var lastResourceProgressAt: ContinuousClock.Instant?
    private let autoKey = "neonocean.ble.autoReconnect.v1"
    private var observers: [UUID: AsyncStream<NODeviceSnapshot>.Continuation] = [:]
    private var recordMutation = 0
    private(set) var snapshot = NODeviceSnapshot()
    struct SharedEnrollmentMember: Codable, Equatable, Sendable {
        let device:NORememberedDevice
        let info:NOSharedEnrollmentV1.Info
    }
    private(set) var sharedEnrollmentMembers:[SharedEnrollmentMember]=[]
    private(set) var sharedEnrollmentApplied:Set<String>=[]
    private(set) var sharedEnrollmentRunning=false
    private(set) var sharedEnrollmentMessage:String?
    private(set) var sharedEnrollmentKnown:[NORememberedDevice]=[]
    private(set) var sharedEnrollmentCoordination:[String:NOSharedEnrollmentV1.Coordination]=[:]
    private struct EnrollmentDraft: Codable { let known:[NORememberedDevice];let members:[SharedEnrollmentMember] }

    init() {
        snapshot.autoReconnect = UserDefaults.standard.bool(forKey: autoKey)
        restoreSharedEnrollmentDraft()
        do {
            if let pending = try NOSoftwareIntentStore.load() {
                snapshot.softwarePending = pending
                snapshot.softwareMessage = "software.pending"
            }
        } catch {
            snapshot.softwareIntentFault = true
            snapshot.softwareMessage = "ota.storage"
        }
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
        proximityTask?.cancel()
        lanHealthTask?.cancel()
        lanEventsTask?.cancel()
        lanEventSocket?.cancel(with:.goingAway,reason:nil)
        resumeCheckTask?.cancel()
        feedingTask?.cancel()
        dashboardTask?.cancel()
        authorizationTask?.cancel()
        reconnectTask?.cancel()
        softwareMonitor?.cancel()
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
            snapshot.resourceProgress = nil
            lastResourceProgressAt = nil
            snapshot.softwareStatus = nil
            softwareMonitorID = nil
            softwareMonitor?.cancel()
            softwareMonitor = nil
            proximityTask?.cancel(); proximityTask = nil
            lanHealthTask?.cancel(); lanHealthTask = nil
            stopLANEvents()
            bonjour?.stop(); bonjour = nil
            snapshot.bonjourDiscovered = false
            snapshot.liveEvents = false
            snapshot.lanOnly = false
            snapshot.proximity = .init()
            snapshot.lanReadActive = false
            snapshot.connectionGeneration = nil
            snapshot.details = nil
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
            snapshot.members = []
            snapshot.family = []
            if phase != .pairing && phase != .verifying { snapshot.bindingInfo = nil }
            snapshot.authorizationError = nil
        }
        publish()
    }

    func activate() {
        guard resumeCheckTask == nil else { return }
        let wasInactive = !snapshot.active
        let returning = backgrounded
        backgrounded = false
        if wasInactive { reconnectBudget = 3 }
        if returning,snapshot.phase == .ready,let generation=linkID {
            // Keep commands disabled until the retained transport is checked.
            let token=UUID()
            resumeCheckID=token
            resumeCheckTask=Task { [weak self] in
                guard let self else { return }
                if self.snapshot.lanOnly {
                    if self.transactionLane?.canDetach != true { self.endDetachedSession() }
                } else if let connection=self.link {
                    let info=await connection.currentInfo()
                    guard self.resumeCheckID==token,!Task.isCancelled else { return }
                    if self.linkID==generation,info.state != .ready,!self.snapshot.lanOnly {
                        if !self.tryDetachBLE() { self.disconnectLink() }
                    }
                } else { self.disconnectLink() }
                guard self.resumeCheckID==token,!Task.isCancelled else { return }
                if self.linkID==generation,self.snapshot.phase == .ready,
                   self.lifeID == nil,self.feedingRun == nil,self.dashboardTask == nil,self.authorizationTask == nil,
                   self.snapshot.softwarePending == nil,!self.snapshot.softwareIntentFault,
                   let lane=self.transactionLane,lane.supportsLAN {
                    await lane.probeLAN(force:true)
                }
                guard self.resumeCheckID==token,!Task.isCancelled else { return }
                self.resumeCheckID=nil; self.resumeCheckTask=nil
                self.finishForegroundActivation(refresh:true)
            }
            return
        }
        finishForegroundActivation(refresh:returning)
    }

    private func finishForegroundActivation(refresh:Bool) {
        snapshot.active=true
        if snapshot.phase == .ready {
            resumePreviousDevice=nil
            if snapshot.lanReadActive { startProximityMonitor(); startLANEvents() }
            startLANHealthMonitor()
            if refresh,let bonjour { bonjour.start() }
            startSoftwareMonitor()
            if refresh,snapshot.softwarePending == nil,!snapshot.softwareIntentFault { refreshDashboard() }
        }
        publish()
        scheduleReconnect()
    }

    /// Screen lock/app switching is not an explicit disconnect. Existing BLE
    /// authorization, generation and LAN ticket survive while iOS permits it.
    func pauseForBackground() {
        if snapshot.phase == .ready,snapshot.details?.stableID != nil,
           snapshot.remembered?.stableID == snapshot.details?.stableID {
            resumePreviousDevice=snapshot.details?.stableID
        }
        backgrounded=true
        snapshot.active=false
        resumeCheckID=nil; resumeCheckTask?.cancel(); resumeCheckTask=nil
        cancelReconnect()
        stopFeeding()
        proximityTask?.cancel(); proximityTask=nil
        lanHealthTask?.cancel(); lanHealthTask=nil
        stopLANEvents()
        softwareMonitorID=nil; softwareMonitor?.cancel(); softwareMonitor=nil
        dashboardTask?.cancel()
        authorizationTask?.cancel()
        snapshot.proximity = .init()
        // Keep BLE state observation and the verified lane; do not start
        // discovery, pairing or new business requests in the background.
        bonjour?.stop()
        transactionLane?.updateBonjour(host:nil,port:nil)
        snapshot.bonjourDiscovered=false
        if snapshot.phase != .ready,snapshot.phase != .stopping,operation != nil { disconnectLink() }
        publish()
    }

    func suspend() {
        backgrounded=false
        resumePreviousDevice=nil
        resumeCheckID=nil; resumeCheckTask?.cancel(); resumeCheckTask=nil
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
                if state != .poweredOn && self.snapshot.phase == .ready && !self.snapshot.lanOnly {
                    if !self.tryDetachBLE() { self.disconnectLink() }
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
        guard snapshot.softwarePending == nil || snapshot.remembered?.identifier.uuidString == identifier else { return }
        guard let item = snapshot.devices.first(where: { $0.identifier == identifier }),
              let uuid = UUID(uuidString: item.identifier) else { return }
        let name = item.name.flatMap { $0.isEmpty ? nil : $0 } ?? "NeonOcean"
        let expected = snapshot.remembered?.identifier == uuid ? snapshot.remembered?.stableID : nil
        cancelReconnect()
        resumePreviousDevice=nil
        reconnectBudget = 3
        beginConnect(.init(identifier: uuid, name: name, stableID: expected), allowClaim: snapshot.softwarePending == nil && !snapshot.softwareIntentFault, automatic: false)
    }

    func reconnect() {
        guard let record = snapshot.remembered, snapshot.softwarePending == nil || snapshot.softwarePending?.deviceID == record.stableID else { return }
        cancelReconnect()
        reconnectBudget = 3
        if snapshot.lanOnly {
            guard lifeID == nil,dashboardTask == nil,authorizationTask == nil else { return }
            link = nil; linkID = nil
            phase(.idle)
        }
        beginConnect(record, allowClaim: false, automatic: false)
    }

    private func beginConnect(_ device: NORememberedDevice, allowClaim: Bool, automatic: Bool) {
        guard snapshot.active, operation == nil, link == nil, snapshot.canStart else { return }
        if let pending = snapshot.softwarePending {
            guard !allowClaim, NORecoveryPolicy.sameDevice(expected:pending.deviceID,actual:device.stableID) else { return }
        }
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
            link = connection
            linkID = id
            snapshot.connectionGeneration = id
            snapshot.details = .init(identifier: device.identifier, name: device.name, capabilities: capabilities,
                                     responseLength: responseLength, streamLength: streamLength, characteristicCount: characteristics.count,
                                     stableID: stableID, authorization: authorization, transport: transport,
                                     combatSupported: capabilities.contains(.ecology) && characteristics.contains { $0.service == NOCombatV1.service.uppercased() && $0.characteristic == NOCombatV1.characteristic.uppercased() && $0.properties & 0x0A == 0x0A },
                                     modeSupported: capabilities.contains(.ecology) && characteristics.contains { $0.service == NOLifeModeV1.service.uppercased() && $0.characteristic == NOLifeModeV1.characteristic.uppercased() && $0.properties & 0x0A == 0x0A },
                                     balanceSupported: capabilities.contains(.ecology) && characteristics.contains { $0.service == NOBalancePolicyV1.service.uppercased() && $0.characteristic == NOBalancePolicyV1.characteristic.uppercased() && $0.properties & 0x0A == 0x0A },
                                     lifetimeSupported: capabilities.contains(.ecology) && characteristics.contains { $0.service == NOLifetimeV1.service.uppercased() && $0.characteristic == NOLifetimeV1.characteristic.uppercased() && $0.properties & 0x0A == 0x0A },
                                     familySupported: binding && characteristics.contains { $0.service == NOBindingV1.service.uppercased() && $0.characteristic == NOBindingV1.family.uppercased() && $0.properties & 0x02 != 0 })
            if snapshot.details?.familySupported == true {
                snapshot.family = try NOBindingV1.decodeFamily(await bindingRead(connection,NOBindingV1.family))
                try check(id)
            }
            if authorization?.role == .owner,verifiedDevice.stableID != nil {
                rememberEnrollmentDevice(verifiedDevice)
            }
            operation = nil
            operationID = nil
            candidate = nil
            if capabilities.contains(.device) || capabilities.contains(.scene) {
                let lanSupported = binding && characteristics.contains {
                    $0.service == NOLANTicket.service.uppercased() && $0.characteristic == NOLANTicket.characteristic.uppercased() && $0.properties & 0x02 != 0
                }
                let lanWriteSupported = lanSupported && authorization?.role == .owner && characteristics.contains {
                    $0.service == NOLANTicket.service.uppercased() && $0.characteristic == NOLANTicket.writeCharacteristic.uppercased() && $0.properties & 0x02 != 0
                }
                let lanResourceSupported = lanSupported && authorization?.role == .owner && characteristics.contains {
                    $0.service == NOLANTicket.service.uppercased() && $0.characteristic == NOLANTicket.resourceCharacteristic.uppercased() && $0.properties & 0x02 != 0
                }
                let lanSettingsSupported = lanSupported && authorization?.role == .owner && characteristics.contains {
                    $0.service == NOLANTicket.service.uppercased() && $0.characteristic == NOLANTicket.settingsCharacteristic.uppercased() && $0.properties & 0x02 != 0
                }
                let independentSupported = lanSupported && characteristics.contains {
                    $0.service == NOLANTicket.service.uppercased() && $0.characteristic == NOLANTicket.sessionCharacteristic.uppercased() && $0.properties & 0x02 != 0
                }
                let eventsSupported = independentSupported && characteristics.contains {
                    $0.service == NOLANTicket.service.uppercased() && $0.characteristic == NOLANTicket.eventsCharacteristic.uppercased() && $0.properties & 0x02 != 0
                }
                transactionLane = NOTransactionLane(connection: connection, writeLength: responseLength, transport: transport, lanSupported:lanSupported,lanWriteSupported:lanWriteSupported,lanResourceSupported:lanResourceSupported,lanSettingsSupported:lanSettingsSupported,independentSupported:independentSupported,eventsSupported:eventsSupported) { [weak self] active in
                    guard let self,self.linkID == id else { return }
                    let changed = self.snapshot.lanReadActive != active
                    if changed {
                        self.snapshot.lanReadActive = active
                        if active { self.snapshot.proximity = .init() }
                        self.publish()
                    }
                    if active {
                        self.startProximityMonitor()
                        self.startLANEvents()
                    } else if self.snapshot.lanOnly {
                        // Defer cleanup until this reservation unwinds; generation fencing
                        // prevents the result from crossing into another aquarium.
                        self.endDetachedSession()
                    }
                }
            }
            snapshot.reconnectAttempt = 0
            resumePreviousDevice=nil
            reconnectBudget=3
            phase(.ready)
            watchLink(connection, id: id)
            startLANHealthMonitor()
            if let stableID,transactionLane?.supportsLAN == true {
                let discovery = NOBonjourDiscovery(deviceID:stableID) { [weak self] host,port in
                    guard let self,self.linkID == id else { return }
                    self.transactionLane?.updateBonjour(host:host,port:port)
                    self.snapshot.bonjourDiscovered = host != nil; self.publish()
                }
                bonjour = discovery; discovery.start()
            }
            if snapshot.softwarePending != nil { startSoftwareMonitor() } else if !snapshot.softwareIntentFault { refreshDashboard() }
        } catch {
            if let candidate { await candidate.disconnect() }
            guard owns(id) else { return }
            if linkID==id { link=nil; linkID=nil }
            let cancelled = Task.isCancelled || !snapshot.active || snapshot.phase == .stopping
            if !cancelled { log(error) }
            let key = Self.errorKey(for: error)
            finishOperation(id, error: cancelled ? nil : key)
            if automatic && !cancelled && Self.retryable(error) { scheduleReconnect() }
            else if automatic && !cancelled { reconnectBudget = 0; resumePreviousDevice=nil; softwareRecoveryEnabled = false }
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
            self.linkTask = nil
            if self.snapshot.lanOnly || self.tryDetachBLE() { return }
            self.link = nil
            self.linkID = nil
            self.phase(.failed, error: "ble.error.disconnected")
            self.scheduleReconnect()
        }
    }

    // Retain the existing generation and lane only when a previously verified
    // independent ticket is alive. The old connection handle is not used for writes.
    private func tryDetachBLE() -> Bool {
        guard (snapshot.active || backgrounded || resumeCheckID != nil),snapshot.lanReadActive,!snapshot.lanOnly,
              snapshot.softwarePending == nil,!snapshot.softwareIntentFault,
              transactionLane?.detachBLE() == true else { return false }
        snapshot.lanOnly = true
        proximityTask?.cancel(); proximityTask = nil
        snapshot.proximity = .init()
        if snapshot.feedingReserved {
            feedingID = nil; feedingTask?.cancel(); feedingTask = nil; feedingRun = nil
            snapshot.feedingReserved = false
            snapshot.feeding.phase = .uncertain
            snapshot.feeding.errorKey = "feeding.error.uncertain"
        }
        authorizationID = nil; authorizationTask?.cancel(); authorizationTask = nil
        snapshot.authorizationBusy = false
        publish()
        return true
    }

    private func endDetachedSession() {
        guard snapshot.lanOnly else { return }
        link = nil; linkID = nil
        linkTask?.cancel(); linkTask = nil
        phase(.failed,error:"ble.error.disconnected")
        scheduleReconnect()
    }

    /// Discover media support without creating a separate device connection.
    func liveCapabilities(generation: UUID) async throws -> NOLiveCapabilitiesV1 {
        guard snapshot.active, snapshot.lanReadActive, linkID == generation,
              let lane = transactionLane else { throw NOTransactionV1.Failure.disconnected }
        let result = try await lane.liveCapabilities()
        try Task.checkCancellation()
        guard snapshot.active, snapshot.lanReadActive, linkID == generation,
              transactionLane === lane else { throw NOTransactionV1.Failure.disconnected }
        return result
    }

    func liveSignal(generation: UUID, payload: Data) async throws -> Data {
        guard snapshot.active, snapshot.lanReadActive, linkID == generation,
              let lane = transactionLane else { throw NOTransactionV1.Failure.disconnected }
        let result = try await lane.liveRequest(payload)
        try Task.checkCancellation()
        guard snapshot.active, snapshot.lanReadActive, linkID == generation,
              transactionLane === lane else { throw NOTransactionV1.Failure.disconnected }
        return result
    }

    private func stopLANEvents() {
        lanEventsID=nil
        lanEventsTask?.cancel(); lanEventsTask=nil
        lanEventSocket?.cancel(with:.goingAway,reason:nil); lanEventSocket=nil
        snapshot.liveEvents=false
    }

    private func startLANEvents() {
        guard snapshot.active,lanEventsTask == nil,let generation = linkID,let lane = transactionLane else { return }
        let token=UUID()
        lanEventsID=token
        lanEventsTask = Task { [weak self] in
            defer {
                if let self,self.linkID == generation,self.lanEventsID == token {
                    self.lanEventsID=nil; self.lanEventSocket=nil
                    self.lanEventsTask = nil
                    self.snapshot.liveEvents = false; self.publish()
                }
            }
            while !Task.isCancelled {
                guard let self,self.linkID == generation,self.lanEventsID == token,self.snapshot.active,self.snapshot.lanReadActive,
                      let socket = lane.eventSocket() else { return }
                self.lanEventSocket=socket
                do {
                    while !Task.isCancelled {
                        let message = try await socket.receive()
                        guard !Task.isCancelled,self.linkID == generation,self.lanEventsID == token,self.snapshot.active,self.snapshot.lanReadActive else { break }
                        let bytes: Data
                        switch message {
                        case .string(let value): bytes = Data(value.utf8)
                        case .data(let value): bytes = value
                        @unknown default: throw NOTransactionV1.Failure.invalidFrame
                        }
                        guard bytes.count <= NOTransactionV1.maxReply,
                              let object = try JSONSerialization.jsonObject(with:bytes) as? [String:Any],
                              object["revision"] as? UInt32 == 0,let data = object["data"],
                              JSONSerialization.isValidJSONObject(data) else { throw NOTransactionV1.Failure.invalidFrame }
                        let status = try NODeviceDecoder.decode(NODeviceStatus.self,from:JSONSerialization.data(withJSONObject:data))
                        try status.validate()
                        if !self.snapshot.dashboard.loading {
                            self.snapshot.dashboard.status = status
                            self.snapshot.dashboard.receivedAt = Date()
                        }
                        self.snapshot.liveEvents = true; self.publish()
                    }
                } catch {
                    if self.linkID == generation,self.lanEventsID == token { self.snapshot.liveEvents = false; self.publish() }
                }
                socket.cancel(with:.goingAway,reason:nil)
                if self.lanEventsID==token { self.lanEventSocket=nil }
                do { try await Task.sleep(for:.seconds(3)) } catch { return }
            }
        }
    }

    private func startLANHealthMonitor() {
        guard snapshot.active,lanHealthTask == nil,let generation = linkID,transactionLane?.supportsLAN == true else { return }
        lanHealthTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(12)) } catch { return }
                guard let self,self.linkID == generation,self.snapshot.active else { return }
                guard self.snapshot.softwarePending == nil,!self.snapshot.softwareIntentFault,
                      self.lifeID == nil,self.feedingRun == nil,self.dashboardTask == nil,self.authorizationTask == nil,
                      let lane = self.transactionLane else { continue }
                let token = UUID()
                self.lifeID = token
                self.snapshot.lifeBusy = true
                self.publish()
                await lane.probeLAN()
                if self.lifeID == token {
                    self.lifeID = nil
                    self.snapshot.lifeBusy = false
                    self.publish()
                }
            }
        }
    }

    private func startProximityMonitor() {
        guard snapshot.active,!snapshot.lanOnly,proximityTask == nil,let connection = link,let generation = linkID else { return }
        proximityTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self,self.linkID == generation,self.snapshot.active,!self.snapshot.lanOnly else { return }
                if self.snapshot.lanReadActive {
                    let rssi = try? await connection.readRSSI(timeout: 2)
                    guard !Task.isCancelled,self.linkID == generation else { return }
                    if self.snapshot.lanReadActive {
                        self.snapshot.proximity.ingest(rssi,now:ContinuousClock().now)
                        if !self.snapshot.proximity.isNear(now:ContinuousClock().now) { self.feedingRun?.stop() }
                        self.publish()
                    }
                }
                do { try await Task.sleep(for:.seconds(1)) } catch { return }
            }
        }
    }

    /// Exclusive feeding reservation across the existing business/authorization lanes.
    @discardableResult
    func startFeeding(food: NOFeedingV1.Food, telemetry: NOFeedingV1.Telemetry) -> Bool {
        guard snapshot.canFeed, feedingRun == nil, lifeID == nil, dashboardTask == nil, authorizationTask == nil,
              let connection = link, let generation = linkID, let details = snapshot.details,
              details.responseLength >= 14, details.streamLength >= 14 else { return false }
        let scoped=snapshot.dashboard.info?.capabilities.contains("world_feeding_v1")==true
        let world=snapshot.dashboard.status?.world
        guard !scoped || world != nil else { return false }
        let id = UUID()
        feedingID = id
        snapshot.feeding = .init(phase: .starting, food: food)
        snapshot.feedingReserved = true
        let run = NOFeedingRun(connection: connection, transport: details.transport, food:food,telemetry:telemetry,worldEpoch:scoped ? world?.epoch : nil) { [weak self] value in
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
    func feedingParticleExited(x: Int) -> Bool {
        guard snapshot.active,snapshot.feedingProximityAllowed else { feedingRun?.stop(); return false }
        return feedingRun?.particleExited(x: x) ?? false
    }
    func stopFeeding() { feedingRun?.stop() }

    /// Closed Device query surface for marine life and ecology. The generation fence prevents a
    /// result from a previous aquarium from entering the current screen.
    func queryLife(_ command: NODeviceCommand, generation: UUID) async throws -> Data {
        guard snapshot.active, snapshot.softwarePending == nil, !snapshot.softwareIntentFault, snapshot.phase == .ready, linkID == generation,
              let lane = transactionLane else { throw NOLifeFailure.disconnected }
        switch command {
        case .creatures,.companions, .individual, .lineage, .status, .events, .territories, .relations, .bootstrapStatus, .oceanCatalog, .oceanBiomes, .worldList, .foodWeb, .foodWebExtended, .foodWebCurrent, .worldDelta, .scaleRoster, .observeRoster, .sharedStatus, .backgroundSummary, .backgroundEvents, .observeHistory,
             .scienceStatus, .scienceSources, .scienceEvidence, .scienceCandidates, .scienceKnowledge, .sciencePackStatus,
             .scienceAutoStatus, .scienceAutoSources, .scienceAutoKnowledge, .scienceAutoCandidates, .scienceAutoSync,
             .meshStatus, .meshAnnounce, .meshContentList, .meshPeers, .meshContentReconcile,
             .intelligenceStatus, .intelligenceProfile, .intelligenceCompare, .intelligenceExplain,
             .productStatus, .productBackupManifest, .productLifePassport, .productDiagnostics, .productExperimentPreview,
             .notifyStatus: break
        default: throw NOLifeFailure.unsupported
        }
        if let info = snapshot.dashboard.info, !info.capabilities.contains(command.capability) {
            throw NOLifeFailure.unsupported
        }
        guard lifeID == nil, feedingRun == nil, dashboardTask == nil, authorizationTask == nil else { throw NOLifeFailure.busy }
        let token = UUID()
        lifeID = token; snapshot.lifeBusy = true; publish()
        defer {
            if lifeID == token { lifeID = nil; snapshot.lifeBusy = false; publish() }
        }
        let worldBefore=snapshot.dashboard.status?.world
        let roleBefore=snapshot.details?.authorization?.role
        let raw = try await lane.query(command)
        guard snapshot.active, snapshot.phase == .ready, linkID == generation, lifeID == token,
              snapshot.details?.authorization?.role==roleBefore else { throw NOLifeFailure.disconnected }
        switch command {
        case .status,.worldList,.bootstrapStatus,.oceanCatalog,.oceanBiomes,.foodWeb,.foodWebExtended,
             .scienceStatus,.scienceSources,.scienceEvidence,.scienceCandidates,.scienceKnowledge,.sciencePackStatus,
             .scienceAutoStatus,.scienceAutoSources,.scienceAutoKnowledge,.scienceAutoCandidates,.scienceAutoSync,
             .meshStatus,.meshAnnounce,.meshContentList,.meshPeers,.meshContentReconcile,
             .intelligenceStatus,.intelligenceProfile,.intelligenceCompare,.intelligenceExplain,
             .productStatus,.productBackupManifest,.productLifePassport,.productDiagnostics,.productExperimentPreview,
             .notifyStatus: break
        default:
            if let worldBefore,snapshot.dashboard.status?.world != worldBefore { throw NOLifeFailure.snapshotChanged }
        }
        return raw
    }

    // MARK: - Automatic science sidecar

    func scienceAutoStatus(generation: UUID) async throws -> NOPlanV3.ScienceAutoStatus {
        let raw = try await queryLife(.scienceAutoStatus, generation: generation)
        let value = try NODeviceDecoder.decode(NOPlanV3.ScienceAutoStatus.self, from: raw)
        guard value.validate() else { throw NOPlanV3.Failure.invalid }
        return value
    }

    func scienceAutoSources(generation: UUID) async throws -> NOPlanV3.ScienceAutoSources {
        let raw = try await queryLife(.scienceAutoSources, generation: generation)
        let value = try NODeviceDecoder.decode(NOPlanV3.ScienceAutoSources.self, from: raw)
        guard value.validate() else { throw NOPlanV3.Failure.invalid }
        return value
    }

    func scienceAutoKnowledge(speciesID: String?, kind: String?, limit: Int = 256, generation: UUID) async throws -> NOPlanV3.ScienceAutoKnowledge {
        let raw = try await queryLife(.scienceAutoKnowledge(speciesId: speciesID, kind: kind, limit: limit), generation: generation)
        let value = try NODeviceDecoder.decode(NOPlanV3.ScienceAutoKnowledge.self, from: raw)
        guard value.validate() else { throw NOPlanV3.Failure.invalid }
        return value
    }

    func scienceAutoCandidates(speciesID: String?, state: String?, limit: Int = 256, generation: UUID) async throws -> NOPlanV3.ScienceAutoCandidates {
        let raw = try await queryLife(.scienceAutoCandidates(speciesId: speciesID, state: state, limit: limit), generation: generation)
        let value = try NODeviceDecoder.decode(NOPlanV3.ScienceAutoCandidates.self, from: raw)
        guard value.validate() else { throw NOPlanV3.Failure.invalid }
        return value
    }

    func scienceAutoSync(generation: UUID) async throws -> NOPlanV3.ScienceAutoSync {
        let raw = try await queryLife(.scienceAutoSync, generation: generation)
        let value = try NODeviceDecoder.decode(NOPlanV3.ScienceAutoSync.self, from: raw)
        guard value.validate() else { throw NOPlanV3.Failure.invalid }
        return value
    }

    func scienceAutoPause(generation: UUID) async throws -> NOPlanV3.ScienceAutoStatus {
        let result = try await queryScene(.scienceAutoPause, generation: generation)
        let value = try NODeviceDecoder.decode(NOPlanV3.ScienceAutoStatus.self, from: result.bytes)
        guard value.validate() else { throw NOPlanV3.Failure.invalid }
        return value
    }

    func scienceAutoResume(generation: UUID) async throws -> NOPlanV3.ScienceAutoStatus {
        let result = try await queryScene(.scienceAutoResume, generation: generation)
        let value = try NODeviceDecoder.decode(NOPlanV3.ScienceAutoStatus.self, from: result.bytes)
        guard value.validate() else { throw NOPlanV3.Failure.invalid }
        return value
    }

    func scienceAutoRun(speciesIDs: [String]? = nil, maxSources: Int = 1, generation: UUID) async throws -> NOPlanV3.ScienceAutoRunResult {
        let result = try await queryScene(.scienceAutoRun(speciesIds: speciesIDs, maxSources: maxSources), generation: generation)
        let value = try NODeviceDecoder.decode(NOPlanV3.ScienceAutoRunResult.self, from: result.bytes)
        guard value.validate() else { throw NOPlanV3.Failure.invalid }
        return value
    }

    func scienceAutoPauseSource(_ sourceID: String, generation: UUID) async throws -> NOPlanV3.ScienceAutoSources {
        let result = try await queryScene(.scienceAutoSourcePause(sourceId: sourceID), generation: generation)
        let value = try NODeviceDecoder.decode(NOPlanV3.ScienceAutoSources.self, from: result.bytes)
        guard value.validate() else { throw NOPlanV3.Failure.invalid }
        return value
    }

    func scienceAutoResumeSource(_ sourceID: String, generation: UUID) async throws -> NOPlanV3.ScienceAutoSources {
        let result = try await queryScene(.scienceAutoSourceResume(sourceId: sourceID), generation: generation)
        let value = try NODeviceDecoder.decode(NOPlanV3.ScienceAutoSources.self, from: result.bytes)
        guard value.validate() else { throw NOPlanV3.Failure.invalid }
        return value
    }

    func scienceAutoWithdrawRecord(_ recordID: String, reason: String, generation: UUID) async throws {
        let result = try await queryScene(.scienceAutoRecordWithdraw(recordId: recordID, reason: reason), generation: generation)
        let response = try NODeviceDecoder.decode(NOPlanV3.ScienceAutoWithdrawal.self, from: result.bytes)
        guard response.validate(recordID: recordID) else { throw NOPlanV3.Failure.invalid }
    }

    func queryBackgroundEvents(worldId:String,revision:Int,cursor:NOWorlds.EventCursor?,limit:Int=10,generation:UUID) async throws -> NOWorlds.EventFeed {
        guard snapshot.dashboard.info?.capabilities.contains("background_events_v1")==true else { throw NOLifeFailure.unsupported }
        let raw=try await queryLife(.backgroundEvents(worldId:worldId,revision:revision,cursor:cursor,limit:limit),generation:generation)
        let result=try NODeviceDecoder.decode(NOWorlds.EventFeed.self,from:raw)
        try result.validate(world:worldId,revision:revision,previous:cursor,limit:limit)
        return result
    }

    func queryBackgroundSummary(worldId:String,revision:Int,snapshotId:Int64?=nil,offset:Int=0,limit:Int=10,generation:UUID) async throws -> NOWorlds.BackgroundPage {
        guard snapshot.dashboard.info?.capabilities.contains("background_summary_v1")==true else { throw NOLifeFailure.unsupported }
        let raw=try await queryLife(.backgroundSummary(worldId:worldId,revision:revision,snapshotId:snapshotId,offset:offset,limit:limit),generation:generation)
        let result=try NODeviceDecoder.decode(NOWorlds.BackgroundPage.self,from:raw)
        try result.validate(world:worldId,revision:revision,stamp:snapshotId,offset:offset,limit:limit)
        return result
    }

    /// Pinned durable roster pages over the existing authenticated lane.
    func queryScaleRoster(offset:Int,limit:Int=20,stamp:NOScaleRosterPage.Stamp?,generation:UUID) async throws -> NOScaleRosterPage {
        guard snapshot.dashboard.info?.capabilities.contains("scale_roster_v1") == true else { throw NOLifeFailure.unsupported }
        let raw=try await queryLife(.scaleRoster(offset:offset,limit:limit,stamp:stamp),generation:generation)
        let page=try NODeviceDecoder.decode(NOScaleRosterPage.self,from:raw)
        try page.validate(offset:offset,limit:limit,expected:stamp)
        if let world=snapshot.dashboard.status?.world {
            guard page.worldId==world.id,page.worldEpoch==world.epoch else { throw NOLifeFailure.snapshotChanged }
        }
        return page
    }

    /// Same cursor over BLE or the verified LAN route; session/world fences
    /// prevent old aquarium deltas from modifying the current projection.
    func queryWorldDelta(generation: UUID) async throws -> NOWorldDelta.Cache {
        guard snapshot.dashboard.info?.capabilities.contains("world_delta_v1") == true else { throw NOLifeFailure.unsupported }
        let currentWorld=snapshot.dashboard.status?.world
        var cache=snapshot.dashboard.worldDelta
        if cache.world != currentWorld { cache=NOWorldDelta.Cache() }
        let raw=try await queryLife(.worldDelta(cache.cursor), generation:generation)
        let value=try NODeviceDecoder.decode(NOWorldDelta.self,from:raw)
        guard linkID == generation,snapshot.dashboard.status?.world == currentWorld else { throw NOLifeFailure.snapshotChanged }
        try cache.apply(value,expectedWorld:currentWorld)
        snapshot.dashboard.worldDelta=cache
        publish()
        return cache
    }

    /// Scene shares the existing reservation with life, feeding and authorization.
    private var populationIntentKey:String? {
        guard let id=snapshot.details?.stableID else { return nil }
        return "neonocean.population.pending.v1."+id.uuidString.lowercased()
    }
    private func populationIntentURL() throws -> URL {
        guard let key=populationIntentKey else { throw NOSceneFailure.unsupported }
        let folder=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true).appendingPathComponent("PopulationIntents",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        return folder.appendingPathComponent(key+".json")
    }
    private var hasPopulationIntent:Bool {
        guard let key=populationIntentKey else { return false }
        // A storage access failure blocks new writes; never guess the intent is absent.
        guard let url=try? populationIntentURL() else { return true }
        return FileManager.default.fileExists(atPath:url.path) || UserDefaults.standard.object(forKey:key) != nil
    }
    var populationIntentFault:Bool { hasPopulationIntent && pendingPopulationRequest == nil }
    var pendingPopulationRequest:NOPopulationPending? {
        guard let key=populationIntentKey,let url=try? populationIntentURL() else { return nil }
        let bytes:Data?
        if FileManager.default.fileExists(atPath:url.path) {
            bytes=try? Data(contentsOf:url)
        } else {
            bytes=UserDefaults.standard.data(forKey:key)
        }
        guard let bytes,bytes.count<=4096,
              let value=try? JSONDecoder().decode(NOPopulationPending.self,from:bytes),
              value.valid,value.device==snapshot.details?.stableID,
              value.ownerSlot==snapshot.details?.authorization?.slot,
              snapshot.details?.authorization?.role == .owner else { return nil }
        return value
    }
    private func removePopulationIntent() throws {
        let url=try populationIntentURL()
        if FileManager.default.fileExists(atPath:url.path) { try FileManager.default.removeItem(at:url) }
        if let key=populationIntentKey { UserDefaults.standard.removeObject(forKey:key) }
    }
    func dismissPopulationIntent() {
        guard snapshot.details?.authorization?.role == .owner else { return }
        try? removePopulationIntent()
        publish()
    }
    private func reservePopulationIntent(_ command:NOPopulationCommand) throws -> NOPopulationPending? {
        guard command.isMutation else { return nil }
        guard let world=command.world else {
            if snapshot.dashboard.info?.capabilities.contains("world_context_v1")==true { throw NOSceneFailure.conflict }
            return nil
        }
        guard let device=snapshot.details?.stableID,let auth=snapshot.details?.authorization,auth.role == .owner,
              let request=command.requestID,!hasPopulationIntent else { throw NOSceneFailure.uncertain }
        let value=NOPopulationPending(device:device,ownerSlot:auth.slot,request:request,world:world)
        guard value.valid else { throw NOSceneFailure.invalid }
        let data=try JSONEncoder().encode(value)
        let url=try populationIntentURL()
        // Atomic replacement is complete before the first transport write.
        try data.write(to:url,options:.atomic)
        guard try Data(contentsOf:url)==data else { throw NOSceneFailure.uncertain }
        return value
    }
    private func clearPopulationIntent(_ intent:NOPopulationPending) {
        guard pendingPopulationRequest==intent else { return }
        try? removePopulationIntent()
    }

    /// One write only. Bounded read-only receipt queries, no replay.
    func queueObservationCamera(mode:String,uuid:String?=nil,generation:UUID) async throws -> Bool {
        guard snapshot.details?.authorization?.role == .owner,
              snapshot.dashboard.info?.capabilities.contains("observe_camera_v1")==true,
              let world=snapshot.dashboard.status?.world,world.valid else { throw NOSceneFailure.unsupported }
        let reply=try await queryScene(.observeCamera(mode:mode,uuid:uuid,world:world),generation:generation)
        guard snapshot.dashboard.status?.world==world,snapshot.details?.authorization?.role == .owner else { throw NOSceneFailure.uncertain }
        let receipt=try NODeviceDecoder.decode(NOObserveCameraReceipt.self,from:reply.bytes)
        try receipt.validate(world:world)
        for _ in 0..<3 {
            try await Task.sleep(for:.milliseconds(700))
            guard snapshot.dashboard.status?.world==world,snapshot.connectionGeneration==generation,
                  snapshot.details?.authorization?.role == .owner else { throw NOSceneFailure.uncertain }
            let status=try await queryScene(.observeCameraStatus(request:receipt.request,world:world),generation:generation)
            let confirmation=try NODeviceDecoder.decode(NOObserveCameraStatus.self,from:status.bytes)
            try confirmation.validate(world:world,request:receipt.request)
            if confirmation.rendered { return true }
        }
        return false
    }

    private func enrollmentDraftURL() throws -> URL {
        let root=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        return root.appendingPathComponent("shared-enrollment-draft-v2.json")
    }

    private func restoreSharedEnrollmentDraft() {
        do {
            let url=try enrollmentDraftURL()
            guard FileManager.default.fileExists(atPath:url.path) else { return }
            let data=try Data(contentsOf:url)
            guard data.count<=262144 else { throw NOSceneFailure.invalid }
            let draft=try JSONDecoder().decode(EnrollmentDraft.self,from:data)
            guard draft.known.count<=32,draft.members.count<=5,
                  draft.known.allSatisfy({$0.stableID != nil}),
                  Set(draft.known.compactMap(\.stableID)).count==draft.known.count,
                  Set(draft.members.map{$0.info.owner}).count==draft.members.count,
                  Set(draft.members.compactMap{$0.device.stableID}).count==draft.members.count else { throw NOSceneFailure.invalid }
            for member in draft.members {
                try member.info.validate(world:member.info.world)
                guard member.info.peerPins != nil,NOSharedEnrollmentV1.fingerprint(member.info.certificate) != nil else { throw NOSceneFailure.invalid }
            }
            sharedEnrollmentKnown=draft.known;sharedEnrollmentMembers=draft.members
        } catch { sharedEnrollmentMessage="shared.enrollment.batch.storage" }
    }

    @discardableResult private func persistSharedEnrollmentDraft() -> Bool {
        do {
            let data=try JSONEncoder().encode(EnrollmentDraft(known:sharedEnrollmentKnown,members:sharedEnrollmentMembers))
            guard data.count<=262144 else { throw NOSceneFailure.invalid }
            try data.write(to:enrollmentDraftURL(),options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            sharedEnrollmentMessage="shared.enrollment.batch.storage"
            return false
        }
    }

    private func rememberEnrollmentDevice(_ device:NORememberedDevice) {
        guard device.stableID != nil else { return }
        sharedEnrollmentKnown.removeAll{$0.stableID==device.stableID || $0.identifier==device.identifier}
        sharedEnrollmentKnown.insert(device,at:0)
        sharedEnrollmentKnown=Array(sharedEnrollmentKnown.prefix(32))
        persistSharedEnrollmentDraft()
    }

    private func recordEnrollment(_ info:NOSharedEnrollmentV1.Info,device:NORememberedDevice) throws {
        guard let stable=device.stableID,info.peerPins != nil,NOSharedEnrollmentV1.fingerprint(info.certificate) != nil else { throw NOSceneFailure.invalid }
        guard !sharedEnrollmentMembers.contains(where:{$0.device.stableID==stable && $0.info.owner != info.owner || $0.info.owner==info.owner && $0.device.stableID != stable}),
              sharedEnrollmentMembers.count<5 || sharedEnrollmentMembers.contains(where:{$0.info.owner==info.owner}) else { throw NOSceneFailure.conflict }
        if let first=sharedEnrollmentMembers.first(where:{$0.info.owner != info.owner}),first.info.network != info.network { throw NOSceneFailure.conflict }
        sharedEnrollmentMembers.removeAll{$0.info.owner==info.owner}
        sharedEnrollmentMembers.append(.init(device:device,info:info))
        sharedEnrollmentApplied.removeAll();sharedEnrollmentCoordination.removeAll()
        sharedEnrollmentMessage=nil
        guard persistSharedEnrollmentDraft() else { publish();throw NOSceneFailure.uncertain }
        publish()
    }

    /// Draft is scene-owned and never silently executed after app relaunch.
    /// The user selects already-owned devices once, then the batch uses only
    /// those exact Bluetooth identifiers and stable device identities.
    func collectSharedEnrollmentMember() async throws {
        guard !sharedEnrollmentRunning,snapshot.canQueryScene,!snapshot.lanOnly,
              let details=snapshot.details,let stable=details.stableID,
              let generation=snapshot.connectionGeneration,
              snapshot.dashboard.info?.capabilities.contains(NOSharedEnrollmentV1.batchCapability)==true else { throw NOSceneFailure.unsupported }
        let info=try await sharedEnrollmentInfo(generation:generation)
        try recordEnrollment(info,device:.init(identifier:details.identifier,name:details.name,stableID:stable))
    }

    func clearSharedEnrollmentDraft() {
        guard !sharedEnrollmentRunning else { return }
        sharedEnrollmentMembers=[];sharedEnrollmentApplied=[];sharedEnrollmentCoordination=[:];sharedEnrollmentMessage=nil
        persistSharedEnrollmentDraft();publish()
    }

    private func waitEnrollment(_ predicate:@MainActor ()->Bool,seconds:Int) async throws {
        let deadline=ContinuousClock().now.advanced(by:.seconds(seconds))
        while !predicate() {
            try Task.checkCancellation()
            guard snapshot.active,snapshot.softwarePending==nil,!snapshot.softwareIntentFault,
                  ContinuousClock().now<deadline else { throw NOSceneFailure.uncertain }
            try await Task.sleep(for:.milliseconds(250))
        }
        try Task.checkCancellation()
        guard snapshot.active,snapshot.softwarePending==nil,!snapshot.softwareIntentFault else { throw NOSceneFailure.uncertain }
    }

    private func enrollmentConnect(_ device:NORememberedDevice) async throws -> UUID {
        try Task.checkCancellation()
        guard snapshot.active,snapshot.softwarePending==nil,!snapshot.softwareIntentFault,
              lifeID==nil,feedingRun==nil,authorizationTask==nil else { throw NOSceneFailure.busy }
        if snapshot.details?.stableID != device.stableID || snapshot.lanOnly || snapshot.phase != .ready {
            cancelReconnect();resumePreviousDevice=nil
            if snapshot.lanOnly {
                link=nil;linkID=nil;phase(.idle)
            } else if link != nil || operation != nil {
                disconnectLink()
            }
            try await waitEnrollment({self.snapshot.canStart && self.operation==nil && self.link==nil},seconds:15)
            beginConnect(device,allowClaim:false,automatic:false)
            try await waitEnrollment({self.snapshot.phase == .ready && self.snapshot.details?.stableID==device.stableID},seconds:60)
        }
        try await waitEnrollment({self.snapshot.canQueryScene && !self.snapshot.lanOnly &&
            self.snapshot.dashboard.status?.world?.valid==true &&
            self.snapshot.dashboard.info?.capabilities.contains(NOSharedEnrollmentV1.batchCapability)==true},seconds:30)
        guard snapshot.details?.stableID==device.stableID,
              snapshot.details?.authorization?.role == .owner,
              let generation=snapshot.connectionGeneration else { throw NOSceneFailure.conflict }
        return generation
    }

    @discardableResult
    func collectKnownSharedEnrollmentDevices() async -> Bool {
        guard !sharedEnrollmentRunning,snapshot.active,snapshot.softwarePending==nil,!snapshot.softwareIntentFault else { return false }
        let devices=sharedEnrollmentKnown
        guard (2...5).contains(devices.count) else { sharedEnrollmentMessage="shared.enrollment.batch.selection";publish();return false }
        sharedEnrollmentRunning=true;sharedEnrollmentMessage=nil
        cancelReconnect();resumePreviousDevice=nil;publish()
        defer { sharedEnrollmentRunning=false;publish() }
        do {
            var collected:[SharedEnrollmentMember]=[]
            for device in devices {
                try Task.checkCancellation()
                let generation=try await enrollmentConnect(device)
                let info=try await sharedEnrollmentInfo(generation:generation)
                guard info.peerPins != nil,NOSharedEnrollmentV1.fingerprint(info.certificate) != nil else { throw NOSceneFailure.invalid }
                collected.append(.init(device:device,info:info))
            }
            _ = try NOSharedEnrollmentV1.Group(devices:collected.map(\.info))
            try Task.checkCancellation()
            let previous=sharedEnrollmentMembers
            sharedEnrollmentMembers=collected
            guard persistSharedEnrollmentDraft() else { sharedEnrollmentMembers=previous;return false }
            sharedEnrollmentApplied=[];sharedEnrollmentCoordination=[:]
            sharedEnrollmentMessage="shared.enrollment.batch.collected"
            return true
        } catch { sharedEnrollmentMessage="shared.enrollment.batch.stopped";return false }
    }

    func setupKnownSharedEnrollmentDevices() async {
        guard await collectKnownSharedEnrollmentDevices(),!Task.isCancelled else { return }
        do {
            let group=try NOSharedEnrollmentV1.Group(devices:sharedEnrollmentMembers.map(\.info))
            guard try group.permitsInitialSetup() else {
                sharedEnrollmentMessage="shared.enrollment.batch.explicitRequired";publish();return
            }
            await runSharedEnrollmentBatch(initialOnly:true)
        } catch { sharedEnrollmentMessage="shared.enrollment.batch.stopped";publish() }
    }

    func refreshSharedEnrollmentCoordination() async {
        guard !sharedEnrollmentRunning,snapshot.active, !sharedEnrollmentMembers.isEmpty else { return }
        let members=sharedEnrollmentMembers
        sharedEnrollmentRunning=true;sharedEnrollmentCoordination=[:];sharedEnrollmentApplied=[];sharedEnrollmentMessage=nil
        cancelReconnect();resumePreviousDevice=nil;publish()
        defer { sharedEnrollmentRunning=false;publish() }
        do {
            let group=try NOSharedEnrollmentV1.Group(devices:members.map(\.info))
            for member in members {
                try Task.checkCancellation()
                let generation=try await enrollmentConnect(member.device)
                let local=try await sharedEnrollmentInfo(generation:generation)
                guard local.owner==member.info.owner,local.certificate==member.info.certificate else { throw NOSceneFailure.conflict }
                if !((try? group.needsApply(local:local)) ?? true) {
                    sharedEnrollmentApplied.insert(local.owner)
                    if let status=local.coordination { sharedEnrollmentCoordination[local.owner]=status }
                }
                publish()
            }
            sharedEnrollmentMessage="shared.enrollment.batch.sampled"
        } catch { sharedEnrollmentMessage="shared.enrollment.batch.stopped" }
    }

    /// The owner explicitly selects the entire old roster. Preflight is
    /// read-only; every old voter is required before sealing starts.
    func recoverSharedEnrollmentConflict() async {
        guard !sharedEnrollmentRunning,snapshot.active,snapshot.softwarePending==nil,!snapshot.softwareIntentFault else { return }
        let members=sharedEnrollmentMembers
        sharedEnrollmentRunning=true;sharedEnrollmentMessage=nil;sharedEnrollmentCoordination=[:]
        cancelReconnect();resumePreviousDevice=nil;publish()
        defer { sharedEnrollmentRunning=false;publish() }
        do {
            let group=try NOSharedEnrollmentV1.Group(devices:members.map(\.info))
            let roster=group.devices.map(\.owner)
            var infos:[String:NOSharedEnrollmentV1.Info]=[:]
            for member in members {
                try Task.checkCancellation()
                let generation=try await enrollmentConnect(member.device)
                guard snapshot.dashboard.info?.capabilities.contains(NOSharedEnrollmentV1.recoveryCapability)==true else { throw NOSceneFailure.unsupported }
                let info=try await sharedEnrollmentInfo(generation:generation)
                guard info.owner==member.info.owner,info.certificate==member.info.certificate,
                      info.enabled,info.peerPins == (try group.targetPins(for:info.owner)),
                      info.policyRevision != nil,info.recovery?.members==roster else { throw NOSceneFailure.conflict }
                infos[info.owner]=info
            }
            // If installation was interrupted, a retained certificate from
            // an installed peer may finish the exact same transition.
            var certificate=infos.values.compactMap{$0.recovery?.certificate}.first(where:{cert in
                cert.proposal.old==roster && infos.values.allSatisfy{info in
                    info.recovery?.parent==cert.proposal.parent || info.recovery?.certificate==cert
                } && infos.values.contains{$0.recovery?.parent==cert.proposal.parent}
            })
            if certificate==nil {
                let states=infos.values.compactMap(\.recovery)
                guard states.count==roster.count,let parent=states.first?.parent,
                      states.allSatisfy({$0.parent==parent}) else { throw NOSceneFailure.conflict }
                let choices=states.compactMap(\.choice)
                guard !choices.isEmpty,
                      !Set(choices).contains(where:{choice in choices.filter{$0==choice}.count>roster.count/2}) else { throw NOSceneFailure.conflict }
                for member in members {
                    try Task.checkCancellation()
                    let generation=try await enrollmentConnect(member.device)
                    let info=try await sharedEnrollmentInfo(generation:generation)
                    guard let before=infos[info.owner],let state=info.recovery,let revision=info.policyRevision,
                          info.policyRevision==before.policyRevision,state.parent==parent,
                          state.choice==before.recovery?.choice else { throw NOSceneFailure.conflict }
                    if !state.sealed {
                        let result=try await queryScene(.sharedEnrollmentSeal(owner:info.owner,revision:revision,parent:parent,choice:state.choice,world:info.world),generation:generation)
                        let receipt=try NODeviceDecoder.decode(NOSharedEnrollmentV1.RecoveryReply.self,from:result.bytes)
                        try receipt.validate(info)
                        guard receipt.recovery.sealed else { throw NOSceneFailure.uncertain }
                    }
                }
                // Hold drain is verified by each Pi; no timeout can release a
                // sealed parent. Re-read each signed vote before certification.
                var votes:[String:NOSharedEnrollmentV1.SealVote]=[:]
                var abandoned:[String:String?]=[:]
                for member in members {
                    try Task.checkCancellation()
                    let generation=try await enrollmentConnect(member.device)
                    var info=try await sharedEnrollmentInfo(generation:generation)
                    for _ in 0..<6 where info.recovery?.vote==nil {
                        try await Task.sleep(for:.seconds(5))
                        info=try await sharedEnrollmentInfo(generation:generation)
                    }
                    guard let state=info.recovery,state.parent==parent,state.sealed,
                          let vote=state.vote,info.owner==member.info.owner,
                          state.choice==infos[info.owner]?.recovery?.choice,
                          info.policyRevision==infos[info.owner]?.policyRevision else { throw NOSceneFailure.uncertain }
                    votes[info.owner]=vote;abandoned.updateValue(state.choice,forKey:info.owner)
                }
                let value=NOSharedEnrollmentV1.RecoveryCertificate(proposal:.init(version:2,old:roster,new:roster,parent:parent,abandoned:abandoned),votes:votes)
                guard value.valid else { throw NOSceneFailure.conflict }
                certificate=value
            }
            guard let certificate,certificate.valid else { throw NOSceneFailure.conflict }
            for member in members {
                try Task.checkCancellation()
                let generation=try await enrollmentConnect(member.device)
                let info=try await sharedEnrollmentInfo(generation:generation)
                guard info.owner==member.info.owner,let revision=info.policyRevision,
                      info.policyRevision==infos[info.owner]?.policyRevision,
                      info.peerPins == (try group.targetPins(for:info.owner)) else { throw NOSceneFailure.conflict }
                if info.recovery?.certificate==certificate { continue }
                guard info.recovery?.parent==certificate.proposal.parent else { throw NOSceneFailure.conflict }
                let result=try await queryScene(.sharedEnrollmentInstall(owner:info.owner,revision:revision,certificate:certificate,world:info.world),generation:generation)
                let receipt=try NODeviceDecoder.decode(NOSharedEnrollmentV1.RecoveryReply.self,from:result.bytes)
                try receipt.validate(info)
                guard receipt.recovery.certificate==certificate else { throw NOSceneFailure.uncertain }
            }
            sharedEnrollmentMessage="shared.enrollment.batch.recovered"
        } catch { sharedEnrollmentMessage="shared.enrollment.batch.recoveryStopped" }
    }

    func runSharedEnrollmentBatch(initialOnly:Bool=false) async {
        guard !sharedEnrollmentRunning,snapshot.active,snapshot.softwarePending==nil,!snapshot.softwareIntentFault else { return }
        let members=sharedEnrollmentMembers
        guard persistSharedEnrollmentDraft() else { publish();return }
        do {
            let group=try NOSharedEnrollmentV1.Group(devices:members.map(\.info))
            if initialOnly {
                guard try group.permitsInitialSetup() else { throw NOSceneFailure.conflict }
            }
            sharedEnrollmentRunning=true;sharedEnrollmentMessage=nil;sharedEnrollmentApplied.removeAll();sharedEnrollmentCoordination=[:]
            cancelReconnect();resumePreviousDevice=nil
            publish()
            defer { sharedEnrollmentRunning=false;publish() }
            for member in members {
                try Task.checkCancellation()
                let generation=try await enrollmentConnect(member.device)
                let local=try await sharedEnrollmentInfo(generation:generation)
                try Task.checkCancellation()
                guard local.owner==member.info.owner,local.certificate==member.info.certificate else { throw NOSceneFailure.conflict }
                if try group.needsApply(local:local) {
                    if initialOnly {
                        guard local.policyRevision==nil,!local.enabled,local.peerPins?.isEmpty==true else { throw NOSceneFailure.conflict }
                    }
                    let result=try await queryScene(group.command(for:local),generation:generation)
                    let receipt=try NODeviceDecoder.decode(NOSharedEnrollmentV1.Receipt.self,from:result.bytes)
                    try receipt.validate(owner:local.owner,members:members.count,world:local.world)
                    // A receipt proves publication only, not mesh activation.
                    // Every later invocation rereads all members, even those
                    // with a previous successful receipt.
                }
                sharedEnrollmentApplied.insert(member.info.owner);publish()
            }
            sharedEnrollmentMessage="shared.enrollment.batch.published"
        } catch {
            sharedEnrollmentMessage="shared.enrollment.batch.stopped"
            publish()
        }
    }

    /// Collect the current device's public identity over its bonded BLE
    /// owner connection. No LAN fallback or private key export.
    func sharedEnrollmentInfo(generation:UUID) async throws -> NOSharedEnrollmentV1.Info {
        guard let world=snapshot.dashboard.status?.world,world.valid else { throw NOSceneFailure.unsupported }
        let result=try await queryScene(.sharedEnrollmentInfo(world:world),generation:generation)
        guard snapshot.connectionGeneration==generation,snapshot.dashboard.status?.world==world,
              snapshot.details?.authorization?.role == .owner else { throw NOSceneFailure.uncertain }
        let info=try NODeviceDecoder.decode(NOSharedEnrollmentV1.Info.self,from:result.bytes)
        try info.validate(world:world)
        return info
    }

    /// Apply a previously collected, explicitly selected group to this
    /// member only; reconnect/read before distributing to another member.
    /// A restart may interrupt the response. Never replay an uncertain write.
    func applySharedEnrollment(_ group:NOSharedEnrollmentV1.Group,generation:UUID) async throws -> NOSharedEnrollmentV1.Receipt {
        let local=try await sharedEnrollmentInfo(generation:generation)
        let command=try group.command(for:local)
        let result=try await queryScene(command,generation:generation)
        guard snapshot.connectionGeneration==generation,snapshot.dashboard.status?.world==local.world,
              snapshot.details?.authorization?.role == .owner else { throw NOSceneFailure.uncertain }
        let receipt=try NODeviceDecoder.decode(NOSharedEnrollmentV1.Receipt.self,from:result.bytes)
        try receipt.validate(owner:local.owner,members:group.devices.count,world:local.world)
        return receipt
    }

    func queryScene(_ command: NOSceneCommand, generation: UUID, world:NOPopulationWorld?=nil) async throws -> NOTransactionReceipt {
        guard snapshot.active, snapshot.softwarePending == nil, !snapshot.softwareIntentFault, snapshot.phase == .ready, linkID == generation,
              let lane = transactionLane else { throw NOLifeFailure.disconnected }
        guard snapshot.sceneAuthorized else { throw NOSceneFailure.unsupported }
        switch command {
        case .sharedEventReplay(_,let target):
            guard snapshot.details?.authorization?.role == .owner,
                  snapshot.dashboard.info?.capabilities.contains("shared_event_replay_v1")==true,
                  snapshot.dashboard.status?.world==target else { throw NOSceneFailure.unsupported }
        case .sharedLayout(_,let target):
            guard snapshot.details?.authorization?.role == .owner,
                  snapshot.dashboard.info?.capabilities.contains("shared_layout_v1")==true,
                  snapshot.dashboard.status?.world==target else { throw NOSceneFailure.unsupported }
        case .sharedEncounterHistory(_,let target,let includeBreeding,let includeInteractions,let includeContacts,let includeContactSpecies):
            guard snapshot.details?.authorization?.role == .owner,
                  snapshot.dashboard.info?.capabilities.contains("shared_encounter_history_v1")==true,
                  !includeBreeding || snapshot.dashboard.info?.capabilities.contains("shared_breeding_history_v1")==true,
                  !includeInteractions || snapshot.dashboard.info?.capabilities.contains("shared_interaction_history_v1")==true,
                  !includeContacts || snapshot.dashboard.info?.capabilities.contains("shared_contact_history_v1")==true,
                   !includeContactSpecies || (includeContacts && snapshot.dashboard.info?.capabilities.contains("shared_contact_species_v2")==true),
                  snapshot.dashboard.status?.world==target else { throw NOSceneFailure.unsupported }
        case .sharedActivity(_,let target):
            guard snapshot.details?.authorization?.role == .owner,
                  snapshot.dashboard.info?.capabilities.contains("shared_activity_v1")==true,
                  snapshot.dashboard.status?.world==target else { throw NOSceneFailure.unsupported }
        case .sharedHistory(_,let target):
            guard snapshot.details?.authorization?.role == .owner,
                  snapshot.dashboard.info?.capabilities.contains("shared_history_v1")==true,
                  snapshot.dashboard.status?.world==target else { throw NOSceneFailure.unsupported }
        case .sharedLifecycle(_,let target):
            guard snapshot.details?.authorization?.role == .owner,
                  snapshot.dashboard.info?.capabilities.contains("shared_lifecycle_v1")==true,
                  snapshot.dashboard.status?.world==target else { throw NOSceneFailure.unsupported }
        case .sharedEnrollmentSeal(_,_,_,_,let target), .sharedEnrollmentInstall(_,_,_,let target):
            guard !snapshot.lanOnly,snapshot.details?.authorization?.role == .owner,
                  snapshot.dashboard.info?.capabilities.contains(NOSharedEnrollmentV1.recoveryCapability)==true,
                  snapshot.dashboard.status?.world==target else { throw NOSceneFailure.unsupported }
        case .sharedEnrollmentInfo(let target), .sharedEnrollmentApply(_,_,_,let target):
            guard !snapshot.lanOnly,snapshot.details?.authorization?.role == .owner,
                  snapshot.dashboard.info?.capabilities.contains(NOSharedEnrollmentV1.capability)==true,
                  snapshot.dashboard.status?.world==target else { throw NOSceneFailure.unsupported }
        case .sharedControl(_,_,let target):
            guard snapshot.details?.authorization?.role == .owner,
                  snapshot.dashboard.info?.capabilities.contains("shared_control_v1")==true,
                  snapshot.dashboard.status?.world==target else { throw NOSceneFailure.unsupported }
        case .observeCamera(_,_,let target), .observeCameraStatus(_,let target):
            guard snapshot.details?.authorization?.role == .owner,
                  snapshot.dashboard.info?.capabilities.contains("observe_camera_v1")==true,
                  snapshot.dashboard.status?.world==target else { throw NOSceneFailure.unsupported }
        case .scienceAutoPause,.scienceAutoResume,.scienceAutoRun,.scienceAutoSourcePause,
             .scienceAutoSourceResume,.scienceAutoRecordWithdraw:
            guard snapshot.details?.authorization?.role == .owner,
                  snapshot.dashboard.info?.capabilities.contains("science_auto_v1") == true else { throw NOSceneFailure.unsupported }
        case .meshConfigure:
            guard snapshot.details?.authorization?.role == .owner,
                  snapshot.dashboard.info?.capabilities.contains("mesh_config_v1") == true else { throw NOSceneFailure.unsupported }
        case .world:
            guard snapshot.worldsSupported else { throw NOSceneFailure.unsupported }
        case .bootstrapPreview,.bootstrapConfirm:
            guard snapshot.bootstrapSupported else { throw NOSceneFailure.unsupported }
        default: break
        }
        guard lifeID == nil, feedingRun == nil, dashboardTask == nil, authorizationTask == nil else { throw NOSceneFailure.busy }
        let token = UUID()
        lifeID = token; snapshot.lifeBusy = true; publish()
        defer {
            if lifeID == token { lifeID = nil; snapshot.lifeBusy = false; publish() }
        }
        if command.expectedRevision != nil && snapshot.dashboard.info?.capabilities.contains("world_scene_v1")==true && world == nil { throw NOSceneFailure.conflict }
        var intent:NOPopulationPending?
        if case .population(let operation)=command {
            intent=try reservePopulationIntent(operation)
        }
        let worldBefore=snapshot.dashboard.status?.world
        let roleBefore=snapshot.details?.authorization?.role
        let result = try await lane.scene(command,world:world)
        guard snapshot.active, snapshot.phase == .ready, linkID == generation, lifeID == token,snapshot.sceneAuthorized,
              snapshot.details?.authorization?.role==roleBefore else {
            if command.isMutation { throw NOSceneFailure.uncertain }
            throw NOLifeFailure.disconnected
        }
        if case .population(let operation)=command {
            // Validate the response before discarding a pending intent. Unknown,
            // malformed or transport failures leave it available after relaunch.
            let reply=try NODeviceDecoder.decode(NOPopulationReply.self,from:result.bytes)
            try reply.validate(for:operation)
            if case .receipt=operation { /* receipt intentionally crosses world context */ }
            else if let worldBefore, (snapshot.dashboard.status?.world != worldBefore || (reply.ok && reply.world != worldBefore)) {
                if operation.isMutation { throw NOSceneFailure.uncertain }
                throw NOLifeFailure.snapshotChanged
            }
            if let intent {
                let definitive:Set<String>=["world_context_required","world_context_changed","initialize_world_first","persistence_disabled","candidate_invalid","invalid","conflict","capacity_full","capacity_or_species","not_found","reproduction_busy","protected_individual","favorite_capacity","species_unavailable","region_mismatch","surface_required","light_required","custom_habitat","temperature_low","temperature_high","salinity_low","salinity_high","depth_mismatch","regional_world_required","catalog_unavailable"]
                if reply.ok || definitive.contains(reply.error ?? "") { clearPopulationIntent(intent) }
            } else if case .receipt(let request,let context)=operation,reply.ok,
                      let pending=pendingPopulationRequest,pending.request==request,pending.world==context {
                clearPopulationIntent(pending)
            }
        }
        return result
    }

    /// Applies one owner-authorized mesh configuration and validates the
    /// Pi's read-back projection. Mesh revisions are kept locally only when
    /// an older Pi omits the revision from `mesh_status`; a conflict then
    /// fails closed and asks the caller to refresh instead of guessing.
    func configureMesh(mode: String, publicShare: Bool, cacheLimitBytes: Int, generation: UUID) async throws -> NOPlanV3.MeshStatus {
        guard NOPlanV3.meshModes.contains(mode), (!publicShare || mode == "mesh"),
              (0...512 * 1024 * 1024).contains(cacheLimitBytes),
              snapshot.details?.authorization?.role == .owner,
              snapshot.dashboard.info?.capabilities.contains("mesh_config_v1") == true else {
            throw NOSceneFailure.unsupported
        }
        let currentRaw = try await queryLife(.meshStatus, generation: generation)
        let current = try NODeviceDecoder.decode(NOPlanV3.MeshStatus.self, from: currentRaw)
        guard current.validate() else { throw NOPlanV3.Failure.invalid }
        let revision = current.revision ?? Self.meshRevisionStore(current)
        guard (0..<Int.max).contains(revision) else { throw NOSceneFailure.conflict }
        let request = UUID()
        let receipt = try await queryScene(.meshConfigure(mode: mode, publicShare: publicShare,
                                                          cacheLimitBytes: cacheLimitBytes,
                                                          request: request, revision: revision),
                                           generation: generation)
        let value = try NODeviceDecoder.decode(NOPlanV3.MeshStatus.self, from: receipt.bytes)
        guard value.validate(), value.revision.map({ $0 == revision + 1 }) ?? true else {
            throw NOSceneFailure.uncertain
        }
        Self.rememberMeshRevision(value)
        return value
    }

    private static func meshRevisionStore(_ status: NOPlanV3.MeshStatus) -> Int {
        UserDefaults.standard.integer(forKey: meshRevisionKey(status))
    }

    private static func rememberMeshRevision(_ status: NOPlanV3.MeshStatus) {
        guard let revision = status.revision else { return }
        UserDefaults.standard.set(revision, forKey: meshRevisionKey(status))
    }

    private static func meshRevisionKey(_ status: NOPlanV3.MeshStatus) -> String {
        let identity = status.nodeId ?? status.identityDigest ?? "unknown"
        return "neonocean.mesh.revision.v1." + identity
    }

    /// Register the current APNs token once, with the active world fence. The
    /// Pi stores only the endpoint digest; the provider credential remains off
    /// the aquarium node. A missing token or permission is a local no-op error.
    func registerPushSubscription(generation: UUID) async throws -> NOPlanV3.NotifySubscription {
        guard snapshot.dashboard.info?.capabilities.contains("notify_v1") == true,
              let device=snapshot.details?.stableID,
              let world=snapshot.dashboard.status?.world,
              NOAppPushCenter.shared.authorizationStatus == .authorized || NOAppPushCenter.shared.authorizationStatus == .provisional else { throw NOLifeFailure.unsupported }
        guard let token = await NOAppPushCenter.shared.waitForDeviceToken() else { throw NOLifeFailure.unsupported }
        let preferred=Bundle.main.preferredLocalizations.first ?? "en"
        let locale: String
        if NOPushV1.supportedLocales.contains(preferred) { locale=preferred }
        else if preferred.hasPrefix("zh-Hans") { locale="zh-Hans" }
        else if preferred.hasPrefix("zh-Hant") { locale="zh-Hant" }
        else { locale="en" }
        #if DEBUG
        let environment="sandbox"
        #else
        let environment="production"
        #endif
        let endpoint=token.map { String(format:"%02x",$0) }.joined()
        let command=NOSceneCommand.notifySubscriptionRegister(
            deviceId:device,
            world:world,
            request:UUID(),
            environment:environment,
            locale:locale,
            eventKinds:NOPushV1.supportedKinds.sorted(),
            endpoint:endpoint,
            expectedRevision:nil
        )
        let receipt=try await queryScene(command,generation:generation)
        let value=try NODeviceDecoder.decode(NOPlanV3.NotifySubscription.self,from:receipt.bytes)
        guard value.validate(device:device,world:world) else { throw NOSceneFailure.uncertain }
        return value
    }

    // MARK: - Graphics V1, owner-only shared business reservation
    /// Read fresh state or explicitly apply one draft. The SET is never retried.
    func queryGraphics(generation: UUID, draft: NOGraphicsV1.Settings? = nil,
                       baseline: NOGraphicsV1.Status? = nil) async throws -> NOGraphicsV1.Result {
        guard snapshot.graphicsAuthorized else { throw NOGraphicsV1.Failure.unsupported }
        guard snapshot.canQueryGraphics, linkID == generation, let connection = link,
              lifeID == nil,feedingRun == nil,dashboardTask == nil,authorizationTask == nil else {
            throw NOGraphicsV1.Failure.busy
        }
        let token = UUID()
        lifeID = token; snapshot.lifeBusy = true; publish()
        defer { if lifeID == token { lifeID = nil; snapshot.lifeBusy = false; publish() } }

        func check() throws {
            try Task.checkCancellation()
            guard snapshot.active,snapshot.graphicsAuthorized,linkID == generation,lifeID == token else {
                throw NOGraphicsV1.Failure.disconnected
            }
        }
        func read() async throws -> NOGraphicsV1.Status {
            try check()
            if let lane = transactionLane,lane.canUseLANSettings {
                do {
                    let bytes = try await lane.settings(kind:"graphics")
                    try check()
                    return try NOGraphicsV1.decode(bytes)
                } catch { try check() } // read-only fallback is safe
            }
            guard !snapshot.lanOnly else { throw NOGraphicsV1.Failure.disconnected }
            let bytes = try await connection.read(service:.init(rawValue:NOGraphicsV1.service),
                characteristic:.init(rawValue:NOGraphicsV1.status),timeout:5)
            try check()
            return try NOGraphicsV1.decode(bytes)
        }

        let before = try await read()
        guard let draft else { return .read(before) }
        guard let baseline else { throw NOGraphicsV1.Failure.invalidFrame }
        guard before.revision == baseline.revision,before.requested == baseline.requested else { return .conflict(before) }
        guard draft != before.requested else { return .read(before) }
        let frame = try NOGraphicsV1.encode(draft,revision:before.revision)
        try check()
        var lastPersisted: NOGraphicsV1.Status?
        // A failed write response may hide a successful persistence. Read back
        // on this generation if possible; never send the SET twice.
        do {
            if let lane = transactionLane,lane.canUseLANSettings {
                _ = try await lane.settings(kind:"graphics",frame:frame)
            } else {
                guard !snapshot.lanOnly else { throw NOGraphicsV1.Failure.disconnected }
                try await connection.write(frame,service:.init(rawValue:NOGraphicsV1.service),
                    characteristic:.init(rawValue:NOGraphicsV1.control),withResponse:true,timeout:5)
            }
        } catch {
            guard let after = try? await read() else { throw NOGraphicsV1.Failure.uncertain }
            let result = NOGraphicsV1.readBack(after,settings:draft,baseRevision:before.revision)
            // If persisted, continue the same bounded application read-back.
            if case .persisted(let status) = result { lastPersisted = status } else { return result }
        }
        let deadline = ContinuousClock().now.advanced(by:.seconds(12))
        repeat {
            do {
                let after = try await read()
                let result = NOGraphicsV1.readBack(after,settings:draft,baseRevision:before.revision)
                if case .persisted(let status) = result { lastPersisted = status }
                else { return result }
                if ContinuousClock().now >= deadline { break }
                try await Task.sleep(for:.seconds(1))
            } catch {
                // Only return a previously confirmed durable status while still on
                // the same connection. Otherwise force an explicit refresh.
                if let lastPersisted,linkID == generation,lifeID == token,snapshot.active, snapshot.graphicsAuthorized {
                    return .persisted(lastPersisted)
                }
                throw NOGraphicsV1.Failure.uncertain
            }
        } while ContinuousClock().now < deadline
        guard let lastPersisted else { throw NOGraphicsV1.Failure.uncertain }
        return .persisted(lastPersisted)
    }

    // Presentation V2: shared owner reservation, LAN preferred. Never retry SET.
    func queryDisplay(generation: UUID, frame: Data? = nil) async throws -> NODisplayV2.Status {
        let caps=snapshot.dashboard.info?.capabilities ?? []
        guard snapshot.graphicsAuthorized, caps.contains("display_v2_lan") || caps.contains("display_v2_ble") else { throw NOGraphicsV1.Failure.unsupported }
        guard snapshot.canQueryGraphics,linkID==generation,lifeID==nil,feedingRun==nil,dashboardTask==nil,authorizationTask==nil else { throw NOGraphicsV1.Failure.busy }
        let token=UUID()
        lifeID=token; snapshot.lifeBusy=true; publish()
        defer { if lifeID==token { lifeID=nil; snapshot.lifeBusy=false; publish() } }
        func check() throws {
            try Task.checkCancellation()
            guard snapshot.active,snapshot.graphicsAuthorized,linkID==generation,lifeID==token else { throw NOGraphicsV1.Failure.disconnected }
        }
        func bleRead(_ write: Data? = nil) async throws -> NODisplayV2.Status {
            try check()
            guard !snapshot.lanOnly,caps.contains("display_v2_ble"),let connection=link else { throw NOGraphicsV1.Failure.unsupported }
            let descriptions=try await connection.characteristics().map {
                NOCharacteristicDescription(service:$0.serviceUUID.rawValue,characteristic:$0.characteristicUUID.rawValue,properties:$0.properties)
            }
            try check()
            guard descriptions.contains(where: { $0.service==NOGraphicsV1.service.uppercased() && $0.characteristic==NODisplayV2.status.uppercased() && $0.properties & 0x02 != 0 }),
                  descriptions.contains(where: { $0.service==NOGraphicsV1.service.uppercased() && $0.characteristic==NODisplayV2.control.uppercased() && $0.properties & 0x08 != 0 }) else { throw NOGraphicsV1.Failure.unsupported }
            if let write {
                try await connection.write(write,service:.init(rawValue:NOGraphicsV1.service),characteristic:.init(rawValue:NODisplayV2.control),withResponse:true,timeout:5)
                try check()
            }
            let raw=try await connection.read(service:.init(rawValue:NOGraphicsV1.service),characteristic:.init(rawValue:NODisplayV2.status),timeout:5)
            try check()
            return try NODisplayV2.decode(raw)
        }
        func read() async throws -> NODisplayV2.Status {
            try check()
            if caps.contains("display_v2_lan"),let lane=transactionLane,lane.canUseLANSettings {
                do {
                    let raw=try await lane.settings(kind:"display-v2")
                    try check()
                    return try NODisplayV2.decode(raw)
                } catch { try check() }
            }
            return try await bleRead()
        }
        guard let frame else { return try await read() }
        let request=try NODisplayV2.request(frame)
        let before=try await read()
        guard !before.pending,before.revision==request.revision else { return before }
        guard before.aspect != request.aspect || before.orientation != request.orientation else { return before }
        var latest: NODisplayV2.Status?
        do {
            try check()
            if caps.contains("display_v2_lan"),let lane=transactionLane,lane.canUseLANSettings {
                let raw=try await lane.settings(kind:"display-v2",frame:frame)
                try check()
                latest=try NODisplayV2.decode(raw)
            } else {
                latest=try await bleRead(frame)
            }
        } catch {
            // An ambiguous write response is not permission to send again.
            try check()
            guard let after=try? await read() else { throw NOGraphicsV1.Failure.uncertain }
            latest=after
        }
        let deadline=ContinuousClock().now.advanced(by:.seconds(24))
        while let current=latest,current.revision==request.revision+1,current.pending,ContinuousClock().now<deadline {
            do {
                try await Task.sleep(for:.seconds(1))
                latest=try await read()
            } catch {
                try check()
                return current
            }
        }
        guard let latest else { throw NOGraphicsV1.Failure.uncertain }
        return latest
    }

    func queryRenderCeiling(generation: UUID,width: UInt16? = nil,baseline: NORenderCeilingV2.Status? = nil) async throws -> NORenderCeilingV2.Status {
        guard snapshot.graphicsAuthorized,snapshot.dashboard.info?.capabilities.contains("render_ceiling_v2")==true else { throw NOGraphicsV1.Failure.unsupported }
        guard snapshot.canQueryGraphics,linkID==generation,lifeID==nil,feedingRun==nil,dashboardTask==nil,authorizationTask==nil else { throw NOGraphicsV1.Failure.busy }
        let id=UUID()
        lifeID=id; snapshot.lifeBusy=true; publish()
        defer { if lifeID==id { lifeID=nil; snapshot.lifeBusy=false; publish() } }
        func check() throws {
            try Task.checkCancellation()
            guard snapshot.active,snapshot.graphicsAuthorized,linkID==generation,lifeID==id else { throw NOGraphicsV1.Failure.disconnected }
        }
        func transfer(_ frame: Data? = nil) async throws -> NORenderCeilingV2.Status {
            try check()
            if let lane=transactionLane,lane.canUseLANSettings {
                do {
                    let raw=try await lane.settings(kind:"render-v2",frame:frame)
                    try check()
                    return try NORenderCeilingV2.decode(raw)
                } catch {
                    try check()
                    if frame != nil { throw NOGraphicsV1.Failure.uncertain }
                }
            }
            guard !snapshot.lanOnly,let connection=link else { throw NOGraphicsV1.Failure.unsupported }
            let descriptions=try await connection.characteristics().map {
                NOCharacteristicDescription(service:$0.serviceUUID.rawValue,characteristic:$0.characteristicUUID.rawValue,properties:$0.properties)
            }
            try check()
            guard descriptions.contains(where: { $0.service==NOGraphicsV1.service.uppercased() && $0.characteristic==NORenderCeilingV2.control.uppercased() && $0.properties & 0x08 != 0 }),
                  descriptions.contains(where: { $0.service==NOGraphicsV1.service.uppercased() && $0.characteristic==NORenderCeilingV2.status.uppercased() && $0.properties & 0x02 != 0 }) else { throw NOGraphicsV1.Failure.unsupported }
            if let frame {
                try await connection.write(frame,service:.init(rawValue:NOGraphicsV1.service),characteristic:.init(rawValue:NORenderCeilingV2.control),withResponse:true,timeout:5)
                try check()
            }
            let raw=try await connection.read(service:.init(rawValue:NOGraphicsV1.service),characteristic:.init(rawValue:NORenderCeilingV2.status),timeout:5)
            try check()
            return try NORenderCeilingV2.decode(raw)
        }
        let before=try await transfer()
        guard let width else { return before }
        guard let baseline,baseline.revision==before.revision,baseline.width==before.width else { throw NOGraphicsV1.Failure.conflict }
        guard before.width != width else { return before }
        let frame=try NORenderCeilingV2.encode(width:width,baseline:before)
        var result: NORenderCeilingV2.Status
        do { result=try await transfer(frame) }
        catch {
            try check()
            guard let actual=try? await transfer() else { throw NOGraphicsV1.Failure.uncertain }
            result=actual
        }
        let deadline=ContinuousClock().now.advanced(by:.seconds(10))
        while result.revision==before.revision+1,result.width==width,!result.applied,ContinuousClock().now<deadline {
            do { try await Task.sleep(for:.seconds(1)); result=try await transfer() }
            catch { try check(); break }
        }
        return result
    }

    // MARK: - EcologySettings V1, owner-only shared business reservation
    /// Read fresh state or explicitly apply one draft. The SET is never retried.
    func queryEcologySettings(generation: UUID, draft: NOEcologySettingsV1.Settings? = nil,
                       baseline: NOEcologySettingsV1.Status? = nil) async throws -> NOEcologySettingsV1.Result {
        guard snapshot.ecologyAuthorized else { throw NOEcologySettingsV1.Failure.unsupported }
        guard snapshot.canQueryEcology, linkID == generation, let connection = link,
              lifeID == nil,feedingRun == nil,dashboardTask == nil,authorizationTask == nil else {
            throw NOEcologySettingsV1.Failure.busy
        }
        let token = UUID()
        lifeID = token; snapshot.lifeBusy = true; publish()
        defer { if lifeID == token { lifeID = nil; snapshot.lifeBusy = false; publish() } }

        func check() throws {
            try Task.checkCancellation()
            guard snapshot.active,snapshot.ecologyAuthorized,linkID == generation,lifeID == token else {
                throw NOEcologySettingsV1.Failure.disconnected
            }
        }
        func read() async throws -> NOEcologySettingsV1.Status {
            try check()
            if snapshot.dashboard.info?.capabilities.contains("world_settings_v1")==true {
                guard let lane=transactionLane else { throw NOEcologySettingsV1.Failure.disconnected }
                let receipt=try await lane.scene(.worldSetting(kind:"ecology",frame:nil,world:nil))
                try check()
                let (bytes,world)=try NODeviceDecoder.decode(NOWorldSettingReply.self,from:receipt.bytes).decoded()
                var value=try NOEcologySettingsV1.decode(bytes)
                value.world=world
                return value
            }
            if let lane = transactionLane,lane.canUseLANSettings {
                do {
                    let bytes = try await lane.settings(kind:"ecology")
                    try check()
                    return try NOEcologySettingsV1.decode(bytes)
                } catch { try check() } // read-only fallback is safe
            }
            guard !snapshot.lanOnly else { throw NOEcologySettingsV1.Failure.disconnected }
            let bytes = try await connection.read(service:.init(rawValue:NOEcologySettingsV1.service),
                characteristic:.init(rawValue:NOEcologySettingsV1.status),timeout:5)
            try check()
            return try NOEcologySettingsV1.decode(bytes)
        }

        let before = try await read()
        guard let draft else { return .read(before) }
        guard let baseline else { throw NOEcologySettingsV1.Failure.invalidFrame }
        guard before.world == baseline.world,before.revision == baseline.revision,before.requested == baseline.requested else { return .conflict(before) }
        guard draft != before.requested else { return .read(before) }
        let frame = try NOEcologySettingsV1.encode(draft,revision:before.revision)
        try check()
        var lastPersisted: NOEcologySettingsV1.Status?
        // A failed write response may hide a successful persistence. Read back
        // on this generation if possible; never send the SET twice.
        do {
            if let world=before.world {
                guard let lane=transactionLane else { throw NOEcologySettingsV1.Failure.disconnected }
                let reply=try await lane.scene(.worldSetting(kind:"ecology",frame:frame,world:world))
                _ = try NODeviceDecoder.decode(NOWorldSettingReply.self,from:reply.bytes).decoded(expected:world)
            } else if let lane = transactionLane,lane.canUseLANSettings {
                _ = try await lane.settings(kind:"ecology",frame:frame)
            } else {
                guard !snapshot.lanOnly else { throw NOEcologySettingsV1.Failure.disconnected }
                try await connection.write(frame,service:.init(rawValue:NOEcologySettingsV1.service),
                    characteristic:.init(rawValue:NOEcologySettingsV1.control),withResponse:true,timeout:5)
            }
        } catch {
            guard let after = try? await read(),after.world == before.world else { throw NOEcologySettingsV1.Failure.uncertain }
            let result = NOEcologySettingsV1.readBack(after,settings:draft,baseRevision:before.revision)
            // If persisted, continue the same bounded application read-back.
            if case .persisted(let status) = result { lastPersisted = status } else { return result }
        }
        let deadline = ContinuousClock().now.advanced(by:.seconds(12))
        repeat {
            do {
                let after = try await read()
                guard after.world == before.world else { throw NOEcologySettingsV1.Failure.uncertain }
                let result = NOEcologySettingsV1.readBack(after,settings:draft,baseRevision:before.revision)
                if case .persisted(let status) = result { lastPersisted = status }
                else { return result }
                if ContinuousClock().now >= deadline { break }
                try await Task.sleep(for:.seconds(1))
            } catch {
                // Only return a previously confirmed durable status while still on
                // the same connection. Otherwise force an explicit refresh.
                if let lastPersisted,linkID == generation,lifeID == token,snapshot.active, snapshot.ecologyAuthorized {
                    return .persisted(lastPersisted)
                }
                throw NOEcologySettingsV1.Failure.uncertain
            }
        } while ContinuousClock().now < deadline
        guard let lastPersisted else { throw NOEcologySettingsV1.Failure.uncertain }
        return .persisted(lastPersisted)
    }

    // MARK: - Combat V1, owner-only shared business reservation
    /// Read fresh state or explicitly apply one draft. The SET is never retried.
    func queryCombat(generation: UUID, draft: NOCombatV1.Settings? = nil,
                       baseline: NOCombatV1.Status? = nil) async throws -> NOCombatV1.Result {
        guard (snapshot.ecologyAuthorized && snapshot.details?.combatSupported == true) else { throw NOCombatV1.Failure.unsupported }
        guard snapshot.canQueryCombat, linkID == generation, let connection = link,
              lifeID == nil,feedingRun == nil,dashboardTask == nil,authorizationTask == nil else {
            throw NOCombatV1.Failure.busy
        }
        let token = UUID()
        lifeID = token; snapshot.lifeBusy = true; publish()
        defer { if lifeID == token { lifeID = nil; snapshot.lifeBusy = false; publish() } }

        func check() throws {
            try Task.checkCancellation()
            guard snapshot.active,(snapshot.ecologyAuthorized && snapshot.details?.combatSupported == true),linkID == generation,lifeID == token else {
                throw NOCombatV1.Failure.disconnected
            }
        }
        func read() async throws -> NOCombatV1.Status {
            try check()
            if snapshot.dashboard.info?.capabilities.contains("world_settings_v1")==true {
                guard let lane=transactionLane else { throw NOCombatV1.Failure.disconnected }
                let receipt=try await lane.scene(.worldSetting(kind:"combat",frame:nil,world:nil))
                try check()
                let (bytes,world)=try NODeviceDecoder.decode(NOWorldSettingReply.self,from:receipt.bytes).decoded()
                var value=try NOCombatV1.decode(bytes)
                value.world=world
                return value
            }
            if let lane = transactionLane,lane.canUseLANSettings {
                do {
                    let bytes = try await lane.settings(kind:"combat")
                    try check()
                    return try NOCombatV1.decode(bytes)
                } catch { try check() } // read-only fallback is safe
            }
            guard !snapshot.lanOnly else { throw NOCombatV1.Failure.disconnected }
            let bytes = try await connection.read(service:.init(rawValue:NOCombatV1.service),
                characteristic:.init(rawValue:NOCombatV1.characteristic),timeout:5)
            try check()
            return try NOCombatV1.decode(bytes)
        }

        let before = try await read()
        guard let draft else { return .read(before) }
        guard let baseline else { throw NOCombatV1.Failure.invalidFrame }
        guard before.world == baseline.world,before.revision == baseline.revision,before.requested == baseline.requested else { return .conflict(before) }
        guard draft != before.requested else { return .read(before) }
        let frame = try NOCombatV1.encode(draft,revision:before.revision)
        try check()
        var lastPersisted: NOCombatV1.Status?
        // A failed write response may hide a successful persistence. Read back
        // on this generation if possible; never send the SET twice.
        do {
            if let world=before.world {
                guard let lane=transactionLane else { throw NOCombatV1.Failure.disconnected }
                let reply=try await lane.scene(.worldSetting(kind:"combat",frame:frame,world:world))
                _ = try NODeviceDecoder.decode(NOWorldSettingReply.self,from:reply.bytes).decoded(expected:world)
            } else if let lane = transactionLane,lane.canUseLANSettings {
                _ = try await lane.settings(kind:"combat",frame:frame)
            } else {
                guard !snapshot.lanOnly else { throw NOCombatV1.Failure.disconnected }
                try await connection.write(frame,service:.init(rawValue:NOCombatV1.service),
                    characteristic:.init(rawValue:NOCombatV1.characteristic),withResponse:true,timeout:5)
            }
        } catch {
            guard let after = try? await read(),after.world == before.world else { throw NOCombatV1.Failure.uncertain }
            let result = NOCombatV1.readBack(after,settings:draft,baseRevision:before.revision)
            // If persisted, continue the same bounded application read-back.
            if case .persisted(let status) = result { lastPersisted = status } else { return result }
        }
        let deadline = ContinuousClock().now.advanced(by:.seconds(12))
        repeat {
            do {
                let after = try await read()
                guard after.world == before.world else { throw NOCombatV1.Failure.uncertain }
                let result = NOCombatV1.readBack(after,settings:draft,baseRevision:before.revision)
                if case .persisted(let status) = result { lastPersisted = status }
                else { return result }
                if ContinuousClock().now >= deadline { break }
                try await Task.sleep(for:.seconds(1))
            } catch {
                // Only return a previously confirmed durable status while still on
                // the same connection. Otherwise force an explicit refresh.
                if let lastPersisted,linkID == generation,lifeID == token,snapshot.active, (snapshot.ecologyAuthorized && snapshot.details?.combatSupported == true) {
                    return .persisted(lastPersisted)
                }
                throw NOCombatV1.Failure.uncertain
            }
        } while ContinuousClock().now < deadline
        guard let lastPersisted else { throw NOCombatV1.Failure.uncertain }
        return .persisted(lastPersisted)
    }

    // MARK: - Independent global life mode
    func queryLifeMode(generation: UUID, draft: NOLifeModeV1.Settings? = nil,
                       baseline: NOLifeModeV1.Status? = nil) async throws -> NOLifeModeV1.Result {
        guard (snapshot.ecologyAuthorized && snapshot.details?.modeSupported == true) else { throw NOLifeModeV1.Failure.unsupported }
        guard snapshot.canQueryMode, linkID == generation, let connection = link,
              lifeID == nil,feedingRun == nil,dashboardTask == nil,authorizationTask == nil else {
            throw NOLifeModeV1.Failure.busy
        }
        let token = UUID()
        lifeID = token; snapshot.lifeBusy = true; publish()
        defer { if lifeID == token { lifeID = nil; snapshot.lifeBusy = false; publish() } }

        @MainActor func check() throws {
            try Task.checkCancellation()
            guard snapshot.active,(snapshot.ecologyAuthorized && snapshot.details?.modeSupported == true),linkID == generation,lifeID == token else {
                throw NOLifeModeV1.Failure.disconnected
            }
        }
        @MainActor func read() async throws -> NOLifeModeV1.Status {
            try check()
            if snapshot.dashboard.info?.capabilities.contains("world_settings_v1")==true {
                guard let lane=transactionLane else { throw NOLifeModeV1.Failure.disconnected }
                let receipt=try await lane.scene(.worldSetting(kind:"mode",frame:nil,world:nil))
                try check()
                let (bytes,world)=try NODeviceDecoder.decode(NOWorldSettingReply.self,from:receipt.bytes).decoded()
                var value=try NOLifeModeV1.decode(bytes)
                value.world=world
                return value
            }
            if let lane = transactionLane,lane.canUseLANSettings {
                do {
                    let bytes = try await lane.settings(kind:"mode")
                    try check()
                    return try NOLifeModeV1.decode(bytes)
                } catch { try check() } // read-only fallback is safe
            }
            guard !snapshot.lanOnly else { throw NOLifeModeV1.Failure.disconnected }
            let bytes = try await connection.read(service:.init(rawValue:NOLifeModeV1.service),
                characteristic:.init(rawValue:NOLifeModeV1.characteristic),timeout:5)
            try check()
            return try NOLifeModeV1.decode(bytes)
        }

        let before = try await read()
        guard let draft else { return .read(before) }
        guard let baseline else { throw NOLifeModeV1.Failure.invalidFrame }
        guard before.world == baseline.world,before.revision == baseline.revision,before.requested == baseline.requested else { return .conflict(before) }
        guard draft != before.requested else { return .read(before) }
        let frame = try NOLifeModeV1.encode(draft,revision:before.revision)
        try check()
        var lastPersisted: NOLifeModeV1.Status?
        // A failed write response may hide a successful persistence. Read back
        // on this generation if possible; never send the SET twice.
        do {
            if let world=before.world {
                guard let lane=transactionLane else { throw NOLifeModeV1.Failure.disconnected }
                let reply=try await lane.scene(.worldSetting(kind:"mode",frame:frame,world:world))
                _ = try NODeviceDecoder.decode(NOWorldSettingReply.self,from:reply.bytes).decoded(expected:world)
            } else if let lane = transactionLane,lane.canUseLANSettings {
                _ = try await lane.settings(kind:"mode",frame:frame)
            } else {
                guard !snapshot.lanOnly else { throw NOLifeModeV1.Failure.disconnected }
                try await connection.write(frame,service:.init(rawValue:NOLifeModeV1.service),
                    characteristic:.init(rawValue:NOLifeModeV1.characteristic),withResponse:true,timeout:5)
            }
        } catch {
            guard let after = try? await read(),after.world == before.world else { throw NOLifeModeV1.Failure.uncertain }
            let result = NOLifeModeV1.readBack(after,settings:draft,baseRevision:before.revision)
            // If persisted, continue the same bounded application read-back.
            if case .persisted(let status) = result { lastPersisted = status } else { return result }
        }
        let deadline = ContinuousClock().now.advanced(by:.seconds(12))
        repeat {
            do {
                let after = try await read()
                guard after.world == before.world else { throw NOLifeModeV1.Failure.uncertain }
                let result = NOLifeModeV1.readBack(after,settings:draft,baseRevision:before.revision)
                if case .persisted(let status) = result { lastPersisted = status }
                else { return result }
                if ContinuousClock().now >= deadline { break }
                try await Task.sleep(for:.seconds(1))
            } catch {
                // Only return a previously confirmed durable status while still on
                // the same connection. Otherwise force an explicit refresh.
                if let lastPersisted,linkID == generation,lifeID == token,snapshot.active, (snapshot.ecologyAuthorized && snapshot.details?.modeSupported == true) {
                    return .persisted(lastPersisted)
                }
                throw NOLifeModeV1.Failure.uncertain
            }
        } while ContinuousClock().now < deadline
        guard let lastPersisted else { throw NOLifeModeV1.Failure.uncertain }
        return .persisted(lastPersisted)
    }

    // MARK: - Global balance policy
    func queryBalancePolicy(generation: UUID, draft: NOBalancePolicyV1.Settings? = nil,
                       baseline: NOBalancePolicyV1.Status? = nil) async throws -> NOBalancePolicyV1.Result {
        guard (snapshot.ecologyAuthorized && snapshot.details?.balanceSupported == true) else { throw NOBalancePolicyV1.Failure.unsupported }
        guard snapshot.canQueryBalance, linkID == generation, let connection = link,
              lifeID == nil,feedingRun == nil,dashboardTask == nil,authorizationTask == nil else {
            throw NOBalancePolicyV1.Failure.busy
        }
        let token = UUID()
        lifeID = token; snapshot.lifeBusy = true; publish()
        defer { if lifeID == token { lifeID = nil; snapshot.lifeBusy = false; publish() } }

        @MainActor func check() throws {
            try Task.checkCancellation()
            guard snapshot.active,(snapshot.ecologyAuthorized && snapshot.details?.balanceSupported == true),linkID == generation,lifeID == token else {
                throw NOBalancePolicyV1.Failure.disconnected
            }
        }
        @MainActor func read() async throws -> NOBalancePolicyV1.Status {
            try check()
            if snapshot.dashboard.info?.capabilities.contains("world_settings_v1")==true {
                guard let lane=transactionLane else { throw NOBalancePolicyV1.Failure.disconnected }
                let receipt=try await lane.scene(.worldSetting(kind:"balance",frame:nil,world:nil))
                try check()
                let (bytes,world)=try NODeviceDecoder.decode(NOWorldSettingReply.self,from:receipt.bytes).decoded()
                var value=try NOBalancePolicyV1.decode(bytes)
                value.world=world
                return value
            }
            if let lane = transactionLane,lane.canUseLANSettings {
                do {
                    let bytes = try await lane.settings(kind:"balance")
                    try check()
                    return try NOBalancePolicyV1.decode(bytes)
                } catch { try check() } // read-only fallback is safe
            }
            guard !snapshot.lanOnly else { throw NOBalancePolicyV1.Failure.disconnected }
            let bytes = try await connection.read(service:.init(rawValue:NOBalancePolicyV1.service),
                characteristic:.init(rawValue:NOBalancePolicyV1.characteristic),timeout:5)
            try check()
            return try NOBalancePolicyV1.decode(bytes)
        }

        let before = try await read()
        guard let draft else { return .read(before) }
        guard let baseline else { throw NOBalancePolicyV1.Failure.invalidFrame }
        guard before.world == baseline.world,before.revision == baseline.revision,before.requested == baseline.requested else { return .conflict(before) }
        guard draft != before.requested else { return .read(before) }
        let frame = try NOBalancePolicyV1.encode(draft,revision:before.revision)
        try check()
        var lastPersisted: NOBalancePolicyV1.Status?
        // A failed write response may hide a successful persistence. Read back
        // on this generation if possible; never send the SET twice.
        do {
            if let world=before.world {
                guard let lane=transactionLane else { throw NOBalancePolicyV1.Failure.disconnected }
                let reply=try await lane.scene(.worldSetting(kind:"balance",frame:frame,world:world))
                _ = try NODeviceDecoder.decode(NOWorldSettingReply.self,from:reply.bytes).decoded(expected:world)
            } else if let lane = transactionLane,lane.canUseLANSettings {
                _ = try await lane.settings(kind:"balance",frame:frame)
            } else {
                guard !snapshot.lanOnly else { throw NOBalancePolicyV1.Failure.disconnected }
                try await connection.write(frame,service:.init(rawValue:NOBalancePolicyV1.service),
                    characteristic:.init(rawValue:NOBalancePolicyV1.characteristic),withResponse:true,timeout:5)
            }
        } catch {
            guard let after = try? await read(),after.world == before.world else { throw NOBalancePolicyV1.Failure.uncertain }
            let result = NOBalancePolicyV1.readBack(after,settings:draft,baseRevision:before.revision)
            // If persisted, continue the same bounded application read-back.
            if case .persisted(let status) = result { lastPersisted = status } else { return result }
        }
        let deadline = ContinuousClock().now.advanced(by:.seconds(12))
        repeat {
            do {
                let after = try await read()
                guard after.world == before.world else { throw NOBalancePolicyV1.Failure.uncertain }
                let result = NOBalancePolicyV1.readBack(after,settings:draft,baseRevision:before.revision)
                if case .persisted(let status) = result { lastPersisted = status }
                else { return result }
                if ContinuousClock().now >= deadline { break }
                try await Task.sleep(for:.seconds(1))
            } catch {
                // Only return a previously confirmed durable status while still on
                // the same connection. Otherwise force an explicit refresh.
                if let lastPersisted,linkID == generation,lifeID == token,snapshot.active, (snapshot.ecologyAuthorized && snapshot.details?.balanceSupported == true) {
                    return .persisted(lastPersisted)
                }
                throw NOBalancePolicyV1.Failure.uncertain
            }
        } while ContinuousClock().now < deadline
        guard let lastPersisted else { throw NOBalancePolicyV1.Failure.uncertain }
        return .persisted(lastPersisted)
    }

    // MARK: - Biological lifetime scale
    func queryLifetime(generation: UUID, draft: NOLifetimeV1.Settings? = nil,
                       baseline: NOLifetimeV1.Status? = nil) async throws -> NOLifetimeV1.Result {
        guard (snapshot.ecologyAuthorized && snapshot.details?.lifetimeSupported == true) else { throw NOLifetimeV1.Failure.unsupported }
        guard snapshot.canQueryLifetime, linkID == generation, let connection = link,
              lifeID == nil,feedingRun == nil,dashboardTask == nil,authorizationTask == nil else {
            throw NOLifetimeV1.Failure.busy
        }
        let token = UUID()
        lifeID = token; snapshot.lifeBusy = true; publish()
        defer { if lifeID == token { lifeID = nil; snapshot.lifeBusy = false; publish() } }

        @MainActor func check() throws {
            try Task.checkCancellation()
            guard snapshot.active,(snapshot.ecologyAuthorized && snapshot.details?.lifetimeSupported == true),linkID == generation,lifeID == token else {
                throw NOLifetimeV1.Failure.disconnected
            }
        }
        @MainActor func read() async throws -> NOLifetimeV1.Status {
            try check()
            if snapshot.dashboard.info?.capabilities.contains("world_settings_v1")==true {
                guard let lane=transactionLane else { throw NOLifetimeV1.Failure.disconnected }
                let receipt=try await lane.scene(.worldSetting(kind:"lifetime",frame:nil,world:nil))
                try check()
                let (bytes,world)=try NODeviceDecoder.decode(NOWorldSettingReply.self,from:receipt.bytes).decoded()
                var value=try NOLifetimeV1.decode(bytes)
                value.world=world
                return value
            }
            if let lane = transactionLane,lane.canUseLANSettings {
                do {
                    let bytes = try await lane.settings(kind:"lifetime")
                    try check()
                    return try NOLifetimeV1.decode(bytes)
                } catch { try check() } // read-only fallback is safe
            }
            guard !snapshot.lanOnly else { throw NOLifetimeV1.Failure.disconnected }
            let bytes = try await connection.read(service:.init(rawValue:NOLifetimeV1.service),
                characteristic:.init(rawValue:NOLifetimeV1.characteristic),timeout:5)
            try check()
            return try NOLifetimeV1.decode(bytes)
        }

        let before = try await read()
        guard let draft else { return .read(before) }
        guard let baseline else { throw NOLifetimeV1.Failure.invalidFrame }
        guard before.world == baseline.world,before.revision == baseline.revision,before.requested == baseline.requested else { return .conflict(before) }
        guard draft != before.requested else { return .read(before) }
        let frame = try NOLifetimeV1.encode(draft,revision:before.revision)
        try check()
        var lastPersisted: NOLifetimeV1.Status?
        // A failed write response may hide a successful persistence. Read back
        // on this generation if possible; never send the SET twice.
        do {
            if let world=before.world {
                guard let lane=transactionLane else { throw NOLifetimeV1.Failure.disconnected }
                let reply=try await lane.scene(.worldSetting(kind:"lifetime",frame:frame,world:world))
                _ = try NODeviceDecoder.decode(NOWorldSettingReply.self,from:reply.bytes).decoded(expected:world)
            } else if let lane = transactionLane,lane.canUseLANSettings {
                _ = try await lane.settings(kind:"lifetime",frame:frame)
            } else {
                guard !snapshot.lanOnly else { throw NOLifetimeV1.Failure.disconnected }
                try await connection.write(frame,service:.init(rawValue:NOLifetimeV1.service),
                    characteristic:.init(rawValue:NOLifetimeV1.characteristic),withResponse:true,timeout:5)
            }
        } catch {
            guard let after = try? await read(),after.world == before.world else { throw NOLifetimeV1.Failure.uncertain }
            let result = NOLifetimeV1.readBack(after,settings:draft,baseRevision:before.revision)
            // If persisted, continue the same bounded application read-back.
            if case .persisted(let status) = result { lastPersisted = status } else { return result }
        }
        let deadline = ContinuousClock().now.advanced(by:.seconds(12))
        repeat {
            do {
                let after = try await read()
                guard after.world == before.world else { throw NOLifetimeV1.Failure.uncertain }
                let result = NOLifetimeV1.readBack(after,settings:draft,baseRevision:before.revision)
                if case .persisted(let status) = result { lastPersisted = status }
                else { return result }
                if ContinuousClock().now >= deadline { break }
                try await Task.sleep(for:.seconds(1))
            } catch {
                // Only return a previously confirmed durable status while still on
                // the same connection. Otherwise force an explicit refresh.
                if let lastPersisted,linkID == generation,lifeID == token,snapshot.active, (snapshot.ecologyAuthorized && snapshot.details?.lifetimeSupported == true) {
                    return .persisted(lastPersisted)
                }
                throw NOLifetimeV1.Failure.uncertain
            }
        } while ContinuousClock().now < deadline
        guard let lastPersisted else { throw NOLifetimeV1.Failure.uncertain }
        return .persisted(lastPersisted)
    }

    // MARK: - OTA, shared business reservation
    func queryResource(_ action: NOResourceAction,generation: UUID) async throws -> NOResourceResult {
        guard snapshot.canQueryResource,linkID == generation,let connection = link,let details = snapshot.details,
              lifeID == nil,feedingRun == nil,dashboardTask == nil,authorizationTask == nil else { throw NOOTAError.busy }
        if let record = action.record {
            guard record.device == (details.stableID ?? details.identifier),
                  record.slot == (details.authorization?.slot ?? 0),
                  let stored = try NOResourceStore.load(),stored.id == record.id,stored.digest == record.digest,
                  stored.device == record.device,stored.slot == record.slot else { throw NOOTAError.storage }
            if case .upload = action, stored.installAttempted || stored.terminal { throw NOOTAError.uncertain }
            if case .install = action {
                var durable = stored
                durable.installAttempted = true
                try NOResourceStore.save(durable)
            }
        }
        let token = UUID()
        lifeID = token; snapshot.lifeBusy = true; snapshot.resourceProgress = nil; lastResourceProgressAt = nil; publish()
        defer { if lifeID == token { lifeID = nil; snapshot.lifeBusy = false; publish() } }
        let uploader: NOResourceTransfer.LANUpload?
        if let lane = transactionLane,lane.canUploadResourceOverLAN {
            uploader = { id,offset,bytes in try await lane.uploadResourceChunk(id:id,offset:offset,bytes:bytes) }
        } else { uploader = nil }
        let transfer = NOResourceTransfer(connection:connection,transport:details.transport,writeLength:details.responseLength,lanUpload:uploader) { [weak self] progress in
            guard let self,self.lifeID == token,self.linkID == generation else { return }
            let now = ContinuousClock().now
            let elapsed = self.lastResourceProgressAt.map { $0.duration(to:now) } ?? .seconds(1)
            let changed = NORecoveryPolicy.publishProgress(previousPhase:self.snapshot.resourceProgress?.phase.rawValue,
                phase:progress.phase.rawValue,offset:progress.offset,size:progress.size,
                elapsed:Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds)/1e18)
            if changed { self.snapshot.resourceProgress = progress; self.lastResourceProgressAt = now; self.publish() }
        }
        // The upload entry points have already obtained parent approval. Enroll
        // only our local Keychain key, never a key extracted from the package.
        if case .upload = action,details.authorization?.role == .owner {
            guard case .catalog(let catalog) = try await transfer.run(.catalog) else { throw NOOTAError.invalid }
            if let authorization = catalog.creatorAuthorization {
                let key = try NOResourceCreator.signingKey().publicKey.rawRepresentation
                let fingerprint = SHA256.hash(data:key).map { String(format:"%02x",$0) }.joined()
                if let existing = authorization.fingerprint {
                    guard existing == fingerprint else { throw NOOTAError.creatorConflict }
                } else {
                    guard lifeID == token,linkID == generation,snapshot.active else { throw NOOTAError.uncertain }
                    _ = try await transfer.run(.creatorAuthorize(key))
                    guard case .catalog(let confirmed) = try await transfer.run(.catalog),
                          confirmed.creatorAuthorization?.fingerprint == fingerprint else { throw NOOTAError.uncertain }
                }
            }
        }
        guard lifeID == token,linkID == generation,snapshot.active else { throw NOOTAError.uncertain }
        let result = try await transfer.run(action)
        guard lifeID == token,linkID == generation,snapshot.active else { throw NOOTAError.uncertain }
        if case .transfer(let ack) = result { snapshot.resourceProgress = ack; publish() }
        if case .transfer(let ack) = result,ack.phase.terminal,let record = action.record {
            var stored = try NOResourceStore.load() ?? record
            guard stored.id == record.id,stored.digest == record.digest else { throw NOOTAError.storage }
            stored.terminal = true; try NOResourceStore.save(stored)
        }
        return result
    }

    private func readSoftware(_ connection: PTBluetoothConnection) async throws -> NOSoftwareV1.Status {
        if let lane = transactionLane,lane.canUseLANSettings {
            do { return try NOSoftwareV1.decode(await lane.settings(kind:"software-status")) }
            catch { try Task.checkCancellation() }
        }
        guard !snapshot.lanOnly else { throw NOOTAError.disconnected }
        return try NOSoftwareV1.decode(await connection.read(service:.init(rawValue:NOSoftwareV1.service),
            characteristic:.init(rawValue:NOSoftwareV1.status),timeout:8))
    }
    private func writeSoftware(_ bytes: Data,connection: PTBluetoothConnection) async throws {
        try await connection.write(bytes,service:.init(rawValue:NOSoftwareV1.service),
            characteristic:.init(rawValue:NOSoftwareV1.control),withResponse:true,timeout:8)
    }
    private func persistSoftware(_ pending: NOSoftwareV1.Pending?) throws {
        try NOSoftwareIntentStore.save(pending)
        snapshot.softwarePending = pending
        snapshot.softwareIntentFault = false
    }

    /// CHECK only requests the Pi's locally configured HTTPS release. No URL, ZIP or
    /// private key is transmitted from the phone. INSTALL is never automatically replayed.
    func softwareCheck() async throws {
        guard !snapshot.lanOnly,snapshot.canQuerySoftware,snapshot.softwarePending == nil, !snapshot.softwareIntentFault,let connection = link,let generation = linkID,
              lifeID == nil,feedingRun == nil,dashboardTask == nil,authorizationTask == nil else { throw NOOTAError.busy }
        let token = UUID(); lifeID = token; snapshot.lifeBusy = true; snapshot.softwareMessage = nil; publish()
        defer { if lifeID == token { lifeID = nil; snapshot.lifeBusy = false; publish() } }
        snapshot.softwareStatus = nil; publish()
        let before = try await readSoftware(connection)
        guard lifeID == token,linkID == generation,!before.phase.restarting else { throw NOOTAError.busy }
        if before.phase != .checking { try await writeSoftware(NOSoftwareV1.check,connection:connection) }
        let deadline = ContinuousClock().now.advanced(by:.seconds(180))
        repeat {
            try Task.checkCancellation()
            let status = try await readSoftware(connection)
            guard lifeID == token,linkID == generation,snapshot.active else { throw NOOTAError.disconnected }
            snapshot.softwareStatus = status; publish()
            if status.phase != .checking { return }
            try await Task.sleep(for:.seconds(2))
        } while ContinuousClock().now < deadline
        throw NOOTAError.timeout
    }

    func softwareRefresh() async throws {
        guard snapshot.canQuerySoftware,let connection = link,let generation = linkID,lifeID == nil,
              feedingRun == nil,dashboardTask == nil,authorizationTask == nil else { throw NOOTAError.busy }
        if let pending = snapshot.softwarePending, pending.deviceID != snapshot.details?.stableID { throw NOOTAError.unavailable }
        let token = UUID(); lifeID = token; snapshot.lifeBusy = true; publish()
        defer { if lifeID == token { lifeID = nil; snapshot.lifeBusy = false; publish() } }
        do {
            let status = try await readSoftware(connection)
            guard lifeID == token,linkID == generation,snapshot.active else { throw NOOTAError.disconnected }
            try updateSoftware(status); publish()
        } catch {
            if linkID == generation { snapshot.softwareStatus = nil; publish() }
            // The PTools driver may quarantine a timed-out characteristic. Reconnect
            // rather than repeatedly read a stale handle during software recovery.
            if linkID == generation, error is PTBluetoothError { await connection.disconnect() }
            throw error
        }
    }

    func softwareInstall(expected: NOSoftwareV1.Status) async throws {
        let capabilities=snapshot.dashboard.info?.capabilities ?? []
        guard !capabilities.contains("launcher_config_guard_v1") || capabilities.contains("launcher_config_ready_v1") else { throw NOOTAError.unavailable }
        guard !snapshot.lanOnly,snapshot.canQuerySoftware,snapshot.softwarePending == nil, !snapshot.softwareIntentFault,expected.canInstall,
              let connection = link,let generation = linkID,let stable = snapshot.details?.stableID,
              lifeID == nil,feedingRun == nil,dashboardTask == nil,authorizationTask == nil else { throw NOOTAError.busy }
        let token = UUID(); lifeID = token; snapshot.lifeBusy = true; publish()
        defer {
            if lifeID == token { lifeID = nil; snapshot.lifeBusy = false; publish() }
            startSoftwareMonitor()
        }
        let actual = try await readSoftware(connection)
        guard lifeID == token,linkID == generation,snapshot.active,actual == expected,actual.canInstall else { throw NOOTAError.invalid }
        try persistSoftware(.init(deviceID:stable,oldBuild:actual.current,targetBuild:actual.candidate,deadline:Date.now.addingTimeInterval(300)))
        softwareRecoveryEnabled = true; softwareReconnectAttempts = 0
        snapshot.softwareMessage = "software.pending"; publish()
        do { try await writeSoftware(NOSoftwareV1.install,connection:connection) }
        catch {
            // Even a lost write response could hide a queued restart. Keep the intent
            // and verify actual status; no second INSTALL on reconnect.
            if linkID == generation { snapshot.softwareMessage = "software.uncertain"; publish() }
            throw NOOTAError.uncertain
        }
    }

    private func updateSoftware(_ status: NOSoftwareV1.Status) throws {
        snapshot.softwareStatus = status
        guard let pending = snapshot.softwarePending,pending.deviceID == snapshot.details?.stableID else { return }
        let outcome = pending.outcome(status)
        snapshot.softwareMessage = "software.outcome." + outcome.rawValue
        if [.installed,.rolledBack,.failed].contains(outcome) {
            try persistSoftware(nil); softwareReconnectAttempts = 0
        }
    }

    private func startSoftwareMonitor() {
        guard softwareMonitor == nil,snapshot.active,snapshot.softwarePending != nil,
              snapshot.softwareAuthorized,snapshot.softwarePending?.deviceID == snapshot.details?.stableID else { return }
        let id = UUID(); softwareMonitorID = id
        softwareMonitor = Task { [weak self] in
            defer { if self?.softwareMonitorID == id { self?.softwareMonitor = nil; self?.softwareMonitorID = nil } }
            while !Task.isCancelled {
                guard let self,self.softwareMonitorID == id,let pending = self.snapshot.softwarePending, self.snapshot.active,
                      self.snapshot.softwareAuthorized,pending.deviceID == self.snapshot.details?.stableID,
                      Date.now < pending.deadline else { return }
                if self.snapshot.canQuerySoftware {
                    do { try await self.softwareRefresh() }
                    catch {
                        if self.snapshot.softwarePending != nil {
                            self.snapshot.softwareMessage = "software.uncertain"; self.publish()
                        }
                        return
                    }
                    if self.snapshot.softwarePending == nil { self.refreshDashboard(); return }
                }
                do { try await Task.sleep(for:.seconds(3)) } catch { return }
            }
        }
    }

    func resumeSoftwareRecovery() {
        guard var pending = snapshot.softwarePending,pending.deviceID == snapshot.remembered?.stableID else { return }
        pending.deadline = Date.now.addingTimeInterval(300)
        do { try persistSoftware(pending) } catch { return }
        softwareRecoveryEnabled = true; softwareReconnectAttempts = 0
        snapshot.softwareMessage = "software.pending"; publish()
        startSoftwareMonitor(); scheduleReconnect()
    }

    /// Explicitly stop monitoring only; this cannot cancel or roll back an update on Pi.
    func stopSoftwareRecovery() {
        guard !snapshot.lifeBusy, !snapshot.softwareIntentFault || (snapshot.softwareAuthorized && snapshot.softwareStatus != nil && snapshot.softwareStatus?.phase.restarting == false && snapshot.softwareStatus?.phase != .checking) else { return }
        softwareMonitorID = nil; softwareMonitor?.cancel(); softwareMonitor = nil
        softwareRecoveryEnabled = false; cancelReconnect()
        do { try persistSoftware(nil) } catch { return }
        snapshot.softwareMessage = "software.monitorStopped"; publish()
        refreshDashboard()
    }

    /// One shared transaction lane. Future features must extend this owner, not open a second central.
    func refreshDashboard() {
        guard snapshot.active, snapshot.softwarePending == nil, !snapshot.softwareIntentFault, snapshot.phase == .ready, snapshot.details?.capabilities.contains(.device) == true, feedingRun == nil, lifeID == nil, dashboardTask == nil, authorizationTask == nil,
              let lane = transactionLane, let connectionID = linkID else { return }
        let id = UUID()
        dashboardID = id
        snapshot.dashboard.loading = true
        snapshot.dashboard.errorKey = nil
        snapshot.dashboard.infoErrorKey = nil
        snapshot.dashboard.diagnosticsErrorKey = nil
        snapshot.dashboard.diagnostics = nil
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
        // Native delta is optional on legacy servers. Retain the cursor across
        // transport switches, but never across a different world.
        if snapshot.dashboard.info?.capabilities.contains("world_delta_v1") == true {
            var cache=snapshot.dashboard.worldDelta
            let world=snapshot.dashboard.status?.world
            if cache.world != world { cache=NOWorldDelta.Cache() }
            do {
                let raw=try await lane.query(.worldDelta(cache.cursor))
                let value=try NODeviceDecoder.decode(NOWorldDelta.self,from:raw)
                guard dashboardCurrent(id,connectionID),snapshot.dashboard.status?.world == world else { return }
                try cache.apply(value,expectedWorld:world)
                snapshot.dashboard.worldDelta=cache
                publish()
            } catch {
                guard dashboardCurrent(id,connectionID) else { return }
                // Do not advance or erase a valid cursor on a failed receipt.
            }
        } else {
            snapshot.dashboard.worldDelta=NOWorldDelta.Cache()
        }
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
        softwareRecoveryEnabled = false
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
        guard snapshot.softwarePending == nil, !snapshot.softwareIntentFault, operation == nil, link == nil, !snapshot.phase.busy else { return }
        setAutoReconnect(false)
        let id = UUID()
        operationID = id
        recordMutation += 1
        phase(.stopping)
        let storage = storage, key = recordKey
        operation = Task { [weak self] in
            let errorKey: String?
            do {
                try await storage.removeValue(for: key)
                errorKey = nil
            } catch {
                errorKey = "ble.error.storage"
            }
            guard let self, self.owns(id) else { return }
            if errorKey == nil {
                let forgotten=self.snapshot.remembered?.stableID
                self.sharedEnrollmentKnown.removeAll{$0.stableID==forgotten}
                self.sharedEnrollmentMembers.removeAll{$0.device.stableID==forgotten}
                self.sharedEnrollmentApplied=[];self.sharedEnrollmentCoordination=[:]
                self.persistSharedEnrollmentDraft()
                self.snapshot.remembered = nil
            }
            self.snapshot.storageWarning = errorKey != nil
            self.finishOperation(id, error: errorKey)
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
        if enabled { reconnectBudget = 3; scheduleReconnect() }
        else { resumePreviousDevice=nil; cancelReconnect() }
        publish()
    }

    private func cancelReconnect() {
        reconnectID = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        snapshot.reconnectAttempt = 0
    }

    private var recoveringSoftware: Bool {
        guard let pending = snapshot.softwarePending else { return false }
        return NORecoveryPolicy.mayRecover(expected:pending.deviceID,remembered:snapshot.remembered?.stableID,now:.now,deadline:pending.deadline,enabled:softwareRecoveryEnabled)
    }

    private func scheduleReconnect() {
        guard !sharedEnrollmentRunning else { return }
        let recovering = recoveringSoftware
        guard snapshot.active, (recovering || (snapshot.softwarePending == nil && NORecoveryPolicy.mayReconnectForeground(active:snapshot.active,automatic:snapshot.autoReconnect,resuming:resumePreviousDevice,remembered:snapshot.remembered?.stableID))),
              snapshot.canStart, (recovering || reconnectBudget > 0), operation == nil,reconnectTask == nil,
              let device = snapshot.remembered,device.stableID != nil,
              snapshot.radio != .unauthorized,snapshot.radio != .unsupported,snapshot.radio != .poweredOff else { return }
        let attempt = recovering ? softwareReconnectAttempts + 1 : 4-reconnectBudget
        guard let delay = NORecoveryPolicy.delay(attempt:attempt,updating:recovering) else { return }
        let token = UUID()
        reconnectID = token; snapshot.reconnectAttempt = attempt; publish()
        reconnectTask = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(delay)) } catch { return }
            guard let self,self.reconnectID == token else { return }
            self.reconnectID = nil; self.reconnectTask = nil
            guard self.snapshot.active,self.snapshot.canStart,self.operation == nil,self.snapshot.remembered == device,
                  (recovering ? self.recoveringSoftware : self.snapshot.softwarePending == nil && NORecoveryPolicy.mayReconnectForeground(active:self.snapshot.active,automatic:self.snapshot.autoReconnect,resuming:self.resumePreviousDevice,remembered:self.snapshot.remembered?.stableID)),
                  self.snapshot.radio != .poweredOff,self.snapshot.radio != .unauthorized,self.snapshot.radio != .unsupported else {
                self.snapshot.reconnectAttempt = 0; self.publish(); return
            }
            if recovering { self.softwareReconnectAttempts += 1 } else { self.reconnectBudget -= 1 }
            self.beginConnect(device,allowClaim:false,automatic:true)
        }
    }

    private static func retryable(_ error: Error) -> Bool {
        // Never automatically retry an authorization, identity or malformed protocol error.
        guard let error = error as? PTBluetoothError else { return false }
        switch error {
        case .timeout, .peripheralNotFound: return true
        default: return false
        }
    }

    private static func isSecurityError(_ error: Error) -> Bool {
        let ns = error as NSError
        return ns.domain == CBATTErrorDomain &&
            [CBATTError.Code.insufficientAuthentication.rawValue, CBATTError.Code.insufficientAuthorization.rawValue, CBATTError.Code.insufficientEncryption.rawValue,
             CBATTError.Code.insufficientEncryptionKeySize.rawValue].contains(ns.code)
    }

    private func bindingRead(_ connection: PTBluetoothConnection, _ characteristic: String, timeout: TimeInterval = 10) async throws -> Data {
        try await connection.read(service: .init(rawValue: NOBindingV1.service), characteristic: .init(rawValue: characteristic), timeout: timeout)
    }

    private func bindingWrite(_ connection: PTBluetoothConnection, _ bytes: Data, timeout: TimeInterval = 10) async throws {
        try await connection.write(bytes, service: .init(rawValue: NOBindingV1.service),
                                   characteristic: .init(rawValue: NOBindingV1.control), withResponse: true, timeout: timeout)
    }

    private enum AuthorizationAction { case refresh, open, remove(UInt8), family(UInt8,Bool) }

    func setFamilyFeeding(slot: UInt8,allowed: Bool) { manageAuthorization(.family(slot,allowed)) }

    func refreshAuthorization() { manageAuthorization(.refresh) }
    func openBindingWindow() { manageAuthorization(.open) }
    func removeAuthorization(slot: UInt8) { manageAuthorization(.remove(slot)) }

    private func manageAuthorization(_ action: AuthorizationAction) {
        guard !snapshot.lanOnly,snapshot.active, snapshot.softwarePending == nil, !snapshot.softwareIntentFault, snapshot.phase == .ready, feedingRun == nil, lifeID == nil, dashboardTask == nil,
              authorizationTask == nil, let connection = link, let generation = linkID,
              let auth = snapshot.details?.authorization else { return }
        switch action {
        case .refresh: break
        case .open: guard auth.role == .owner else { return }
        case .family(let slot,_):
            guard auth.role == .owner,snapshot.details?.familySupported == true,snapshot.members.contains(where:{$0.number==slot && $0.role == .member}) else { return }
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
                case .family(let slot,let allowed):
                    guard before.role == .owner else { throw NOBindingV1.Failure.denied }
                    let slots = try NOBindingV1.decodeMembers(await self.bindingRead(connection,NOBindingV1.members))
                    guard self.authorizationCurrent(token,generation),slots.contains(where:{$0.number==slot && $0.role == .member}) else { throw NOBindingV1.Failure.denied }
                    try await self.bindingWrite(connection,try NOBindingV1.setFamily(slot:slot,feed:allowed))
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
                let family = self.snapshot.details?.familySupported == true ? try NOBindingV1.decodeFamily(await self.bindingRead(connection,NOBindingV1.family)) : []
                guard self.authorizationCurrent(token, generation) else { return }
                self.snapshot.family = family
                self.snapshot.bindingInfo = info
                self.snapshot.details?.authorization = current
                self.snapshot.members = members
            } catch {
                guard self.authorizationCurrent(token, generation) else { return }
                self.snapshot.members = []
                self.snapshot.family = []
                self.snapshot.authorizationError = "binding.error.action"
                self.publish()
                if Self.isSecurityError(error) || (error as? NOBindingV1.Failure) == .unauthorized {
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


// Discovery is advisory only; authentication and endpoint pin remain BLE-issued.
@MainActor
private final class NOBonjourDiscovery: NSObject, @preconcurrency NetServiceBrowserDelegate, @preconcurrency NetServiceDelegate {
    private let browser = NetServiceBrowser()
    private let name: String
    private let changed: @MainActor (String?,Int?) -> Void
    private var service: NetService?
    init(deviceID: UUID,changed: @escaping @MainActor (String?,Int?) -> Void) {
        name = "NeonOcean-" + deviceID.uuidString.lowercased()
        self.changed = changed
        super.init()
        browser.delegate = self
    }
    func start() {
        browser.delegate=self
        browser.searchForServices(ofType:"_neonocean._tcp.",inDomain:"local.")
    }
    func stop() { service?.stop(); service?.delegate = nil; service = nil; browser.stop(); browser.delegate = nil }
    func netServiceBrowser(_ browser: NetServiceBrowser,didFind service: NetService,moreComing: Bool) {
        guard service.name.lowercased() == name.lowercased() else { return }
        self.service?.stop(); self.service?.delegate = nil
        self.service = service; service.delegate = self; service.resolve(withTimeout:4)
    }
    func netServiceDidResolveAddress(_ sender: NetService) {
        guard sender === service,let host = sender.hostName,(1...65535).contains(sender.port) else { return }
        changed(host,sender.port)
    }
    func netService(_ sender: NetService,didNotResolve errorDict: [String:NSNumber]) {
        if sender === service { changed(nil,nil) }
    }
    func netServiceBrowser(_ browser: NetServiceBrowser,didRemove service: NetService,moreComing: Bool) {
        if service.name.lowercased() == name.lowercased() {
            self.service?.stop(); self.service?.delegate = nil; self.service = nil; changed(nil,nil)
        }
    }
}
