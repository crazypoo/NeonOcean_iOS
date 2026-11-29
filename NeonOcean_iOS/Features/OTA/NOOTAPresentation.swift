import UIKit

@MainActor
enum NOOTAPresentation {
    static func error(_ error: Error) -> String {
        guard let error = error as? NOOTAError else { return NOLifePresentation.error(error) }
        switch error {
        case .invalid: return "ota.invalid"
        case .busy: return "device.error.busy"
        case .unavailable: return "ota.unavailable"
        case .disconnected: return "device.error.interrupted"
        case .uncertain: return "ota.uncertain"
        case .timeout: return "ota.timeout"
        case .storage: return "ota.storage"
        case .creatorConflict: return "ota.creatorConflict"
        case .creatorUnavailable: return "ota.creatorUnavailable"
        case .rejected(let status): return "ota.rejected." + String(status.rawValue)
        }
    }
    static func confirm(_ controller: UIViewController,key: String,destructive: Bool = false,action: @escaping @MainActor ()->Void) {
        guard controller.presentedViewController == nil else { return }
        let alert = UIAlertController(title:NOL10n.text("common.ok"),message:NOL10n.text(key),preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        alert.addAction(UIAlertAction(title:NOL10n.text("common.ok"),style:destructive ? .destructive : .default) { _ in action() })
        controller.present(alert,animated:true)
    }
}
