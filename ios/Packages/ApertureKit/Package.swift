// swift-tools-version: 6.2
// ApertureKit: everything the app does that isn't UI. Models, the API client, sign-in (PKCE,
// tokens in the Keychain) and the demo data. No SwiftUI or UIKit imports, so it tests with
// `swift test` on the Mac in seconds.
import PackageDescription

let package = Package(
    name: "ApertureKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "ApertureKit", targets: ["ApertureKit"])
    ],
    targets: [
        .target(name: "ApertureKit"),
        .testTarget(
            name: "ApertureKitTests", dependencies: ["ApertureKit"],
            resources: [.copy("Fixtures")]),
    ]
)
