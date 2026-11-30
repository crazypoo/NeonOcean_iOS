import UIKit

@MainActor
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var coordinator: NOAppCoordinator?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        let coordinator = NOAppCoordinator(window: window)
        self.window = window
        self.coordinator = coordinator
        coordinator.start()
    }

    func sceneDidBecomeActive(_ scene: UIScene) { coordinator?.resumeHardware() }
    func sceneWillResignActive(_ scene: UIScene) { coordinator?.stopMotion() }
    func sceneDidEnterBackground(_ scene: UIScene) { coordinator?.pauseForBackground() }
    func sceneDidDisconnect(_ scene: UIScene) {
        coordinator?.stopHardware()
        coordinator = nil
        window = nil
    }
}
