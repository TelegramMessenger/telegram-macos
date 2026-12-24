import TelegramLinks
import XCTest

final class AffiliateLinkTests: XCTestCase {
    private let prefixes = ["_tgr_", "_other_"]

    func testAffiliateLinksNameTheirReferrer() {
        let links: [(String, String?)] = [
            ("https://t.me/examplebot?ref=AbC-_1", "AbC-_1"),
            ("tg://resolve?domain=examplebot&ref=AbC", "AbC"),
            ("https://t.me/examplebot?start=_tgr_AbC", "AbC"),
            ("tg://resolve?domain=examplebot&start=_other_AbC", "AbC"),
            ("https://t.me/examplebot?startapp&ref=AbC#top", "AbC"),
            ("https://t.me/examplebot?start=AbC", nil),
            ("https://t.me/examplebot?start=AbC_tgr_", nil),
            ("https://t.me/examplebot?start=_tgr_", nil),
            ("https://t.me/examplebot?ref=", nil),
            ("https://t.me/examplebot#?ref=AbC", nil),
            ("https://t.me/examplebot", nil),
            ("@examplebot", nil),
            ("", nil)
        ]
        for (link, referrer) in links {
            XCTAssertEqual(affiliateReferrer(in: link, startPrefixes: prefixes), referrer, link)
        }
        XCTAssertNil(affiliateReferrer(in: "https://t.me/examplebot?start=AbC", startPrefixes: []))
        XCTAssertNil(affiliateReferrer(in: "https://t.me/examplebot?start=AbC", startPrefixes: [""]))
    }

    func testParsedLinksKeepTheReferrer() {
        for link in ["https://t.me/examplebot?ref=AbC", "T.me/examplebot?ref=AbC", "https://examplebot.t.me?ref=AbC", "https://examplebot.t.me/?start=_tgr_AbC", "tg:resolve?domain=examplebot&start=_tgr_AbC"] {
            guard case let .followResolvedName(parsed, username, _, _, _) = parseInAppLink(link as NSString, options: InAppLinkParsingOptions(hasContext: true, hasOpenInfo: true)) else {
                XCTFail(link)
                continue
            }
            XCTAssertEqual(username, "examplebot", link)
            XCTAssertEqual(affiliateReferrer(in: parsed, startPrefixes: prefixes), "AbC", link)
        }
    }
}
