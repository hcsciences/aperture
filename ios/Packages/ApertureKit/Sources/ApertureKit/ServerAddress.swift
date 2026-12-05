import Foundation

/// Turns what someone types ("goes.example.ts.net:10443", "https://photos.family.org/") into the
/// server's base URL.
///
/// HTTPS is required, because tokens travel in every request. The one exception is a server on
/// this device or the local network (localhost, *.local and private addresses), for development.
public enum ServerAddress {
    public enum Problem: Error, Equatable, Sendable {
        case empty
        case invalid
        case insecure

        public var message: String {
            switch self {
            case .empty: "Enter your server's address."
            case .invalid: "That doesn't look like a web address."
            case .insecure:
                "Use an https:// address. Aperture sends your sign-in with every request, so it only talks to servers over HTTPS."
            }
        }
    }

    public static func normalize(_ input: String) -> Result<URL, Problem> {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(.empty) }
        if !text.contains("://") {
            text = (isLocal(hostOf: text) ? "http://" : "https://") + text
        }
        guard var parts = URLComponents(string: text),
            let scheme = parts.scheme?.lowercased(),
            let host = parts.host, !host.isEmpty, host.contains(".") || host == "localhost"
        else { return .failure(.invalid) }

        switch scheme {
        case "https": break
        case "http" where isLocal(host: host): break
        case "http": return .failure(.insecure)
        default: return .failure(.invalid)
        }

        parts.scheme = scheme
        parts.host = host.lowercased()
        // The base is the server root: drop any path, query or fragment someone pasted.
        parts.path = ""
        parts.query = nil
        parts.fragment = nil
        parts.user = nil
        parts.password = nil
        guard let url = parts.url else { return .failure(.invalid) }
        return .success(url)
    }

    private static func isLocal(hostOf text: String) -> Bool {
        let host = text.split(separator: "/").first.map(String.init) ?? text
        return isLocal(host: host.split(separator: ":").first.map(String.init) ?? host)
    }

    static func isLocal(host: String) -> Bool {
        let h = host.lowercased()
        if h == "localhost" || h.hasSuffix(".local") || h == "127.0.0.1" { return true }
        let octets = h.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4 else { return false }
        switch (octets[0], octets[1]) {
        case (10, _), (192, 168): return true
        case (172, 16...31): return true
        default: return false
        }
    }
}
