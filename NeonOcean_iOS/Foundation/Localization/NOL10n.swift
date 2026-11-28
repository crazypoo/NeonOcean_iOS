import Foundation

/// Bundle language selection uses iOS per-app language settings.
nonisolated enum NOL10n {
    static func text(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: key, table: nil)
    }
}

nonisolated enum NOTab: String, CaseIterable, Sendable {
    case dashboard, life, scenes, settings

    var titleKey: String {
        switch self {
        case .dashboard: "tab.dashboard"
        case .life: "tab.life"
        case .scenes: "tab.scenes"
        case .settings: "tab.settings"
        }
    }

    var icon: String {
        switch self {
        case .dashboard: "house"
        case .life: "fish"
        case .scenes: "water.waves"
        case .settings: "gearshape"
        }
    }
}
