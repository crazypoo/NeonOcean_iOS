import UIKit

@MainActor
final class NOAppCoordinator {
    private let window: UIWindow
    private var root: NOTabBarController?

    init(window: UIWindow) { self.window = window }

    func start() {
        NOTheme.configureFramework()
        window.overrideUserInterfaceStyle = .dark
        let root = NOTabBarController()
        self.root = root
        window.rootViewController = root
        window.makeKeyAndVisible()
    }

    func resumeHardware() { root?.resumeHardware() }
    func stopMotion() { root?.stopMotion() }
    func pauseForBackground() { root?.pauseForBackground() }
    func stopHardware() { root?.stopHardware() }
}
