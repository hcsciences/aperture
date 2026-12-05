import Foundation

/// The film-camera date stamp every post and story wears: `'26 12  5`.
///
/// Like a date-back camera, single digits are padded with a blank segment rather than a zero.
/// The same rule as the web (`ApertureWeb.UI.stamp_text/1`), where the blank is written "!".
public enum DateStamp {
    public enum Glyph: Hashable, Sendable {
        case digit(Int)
        case blank
        case apostrophe
        case space
    }

    public static func glyphs(for date: Date, calendar: Calendar = .current) -> [Glyph] {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let year = (parts.year ?? 0) % 100
        var glyphs: [Glyph] = [.apostrophe, .digit(year / 10), .digit(year % 10), .space]
        glyphs += padded(parts.month ?? 0)
        glyphs.append(.space)
        glyphs += padded(parts.day ?? 0)
        return glyphs
    }

    /// The stamp as text, with "!" for a blank segment (matches the web).
    public static func text(for date: Date, calendar: Calendar = .current) -> String {
        glyphs(for: date, calendar: calendar).map { glyph in
            switch glyph {
            case .digit(let d): String(d)
            case .blank: "!"
            case .apostrophe: "'"
            case .space: " "
            }
        }.joined()
    }

    /// How the stamp reads aloud: "December 5, 2026".
    public static func spoken(for date: Date, calendar: Calendar = .current) -> String {
        var style = Date.FormatStyle(date: .long, time: .omitted)
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    private static func padded(_ n: Int) -> [Glyph] {
        n < 10 ? [.blank, .digit(n)] : [.digit(n / 10), .digit(n % 10)]
    }
}
