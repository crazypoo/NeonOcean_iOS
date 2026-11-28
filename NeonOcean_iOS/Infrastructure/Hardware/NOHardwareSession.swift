import Foundation
import PooToolsMotion

/// Foreground phone motion only. BLE is owned exclusively by NODeviceSession.
@MainActor
final class NOHardwareSession {
    private let motion = PTDeviceMotionSession()

    func startMotion() throws -> AsyncThrowingStream<PTDeviceMotionSample, Error> {
        try motion.start(configuration: .init(sampleRate: 60, calibrateOnFirstSample: true, stopInBackground: true))
    }

    func stopMotion() { motion.stop() }
}
