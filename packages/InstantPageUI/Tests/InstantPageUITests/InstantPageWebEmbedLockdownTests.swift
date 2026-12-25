import Cocoa
import XCTest
import Foundation; import LoomUI; import PlatformServices; import FoundationUtils; import Colors
import ColorPalette
import InAppSettings
import LoomCore
import Postbox
import TelegramCore
import TelegramTheme
@testable import LockdownMode
import InstantPageDocument
import InstantPageRendering
@testable import InstantPageUI

extension Value {
    var asRecord: LoomRecord? { if case let .record(record) = self { record } else { nil } }
}

final class InstantPageWebEmbedLockdownTests: XCTestCase {
    private let suite = "InstantPageWebEmbedLockdownTests-\(UUID().uuidString)"

    override func setUp() {
        super.setUp()
        LockdownMode.defaults = UserDefaults(suiteName: suite)!
        LockdownMode.isEnabled = true
    }

    override func tearDown() {
        LockdownMode.defaults.removePersistentDomain(forName: suite)
        LockdownMode.defaults = .standard
        super.tearDown()
    }

    func testNavigationFollowsTheLockdownRulesOfTheMoment() {
        final class Configuration: PlatformWebViewConfiguration {
            var ephemeral: [Bool] = []
            func enableLockdown(ephemeral: Bool) { self.ephemeral.append(ephemeral) }
        }
        let request = InstantPageHostedEmbed(url: "https://example.com", html: nil, enableScrolling: false).request { _ in }
        func answers(isLink: Bool) -> [Bool] {
            var answers: [Bool] = []
            request.decide(PlatformWebNavigation(url: URL(string: "https://example.com/next"), isLink: isLink, window: nil)) { answers.append($0) }
            return answers
        }
        for (embeds, links, page, link) in [(LockdownMode.Rule.allow, LockdownMode.Rule.allow, true, true), (.allow, .ask, true, true), (.allow, .never, true, false),
                                            (.never, .allow, false, false), (.never, .never, false, false)] {
            LockdownMode.setRule(embeds, for: .webEmbeds)
            LockdownMode.setRule(links, for: .links)
            XCTAssertEqual(answers(isLink: false), [page])
            XCTAssertEqual(answers(isLink: true), [link])
        }
        let configuration = Configuration()
        request.restrict(configuration)
        XCTAssertEqual(configuration.ephemeral, [true])
        LockdownMode.isEnabled = false
        request.restrict(configuration)
        XCTAssertEqual(configuration.ephemeral, [true])
        XCTAssertEqual(answers(isLink: true), [true])
    }

    func testOnlyAWholeHeightResizesTheEmbed() {
        var heights: [Value] = []
        let request = InstantPageHostedEmbed(url: nil, html: "", enableScrolling: false).request { heights.append($0) }
        for (event, data) in [("resize_frame", "{\"height\": 120}"), ("resize_frame", "{\"height\": \"120\"}"), ("resize_frame", "{\"height\": 1.5}"),
                              ("resize_frame", "[120]"), ("resize_frame", "{"), ("other", "{\"height\": 90}")] { request.receive(event, data) }
        XCTAssertEqual(heights, [120.0])
    }

    private func build() -> InstantPageSource {
        let page = InstantPage(blocks: [
            .webEmbed(url: "https://example.com", html: nil, dimensions: nil, caption: InstantPageCaption(text: .empty, credit: .empty), stretchToWidth: false, allowScrolling: true, coverId: nil)
        ], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        return InstantPageSource(page: page, webPage: TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Pending(0, nil)))
    }

    func testWebEmbedKeepsItsElementOnlyWhileTheKeyMatches() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "instantPage.article", withExtension: "loomb", subdirectory: "Loom"))
        let document = try Document(data: Data(contentsOf: url), limits: .bundled)
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(), lazy: false, trust: .app)
        func media(_ key: String, height: Int) throws -> Element {
            runtime.set("doc", .record(["blocks": .list([.record([
                "id": "b0", "kind": "media", "block": "media", "upper": "", "index": 0, "count": 1, "path": .list([]), "caption": .list([]), "credit": .list([]),
                "size": .list([240, .int(height)]), "tile": .record(["key": .string(key), "kind": "web"]),
            ])])]))
            _ = runtime.flush()
            var result: Element?
            runtime.root.forEachDescendant { element in
                if element.kind == .media, element.style.image == "instant-page-item:\(key)" {
                    result = element
                }
            }
            return try XCTUnwrap(result)
        }

        let first = try media("first", height: 90)
        XCTAssertTrue(try media("first", height: 121) === first)
        XCTAssertFalse(try media("second", height: 121) === first)
    }

    func testNeverExplainsTheBlockInTheDocumentWithoutCreatingAWebEmbed() throws {
        _ = NSApplication.shared
        let image = NSImage(size: NSMakeSize(16, 16), flipped: false, drawingHandler: { _ in true })
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in LoomImage(image) }, icons: { generateIcons(from: $0, bubbled: $1) }, setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
        let presentation = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init(), liquidGlass: false)
        telegramUpdateTheme(presentation, window: nil, animated: false)
        LockdownMode.setRule(.never, for: .webEmbeds)
        let blocked = build()
        XCTAssertTrue(blocked.embeds.isEmpty)
        XCTAssertEqual(blocked.blocks.first?.asRecord?["blocked"]?.isTruthy, true)

        LockdownMode.setRule(.allow, for: .webEmbeds)
        let allowed = build()
        XCTAssertEqual(allowed.embeds.count, 1)
        XCTAssertNil(allowed.blocks.first?.asRecord?["blocked"])

        let url = try XCTUnwrap(Bundle.module.url(forResource: "instantPage.article", withExtension: "loomb", subdirectory: "Loom"))
        let document = try Document(data: Data(contentsOf: url), limits: .bundled)
        let message = "Web embeds are blocked by your Lockdown Mode settings."
        let environment = DefaultEnvironment(strings: ["Lockdown.Blocked.WebEmbeds": message])
        let pageTheme = instantPageThemeForType(.light, settings: InstantViewAppearance.defaultSettings)
        for (page, expected) in [(blocked, [message]), (allowed, [])] {
            let runtime = LoomRuntime(document: document, environment: environment, initialState: ["doc": .record(LoomRecord(page.document(theme: pageTheme, ring: .black)))], lazy: false, trust: .app)
            _ = runtime.flush()
            var texts: [String] = []
            runtime.root.forEachDescendant { element in
                if element.kind == .text {
                    texts.append(element.style.text)
                    XCTAssertEqual(element.style.accessibilityLabel, message)
                }
            }
            XCTAssertEqual(texts, expected)
        }
    }
}
