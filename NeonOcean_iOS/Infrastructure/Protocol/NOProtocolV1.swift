import Foundation

/// Raspberry BLE wire contract pinned in docs/RASPBERRY_PROTOCOL_PARITY_MATRIX.md.
/// Value-only definitions: no device connection or simulated transport.
nonisolated enum NOProtocolV1 {
    static let version: UInt8 = 1
    static let suffix = "-6b5a-4c99-a110-4e454f4e0001"
    static let feedingService = "8d7e0001" + suffix
    static let feedingControl = "8d7e0002" + suffix
    static let feedingStream = "8d7e0003" + suffix
    static let feedingStatus = "8d7e0004" + suffix
    static let deviceInfo = "8d7e0005" + suffix
    static let otaService = "8d7e0010" + suffix
    static let sceneService = "8d7e0020" + suffix
    static let deviceService = "8d7e0030" + suffix

    struct Capabilities: OptionSet, Sendable {
        let rawValue: UInt8
        static let feeding = Self(rawValue: 1)
        static let ota = Self(rawValue: 2)
        static let scene = Self(rawValue: 4)
        static let device = Self(rawValue: 8)
        static let binding = Self(rawValue: 16)
        static let software = Self(rawValue: 32)
        static let graphics = Self(rawValue: 64)
        static let ecology = Self(rawValue: 128)
    }

    enum DecodeError: Error, Equatable, Sendable {
        case invalidLength, unsupportedVersion(UInt8)
    }

    static func decodeInfo(_ data: Data) throws -> Capabilities {
        let bytes = Array(data)
        guard bytes.count == 2 else { throw DecodeError.invalidLength }
        guard bytes[0] == version else { throw DecodeError.unsupportedVersion(bytes[0]) }
        return Capabilities(rawValue: bytes[1])
    }
}
