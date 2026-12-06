import UIKit
import PToolsTheme
import PToolsContentState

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
        titleSet(NOL10n.text("tab.settings"))
        heading(NOL10n.text("tab.settings"))
        addDeviceStatus()
        add(NOComponents.card([
            NOComponents.row(title:NOL10n.text("platform.title"),detail:NOL10n.text("platform.settingsHint"),symbol:"globe") { [weak self] in
                guard let self else { return }
                self.navigationController?.pushViewController(NOPlatformOverviewViewController(deviceSession:self.deviceSession),animated:true)
            },
            NOComponents.row(title:NOL10n.text("graphics.title"),detail:NOL10n.text("graphics.settingsHint"),symbol:"display") { [weak self] in
                guard let self else { return }
                self.navigationController?.pushViewController(NOGraphicsViewController(deviceSession:self.deviceSession),animated:true)
            }
        ]))
        add(NOComponents.card([
            NOComponents.row(title:NOL10n.text("ota.title"),detail:NOL10n.text("ota.settingsHint"),symbol:"shippingbox") { [weak self] in
                guard let self else { return }
                self.navigationController?.pushViewController(NOResourceOTAViewController(deviceSession:self.deviceSession),animated:true)
            },
            NOComponents.row(title:NOL10n.text("software.title"),detail:NOL10n.text("software.settingsHint"),symbol:"arrow.triangle.2.circlepath") { [weak self] in
                guard let self else { return }
                self.navigationController?.pushViewController(NOSoftwareOTAViewController(deviceSession:self.deviceSession),animated:true)
            }
        ]))
        add(NOComponents.card([
            NOComponents.row(title: NOL10n.text("settings.notifications"), detail: NOL10n.text("settings.notifications.detail"), symbol: "bell") { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let granted = await NOAppPushCenter.shared.requestAuthorization()
                    let key = granted ? "settings.notifications.enabled" : "settings.notifications.denied"
                    NOComponents.alert(from: self, title: NOL10n.text("settings.notifications"), message: NOL10n.text(key))
                }
            },
            NOComponents.row(title: NOL10n.text("settings.diagnostics"), detail: NOL10n.text("settings.diagnostics.detail"), symbol: "waveform.path.ecg", action: openDiagnostics),
            NOComponents.row(title: NOL10n.text("settings.language"), detail: NOL10n.text("settings.language.detail"), symbol: "globe") {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            },
            NOComponents.row(title: NOL10n.text("settings.about"), detail: NOAppConfig.version, symbol: "info.circle") { [weak self] in
                guard let self else { return }
                let about = NOAboutViewController(deviceSession: self.deviceSession)
                NOComponents.sheet(from: self, content: NONavigationController(rootViewController: about))
            }
        ]))
    }
}

@MainActor
final class NOAboutViewController: NODeviceAwareViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("settings.about"))
        heading("NeonOcean", detail: NOAppConfig.version)
        add(NOComponents.label(NOL10n.text("about.description"), secondary: true))
        add(NOComponents.label("PTools " + String(NOAppConfig.ptoolsRevision.prefix(7)), style: .caption1, secondary: true))
        add(NOComponents.label("Raspberry " + String(NOAppConfig.raspberryRevision.prefix(7)), style: .caption1, secondary: true))
        add(NOComponents.button(NOL10n.text("common.close")) { [weak self] in self?.dismiss(animated: true) })
    }
}

