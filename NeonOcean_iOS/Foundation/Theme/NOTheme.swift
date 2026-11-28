import UIKit
import ptools
import PToolsTheme

@MainActor
enum NOTheme {
    private static func color(_ r: Double, _ g: Double, _ b: Double) -> PTAdaptiveColor {
        .init(light: .init(red: r, green: g, blue: b))
    }

    static let resolver = PTThemeResolver(theme: .init(colors: .init(
        backgroundPrimary: color(0.035, 0.075, 0.12),
        backgroundSecondary: color(0.055, 0.11, 0.17),
        surface: color(0.075, 0.15, 0.22),
        surfaceElevated: color(0.10, 0.20, 0.29),
        textPrimary: color(0.94, 0.98, 1),
        textSecondary: color(0.65, 0.77, 0.84),
        separator: color(0.19, 0.32, 0.40),
        accent: color(0.35, 0.91, 0.83),
        success: color(0.36, 0.85, 0.65),
        warning: color(1, 0.73, 0.35),
        danger: color(1, 0.44, 0.47)
    )))

    static func color(_ token: PTColorToken) -> UIColor { resolver.color(token) }
    static func font(_ style: UIFont.TextStyle) -> UIFont { .preferredFont(forTextStyle: style) }

    static func configureFramework() {
        let config = PTAppBaseConfig.share
        config.navBackgroundColor = color(.backgroundPrimary)
        config.navTitleTextColor = color(.textPrimary)
        config.navTitleFont = font(.headline)
        config.navLargeTitleFont = font(.largeTitle)
        config.tabNormalColor = color(.textSecondary)
        config.tabSelectedColor = color(.accent)
        config.tabNormalFont = .preferredFont(forTextStyle: .caption2)
        config.tabSelectedFont = .preferredFont(forTextStyle: .caption2)
        config.tab26Mode = false
        config.tabSelectedMetail = true
        config.tabSelectedMetailColor = color(.surfaceElevated)
        config.tabbarCenterMetail = true
        config.tabbarCenterBGColor = color(.surfaceElevated)
        config.tabbarCenterButtonSize = 56
        config.tabbarCenterName = NOL10n.text("feeding.title")
        config.tabbarCenterNameColor = color(.accent)
        config.tabbarCenterNameFont = .preferredFont(forTextStyle: .caption2)
        config.tabbarScrollEnabled = false
        config.adaptiveBarPresentationPolicy = .legacyClassic
    }
}
