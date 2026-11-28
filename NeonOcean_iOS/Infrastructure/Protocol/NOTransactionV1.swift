import Foundation

/// Shared Scene/Device V1 framing. Device uses revision zero and read-only JSON commands.
nonisolated enum NOTransactionV1 {
    static let maxCommand = 16_384
    static let maxReply = 65_535
    static let maxPage = 10
    enum Opcode: UInt8, Sendable {
        case begin = 32, data = 33, execute = 34, cancel = 35, readReply = 36
        case ack = 160, replyPage = 161
    }
    enum Status: UInt8, Sendable {
        case ok = 0, invalid = 1, conflict = 2, busy = 3, offset = 4, io = 5
    }
    enum Failure: Error, Equatable, Sendable {
        case invalidFrame, invalidRequest, invalidLength, invalidOffset, invalidRevision, unexpectedReply
        case rejected(Status), timedOut, disconnected, queueFull, unsupported, invalidModel
    }
    struct Ack: Equatable, Sendable {
        let requestID: UInt32
        let status: Status
        let offset: Int
        let revision: UInt32
    }
    struct Page: Equatable, Sendable {
        let requestID: UInt32
        let total: Int
        let offset: Int
        let bytes: Data
    }
    enum Reply: Equatable, Sendable { case ack(Ack), page(Page) }

    static func append16(_ value: Int, to bytes: inout [UInt8]) {
        bytes.append(UInt8(truncatingIfNeeded: value))
        bytes.append(UInt8(truncatingIfNeeded: value >> 8))
    }
    static func append32(_ value: UInt32, to bytes: inout [UInt8]) {
        for shift in stride(from: 0, to: 32, by: 8) {
            bytes.append(UInt8(truncatingIfNeeded: value >> shift))
        }
    }
    static func read16(_ bytes: [UInt8], _ offset: Int) -> Int {
        Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
    }
    static func read32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8) |
        (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
    }
    static func requestID(in data: Data) -> UInt32? {
        let bytes = Array(data)
        guard bytes.count >= 6 else { return nil }
        return read32(bytes, 2)
    }
    static func header(_ opcode: Opcode, _ id: UInt32) throws -> [UInt8] {
        guard id != 0 else { throw Failure.invalidRequest }
        var bytes: [UInt8] = [1, opcode.rawValue]
        append32(id, to: &bytes)
        return bytes
    }
    static func begin(id: UInt32, length: Int) throws -> Data {
        guard (1...maxCommand).contains(length) else { throw Failure.invalidLength }
        var bytes = try header(.begin, id)
        append16(length, to: &bytes)
        return Data(bytes)
    }
    static func fragmentLimit(writeLength: Int) throws -> Int {
        guard writeLength >= 9 else { throw Failure.invalidLength }
        return min(172, writeLength - 8)
    }
    static func fragment(id: UInt32, offset: Int, bytes data: Data, writeLength: Int) throws -> Data {
        let limit = try fragmentLimit(writeLength: writeLength)
        guard (0..<maxCommand).contains(offset), !data.isEmpty, data.count <= limit,
              data.count <= maxCommand - offset else { throw Failure.invalidLength }
        var bytes = try header(.data, id)
        append16(offset, to: &bytes)
        bytes.append(contentsOf: data)
        return Data(bytes)
    }
    static func execute(id: UInt32) throws -> Data { Data(try header(.execute, id)) }
    static func cancel(id: UInt32) throws -> Data { Data(try header(.cancel, id)) }
    static func readReply(id: UInt32, offset: Int) throws -> Data {
        guard (0...maxReply).contains(offset) else { throw Failure.invalidOffset }
        var bytes = try header(.readReply, id)
        append16(offset, to: &bytes)
        return Data(bytes)
    }
    static func decode(_ data: Data) throws -> Reply {
        let b = Array(data)
        guard b.count >= 6, b[0] == 1, let op = Opcode(rawValue: b[1]) else { throw Failure.invalidFrame }
        let id = read32(b, 2)
        guard id != 0 else { throw Failure.invalidRequest }
        switch op {
        case .ack:
            guard b.count == 13, let status = Status(rawValue: b[6]) else { throw Failure.invalidFrame }
            return .ack(.init(requestID: id, status: status, offset: read16(b, 7), revision: read32(b, 9)))
        case .replyPage:
            guard (11...20).contains(b.count) else { throw Failure.invalidFrame }
            let total = read16(b, 6), offset = read16(b, 8), count = b.count - 10
            guard total > 0, offset < total, count == min(maxPage, total - offset) else { throw Failure.invalidOffset }
            return .page(.init(requestID: id, total: total, offset: offset, bytes: Data(b.dropFirst(10))))
        default: throw Failure.unexpectedReply
        }
    }
    static func checkedAck(_ reply: Reply, id: UInt32, offset: Int? = nil, revision: UInt32? = 0) throws -> Ack {
        guard case .ack(let ack) = reply, ack.requestID == id else { throw Failure.unexpectedReply }
        if let revision, ack.revision != revision { throw Failure.invalidRevision }
        guard ack.status == .ok else { throw Failure.rejected(ack.status) }
        if let offset, ack.offset != offset { throw Failure.invalidOffset }
        return ack
    }
    struct Assembly: Sendable {
        let requestID: UInt32
        let total: Int
        private(set) var bytes = Data()
        init(requestID: UInt32, total: Int) throws {
            guard requestID != 0, (1...NOTransactionV1.maxReply).contains(total) else { throw Failure.invalidLength }
            self.requestID = requestID
            self.total = total
        }
        var complete: Bool { bytes.count == total }
        mutating func append(_ reply: Reply, revision: UInt32 = 0) throws {
            if case .ack(let ack) = reply, ack.requestID == requestID {
                if ack.revision != revision { throw Failure.invalidRevision }
                if ack.status != .ok { throw Failure.rejected(ack.status) }
            }
            guard case .page(let page) = reply, page.requestID == requestID else { throw Failure.unexpectedReply }
            guard !complete, page.total == total, page.offset == bytes.count,
                  page.bytes.count == min(NOTransactionV1.maxPage, total - bytes.count) else { throw Failure.invalidOffset }
            bytes.append(page.bytes)
        }
    }
}
