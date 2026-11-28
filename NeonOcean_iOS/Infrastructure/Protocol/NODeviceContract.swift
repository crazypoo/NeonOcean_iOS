import Foundation

/// CoreBluetooth characteristic property wire masks, independent of CBPeripheral instances.
/// See CBCharacteristicProperties: read=0x02, writeWithoutResponse=0x04, write=0x08, notify=0x10.
nonisolated struct NOCharacteristicDescription: Sendable, Equatable {
    let service: String
    let characteristic: String
    let properties: UInt32

    init(service: String, characteristic: String, properties: UInt32) {
        self.service = service.uppercased()
        self.characteristic = characteristic.uppercased()
        self.properties = properties
    }
}

nonisolated enum NODeviceContract {
    static let read: UInt32 = 0x02
    static let writeWithoutResponse: UInt32 = 0x04
    static let write: UInt32 = 0x08
    static let notify: UInt32 = 0x10

    struct Requirement: Sendable {
        let service: String
        let characteristic: String
        let properties: UInt32
    }

    enum Failure: Error, Equatable, Sendable {
        case feedingNotSupported
        case missingCharacteristic(String)
        case wrongProperties(String)
        case duplicateCharacteristic(String)
        case writeLengthTooSmall
        case disconnected
    }

    static func uuid(_ prefix: String) -> String { prefix + NOProtocolV1.suffix }

    static func requirements(for capabilities: NOProtocolV1.Capabilities) -> [Requirement] {
        let statusProperties = capabilities.contains(.binding) ? read : read | notify
        var result = [
            Requirement(service: NOProtocolV1.feedingService, characteristic: NOProtocolV1.feedingControl, properties: write),
            Requirement(service: NOProtocolV1.feedingService, characteristic: NOProtocolV1.feedingStream, properties: writeWithoutResponse),
            Requirement(service: NOProtocolV1.feedingService, characteristic: NOProtocolV1.feedingStatus, properties: statusProperties),
            Requirement(service: NOProtocolV1.feedingService, characteristic: NOProtocolV1.deviceInfo, properties: read)
        ]
        for (bit, prefixes) in [
            (NOProtocolV1.Capabilities.ota, ["8d7e0010", "8d7e0011", "8d7e0012", "8d7e0013"]),
            (.scene, ["8d7e0020", "8d7e0021", "8d7e0022", "8d7e0023"]),
            (.device, ["8d7e0030", "8d7e0031", "8d7e0032", "8d7e0033"])
        ] where capabilities.contains(bit) {
            result.append(Requirement(service: uuid(prefixes[0]), characteristic: uuid(prefixes[1]), properties: write))
            result.append(Requirement(service: uuid(prefixes[0]), characteristic: uuid(prefixes[2]), properties: write))
            result.append(Requirement(service: uuid(prefixes[0]), characteristic: uuid(prefixes[3]), properties: statusProperties))
        }
        if capabilities.contains(.software) && capabilities.contains(.binding) {
            result.append(Requirement(service:NOSoftwareV1.service,characteristic:NOSoftwareV1.control,properties:write))
            result.append(Requirement(service:NOSoftwareV1.service,characteristic:NOSoftwareV1.status,properties:read))
        }
        if capabilities.contains([.binding,.graphics]) {
            result.append(Requirement(service:NOGraphicsV1.service,characteristic:NOGraphicsV1.control,properties:write))
            result.append(Requirement(service:NOGraphicsV1.service,characteristic:NOGraphicsV1.status,properties:read))
        }
        if capabilities.contains([.binding,.ecology]) {
            result.append(Requirement(service:NOEcologySettingsV1.service,characteristic:NOEcologySettingsV1.control,properties:write))
            result.append(Requirement(service:NOEcologySettingsV1.service,characteristic:NOEcologySettingsV1.status,properties:read))
        }
        return result
    }

    static func validateBinding(_ characteristics: [NOCharacteristicDescription]) throws {
        try validate([
            Requirement(service: NOBindingV1.service, characteristic: NOBindingV1.info, properties: read),
            Requirement(service: NOBindingV1.service, characteristic: NOBindingV1.control, properties: write),
            Requirement(service: NOBindingV1.service, characteristic: NOBindingV1.status, properties: read),
            Requirement(service: NOBindingV1.service, characteristic: NOBindingV1.members, properties: read)
        ], in: characteristics)
    }

    static func validateInfo(_ characteristics: [NOCharacteristicDescription]) throws {
        try validate([Requirement(service: NOProtocolV1.feedingService, characteristic: NOProtocolV1.deviceInfo, properties: read)], in: characteristics)
    }

    static func validate(capabilities: NOProtocolV1.Capabilities, characteristics: [NOCharacteristicDescription], responseLength: Int, streamLength: Int) throws {
        guard capabilities.contains(.feeding) else { throw Failure.feedingNotSupported }
        try validate(requirements(for: capabilities), in: characteristics)
        // Feeding END/STREAM require 14 bytes. OTA SELECT_CATALOG is exactly 20 bytes.
        guard responseLength >= (capabilities.contains(.ota) ? 20 : 14), streamLength >= 14 else {
            throw Failure.writeLengthTooSmall
        }
    }

    private static func validate(_ requirements: [Requirement], in characteristics: [NOCharacteristicDescription]) throws {
        for requirement in requirements {
            let matches = characteristics.filter {
                $0.service == requirement.service.uppercased() && $0.characteristic == requirement.characteristic.uppercased()
            }
            guard !matches.isEmpty else { throw Failure.missingCharacteristic(requirement.characteristic) }
            guard matches.count == 1 else { throw Failure.duplicateCharacteristic(requirement.characteristic) }
            guard matches[0].properties & requirement.properties == requirement.properties else {
                throw Failure.wrongProperties(requirement.characteristic)
            }
        }
    }
}
