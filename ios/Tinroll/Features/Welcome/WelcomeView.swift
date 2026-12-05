import ApertureKit
import AuthenticationServices
import SwiftUI
import UIKit

/// The first screen: connect to your server, sign in through its own sign-in page, or try the
/// demo.
struct WelcomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @Environment(\.openURL) private var openURL

    @State private var address = ""
    @State private var server: (url: URL, info: ServerInfo)?
    @State private var working = false
    @State private var problem: String?
    @FocusState private var addressFocused: Bool
    /// A short screen (iPhone SE, the iPhone Duo folded): tighter spacing so "Try the demo" is on
    /// screen without scrolling. App Review starts there.
    @State private var short = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: short ? Space.xl : Space.xxl) {
                hero
                if let server {
                    serverCard(server.url, server.info)
                } else {
                    addressForm
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(Palette.heart)
                        .transition(.opacity)
                }
                Spacer(minLength: Space.xl)
                demoButton
            }
            .padding(.horizontal, Space.xl)
            .padding(.top, short ? Space.l : 56)
            .padding(.bottom, Space.xl)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .onGeometryChange(for: Bool.self) { $0.size.height < 760 } action: { short = $0 }
        .background(Palette.paper)
        .animation(.easeInOut(duration: 0.2), value: server?.url)
        .animation(.easeInOut(duration: 0.2), value: problem)
        .onAppear {
            address = app.lastServerAddress
            if let notice = app.notice {
                problem = notice
                app.notice = nil
            }
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Label("tinroll", systemImage: "film")
                .font(.title3.weight(.bold))
                .foregroundStyle(Palette.ink)
            DateStampView(date: .now, height: short ? 40 : 52)
                .padding(.vertical, Space.s)
            Text("Share photos, reels and stories on the date you choose.")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Palette.ink)
            Text("Backdate a memory to the day it happened, or schedule a post for next week. Your photos live on your own server.")
                .font(.body)
                .foregroundStyle(Palette.muted)
        }
    }

    private var addressForm: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Your server")
                .font(.subheadline.weight(.semibold))
            TextField("photos.example.org", text: $address)
                .textContentType(.URL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.continue)
                .focused($addressFocused)
                .onSubmit(connect)
                .padding(.horizontal, Space.m)
                .frame(height: 48)
                .background(Palette.sunken, in: .rect(cornerRadius: 12))
                .accessibilityIdentifier("server-address")
            Button(action: connect) {
                Group {
                    if working { ProgressView().tint(Palette.actionInk) } else { Text("Continue") }
                }
                .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(working || address.trimmingCharacters(in: .whitespaces).isEmpty)
            .accessibilityIdentifier("connect")
            Text("Tinroll works with Aperture servers. Use the address you open yours at in a browser; ask whoever runs it if you're not sure.")
                .font(.footnote)
                .foregroundStyle(Palette.muted)
        }
    }

    private func serverCard(_ url: URL, _ info: ServerInfo) -> some View {
        VStack(alignment: .leading, spacing: Space.l) {
            HStack(spacing: Space.m) {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(url.host() ?? url.absoluteString)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("Aperture \(info.version)")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                }
                Spacer()
                Button("Change") {
                    server = nil
                    problem = nil
                }
                .font(.subheadline)
            }
            .padding(Space.l)
            .background(Palette.surface, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.line))

            Button {
                Task { await signIn(url, info) }
            } label: {
                Group {
                    if working { ProgressView().tint(Palette.actionInk) } else { Text("Sign in") }
                }
                .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(working)
            .accessibilityIdentifier("sign-in")

            Text("You'll sign in on your server's own page, with your password, two-step sign-in or a passkey. The app never sees your password.")
                .font(.footnote)
                .foregroundStyle(Palette.muted)

            switch info.signupMode {
            case "open":
                Button("Create an account") { openURL(info.signupURL) }
                    .font(.subheadline.weight(.semibold))
            case "invite":
                Text("New here? Ask your server's admin for an invite link.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            default:
                EmptyView()
            }
        }
    }

    private var demoButton: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Button("Try the demo") { app.startDemo() }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("try-demo")
            Text("Sample accounts on this phone. Nothing is sent anywhere.")
                .font(.footnote)
                .foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity)
        }
    }

    private func connect() {
        problem = nil
        switch ServerAddress.normalize(address) {
        case .failure(let issue):
            problem = issue.message
        case .success(let url):
            working = true
            addressFocused = false
            Task {
                defer { working = false }
                do {
                    let info = try await SignIn.serverInfo(at: url)
                    app.lastServerAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
                    server = (url, info)
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
    }

    private func signIn(_ url: URL, _ info: ServerInfo) async {
        problem = nil
        working = true
        defer { working = false }
        let pkce = PKCE()
        let authorize = SignIn.authorizeURL(for: info, pkce: pkce, deviceName: UIDevice.current.name)
        do {
            // An ephemeral browser session: nothing from this sign-in stays in Safari.
            let callback = try await webAuthenticationSession.authenticate(
                using: authorize, callbackURLScheme: SignIn.callbackScheme,
                preferredBrowserSession: .ephemeral)
            let code = try SignIn.code(from: callback, expecting: pkce)
            let credentials = try await SignIn.exchange(code: code, pkce: pkce, server: url, info: info)
            await app.signedIn(with: credentials)
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            // Closed the sheet: nothing to say.
        } catch SignIn.Problem.canceled {
        } catch {
            problem = error.localizedDescription
        }
    }
}
