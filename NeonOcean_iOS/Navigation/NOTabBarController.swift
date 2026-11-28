import UIKit
import PToolsTheme
import ptools

@MainActor
final class NOTabBarController: PTBaseTabBarViewController {
    private var diagnostics: NOPreflightViewController?

    override func viewDidLoad() {
        super.viewDidLoad()
        adaptiveBarPresentationPolicy = .legacyClassic
        view.backgroundColor = NOTheme.color(.backgroundPrimary)
        let pages: [UIViewController] = [
            NODashboardViewController(), NOMarineLifeViewController(),
            NOScenesViewController(), NOSettingsViewController(openDiagnostics: { [weak self] in self?.openDiagnostics() })
        ]
        let items = zip(NOTab.allCases, pages).map { tab, page in
            let nav = NONavigationController(rootViewController: page)
            let title = NOL10n.text(tab.titleKey)
            nav.tabBarItem.title = title
            let content = PTTabBarImageContent(
                normal: NOComponents.icon(tab.icon, color: NOTheme.color(.textSecondary)),
                selected: NOComponents.icon(tab.icon, color: NOTheme.color(.accent))
            )
            return PTTabBarItemConfig(identifier: tab.rawValue, title: title, content: content, viewController: nav)
        }
        configure(items: items)
        let center = PTTabBarImageContent(normal: NOComponents.icon("fork.knife"))
        ptCustomBar.setup(configs: items, layoutStyle: .centerRaised, centerContent: center)
        centerRaisedSet = true
        ptCustomBar.didTapCenter = { [weak self] in self?.openFeeding() }
        ptCustomBar.select(0)
    }

    private func openFeeding() {
        guard presentedViewController == nil else { return }
        let feeding = NOFeedingEntryViewController()
        let nav = NONavigationController(rootViewController: feeding)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    private func openDiagnostics() {
        guard presentedViewController == nil else { return }
        let diagnostics = NOPreflightViewController()
        self.diagnostics = diagnostics
        let nav = NONavigationController(rootViewController: diagnostics)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    func stopMotion() { diagnostics?.stopMotion() }
    func stopHardware() { diagnostics?.stopHardware() }
}
