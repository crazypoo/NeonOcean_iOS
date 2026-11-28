import UIKit
import PToolsTheme
import PToolsContentState

@MainActor
final class NODashboardViewController: NODeviceAwareViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        setTitle(NOL10n.text("tab.dashboard"))
        heading("NeonOcean", detail: NOL10n.text("dashboard.subtitle"))
        addDeviceStatus()
        add(NOComponents.card([
            NOComponents.label(NOL10n.text("dashboard.device"), style: .headline),
            NOComponents.label(NOL10n.text("dashboard.unavailable"), secondary: true)
        ]))
        add(NOComponents.card([
            NOComponents.label(NOL10n.text("dashboard.ecology"), style: .headline),
            NOComponents.label(NOL10n.text("dashboard.unavailable"), secondary: true)
        ]))
    }
}

@MainActor
final class NOMarineLifeViewController: NODeviceAwareViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        setTitle(NOL10n.text("tab.life"))
        heading(NOL10n.text("life.heading"), detail: NOL10n.text("life.subtitle"))
        addDeviceStatus()
    }
}

@MainActor
final class NOScenesViewController: NODeviceAwareViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        setTitle(NOL10n.text("tab.scenes"))
        heading(NOL10n.text("scenes.heading"), detail: NOL10n.text("scenes.subtitle"))
        addDeviceStatus()
    }
}

@MainActor
final class NOSettingsViewController: NODeviceAwareViewController {
    private let openDiagnostics: @MainActor () -> Void

    init(deviceSession: NODeviceSession, openDiagnostics: @escaping @MainActor () -> Void) {
        self.openDiagnostics = openDiagnostics
        super.init(deviceSession: deviceSession)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        setTitle(NOL10n.text("tab.settings"))
        heading(NOL10n.text("tab.settings"))
        addDeviceStatus()
        add(NOComponents.card([
            NOComponents.row(title: NOL10n.text("settings.diagnostics"), detail: NOL10n.text("settings.diagnostics.detail"), symbol: "waveform.path.ecg", action: openDiagnostics),
            NOComponents.row(title: NOL10n.text("settings.language"), detail: NOL10n.text("settings.language.detail"), symbol: "globe") {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            },
            NOComponents.row(title: NOL10n.text("settings.about"), detail: NOAppConfig.version, symbol: "info.circle") { [weak self] in
                guard let self else { return }
                let about = NOAboutViewController()
                NOComponents.sheet(from: self, content: NONavigationController(rootViewController: about))
            }
        ]))
    }
}

@MainActor
final class NOAboutViewController: NOBaseViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        setTitle(NOL10n.text("settings.about"))
        heading("NeonOcean", detail: NOAppConfig.version)
        add(NOComponents.label(NOL10n.text("about.description"), secondary: true))
        add(NOComponents.label("PTools " + String(NOAppConfig.ptoolsRevision.prefix(7)), style: .caption1, secondary: true))
        add(NOComponents.label("Raspberry " + String(NOAppConfig.raspberryRevision.prefix(7)), style: .caption1, secondary: true))
        add(NOComponents.button(NOL10n.text("common.close")) { [weak self] in self?.dismiss(animated: true) })
    }
}

@MainActor
final class NOFeedingEntryViewController: NODeviceAwareViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        setTitle(NOL10n.text("feeding.title"))
        heading(NOL10n.text("feeding.title"), detail: NOL10n.text("feeding.subtitle"))
        addDeviceStatus()
        let start = NOComponents.button(NOL10n.text("feeding.start"), symbol: "fork.knife") {}
        start.isEnabled = false
        add(start)
        add(NOComponents.label(NOL10n.text("ble.feedingPending"), secondary: true))
        add(NOComponents.button(NOL10n.text("common.close")) { [weak self] in self?.dismiss(animated: true) })
    }
}
