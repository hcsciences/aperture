// TinrollUITests/DemoWalkthroughUITests.swift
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
    /// That prompt belongs to the OS, not Tinroll; decline it so the walkthrough can tap.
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

        // "Your story" with its plus opens the composer, set to a story.
        let addStory = app.buttons["add-story"].firstMatch
        XCTAssertTrue(addStory.waitForExistence(timeout: 5), "Your story is a button")
        addStory.tap()
        let opened = element("composer").waitForExistence(timeout: 5)
        capture("01a-add-story")
        XCTAssertTrue(opened, "the plus opens the composer")
        XCTAssertTrue(app.navigationBars["New story"].firstMatch.waitForExistence(timeout: 3), "set to a story")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(element("composer").waitForNonExistence(timeout: 5))

        // A story from the tray, then close it.
        let story = element("story-theo.lens")
        XCTAssertTrue(story.waitForExistence(timeout: 5))
        story.tap()
        XCTAssertTrue(element("story-viewer").waitForExistence(timeout: 5))
        capture("02-story")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(home.waitForExistence(timeout: 5))

        // Like, then unlike, the first post: the heart flips each way. Then its page shows the
        // same state as the feed.
        let heart = app.buttons.matching(NSPredicate(format: "label IN {'Like', 'Unlike'}")).firstMatch
        XCTAssertTrue(heart.waitForExistence(timeout: 5))
        let before = heart.label
        let flipped = before == "Like" ? "Unlike" : "Like"
        heart.tap()
        XCTAssertTrue(app.buttons[flipped].firstMatch.waitForExistence(timeout: 3), "the heart flips")
        app.buttons[flipped].firstMatch.tap()
        XCTAssertTrue(app.buttons[before].firstMatch.waitForExistence(timeout: 3), "and flips back")

        // A long caption opens with "more", and folds with "less".
        let more = app.buttons["Show the whole caption"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 3), "a long caption offers more")
        // Drag the caption up into view (a short drag, not a fling).
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
        capture("01b0-caption-cut")
        more.tap()
        XCTAssertTrue(app.buttons["Show less of the caption"].firstMatch.waitForExistence(timeout: 3))
        capture("01b-caption")
        app.buttons["Show less of the caption"].firstMatch.tap()
        // Back to the top, which also brings back the tab bar that scrolling down tucks away.
        element("home").swipeDown()

        // A post's comments.
        app.buttons["Comments"].firstMatch.tap()
        XCTAssertTrue(element("post-detail").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons[before].firstMatch.waitForExistence(timeout: 3), "the post's page agrees")
        capture("03-post")
        goBack()

        // Activity and messages from the feed's toolbar.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Notifications'")).firstMatch.tap()
        XCTAssertTrue(element("notifications").waitForExistence(timeout: 5))
        capture("04-activity")
        goBack()

        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Messages'")).firstMatch.tap()
        XCTAssertTrue(element("inbox").waitForExistence(timeout: 5))
        let conversation = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'conversation-'")).firstMatch
        XCTAssertTrue(conversation.waitForExistence(timeout: 5))
        conversation.tap()
        XCTAssertTrue(element("thread").waitForExistence(timeout: 5))
        capture("05-thread")

        // Search, then a hashtag result.
        tab("Search")
        XCTAssertTrue(element("search").waitForExistence(timeout: 5))
        capture("06-explore")

        // A reel from Explore, then its video full screen, then back.
        element("grid-post-7").tap()
        XCTAssertTrue(element("post-detail").waitForExistence(timeout: 5))
        element("media-7").tap()
        XCTAssertTrue(element("full-screen-video").waitForExistence(timeout: 5), "the video opens full screen")
        capture("06b-full-screen-video")
        element("close-video").tap()
        XCTAssertTrue(element("post-detail").waitForExistence(timeout: 5))
        goBack()
        XCTAssertTrue(element("search").waitForExistence(timeout: 5))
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

        // The counts open what they count.
        element("stat-followers").tap()
        XCTAssertTrue(element("people-followers").waitForExistence(timeout: 5), "followers open")
        XCTAssertTrue(element("person-theo.lens").waitForExistence(timeout: 5))
        capture("10b-followers")

        // Someone you follow: "Following", with Message beside it.
        element("person-theo.lens").tap()
        let follow = app.buttons["follow"].firstMatch
        XCTAssertTrue(follow.waitForExistence(timeout: 5))
        XCTAssertEqual(follow.label, "Following")
        capture("10c-someone-you-follow")
        app.buttons["message"].firstMatch.tap()
        XCTAssertTrue(element("thread").waitForExistence(timeout: 5), "Message opens the conversation")
        goBack()
        XCTAssertTrue(follow.waitForExistence(timeout: 5))
        goBack()
        XCTAssertTrue(element("people-followers").waitForExistence(timeout: 5))
        goBack()
        element("stat-following").tap()
        XCTAssertTrue(element("people-following").waitForExistence(timeout: 5), "following opens")
        goBack()
        XCTAssertTrue(element("profile").waitForExistence(timeout: 5))

        // Your own post: edit its caption, then delete it.
        app.buttons["grid-post-2"].firstMatch.tap()
        XCTAssertTrue(element("post-detail").waitForExistence(timeout: 5))
        app.buttons["post-options"].firstMatch.tap()
        let editAction = app.buttons["Edit"].firstMatch
        XCTAssertTrue(editAction.waitForExistence(timeout: 3), "your post's menu offers Edit")
        capture("10d-post-options")
        editAction.tap()
        XCTAssertTrue(element("edit-post").waitForExistence(timeout: 5))
        let captionField = app.textViews["edit-caption"].exists ? app.textViews["edit-caption"] : app.textFields["edit-caption"]
        captionField.tap()
        captionField.typeText(" Edited on the train.")
        capture("10e-edit-post")
        app.buttons["save-post"].firstMatch.tap()
        XCTAssertTrue(element("edit-post").waitForNonExistence(timeout: 5), "saving closes the sheet")
        let edited = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Edited on the train.'")).firstMatch
        XCTAssertTrue(edited.waitForExistence(timeout: 5), "the new caption shows")
        XCTAssertTrue(app.staticTexts["· edited"].firstMatch.exists, "the post says it was edited")

        app.buttons["post-options"].firstMatch.tap()
        app.buttons["Delete"].firstMatch.tap()
        let confirm = app.buttons["confirm-delete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), "deleting asks first")
        capture("10f-delete-post")
        confirm.tap()
        XCTAssertTrue(element("profile").waitForExistence(timeout: 5), "deleting returns to the profile")
        XCTAssertTrue(app.buttons["grid-post-2"].waitForNonExistence(timeout: 5), "the post is gone from the grid")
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

    /// The back button. iOS 27 moves it out of the navigation bar into a toolbar (and, on an
    /// open iPhone Duo, to the side), so find it by its identifier anywhere.
    private func goBack() {
        app.buttons["BackButton"].firstMatch.tap()
    }

    /// A tab: in the tab bar on a phone, in the top bar or side rail on iPad and the open Duo.
    private func tab(_ name: String) {
        let inTabBar = app.tabBars.buttons[name].firstMatch
        if inTabBar.exists {
            inTabBar.tap()
        } else {
            let candidates = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex
            let tabTypes: Set<XCUIElement.ElementType> = [.button, .radioButton, .tab]
            guard let target = candidates.first(where: { tabTypes.contains($0.elementType) && $0.isHittable }) else {
                XCTFail("no tab named \(name)")
                return
            }
            target.tap()
        }
    }

    private func capture(_ name: String) {
        // The screen the app is on. An iPhone Duo has two and only one is lit (the inner one
        // when open, the outer one when folded); a dark display compresses to almost nothing, so
        // the screenshot with the most image data is the lit one.
        let shot = XCUIScreen.screens.map { $0.screenshot() }
            .max { $0.pngRepresentation.count < $1.pngRepresentation.count } ?? app.screenshot()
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
