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
    var ecologyStatus: NOEcologySettingsV1.Status?
    var ecologyError: String?
    var canManageEcology: Bool {
        active && phase == .ready && details?.authorization?.role == .owner && details?.capabilities.contains(.ecology) == true &&
        !dashboard.loading && !authorizationBusy && !feedingReserved && !lifeBusy && softwareExpectedBuild == nil
    }
    var graphicsStatus: NOGraphicsV1.Status?
    var graphicsError: String?
    var canManageGraphics: Bool {
        active && phase == .ready && details?.authorization?.role == .owner && details?.capabilities.contains(.graphics) == true &&
        !dashboard.loading && !authorizationBusy && !feedingReserved && !lifeBusy && softwareExpectedBuild == nil
    }
    var softwareStatus: NOSoftwareV1.Status?
    var softwareError: String?
    var softwareExpectedBuild: UInt32?
    var softwareBusy = false
    var canManageSoftware: Bool {
        active && phase == .ready && details?.authorization?.role == .owner && details?.capabilities.contains(.software) == true &&
        !dashboard.loading && !authorizationBusy && !feedingReserved && !lifeBusy && !softwareBusy
    }
    var connectionGeneration: UUID?
    var canQueryLife: Bool {
        active && phase == .ready && details?.capabilities.contains(.device) == true &&
        !dashboard.loading && !authorizationBusy && !feedingReserved && !lifeBusy && softwareExpectedBuild == nil
    }
    var canFeed: Bool {
        active && phase == .ready && details?.capabilities.contains(.feeding) == true &&
        !dashboard.loading && !authorizationBusy && !feedingReserved && !lifeBusy && softwareExpectedBuild == nil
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
