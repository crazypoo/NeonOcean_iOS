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
    var softwareAuthorized: Bool {
        phase == .ready && details?.capabilities.contains([.binding,.software]) == true &&
        details?.authorization?.role == .owner && details?.stableID != nil && details?.transport == .readStatus
    }
    var resourceAuthorized: Bool {
        guard phase == .ready,let details,details.capabilities.contains(.ota) else { return false }
        if details.capabilities.contains(.binding) { return details.authorization?.role == .owner }
        return details.authorization == nil && details.transport == .notification
    }
    var canQueryResource: Bool {
        active && resourceAuthorized && softwarePending == nil && !softwareIntentFault && !dashboard.loading && !authorizationBusy && !feedingReserved && !lifeBusy
    }
    var canQuerySoftware: Bool {
        active && softwareAuthorized && !dashboard.loading && !authorizationBusy && !feedingReserved && !lifeBusy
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
        active && softwarePending == nil && !softwareIntentFault && phase == .ready && details?.capabilities.contains(.feeding) == true &&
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
