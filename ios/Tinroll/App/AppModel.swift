import ApertureKit
import Foundation
import Observation

/// Who's signed in, to which server, and the counts on the badges.
@Observable @MainActor
final class AppModel {
    enum Phase: Equatable {
        case launching
        case welcome
        case signedIn
    }

    private(set) var phase: Phase = .launching
    private(set) var service: (any ApertureService)?
    private(set) var me: UserProfile?
    private(set) var server: URL?
    /// Shown on the welcome screen after a sign-in was revoked or expired.
    var notice: String?
    /// Bumped after posting, so feeds and profiles reload.
    private(set) var contentVersion = 0
    /// Likes and saves by post ID, shared by every screen (see Engagement.swift).
    var engagement: [Int: Engagement] = [:]
    /// A notification was tapped: the home tab opens this (see Push.swift).
    var openRequest: PushTarget?
    /// Story videos play with sound; turning it off holds for the rest of the session.
    var storySoundOn = true
    /// The photo or video being pinched, drawn above everything by `ZoomLayer`.
    var zoom: ZoomState?
    /// Why notifications couldn't be turned on, for Settings to show.
    var pushProblem: String?
    /// Whether notifications are on for this device and this sign-in. Off at sign-out.
    var notificationsEnabled: Bool = UserDefaults.standard.bool(forKey: "notificationsEnabled") {
        didSet { UserDefaults.standard.set(notificationsEnabled, forKey: "notificationsEnabled") }
    }
    /// Whether the person wants notifications on this phone: set by the Settings toggle and
    /// kept through sign-out, so signing in again turns them back on (as Instagram does).
    var notificationsWanted: Bool =
        UserDefaults.standard.object(forKey: "notificationsWanted") as? Bool
            ?? UserDefaults.standard.bool(forKey: "notificationsEnabled") {
        didSet { UserDefaults.standard.set(notificationsWanted, forKey: "notificationsWanted") }
    }

    private let store: CredentialStore

    init(store: CredentialStore = KeychainCredentialStore()) {
        self.store = store
    }

    var isDemo: Bool { service?.isDemo ?? false }
    var unreadNotifications: Int { me?.unreadNotifications ?? 0 }
    var unreadConversations: Int { me?.unreadConversations ?? 0 }

    /// The last server address typed, to save retyping it. Not a secret.
    var lastServerAddress: String {
        get { UserDefaults.standard.string(forKey: "lastServerAddress") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "lastServerAddress") }
    }

    func launch() async {
        // UI tests start from a known state: the demo, or signed out.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-demo") {
            startDemo()
            return
        }
        if arguments.contains("-signedOut") {
            // As a real sign-out leaves things: no sign-in, notifications off, no key.
            store.clear()
            forgetPush()
        }
        guard let credentials = store.load() else {
            phase = .welcome
            return
        }
        activate(credentials)
        await refreshMe()
        await refreshPushRegistration()
    }

    func signedIn(with credentials: Credentials) async {
        try? store.save(credentials)
        activate(credentials)
        await refreshMe()
        await restorePushAfterSignIn()
    }

    private func activate(_ credentials: Credentials) {
        server = credentials.server
        service = LiveService(client: APIClient(credentials: credentials, store: store))
        phase = .signedIn
    }

    func startDemo() {
        server = nil
        service = DemoService()
        phase = .signedIn
        Task { await refreshMe() }
    }

    func refreshMe() async {
        guard let service else { return }
        do {
            me = try await service.me()
            updateBadge()
        } catch {
            handle(error)
        }
    }

    func contentChanged() {
        contentVersion += 1
        Task { await refreshMe() }
    }

    func signOut() async {
        if notificationsEnabled { try? await service?.unregisterPush() }
        await service?.signOut()
        store.clear()
        reset(notice: nil)
    }

    /// Blocks or unblocks someone, then reloads what's on screen so their posts disappear.
    /// Returns whether it worked; errors go through `handle`.
    @discardableResult
    func setBlocked(_ blocked: Bool, username: String) async -> Bool {
        guard let service else { return false }
        do {
            try await service.setBlocked(blocked, username: username)
            contentChanged()
            return true
        } catch {
            handle(error)
            return false
        }
    }

    /// A fresh sign-in replaces this phone's old one, which is signed out on the server.
    func replaceSignIn(with credentials: Credentials) async {
        await service?.signOut()
        await signedIn(with: credentials)
    }

    /// After the server deleted the account: forget everything and say so.
    func accountDeleted() {
        store.clear()
        reset(notice: "Your account was deleted.")
    }

    /// Bump when the community standards change, so everyone agrees to the new version.
    static let standardsVersion = 1

    /// Every screen passes errors here: a revoked sign-in returns to the welcome screen; anything
    /// else is the screen's to show.
    @discardableResult
    func handle(_ error: Error) -> String? {
        if case APIError.signedOut = error {
            reset(notice: APIError.signedOut.localizedDescription)
            return nil
        }
        if error is CancellationError { return nil }
        return error.localizedDescription
    }

    private func reset(notice: String?) {
        forgetPush()
        openRequest = nil
        service = nil
        me = nil
        server = nil
        engagement = [:]
        self.notice = notice
        phase = .welcome
    }
}
