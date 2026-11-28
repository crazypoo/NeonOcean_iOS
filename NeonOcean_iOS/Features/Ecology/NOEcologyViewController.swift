import UIKit
import PToolsTheme

/// Independent status query; does not implicitly request diagnostics or poll the radio.
@MainActor
final class NOEcologyViewController: NODeviceAwareViewController {
    private let body = UIStackView()
    private let summary = NOComponents.label("", secondary: true)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var generation: UUID?
    private var requestID: UUID?
    private var value: NODeviceStatus?
    private var errorKey: String?
    private var loading = false
    private var attempted = false
    private var built = false
    private var visible = false
    private var freshnessTask: Task<Void,Never>?
    private lazy var refresh = NOComponents.button(NOL10n.text("life.refresh"), symbol: "arrow.clockwise") { [weak self] in self?.load() }
    private var links: [UIView] = []

//    deinit { freshnessTask?.cancel() }
    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("eco.title"))
        heading(NOL10n.text("eco.title"), detail: NOL10n.text("eco.hint"))
        addDeviceStatus()
        add(summary); add(refresh); add(spinner)
        body.axis = .vertical; body.spacing = 12; add(body)
        let events = NOComponents.row(title: NOL10n.text("eco.events"), detail: NOL10n.text("eco.eventsHint"), symbol: "clock.arrow.circlepath") { [weak self] in
            self?.open(NOLifeEvent.self)
        }
        let territories = NOComponents.row(title: NOL10n.text("eco.territories"), detail: NOL10n.text("eco.territoriesHint"), symbol: "map") { [weak self] in
            self?.open(NOTerritoryRecord.self)
        }
        let relations = NOComponents.row(title: NOL10n.text("eco.relations"), detail: NOL10n.text("eco.relationsHint"), symbol: "person.2") { [weak self] in
            self?.open(NOSocialRecord.self)
        }
        links = [events,territories,relations]
        add(NOComponents.card(links))
        built = true
        renderDevice(deviceSession.snapshot)
    }
    override func viewWillAppear(_ animated: Bool) {
        visible = true
        super.viewWillAppear(animated)
        freshnessTask?.cancel()
        freshnessTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                guard let self else { return }
                self.updateStamp()
            }
        }
    }
    override func viewWillDisappear(_ animated: Bool) {
        visible = false
        freshnessTask?.cancel(); freshnessTask = nil
        super.viewWillDisappear(animated)
    }
    override func renderDevice(_ snapshot: NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        if generation != snapshot.connectionGeneration {
            generation = snapshot.connectionGeneration
            requestID = nil; loading = false; attempted = false; value = nil; errorKey = nil
        }
        if visible && snapshot.canQueryLife && !attempted { load(); return }
        draw(snapshot)
    }
    private func load() {
        guard visible, !loading, let generation, deviceSession.snapshot.canQueryLife else { return }
        attempted = true; loading = true; errorKey = nil
        let token = UUID()
        requestID = token
        let session = deviceSession
        draw(session.snapshot)
        Task { [weak self] in
            do {
                let raw = try await session.queryLife(.status, generation: generation)
                let data = try NODeviceDecoder.decode(NODeviceStatus.self, from: raw)
                try data.validate()
                if data.available { _ = try NOLifeStamp(id:data.snapshotId,savedAt:data.savedAt,recovered:data.recovered) }
                guard let self, self.current(token,generation) else { return }
                self.value = data
            } catch {
                guard let self, self.current(token,generation) else { return }
                self.errorKey = NOLifePresentation.error(error)
            }
            guard let self, self.current(token,generation) else { return }
            self.loading = false; self.requestID = nil; self.draw(session.snapshot)
        }
    }
    private func current(_ token: UUID, _ generation: UUID) -> Bool {
        requestID == token && self.generation == generation && deviceSession.snapshot.connectionGeneration == generation
    }
    private func open<Row: NOEcologyRow>(_ type: Row.Type) {
        guard let generation, deviceSession.snapshot.connectionGeneration == generation else { return }
        navigationController?.pushViewController(NOEcologyCollectionViewController<Row>(deviceSession:deviceSession,generation:generation),animated:true)
    }
    private func updateStamp() {
        if let v = value, v.available,
           let stamp = try? NOLifeStamp(id:v.snapshotId,savedAt:v.savedAt,recovered:v.recovered) {
            summary.text = NOLifePresentation.stamp(stamp)
        } else {
            summary.text = NOL10n.text(value?.available == false ? "device.noSnapshot" : generation == nil ? "dashboard.unavailable" : "life.loadHint")
        }
    }
    private func draw(_ snapshot: NODeviceSnapshot) {
        updateStamp()
        refresh.isEnabled = snapshot.canQueryLife && !loading
        let capable = snapshot.phase == .ready && snapshot.details?.capabilities.contains(.device) == true
        for (index, collection) in NOEcologyCollection.allCases.enumerated() {
            links[index].isUserInteractionEnabled = capable && !loading && (snapshot.dashboard.info?.capabilities.contains(collection.rawValue) ?? true)
            links[index].alpha = links[index].isUserInteractionEnabled ? 1 : 0.45
        }
        if loading { spinner.startAnimating() } else { spinner.stopAnimating() }
        spinner.isHidden = !loading
        NOLifePresentation.clear(body)
        if let errorKey {
            body.addArrangedSubview(NOComponents.label(NOL10n.text(errorKey),secondary:true))
            if value?.available == true { body.addArrangedSubview(NOComponents.label(NOL10n.text("device.previousData"),secondary:true)) }
        }
        guard let v = value, v.available else { return }
        let f = NOLifePresentation.self
        func count(_ key: String, _ number: Int?) -> UILabel { f.field(key,number.map { String($0) } ?? "—") }
        let mode = v.mode ?? ""
        let modeKey = "eco.mode." + mode
        let localized = NOL10n.text(modeKey)
        let modeName = localized == modeKey ? mode : localized
        let descKey = modeKey + ".hint"
        let hint = NOL10n.text(descKey)
        var modeViews: [UIView] = [
            NOComponents.label(NOL10n.text("device.mode"),style:.headline),
            f.field("device.mode",modeName),
            f.field("device.timeScale",v.timeScale.map(f.number) ?? "—"),
            f.field("device.scene",v.scene ?? "—")
        ]
        if hint != descKey { modeViews.append(NOComponents.label(hint,secondary:true)) }
        body.addArrangedSubview(NOComponents.card(modeViews))
        body.addArrangedSubview(NOComponents.card([
            NOComponents.label(NOL10n.text("eco.lifeCounters"),style:.headline),
            count("device.population",v.population), count("device.births",v.births), count("device.deaths",v.deaths),
            count("device.mutations",v.mutations), count("device.broods",v.broods),
            count("device.territories",v.territories), count("device.relations",v.relations)
        ]))
        var meters: [UIView] = [NOComponents.label(NOL10n.text("dashboard.ecology"),style:.headline)]
        for (key,score) in [("device.oxygen",v.oxygen),("device.quality",v.quality),("device.nutrients",v.nutrients)] {
            guard let score else { continue }
            meters.append(f.field(key,f.number(score) + "/100"))
            let bar = UIProgressView(progressViewStyle:.default)
            bar.progress = Float(score / 100)
            bar.progressTintColor = NOTheme.color(.accent)
            meters.append(bar)
        }
        meters.append(NOComponents.label(NOL10n.text("device.simulatedScores"),secondary:true))
        body.addArrangedSubview(NOComponents.card(meters))
    }
}
