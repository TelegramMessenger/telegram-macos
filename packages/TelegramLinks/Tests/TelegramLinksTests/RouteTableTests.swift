import XCTest
import TelegramLinks

final class RouteTableTests: XCTestCase {
    private let enabled = InAppLinkParsingOptions(hasContext: true, hasOpenInfo: true, hasApplyProxy: true, confirm: true)
    private let disabled = InAppLinkParsingOptions(confirm: true)

    private func check(_ url: String, _ expected: ParsedInAppLink, options: InAppLinkParsingOptions? = nil, line: UInt = #line) {
        let result = parseInAppLink(url as NSString, options: options ?? enabled)
        XCTAssertEqual(String(describing: result), String(describing: expected), url, line: line)
    }

    func testSlugAliasesAndFallbacks() {
        let routes: [(String, String, Bool, (String, String) -> ParsedInAppLink)] = [
            ("addtheme", "addtheme", true, ParsedInAppLink.theme),
            ("invoice", "invoice", true, ParsedInAppLink.invoice),
            ("addlist", "addlist", true, ParsedInAppLink.folder),
            ("giftcode", "giftcode", false, ParsedInAppLink.gift),
            ("message", "m", false, ParsedInAppLink.businessLink),
            ("nft", "nft", false, ParsedInAppLink.nft),
            ("call", "call", false, ParsedInAppLink.joinCall),
            ("stargift_auction", "auction", false, ParsedInAppLink.auction),
            ("addstyle", "addstyle", false, ParsedInAppLink.addStyle)
        ]
        for (command, path, external, route) in routes {
            for suffix in ["", "Extra", "/path", "#part"] {
                let url = "tg://\(command)\(suffix)?slug=AbC"
                check(url, route(url, "AbC"))
                check(url, .nothing, options: disabled)
                check("tg://\(command)\(suffix)", .nothing)
            }
            for domain in ["t.me", "telegram.me", "telegram.dog"] {
                let base = "https://\(domain)/\(path)/"
                for (slug, query) in [("", ""), ("AbC", ""), ("a%2Fb", "?x=1"), ("AbC", "?from=a/b?c#d"), ("AbC", "#top")] {
                    let url = base + slug + query
                    check(url, route(url, slug))
                    check(url, .external(link: url, !external), options: disabled)
                }
                let extra = base + "abc/42"
                check(extra, external ? .external(link: extra, false) : .followResolvedName(link: extra, username: path, postId: 42, forceProfile: false, action: nil))
            }
        }
    }

    func testSchemeBoundaries() {
        for command in ["companion", "agent", "dictator", "user", "openmessage", "socks", "proxy", "webproxy", "confirmphone"] {
            for suffix in ["name", "_", "42"] {
                let path = command + suffix
                let url = "tg://\(path)?id=1"
                check(url, .unsupportedScheme(link: url, path: path))
                check(url, .external(link: url, true), options: disabled)
            }
        }
        for suffix in ["", "/", "?arg", "#part", "extra"] {
            let login = "tg://login\(suffix)" + (suffix == "?arg" ? "&" : "?") + "code=0012"
            check(login, .loginCode(link: login, code: "0012"), options: disabled)
            for command in ["stars", "ton", "grams"] {
                let url = "tg://\(command)\(suffix)"
                if command == "ton", ["/", "?arg", "#part"].contains(suffix) {
                    check(url, .tonsite(link: "tonsite://ton" + suffix))
                } else {
                    check(url, .starsInfo(link: url, isTon: command != "stars"))
                }
                check(url, .nothing, options: disabled)
            }
        }
        check("tg://stars_topup", .nothing)
        check("tg://stars_topup?balance=5&purpose=x", .starsTopup(link: "tg://stars_topup?balance=5&purpose=x", amount: 5, purpose: "x"))
        for command in ["proxy", "socks", "webproxy", "confirmphone", "passport", "sendgramsExtra", "newbot", "oauth", "resolve", "privatepost"] {
            check("tg://\(command)?bad=1", .nothing)
        }
    }
}
