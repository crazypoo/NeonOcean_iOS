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
    var modeSupported = false
    var balanceSupported = false
    var lifetimeSupported = false
    var familySupported = false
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
    var feedingProximityAllowed: Bool { proximity.permits(lanOnly:lanOnly,hybrid:lanReadActive,now:ContinuousClock().now) }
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
    var canQueryMode: Bool { canQueryEcology && details?.modeSupported == true }
    var canQueryBalance: Bool { canQueryEcology && details?.balanceSupported == true }
    var canQueryLifetime: Bool { canQueryEcology && details?.lifetimeSupported == true }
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
    var resourceBlockKey: String? {
        guard phase == .ready,let details else { return "ota.block.disconnected" }
        if details.capabilities.contains(.binding),details.authorization?.role != .owner { return "ota.block.owner" }
        guard resourceAuthorized else { return "ota.block.unsupported" }
        if lanOnly { return "ota.block.bluetooth" }
        if !active { return "ota.block.inactive" }
        if softwarePending != nil || softwareIntentFault { return "ota.block.software" }
        if dashboard.loading || authorizationBusy || feedingReserved || lifeBusy { return "ota.block.busy" }
        return nil
    }
    var canQueryResource: Bool { resourceBlockKey == nil }
    var canQuerySoftware: Bool {
        softwareQueryBlock == nil
    }
    var sceneAuthorized: Bool {
        guard phase == .ready, let details, details.capabilities.contains(.scene) else { return false }
        if details.capabilities.contains(.binding) { return details.authorization?.role == .owner }
        // Legacy operator-trusted MAC mode has no Binding role.
        return details.authorization == nil && details.transport == .notification
    }
    var worldsSupported: Bool {
        bootstrapSupported && ["world_list","world_preview","world_create","world_switch"].allSatisfy { dashboard.info?.capabilities.contains($0)==true }
    }
    var bootstrapSupported: Bool {
        sceneAuthorized && details?.authorization?.role == .owner && details?.stableID != nil && dashboard.info?.capabilities.contains("bootstrap_status") == true && dashboard.info?.capabilities.contains("bootstrap_preview") == true && dashboard.info?.capabilities.contains("bootstrap_confirm") == true
    }
    var canQueryScene: Bool {
        active && sceneAuthorized && softwarePending == nil && !softwareIntentFault && !dashboard.loading && !authorizationBusy && !feedingReserved && !lifeBusy
    }
    var canQueryLife: Bool {
        active && softwarePending == nil && !softwareIntentFault && phase == .ready && details?.capabilities.contains(.device) == true &&
        !dashboard.loading && !authorizationBusy && !feedingReserved && !lifeBusy
    }
    var familyFeedingAllowed: Bool {
        guard details?.familySupported == true,let auth = details?.authorization,auth.role == .member else { return true }
        return family.count == 4 && (1...4).contains(auth.slot) && family[Int(auth.slot)-1] == 2
    }
    var canFeed: Bool {
        !(dashboard.info?.capabilities.contains("bootstrap_status") == true && dashboard.status?.available != true) && familyFeedingAllowed && feedingProximityAllowed && active && softwarePending == nil && !softwareIntentFault && phase == .ready && details?.capabilities.contains(.feeding) == true &&
        !dashboard.loading && !authorizationBusy && !feedingReserved && !lifeBusy
    }
    var bindingInfo: NOBindingV1.Info?
    var members: [NOBindingV1.Slot] = []
    var family: [UInt8] = []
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
