import Foundation
import CryptoKit
import Security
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
    private let lanSupported: Bool
    private let lanWriteSupported: Bool
    private let lanResourceSupported: Bool
    private let lanSettingsSupported: Bool
    private let independentSupported: Bool
    private let eventsSupported: Bool
    private var detached = false
    private var discoveredEndpoint: (host:String,port:Int)?
    private let routeChanged: @MainActor (Bool) -> Void
    private var lan: NOLANClient?
    private var lanExpiry: Date = .distantPast
    private var retryLANAfter: Date = .distantPast
    private var owner: UUID?
    private var waiters: [(UUID, CheckedContinuation<Void, Error>)] = []
    private var lastRequestID: UInt32 = 0
    private var mailbox: NOReplyMailbox?

    init(connection: PTBluetoothConnection, writeLength: Int, transport: NOAckTransport, lanSupported: Bool = false, lanWriteSupported: Bool = false, lanResourceSupported: Bool = false, lanSettingsSupported: Bool = false, independentSupported: Bool = false, eventsSupported: Bool = false, routeChanged: @escaping @MainActor (Bool) -> Void = { _ in }) {
        self.lanSupported = lanSupported
        self.lanWriteSupported = lanWriteSupported
        self.lanResourceSupported = lanResourceSupported
        self.lanSettingsSupported = lanSettingsSupported
        self.independentSupported = independentSupported
        self.eventsSupported = eventsSupported
        self.routeChanged = routeChanged
        self.connection = connection
        self.writeLength = writeLength
        self.transport = transport
    }

    func invalidate() {
        valid = false
        lan?.close(); lan = nil
        routeChanged(false)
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

    var supportsLAN: Bool { lanSupported && valid }
    var canDetach: Bool { valid && independentSupported && lan != nil && Date.now < lanExpiry }
    func detachBLE() -> Bool {
        guard canDetach else { return false }
        detached = true
        return true
    }
    private func sessionReady() async -> Bool {
        if !valid { return false }
        if detached { return canDetach }
        return await connection.currentInfo().state == .ready
    }
    func updateBonjour(host: String?,port: Int?) {
        guard let host,let port,(1...65535).contains(port),host.lowercased().hasSuffix(".local.") || host.lowercased().hasSuffix(".local") else {
            discoveredEndpoint = nil; return
        }
        discoveredEndpoint = (host,port)
    }
    func eventSocket() -> URLSessionWebSocketTask? {
        guard eventsSupported,valid,Date.now < lanExpiry else { return nil }
        return lan?.eventSocket()
    }
    private func openLAN() async throws -> NOLANClient {
        if let lan,Date.now < lanExpiry { return lan }
        guard !detached else { throw Failure.disconnected }
        lan?.close(); lan = nil
        let bytes = try await connection.read(service:.init(rawValue:NOLANTicket.service),
            characteristic:.init(rawValue:independentSupported ? NOLANTicket.sessionCharacteristic : NOLANTicket.characteristic),timeout:5)
        let ticket = try NOLANTicket.decode(bytes)
        guard valid else { throw Failure.disconnected }
        let client = NOLANClient(ticket:ticket)
        lan = client
        lanExpiry = Date.now.addingTimeInterval(540)
        return client
    }

    // DNS-SD is only a routing hint. Preserve the BLE pin and token, and retry
    // through a new address only for reads. Never resend a mutation here.
    private func lanRead(_ payload: Data,endpoint: String) async throws -> NOTransactionReceipt {
        let client = try await openLAN()
        do { return try await client.read(payload,endpoint:endpoint) }
        catch {
            try Task.checkCancellation()
            guard valid,let hint = discoveredEndpoint,!client.matches(host:hint.host,port:hint.port) else { throw error }
            let replacement = client.retarget(host:hint.host,port:hint.port)
            do {
                let result = try await replacement.read(payload,endpoint:endpoint)
                guard valid else { throw Failure.disconnected }
                client.close(); lan = replacement
                return result
            } catch { replacement.close(); throw error }
        }
    }

    // A cheap info probe, never falls back to BLE business traffic.
    // The session holds the same exclusive business reservation during this call.
    func probeLAN(force:Bool=false) async {
        guard supportsLAN,(force || Date.now >= retryLANAfter),owner == nil else { return }
        let token = UUID()
        do { try await acquire(token) } catch { return }
        defer { release(token) }
        do {
            let result = try await lanRead(NODeviceCommand.info.encoded(),endpoint:"device")
            try Task.checkCancellation()
            guard valid,result.revision == 0,await sessionReady() else { throw Failure.disconnected }
            try Task.checkCancellation()
            retryLANAfter = .distantPast
            routeChanged(true)
        } catch {
            // Background cancellation isn't evidence of a broken route.
            guard !Task.isCancelled,valid else { return }
            lan?.close(); lan = nil
            retryLANAfter = Date.now.addingTimeInterval(30)
            routeChanged(false)
        }
    }

    // Media discovery is LAN-only; never fall back to BLE or retry a media mutation.
    func liveCapabilities() async throws -> NOLiveCapabilitiesV1 {
        try NOLiveCapabilitiesV1.decode(await liveRequest(Data(#"{"op":"capabilities","version":1}"#.utf8)))
    }

    func liveRequest(_ payload: Data) async throws -> Data {
        guard !payload.isEmpty, payload.count <= 16384 else { throw Failure.invalidFrame }
        guard valid, supportsLAN else { throw Failure.unsupported }
        let token = UUID()
        try await acquire(token)
        defer { release(token) }
        try Task.checkCancellation()
        // A 540s local ticket lifetime must not interrupt an authorized long
        // viewing session. Renew through the existing BLE ticket characteristic
        // before sending the next request; never replay an already sent request.
        // Detached LAN-only sessions cannot obtain a new ticket.
        let client = try await openLAN()
        try Task.checkCancellation()
        guard valid, lan === client, Date.now < lanExpiry else { throw Failure.disconnected }
        let receipt = try await client.read(payload, endpoint: "live")
        try Task.checkCancellation()
        guard valid, lan === client, Date.now < lanExpiry, receipt.revision == 0, await sessionReady() else { throw Failure.disconnected }
        try Task.checkCancellation()
        guard valid, lan === client, Date.now < lanExpiry else { throw Failure.disconnected }
        return receipt.bytes
    }

    var canUseLANSettings: Bool {
        valid && lanSettingsSupported && lan != nil && Date.now < lanExpiry
    }

    // Callers already reserve the life lane and keep the same revision/read-back policy.
    // A failed SET is never automatically resent on BLE.
    func settings(kind: String,frame: Data? = nil) async throws -> Data {
        guard canUseLANSettings,let lan else { throw Failure.unsupported }
        do {
            let value = try await lan.settings(kind:kind,frame:frame)
            guard valid,await sessionReady() else { throw Failure.disconnected }
            return value
        } catch {
            lan.close(); self.lan = nil
            retryLANAfter = Date.now.addingTimeInterval(30)
            routeChanged(false)
            throw error
        }
    }

    var canUploadResourceOverLAN: Bool {
        valid && lanResourceSupported && lan != nil && Date.now < lanExpiry
    }

    // NODeviceSession reserves the same life lane for the whole resource transfer.
    func uploadResourceChunk(id: UInt32,offset: Int,bytes: Data) async throws -> Data {
        guard canUploadResourceOverLAN,let lan,offset >= 0,offset <= Int(UInt32.max),
              !bytes.isEmpty,bytes.count <= 65536 else { throw Failure.unsupported }
        do {
            let result = try await lan.resourceChunk(id:id,offset:offset,bytes:bytes)
            guard valid,await sessionReady() else { throw Failure.disconnected }
            return result
        } catch {
            lan.close(); self.lan = nil
            retryLANAfter = Date.now.addingTimeInterval(30)
            routeChanged(false)
            throw error
        }
    }

    func query(_ command: NODeviceCommand) async throws -> Data {
        try await transact(payload: command.encoded(), endpoint: .device, expectedRevision: nil, readOnly: true).bytes
    }

    func scene(_ command: NOSceneCommand, world:NOPopulationWorld?=nil) async throws -> NOTransactionReceipt {
        var payload=try command.encoded()
        if let world {
            guard world.valid,command.expectedRevision != nil,
                  var object=try JSONSerialization.jsonObject(with:payload) as? [String:Any] else { throw NOSceneFailure.invalid }
            object["worldId"]=world.id; object["worldEpoch"]=world.epoch
            payload=try JSONSerialization.data(withJSONObject:object,options:.sortedKeys)
        }
        return try await transact(payload:payload, endpoint:.scene, expectedRevision:command.expectedRevision, readOnly:!command.isMutation, forceBLE:command.requiresBLE)
    }

    private func transact(payload: Data, endpoint: NOTransactionEndpoint, expectedRevision: UInt32?, readOnly: Bool, forceBLE:Bool=false) async throws -> NOTransactionReceipt {
        let token = UUID()
        try await acquire(token)
        defer { release(token) }
        try Task.checkCancellation()
        guard valid else { throw Failure.disconnected }
        // Mutations only use a previously verified, explicitly negotiated LAN route.
        // Once a write is attempted, its outcome can be ambiguous: never replay on BLE.
        if !forceBLE,!readOnly,endpoint == .scene,lanWriteSupported,let lan,Date.now < lanExpiry {
            do {
                let receipt = try await lan.writeScene(payload)
                guard valid,await sessionReady() else { throw Failure.disconnected }
                try NOSceneReceipt.check(receipt.revision,expected:expectedRevision)
                routeChanged(true)
                return receipt
            } catch {
                lan.close(); self.lan = nil
                retryLANAfter = Date.now.addingTimeInterval(30)
                routeChanged(false)
                throw NOSceneFailure.uncertain
            }
        }
        // Only allowlisted reads may transparently fall back.
        if !forceBLE,readOnly,lanSupported,Date.now >= retryLANAfter {
            do {
                let receipt = try await lanRead(payload,endpoint:endpoint == .device ? "device" : "scene")
                try Task.checkCancellation()
                guard valid, await sessionReady() else { throw Failure.disconnected }
                if endpoint == .device && receipt.revision != 0 { throw Failure.invalidRevision }
                routeChanged(true)
                return receipt
            } catch {
                lan?.close(); lan = nil
                retryLANAfter = Date.now.addingTimeInterval(30)
                routeChanged(false)
                try Task.checkCancellation()
                guard valid, await sessionReady() else { throw Failure.disconnected }
            }
        }
        guard !detached else { throw Failure.disconnected }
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
            guard valid, await sessionReady() else { throw Failure.disconnected }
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


/// The authenticated BLE ticket pins an ephemeral TLS certificate and a short-lived bearer.
nonisolated struct NOLANTicket: Sendable {
    static let service = "8d7e0080" + NOProtocolV1.suffix
    static let characteristic = "8d7e0081" + NOProtocolV1.suffix
    static let writeCharacteristic = "8d7e0082" + NOProtocolV1.suffix
    static let resourceCharacteristic = "8d7e0083" + NOProtocolV1.suffix
    static let settingsCharacteristic = "8d7e0084" + NOProtocolV1.suffix
    static let sessionCharacteristic = "8d7e0085" + NOProtocolV1.suffix
    static let eventsCharacteristic = "8d7e0086" + NOProtocolV1.suffix
    let host: String
    let port: Int
    let pin: Data
    let token: String

    static func decode(_ raw: Data) throws -> Self {
        let b = Array(raw)
        guard b.count == 71,b[0] == 1 else { throw NOTransactionV1.Failure.invalidFrame }
        let port = Int(b[5]) * 256 + Int(b[6])
        guard port > 0,b[1] != 0,b[1] != 127,b[1] < 224 else { throw NOTransactionV1.Failure.invalidFrame }
        let host = b[1...4].map(String.init).joined(separator:".")
        let token = b[39...70].map { String(format:"%02x",$0) }.joined()
        return .init(host:host,port:port,pin:Data(b[7...38]),token:token)
    }
}

nonisolated private final class NOLANPinDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let pin: Data
    init(pin: Data) { self.pin = pin }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let certificate = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
              Data(SHA256.hash(data:SecCertificateCopyData(certificate) as Data)) == pin else {
            completionHandler(.cancelAuthenticationChallenge,nil); return
        }
        completionHandler(.useCredential,URLCredential(trust:trust))
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
private final class NOLANClient {
    private let ticket: NOLANTicket
    private let session: URLSession
    private let eventsSession: URLSession
    init(ticket: NOLANTicket) {
        self.ticket = ticket
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 7
        config.waitsForConnectivity = false
        config.allowsCellularAccess = false
        config.urlCache = nil
        config.httpCookieStorage = nil
        session = URLSession(configuration:config,delegate:NOLANPinDelegate(pin:ticket.pin),delegateQueue:nil)
        let events = URLSessionConfiguration.ephemeral
        events.timeoutIntervalForRequest = 70; events.timeoutIntervalForResource = 75
        events.waitsForConnectivity = false; events.allowsCellularAccess = false
        events.httpCookieStorage = nil; events.urlCache = nil
        eventsSession = URLSession(configuration:events,delegate:NOLANPinDelegate(pin:ticket.pin),delegateQueue:nil)
    }
    func matches(host:String,port:Int) -> Bool { ticket.host == host && ticket.port == port }
    func retarget(host:String,port:Int) -> NOLANClient {
        NOLANClient(ticket:.init(host:host,port:port,pin:ticket.pin,token:ticket.token))
    }
    func close() { session.invalidateAndCancel(); eventsSession.invalidateAndCancel() }
    func eventSocket() -> URLSessionWebSocketTask? {
        guard let url = URL(string:"wss://\(ticket.host):\(ticket.port)/v1/events") else { return nil }
        var request = URLRequest(url:url)
        request.setValue("Bearer " + ticket.token,forHTTPHeaderField:"Authorization")
        let task = eventsSession.webSocketTask(with:request)
        task.maximumMessageSize = NOTransactionV1.maxReply
        task.resume()
        return task
    }
    func read(_ payload: Data,endpoint: String) async throws -> NOTransactionReceipt {
        try await request(payload,endpoint:endpoint,requestID:nil)
    }
    func writeScene(_ payload: Data) async throws -> NOTransactionReceipt {
        let id = UUID().uuidString.lowercased()
        let command = try JSONSerialization.jsonObject(with:payload)
        let body = try JSONSerialization.data(withJSONObject:["requestId":id,"command":command])
        return try await request(body,endpoint:"scene-write",requestID:id)
    }
    func settings(kind: String,frame: Data?) async throws -> Data {
        var command = ["kind":kind]
        if let frame { command["frame"] = frame.map { String(format:"%02x",$0) }.joined() }
        let body = try JSONSerialization.data(withJSONObject:command)
        let object = try await send(body,endpoint:"settings",contentType:"application/json")
        guard let hex = object["status"] as? String,hex.count <= 128,hex.count > 0,hex.count % 2 == 0 else {
            throw NOTransactionV1.Failure.invalidFrame
        }
        return try decodeHex(hex)
    }
    private func decodeHex(_ hex: String) throws -> Data {
        let chars = Array(hex)
        guard chars.count % 2 == 0,hex.utf8.count == chars.count else { throw NOTransactionV1.Failure.invalidFrame }
        var raw = Data()
        for i in stride(from:0,to:chars.count,by:2) {
            guard let byte = UInt8(String(chars[i...i+1]),radix:16) else { throw NOTransactionV1.Failure.invalidFrame }
            raw.append(byte)
        }
        return raw
    }
    func resourceChunk(id: UInt32,offset: Int,bytes: Data) async throws -> Data {
        var header: [UInt8] = []
        NOTransactionV1.append32(id,to:&header)
        NOTransactionV1.append32(UInt32(offset),to:&header)
        var body = Data(header); body.append(bytes)
        let object = try await send(body,endpoint:"resource-data",contentType:"application/octet-stream")
        guard let hex = object["ack"] as? String,hex.count == 32 else { throw NOTransactionV1.Failure.invalidFrame }
        return try decodeHex(hex)
    }
    private func request(_ payload: Data,endpoint: String,requestID: String?) async throws -> NOTransactionReceipt {
        let object = try await send(payload,endpoint:endpoint,contentType:"application/json")
        guard let revision = object["revision"] as? UInt32,let data = object["data"],
              JSONSerialization.isValidJSONObject(data) else { throw NOTransactionV1.Failure.invalidFrame }
        if let requestID,object["requestId"] as? String != requestID { throw NOTransactionV1.Failure.unexpectedReply }
        let body = try JSONSerialization.data(withJSONObject:data)
        return .init(bytes:body,revision:revision)
    }
    private func send(_ payload: Data,endpoint: String,contentType: String) async throws -> [String:Any] {
        guard let url = URL(string:"https://\(ticket.host):\(ticket.port)/v1/\(endpoint)") else {
            throw NOTransactionV1.Failure.invalidFrame
        }
        var request = URLRequest(url:url)
        request.httpMethod = "POST"
        request.httpBody = payload
        request.setValue(contentType,forHTTPHeaderField:"Content-Type")
        request.setValue("Bearer " + ticket.token,forHTTPHeaderField:"Authorization")
        let (bytes,response) = try await session.data(for:request)
        if endpoint == "live", let http = response as? HTTPURLResponse, http.statusCode != 200 {
            let body = bytes.count <= 1024 ? (try? JSONDecoder().decode(NOLiveHTTPError.Body.self, from: bytes)) : nil
            throw NOLiveHTTPError(status: http.statusCode, phase: body?.phase, code: body?.error)
        }
        guard let http = response as? HTTPURLResponse,http.statusCode == 200,
              bytes.count <= NOTransactionV1.maxReply,
              let object = try JSONSerialization.jsonObject(with:bytes) as? [String:Any] else { throw NOTransactionV1.Failure.invalidFrame }
        return object
    }
}

/// V1 media discovery. An unsupported backend is an explicit state, not a playable stream.
nonisolated struct NOLiveCapabilitiesV1: Decodable, Sendable {
    let protocolVersion: Int
    let supported: Bool
    let transport: String
    let scope: String
    let codecs: [String]
    let audioSupported: Bool
    let testSource: Bool?
    let aquariumSource: Bool?
    let v4l2Available: Bool?
    let encoderProbe: Bool?
    let mediaBusy: Bool?
    let sharedMedia: Bool?
    let maxViewers: Int?
    let activeViewers: Int?
    let sharedEncoder: String?
    let sharedProfile: String?
    let sharedStarting: Bool?
    let v4l2Qualification: [String: String]?
    let captureProfiles: [String]?
    let remoteAccess: Bool
    let reason: String?

    static func decode(_ data: Data) throws -> Self {
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.protocolVersion == 1, value.transport == "webrtc", value.scope == "lan",
              value.codecs == ["h264"], !value.audioSupported, !value.remoteAccess else {
            throw NOTransactionV1.Failure.unsupported
        }
        return value
    }
}


/// Fixed diagnostic tokens only; never expose raw HTTP bodies, SDP, or credentials.
nonisolated struct NOLiveHTTPError: Error, Sendable, CustomStringConvertible {
    struct Body: Decodable, Sendable { let error: String; let phase: String }
    let status: Int
    let phase: String?
    let code: String?
    private func safe(_ value: String?) -> String {
        guard let value, value.utf8.count <= 64,
              !value.isEmpty, value.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }) else { return "unknown" }
        return value
    }
    var description: String { "HTTP \(status) [\(safe(phase))] \(safe(code))" }
}
