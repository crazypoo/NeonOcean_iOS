import Foundation

nonisolated enum NOGraphicsV1 {
    static let service = NODeviceContract.uuid("8d7e0060")
    static let control = NODeviceContract.uuid("8d7e0061")
    static let status = NODeviceContract.uuid("8d7e0062")
    static let resolutions = ["480 × 270", "640 × 360", "960 × 540", "1280 × 720"]
    enum Failure: Error, Sendable { case invalid, unconfirmed }
    struct Settings: Equatable, Sendable {
        var quality: UInt8
        var atlas: Bool
        var dynamic: Bool
        var resolution: UInt8
        var revision: UInt32
        func encode() throws -> Data {
            guard quality < 4, resolution < 4, revision < UInt32.max else { throw Failure.invalid }
            return Data([1,1,quality,(atlas ? 1 : 0) | (dynamic ? 2 : 0),resolution,
                         UInt8(truncatingIfNeeded: revision), UInt8(truncatingIfNeeded: revision >> 8),
                         UInt8(truncatingIfNeeded: revision >> 16), UInt8(truncatingIfNeeded: revision >> 24)])
        }
    }
    struct Status: Equatable, Sendable {
        let requested: Settings
        let actualQuality: UInt8?
        let actualAtlas: Bool
        let actualDynamic: Bool
        let actualScaleEighths: UInt8?
        let thermal: UInt8
        let applied: Bool
        let temperature: Double?
        let fps: Double
    }
    static func decode(_ data: Data) throws -> Status {
        let b = Array(data)
        guard b.count == 18, b[0] == 1, b[1] < 4, b[2] < 4, b[3] < 4,
              b[8] == 255 || (1...3).contains(b[8]), b[9] < 4,
              b[10] == 255 || (3...8).contains(b[10]), b[11] < 3, b[12] < 2, b[17] == 0 else { throw Failure.invalid }
        let revision = UInt32(b[4]) | UInt32(b[5]) << 8 | UInt32(b[6]) << 16 | UInt32(b[7]) << 24
        let temp = Int16(bitPattern: UInt16(b[13]) | UInt16(b[14]) << 8)
        let fps = UInt16(b[15]) | UInt16(b[16]) << 8
        return Status(requested: Settings(quality:b[1], atlas:b[2]&1 != 0, dynamic:b[2]&2 != 0,resolution:b[3],revision:revision),
                      actualQuality:b[8] == 255 ? nil : b[8], actualAtlas:b[9]&1 != 0, actualDynamic:b[9]&2 != 0,
                      actualScaleEighths:b[10] == 255 ? nil : b[10], thermal:b[11], applied:b[12] == 1,
                      temperature:temp == Int16.min ? nil : Double(temp)/10, fps:Double(fps)/10)
    }
}
