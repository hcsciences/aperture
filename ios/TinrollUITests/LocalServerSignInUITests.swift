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
/// (passed to xcodebuild as build settings; the scheme forwards them to the test.) Optional
/// steps: APERTURE_TEST_OWN_STORY=1 when the account has a live story someone viewed (Seen by,
/// then delete it), APERTURE_TEST_PHOTOS=1 when the simulator's library has a photo
/// (`xcrun simctl addmedia`): a photo message and a new profile photo.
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
        app.launchArguments = ["-signedOut", "-acceptedStandards"]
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

        // Report their profile: the server takes it (it goes to the admins' queue).
        app.buttons["BackButton"].firstMatch.tap()
        app.buttons["profile-options"].firstMatch.tap()
        app.buttons["report-profile-action"].firstMatch.tap()
        app.buttons["reason-spam"].firstMatch.tap()
        app.buttons["send-report"].firstMatch.tap()
        let sent = app.descendants(matching: .any)["report-sent"].firstMatch.waitForExistence(timeout: 10)
        capture(app, "sign-in-8-reported")
        XCTAssertTrue(sent, "the server accepts the report")
        app.buttons["report-done"].firstMatch.tap()

        // The blocked list loads from the server.
        app.tabBars.buttons["Profile"].firstMatch.tap()
        app.buttons["Settings"].firstMatch.tap()
        let blockedLink = app.buttons["blocked-accounts-link"].firstMatch
        for _ in 0..<3 where !(blockedLink.exists && blockedLink.isHittable) {
            app.descendants(matching: .any)["settings"].firstMatch.swipeUp()
        }
        blockedLink.tap()
        XCTAssertTrue(app.descendants(matching: .any)["blocked-accounts"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Couldn't load"].waitForExistence(timeout: 3), "the list decodes")
        capture(app, "sign-in-9-blocked")

        // Notifications: iOS asks once; the server gets this simulator's token and key.
        app.buttons["BackButton"].firstMatch.tap()
        let toggle = app.switches["notifications-toggle"].firstMatch
        for _ in 0..<3 where !(toggle.exists && toggle.isHittable) {
            app.descendants(matching: .any)["settings"].firstMatch.swipeDown()
        }
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        if toggle.value as? String != "1" {
            toggle.switches.firstMatch.tap()
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
            if allow.waitForExistence(timeout: 5) { allow.tap() }
        }
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)
        XCTAssertEqual(XCTWaiter().wait(for: [on], timeout: 10), .completed, "notifications turn on")
        XCTAssertFalse(app.staticTexts["notifications-problem"].waitForExistence(timeout: 3))
        capture(app, "sign-in-10-notifications")

        // Your own story, if the server has one live (APERTURE_TEST_OWN_STORY=1 says it does):
        // who saw it, then delete it.
        if env["APERTURE_TEST_OWN_STORY"] == "1" {
            tab(app, "Home")
            let mine = app.descendants(matching: .any)["story-\(login)"].firstMatch
            XCTAssertTrue(mine.waitForExistence(timeout: 10), "your live story is first in the tray")
            mine.tap()
            let seenBy = app.buttons["story-viewers"].firstMatch
            let offered = seenBy.waitForExistence(timeout: 10)
            capture(app, "sign-in-11a-own-story")
            XCTAssertTrue(offered, "your story offers Seen by")
            seenBy.tap()
            let viewer = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'viewer-'")).firstMatch
            let loaded = viewer.waitForExistence(timeout: 10)
            capture(app, "sign-in-11-story-viewers")
            XCTAssertTrue(loaded, "the server's viewers list")
            app.buttons["Done"].firstMatch.tap()
            app.buttons["delete-story-action"].firstMatch.tap()
            let confirm = app.buttons["confirm-delete-story"].firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout: 5), "deleting asks first")
            capture(app, "sign-in-12-delete-story")
            confirm.tap()
            XCTAssertTrue(app.descendants(matching: .any)["story-viewer"].firstMatch.waitForNonExistence(timeout: 10),
                          "with its only story gone, the viewer closes")
        }

        // A photo message (needs a photo in the simulator's library: `xcrun simctl addmedia`).
        if env["APERTURE_TEST_PHOTOS"] == "1" {
            tab(app, "Home")
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Messages'")).firstMatch.tap()
            let conversation = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'conversation-'")).firstMatch
            XCTAssertTrue(conversation.waitForExistence(timeout: 10))
            conversation.tap()
            XCTAssertTrue(app.descendants(matching: .any)["thread"].firstMatch.waitForExistence(timeout: 10))
            let before = bubbles(app)
            app.buttons["send-photo"].firstMatch.tap()
            pickFirstPhoto(app)
            let more = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.bubbles(app) > before }, object: nil)
            let sentPhoto = XCTWaiter().wait(for: [more], timeout: 20) == .completed
            capture(app, "sign-in-13-photo-message")
            XCTAssertTrue(sentPhoto, "the photo goes up and appears in the thread")
            app.buttons["BackButton"].firstMatch.tap()
            app.buttons["BackButton"].firstMatch.tap()

            // A new profile photo.
            tab(app, "Profile")
            // The tab still holds Settings from earlier; go back to the profile itself.
            let editProfile = app.buttons["edit-profile"].firstMatch
            for _ in 0..<4 where !editProfile.waitForExistence(timeout: 2) {
                app.buttons["BackButton"].firstMatch.tap()
            }
            editProfile.tap()
            app.buttons["change-photo"].firstMatch.tap()
            pickFirstPhoto(app)
            let done = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == 'Change photo' AND isEnabled == true"),
                object: app.buttons["change-photo"].firstMatch)
            XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 20), .completed, "the upload finishes")
            capture(app, "sign-in-14-profile-photo")
            XCTAssertFalse(app.descendants(matching: .any)["edit-profile-error"].exists, "the app understands the server's answer")
            // Saving the profile reaches the server too, and returns to the profile.
            app.buttons["Done"].firstMatch.tap()
            XCTAssertTrue(app.descendants(matching: .any)["edit-profile-error"].firstMatch.waitForNonExistence(timeout: 5))
            XCTAssertTrue(editProfile.waitForExistence(timeout: 10), "saving returns to the profile")
        }
    }

    /// A tab, expanding the tab bar first if scrolling collapsed it to the current tab.
    @MainActor
    private func tab(_ app: XCUIApplication, _ name: String) {
        let button = app.tabBars.buttons[name].firstMatch
        let collapsed = app.tabBars.buttons.matching(NSPredicate(format: "value BEGINSWITH 'Collapsed'")).firstMatch
        if !button.exists, collapsed.exists {
            collapsed.tap()
            _ = button.waitForExistence(timeout: 2)
        }
        button.tap()
    }

    /// Messages in the open thread.
    @MainActor
    private func bubbles(_ app: XCUIApplication) -> Int {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier MATCHES 'message-[0-9]+'")).count
    }

    /// Picks the newest photo in the system photo picker (it runs in its own process, but its
    /// grid shows up in the app's tree).
    @MainActor
    private func pickFirstPhoto(_ app: XCUIApplication) {
        // Grid cells read "Photo, <date>"; the app's own photo button reads just "Photo".
        // (The grid itself is labeled with every cell's label; take one cell.)
        let photo = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Photo,' AND NOT (label CONTAINS ', Photo,') AND NOT (label CONTAINS 'Live Photo')"))
            .firstMatch
        let shown = photo.waitForExistence(timeout: 20)
        capture(app, "picker")
        if !shown { print(app.debugDescription) }
        XCTAssertTrue(shown, "the photo picker shows the library")
        // Its cells live in the picker's process, which XCUITest calls "not hittable": tap the spot.
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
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
