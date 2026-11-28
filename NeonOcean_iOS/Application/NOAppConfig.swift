import Foundation

/// Shared value-only application configuration; no fake device or metrics.
nonisolated enum NOAppConfig {
    static let minimumOS = "17.0"
    static let contentMaxWidth: Double = 640
    static let raspberryRevision = "2ebe93e007e571d451c5e294a37a038399047e0f"
    static let ptoolsRevision = "feea06632856c93cdee8ec589d3ca5d387b70a7a"

    static var version: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(version) (\(build))"
    }
}
