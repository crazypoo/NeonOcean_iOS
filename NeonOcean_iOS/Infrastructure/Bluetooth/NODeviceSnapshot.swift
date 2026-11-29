import Foundation
import PToolsBluetooth

nonisolated enum NODevicePhase: String, Sendable {
    case idle, scanning, connecting, pairing, verifying, ready, stopping, failed
    var busy: Bool { self == .scanning || self == .connecting || self == .pairing || self == .verifying || self == .stopping }
}

nonisolated struct NORememberedDevice: Codable, Equatable, Sendable {
    let identifier: UUID
    let name: String
    var stableID: UUID? = nil
}

nonisolated struct NODeviceDetails: Sendable, Equatable {
    let identifier: UUID
    let name: String
    let capabilities: NOProtocolV1.Capabilities
    let responseLength: Int
    let streamLength: Int
    let characteristicCount: Int
    var stableID: UUID? = nil
    var authorization: NOBindingV1.Authorization? = nil
    var transport: NOAckTransport = .notification
    var combatSupported = false
}

nonisolated struct NODeviceSnapshot: Sendable {
    var phase: NODevicePhase = .idle
    var radio: PTBluetoothSystemState?
    var devices: [PTDiscoveredPeripheral] = []
    var remembered: NORememberedDevice?
    var details: NODeviceDetails?
    var errorKey: String?
    var storageWarning = false
    var dashboard = NODashboardSnapshot()
    var feeding = NOFeedingSnapshot()
    var feedingReserved = false
    var lifeBusy = false
    var connectionGeneration: UUID?
    // Last successful read route; not a claim of independent Wi-Fi connectivity.
    var lanReadActive = false
    var lanOnly = false
    var bonjourDiscovered = false
    var liveEvents = false
    var proximity = NOFeedingProximity()
    var feedingProximityAllowed: Bool { !lanOnly && (!lanReadActive || proximity.isNear(now:ContinuousClock().now)) }
    var resourceProgress: NOResourceV1.Ack?
    var softwareStatus: NOSoftwareV1.Status?
    var softwarePending: NOSoftwareV1.Pending?
    var softwareIntentFault = false
    var softwareMessage: String?
    var ecologyAuthorized: Bool {
        phase == .ready && details?.capabilities.contains([.binding,.ecology]) == true &&
        details?.authorization?.role == .owner && details?.stableID != nil && details?.transport == .readStatus
    }
    var canQueryEcology: Bool {
        active && ecologyAuthorized && softwarePending == nil && !softwareIntentFault &&
        !dashboard.loading && !authorizationBusy && !feedingReserved && !lifeBusy
    }
    var canQueryCombat: Bool { canQueryEcology && details?.combatSupported == true }
    var graphicsAuthorized: Bool {
        phase == .ready && details?.capabilities.contains([.binding,.graphics]) == true &&
        details?.authorization?.role == .owner && details?.stableID != nil && details?.transport == .readStatus
    }
    var canQueryGraphics: Bool {
        active && graphicsAuthorized && softwarePending == nil && !softwareIntentFault &&
        !dashboard.loading && !authorizationBusy && !feedingReserved && !lifeBusy
    }
    // Diagnose the first failing prerequisite rather than silently disabling every button.
    // Member capabilities are intentionally filtered, so test authorization before software bit.
    var softwareAuthorizationBlock: NOSoftwareBlock? {
        guard phase == .ready,let details else { return .disconnected }
        guard details.capabilities.contains(.binding),details.transport == .readStatus else { return .legacy }
        guard details.authorization?.role == .owner else { return .owner }
        guard details.stableID != nil else { return .identity }
        guard details.capabilities.contains(.software) else { return .notAdvertised }
        return nil
    }
    var softwareAuthorized: Bool { softwareAuthorizationBlock == nil }
    var softwareQueryBlock: NOSoftwareBlock? {
        if let reason = softwareAuthorizationBlock { return reason }
        guard active else { return .inactive }
        if let pending = softwarePending,pending.deviceID != details?.stableID { return .wrongDevice }
        if dashboard.loading { return .dashboard }
        if authorizationBusy { return .authorization }
        if feedingReserved { return .feeding }
        if lifeBusy { return .busy }
        return nil
    }
    var resourceAuthorized: Bool {
        guard phase == .ready,let details,details.capabilities.contains(.ota) else { return false }
        if details.capabilities.contains(.binding) { return details.authorization?.role == .owner }
        return details.authorization == nil && details.transport == .notification
    }
    var canQueryResource: Bool {
        !lanOnly && active && resourceAuthorized && softwarePending == nil && !softwareIntentFault && !dashboard.loading && !authorizationBusy && !feedingReserved && !lifeBusy
    }
    var canQuerySoftware: Bool {
        softwareQueryBlock == nil
    }
    var sceneAuthorized: Bool {
        guard phase == .ready, let details, details.capabilities.contains(.scene) else { return false }
        if details.capabilities.contains(.binding) { return details.authorization?.role == .owner }
        // Legacy operator-trusted MAC mode has no Binding role.
        return details.authorization == nil && details.transport == .notification
    }
    var canQueryScene: Bool {
        active && sceneAuthorized && softwarePending == nil && !softwareIntentFault && !dashboard.loading && !authorizationBusy && !feedingReserved && !lifeBusy
    }
    var canQueryLife: Bool {
        active && softwarePending == nil && !softwareIntentFault && phase == .ready && details?.capabilities.contains(.device) == true &&
        !dashboard.loading && !authorizationBusy && !feedingReserved && !lifeBusy
    }
    var canFeed: Bool {
        feedingProximityAllowed && active && softwarePending == nil && !softwareIntentFault && phase == .ready && details?.capabilities.contains(.feeding) == true &&
        !dashboard.loading && !authorizationBusy && !feedingReserved && !lifeBusy
    }
    var bindingInfo: NOBindingV1.Info?
    var members: [NOBindingV1.Slot] = []
    var authorizationBusy = false
    var authorizationError: String?
    var autoReconnect = false
    var reconnectAttempt = 0
    var scanCompleted = false
    var active = true
    var canStart: Bool { active && !phase.busy && phase != .ready }
}

nonisolated enum NOSoftwareBlock: String, Sendable, Equatable {
    case disconnected, legacy, owner, identity, notAdvertised, inactive, wrongDevice, dashboard, authorization, feeding, busy
    var localizationKey: String { "software.block." + rawValue }
}


/// Hysteresis on connected RSSI, not an estimate of physical metres.
/// Three strong samples to enter; two weak samples to exit; stale samples fail closed.
nonisolated struct NOFeedingProximity: Sendable {
    private(set) var rssi: Int?
    private var samples: [Int] = []
    private var strong = 0
    private var weakCount = 0
    private var near = false
    private var last: ContinuousClock.Instant?
    mutating func ingest(_ value: Int?,now: ContinuousClock.Instant) {
        guard let value,(-127...0).contains(value) else { self = .init(); return }
        if let last,last.duration(to:now) > .seconds(5) { self = .init() }
        last = now; rssi = value
        samples.append(value)
        if samples.count > 5 { samples.removeFirst() }
        let sorted = samples.sorted()
        let median = sorted[sorted.count/2]
        strong = median >= -65 ? strong + 1 : 0
        weakCount = median <= -75 ? weakCount + 1 : 0
        if strong >= 3 { near = true; strong = 3 }
        if weakCount >= 2 { near = false; weakCount = 2 }
    }
    func isNear(now: ContinuousClock.Instant) -> Bool {
        guard let last, last.duration(to:now) <= .seconds(5) else { return false }
        return near
    }
}
