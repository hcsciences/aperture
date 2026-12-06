import ApertureKit
import SwiftUI
import UIKit
import UserNotifications

/// Where tapping a notification goes.
enum PushTarget: Hashable, Sendable {
    case post(Int)
    case conversation(Int)
    case profile(String)
    case activity

    /// From what the notification extension put in `userInfo` (see `PushContent.userInfo`).
    init(userInfo: [AnyHashable: Any]) {
        if let id = userInfo["conversation_id"] as? Int {
            self = .conversation(id)
        } else if let id = userInfo["post_id"] as? Int {
            self = .post(id)
        } else if let name = userInfo["username"] as? String, userInfo["kind"] as? String == "follow" {
            self = .profile(name)
        } else {
            self = .activity
        }
    }

    var route: Route {
        switch self {
        case .post(let id): .postID(id)
        case .conversation(let id): .conversationID(id)
        case .profile(let name): .profile(name)
        case .activity: .notifications
        }
    }
}

/// UIKit's half of notifications: the device token, and taps on notifications. It owns the
/// `AppModel`, so both can reach it.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    let app = AppModel()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { await app.received(deviceToken: hex) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        app.pushProblem = "Notifications couldn't be turned on: \(error.localizedDescription)"
    }

    /// While the app is open, notifications still show as a banner.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let target = PushTarget(userInfo: response.notification.request.content.userInfo)
        await MainActor.run { app.openRequest = target }
    }
}

extension AppModel {
    /// Which of Apple's push services this build's tokens belong to.
    static var pushEnvironment: PushEnvironment {
        #if DEBUG
            .sandbox
        #else
            .production
        #endif
    }

    /// Turns notifications on (asking iOS first) or off for this device.
    func setNotifications(_ on: Bool) async {
        pushProblem = nil
        notificationsWanted = on
        guard on else {
            notificationsEnabled = false
            try? await service?.unregisterPush()
            try? await UNUserNotificationCenter.current().setBadgeCount(0)
            return
        }
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .badge, .sound])) ?? false
        guard granted else {
            notificationsEnabled = false
            notificationsWanted = false
            pushProblem = "Notifications are off for Tinroll. Turn them on in the Settings app, under Notifications."
            return
        }
        notificationsEnabled = true
        UIApplication.shared.registerForRemoteNotifications()
    }

    /// Signing in again: if notifications were on before signing out and iOS still allows
    /// them, turn them back on (a new key; sign-out deleted the old one). iOS isn't asked
    /// again: if its permission was withdrawn, the toggle simply stays off.
    func restorePushAfterSignIn() async {
        guard notificationsWanted, !isDemo else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized else { return }
        notificationsEnabled = true
        UIApplication.shared.registerForRemoteNotifications()
    }

    /// After launch or sign-in: Apple can change a device's token, so ask for it again.
    func refreshPushRegistration() async {
        guard notificationsEnabled, !isDemo else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized else { return }
        UIApplication.shared.registerForRemoteNotifications()
    }

    func received(deviceToken: String) async {
        guard notificationsEnabled, let service, !isDemo else { return }
        do {
            let key = try PushKeyStore().loadOrCreate()
            try await service.registerPush(token: deviceToken, environment: Self.pushEnvironment, key: key)
        } catch {
            pushProblem = handle(error)
        }
    }

    /// Keeps the app icon's badge in step with what's unread.
    func updateBadge() {
        guard notificationsEnabled else { return }
        let count = unreadNotifications + unreadConversations
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(count) }
    }

    /// Signing out: this device's key goes, and so do its notifications. `notificationsWanted`
    /// stays, for the next sign-in.
    func forgetPush() {
        notificationsEnabled = false
        PushKeyStore().clear()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(0) }
    }
}
