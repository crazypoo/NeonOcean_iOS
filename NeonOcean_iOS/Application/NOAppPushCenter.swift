import UIKit
@preconcurrency import UserNotifications

// English: The push center owns only permission, token receipt and redacted deep-link routing.
// Español: El centro de push solo gestiona permisos, recepción del token y rutas redactadas.
// 中文：推送中心只负责权限、令牌接收和脱敏深链接路由。
@MainActor
final class NOAppPushCenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NOAppPushCenter()

    private let center = UNUserNotificationCenter.current()
    private let pendingKey = "neonocean.push.pendingRoute.v1"
    private var configured = false
    private(set) var deviceToken: Data?
    private(set) var registrationError: String?
    private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    var routeHandler: ((NOPushV1.Route) -> Bool)?

    var tokenDigest: String? { deviceToken.map(NOPushV1.endpointDigest) }

    func configure() {
        guard !configured else { return }
        configured = true
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "neonocean.event", actions: [], intentIdentifiers: [], options: [])
        ])
        Task { [weak self] in await self?.refreshAuthorization() }
    }

    func requestAuthorization() async -> Bool {
        configure()
        let granted: Bool
        do {
            granted = try await center.requestAuthorization(options: [.alert, .badge, .sound])
        } catch {
            granted = false
        }
        await refreshAuthorization()
        return granted
    }

    func receiveDeviceToken(_ token: Data) {
        guard !token.isEmpty else { return }
        deviceToken = token
        registrationError = nil
    }

    func receiveRegistrationError(_ error: Error) {
        registrationError = String(describing: error)
    }

    func receive(userInfo: [AnyHashable: Any]) {
        guard let route = NOPushV1.route(from: userInfo) else { return }
        accept(route)
    }

    func pendingRoute() -> NOPushV1.Route? {
        guard let data = UserDefaults.standard.data(forKey: pendingKey),
              let route = try? JSONDecoder().decode(NOPushV1.Route.self, from: data), route.valid else {
            UserDefaults.standard.removeObject(forKey: pendingKey)
            return nil
        }
        return route
    }

    func clearPendingRoute() {
        UserDefaults.standard.removeObject(forKey: pendingKey)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let route = NOPushV1.route(from: notification.request.content.userInfo)
        completionHandler([.banner, .badge, .sound])
        Task { @MainActor [weak self] in
            if let route { self?.accept(route) }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let route = NOPushV1.route(from: response.notification.request.content.userInfo)
        completionHandler()
        Task { @MainActor [weak self] in
            if let route { self?.accept(route) }
        }
    }

    private func refreshAuthorization() async {
        let settings = await center.notificationSettings()
        authorizationStatus = settings.authorizationStatus
        if settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    private func accept(_ route: NOPushV1.Route) {
        guard route.valid else { return }
        guard let data = try? JSONEncoder().encode(route) else { return }
        UserDefaults.standard.set(data, forKey: pendingKey)
        if routeHandler?(route) == true {
            UserDefaults.standard.removeObject(forKey: pendingKey)
        }
    }
}
