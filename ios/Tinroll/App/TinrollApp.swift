import ApertureKit
import SwiftUI

@main
struct TinrollApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .overlay { ZoomLayer() }
                .environment(delegate.app)
                .tint(Palette.action)
        }
    }
}

enum AppInfo {
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
    static let sourceURL = URL(string: "https://github.com/hcsciences/aperture")!
    static let supportURL = URL(string: "https://www.hcsciences.com/apps/tinroll")!
    static let privacyURL = URL(string: "https://www.hcsciences.com/apps/tinroll/privacy")!
    /// Apple's standard license agreement, which Tinroll uses as its terms of use.
    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
}

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    /// The version of the community standards this person agreed to (0: none yet).
    @AppStorage("acceptedStandardsVersion") private var acceptedStandards = 0

    var body: some View {
        Group {
            if acceptedStandards < AppModel.standardsVersion {
                // Before anything else: everyone agrees to the standards once.
                CommunityStandardsView(onAgree: { acceptedStandards = AppModel.standardsVersion })
                    .transition(.opacity)
            } else {
                phaseView
            }
        }
        .animation(.easeInOut(duration: 0.25), value: acceptedStandards)
        .task {
            // UI tests choose: start before agreeing, or already agreed.
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-showStandards") { acceptedStandards = 0 }
            if arguments.contains("-acceptedStandards") { acceptedStandards = AppModel.standardsVersion }
        }
    }

    private var phaseView: some View {
        Group {
            switch app.phase {
            case .launching:
                Palette.paper.ignoresSafeArea()
            case .welcome:
                WelcomeView()
                    .transition(.opacity)
            case .signedIn:
                MainTabView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: app.phase)
        .task { await app.launch() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, app.phase == .signedIn {
                Task { await app.refreshMe() }
            }
        }
    }
}

enum AppTab: Hashable {
    case home, search, create, reels, profile
}

struct MainTabView: View {
    @Environment(AppModel.self) private var app
    @State private var selection: AppTab = .home
    @State private var showingCreate = false

    var body: some View {
        TabView(selection: tabSelection) {
            Tab("Home", systemImage: "house", value: AppTab.home) {
                TabStack(opensNotifications: true) { HomeView() }
            }
            Tab("Search", systemImage: "magnifyingglass", value: AppTab.search) {
                TabStack { SearchView() }
            }
            Tab("Create", systemImage: "plus.app", value: AppTab.create) {
                Color.clear
            }
            Tab("Reels", systemImage: "play.rectangle", value: AppTab.reels) {
                ReelsView()
            }
            Tab("Profile", systemImage: "person.crop.circle", value: AppTab.profile) {
                TabStack { ProfileView(username: nil) }
            }
            .badge(app.me?.pendingFollowRequests ?? 0)
        }
        // A tab bar on a phone; on iPad, a bar that opens into a sidebar.
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.onScrollDown)
        .sheet(isPresented: $showingCreate) {
            CreateView()
        }
        .onChange(of: app.openRequest, initial: true) { _, target in
            // A tapped notification opens on the home tab.
            if target != nil {
                showingCreate = false
                selection = .home
            }
        }
        .task(id: app.phase) {
            // Badges stay current while the app is open, with or without notifications.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                await app.refreshMe()
            }
        }
    }

    /// Create isn't a place: choosing it opens the composer and stays on the current tab.
    private var tabSelection: Binding<AppTab> {
        Binding {
            selection
        } set: { tab in
            if tab == .create {
                showingCreate = true
            } else {
                selection = tab
            }
        }
    }
}
