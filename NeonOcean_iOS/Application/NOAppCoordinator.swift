import UIKit

@MainActor
final class NOAppCoordinator {
    private let window: UIWindow
    private var root: NOTabBarController?

    init(window: UIWindow) { self.window = window }

    func start() {
        NOTheme.configureFramework()
        let push = NOAppPushCenter.shared
        push.configure()
        push.routeHandler = { [weak self] route in self?.handlePush(route) ?? false }
        window.overrideUserInterfaceStyle = .dark
        let root = NOTabBarController()
        self.root = root
        window.rootViewController = root
        window.makeKeyAndVisible()
        deliverPendingPush()
    }

    func resumeHardware() {
        root?.resumeHardware()
        deliverPendingPush()
    }
    func stopMotion() { root?.stopMotion() }
    func pauseForBackground() { root?.pauseForBackground() }
    func stopHardware() { root?.stopHardware() }

    private func deliverPendingPush() {
        let push = NOAppPushCenter.shared
        guard let pending = push.pendingRoute(), handlePush(pending) else { return }
        push.clearPendingRoute()
    }

    private func handlePush(_ route: NOPushV1.Route) -> Bool {
        guard route.valid, let root, root.viewIfLoaded?.window != nil else { return false }
        let presenter = root.presentedViewController ?? root
        let message = [
            NOL10n.text("push.route.world") + ": " + route.worldId,
            NOL10n.text("push.route.event") + ": " + NOL10n.text(NOPushV1.localizationKey(for: route.kind)),
            NOL10n.text("push.route.sequence") + ": " + String(route.sequence),
            NOL10n.text("push.route.snapshot") + ": " + String(route.snapshotId)
        ].joined(separator: "\n")
        NOComponents.alert(from: presenter, title: NOL10n.text("push.route.title"), message: message)
        return true
    }
}
