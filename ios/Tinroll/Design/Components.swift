import ApertureKit
import SwiftUI

/// A round profile photo, optionally inside a story ring.
struct Avatar: View {
    enum Ring { case none, unseen, seen, closeFriends }

    var url: URL?
    var size: CGFloat = 32
    var ring: Ring = .none

    var body: some View {
        RemoteImage(url: url, maxSize: size)
            .frame(width: size, height: size)
            .clipShape(.circle)
            .overlay(Circle().strokeBorder(Palette.line, lineWidth: ring == .none ? 0.5 : 0))
            .padding(ring == .none ? 0 : max(2.5, size * 0.06))
            .background {
                switch ring {
                case .none: EmptyView()
                case .unseen: Circle().strokeBorder(Palette.storyRing, lineWidth: max(2, size * 0.05))
                case .closeFriends: Circle().strokeBorder(Color.green, lineWidth: max(2, size * 0.05))
                case .seen: Circle().strokeBorder(Palette.line, lineWidth: 1)
                }
            }
            .accessibilityHidden(true)
    }
}

/// The label on accounts run by an AI agent.
struct AILabel: View {
    var body: some View {
        Text("AI")
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .foregroundStyle(Palette.muted)
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Palette.muted.opacity(0.6), lineWidth: 1))
            .accessibilityLabel("AI agent")
    }
}

/// A username, with the AI label for agents.
struct UsernameLabel: View {
    var user: UserSummary
    var font: Font = .subheadline.weight(.semibold)

    var body: some View {
        HStack(spacing: 4) {
            Text(user.username).font(font).lineLimit(1)
            if user.isVerified {
                Image(systemName: "checkmark.seal.fill").font(.caption).foregroundStyle(Palette.action)
                    .accessibilityLabel("Verified")
            }
            if user.isAgent { AILabel() }
        }
    }
}

/// Caption text with #hashtags, @mentions and web links tappable. Hashtags and mentions open in
/// the app (see `AppLink`).
enum RichText {
    static func attributed(_ text: String, leading username: String? = nil, linkColor: Color = Palette.action) -> AttributedString {
        var result = AttributedString()
        if let username {
            var name = AttributedString(username + " ")
            name.font = .subheadline.weight(.semibold)
            name.link = AppLink.profile(username).url
            name.foregroundColor = Palette.ink
            result += name
        }
        var body = AttributedString(text)
        let pattern = #/(#[\p{L}\p{N}_]{1,100})|(@[A-Za-z0-9._]{2,30})|(https?://[^\s]+)/#
        for match in text.matches(of: pattern) {
            guard let range = Range(match.range, in: body) else { continue }
            let token = String(text[match.range])
            let link: URL? =
                if token.hasPrefix("#") { AppLink.hashtag(String(token.dropFirst())).url }
                else if token.hasPrefix("@") { AppLink.profile(String(token.dropFirst()).trimmingCharacters(in: CharacterSet(charactersIn: "."))).url }
                else { URL(string: token) }
            body[range].link = link
            body[range].foregroundColor = linkColor
            if linkColor != Palette.action { body[range].font = .subheadline.weight(.semibold) }
        }
        result += body
        return result
    }
}

/// A centered message for an empty or failed screen, with an optional action.
struct StatusView: View {
    var systemImage: String
    var title: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            if let message { Text(message) }
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.bordered)
            }
        }
    }
}

extension Date {
    /// "2h", "3d", or a date for older things: the compact age Instagram-like apps show.
    var shortAge: String {
        let seconds = Date.now.timeIntervalSince(self)
        switch seconds {
        case ..<0: return formatted(.dateTime.month(.abbreviated).day())
        case ..<60: return "now"
        case ..<3600: return "\(Int(seconds / 60))m"
        case ..<86_400: return "\(Int(seconds / 3600))h"
        case ..<(7 * 86_400): return "\(Int(seconds / 86_400))d"
        default:
            let sameYear = Calendar.current.isDate(self, equalTo: .now, toGranularity: .year)
            return sameYear
                ? formatted(.dateTime.month(.abbreviated).day())
                : formatted(.dateTime.month(.abbreviated).day().year())
        }
    }
}

extension Int {
    /// 1,234 → "1,234"; 12,345 → "12.3K".
    var compact: String {
        self < 10_000 ? formatted() : formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
    }
}

/// A list section's heading in the text color, not the system's light gray, which read as
/// disabled.
struct SectionHeader: View {
    var title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Palette.ink)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }
}

extension Section where Parent == SectionHeader, Content: View, Footer == EmptyView {
    /// A section under a `SectionHeader`.
    @MainActor
    init(heading: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { SectionHeader(heading) })
    }
}

extension Collection {
    /// The element at `index`, or nil when it's out of range.
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// A caption cut to `lineLimit` lines, with "more" under it when it's cut, which shows the
/// rest (and "less" folds it again). Links in it (#tags, @people) stay tappable. It's cut after
/// a whole word: a word split by the ellipsis ("pl…") would jump to the next line on opening.
struct ExpandableCaption: View {
    var text: AttributedString
    var lineLimit: Int
    var moreColor: Color = Palette.muted

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var shownHeight: CGFloat = 0
    @State private var width: CGFloat = 0
    /// The caption up to the last whole word that fits, with "…"; nil when it all fits.
    @State private var trimmed: AttributedString?

    private var cut: Bool { fullHeight > shownHeight + 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(expanded ? text : (trimmed ?? text))
                .font(.subheadline)
                .lineLimit(expanded ? nil : lineLimit)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shownHeight = $0 }
                // The whole caption, unseen, to tell whether the shown one is cut.
                .background(alignment: .topLeading) {
                    Text(text)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                        .accessibilityHidden(true)
                }
            if cut || expanded {
                Button(expanded ? "less" : "more") {
                    withAnimation(.snappy(duration: 0.25)) { expanded.toggle() }
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(moreColor)
                .buttonStyle(.plain)
                .accessibilityLabel(expanded ? "Show less of the caption" : "Show the whole caption")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: TrimKey(text: text, width: width, typeSize: typeSize, lines: lineLimit), initial: true) { _, key in
            trimmed = WordTrim.trimmed(key.text, width: key.width, lines: key.lines, typeSize: key.typeSize)
        }
    }

    private struct TrimKey: Equatable {
        var text: AttributedString
        var width: CGFloat
        var typeSize: DynamicTypeSize
        var lines: Int
    }
}

/// Finds where to cut a caption so it ends on a whole word followed by "…" within some lines,
/// laying it out with TextKit in the caption's font (semibold where the caption sets a font:
/// the username, and links over video).
enum WordTrim {
    static func trimmed(_ text: AttributedString, width: CGFloat, lines: Int, typeSize: DynamicTypeSize) -> AttributedString? {
        guard width > 0, lines > 0 else { return nil }
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let regular = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
        let bold = UIFont.systemFont(ofSize: regular.pointSize, weight: .semibold)

        let measured = NSMutableAttributedString()
        for run in text.runs {
            measured.append(NSAttributedString(
                string: String(text[run.range].characters),
                attributes: [.font: run.font == nil ? regular : bold]))
        }
        let ends = lineEnds(measured, width: width)
        guard ends.count > lines else { return nil }

        let string = measured.string as NSString
        let spaces = CharacterSet.whitespacesAndNewlines
        func isSpace(_ i: Int) -> Bool {
            guard let scalar = UnicodeScalar(string.character(at: i)) else { return false }
            return spaces.contains(scalar)
        }
        // Lines wrap between words, so the last line that fits ends on one. Drop words from
        // its end until the "…" fits too.
        var end = ends[lines - 1]
        while end > 0 {
            while end > 0, isSpace(end - 1) { end -= 1 }
            guard end > 0 else { return nil }
            let candidate = NSMutableAttributedString(attributedString: measured.attributedSubstring(from: NSRange(location: 0, length: end)))
            candidate.append(NSAttributedString(string: "…", attributes: [.font: regular]))
            if lineEnds(candidate, width: width).count <= lines { break }
            // Back to the space before this word; one long word with none falls back to the
            // ordinary cut.
            let space = string.rangeOfCharacter(from: spaces, options: .backwards, range: NSRange(location: 0, length: end))
            guard space.location != NSNotFound else { return nil }
            end = space.location
        }
        guard end > 0 else { return nil }

        let full = String(text.characters)
        let stop = String.Index(utf16Offset: end, in: full)
        let index = text.characters.index(text.startIndex, offsetBy: full.distance(from: full.startIndex, to: stop))
        var result = AttributedString(text[..<index])
        result += AttributedString("…")
        return result
    }

    /// Where each laid-out line ends, in UTF-16 offsets.
    private static func lineEnds(_ string: NSAttributedString, width: CGFloat) -> [Int] {
        let storage = NSTextStorage(attributedString: string)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        var ends: [Int] = []
        layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) { _, _, _, glyphs, _ in
            ends.append(NSMaxRange(layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)))
        }
        return ends
    }
}
