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
            store.clear()
        }
        guard let credentials = store.load() else {
            phase = .welcome
            return
        }
        activate(credentials)
        await refreshMe()
    }

    func signedIn(with credentials: Credentials) async {
        try? store.save(credentials)
        activate(credentials)
        await refreshMe()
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
        } catch {
            handle(error)
        }
    }

    func contentChanged() {
        contentVersion += 1
        Task { await refreshMe() }
    }

    func signOut() async {
        await service?.signOut()
        store.clear()
        reset(notice: nil)
    }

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
        service = nil
        me = nil
        server = nil
        engagement = [:]
        self.notice = notice
        phase = .welcome
    }
}
