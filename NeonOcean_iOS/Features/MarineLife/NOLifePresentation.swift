import UIKit

@MainActor
enum NOLifePresentation {
    static func observationArchive(_ archive:NOObserveArchive) -> UIView {
        var rows:[UIView]=[
            NOComponents.label(NOL10n.text("observe.archive.title"),style:.headline),
            NOComponents.label(NOL10n.text("observe.archive.disclaimer"),secondary:true),
            field("observe.archive.state",NOL10n.text("observe.archive.state."+archive.state)),
            field("observe.archive.clock",age(archive.lifeClock))
        ]
        if let current=archive.current {
            rows.append(field("life.age",biologicalAge(current.ageSeconds)))
            rows.append(field("life.stage",term("stage",current.stage)))
            rows.append(field("life.health",number(current.healthIndex)+"/100"))
            if let growth=current.growthFactor { rows.append(field("observe.archive.growth",number(growth)+"×")) }
        }
        if let history=archive.longGrowthHistory ?? archive.growthHistory {
            let longitudinal = history.scope == "retained_committed_growth"
            rows.append(NOComponents.label(NOL10n.text(longitudinal ? "observe.growth.longTitle" : "observe.growth.title"),style:.headline))
            rows.append(NOComponents.label(NOL10n.text(longitudinal ? "observe.growth.longHint" : "observe.growth.hint"),secondary:true))
            if history.samples.isEmpty {
                rows.append(NOComponents.label(NOL10n.text("observe.growth.empty"),secondary:true))
            }
            for sample in history.samples {
                let saved=Date(timeIntervalSince1970:sample.savedAt).formatted(date:.abbreviated,time:.standard)
                rows.append(field("observe.growth.saved",saved))
                rows.append(field("observe.archive.clock",age(sample.lifeClock)))
                rows.append(field("life.age",biologicalAge(sample.ageSeconds)))
                rows.append(field("life.stage",term("stage",sample.stage)))
                rows.append(field("life.health",number(sample.healthIndex)+"/100"))
                if let factor=sample.growthFactor { rows.append(field("observe.archive.growth",number(factor)+"×")) }
            }
        }
        if let evidence=archive.behaviorEvidence {
            rows.append(NOComponents.label(NOL10n.text("observe.behavior.title"),style:.headline))
            rows.append(NOComponents.label(NOL10n.text("observe.behavior.hint"),secondary:true))
            rows.append(field("life.action",behavior(evidence.action)))
            rows.append(field("life.energy",number(evidence.energy)+"/100"))
            rows.append(field("life.stress",number(evidence.stress)+"/100"))
            rows.append(field("life.satiety",number(evidence.satiety)+"/100"))
        }
        if let decision=archive.decisionEvidence {
            rows.append(NOComponents.label(NOL10n.text("observe.decision.title"),style:.headline))
            rows.append(NOComponents.label(NOL10n.text("observe.decision.hint"),secondary:true))
            rows.append(field("life.action",behavior(decision.action)))
            rows.append(field("observe.decision.reason",NOL10n.text("observe.decision."+decision.reason)))
            rows.append(field("observe.decision.tick",String(decision.tick)))
        }
        if let learning=archive.learning {
            rows.append(NOComponents.label(NOL10n.text("observe.learning.title"),style:.headline))
            rows.append(NOComponents.label(NOL10n.text("observe.learning.hint"),secondary:true))
            if learning.items.isEmpty {
                rows.append(NOComponents.label(NOL10n.text("observe.learning.empty"),secondary:true))
            }
            for item in learning.items {
                rows.append(field("observe.learning.kind."+item.kind,String(item.retainedCount)))
            }
        }
        if let born=archive.bornAt { rows.append(field("life.bornAt",age(born))) }
        if let died=archive.deathAt { rows.append(field("life.deathAt",age(died))) }
        if let ageAtDeath=archive.ageAtDeath { rows.append(field("companion.ageAtDeath",biologicalAge(ageAtDeath))) }
        if let removed=archive.removedAt { rows.append(field("companion.removedAt",age(removed))) }
        if archive.arrivedFromWorld { rows.append(NOComponents.label(NOL10n.text("observe.archive.arrived"),secondary:true)) }
        if archive.departedToWorld { rows.append(NOComponents.label(NOL10n.text("observe.archive.departed"),secondary:true)) }
        if let migration=archive.migrationHistory {
            rows.append(NOComponents.label(NOL10n.text("observe.migration.title"),style:.headline))
            rows.append(NOComponents.label(NOL10n.text("observe.migration.hint"),secondary:true))
            for item in migration.items {
                let date=Date(timeIntervalSince1970:item.recordedAt).formatted(date:.abbreviated,time:.standard)
                rows.append(field("observe.migration."+item.direction,date))
                rows.append(field("observe.migration.reason",NOL10n.text("observe.migration."+item.reason)))
                if let clock=item.lifeTime { rows.append(field("observe.archive.clock",age(clock))) }
            }
            if migration.items.isEmpty { rows.append(NOComponents.label(NOL10n.text("observe.archive.empty"),secondary:true)) }
        }

        if let shared=archive.sharedMigrationHistory {
            rows.append(NOComponents.label(NOL10n.text("observe.migration.sharedTitle"),style:.headline))
            rows.append(NOComponents.label(NOL10n.text("observe.migration.sharedHint"),secondary:true))
            for item in shared.items {
                let date=Date(timeIntervalSince1970:item.recordedAt).formatted(date:.abbreviated,time:.standard)
                rows.append(field("observe.migration."+item.direction,date))
                if let clock=item.lifeTime { rows.append(field("observe.archive.clock",age(clock))) }
            }
        }

        if let route=archive.migrationRoute {
            rows.append(NOComponents.label(NOL10n.text("observe.route.title"),style:.headline))
            rows.append(NOComponents.label(NOL10n.text("observe.route.hint"),secondary:true))
            for item in route.items {
                let source=NOL10n.text("ocean.biome."+item.sourceBiome)
                let target=NOL10n.text("ocean.biome."+item.targetBiome)
                let a=source=="ocean.biome."+item.sourceBiome ? item.sourceBiome : source
                let b=target=="ocean.biome."+item.targetBiome ? item.targetBiome : target
                rows.append(NOComponents.label(a+" → "+b,style:.headline))
                rows.append(field("observe.migration.reason",NOL10n.text("observe.migration."+item.reason)))
                rows.append(field("observe.calendar.recorded",Date(timeIntervalSince1970:item.recordedAt).formatted(date:.abbreviated,time:.standard)))
            }
        }
        rows.append(NOComponents.label(NOL10n.text("observe.archive.events")+" · "+String(archive.events.count)+"/"+String(archive.retainedTotal),style:.headline))
        if archive.events.isEmpty { rows.append(NOComponents.label(NOL10n.text("observe.archive.empty"),secondary:true)) }
        for event in archive.events {
            let kind=String(event.kind.dropFirst("creature.life.".count))
            rows.append(field("observe.archive.event."+kind,age(event.lifeTime)))
        }
        let details=NOComponents.card(rows)
        details.isHidden=true
        let summary=childArchive(archive)
        let toggle=NOComponents.button(NOL10n.text("observe.child.details"),symbol:"list.bullet") {}
        toggle.accessibilityHint=NOL10n.text("observe.child.detailsHint")
        toggle.accessibilityValue=NOL10n.text("observe.access.collapsed")
        toggle.addAction(UIAction { [weak details,weak toggle] _ in
            guard let details,let toggle else { return }
            details.isHidden.toggle()
            details.accessibilityElementsHidden=details.isHidden
            toggle.accessibilityValue=NOL10n.text(details.isHidden ? "observe.access.collapsed" : "observe.access.expanded")
            if UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification:.layoutChanged,argument:toggle)
            }
        },for:.touchUpInside)
        details.accessibilityElementsHidden=true
        return NOComponents.card([summary,toggle,details])
    }

    // Read-only, bounded educational summary. No IDs, locations, relationship
    // identities, raw actions or inferred reasons; never turn missing data into facts.
    static func childArchive(_ archive:NOObserveArchive) -> UIView {
        var views:[UIView]=[
            NOComponents.label(NOL10n.text("observe.child.title"),style:.headline),
            NOComponents.label(NOL10n.text("observe.child.intro")),
            NOComponents.label(NOL10n.text("observe.child.state."+archive.state))
        ]
        if let current=archive.current {
            views.append(field("life.age",biologicalAge(current.ageSeconds)))
            views.append(field("life.stage",term("stage",current.stage)))
        } else if let ageAtDeath=archive.ageAtDeath {
            views.append(field("companion.ageAtDeath",biologicalAge(ageAtDeath)))
        }
        let samples=(archive.longGrowthHistory ?? archive.growthHistory)?.samples ?? []
        if let first=samples.first,let last=samples.last,samples.count>1 {
            views.append(NOComponents.label(NOL10n.text("observe.child.growth"),style:.headline))
            views.append(field("life.age",biologicalAge(first.ageSeconds)+" → "+biologicalAge(last.ageSeconds)))
            if let before=first.growthFactor,let after=last.growthFactor {
                views.append(field("observe.archive.growth",number(before)+"× → "+number(after)+"×"))
            }
        }
        let kinds:Set<String>=["creature.life.birth","creature.life.arrival","creature.life.milestone","creature.life.rest"]
        let events=archive.events.filter{ kinds.contains($0.kind) }.prefix(3)
        if !events.isEmpty {
            views.append(NOComponents.label(NOL10n.text("observe.child.events"),style:.headline))
            for event in events {
                views.append(NOComponents.label(NOL10n.text("observe.archive.event."+String(event.kind.dropFirst("creature.life.".count)))))
            }
        }
        views.append(NOComponents.label(NOL10n.text("observe.child.incomplete"),secondary:true))
        return NOComponents.card(views)
    }

    static func behavior(_ raw: String) -> String {
        let key = "life.behavior." + raw
        let name = NOL10n.text(key)
        return name == key ? raw : name
    }
    static func species(_ id: String) -> String {
        if id.hasPrefix("fish_"),let alias = NOChildLibrary.alias(id) { return alias }
        let key = "life.species." + id
        let name = NOL10n.text(key)
        return name == key ? id : name
    }
    static func term(_ domain: String, _ value: String) -> String {
        let key = "life." + domain + "." + value
        let name = NOL10n.text(key)
        return name == key ? value : name
    }
    static func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2))) }
    // Event timestamps are ecology-clock seconds; individual ages are biological seconds.
    static func age(_ value: Double) -> String { number(value) + " " + NOL10n.text("life.simSeconds") }
    static func biologicalAge(_ value: Double) -> String {
        guard value.isFinite,value >= 0 else { return "—" }
        let units: [(Double,String)] = [(31_557_600,"years"),(2_629_800,"months"),(86_400,"days"),(3_600,"hours"),(60,"minutes"),(1,"seconds")]
        let unit = units.first { value >= $0.0 } ?? units[units.count-1]
        return number(value/unit.0) + " " + NOL10n.text("life.ageUnit." + unit.1)
    }
    static func yes(_ value: Bool) -> String { NOL10n.text(value ? "life.yes" : "life.no") }
    static func error(_ error: Error) -> String {
        if let e = error as? NOLifeFailure {
            switch e {
            case .busy: return "device.error.busy"
            case .disconnected: return "device.error.interrupted"
            case .unsupported: return "device.error.unsupported"
            case .snapshotChanged: return "life.snapshotChanged"
            case .invalid: return "device.error.protocol"
            }
        }
        if let e = error as? NOTransactionV1.Failure {
            switch e {
            case .rejected(.busy), .queueFull: return "device.error.busy"
            case .rejected(.invalid), .unsupported: return "device.error.unsupported"
            case .rejected(.io): return "device.error.io"
            case .timedOut, .disconnected: return "device.error.interrupted"
            default: return "device.error.protocol"
            }
        }
        return "device.error.interrupted"
    }
    static func field(_ key: String, _ value: String) -> UILabel {
        NOComponents.label(NOL10n.text(key) + ": " + value, secondary: true)
    }
    static func stamp(_ value: NOLifeStamp) -> String {
        let time = Date(timeIntervalSince1970: value.savedAt)
        let age = Date.now.timeIntervalSince(time)
        let freshness = age < -5 ? "device.freshness.clockMismatch" : age > 30 ? "device.freshness.stale" : "device.freshness.recent"
        return NOL10n.text("device.snapshotID") + ": \(value.id)\n" +
            NOL10n.text("device.savedAt") + ": " + time.formatted(date: .abbreviated, time: .standard) + "\n" +
            NOL10n.text(freshness) + (value.recovered ? "\n" + NOL10n.text("device.recovered") : "")
    }
    static func genome(_ value: NOLifeGenome) -> UIView {
        NOComponents.card([
            NOComponents.label(NOL10n.text("life.genome"), style: .headline),
            field("life.hue", number(value.hue)), field("life.size", number(value.size)),
            field("life.speed", number(value.speed)), field("life.boldness", number(value.boldness)),
            field("life.mutated", yes(value.mutated)),
            NOComponents.label(NOL10n.text("life.simulation"), secondary: true)
        ])
    }
    static func clear(_ stack: UIStackView) {
        for child in stack.arrangedSubviews { stack.removeArrangedSubview(child); child.removeFromSuperview() }
    }
}



/// Present the offline simulation and cited educational material as distinct layers.
@MainActor
enum NOLifeRelationships {
    private static let graph = NOLifeRelationshipGraph.bundled
    private static let predators = graph?.reverseDiet() ?? [:]
    static func scienceCard(species: String) -> UIView? {
        guard let catalog = NOEducationLibrary.catalog,
              let entry = catalog.entries[species], entry.kind == .species,
              let fact = entry.facts?["diet"], let refs = entry.factSources?["diet"], !refs.isEmpty else { return nil }
        let names = refs.compactMap { catalog.sources[$0] }.map { $0.organization + " · " + $0.title }
        guard names.count == refs.count else { return nil }
        return NOComponents.card([
            NOComponents.label(NOL10n.text("education.separate"),style:.headline),
            NOComponents.label(NOL10n.text("education.field.diet"),style:.headline),
            NOComponents.label(NOEducationLibrary.text(fact)),
            NOComponents.label(NOL10n.text("education.factSources") + ": " + names.joined(separator:"; "),secondary:true)
        ])
    }

    static func scienceChain(species: String) -> UIView? {
        // Examples use only the existing field-cited diet entries. Broad prey groups
        // are deliberately not converted into unverified species-to-species edges.
        guard let catalog = NOEducationLibrary.catalog else { return nil }
        let lang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
        func t(_ en: String,_ zh: String,_ tw: String) -> String {
            NOEducationCatalog.localized(["en":en,"zh-Hans":zh,"zh-Hant":tw],language:lang)
        }
        let chain: String
        let ids: [String]
        switch species {
        case "blue_whale","antarctic_krill","phytoplankton","krill":
            chain = t("Phytoplankton → krill → blue whale","浮游植物 → 磷虾 → 蓝鲸","浮遊植物 → 磷蝦 → 藍鯨")
            ids = ["antarctic_krill","blue_whale"]
        case "sea_otter","sea_urchin":
            chain = t("Sea urchins → sea otter","海胆 → 海獭","海膽 → 海獺")
            ids = ["sea_otter"]
        case "sperm_whale","giant_squid":
            chain = t("Deep-water squid and fish → sperm whale","深水鱿鱼及鱼类 → 抹香鲸","深水魷魚及魚類 → 抹香鯨")
            ids = ["sperm_whale"]
        case "orca":
            chain = t("Fish or marine mammals → orcas (varies by population)","鱼类或海洋哺乳动物 → 虎鲸（因种群而异）","魚類或海洋哺乳動物 → 虎鯨（因族群而異）")
            ids = ["orca"]
        case "dugong","seagrass":
            chain = t("Seagrass → dugong","海草 → 儒艮","海草 → 儒艮")
            ids = ["dugong"]
        case "crabeater_seal","chinstrap_penguin","leopard_seal":
            chain = t("Antarctic krill → crabeater seal; krill and fish → chinstrap penguin; penguins and other prey → leopard seal","南极磷虾 → 食蟹海豹；磷虾和鱼类 → 帽带企鹅；企鹅及其他猎物 → 豹海豹","南極磷蝦 → 食蟹海豹；磷蝦和魚類 → 帽帶企鵝；企鵝及其他獵物 → 豹海豹")
            ids = ["crabeater_seal","chinstrap_penguin","leopard_seal"]
        case "atlantic_bluefin_tuna","atlantic_herring","atlantic_mackerel":
            chain = t("Schooling fish such as herring and mackerel → adult Atlantic bluefin tuna","鲱鱼、鲭鱼等群游鱼类 → 成年大西洋蓝鳍金枪鱼","鯡魚、鯖魚等群游魚類 → 成年大西洋藍鰭鮪魚")
            ids = ["atlantic_bluefin_tuna"]
        case "powder_blue_tang","queen_conch":
            chain = t("Algae → powder blue tang and queen conch","藻类 → 粉蓝吊和女王凤凰螺","藻類 → 粉藍倒吊和女王鳳凰螺")
            ids = ["powder_blue_tang","queen_conch"]
        case "reef_manta_ray","oceanic_manta","whale_shark":
            chain = t("Planktonic food → filter-feeding rays and whale sharks","浮游食物 → 滤食性蝠鲼及鲸鲨","浮游食物 → 濾食性蝠鱝及鯨鯊")
            ids = ["reef_manta_ray","oceanic_manta","whale_shark"]
        default:
            guard let entry = catalog.entries[species],entry.kind == .species,
                  entry.facts?["diet"] != nil else { return nil }
            chain = t("Documented food → consumer","有记录的食物 → 消费者","有記錄的食物 → 消費者") + ": " + NOLifePresentation.species(species)
            ids = [species]
        }
        var views: [UIView] = [
            NOComponents.label(t("Real-world feeding example","真实食物关系示例","真實食物關係示例"),style:.headline),
            NOComponents.label(chain),
            NOComponents.label(t("Arrows point from food to consumer. These examples are not a complete food web.","箭头由食物指向消费者。这些示例并不是完整食物网。","箭頭由食物指向消費者。這些示例並不是完整食物網。"),secondary:true)
        ]
        for id in ids {
            guard let entry = catalog.entries[id],entry.kind == .species,
                  let fact = entry.facts?["diet"],let refs = entry.factSources?["diet"],!refs.isEmpty else { return nil }
            let names = refs.compactMap { catalog.sources[$0] }.map { $0.organization + " · " + $0.title }
            guard names.count == refs.count else { return nil }
            views.append(NOComponents.label(NOLifePresentation.species(id) + ": " + NOEducationLibrary.text(fact)))
            views.append(NOComponents.label(names.joined(separator:"; "),secondary:true))
        }
        return NOComponents.card(views)
    }
    static func simulationCard(species: String, scope: NOLifeRelationshipScope? = nil) -> UIView? {
        guard let graph,let prey = graph.diet[species] else { return nil }
        let lang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
        func t(_ en: String,_ zh: String,_ tw: String) -> String {
            NOEducationCatalog.localized(["en":en,"zh-Hans":zh,"zh-Hant":tw],language:lang)
        }
        func names(_ ids: [String]) -> String {
            Set(ids).map { NOLifePresentation.species($0) }.sorted().joined(separator:", ")
        }
        let members = scope?.compatibleMembers(graph:graph,species:species)
        let groups: [(String,[String])] = [
            (t("Potential food","可能的食物","可能的食物"),prey),
            (t("Potential predators","可能的捕食者","可能的捕食者"),predators[species] ?? []),
            (t("Mutualism","互利共生","互利共生"),graph.partners(graph.mutualism,species:species)),
            (t("Cleaning","清洁关系","清潔關係"),graph.partners(graph.cleaning,species:species)),
            (t("Competition","竞争关系","競爭關係"),graph.partners(graph.competition,species:species)),
            (t("Defense against","防御对象","防禦對象"),graph.defense[species] ?? [])
        ]
        var views: [UIView] = [
            NOComponents.label(t("Aquarium model relationships","海洋馆模拟生态关系","海洋館模擬生態關係"),style:.headline),
            NOComponents.label(t("Bundled gameplay possibilities, not live events or verified wild-animal relationships.","内置游戏模型中的可能关系，并非实时事件或已证实的野外生态关系。","內建遊戲模型中的可能關係，並非即時事件或已證實的野外生態關係。"),secondary:true),
            NOComponents.label(t("Model revision","模型版本","模型版本") + ": " + String(graph.revision),secondary:true)
        ]
        if members != nil, let scope {
            views.append(NOComponents.label(t("Filtered to species present in the committed world snapshot","仅展示当前世界存档中实际存在的物种","僅顯示目前世界存檔中實際存在的物種") + " · " + scope.biomeId,secondary:true))
        } else {
            views.append(NOComponents.label(t("Global offline model; current world scope unavailable or incompatible.","全局离线模型；当前世界范围不可用或版本不兼容。","全域離線模型；目前世界範圍不可用或版本不相容。"),secondary:true))
        }
        let baseCount = views.count
        if graph.scavengers.contains(species) {
            views.append(NOComponents.label(t("Scavenging / detritus recycling","食腐／碎屑回收","食腐／碎屑回收")))
        }
        if graph.cooperative.contains(species) {
            views.append(NOComponents.label(t("Cooperative hunting","协同捕猎","協同捕獵")))
        }
        for (label, candidates) in groups {
            let ids = members.map { set in candidates.filter { set.contains($0) } } ?? candidates
            guard !ids.isEmpty else { continue }
            views.append(NOComponents.label(label,style:.headline))
            views.append(NOComponents.label(names(ids)))
        }
        if views.count == baseCount {
            views.append(NOComponents.label(t("No listed relationships in this model.","当前模型没有列出相关关系。","目前模型沒有列出相關關係。"),secondary:true))
        }
        return NOComponents.card(views)
    }
}

/// Local encyclopedia; no device connection, remote request or game values required.
@MainActor
enum NOEducationLibrary {
    static let catalog: NOEducationCatalog? = {
        guard let url = Bundle.main.url(forResource:"species_education_v1",withExtension:"json"),
              let visualURL = Bundle.main.url(forResource:"species_visual_v2",withExtension:"json"),
              let bytes = try? Data(contentsOf:url),bytes.count <= 512_000,
              let visualBytes = try? Data(contentsOf:visualURL),visualBytes.count <= 128_000,
              let visuals = try? JSONDecoder().decode(NOSpeciesVisualCatalog.self,from:visualBytes),
              let value = try? JSONDecoder().decode(NOEducationCatalog.self,from:bytes),
              (try? value.validate(expectedIDs:Set(visuals.species.keys))) != nil else { return nil }
        return value
    }()
    struct ReproductionAudit: Decodable {
        struct Entry: Decodable {
            struct Review: Decodable {
                let strategy: String
                let evidence: String
                let reviewDisposition: String
                let numericEvidence: String
                let source: String?
                let groupSource: String?
                var safeURL: URL? {
                    guard let raw = reviewDisposition == "species_context" ? source : groupSource,
                          let parts = URLComponents(string: raw), parts.scheme == "https",
                          let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else { return nil }
                    return parts.url
                }
                var valid: Bool {
                    let dispositions = ["species_context":"source_context","bounded_group_proxy":"game_approximation"]
                    return dispositions[reviewDisposition] == evidence && numericEvidence == "game_approximation" &&
                        ["egg","live","bud","male_brood","aplacental_live_birth","aplacental_histotrophy","egg_ice_seasonal"].contains(strategy) && safeURL != nil
                }
            }
            let reproduction: Review
        }
        let schemaVersion: Int
        let checkedAt: String
        let entries: [String: Entry]
    }
    static let reproductionAudit: ReproductionAudit? = {
        guard let catalog, let url = Bundle.main.url(forResource:"life_model_audit_v1",withExtension:"json"),
              let bytes = try? Data(contentsOf:url), bytes.count <= 512_000,
              let audit = try? JSONDecoder().decode(ReproductionAudit.self,from:bytes), audit.schemaVersion == 1,
              Set(audit.entries.keys) == Set(catalog.entries.keys),
              audit.entries.values.allSatisfy({ $0.reproduction.valid }) else { return nil }
        return audit
    }()
    static func text(_ value: NOEducationCatalog.Localized) -> String {
        NOEducationCatalog.localized(value,language:Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en")
    }
    static func page(species: String,displayName: String?) -> NOEducationDetailViewController {
        NOEducationDetailViewController(species:species,displayName:displayName)
    }
}
@MainActor
final class NOEducationDetailViewController: NOBaseViewController {
    private let species: String
    private let displayName: String?
    init(species: String,displayName: String? = nil) {
        self.species = species; self.displayName = displayName
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("education.title"))
        heading(displayName ?? NOLifePresentation.species(species),detail:NOL10n.text("education.separate"))
        guard let catalog = NOEducationLibrary.catalog else {
            add(NOComponents.label(NOL10n.text("education.unavailable"),secondary:true)); return
        }
        guard let entry = catalog.entries[species],let group = catalog.groups[entry.group] else {
            add(NOComponents.card([NOComponents.label(NOL10n.text("education.original"),style:.headline),
                                   NOComponents.label(NOL10n.text("education.originalHint"))])); return
        }
        let t = NOEducationLibrary.text
        let scope = entry.kind == .species ? "education.species" : (entry.kind == .group ? "education.group" : "education.pending")
        var overview = [NOComponents.label(NOL10n.text(scope),style:.headline),
                        NOComponents.label(t(group.title))]
        if let scientific = entry.scientificName {
            overview.append(NOComponents.label(scientific,style:.title2))
        }
        if let note = entry.taxonomyNote { overview.append(NOComponents.label(t(note),secondary:true)) }
        add(NOComponents.card(overview))
        if let note = entry.scopeNote {
            add(NOComponents.card([NOComponents.label(NOL10n.text("education.scopeNote"),style:.headline),NOComponents.label(t(note))]))
        }
        add(NOComponents.card([NOComponents.label(NOL10n.text("education.groupFact"),style:.headline),NOComponents.label(t(group.fact))]))
        if entry.kind == .species,let facts = entry.facts {
            var views: [UIView] = []
            for field in NOEducationCatalog.fields {
                views.append(NOComponents.label(NOL10n.text("education.field."+field),style:.headline))
                views.append(NOComponents.label(facts[field].map(t) ?? NOL10n.text("education.unknown"),secondary:facts[field] == nil))
                if let ids = entry.factSources?[field] {
                    let names = ids.compactMap { catalog.sources[$0] }.map { $0.organization + " · " + $0.title }
                    if !names.isEmpty { views.append(NOComponents.label(NOL10n.text("education.factSources") + ": " + names.joined(separator:"; "),secondary:true)) }
                }
            }
            add(NOComponents.card(views))
        }
        if let chain = NOLifeRelationships.scienceChain(species:species) { add(chain) }
        if let audit = NOEducationLibrary.reproductionAudit, let review = audit.entries[species]?.reproduction,
           let url = review.safeURL {
            add(NOComponents.card([
                NOComponents.label(NOL10n.text("companion.reproductionStrategy"),style:.headline),
                NOLifePresentation.field("companion.reproductionStrategy",NOL10n.text("companion.reproduction."+review.strategy)),
                NOLifePresentation.field("companion.reproductionEvidence",NOL10n.text("companion.evidence."+review.evidence)),
                NOComponents.label(NOL10n.text("companion.estimateHint"),secondary:true),
                NOComponents.label(NOL10n.text("education.checked") + ": " + audit.checkedAt,secondary:true),
                NOComponents.button(NOL10n.text("education.open"),symbol:"arrow.up.right.square") { [weak self] in
                    guard let self else { return }
                    let alert = UIAlertController(title:NOL10n.text("education.external"),message:url.host,preferredStyle:.alert)
                    alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
                    alert.addAction(UIAlertAction(title:NOL10n.text("common.ok"),style:.default) { _ in UIApplication.shared.open(url) })
                    self.present(alert,animated:true)
                }
            ]))
        }
        var tasks:[UIView]=[NOComponents.label(NOL10n.text("education.observe"),style:.headline)]
        for key in ["education.observeMotion","education.observeFood"] {
            let check=UISwitch()
            check.accessibilityLabel=NOL10n.text(key)
            let storageKey="neonocean.observation.v1."+species+"."+key
            check.isOn=UserDefaults.standard.bool(forKey:storageKey)
            check.addAction(UIAction { [weak check] _ in
                if let check { UserDefaults.standard.set(check.isOn,forKey:storageKey) }
            },for:.valueChanged)
            let prompt = NOComponents.label(NOL10n.text(key))
            prompt.isAccessibilityElement = false // The switch announces the same prompt and its state.
            let row=UIStackView(arrangedSubviews:[prompt,check])
            row.axis = .vertical
            row.alignment = .leading
            row.spacing=8
            tasks.append(row)
        }
        tasks.append(NOComponents.label(NOL10n.text("education.observeCompare"),secondary:true))
        add(NOComponents.card(tasks))
        var refs = group.sources
        if let source = entry.source { refs.insert(source,at:0) }
        if let tax = entry.taxonomySource { refs.insert(tax,at:0) }
        if let fieldSources = entry.factSources {
            for ids in fieldSources.values { refs.append(contentsOf:ids) }
        }
        var seen = Set<String>()
        var credits: [UIView] = [NOComponents.label(NOL10n.text("education.sources"),style:.headline)]
        for id in refs where seen.insert(id).inserted {
            guard let source = catalog.sources[id],let url = source.safeURL else { continue }
            credits.append(NOComponents.label(source.organization + " · " + source.title))
            credits.append(NOComponents.label(NOL10n.text("education.checked") + ": " + source.checkedAt,secondary:true))
            credits.append(NOComponents.button(NOL10n.text("education.open"),symbol:"arrow.up.right.square") { [weak self] in
                guard let self else { return }
                let alert = UIAlertController(title:NOL10n.text("education.external"),message:url.host,preferredStyle:.alert)
                alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
                alert.addAction(UIAlertAction(title:NOL10n.text("common.ok"),style:.default) { _ in UIApplication.shared.open(url) })
                self.present(alert,animated:true)
            })
        }
        credits.append(NOComponents.label(NOL10n.text("education.editorial"),secondary:true))
        add(NOComponents.card(credits))
    }
}
@MainActor
final class NOEducationIndexViewController: NOBaseViewController, UISearchBarDelegate {
    private let search = UISearchBar()
    private let results = UIStackView()
    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("education.title"))
        heading(NOL10n.text("education.title"),detail:NOL10n.text("education.separate"))
        search.placeholder = NOL10n.text("life.search"); search.delegate = self
        add(search); results.axis = .vertical; results.spacing = 8; add(results)
        draw()
    }
    func searchBar(_ searchBar: UISearchBar,textDidChange searchText: String) { draw() }
    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) { searchBar.resignFirstResponder() }
    private func draw() {
        NOLifePresentation.clear(results)
        guard let catalog = NOEducationLibrary.catalog else {
            results.addArrangedSubview(NOComponents.label(NOL10n.text("education.unavailable"))); return
        }
        let term = (search.text ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        let ids = catalog.entries.keys.sorted { NOLifePresentation.species($0).localizedStandardCompare(NOLifePresentation.species($1)) == .orderedAscending }
        for id in ids {
            guard let entry = catalog.entries[id],let group = catalog.groups[entry.group] else { continue }
            let name = NOLifePresentation.species(id)
            guard term.isEmpty || [id,name,entry.scientificName ?? "",NOEducationLibrary.text(group.title)].contains(where:{$0.localizedCaseInsensitiveContains(term)}) else { continue }
            let scope = entry.kind == .species ? "education.species" : (entry.kind == .group ? "education.group" : "education.pending")
            results.addArrangedSubview(NOComponents.row(title:name,detail:NOL10n.text(scope),symbol:"book",image:NONeonPreview.thumbnail(species:id,visual:nil)) { [weak self] in
                self?.navigationController?.pushViewController(NOEducationLibrary.page(species:id,displayName:nil),animated:true)
            })
        }
        if results.arrangedSubviews.isEmpty { results.addArrangedSubview(NOComponents.label(NOL10n.text("life.noMatch"))) }
    }
}

/// One shared renderer for creator preview, individual thumbnails and detail animation.
/// All drawings use Godot-exported coordinates; never fetch executable geometry.
@MainActor
enum NONeonPreview {
    static func tint(_ hex: String) -> UIColor {
        let rgb = UInt32(hex.dropFirst(),radix:16) ?? 0
        return UIColor(red:CGFloat((rgb >> 16)&255)/255,green:CGFloat((rgb >> 8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:1)
    }
    private static let poses: NOSharedPoseCatalog? = {
        guard let url = Bundle.main.url(forResource:"creature_poses_v2",withExtension:"json"),
              let data = try? Data(contentsOf:url),data.count <= 2_000_000,
              let value = try? JSONDecoder().decode(NOSharedPoseCatalog.self,from:data),
              (try? value.validate()) != nil else { return nil }
        return value
    }()
    private static let catalog: NOSpeciesVisualCatalog? = {
        guard let url = Bundle.main.url(forResource:"species_visual_v2",withExtension:"json"),
              let data = try? Data(contentsOf:url),data.count <= 128_000,
              let value = try? JSONDecoder().decode(NOSpeciesVisualCatalog.self,from:data),
              (try? value.validate()) != nil else { return nil }
        return value
    }()
    private static let thumbnails: NSCache<NSString,UIImage> = {
        let cache = NSCache<NSString,UIImage>()
        cache.countLimit = 160
        cache.totalCostLimit = 12*1024*1024
        return cache
    }()
    static func resolve(species: String,visual: NOCreatureVisual?) -> NOCreatureVisual? {
        if let visual,(try? visual.validate()) != nil { return visual }
        return catalog?.species[species]?.visual
    }
    static func hasShape(_ shape: String) -> Bool { poses?.shapes[shape] != nil }
    private static func stroke(_ points: [CGPoint],width: CGFloat,color: UIColor) {
        guard let first = points.first,points.count > 1 else { return }
        let p = UIBezierPath(); p.move(to:first)
        for point in points.dropFirst() { p.addLine(to:point) }
        p.lineCapStyle = .round; p.lineJoinStyle = .round
        let layers: [(CGFloat,CGFloat)] = [(3.8,0.10),(2.0,0.24),(1.0,1.0)]
        for (factor,alpha) in layers {
            color.withAlphaComponent(alpha).setStroke()
            p.lineWidth = width*factor; p.stroke()
        }
    }
    static func draw(_ shape: String, phase: Double, body: UIColor, accent: UIColor?, fin: UIColor?, pattern: Int) {
        guard phase.isFinite,let frames = poses?.shapes[shape],frames.count==12 else { return }
        let index = Int((phase.truncatingRemainder(dividingBy:2*Double.pi)/(2*Double.pi)*12).rounded())
        let frame = frames[(index+12)%12]
        for s in frame {
            let color: UIColor
            switch s.layer {
            case "body": color = body
            case "stripe": color = tint("#F4EDFF")
            case "fin": guard let fin else { continue }; color = fin
            case "stripes": guard pattern==1,let accent else { continue }; color = accent
            case "spots": guard pattern==2,let accent else { continue }; color = accent
            default: continue
            }
            stroke(s.points.map { CGPoint(x:$0[0],y:$0[1]) },width:CGFloat(s.width),color:color)
        }
        // Same generic marks as the Pi's vector fallback for advanced pack shapes.
        let authored = ["fish","shark","whale","dolphin","jelly","turtle","clownfish"]
        if !authored.contains(shape),let accent {
            let extent: CGPoint = ["orca","humpback","sperm","pilot"].contains(shape) ? CGPoint(x:38,y:14) : CGPoint(x:24,y:12)
            for i in [-1,0,1] {
                if pattern == 1 {
                    let x = CGFloat(i)*extent.x*0.55
                    stroke([.init(x:x,y:-extent.y),.init(x:x+3,y:0),.init(x:x,y:extent.y)],width:2,color:accent)
                } else if pattern == 2 {
                    let center = CGPoint(x:CGFloat(i)*extent.x*0.65,y:4*CGFloat(i%2))
                    let points = (0...22).map { j in
                        let a = Double(j)*2*Double.pi/22
                        return CGPoint(x:center.x+3*CGFloat(cos(a)),y:center.y+3*CGFloat(sin(a)))
                    }
                    stroke(points,width:1.8,color:accent)
                }
            }
            if shape=="orca",let fin {
                stroke([.init(x:-13,y:20),.init(x:-32,y:36),.init(x:-44,y:26),.init(x:-32,y:17)],width:2.6,color:fin)
            }
        }
    }
    private static func image(_ visual: NOCreatureVisual,size: CGSize,frame: Int,thumbnail: Bool) -> UIImage? {
        guard hasShape(visual.shape) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = false
        return UIGraphicsImageRenderer(size:size,format:format).image { context in
            tint("#031D35").setFill()
            UIBezierPath(roundedRect:CGRect(origin:.zero,size:size),cornerRadius:thumbnail ? 10 : 16).fill()
            let ctx = context.cgContext
            ctx.translateBy(x:size.width/2,y:size.height/2)
            // Fit each species into the card; growth is relative to its own adult geometry.
            // Keep tiny juveniles legible in thumbnails. Not a cross-species size chart.
            let growth = max(thumbnail ? 0.55 : 0.24,min(1.0,visual.growth/1.4))
            let scale = min(size.width,size.height)/208*CGFloat(growth)
            ctx.scaleBy(x:scale,y:scale)
            let appearance = visual.appearance
            let pattern = appearance.map { $0.pattern=="stripes" ? 1 : ($0.pattern=="spots" ? 2 : 0) } ?? 0
            draw(visual.shape,phase:Double(frame)*2*Double.pi/12,body:tint(visual.color),
                 accent:appearance.map{tint($0.accent)},fin:appearance.map{tint($0.finColor)},pattern:pattern)
        }.withRenderingMode(.alwaysOriginal)
    }
    static func thumbnail(species: String,visual: NOCreatureVisual?) -> UIImage? {
        guard var value = resolve(species:species,visual:visual) else { return nil }
        // Quantize growth only for bounded thumbnail reuse.
        let bucket = (value.growth*20).rounded()/20
        value = .init(revision:value.revision,shape:value.shape,color:value.color,scale:value.scale,growth:bucket,appearance:value.appearance)
        let a = value.appearance
        let key = "\(value.shape)|\(value.color)|\(bucket)|\(a?.pattern ?? "")|\(a?.accent ?? "")|\(a?.finColor ?? "")" as NSString
        if let cached = thumbnails.object(forKey:key) { return cached }
        guard let rendered = image(value,size:CGSize(width:84,height:64),frame:0,thumbnail:true) else { return nil }
        thumbnails.setObject(rendered,forKey:key,cost:84*64*4*4)
        return rendered
    }
    static func detail(species: String,visual: NOCreatureVisual?) -> NOAnimatedCreatureImageView? {
        guard let value = resolve(species:species,visual:visual),
              let first = image(value,size:CGSize(width:300,height:170),frame:0,thumbnail:false) else { return nil }
        let view = NOAnimatedCreatureImageView(image:first)
        view.contentMode = .scaleAspectFit
        view.heightAnchor.constraint(equalToConstant:170).isActive = true
        view.isAccessibilityElement = false
        do {
            // Keep one bounded set of frames for this detail, so toggling Reduce
            // Motion can resume without rebuilding or fetching the individual.
            view.animationImages = [first] + (1..<12).compactMap { image(value,size:CGSize(width:300,height:170),frame:$0,thumbnail:false) }
            var rate = 7.0
            if ["whale","orca","turtle","humpback","sperm"].contains(value.shape) { rate = 2.4 }
            if ["shrimp","krill","pilot"].contains(value.shape) { rate = 12 }
            if ["squid","jelly","anemone"].contains(value.shape) { rate = 2 }
            if value.shape=="octopus" { rate = 3 }
            if value.shape=="seaweed" { rate = 1.2 }
            if ["crab","hermit"].contains(value.shape) { rate = 8 }
            view.animationDuration = 2*Double.pi/rate
        }
        return view
    }
}
@MainActor
final class NOAnimatedCreatureImageView: UIImageView {
    private var observing = false
    var previewEnabled = false
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if !observing {
            observing = true
            let center = NotificationCenter.default
            center.addObserver(self,selector:#selector(updateAnimation),name:UIApplication.didBecomeActiveNotification,object:nil)
            center.addObserver(self,selector:#selector(stopPreview),name:UIApplication.willResignActiveNotification,object:nil)
            center.addObserver(self,selector:#selector(updateAnimation),name:UIAccessibility.reduceMotionStatusDidChangeNotification,object:nil)
        }
        updateAnimation()
    }
    @objc func stopPreview() { stopAnimating() }
    @objc func updateAnimation() {
        if previewEnabled,window != nil,UIApplication.shared.applicationState == .active,
           !UIAccessibility.isReduceMotionEnabled,(animationImages?.count ?? 0)>1 {
            if !isAnimating { startAnimating() }
        } else { stopAnimating() }
    }
}
