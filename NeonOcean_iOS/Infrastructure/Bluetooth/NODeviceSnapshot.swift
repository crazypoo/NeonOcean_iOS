import Foundation
import PToolsBluetooth

nonisolated enum NODevicePhase: String, Sendable {
    case idle, scanning, connecting, verifying, ready, stopping, failed
    var busy: Bool { self == .scanning || self == .connecting || self == .verifying || self == .stopping }
}

nonisolated struct NORememberedDevice: Codable, Equatable, Sendable {
    let identifier: UUID
    let name: String
}

nonisolated struct NODeviceDetails: Sendable, Equatable {
    let identifier: UUID
    let name: String
    let capabilities: NOProtocolV1.Capabilities
    let responseLength: Int
    let streamLength: Int
    let characteristicCount: Int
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
    var scanCompleted = false
    var active = true
    var canStart: Bool { active && !phase.busy && phase != .ready }
}
