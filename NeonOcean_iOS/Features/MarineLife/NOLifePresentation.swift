import UIKit

@MainActor
enum NOLifePresentation {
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
