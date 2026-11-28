import UIKit

@MainActor
final class NOAppCoordinator {
    private let window: UIWindow
    private let root = NOPreflightViewController()

    init(window: UIWindow) { self.window = window }

    func start() {
        window.rootViewController = root
        window.makeKeyAndVisible()
    }

    func stopMotion() { root.stopMotion() }
    func stopHardware() { root.stopHardware() }
}
