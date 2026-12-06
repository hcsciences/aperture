// TinrollUITests/DemoMoreUITests.swift
import XCTest

/// The second half of the demo walkthrough: everything that came with parity with the web.
/// Favorites, places, likes, sending a post, comment replies, saved collections, the studio,
/// follow requests, highlights, close friends, story reactions, group messages, reactions,
/// suggestions and the relationship menu. Like `DemoWalkthroughUITests`, it's a smoke test and
/// a screenshot source (APERTURE_SCREENSHOTS_DIR).
@MainActor
final class DemoMoreUITests: XCTestCase {
    private var app: XCUIApplication!

    func testEverythingElse() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-acceptedStandards"]
        app.launch()
        let notNow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) { notNow.tap() }

        XCTAssertTrue(element("home").waitForExistence(timeout: 10))

        // Favorites: only the people you starred (Theo, in the demo).
        app.buttons["Favorites"].firstMatch.tap()
        XCTAssertTrue(element("post-5").waitForExistence(timeout: 5), "Theo's post is in Favorites")
        XCTAssertFalse(element("post-2").exists, "your own posts aren't")
        capture("p01-favorites")

        // Pinch a photo: it zooms above everything, then springs back on release.
        let photo = element("media-5")
        photo.pinch(withScale: 3, velocity: 0.6)
        XCTAssertTrue(photo.waitForExistence(timeout: 3))
        XCTAssertTrue(photo.isHittable, "back in place after letting go")
        app.buttons["Following"].firstMatch.tap()
        XCTAssertTrue(element("home").waitForExistence(timeout: 5))

        // A place opens every post tagged with it.
        reveal(element("location-2")).tap()
        XCTAssertTrue(element("location").waitForExistence(timeout: 5))
        XCTAssertTrue(element("grid-post-2").waitForExistence(timeout: 5))
        capture("p02-location")
        goBack()

        // The like count opens who liked it.
        reveal(element("likes-2")).tap()
        XCTAssertTrue(element("likers").waitForExistence(timeout: 5))
        capture("p02b-likers")
        goBack()

        // Send the post to someone.
        reveal(element("send-post-2")).tap()
        XCTAssertTrue(element("send-post-sheet").waitForExistence(timeout: 5))
        element("pick-theo.lens").tap()
        capture("p03-send")
        element("send-post-confirm").tap()
        XCTAssertTrue(element("send-post-sheet").waitForNonExistence(timeout: 5), "sending closes the sheet")

        // Reply to a comment and like it.
        reveal(element("post-2").buttons["Comments"].firstMatch).tap()
        XCTAssertTrue(element("post-detail").waitForExistence(timeout: 5))
        element("like-comment-3").tap()
        element("reply-3").tap()
        let field = app.textViews["comment-field"].exists ? app.textViews["comment-field"] : app.textFields["comment-field"]
        // Reply focuses the field; on some screens it hasn't yet when typing starts.
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
        field.typeText("Kodak Gold!")
        element("send-comment").tap()
        let reply = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Kodak Gold!'")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 5), "the reply appears under the comment")
        capture("p04-comments")
        goBack()

        // Saved posts and a new collection.
        tab("Profile")
        XCTAssertTrue(element("profile").waitForExistence(timeout: 5))
        element("saved-link").tap()
        XCTAssertTrue(element("saved").waitForExistence(timeout: 5))
        element("saved-options").tap()
        element("new-collection").tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.typeText("Darkroom")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Darkroom"].waitForExistence(timeout: 5), "the collection appears")
        capture("p05-saved")
        goBack()

        // The studio: a calendar, then what's scheduled.
        element("studio-link").tap()
        XCTAssertTrue(element("studio").waitForExistence(timeout: 5))
        capture("p06-studio")
        app.buttons["Scheduled"].firstMatch.tap()
        XCTAssertTrue(element("studio-post-4").waitForExistence(timeout: 5), "next week's post is scheduled")
        capture("p06b-scheduled")
        goBack()

        // A follow request: accept it.
        element("follow-requests-link").tap()
        XCTAssertTrue(element("follow-requests").waitForExistence(timeout: 5))
        let accept = app.buttons["accept-kai"].firstMatch
        XCTAssertTrue(accept.waitForExistence(timeout: 5))
        capture("p07-follow-requests")
        accept.tap()
        XCTAssertTrue(accept.waitForNonExistence(timeout: 5), "answered requests leave the list")
        goBack()

        // Reels and tagged posts on the profile.
        element("profile-tab-reels").tap()
        element("profile-tab-posts").tap()
        XCTAssertTrue(element("grid-post-1").waitForExistence(timeout: 5))

        // Edit a carousel's items: remove one, move another earlier; the order sticks.
        app.buttons["grid-post-1"].firstMatch.tap()
        XCTAssertTrue(element("post-detail").waitForExistence(timeout: 5))
        func openEdit() {
            app.buttons["post-options"].firstMatch.tap()
            let edit = app.buttons["Edit"].firstMatch
            XCTAssertTrue(edit.waitForExistence(timeout: 3))
            edit.tap()
            XCTAssertTrue(element("edit-post").waitForExistence(timeout: 5))
        }
        openEdit()
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier MATCHES 'edit-media-[0-9]+'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5), "a carousel lists its items")
        let ids = rows.allElementsBoundByIndex.sorted { $0.frame.minY < $1.frame.minY }.map(\.identifier)
        XCTAssertEqual(ids.count, 3)
        let (first, second, third) = (ids[0], ids[1], ids[2])
        app.buttons["remove-media-" + second.dropFirst("edit-media-".count)].firstMatch.tap()
        XCTAssertTrue(element(second).waitForNonExistence(timeout: 3))
        element(third).buttons["Move earlier"].tap()
        capture("p08b-edit-carousel")
        app.buttons["save-post"].firstMatch.tap()
        XCTAssertTrue(element("edit-post").waitForNonExistence(timeout: 5), "saving closes the sheet")
        openEdit()
        XCTAssertTrue(element(third).waitForExistence(timeout: 5))
        XCTAssertFalse(element(second).exists, "the removed item is gone")
        XCTAssertLessThan(element(third).frame.minY, element(first).frame.minY, "the new order stuck")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(element("edit-post").waitForNonExistence(timeout: 5))
        goBack()
        XCTAssertTrue(element("grid-post-1").waitForExistence(timeout: 5))

        // A new highlight from past stories.
        element("new-highlight").tap()
        XCTAssertTrue(element("highlight-editor").waitForExistence(timeout: 5))
        let title = app.textFields["highlight-title"].firstMatch
        title.tap()
        title.typeText("Temples")
        element("archive-story-2").tap()
        capture("p08-highlight")
        element("save-highlight").tap()
        XCTAssertTrue(element("highlight-editor").waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Highlight: Temples"].waitForExistence(timeout: 5), "the highlight joins the row")

        // Close friends, from Settings.
        app.buttons["Settings"].firstMatch.tap()
        element("close-friends-link").tap()
        XCTAssertTrue(element("close-friends").waitForExistence(timeout: 5))
        XCTAssertTrue(element("remove-close-friend-juniper").waitForExistence(timeout: 5))
        capture("p09-close-friends")
        goBack()
        goBack()

        // Someone's profile: favorites, close friends and muting live in its menu.
        tab("Search")
        XCTAssertTrue(element("suggestions").waitForExistence(timeout: 5), "people to follow sit above Explore")
        capture("p10-suggestions")
        tab("Home")
        reveal(app.buttons["Favorites"].firstMatch, up: true).tap()
        reveal(app.buttons.matching(NSPredicate(format: "label == 'theo.lens, open profile'")).firstMatch).tap()
        XCTAssertTrue(element("profile").waitForExistence(timeout: 5))
        element("profile-options").tap()
        XCTAssertTrue(element("favorite-action").waitForExistence(timeout: 3))
        XCTAssertTrue(element("mute-menu").exists)
        capture("p11-relationship-menu")
        element("close-friend-action").tap()
        goBack()
        app.buttons["Following"].firstMatch.tap()

        // Someone's story: a quick reaction. (The demo's own stories are past ones, kept for
        // highlights, so "Seen by" on your own story only shows against a server.)
        // Switching back to Following reloads the feed and its tray, which can swallow a tap
        // that lands mid-reload; tap again if the story didn't open.
        reveal(element("story-theo.lens"), up: true).tap()
        if !element("story-viewer").waitForExistence(timeout: 3) {
            reveal(element("story-theo.lens"), up: true).tap()
        }
        XCTAssertTrue(element("story-viewer").waitForExistence(timeout: 5))
        let fire = app.buttons["React with 🔥"].firstMatch
        XCTAssertTrue(fire.waitForExistence(timeout: 3), "others' stories offer quick reactions")
        fire.tap()
        capture("p12-story-reaction")
        app.buttons["Close"].firstMatch.tap()

        // A new group conversation, a message, a reaction.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Messages'")).firstMatch.tap()
        XCTAssertTrue(element("inbox").waitForExistence(timeout: 5))
        element("new-message").tap()
        XCTAssertTrue(element("new-conversation").waitForExistence(timeout: 5))
        element("pick-theo.lens").tap()
        element("pick-juniper").tap()
        let group = app.textFields["group-name"].firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 3), "two people make a group, which can have a name")
        group.tap()
        group.typeText("Darkroom club")
        capture("p13-new-group")
        element("start-chat").tap()
        XCTAssertTrue(element("thread").waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Darkroom club"].waitForExistence(timeout: 5))
        let message = app.textViews["message-field"].exists ? app.textViews["message-field"] : app.textFields["message-field"]
        message.tap()
        message.typeText("Developing Saturday?")
        app.buttons["Send"].firstMatch.tap()
        let sent = app.descendants(matching: .any).matching(NSPredicate(format: "identifier MATCHES 'message-[0-9]+'")).firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 5))
        sent.press(forDuration: 0.8)
        let heart = app.buttons["❤️"].firstMatch
        XCTAssertTrue(heart.waitForExistence(timeout: 3), "holding a message offers reactions")
        heart.tap()
        XCTAssertTrue(
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Reactions'")).firstMatch
                .waitForExistence(timeout: 5), "the reaction shows under the message")
        capture("p14-reaction")
    }

    // MARK: Helpers

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// Scrolls the screen in small steps until `target` exists (lists are lazy) and can be tapped.
    @discardableResult
    private func reveal(_ target: XCUIElement, up: Bool = false) -> XCUIElement {
        _ = target.waitForExistence(timeout: 2)
        let (from, to): (CGFloat, CGFloat) = up ? (0.35, 0.75) : (0.7, 0.45)
        for _ in 0..<16 where !(target.exists && target.isHittable) {
            let window = app.windows.firstMatch
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)))
        }
        XCTAssertTrue(target.isHittable, "\(target) is on screen")
        return target
    }

    private func goBack() {
        app.buttons["BackButton"].firstMatch.tap()
    }

    /// A tab: in the tab bar on a phone, in the top bar or side rail on iPad.
    private func tab(_ name: String) {
        let inTabBar = app.tabBars.buttons[name].firstMatch
        // Scrolling down collapses the tab bar to the current tab; tapping that expands it.
        let collapsed = app.tabBars.buttons.matching(NSPredicate(format: "value BEGINSWITH 'Collapsed'")).firstMatch
        if !inTabBar.exists, collapsed.exists {
            collapsed.tap()
            _ = inTabBar.waitForExistence(timeout: 2)
        }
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
