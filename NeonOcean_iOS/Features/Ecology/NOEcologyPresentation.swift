import UIKit

@MainActor
enum NOEcologyPresentation {
    /// Presentation only: preserve canonical shape IDs for server filtering.
    static func bodyType(_ id:String) -> String {
        let key="population.shape."+id
        let value=NOL10n.text(key)
        return value==key ? NOL10n.text("population.shape.unknown") : value
    }

    static func term(_ prefix: String,_ raw: String) -> String {
        let key = "eco." + prefix + "." + raw
        let name = NOL10n.text(key)
        return name == key ? raw : name
    }
    static func searchText<Row: NOEcologyRow>(_ row: Row) -> String {
        if let e = row as? NOLifeEvent {
            var parts = [e.type,e.uuid,e.text,term("event",e.type),term("category",e.category)]
            parts.append(contentsOf:[e.cause,e.kind,e.site,e.opponent,e.target,e.partner,e.partnerUUID].compactMap{$0})
            parts.append(contentsOf:e.parents ?? [])
            return parts.joined(separator:" ")
        }
        if let t = row as? NOTerritoryRecord {
            return [t.id,t.kind,term("territory",t.kind),t.owner,t.source].joined(separator:" ")
        }
        if let r = row as? NOSocialRecord {
            return [r.a,r.b,r.kind,term("relation",r.kind),r.dominant].joined(separator:" ")
        }
        return ""
    }
    static func card<Row: NOEcologyRow>(_ row: Row,open: @escaping @MainActor (String)->Void) -> UIView {
        let f = NOLifePresentation.self
        func link(_ key: String,_ id: String) -> UIView {
            if id.isEmpty { return f.field(key,NOL10n.text("life.none")) }
            return NOComponents.row(title:NOL10n.text(key),detail:id,symbol:"arrow.turn.down.right") { open(id) }
        }
        func coordinate(_ p: NOEcologyPosition) -> String {
            p.coordinates.map(f.number).joined(separator:", ")
        }
        if let e = row as? NOLifeEvent {
            var views: [UIView] = [
                NOComponents.label(term("event",e.type),style:.headline),
                f.field("eco.category",term("category",e.category)),
                f.field("eco.eventTime",f.age(e.lifeTime)),
                link("eco.subject",e.uuid),
                f.field("eco.position",coordinate(e.position))
            ]
            if let cause = e.cause { views.append(f.field("life.deathCause",term("cause",cause))) }
            if let kind = e.kind { views.append(f.field("eco.broodKind",term("brood",kind))) }
            if let count = e.count { views.append(f.field("eco.broodCount",String(count))) }
            if let site = e.site { views.append(f.field("eco.site",site)) }
            if let cooperative = e.cooperative { views.append(f.field("eco.cooperative",f.yes(cooperative))) }
            if let target = e.target { views.append(link("eco.target",target)) }
            if let opponent = e.opponent { views.append(link("eco.opponent",opponent)) }
            if let partner = e.partner ?? e.partnerUUID { views.append(link("life.partner",partner)) }
            for parent in e.parents ?? [] { views.append(link("life.parents",parent)) }
            return NOComponents.card(views)
        }
        if let t = row as? NOTerritoryRecord {
            return NOComponents.card([
                NOComponents.label(term("territory",t.kind),style:.headline),
                f.field("eco.site",t.id),f.field("eco.position",coordinate(t.pos)),
                f.field("eco.radius",f.number(t.radius)),
                f.field("eco.occupancy",NOL10n.text(t.owner.isEmpty ? "eco.vacant" : "eco.occupied")),
                link("eco.holder",t.owner),link("eco.source",t.source),
                f.field("eco.awaySince",t.awaySince < 0 ? NOL10n.text("life.none") : f.age(t.awaySince)),
                NOComponents.label(NOL10n.text("eco.siteUnits"),secondary:true)
            ])
        }
        if let r = row as? NOSocialRecord {
            var views: [UIView] = [
                NOComponents.label(term("relation",r.kind),style:.headline),
                link("eco.endpointA",r.a),link("eco.endpointB",r.b),link("eco.dominant",r.dominant),
                f.field("eco.interactions",String(r.interactions)),f.field("eco.lastSeen",f.age(r.lastSeen))
            ]
            for (key,score) in [("eco.familiarity",r.familiarity),("eco.affinity",r.affinity),("eco.rivalry",r.rivalry)] {
                let signed = key == "eco.affinity"
                views.append(f.field(key,f.number(score) + (signed ? " (−100…100)" : "/100")))
                // Do not present negative affinity as a positive progress bar.
                if !signed {
                    let bar = UIProgressView(progressViewStyle:.default)
                    bar.progress = Float(score/100)
                    views.append(bar)
                }
            }
            views.append(NOComponents.label(NOL10n.text("eco.relationScores"),secondary:true))
            return NOComponents.card(views)
        }
        return NOComponents.label(NOL10n.text("device.error.protocol"),secondary:true)
    }
}
