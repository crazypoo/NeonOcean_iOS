import Foundation
nonisolated enum NOEcologySettingsV1 {
    static let service = NODeviceContract.uuid("8d7e0070")
    static let control = NODeviceContract.uuid("8d7e0071")
    static let status = NODeviceContract.uuid("8d7e0072")
    enum Failure: Error, Sendable { case invalid, unconfirmed }
    struct Settings: Equatable, Sendable {
        var activity: UInt8
        var breeding: UInt8
        var competition: UInt8
        var revision: UInt32
        func encode() throws -> Data {
            guard activity < 3, breeding < 3, competition < 3, revision < UInt32.max else { throw Failure.invalid }
            return Data([1,1,activity,breeding,competition,UInt8(truncatingIfNeeded: revision),
                         UInt8(truncatingIfNeeded: revision >> 8), UInt8(truncatingIfNeeded: revision >> 16), UInt8(truncatingIfNeeded: revision >> 24)])
        }
    }
    struct Status: Equatable, Sendable {
        let requested: Settings
        let applied: Bool
        let mode: UInt8?
        let breedingEnabled: Bool
        let territoryEnabled: Bool
        let pairs: UInt16
        let broods: UInt16
        let births: UInt16
        let clashes: UInt16
    }
    static func decode(_ data: Data) throws -> Status {
        let b = Array(data)
        guard b.count == 20, b[0] == 1, b[1] < 3, b[2] < 3, b[3] < 3,
              b[8] < 2, b[9] < 3 || b[9] == 255, b[10] < 4, b[11] == 0 else { throw Failure.invalid }
        let revision = UInt32(b[4]) | UInt32(b[5]) << 8 | UInt32(b[6]) << 16 | UInt32(b[7]) << 24
        func count(_ i: Int) -> UInt16 { UInt16(b[i]) | UInt16(b[i+1]) << 8 }
        return Status(requested: .init(activity:b[1],breeding:b[2],competition:b[3],revision:revision),
                      applied:b[8] == 1, mode:b[9] == 255 ? nil : b[9], breedingEnabled:b[10]&1 != 0,
                      territoryEnabled:b[10]&2 != 0,pairs:count(12),broods:count(14),births:count(16),clashes:count(18))
    }
}
