import Foundation
import CryptoKit
import PToolsBluetooth

/// Persist exact archive and transfer identity together before BEGIN. Never unpack
/// untrusted ZIP on the phone or trust a public key supplied by that ZIP.
nonisolated struct NOResourceRecord: Codable, Sendable {
    let device: UUID
    let slot: UInt8
    let id: UInt32
    let name: String
    let archive: Data
    let digest: Data
    var installAttempted = false
    var terminal = false
    init(device: UUID,slot: UInt8,name: String,archive: Data) throws {
        guard (1...NOResourceV1.maxArchive).contains(archive.count),
              archive.starts(with:[0x50,0x4b,0x03,0x04]) else { throw NOOTAError.invalid }
        self.device = device; self.slot = slot
        id = UInt32.random(in:1...UInt32.max); self.name = String(name.prefix(120))
        self.archive = archive; digest = Data(SHA256.hash(data:archive))
    }
    func validate() throws {
        guard id != 0,(1...NOResourceV1.maxArchive).contains(archive.count),slot <= 4,
              archive.starts(with:[0x50,0x4b,0x03,0x04]),digest == Data(SHA256.hash(data:archive)) else { throw NOOTAError.storage }
    }
}
@MainActor
enum NOResourceStore {
    fileprivate static func url() throws -> URL {
        let root = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            .appendingPathComponent("NeonOceanOTA",isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        var directory = root
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return root.appendingPathComponent("staging.json")
    }
    static func load() throws -> NOResourceRecord? {
        let url = try url()
        guard FileManager.default.fileExists(atPath:url.path) else { return nil }
        let h = try FileHandle(forReadingFrom:url); defer { try? h.close() }
        guard let raw = try h.read(upToCount:400_001),raw.count <= 400_000 else { throw NOOTAError.storage }
        let record = try JSONDecoder().decode(NOResourceRecord.self,from:raw)
        try record.validate(); return record
    }
    static func save(_ value: NOResourceRecord) throws {
        try value.validate()
        try JSONEncoder().encode(value).write(to:try url(),options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
    }
    static func clear() throws {
        let url = try url()
        if FileManager.default.fileExists(atPath:url.path) { try FileManager.default.removeItem(at:url) }
    }
    nonisolated struct Draft: Codable, Sendable {
        let name: String
        let archive: Data
        let digest: Data
        init(name: String,archive: Data) throws {
            guard (1...NOResourceV1.maxArchive).contains(archive.count),archive.starts(with:[0x50,0x4b,0x03,0x04]) else { throw NOOTAError.invalid }
            self.name = String(name.prefix(120)); self.archive = archive; self.digest = Data(SHA256.hash(data:archive))
        }
        func validate() throws {
            guard !name.isEmpty,name.utf8.count <= 480,(1...NOResourceV1.maxArchive).contains(archive.count),archive.starts(with:[0x50,0x4b,0x03,0x04]),digest == Data(SHA256.hash(data:archive)) else { throw NOOTAError.storage }
        }
    }
    private static func draftsURL() throws -> URL { try url().deletingLastPathComponent().appendingPathComponent("drafts.json") }
    static func drafts() throws -> [Draft] {
        let url = try draftsURL()
        guard FileManager.default.fileExists(atPath:url.path) else { return [] }
        let h = try FileHandle(forReadingFrom:url); defer { try? h.close() }
        guard let raw = try h.read(upToCount:6_400_001),raw.count <= 6_400_000 else { throw NOOTAError.storage }
        let values = try JSONDecoder().decode([Draft].self,from:raw)
        guard values.count <= 16 else { throw NOOTAError.storage }
        for value in values { try value.validate() }
        return values
    }
    private static func saveDrafts(_ values: [Draft]) throws {
        try JSONEncoder().encode(values).write(to:try draftsURL(),options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
    }
    static func enqueue(_ value: Draft) throws {
        try value.validate()
        var values = try drafts()
        if values.contains(where:{ $0.digest == value.digest }) { return }
        guard values.count < 16 else { throw NOOTAError.storage }
        values.append(value); try saveDrafts(values)
    }
    static func removeDraft(_ value: Draft) throws {
        let values = try drafts().filter { $0.digest != value.digest }
        try saveDrafts(values)
    }
    static func readArchive(_ url: URL) throws -> Draft {
        guard url.pathExtension.lowercased() == "neonpack" else { throw NOOTAError.invalid }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let h = try FileHandle(forReadingFrom:url); defer { try? h.close() }
        var data = Data()
        while let part = try h.read(upToCount:min(65_536,NOResourceV1.maxArchive+1-data.count)),!part.isEmpty {
            data.append(part)
            guard data.count <= NOResourceV1.maxArchive else { throw NOOTAError.invalid }
        }
        return try Draft(name:url.lastPathComponent,archive:data)
    }
    static func importFile(_ url: URL,device: UUID,slot: UInt8) throws -> NOResourceRecord {
        guard url.pathExtension.lowercased() == "neonpack" else { throw NOOTAError.invalid }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let h = try FileHandle(forReadingFrom:url); defer { try? h.close() }
        var data = Data()
        while let part = try h.read(upToCount:min(65_536,NOResourceV1.maxArchive+1-data.count)),!part.isEmpty {
            data.append(part)
            guard data.count <= NOResourceV1.maxArchive else { throw NOOTAError.invalid }
        }
        let value = try NOResourceRecord(device:device,slot:slot,name:url.lastPathComponent,archive:data)
        try save(value); return value
    }
}

nonisolated enum NOResourceAction: Sendable {
    case upload(NOResourceRecord), query(NOResourceRecord), verify(NOResourceRecord), install(NOResourceRecord), cancel(NOResourceRecord)
    case catalog, select(NOResourceEntry,version: String?)
    case creatorAuthorize(Data), creatorRevoke
    var record: NOResourceRecord? {
        switch self {
        case .upload(let r),.query(let r),.verify(let r),.install(let r),.cancel(let r): r
        default: nil
        }
    }
}
nonisolated enum NOResourceResult: Sendable {
    case transfer(NOResourceV1.Ack), catalog(NOResourceCatalog), selected
}
/// One armed mailbox, only used for legacy notification transport. All Binding
/// traffic reads the status characteristic after the acknowledged GATT write.
@MainActor
private final class NOResourceInbox {
    let requestID: UInt32
    var armed = false
    var bytes: Data?
    var failure: Error?
    init(_ id: UInt32) { requestID = id }
    func receive(_ data: Data) {
        guard let id = NOTransactionV1.requestID(in:data) else { failure = NOOTAError.invalid; return }
        guard id == requestID else { return }
        guard armed,bytes == nil else { failure = NOOTAError.invalid; return }
        bytes = data
    }
    func take() async throws -> Data {
        let clock = ContinuousClock(), end = clock.now.advanced(by:.seconds(5))
        while clock.now < end {
            try Task.checkCancellation()
            if let failure { throw failure }
            if let bytes { self.bytes = nil; armed = false; return bytes }
            try await Task.sleep(for:.milliseconds(20))
        }
        throw NOOTAError.timeout
    }
}
@MainActor
final class NOResourceTransfer {
    private let connection: PTBluetoothConnection
    private let transport: NOAckTransport
    private let writeLength: Int
    private let service = PTBluetoothUUID(rawValue:NOResourceV1.service)
    private let control = PTBluetoothUUID(rawValue:NOResourceV1.control)
    private let data = PTBluetoothUUID(rawValue:NOResourceV1.data)
    private let status = PTBluetoothUUID(rawValue:NOResourceV1.status)
    typealias LANUpload = @MainActor (UInt32,Int,Data) async throws -> Data
    private let lanUpload: LANUpload?
    private let progress: @MainActor (NOResourceV1.Ack)->Void
    private var deadline = ContinuousClock().now
    init(connection: PTBluetoothConnection,transport: NOAckTransport,writeLength: Int,lanUpload: LANUpload? = nil,progress: @escaping @MainActor (NOResourceV1.Ack)->Void) {
        self.connection = connection; self.transport = transport; self.writeLength = writeLength; self.progress = progress; self.lanUpload = lanUpload
    }
    func run(_ action: NOResourceAction) async throws -> NOResourceResult {
        let id = action.record?.id ?? UInt32.random(in:1...UInt32.max)
        if let record = action.record { try record.validate() }
        deadline = ContinuousClock().now.advanced(by:.seconds(600))
        let subscription: PTBluetoothSubscription?
        do {
            subscription = transport == .notification ? try await connection.subscribe(service:service,characteristic:status,timeout:8) : nil
        } catch {
            await connection.disconnect()
            throw error
        }
        let inbox = NOResourceInbox(id)
        let reader = Task { @MainActor in
            guard let subscription else { return }
            do {
                for try await bytes in subscription.values {
                    guard !Task.isCancelled else { return }
                    inbox.receive(bytes)
                }
                inbox.failure = NOOTAError.disconnected
            } catch { inbox.failure = error }
        }
        do {
            let result = try await perform(action,id:id,inbox:inbox)
            if transport == .notification,let failure = inbox.failure { throw failure }
            await subscription?.cancel(); reader.cancel()
            return result
        } catch {
            // Retain exact local record; never auto replay a write or allocate a new ID.
            // A timed-out read/write can leave ambiguous CoreBluetooth callback state.
            if (error as? NOOTAError).map({ if case .rejected = $0 { return false }; return true }) ?? true {
                await connection.disconnect()
            }
            await subscription?.cancel(); reader.cancel()
            throw error
        }
    }
    private func exchange(_ frame: Data,characteristic: PTBluetoothUUID,id: UInt32,inbox: NOResourceInbox) async throws -> NOResourceV1.Reply {
        try Task.checkCancellation()
        guard ContinuousClock().now < deadline,frame.count <= writeLength else { throw NOOTAError.timeout }
        if transport == .notification {
            guard !inbox.armed,inbox.bytes == nil,inbox.failure == nil else { throw NOOTAError.invalid }
            inbox.armed = true
        }
        try await connection.write(frame,service:service,characteristic:characteristic,withResponse:true,timeout:5)
        let raw: Data
        if transport == .notification { raw = try await inbox.take() }
        else { raw = try await connection.read(service:service,characteristic:status,timeout:5) }
        try Task.checkCancellation()
        return try NOResourceV1.decode(raw,id:id)
    }
    private func ack(_ frame: Data,id: UInt32,inbox: NOResourceInbox,size: Int,characteristic: PTBluetoothUUID? = nil) async throws -> NOResourceV1.Ack {
        guard case .ack(let reply) = try await exchange(frame,characteristic:characteristic ?? control,id:id,inbox:inbox) else { throw NOOTAError.invalid }
        let value = try reply.checked(size:size)
        progress(value); return value
    }
    private func query(_ record: NOResourceRecord,inbox: NOResourceInbox) async throws -> NOResourceV1.Ack {
        try await ack(NOResourceV1.simple(.query,id:record.id),id:record.id,inbox:inbox,size:record.archive.count)
    }
    private func wait(_ record: NOResourceRecord,initial: NOResourceV1.Ack,inbox: NOResourceInbox) async throws -> NOResourceV1.Ack {
        var value = initial
        let clock = ContinuousClock(), stop = clock.now.advanced(by:.seconds(90))
        while [.verifying,.installing].contains(value.phase),clock.now < stop {
            try await Task.sleep(for:.milliseconds(500))
            value = try await query(record,inbox:inbox)
        }
        return value // a still-running worker is not an installation success
    }
    private func creatorAck(_ frame: Data,id: UInt32,inbox: NOResourceInbox) async throws {
        guard case .ack(let value) = try await exchange(frame,characteristic:control,id:id,inbox:inbox),
              value.phase == .empty,value.offset == 0,value.size == 0 else { throw NOOTAError.invalid }
        guard value.status == .ok else { throw NOOTAError.rejected(value.status) }
    }
    private func perform(_ action: NOResourceAction,id: UInt32,inbox: NOResourceInbox) async throws -> NOResourceResult {
        switch action {
        case .creatorAuthorize(let key):
            guard transport == .readStatus else { throw NOOTAError.creatorUnavailable }
            for frame in try NOResourceV1.creatorFrames(id:id,key:key,writeLength:writeLength) {
                try await creatorAck(frame,id:id,inbox:inbox)
            }
            return .selected
        case .creatorRevoke:
            guard transport == .readStatus else { throw NOOTAError.creatorUnavailable }
            try await creatorAck(NOResourceV1.creatorRevoke(id:id),id:id,inbox:inbox)
            return .selected
        case .catalog:
            var assembly = NOResourceV1.CatalogAssembly(id:id)
            while !assembly.complete {
                try assembly.append(await exchange(NOResourceV1.catalog(id:id,offset:assembly.bytes.count),characteristic:control,id:id,inbox:inbox))
            }
            let catalog = try NODeviceDecoder.decode(NOResourceCatalog.self,from:assembly.bytes)
            try catalog.validate()
            // Validate the namespace-specific hash key, never select arbitrary returned bytes.
            for (entries,prefix) in [(catalog.species,""),(catalog.scenes ?? [],"scene:")] {
                for item in entries {
                    guard try item.keyBytes() == Data(SHA256.hash(data:Data((prefix+item.id).utf8)).prefix(8)) else { throw NOOTAError.invalid }
                }
            }
            return .catalog(catalog)
        case .select(let entry,let version):
            try entry.validate()
            guard version.map({entry.canActivate && entry.versions.contains($0)}) ?? true else { throw NOOTAError.invalid }
            let frame = try NOResourceV1.selectCatalog(id:id,key:entry.keyBytes(),version:version.map{try NOResourceVersion($0)})
            guard case .ack(let value) = try await exchange(frame,characteristic:control,id:id,inbox:inbox),
                  value.status == .ok,value.phase == .empty,value.offset == 0,value.size == 0 else { throw NOOTAError.uncertain }
            return .selected
        case .upload(let record):
            guard !record.installAttempted,!record.terminal else { throw NOOTAError.uncertain }
            let size = record.archive.count
            var value = try await ack(NOResourceV1.begin(id:id,size:size),id:id,inbox:inbox,size:size)
            guard value.phase == .receiving else { return .transfer(value) }
            // Only data bytes use LAN. Begin/query/verify/install remain the original BLE protocol.
            // If a chunk response is lost, reconcile the durable offset before resuming over BLE.
            if let lanUpload {
                while value.offset < size {
                    try Task.checkCancellation()
                    guard ContinuousClock().now < deadline else { throw NOOTAError.timeout }
                    let start = value.offset,end = min(size,start+65536)
                    do {
                        let raw = try await lanUpload(id,start,record.archive.subdata(in:start..<end))
                        guard case .ack(let reply) = try NOResourceV1.decode(raw,id:id) else { throw NOOTAError.invalid }
                        let received = try reply.checked(size:size)
                        guard received.phase == .receiving,received.offset == end else { throw NOOTAError.invalid }
                        value = received
                        progress(value)
                    } catch {
                        try Task.checkCancellation()
                        value = try await query(record,inbox:inbox)
                        guard value.phase == .receiving,value.offset >= start,value.offset <= end else { throw NOOTAError.uncertain }
                        break
                    }
                }
            }
            let limit = try NOResourceV1.fragmentLimit(writeLength)
            while value.offset < size {
                let start = value.offset,end = min(size,start+limit)
                let frame = try NOResourceV1.fragment(id:id,offset:start,bytes:record.archive.subdata(in:start..<end),writeLength:writeLength)
                value = try await ack(frame,id:id,inbox:inbox,size:size,characteristic:data)
                guard value.phase == .receiving,value.offset == end else { throw NOOTAError.invalid }
            }
            return .transfer(value)
        case .query(let record):
            let value = try await query(record,inbox:inbox)
            return .transfer(try await wait(record,initial:value,inbox:inbox))
        case .verify(let record):
            let state = try await query(record,inbox:inbox)
            guard state.phase == .receiving,state.offset == record.archive.count else { return .transfer(state) }
            let value = try await ack(NOResourceV1.simple(.verify,id:id),id:id,inbox:inbox,size:record.archive.count)
            return .transfer(try await wait(record,initial:value,inbox:inbox))
        case .install(let record):
            let state = try await query(record,inbox:inbox)
            guard state.phase == .verified else { return .transfer(state) }
            // Caller has persisted installAttempted before invoking; no implicit resend.
            let value = try await ack(NOResourceV1.simple(.install,id:id),id:id,inbox:inbox,size:record.archive.count)
            return .transfer(try await wait(record,initial:value,inbox:inbox))
        case .cancel(let record):
            let state = try await query(record,inbox:inbox)
            guard [.receiving,.verified,.failed,.cancelled].contains(state.phase) else { return .transfer(state) }
            return .transfer(try await ack(NOResourceV1.simple(.cancel,id:id),id:id,inbox:inbox,size:record.archive.count))
        }
    }
}


/// Atomic durable install intent; contains no archive, secret, or URL.
/// Kept separate from resource staging and from user auto-reconnect preferences.
@MainActor
enum NOSoftwareIntentStore {
    private static func url() throws -> URL {
        try NOResourceStore.url().deletingLastPathComponent().appendingPathComponent("software-intent.json")
    }
    static func load() throws -> NOSoftwareV1.Pending? {
        let url = try url()
        guard FileManager.default.fileExists(atPath:url.path) else { return nil }
        let h = try FileHandle(forReadingFrom:url); defer { try? h.close() }
        guard let raw = try h.read(upToCount:4097),raw.count <= 4096 else { throw NOOTAError.storage }
        let value = try JSONDecoder().decode(NOSoftwareV1.Pending.self,from:raw)
        guard value.targetBuild > value.oldBuild,value.deadline.timeIntervalSince1970.isFinite else { throw NOOTAError.storage }
        return value
    }
    static func save(_ value: NOSoftwareV1.Pending?) throws {
        let url = try url()
        if let value {
            try JSONEncoder().encode(value).write(to:url,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        } else if FileManager.default.fileExists(atPath:url.path) { try FileManager.default.removeItem(at:url) }
    }
}
