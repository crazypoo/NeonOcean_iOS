import Foundation
import PToolsBluetooth

/// One in-flight request across Device/other future owners, bounded waiting queue.
/// Device and Scene share framing and one owner; service-specific status UUIDs and revisions remain separate.
@MainActor
final class NOTransactionLane {
    private typealias Failure = NOTransactionV1.Failure
    private let connection: PTBluetoothConnection
    private let writeLength: Int
    private let transport: NOAckTransport
    private var valid = true
    private var owner: UUID?
    private var waiters: [(UUID, CheckedContinuation<Void, Error>)] = []
    private var lastRequestID: UInt32 = 0
    private var mailbox: NOReplyMailbox?

    init(connection: PTBluetoothConnection, writeLength: Int, transport: NOAckTransport) {
        self.connection = connection
        self.writeLength = writeLength
        self.transport = transport
    }

    func invalidate() {
        valid = false
        mailbox?.finish(Failure.disconnected)
        let pending = waiters
        waiters.removeAll()
        for (_, waiter) in pending { waiter.resume(throwing: Failure.disconnected) }
    }

    private func acquire(_ token: UUID) async throws {
        try Task.checkCancellation()
        guard valid else { throw Failure.disconnected }
        if owner == nil { owner = token; return }
        guard waiters.count < 8 else { throw Failure.queueFull }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                if Task.isCancelled { c.resume(throwing: CancellationError()) }
                else { waiters.append((token, c)) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, let index = self.waiters.firstIndex(where: { $0.0 == token }) else { return }
                self.waiters.remove(at: index).1.resume(throwing: CancellationError())
            }
        }
    }

    private func release(_ token: UUID) {
        guard owner == token else { return }
        owner = nil
        if valid, !waiters.isEmpty {
            let (next, continuation) = waiters.removeFirst()
            owner = next
            continuation.resume()
        }
    }

    func query(_ command: NODeviceCommand) async throws -> Data {
        try await transact(payload: command.encoded(), endpoint: .device, expectedRevision: nil).bytes
    }

    func scene(_ command: NOSceneCommand) async throws -> NOTransactionReceipt {
        try await transact(payload: command.encoded(), endpoint: .scene, expectedRevision: command.expectedRevision)
    }

    private func transact(payload: Data, endpoint: NOTransactionEndpoint, expectedRevision: UInt32?) async throws -> NOTransactionReceipt {
        let token = UUID()
        try await acquire(token)
        defer { release(token) }
        try Task.checkCancellation()
        guard valid else { throw Failure.disconnected }
        var id = UInt32.random(in: 1...UInt32.max)
        while id == lastRequestID { id = UInt32.random(in: 1...UInt32.max) }
        lastRequestID = id
        return try await perform(payload: payload, id: id, endpoint: endpoint, expectedRevision: expectedRevision)
    }

    private func perform(payload: Data, id: UInt32, endpoint: NOTransactionEndpoint, expectedRevision: UInt32?) async throws -> NOTransactionReceipt {
        let p = endpoint.prefixes
        let service = PTBluetoothUUID(rawValue: NODeviceContract.uuid(p[0]))
        let control = PTBluetoothUUID(rawValue: NODeviceContract.uuid(p[1]))
        let data = PTBluetoothUUID(rawValue: NODeviceContract.uuid(p[2]))
        let status = PTBluetoothUUID(rawValue: NODeviceContract.uuid(p[3]))
        let limit = try NOTransactionV1.fragmentLimit(writeLength: writeLength)
        let subscription: PTBluetoothSubscription?
        do {
            subscription = transport == .notification ? try await connection.subscribe(service:service,characteristic:status,timeout:8) : nil
        } catch {
            invalidate()
            await connection.disconnect()
            throw error
        }
        let inbox = NOReplyMailbox(requestID: id)
        mailbox = inbox
        let reader = Task { @MainActor in
            guard let subscription else { return }
            do {
                for try await bytes in subscription.values {
                    guard !Task.isCancelled else { break }
                    inbox.receive(bytes)
                }
                inbox.finish(Failure.disconnected)
            } catch { inbox.finish(error) }
        }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(90))
        var stage = NOTransactionV1.Opcode.begin
        var acceptedBegin = false
        var completed = false
        do {
            try Task.checkCancellation()
            let begin = try await exchange(try NOTransactionV1.begin(id: id, length: payload.count), service: service, characteristic: control, status: status, inbox: inbox, deadline: deadline)
            let first = try NOTransactionV1.checkedAck(begin, id: id, offset: 0, revision: endpoint.fixedRevision)
            acceptedBegin = true
            stage = .data
            var offset = 0
            while offset < payload.count {
                let end = min(payload.count, offset + limit)
                let fragment = try NOTransactionV1.fragment(id: id, offset: offset, bytes: payload.subdata(in: offset..<end), writeLength: writeLength)
                let reply = try await exchange(fragment, service: service, characteristic: data, status: status, inbox: inbox, deadline: deadline)
                _ = try NOTransactionV1.checkedAck(reply, id: id, offset: end, revision: first.revision)
                offset = end
            }
            stage = .execute
            let result = try await exchange(try NOTransactionV1.execute(id: id), service: service, characteristic: control, status: status, inbox: inbox, deadline: deadline)
            let ack = try NOTransactionV1.checkedAck(result, id: id, revision: endpoint.fixedRevision)
            completed = true
            if endpoint == .scene {
                try NOSceneReceipt.check(ack.revision, expected: expectedRevision)
                if expectedRevision == nil && ack.revision != first.revision { throw NOSceneFailure.conflict }
            }
            stage = .readReply
            var assembly = try NOTransactionV1.Assembly(requestID: id, total: ack.offset)
            while !assembly.complete {
                let page = try await exchange(try NOTransactionV1.readReply(id: id, offset: assembly.bytes.count), service: service, characteristic: control, status: status, inbox: inbox, deadline: deadline)
                try assembly.append(page, revision: ack.revision)
            }
            if transport == .notification { try inbox.checkHealthy() }
            await subscription?.cancel()
            reader.cancel()
            mailbox = nil
            guard valid, await connection.currentInfo().state == .ready else { throw Failure.disconnected }
            try Task.checkCancellation()
            return .init(bytes: assembly.bytes, revision: ack.revision)
        } catch {
            // Explicit rejection before BEGIN did not reserve this request.
            // EXECUTE invalid/conflict/IO clears the server transfer in the pinned Device implementation.
            // Otherwise no blind resend or CANCEL after an ambiguous ACK. Disconnect and let partial
            // server state expire (60s). A fresh connection does not itself clear a Pi transfer.
            let rejected = error as? Failure
            var safelyRejected = false
            if let rejected, case .rejected(let status) = rejected {
                safelyRejected = (stage == .begin && !acceptedBegin) ||
                    (stage == .execute && (status == .invalid || status == .conflict || status == .io)) ||
                    completed
            }
            if !safelyRejected {
                invalidate()
                await connection.disconnect()
            }
            await subscription?.cancel()
            reader.cancel()
            mailbox = nil
            if endpoint == .scene, expectedRevision != nil, stage == .execute || stage == .readReply {
                if let rejected, case .rejected(let status) = rejected, stage == .execute {
                    if status == .conflict { throw NOSceneFailure.conflict }
                    if status == .invalid { throw error }
                }
                // An execute or subsequent reply failure may hide a durable commit.
                throw NOSceneFailure.uncertain
            }
            throw error
        }
    }

    private func exchange(_ frame: Data, service: PTBluetoothUUID, characteristic: PTBluetoothUUID,
                          status: PTBluetoothUUID, inbox: NOReplyMailbox, deadline: ContinuousClock.Instant) async throws -> NOTransactionV1.Reply {
        try Task.checkCancellation()
        guard valid else { throw Failure.disconnected }
        guard ContinuousClock().now < deadline else { throw Failure.timedOut }
        // Arm before the GATT write; Pi can notify before didWriteValueFor.
        if transport == .notification { try inbox.prepare() }
        try await connection.write(frame, service: service, characteristic: characteristic, withResponse: true, timeout: 5)
        try Task.checkCancellation()
        let remaining = ContinuousClock().now.duration(to: deadline)
        guard remaining > .zero else { throw Failure.timedOut }
        if transport == .readStatus {
            let raw = try await connection.read(service: service, characteristic: status, timeout: 5)
            try Task.checkCancellation()
            guard valid, ContinuousClock().now < deadline else { throw Failure.timedOut }
            guard NOTransactionV1.requestID(in: raw) == NOTransactionV1.requestID(in: frame) else { throw Failure.unexpectedReply }
            return try NOTransactionV1.decode(raw)
        }
        return try await inbox.next(timeout: min(.seconds(5), remaining))
    }
}

/// A single armed reply slot. Stale IDs cannot satisfy an active request.
/// Unexpected same-ID frames or overflow fail closed; no payloads logged.
@MainActor
private final class NOReplyMailbox {
    private let requestID: UInt32
    private var armed = false
    private var buffered: NOTransactionV1.Reply?
    private var terminal: Error?
    private var waiting: (UUID, CheckedContinuation<NOTransactionV1.Reply, Error>)?
    private var timer: Task<Void, Never>?

    init(requestID: UInt32) { self.requestID = requestID }

    func checkHealthy() throws {
        if let terminal { throw terminal }
        guard !armed,buffered == nil,waiting == nil else { throw NOTransactionV1.Failure.unexpectedReply }
    }

    func prepare() throws {
        if let terminal { throw terminal }
        guard !armed, waiting == nil, buffered == nil else { throw NOTransactionV1.Failure.unexpectedReply }
        armed = true
    }

    func receive(_ bytes: Data) {
        guard terminal == nil else { return }
        guard let id = NOTransactionV1.requestID(in: bytes) else {
            finish(NOTransactionV1.Failure.invalidFrame); return
        }
        guard id == requestID else { return }
        guard armed, buffered == nil else { finish(NOTransactionV1.Failure.unexpectedReply); return }
        do {
            let reply = try NOTransactionV1.decode(bytes)
            if let (_, c) = waiting {
                waiting = nil
                timer?.cancel(); timer = nil
                armed = false
                c.resume(returning: reply)
            } else { buffered = reply }
        } catch { finish(error) }
    }

    func next(timeout: Duration) async throws -> NOTransactionV1.Reply {
        try Task.checkCancellation()
        if let terminal { throw terminal }
        guard armed else { throw NOTransactionV1.Failure.unexpectedReply }
        if let buffered {
            self.buffered = nil; armed = false
            return buffered
        }
        let token = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                if Task.isCancelled { c.resume(throwing: CancellationError()); return }
                waiting = (token, c)
                timer = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: timeout) } catch { return }
                    guard let self, self.waiting?.0 == token else { return }
                    self.finish(NOTransactionV1.Failure.timedOut)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.waiting?.0 == token else { return }
                self.finish(CancellationError())
            }
        }
    }

    func finish(_ error: Error) {
        guard terminal == nil else { return }
        terminal = error
        timer?.cancel(); timer = nil
        buffered = nil; armed = false
        let c = waiting?.1
        waiting = nil
        c?.resume(throwing: error)
    }
}
