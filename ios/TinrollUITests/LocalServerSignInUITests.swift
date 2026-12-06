// TinrollUITests/LocalServerSignInUITests.swift
import XCTest

/// The real sign-in, end to end, against a development server: the address, the server card,
/// the server's own sign-in page in the browser sheet, the consent page, and back to the feed.
///
/// Runs only when asked, because it needs a running server with the seed data:
///
///     APERTURE_TEST_SERVER=localhost:4000 APERTURE_TEST_LOGIN=maya \
///     APERTURE_TEST_PASSWORD=<the seed password> xcodebuild ... test \
///       -only-testing:TinrollUITests/LocalServerSignInUITests
///
/// (passed to xcodebuild as build settings; the scheme forwards them to the test.)
final class LocalServerSignInUITests: XCTestCase {
    @MainActor
    func testSignsInThroughTheServersOwnPage() throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["APERTURE_TEST_SERVER"], !server.isEmpty,
              let login = env["APERTURE_TEST_LOGIN"], !login.isEmpty,
              let password = env["APERTURE_TEST_PASSWORD"], !password.isEmpty
        else {
            throw XCTSkip("set APERTURE_TEST_SERVER, APERTURE_TEST_LOGIN and APERTURE_TEST_PASSWORD")
        }
        continueAfterFailure = false

        let app = XCUIApplication()
        app.launchArguments = ["-signedOut"]
        // Video links arrive slowly, as on a phone away from the server.
        app.launchEnvironment["APERTURE_TEST_VIDEO_DELAY_MS"] = "1500"
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if springboard.alerts.buttons["Not Now"].waitForExistence(timeout: 2) {
            springboard.alerts.buttons["Not Now"].tap()
        }

        let address = app.textFields["server-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        // The app remembers the last address typed; replace it.
        let existing = (address.value as? String) ?? ""
        if !existing.isEmpty, existing != address.placeholderValue {
            address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count))
        }
        address.typeText(server)
        app.buttons["connect"].tap()

        let signIn = app.buttons["sign-in"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 10), "the server card appears")
        capture(app, "sign-in-1-server")
        signIn.tap()

        // The browser sheet is another process.
        let browser = XCUIApplication(bundleIdentifier: "com.apple.SafariViewService")
        let loginField = browser.textFields.firstMatch
        XCTAssertTrue(loginField.waitForExistence(timeout: 15), "the server's sign-in page opens")
        // Let the page's live connection settle; it focuses the first field when it does.
        sleep(2)
        focus(loginField)
        loginField.typeText(login)
        capture(app, "sign-in-2a-typed")
        // The keyboard's form bar covers the password field; step to it with "next field".
        let passwordField = browser.secureTextFields.firstMatch
        let next = browser.buttons.matching(NSPredicate(format: "label IN {'Next Field', 'Next', 'Next field'}")).firstMatch
        if next.exists { next.tap() } else { focus(passwordField) }
        capture(app, "sign-in-2-login")
        // Return submits; the Log in button sits under the keyboard.
        passwordField.typeText(password + "\n")

        let allow = browser.buttons["Sign in"].firstMatch
        let asked = allow.waitForExistence(timeout: 15)
        capture(app, "sign-in-3-consent")
        XCTAssertTrue(asked, "the consent page asks")
        allow.tap()

        XCTAssertTrue(app.descendants(matching: .any)["home"].firstMatch.waitForExistence(timeout: 15), "the feed appears")
        sleep(2)
        capture(app, "sign-in-4-feed")

        // A reel plays (the video reports "playing" once its player is running).
        app.tabBars.buttons["Reels"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["reels"].firstMatch.waitForExistence(timeout: 10))
        let playing = app.descendants(matching: .any).matching(NSPredicate(format: "value == 'playing'")).firstMatch
        let plays = playing.waitForExistence(timeout: 15)
        capture(app, "sign-in-5-reel")
        XCTAssertTrue(plays, "the first reel plays")

        // A video from your profile's grid plays on its page without a tap. (Looked for inside
        // the page only: the Reels tab's player is elsewhere in the tree.)
        app.tabBars.buttons["Profile"].firstMatch.tap()
        let videoTile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Video from'")).firstMatch
        XCTAssertTrue(videoTile.waitForExistence(timeout: 10), "the seed gives maya a video")
        videoTile.tap()
        let page = app.descendants(matching: .any)["post-detail"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        let playingOnPage = page.descendants(matching: .any).matching(NSPredicate(format: "value == 'playing'")).firstMatch
        let playsOnPage = playingOnPage.waitForExistence(timeout: 15)
        capture(app, "sign-in-5b-post-page")
        XCTAssertTrue(playsOnPage, "the video plays on the post's page")

        // Editing reaches the server: hide the like count, then show it again (leaving the
        // seed data as it was).
        for hide in [true, false] {
            app.buttons["post-options"].firstMatch.tap()
            app.buttons["Edit"].firstMatch.tap()
            XCTAssertTrue(app.descendants(matching: .any)["edit-post"].firstMatch.waitForExistence(timeout: 5))
            let toggle = app.switches["Hide like count"].firstMatch
            XCTAssertEqual(toggle.value as? String, hide ? "0" : "1")
            toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
            app.buttons["save-post"].firstMatch.tap()
            XCTAssertTrue(app.descendants(matching: .any)["edit-post"].firstMatch.waitForNonExistence(timeout: 10),
                          "the server takes the edit")
        }
        XCTAssertTrue(app.staticTexts["· edited"].firstMatch.waitForExistence(timeout: 5))
        capture(app, "sign-in-5c-edited")
        app.buttons["BackButton"].firstMatch.tap()

        // Your followers, from the server's list.
        app.tabBars.buttons["Profile"].firstMatch.tap()
        let followers = app.descendants(matching: .any)["stat-followers"].firstMatch
        XCTAssertTrue(followers.waitForExistence(timeout: 10))
        followers.tap()
        let person = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'person-'")).firstMatch
        let listed = person.waitForExistence(timeout: 10)
        capture(app, "sign-in-6-followers")
        XCTAssertTrue(listed, "followers load from the server")

        // Message someone: the server finds or makes the conversation.
        person.tap()
        let message = app.buttons["message"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        message.tap()
        let thread = app.descendants(matching: .any)["thread"].firstMatch
        let opened = thread.waitForExistence(timeout: 10)
        capture(app, "sign-in-7-message")
        XCTAssertTrue(opened, "Message opens the conversation")
    }

    /// Web fields in the browser sheet sometimes need a second tap before they take the keyboard
    /// (the password AutoFill bar appears first).
    @MainActor
    private func focus(_ field: XCUIElement) {
        for _ in 0..<4 {
            field.tap()
            if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { return }
            usleep(500_000)
        }
    }

    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["APERTURE_SCREENSHOTS_DIR"], !dir.isEmpty {
            let url = URL(fileURLWithPath: dir, isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try? shot.pngRepresentation.write(to: url.appending(path: "\(name).png"))
        }
    }
}
