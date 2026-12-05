// ApertureUITests/DemoWalkthroughUITests.swift
import XCTest

/// Walks the demo through every screen the way a person would: the feed, a story, a post and
/// its comments, search, a hashtag, reels, the composer, a profile, activity, messages and
/// settings. It's the app's smoke test (each screen must appear) and its screenshot source:
/// set APERTURE_SCREENSHOTS_DIR to keep the PNGs; they're attached to the result bundle anyway.
@MainActor
final class DemoWalkthroughUITests: XCTestCase {
    private var app: XCUIApplication!

    private func launch() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()
        dismissSystemPrompt()
    }

    /// A simulator signed into an Apple Account sometimes asks for its password over the app.
    /// That prompt belongs to the OS, not Aperture; decline it so the walkthrough can tap.
    private func dismissSystemPrompt() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let notNow = springboard.alerts.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) { notNow.tap() }
    }

    func testWalkthrough() throws {
        launch()
        let home = element("home")
        XCTAssertTrue(home.waitForExistence(timeout: 10), "the feed appears")
        capture("01-home")

        // A story from the tray, then close it.
        let story = element("story-theo.lens")
        XCTAssertTrue(story.waitForExistence(timeout: 5))
        story.tap()
        XCTAssertTrue(element("story-viewer").waitForExistence(timeout: 5))
        capture("02-story")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(home.waitForExistence(timeout: 5))

        // A post's comments.
        app.buttons["Comments"].firstMatch.tap()
        XCTAssertTrue(element("post-detail").waitForExistence(timeout: 5))
        capture("03-post")
        app.navigationBars.buttons.firstMatch.tap()

        // Activity and messages from the feed's toolbar.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Notifications'")).firstMatch.tap()
        XCTAssertTrue(element("notifications").waitForExistence(timeout: 5))
        capture("04-activity")
        app.navigationBars.buttons.firstMatch.tap()

        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Messages'")).firstMatch.tap()
        XCTAssertTrue(element("inbox").waitForExistence(timeout: 5))
        app.cells.firstMatch.tap()
        XCTAssertTrue(element("thread").waitForExistence(timeout: 5))
        capture("05-thread")

        // Search, then a hashtag result.
        tab("Search")
        XCTAssertTrue(element("search").waitForExistence(timeout: 5))
        capture("06-explore")
        let field = app.searchFields.firstMatch
        field.tap()
        field.typeText("kyoto")
        let tag = app.buttons.matching(NSPredicate(format: "label CONTAINS '#kyoto'")).firstMatch
        XCTAssertTrue(tag.waitForExistence(timeout: 5))
        capture("07-search")
        tag.tap()
        XCTAssertTrue(app.navigationBars["#kyoto"].waitForExistence(timeout: 5))

        // Reels.
        tab("Reels")
        XCTAssertTrue(element("reels").waitForExistence(timeout: 5))
        capture("08-reels")

        // The composer opens as a sheet and closes without posting.
        tab("Create")
        XCTAssertTrue(element("composer").waitForExistence(timeout: 5))
        app.buttons["Backdate"].firstMatch.tap()
        capture("09-create")
        app.buttons["Cancel"].firstMatch.tap()

        // Your profile and settings.
        tab("Profile")
        XCTAssertTrue(element("profile").waitForExistence(timeout: 5))
        capture("10-profile")
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(element("settings").waitForExistence(timeout: 5))
        capture("11-settings")

        // Leaving the demo returns to the welcome screen.
        element("sign-out").tap()
        XCTAssertTrue(element("try-demo").waitForExistence(timeout: 5))
        capture("12-welcome")
    }

    // MARK: Helpers

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func tab(_ name: String) {
        app.tabBars.buttons[name].firstMatch.tap()
    }

    private func capture(_ name: String) {
        let shot = app.screenshot()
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
