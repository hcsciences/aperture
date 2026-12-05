import Foundation

/// How the app reads and writes the server's JSON.
public enum JSONCoding {
    /// snake_case keys become camelCase, with the acronyms Swift spells in capitals:
    /// "avatar_url" → avatarURL, "post_id" → postID, "redirect_uris" → redirectURIs.
    /// Dates are ISO 8601, with or without fractional seconds (the server sends microseconds).
    public static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .custom { path in
            let key = path.last!.stringValue
            return AnyKey(camelCase(key))
        }
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = parseDate(text) else {
                throw DecodingError.dataCorruptedError(
                    in: container, debugDescription: "Not an ISO 8601 date: \(text)")
            }
            return date
        }
        return decoder
    }

    public static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(formatDate(date))
        }
        return encoder
    }

    private static let acronyms: [String: String] = [
        "url": "URL", "urls": "URLs", "uri": "URI", "uris": "URIs", "id": "ID", "ids": "IDs",
    ]

    static func camelCase(_ key: String) -> String {
        let parts = key.split(separator: "_", omittingEmptySubsequences: true).map(String.init)
        guard let first = parts.first else { return key }
        return first
            + parts.dropFirst().map { part in
                acronyms[part] ?? part.prefix(1).uppercased() + part.dropFirst()
            }.joined()
    }

    /// Parses "2026-12-05T03:36:04.914422Z", "2026-12-05T03:36:04Z" or "+02:00" offsets.
    public static func parseDate(_ text: String) -> Date? {
        // Split off any fractional seconds: ISO8601FormatStyle's own fraction parsing is
        // limited to milliseconds on some OS versions.
        var base = text
        var fraction = 0.0
        if let dot = text.firstIndex(of: "."),
            let end = text[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" })
        {
            fraction = Double("0" + text[dot..<end]) ?? 0
            base = String(text[..<dot]) + String(text[end...])
        }
        if let date = try? Date(base, strategy: .iso8601) {
            return date.addingTimeInterval(fraction)
        }
        if let date = try? Date(
            base, strategy: Date.ISO8601FormatStyle().year().month().day())
        {
            return date
        }
        return nil
    }

    public static func formatDate(_ date: Date) -> String {
        date.formatted(.iso8601)
    }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ string: String) { stringValue = string }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}
