import UIKit
import PToolsTheme
import ptools

@MainActor
final class NOTabBarController: PTBaseTabBarViewController {
    private weak var diagnostics: NOPreflightViewController?
    private weak var feeding: NOFeedingEntryViewController?
    let deviceSession = NODeviceSession()

    override func viewDidLoad() {
        super.viewDidLoad()
        adaptiveBarPresentationPolicy = .legacyClassic
        view.backgroundColor = NOTheme.color(.backgroundPrimary)
        let pages: [UIViewController] = [
            NODashboardViewController(deviceSession: deviceSession), NOMarineLifeViewController(deviceSession: deviceSession),
            NOScenesViewController(deviceSession: deviceSession), NOSettingsViewController(deviceSession: deviceSession, openDiagnostics: { [weak self] in self?.openDiagnostics() })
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
        // PTActionTask is Sendable but not MainActor-isolated. Capture only
        // an actor-isolated bridge, never the UIKit controller itself.
        let centerAction = CenterAction(owner: self)
        ptCustomBar.didTapCenter = { [centerAction] in
            Task { @MainActor in centerAction.invoke() }
        }
        ptCustomBar.select(0)
    }

    @MainActor
    private final class CenterAction {
        private weak var owner: NOTabBarController?

        init(owner: NOTabBarController) { self.owner = owner }

        func invoke() { owner?.openFeeding() }
    }

    private func openFeeding() {
        guard presentedViewController == nil else { return }
        let feeding = NOFeedingEntryViewController(deviceSession: deviceSession)
        self.feeding = feeding
        let nav = NONavigationController(rootViewController: feeding)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    private func openDiagnostics() {
        guard presentedViewController == nil else { return }
        let diagnostics = NOPreflightViewController(deviceSession: deviceSession)
        self.diagnostics = diagnostics
        let nav = NONavigationController(rootViewController: diagnostics)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    func stopMotion() {
        diagnostics?.stopLiveTest()
        diagnostics?.stopMotion()
        feeding?.stopForLifecycle()
        deviceSession.stopFeeding()
    }
    func pauseForBackground() {
        diagnostics?.stopLiveTest()
        diagnostics?.stopMotion()
        feeding?.stopForLifecycle()
        deviceSession.pauseForBackground()
    }
    // Permanent scene teardown, not ordinary screen lock or app switching.
    func stopHardware() {
        diagnostics?.stopHardware()
        feeding?.stopForLifecycle()
        deviceSession.suspend()
    }

    func resumeHardware() { deviceSession.activate() }
}
