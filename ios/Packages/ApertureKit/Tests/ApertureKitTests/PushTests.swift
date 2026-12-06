import Foundation
import Testing

@testable import ApertureKit

struct PushTests {
    /// Made by the server: `Aperture.Push.encrypt(json, :binary.copy(<<7>>, 32))`.
    let sealed = "XrI6KNJtgMpyVkVmDe9x1R+8AgJWYEEPG5wqHaLbeiefnQxOnUZK3WZzlEt+VDZiGd9ctEXm3l0r91tF9xMN2WP/GRqon6m5GiGOBaIopuoJZ5T7VT2n5XmI5pin5sFEsyXvWIAcWBO+vbxpfpWunHQz2olDzqX6YRElgZc="
    let key = Data(repeating: 7, count: 32)

    @Test func opensWhatTheServerSealed() throws {
        let content = try PushContent.open(sealed, key: key)
        #expect(content.title == "fan")
        #expect(content.body == "liked your post.")
        #expect(content.kind == "like")
        #expect(content.postID == 5)
        #expect(content.badge == 2)
        #expect(content.thread == "activity")
        #expect(content.userInfo["post_id"] as? Int == 5)
    }

    @Test func refusesTheWrongKey() {
        #expect(throws: (any Error).self) {
            try PushContent.open(sealed, key: Data(repeating: 8, count: 32))
        }
    }

    @Test func refusesATamperedNotification() {
        var bytes = Data(base64Encoded: sealed)!
        bytes[20] ^= 1
        #expect(throws: (any Error).self) {
            try PushContent.open(bytes.base64EncodedString(), key: key)
        }
    }

    @Test func refusesGarbage() {
        #expect(throws: (any Error).self) { try PushContent.open("not base64!", key: key) }
        #expect(throws: (any Error).self) { try PushContent.open(sealed, key: Data(count: 3)) }
    }
}
