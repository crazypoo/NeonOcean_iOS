import UIKit
@preconcurrency import UserNotifications

// English: The push center owns only permission, token receipt and redacted deep-link routing.
// Español: El centro de push solo gestiona permisos, recepción del token y rutas redactadas.
// 中文：推送中心只负责权限、令牌接收和脱敏深链接路由。
@MainActor
final class NOAppPushCenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NOAppPushCenter()
    static let tokenDidChangeNotification = Notification.Name("NOAppPushCenter.tokenDidChange")
    static let authorizationDidChangeNotification = Notification.Name("NOAppPushCenter.authorizationDidChange")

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
            // The Pi currently sends the generic event category. Register the
            // finer categories now so a future localized payload can opt in
            // without another app update; there are intentionally no actions
            // that could mutate aquarium state from a notification.
            UNNotificationCategory(identifier: "neonocean.event", actions: [], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "neonocean.lifecycle", actions: [], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "neonocean.ecology", actions: [], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "neonocean.social", actions: [], intentIdentifiers: [], options: [])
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

    /// APNs registration is asynchronous and the system may deliver the
    /// token just after the permission sheet closes. Callers that reconcile a
    /// Pi subscription can wait briefly without retaining the raw token.
    func waitForDeviceToken(timeout: Duration = .seconds(4)) async -> Data? {
        configure()
        if let deviceToken { return deviceToken }
        if authorizationStatus == .authorized || authorizationStatus == .provisional {
            UIApplication.shared.registerForRemoteNotifications()
        }
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let deviceToken { return deviceToken }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return nil }
        }
        return deviceToken
    }

    func receiveDeviceToken(_ token: Data) {
        guard !token.isEmpty else { return }
        let previous = tokenDigest
        deviceToken = token
        registrationError = nil
        if previous != tokenDigest {
            NotificationCenter.default.post(name: Self.tokenDidChangeNotification, object: self)
        }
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
        let changed = authorizationStatus != settings.authorizationStatus
        authorizationStatus = settings.authorizationStatus
        if changed {
            NotificationCenter.default.post(name: Self.authorizationDidChangeNotification, object: self)
        }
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
