import Foundation

/// Software OTA V1, separate from creature/scene data OTA.
nonisolated enum NOSoftwareV1 {
    static let service = NODeviceContract.uuid("8d7e0050")
    static let control = NODeviceContract.uuid("8d7e0051")
    static let status = NODeviceContract.uuid("8d7e0052")
    static let check = Data([1, 1])
    static let install = Data([1, 2])

    enum Phase: UInt8, Sendable {
        case idle = 0, checking, available, queued, installing, trial, installed, failed, rolledBack, upToDate
        var busy: Bool { self == .checking || self == .queued || self == .installing || self == .trial }
    }
    enum Failure: Error, Sendable { case invalidFrame, timeout, unconfirmed }
    struct Status: Equatable, Sendable {
        let phase: Phase
        let error: UInt8
        let currentBuild: UInt32
        let candidateBuild: UInt32
        let highestBuild: UInt32
        func confirms(build: UInt32) -> Bool {
            phase == .installed && currentBuild == build && error == 0
        }
    }
    static func decode(_ data: Data) throws -> Status {
        let b = Array(data)
        guard b.count == 16, b[0] == 1, b[3] == 0, b[2] <= 4,
              let phase = Phase(rawValue: b[1]) else { throw Failure.invalidFrame }
        func u32(_ index: Int) -> UInt32 {
            UInt32(b[index]) | (UInt32(b[index+1]) << 8) | (UInt32(b[index+2]) << 16) | (UInt32(b[index+3]) << 24)
        }
        let value = Status(phase: phase, error: b[2], currentBuild: u32(4), candidateBuild: u32(8), highestBuild: u32(12))
        guard phase != .available || (value.candidateBuild > value.currentBuild && value.candidateBuild > value.highestBuild),
              phase != .installed || (value.currentBuild > 0 && value.error == 0) else { throw Failure.invalidFrame }
        return value
    }
}
