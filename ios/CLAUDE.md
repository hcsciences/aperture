# CLAUDE.md — Tinroll, the iPhone app for Aperture

Tinroll is the native SwiftUI client for a Tinroll server (the Phoenix app one folder up).
People see Tinroll everywhere, on the web and in the app; "Aperture" is the code's working
name and stays in modules, the repo, `ApertureKit` and identifiers (Apple owns the "Aperture"
trademark for photo software, so it can't be the product name). In UI copy, the app is
Tinroll and the thing you connect to is a Tinroll server. iPhone and iPad (and the iPhone Duo, folded or
open), iOS 26+, Swift 6 language mode; portrait on iPhone, every orientation on iPad. Bundle
`com.hcsciences.tinroll`, team HRZ5TR595Y.

## Layout

- `project.yml`: XcodeGen spec, the source of truth for `Tinroll.xcodeproj` (committed, but
  regenerate after adding or removing files: `xcodegen generate`).
- `Packages/ApertureKit`: everything that isn't UI. Models (decoded from the server's JSON
  with a snake_case → camelCase strategy that keeps `URL`/`ID` acronyms), `APIClient` (an
  actor: bearer auth, refresh on expiry or a 401, one shared refresh, the token only ever sent
  to its own server's origin), `SignIn` (OAuth code + PKCE against `/oauth/*`),
  `KeychainCredentialStore`, `ApertureService` with `LiveService` and the in-memory
  `DemoService`, and `DateStamp`. It imports no UI framework and its tests run on the Mac.
- `Tinroll/`: the app. `App/` (entry, `AppModel`: phase, service, badges), `Design/`
  (palette, date stamp, image pipeline, video, shared components), `Navigation/` (routes,
  per-tab stacks, in-app #tag/@user links), `Features/` (one folder per screen).
- `TinrollUITests/`: `DemoWalkthroughUITests` (the core screens in demo mode) and
  `DemoMoreUITests` (everything else: favorites, places, saved collections, the studio,
  highlights, close friends, follow requests, group messages, reactions), together the smoke
  test and screenshot source; `LocalServerSignInUITests` (real sign-in; skips unless configured).

## Commands

```bash
bash Scripts/test.sh                          # the gate: package tests, xcodegen, iPhone + iPad tests
swift test --package-path Packages/ApertureKit # the package alone, seconds

# screenshots of every screen
xcodebuild -project Tinroll.xcodeproj -scheme Tinroll \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.5' -derivedDataPath .build/DerivedData \
  -only-testing:TinrollUITests/DemoWalkthroughUITests -only-testing:TinrollUITests/DemoMoreUITests \
  test APERTURE_SCREENSHOTS_DIR=/some/dir

# real sign-in against `mix phx.server` with the seed data (password from priv/repo/seeds.exs)
xcodebuild ... -only-testing:TinrollUITests/LocalServerSignInUITests test \
  APERTURE_TEST_SERVER=localhost:4000 APERTURE_TEST_LOGIN=maya APERTURE_TEST_PASSWORD=...
# optional steps: APERTURE_TEST_OWN_STORY=1 (the account has a live story with a view: "Seen
# by", then delete it) and APERTURE_TEST_PHOTOS=1 (after `xcrun simctl addmedia <udid> x.jpg`:
# a photo message and a new profile photo)
```

Never run two `xcodebuild` test runs at once; they fight over the simulator.

CI (`ios.yml`) splits the gate across four Macs at once: iPhone and iPad, each running the
walkthrough or `DemoMoreUITests` (`APERTURE_DEVICES`, `APERTURE_SUITES`,
`APERTURE_SKIP_PACKAGE_TESTS` in `test.sh`). Docs, `store/` and `.md` files don't start it. A
`tinroll-v*` tag reuses that run's result for the same commit (`testflight.yml`'s gate job),
so push main first, then tag the commit.

The iPhone Duo can't be folded or opened by a script, so the gate skips it. Check it by hand
after layout changes: open (or fold) the "iPhone Duo" simulator, then run the walkthrough on it
with `APERTURE_SCREENSHOTS_DIR` (the test captures the largest display). iOS 27 moves the back
button into a toolbar and the tabs out of a tab bar; the walkthrough's `goBack()`/`tab()`
handle both.

TestFlight: push a `tinroll-v1.0.1` tag and GitHub Actions does it (`.github/workflows/testflight.yml`,
on GitHub's Macs since the repo is public); or `VERSION=v1.0.0 bash Scripts/release.sh` from
this Mac (gate, archive, validate, upload with the team API key). Every push to main that touches
`ios/` runs the gate in `ios.yml`. Signing, the App ID and the app record are in `docs/testflight-setup.md`;
`Scripts/store/asc.sh` calls the App Store Connect API.

## Rules

- Wide screens (iPad, Duo open) get a reading width, not a stretched phone: scroll views and
  lists use `.readableContent(Layout.column / .grid / .reading)`, reels and stories
  `.portraitFrame()`, grids five columns at regular width. A plain-style button row needs
  `.contentShape(.rect)`, or its `Spacer` is a dead zone on a wide row.
- An `accessibilityIdentifier` on a stack is copied onto every element inside it, hiding their
  own identifiers. Put `.accessibilityElement(children: .contain)` before it (see `PostCard`).
- Like and save state lives in `AppModel.engagement`, shared by every screen; draw a post
  through `app.current(post)` and change it with `app.setLiked`/`setSaved`.
- Colors come from `Palette` (the web app's palette as light/dark pairs). Don't type a color
  in a view.
- Media on a server is private: images go through `RemoteImage`/`ImagePipeline` (it sends the
  token, same origin only); video plays from a short-lived signed link (`playableURL`).
  Never `AsyncImage` for server media, never a token in a URL.
- Every screen hands errors to `app.handle(_:)`: a revoked sign-in returns to the welcome
  screen; it returns the message for anything else.
- The server's API is the contract. New fields go in `Models.swift` *and* a fixture under
  `Tests/ApertureKitTests/Fixtures` (real responses from a dev server).
- The demo (`DemoService` + `DemoData`) must keep working without a network: App Review uses
  it. Its pictures are `demo://gradient/<seed>?label=` URLs drawn by `DemoArtwork`.
- The app doesn't handle passwords or two-step codes: sign-in happens on the server's own page
  in an ephemeral `ASWebAuthenticationSession`. The consent page's CSP allows a form redirect
  to `aperture:` for that reason (server side, `OAuthController.allow_form_redirect/2`).
  The sign-in plumbing keeps the server's names (`aperture://oauth`, client `aperture-ios`).
- Pinch to zoom: `.pinchToZoom { … }` (`Design/PinchZoom.swift`) hands the pinched photo or
  video to `AppModel.zoom`, and `ZoomLayer`, laid over the root view, draws it above
  everything until it springs back.
- Stories play as Instagram's do (`StoryViewer`): photos 5 s; videos follow the player (the
  bar waits while it loads) up to 60 s. One drag gesture handles tap (left third back), hold
  (pause) and swipe down; a long-press gesture never ends after a quick tap, which left
  stories stuck paused.
- American English in code, comments and UI copy.

## Push notifications

Servers encrypt each notification for the phone (a key it made, in the shared Keychain group
`HRZ5TR595Y.com.hcsciences.tinroll.shared`) and send it through HC Sciences' relay to Apple; the
`TinrollNotifications` extension decrypts it (`PushContent.open`). Settings → Notifications
turns it on; taps open on the home tab (`PushTarget`, `AppModel.openRequest`). Setup and
checking: `docs/push-setup.md`. `xcrun simctl push` skips the extension, so it only ever shows
the generic alert.

## Parity with the web

The app does what the web app does for a person (not the admin and developer pages: agents,
API tokens, moderation). When the server gains a feature, add it to `ApertureService`, both
services and a fixture, then a screen and a step in `DemoMoreUITests`.

- In UI tests, feeds and lists are lazy: an element doesn't exist until it scrolls near the
  screen (`reveal(_:)` scrolls until it does). Scrolling down collapses the tab bar to the
  current tab; `tab(_:)` taps that to expand it.
- An alert's `isPresented` binding clears its state as it closes, before a button's `Task`
  runs: copy what the task needs first (see `SavedView`).
- The demo's own stories are past ones (for highlights), so "Seen by" on your own story only
  shows against a server.
