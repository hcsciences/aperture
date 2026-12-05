import Foundation
import Testing

@testable import ApertureKit

@Suite struct SignInTests {
    @Test func pkceMatchesRFC7636() {
        // The worked example in RFC 7636, appendix B.
        #expect(PKCE.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let pkce = PKCE()
        #expect(pkce.verifier.count >= 43)
        #expect(pkce.challenge.count == 43)
        #expect(PKCE().verifier != pkce.verifier)
    }

    @Test(arguments: [
        ("goes.example.ts.net:10443", "https://goes.example.ts.net:10443"),
        ("https://Photos.Family.org/accounts/login?x=1", "https://photos.family.org"),
        ("  photos.family.org  ", "https://photos.family.org"),
        ("localhost:4000", "http://localhost:4000"),
        ("http://192.168.1.20:4000", "http://192.168.1.20:4000"),
    ])
    func serverAddresses(input: String, expected: String) throws {
        #expect(try ServerAddress.normalize(input).get().absoluteString == expected)
    }

    @Test func refusesPlainHTTPOnTheInternet() {
        #expect(ServerAddress.normalize("http://photos.family.org") == .failure(.insecure))
        #expect(ServerAddress.normalize("") == .failure(.empty))
        #expect(ServerAddress.normalize("ftp://photos.family.org") == .failure(.invalid))
        #expect(ServerAddress.normalize("nonsense") == .failure(.invalid))
    }

    @Test func callbackMustAnswerThisRequest() throws {
        let pkce = PKCE()
        let good = URL(string: "aperture://oauth?code=apc_123&state=\(pkce.state)")!
        #expect(try SignIn.code(from: good, expecting: pkce) == "apc_123")

        let forged = URL(string: "aperture://oauth?code=apc_123&state=other")!
        #expect(throws: SignIn.Problem.stateMismatch) { try SignIn.code(from: forged, expecting: pkce) }

        let denied = URL(string: "aperture://oauth?error=access_denied&state=\(pkce.state)")!
        #expect(throws: SignIn.Problem.canceled) { try SignIn.code(from: denied, expecting: pkce) }
    }

    @Test func tokensOnlyGoToTheirOwnServer() {
        let server = URL(string: "https://goes.example.ts.net:10443")!
        #expect(APIClient.sameOrigin(URL(string: "https://goes.example.ts.net:10443/media/u/1/a.jpg")!, server))
        #expect(!APIClient.sameOrigin(URL(string: "https://goes.example.ts.net/media/u/1/a.jpg")!, server))
        #expect(!APIClient.sameOrigin(URL(string: "https://evil.example/media/u/1/a.jpg")!, server))
        #expect(!APIClient.sameOrigin(URL(string: "http://goes.example.ts.net:10443/x")!, server))
    }

    @Test func dateStampPadsLikeACamera() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5))!
        #expect(DateStamp.text(for: date, calendar: calendar) == "'26 12 !5")
        let old = calendar.date(from: DateComponents(year: 1998, month: 8, day: 14))!
        #expect(DateStamp.text(for: old, calendar: calendar) == "'98 !8 14")
    }

    @Test func hashtags() {
        #expect(Hashtags.extract(from: "Fresh bread #Bakery #sourdough!") == ["bakery", "sourdough"])
    }
}
