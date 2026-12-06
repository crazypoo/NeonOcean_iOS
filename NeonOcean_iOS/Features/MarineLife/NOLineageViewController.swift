import UIKit

/// A bounded, navigable family tree. Each root contains the server's actual
/// direct edges from one snapshot. Relative records are fetched on selection;
/// no joining data from different snapshots into a single graph.
@MainActor
final class NOLineageViewController: NODeviceAwareViewController {
    private let generation: UUID
    private let uuid: String
    private let path: [String]
    private let expectedWorld: NOPopulationWorld?
    private var invalidated = false
    private var valid: Bool {
        !invalidated && deviceSession.snapshot.connectionGeneration == generation &&
        deviceSession.snapshot.dashboard.status?.world == expectedWorld
    }
    private var record: NOLineageRecord?
    private var stamp: NOLifeStamp?
    private var available: Bool?
    private var errorKey: String?
    private var loading = false
    private var attempted = false
    private var built = false
    private var childOffset = 0
    private let body = UIStackView()
    private lazy var refresh = NOComponents.button(NOL10n.text("life.refresh")) { [weak self] in self?.load() }

    init(deviceSession: NODeviceSession, generation: UUID, uuid: String, path: [String]) {
        self.generation = generation; self.uuid = uuid; self.path = path
        self.expectedWorld = deviceSession.snapshot.dashboard.status?.world
        super.init(deviceSession: deviceSession)
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("life.lineage"))
        heading(NOL10n.text("life.lineage"), detail: NOL10n.text("life.treeHint"))
        add(refresh); body.axis = .vertical; body.spacing = 12; add(body)
        built = true; renderDevice(deviceSession.snapshot)
    }
    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        let valid = self.valid
        if !valid { invalidated = true; record = nil; stamp = nil; available = nil; attempted = false; childOffset = 0 }
        refresh.isEnabled = valid && snapshot.canQueryLife && !loading
        if valid && snapshot.canQueryLife && !attempted { load(); return }
        draw(valid: valid)
    }
    private func load() {
        guard !loading, deviceSession.snapshot.canQueryLife, valid else { return }
        attempted = true; loading = true; errorKey = nil; record = nil; stamp = nil; available = nil; childOffset = 0
        renderDevice(deviceSession.snapshot)
        let session = deviceSession, generation = generation, uuid = uuid, world = expectedWorld
        Task { [weak self] in
            defer {
                if let self { self.loading = false; self.renderDevice(session.snapshot) }
            }
            do {
                let raw = try await session.queryLife(.lineage(uuid: uuid), generation: generation)
                let envelope = try NODeviceDecoder.decode(NOLifeRecordEnvelope<NOLineageRecord>.self, from: raw)
                let stamp = try envelope.stamp()
                if envelope.available { try envelope.record?.validate(id: uuid) }
                guard let self, self.valid else { return }
                if let world, envelope.available, stamp?.world != world { throw NOLifeFailure.snapshotChanged }
                self.record = envelope.available ? envelope.record : nil
                self.stamp = stamp; self.available = envelope.available
            } catch {
                guard let self, self.valid else { return }
                self.errorKey = NOLifePresentation.error(error)
            }
        }
    }
    private func relative(_ id: String) -> UIView {
        let visited = (path + [uuid]).contains { $0.lowercased() == id.lowercased() }
        if visited || path.count >= 12 {
            return NOComponents.label(id + "\n" + NOL10n.text(visited ? "life.visited" : "life.depthLimit"), secondary: true)
        }
        return NOComponents.row(title: id, detail: NOL10n.text("life.openRelative"), symbol: "arrow.turn.down.right") { [weak self] in
            guard let self, self.valid else { return }
            self.navigationController?.pushViewController(NOLineageViewController(deviceSession: self.deviceSession,
                generation: self.generation, uuid: id, path: self.path + [self.uuid]), animated: true)
        }
    }
    override func contentScrollViewDidApproachBottom() {
        guard valid,!loading,let record,childOffset + 20 < record.children.count else { return }
        childOffset += 20
        draw(valid:true)
    }
    private func draw(valid: Bool) {
        NOLifePresentation.clear(body)
        func message(_ key: String) { body.addArrangedSubview(NOComponents.label(NOL10n.text(key), secondary: true)) }
        guard valid else { message("life.connectionChanged"); return }
        if loading { message("state.loading"); return }
        if let errorKey { message(errorKey); return }
        if let stamp { body.addArrangedSubview(NOComponents.label(NOLifePresentation.stamp(stamp), secondary: true)) }
        guard let r = record else {
            body.addArrangedSubview(NOComponents.label(uuid, style: .headline))
            message(available == false ? "device.noSnapshot" : available == true ? "life.lineageMissing" : "life.loadHint")
            return
        }
        let f = NOLifePresentation.self
        var parents: [UIView] = [NOComponents.label(NOL10n.text("life.parents") + " · \(r.parents.count)", style: .headline)]
        parents += r.parents.isEmpty ? [NOComponents.label(NOL10n.text("life.noRecordedParents"), secondary: true)] : r.parents.map(relative)
        body.addArrangedSubview(NOComponents.card(parents))
        body.addArrangedSubview(NOComponents.label("↓", style: .title2))
        body.addArrangedSubview(NOComponents.card([
            NOComponents.label(r.companionName.flatMap { $0.isEmpty ? nil : $0 } ?? f.species(r.speciesID), style: .title2),
            NOComponents.label(r.uuid, secondary: true),
            f.field("life.sex", f.term("sex", r.sex)),
            f.field("life.generation", String(r.generation)),
            f.field("life.bornAt", r.bornAt.map(f.age) ?? NOL10n.text("life.unknown")),
            f.field("life.deathAt", r.deathAt.map(f.age) ?? NOL10n.text("life.noRecordedDeath")),
            f.field("life.deathCause", r.deathCause.map { NOL10n.text("companion.cause."+$0) } ?? NOL10n.text("life.unknown"))
        ]))
        if let archive=r.observeV1 {
            body.addArrangedSubview(f.observationArchive(archive))
        }
        if deviceSession.snapshot.dashboard.info?.capabilities.contains("observe_history_v1")==true {
            body.addArrangedSubview(NOComponents.button(NOL10n.text("observe.history.title"),symbol:"clock") { [weak self] in
                guard let self, self.valid else { return }
                self.navigationController?.pushViewController(NOObserveHistoryViewController(deviceSession:self.deviceSession,generation:self.generation,uuid:self.uuid),animated:true)
            })
        }
        body.addArrangedSubview(NOComponents.button(NOL10n.text("education.title"),symbol:"book") { [weak self] in
            guard let self, self.valid else { return }
            self.navigationController?.pushViewController(NOEducationLibrary.page(species:r.speciesID,displayName:nil),animated:true)
        })
        if let science = NOLifeRelationships.scienceCard(species:r.speciesID) {
            body.addArrangedSubview(science)
        }
        if r.deathAt != nil {
            body.addArrangedSubview(NOComponents.card([
                NOComponents.label(NOL10n.text("companion.memorial"),style:.headline),
                NOComponents.label(NOL10n.text("companion.memorialHint"),secondary:true),
                f.field("companion.ageAtDeath",r.ageAtDeath.map(f.biologicalAge) ?? NOL10n.text("life.unknown"))
            ]))
        } else if let removed=r.removedAt {
            body.addArrangedSubview(NOComponents.card([
                NOComponents.label(NOL10n.text(r.migrationTo == nil ? "companion.removed" : "companion.migrated"),style:.headline),
                f.field("companion.removedAt",f.age(removed))
            ]))
        }
        body.addArrangedSubview(NOComponents.label("↓", style: .title2))
        var children: [UIView] = [NOComponents.label(NOL10n.text("life.children") + " · \(r.children.count)", style: .headline)]
        children += r.children.isEmpty ? [NOComponents.label(NOL10n.text("life.none"), secondary: true)] : r.children.dropFirst(childOffset).prefix(20).map(relative)
        if childOffset > 0 {
            children.append(NOComponents.button(NOL10n.text("life.previous")) { [weak self] in
                guard let self, self.valid else { return }
                self.childOffset = max(0, self.childOffset - 20)
                self.draw(valid: self.valid)
            })
        }
        if childOffset + 20 < r.children.count {
            children.append(NOComponents.button(NOL10n.text("life.more")) { [weak self] in
                guard let self, self.valid else { return }
                self.childOffset += 20
                self.draw(valid: self.valid)
            })
        }
        body.addArrangedSubview(NOComponents.card(children))
        body.addArrangedSubview(f.genome(r.genome))
        message("life.simulation")
    }
}
