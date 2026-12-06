import ApertureKit
import UserNotifications

/// Decrypts each notification before it's shown. Apple delivers a generic "New activity" with
/// the encrypted notification attached (`e`); this opens it with the key the app registered with
/// its server and shows what actually happened. If anything fails, the generic alert stands.
final class NotificationService: UNNotificationServiceExtension {
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var fallback: UNMutableNotificationContent?

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        self.contentHandler = contentHandler
        let shown = (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
        fallback = shown

        guard let sealed = request.content.userInfo["e"] as? String,
            let key = PushKeyStore().load(),
            let content = try? PushContent.open(sealed, key: key)
        else {
            contentHandler(shown)
            return
        }

        shown.title = content.title.map { "@\($0)" } ?? "Tinroll"
        shown.body = content.body
        if let badge = content.badge { shown.badge = NSNumber(value: badge) }
        if let thread = content.thread { shown.threadIdentifier = thread }
        shown.userInfo = content.userInfo
        contentHandler(shown)
    }

    /// Out of time: show the generic alert rather than nothing.
    override func serviceExtensionTimeWillExpire() {
        if let contentHandler, let fallback { contentHandler(fallback) }
    }
}
