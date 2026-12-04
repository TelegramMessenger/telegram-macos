// Legacy behaviour (Affiliate_LinkPreview), each asserted below:
// 1. The link preview loads the original recipient and getPossibleStarRefBotTargets; the recipient pill is a menu only when another eligible recipient exists (loads, selects).
// 2. Picking a recipient calls connectStarRefBot(recipient, bot) once; ineligible or current picks and picks while connecting are ignored; success swaps the recipient and the link, failure shows an error and keeps both (selects).
// 3. The link text is shown in full up to 16,384 UTF-16 units; Copy Link copies the original URL, shows the titled "link copied" toast with the commission and bot, and closes (loads, selects).
// 4. The participants badge and the "N opened" footer follow the link's participants; a link in the footer opens through the in-app link handler (loads, selects).
// 5. Without a link there is nothing to copy; the close button closes (missing link).
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class AffiliateLinkPreviewFlowTests: XCTestCase {
    func testLoadsThePreviewAndCopiesTheUnmodifiedLink() throws {
        let original = "https://t.me/example?start=" + String(repeating: "a", count: 16_384)
        let flow = try Flow(url: original)
        XCTAssertEqual(flow.document.meta["presentation"], .string("modal"))
        XCTAssertEqual(flow.document.meta["analytics"], .string("affiliate.link"))
        XCTAssertNil(flow.element("copy"))

        flow.load(choices: [])
        XCTAssertNil(flow.element("recipient")?.style.onTap)
        XCTAssertNotNil(flow.element("participants"))
        XCTAssertEqual(flow.element("url")?.style.text, String(original.prefix(16_384)))
        try flow.activate("opened", \.onLink, [.string("https://telegram.org")])
        try flow.activate("copy")
        XCTAssertEqual(flow.calls, [
            "open:https://telegram.org",
            "copy:" + original,
            "toast:Link copied|Share to earn **25.0%** in **Example Bot**",
            "done",
        ])
        XCTAssertEqual(flow.runtime.value(of: "selected"), .null)
        XCTAssertEqual(flow.runtime.value(of: "link"), Flow.link(original, 24))
        flow.runtime.stopSources()
        XCTAssertFalse(flow.sourceActive)
    }

    func testSelectsOnlyAnEligibleRecipientAndCopiesTheNewLinkAfterSuccess() throws {
        let flow = try Flow()
        flow.load(choices: ["account", "channel"])
        try flow.activate("recipient")
        try flow.activate("recipient", \.onMenu)
        XCTAssertEqual(flow.calls, ["menu:account", "menu:account"])

        try flow.pick("unknown")
        try flow.pick("account")
        try flow.pick("channel")
        try flow.pick("channel")
        try flow.activate("copy")
        XCTAssertEqual(flow.calls, ["menu:account", "menu:account", "connect:channel"])
        XCTAssertEqual(flow.runtime.value(of: "connecting"), .bool(true))
        XCTAssertEqual(flow.element("url")?.style.text, Flow.original)

        flow.reply(.null, .null)
        XCTAssertEqual(flow.calls.last, "info:Try again")
        XCTAssertEqual(flow.runtime.value(of: "connecting"), .bool(false))
        XCTAssertEqual(flow.runtime.value(of: "selected"), .null)
        XCTAssertEqual(flow.element("url")?.style.text, Flow.original)

        try flow.pick("channel")
        let channel = Flow.peer("channel", "News")
        let newURL = "https://t.me/example?start=channel"
        let newLink = Flow.link(newURL, 0)
        flow.reply(channel, newLink)
        XCTAssertEqual(flow.runtime.value(of: "selected"), channel)
        XCTAssertEqual(flow.runtime.value(of: "link"), newLink)
        XCTAssertEqual(flow.runtime.value(of: "connecting"), .bool(false))
        XCTAssertEqual(flow.element("url")?.style.text, newURL)
        XCTAssertNil(flow.element("participants"))
        XCTAssertEqual(flow.element("opened")?.style.text, "Nobody opened Example Bot")
        try flow.activate("recipient")
        try flow.activate("copy")
        XCTAssertEqual(flow.calls, [
            "menu:account", "menu:account", "connect:channel", "info:Try again", "connect:channel",
            "menu:channel", "copy:" + newURL, "toast:Link copied|Share to earn **25.0%** in **Example Bot**", "done",
        ])
    }

    func testMissingLinkOffersDismissWithoutCopying() throws {
        let flow = try Flow(url: nil)
        flow.load(choices: ["channel"])
        XCTAssertNil(flow.element("copy"))
        XCTAssertNil(flow.element("recipient"))
        XCTAssertTrue(flow.runtime.handle("copy"))
        try flow.activate("dismiss")
        XCTAssertEqual(flow.calls, ["done"])
        XCTAssertEqual(flow.runtime.value(of: "link"), .null)
    }

    func testCustomTranslationPreservesComposedPlaceholderBoundaries() throws {
        let subtitle = "{commission} in {bot}\u{0301} and {bot}"
        let flow = try Flow(subtitle: subtitle)
        flow.load(choices: [])
        var texts: [String] = []
        flow.runtime.root.forEachDescendant { texts.append($0.style.text) }
        XCTAssertTrue(texts.contains("25.0% in {bot}\u{0301} and Example Bot"))
    }

    private final class Flow: LoomEnvironment {
        static let original = "https://t.me/example?start=account"
        private(set) var document: Document!
        private(set) var runtime: LoomRuntime!
        private(set) var calls: [String] = []
        private(set) var sourceActive = false
        private var sourceUpdate: ((Value) -> Void)?
        private var menuEvent: String?
        private var connectEvent: String?
        private let subtitle: String

        init(url: String? = Flow.original, subtitle: String = "{commission} in {bot} for %d months") throws {
            self.subtitle = subtitle
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let file = root.appendingPathComponent("AffiliateUI/Sources/AffiliateUI/Loom/affiliate.link.loom")
            let source = try String(contentsOf: file, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("affiliateLink.recipients") { [weak self] _, _, update in
                self?.sourceActive = true
                self?.sourceUpdate = update
                return { [weak self] in self?.sourceActive = false }
            }
            libraries.implementAction("affiliateLink.recipientMenu") { [weak self] args, _ in
                self?.calls.append("menu:" + args[1].text)
                self?.menuEvent = args[0].text
            }
            libraries.implementAction("affiliateLink.connect") { [weak self] args, _ in
                self?.calls.append("connect:" + args[1].text)
                self?.connectEvent = args[0].text
            }
            libraries.implementAction("affiliateLink.copyLink") { [weak self] args, _ in self?.calls.append("copy:" + args[0].text) }
            libraries.implementAction("ui.toast") { [weak self] args, _ in self?.calls.append("toast:" + args[1].text + "|" + args[0].text) }
            libraries.implementAction("ui.info") { [weak self] args, _ in self?.calls.append("info:" + args[0].text) }
            libraries.implementAction("ui.done") { [weak self] args, _ in
                XCTAssertEqual(args.first ?? .null, .null)
                self?.calls.append("done")
            }
            libraries.implementAction("navigate.link") { [weak self] args, _ in self?.calls.append("open:" + args[0].text) }
            libraries.implement("affiliateLink.displayLink") { .string(String($0[0].text.prefix(16_384))) }
            libraries.implement("affiliateLink.replacePlaceholder") { args in
                .string(args[0].text.replacingOccurrences(of: args[1].text, with: args[2].text))
            }
            document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            runtime = LoomRuntime(
                document: document,
                environment: self,
                initialState: ["link": url.map { Self.link($0, 24) } ?? .null, "bot": .string("Example Bot"), "months": .int(6), "commission": .int(250)],
                libraries: libraries,
                trust: .app
            )
            runtime.activateSources()
            _ = runtime.flush()
        }

        func localized(_ key: String) -> String {
            switch key {
            case "AffiliateProgram.ToastLinkCopied.Title": return "Link copied"
            case "AffiliateProgram.ToastLinkCopied.Text": return "Share to earn **%1$@** in **%2$@**"
            case "AffiliateProgram.UserCountFooter_ZeroValueHolder": return "Nobody opened %@"
            case "AffiliateProgram.UserCountFooter_other": return "%d users opened %@"
            case "AffiliateProgram.LinkSubtitleMonths_any": return subtitle
            case "UnknownError": return "Try again"
            default: return key
            }
        }

        func load(choices: [String]) {
            sourceUpdate?(.record(["initial": Self.peer("account", "My Account"), "choices": .list(choices.map(Value.string))]))
            _ = runtime.flush()
        }

        static func peer(_ id: String, _ title: String) -> Value {
            .record(["id": .string(id), "title": .string(title), "avatar": .string("peer:" + id)])
        }

        static func link(_ url: String, _ participants: Int) -> Value {
            .record(["url": .string(url), "participants": .int(participants)])
        }

        func element(_ id: String) -> Element? {
            var result: Element?
            runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
            return result
        }

        func activate(_ id: String, _ action: KeyPath<Style, Int32?> = \.onTap, _ arguments: [Value] = []) throws {
            let element = try XCTUnwrap(element(id))
            runtime.perform(action: try XCTUnwrap(element.style.snapshot[keyPath: action]), on: element, arguments: arguments)
            _ = runtime.flush()
        }

        func pick(_ id: String) throws {
            XCTAssertTrue(runtime.handle(try XCTUnwrap(menuEvent), [.string(id)]))
            _ = runtime.flush()
        }

        func reply(_ peer: Value, _ link: Value) {
            XCTAssertTrue(runtime.handle(connectEvent ?? "", [peer, link]))
            _ = runtime.flush()
        }
    }
}
