import XCTest
import TelegramLinks

final class ExternalLinkTargetTests: XCTestCase {
    func testSchemesAndEmailAddresses() throws {
        let cases = [
            ("example.org/path", "http://example.org/path"),
            ("httpbin.org/get", "http://httpbin.org/get"),
            ("ftp.gnu.org/pub", "http://ftp.gnu.org/pub"),
            ("https://example.org/path", "https://example.org/path"),
            ("ftp://example.org/file", "ftp://example.org/file"),
            ("https:/example.org/path", "https:/example.org/path"),
            ("https:example.org/path", "https:example.org/path"),
            ("HTTPS:/example.org/path", "HTTPS:/example.org/path"),
            ("HTTPS:example.org/path", "HTTPS:example.org/path"),
            ("HTTP:example.org/path", "HTTP:example.org/path"),
            ("FTP:example.org/file", "FTP:example.org/file"),
            ("chat://example.org/path", "chat://example.org/path"),
            ("elevenchars://example.org/path", "elevenchars://example.org/path"), ("mytonwallet-tc://?v=2&id=1", "mytonwallet-tc://?v=2&id=1"), ("example.org/?next=https://a.org", "http://example.org/?next=https://a.org"), ("a://b/🎵🎵🎵", "a://b/%F0%9F%8E%B5%F0%9F%8E%B5%F0%9F%8E%B5"),
            ("alice@example.org", "mailto:alice@example.org"),
            ("mailto:alice@example.org", "mailto:alice@example.org"),
            ("MAILTO:alice@example.org", "MAILTO:alice@example.org"),
        ]
        for (input, expected) in cases {
            let target = try XCTUnwrap(ExternalLinkTarget(input, isEmail: { $0 == "alice@example.org" }))
            XCTAssertEqual(target.url.absoluteString, expected, input)
        }
        XCTAssertEqual(try XCTUnwrap(ExternalLinkTarget("MAILTO:alice@example.org", isEmail: { _ in true })).url.absoluteString, "MAILTO:alice@example.org")
        XCTAssertNil(ExternalLinkTarget("http://[invalid", isEmail: { _ in false }))
    }

    func testMultipleFragmentSeparatorsAreEscapedAfterTheFirst() throws {
        var checkedAddress: String?
        let target = try XCTUnwrap(ExternalLinkTarget("https://example.org/path#one#two#three", isEmail: {
            checkedAddress = $0
            return false
        }))
        XCTAssertEqual(checkedAddress, "https://example.org/path#one%23two%23three")
        XCTAssertEqual(target.url.fragment, "one%23two%23three")
        XCTAssertEqual(target.displayURL, "https://example.org/path#one#two#three")
    }

    func testALinkKeepsItsCharactersInTheirOrder() throws {
        let link = "https://example.org/\u{0}\u{200D}/path"
        XCTAssertEqual(try XCTUnwrap(ExternalLinkTarget(link, isEmail: { _ in false })).url.absoluteString, "https://example.org/%00%E2%80%8D/path")
    }

    func testALinkOfFragmentSeparatorsIsEscapedInOnePass() {
        for count in [1, 2, 100_000] {
            var checkedAddress: String?
            _ = ExternalLinkTarget("https://example.org/" + String(repeating: "#", count: count), isEmail: {
                checkedAddress = $0
                return false
            })
            XCTAssertEqual(checkedAddress, "https://example.org/#" + String(repeating: "%23", count: count - 1))
        }
    }

    func testConfirmationNamesTheHostThatOpens() throws {
        let cases = [
            ("https://user%2Fname@example.org/path", "https://example.org/path"), ("https://known.example%2F@other.example/", "https://other.example/"),
            ("https://name:word@other.example:8080/a?b#c", "https://other.example:8080/a?b#c"), ("ftp://name@other.example/file", "ftp://other.example/file"),
            ("https:known.example%2F@other.example/", "https://other.example/"), ("https:///known.example%2F@other.example/", "https://other.example/"),
            ("https://known.example%2F.other.example/", "https://known.example%2F.other.example/"), ("https://other.example/@known.example/", "https://other.example/@known.example/"),
        ]
        for (link, shown) in cases {
            let target = try XCTUnwrap(ExternalLinkTarget(link, isEmail: { _ in false }))
            XCTAssertEqual(target.displayURL, shown, link)
            XCTAssertEqual(target.url.absoluteString, link)
        }
    }

    func testConfirmationShowsReadableTextAndNoControlCharacters() throws {
        let cases = [
            ("https://example.org/путь?ключ=1#часть", "https://example.org/путь?ключ=1#часть"), ("https://example.org/%D0%BA?a=b%20c#d", "https://example.org/к?a=b c#d"),
            ("https://example.org/a%0A%0D%09b%00%7F%C2%85", "https://example.org/a%0A%0D%09b%00%7F%C2%85"), ("https://example.org/a\u{2028}b\u{2029}c", "https://example.org/a%E2%80%A8b%E2%80%A9c"),
            ("https://example.org/a\u{202E}b?c=\u{2066}d#\u{200F}\u{61C}", "https://example.org/a%E2%80%AEb?c=%E2%81%A6d#%E2%80%8F%D8%9C"),
            ("https://example.org/می\u{200C}خواهم/👨\u{200D}👩", "https://example.org/می\u{200C}خواهم/👨\u{200D}👩"), ("https://example.org/%FF/%D0%BA", "https://example.org/%FF/%D0%BA"),
            ("https://bücher.example/straße", "https://xn--bcher-kva.example/straße"), ("https://b%C3%BCcher.example/", "https://bücher.example/"),
            ("http://[::1]:80/a", "http://[::1]:80/a"), ("mailto:alice@example.org?subject=Привет", "mailto:alice@example.org?subject=Привет"), ("mytonwallet-tc://?v=2&id=1", "mytonwallet-tc://?v=2&id=1"),
        ]
        for (link, shown) in cases {
            XCTAssertEqual(try XCTUnwrap(ExternalLinkTarget(link, isEmail: { _ in false })).displayURL, shown, link)
        }
    }

    func testSpacesAroundALinkAreIgnored() throws {
        let spaces = String(repeating: " ", count: 1_000_000)
        for (link, expected) in [("\u{2028} \r\nhttps://example.org/a b\t\n", "https://example.org/a%20b"), (spaces + "example.org" + spaces, "http://example.org")] {
            XCTAssertEqual(try XCTUnwrap(ExternalLinkTarget(link, isEmail: { _ in false })).url.absoluteString, expected)
        }
    }

    func testConfirmationShowsTheSiteOfALinkThatIsTooLongToShow() throws {
        let filler = String(repeating: "a", count: 4_096)
        let cases: [(link: String, shown: String)] = [
            ("https://a.org/\(filler.dropLast(14))", "https://a.org/\(filler.dropLast(14))"),
            ("https://a.org/\(filler.dropLast(13))", "https://a.org/…"),
            ("https://a.org&\(filler)@example.com/path", "https://example.com/path"), ("https://a.org&\(filler)@example.com/\(filler)", "https://example.com/…"),
            ("mailto:\(filler)", "mailto:\(filler.dropLast(7))…"),
            ("chat://\(filler)\(filler)", "chat://\(filler.dropLast(7))…"),
            ("mailto:e" + String(repeating: "\u{301}", count: 4_096), "mailto:e" + String(repeating: "\u{301}", count: 4_088) + "…"),
        ]
        for (link, shown) in cases {
            XCTAssertEqual(try XCTUnwrap(ExternalLinkTarget(link, isEmail: { _ in false })).displayURL, shown)
        }
    }

    func testInternationalizedDomainClassification() throws {
        for input in ["https://bücher.example", "https://xn--bcher-kva.example"] {
            let target = try XCTUnwrap(ExternalLinkTarget(input, isEmail: { _ in false }))
            XCTAssertEqual(target.idnASCIIHost, "xn--bcher-kva.example", input)
        }
        XCTAssertEqual(try XCTUnwrap(ExternalLinkTarget("https://%CD%B8.example", isEmail: { _ in false })).idnASCIIHost, "\u{378}.example")
        XCTAssertNil(try XCTUnwrap(ExternalLinkTarget("https://example.org", isEmail: { _ in false })).idnASCIIHost)
    }

    func testAppStoreRewriteOnlyChangesTheURLUsedForOpening() throws {
        let input = "https://itunes.apple.com/us/app/example/id123"
        let target = try XCTUnwrap(ExternalLinkTarget(input, isEmail: { _ in false }))
        XCTAssertEqual(target.url.absoluteString, input)
        XCTAssertEqual(target.displayURL, input)
        XCTAssertEqual(target.openURL.absoluteString, "itms://itunes.apple.com/us/app/example/id123")
        for rewritten in ["https://geo.itunes.apple.com/us/app/id123", "https://ITUNES.APPLE.COM/us/app/id123", "https://GEO.ITUNES.APPLE.COM/us/app/id123", "https://itunes.apple.com@geo.itunes.apple.com/us/app/id123", "https://itunes.apple.com:pass@geo.itunes.apple.com/us/app/id123"] {
            XCTAssertEqual(try XCTUnwrap(ExternalLinkTarget(rewritten, isEmail: { _ in false })).openURL.absoluteString, "itms://itunes.apple.com/us/app/id123", rewritten)
        }
        for other in ["https://example.org", "https://example.org/itunes.apple.com/page", "https://web.archive.org/web/2015/https://itunes.apple.com/us/app/id123", "https://example.org/?q=itunes.apple.com", "https://itunes.apple.com.example.org/page", "https://itunes.apple.com@example.org/page", "https://notitunes.apple.com/page"] {
            let target = try XCTUnwrap(ExternalLinkTarget(other, isEmail: { _ in false }))
            XCTAssertEqual(target.openURL, target.url, other)
        }
    }

    func testAutologinTokenGoesOnlyToListedHosts() {
        func apply(_ link: String, test: Bool = false) -> String? { autologinLink(link, token: "a b&c", domains: ["Translations.example.org", "example.org"], isTestServer: test) }
        XCTAssertEqual(apply("https://example.org"), "https://example.org?autologin_token=a%20b%26c")
        XCTAssertEqual(apply("HTTP://Translations.Example.org/en?x=1#part"), "https://Translations.Example.org/en?x=1&autologin_token=a%20b%26c#part")
        XCTAssertEqual(apply("https://example.org/a?x=1", test: true), "https://example.org/a?x=1&autologin_token=a%20b%26c&_test=1")
        for link in ["https://www.example.org", "https://example.org.evil.com", "https://evil.com/example.org", "https://example.org@evil.com", "https://user@example.org", "https://user:pw@example.org", "https://:pw@example.org", "ftp://example.org", "tg://example.org", "example.org/path", ""] {
            XCTAssertNil(apply(link), link)
        }
        XCTAssertNil(autologinLink("https://example.org", token: "t", domains: [], isTestServer: false))
    }
}
