import Foundation
import PToolsBluetooth
import PooToolsMotion

/// Foreground, explicit user-initiated hardware probes. No mock or auto-pairing.
@MainActor
final class NOHardwareSession {
    private let central = PTBluetoothCentral()
    private let motion = PTDeviceMotionSession()

    func scan() async -> AsyncThrowingStream<PTDiscoveredPeripheral, Error> {
        await central.scanResults(policy: .init(serviceUUIDs: [.init(rawValue: NOProtocolV1.feedingService)], timeout: 8))
    }

    func startMotion() throws -> AsyncThrowingStream<PTDeviceMotionSample, Error> {
        try motion.start(configuration: .init(sampleRate: 60, calibrateOnFirstSample: true, stopInBackground: true))
    }

    func stopMotion() { motion.stop() }
}
