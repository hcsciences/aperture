import Foundation
import Testing

@testable import ApertureKit

@Suite("Editing a post")
struct PostEditTests {
    let author = UserSummary(id: 1, name: "Maya", username: "maya")

    func post() -> Post {
        Post(id: 7, author: author, media: [], caption: "Old caption", location: "Milan",
             displayAt: Date(timeIntervalSince1970: 1_700_000_000.123456))
    }

    @Test("nothing changed sends nothing")
    func unchanged() {
        #expect(PostEdit(post()).changes(from: post()).isEmpty)
    }

    @Test("only the changed fields are sent")
    func changedFields() {
        var edit = PostEdit(post())
        edit.caption = "New caption"
        edit.commentsDisabled = true
        let fields = edit.changes(from: post())
        #expect(Set(fields.keys) == ["caption", "comments_disabled"])
        #expect(fields["caption"] as? String == "New caption")
        #expect(fields["comments_disabled"] as? Bool == true)
    }

    @Test("a date within the same second is unchanged; a new day is sent")
    func dates() {
        var edit = PostEdit(post())
        edit.displayAt = post().displayAt.addingTimeInterval(0.4)
        #expect(edit.changes(from: post()).isEmpty)
        edit.displayAt = post().displayAt.addingTimeInterval(-86_400)
        #expect(edit.changes(from: post())["display_at"] is String)
    }

    @Test("reordering or dropping items sends the ids to keep, in order")
    func media() {
        func item(_ id: Int) -> MediaItem { MediaItem(id: id, type: "image", url: URL(string: "https://x.test/\(id)")!) }
        var original = post()
        original.media = [item(1), item(2), item(3)]
        var edit = PostEdit(original)
        #expect(edit.changes(from: original).isEmpty)
        edit.mediaIDs = [3, 1]
        #expect(edit.changes(from: original)["media_ids"] as? [Int] == [3, 1])
        edit.mediaIDs = []
        #expect(edit.changes(from: original)["media_ids"] == nil, "a post keeps at least one")
    }

    @Test("clearing the caption sends an empty one")
    func clearing() {
        var edit = PostEdit(post())
        edit.caption = ""
        #expect(edit.changes(from: post())["caption"] as? String == "")
    }
}
