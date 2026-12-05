import ApertureKit
import SwiftUI

/// Screens pushed inside a tab's navigation stack.
enum Route: Hashable {
    case profile(String)
    case people(String, PeopleList)
    case post(Post)
    case postID(Int)
    case hashtag(String)
    case conversation(Conversation)
    case inbox
    case notifications
    case settings
    case editProfile
}

/// Links inside captions and comments (`aperture-app://user/maya`, `aperture-app://tag/film`),
/// handled by the app instead of the browser.
enum AppLink {
    case profile(String)
    case hashtag(String)

    static let scheme = "aperture-app"

    var url: URL {
        switch self {
        case .profile(let name): URL(string: "\(Self.scheme)://user/\(name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name)")!
        case .hashtag(let name): URL(string: "\(Self.scheme)://tag/\(name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name)")!
        }
    }

    init?(_ url: URL) {
        guard url.scheme == Self.scheme else { return nil }
        let name = url.lastPathComponent
        switch url.host {
        case "user": self = .profile(name)
        case "tag": self = .hashtag(name)
        default: return nil
        }
    }

    var route: Route {
        switch self {
        case .profile(let name): .profile(name)
        case .hashtag(let name): .hashtag(name)
        }
    }
}

/// One tab's navigation path.
@Observable @MainActor
final class Router {
    var path: [Route] = []

    func push(_ route: Route) {
        path.append(route)
    }
}

extension View {
    /// The destinations every tab can reach.
    func appDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .profile(let username): ProfileView(username: username)
            case .people(let username, let list): PeopleListView(username: username, list: list)
            case .post(let post): PostDetailView(postID: post.id, initial: post)
            case .postID(let id): PostDetailView(postID: id, initial: nil)
            case .hashtag(let name): HashtagView(name: name)
            case .conversation(let conversation): ThreadView(conversation: conversation)
            case .inbox: InboxView()
            case .notifications: NotificationsView()
            case .settings: SettingsView()
            case .editProfile: EditProfileView()
            }
        }
    }
}

/// A tab's navigation stack: its own path, every destination, and caption links (#tags,
/// @people) opening inside the app.
struct TabStack<Root: View>: View {
    @State private var router = Router()
    @ViewBuilder var root: () -> Root

    var body: some View {
        NavigationStack(path: $router.path) {
            root().appDestinations()
        }
        .environment(router)
        .environment(\.openURL, OpenURLAction { url in
            if let link = AppLink(url) {
                router.push(link.route)
                return .handled
            }
            return .systemAction
        })
    }
}
