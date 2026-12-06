import Foundation

/// Something a person can report to their server's admins.
public enum ReportSubject: Sendable, Hashable {
    case post(Int)
    case comment(Int)
    case story(Int)
    case message(Int)
    case user(Int)

    /// The API's `subject_type`.
    public var type: String {
        switch self {
        case .post: "post"
        case .comment: "comment"
        case .story: "story"
        case .message: "message"
        case .user: "user"
        }
    }

    public var id: Int {
        switch self {
        case .post(let id), .comment(let id), .story(let id), .message(let id), .user(let id): id
        }
    }

    /// How the thing is named in UI copy: "Report this post".
    public var noun: String {
        switch self {
        case .user: "account"
        default: type
        }
    }
}

/// Why it's being reported. The raw values are the server's.
public enum ReportReason: String, CaseIterable, Sendable, Identifiable {
    case spam
    case nudity
    case harassment
    case hate
    case violence
    case selfHarm = "self_harm"
    case scam
    case falseInformation = "false_information"
    case intellectualProperty = "intellectual_property"
    case other

    public var id: String { rawValue }

    /// The same wording as the server's admin queue.
    public var label: String {
        switch self {
        case .spam: "Spam"
        case .nudity: "Nudity or sexual content"
        case .harassment: "Bullying or harassment"
        case .hate: "Hate speech or symbols"
        case .violence: "Violence or threats"
        case .selfHarm: "Suicide or self-harm"
        case .scam: "Scam or fraud"
        case .falseInformation: "False information"
        case .intellectualProperty: "Uses my work without permission"
        case .other: "Something else"
        }
    }
}

extension APIError {
    /// Deleting an account needs a sign-in from the last few minutes.
    public var needsRecentSignIn: Bool {
        if case .server(_, "recent_sign_in_required", _) = self { return true }
        return false
    }
}
