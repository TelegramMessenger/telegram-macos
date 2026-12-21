import Cocoa
import XCTest
import LoomAppKit; import FoundationUtils; import Colors
import ColorPalette
import InAppSettings
import LoomCore
import Postbox
import TelegramCore
import TelegramTheme
@testable import LockdownMode
import InstantPageRendering
@testable import InstantPageUI

final class InstantPageWebEmbedLockdownTests: XCTestCase {
    private func build() -> InstantPageBuiltDocument {
        let page = InstantPage(blocks: [
            .webEmbed(url: "https://example.com", html: nil, dimensions: nil, caption: InstantPageCaption(text: .empty, credit: .empty), stretchToWidth: false, allowScrolling: true, coverId: nil)
        ], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let content = TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: page)
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(content))
        let pageTheme = instantPageThemeForType(.light, settings: InstantViewAppearance.defaultSettings)
        return InstantPageDocumentBuilder(
            webPage: webpage,
            pageTheme: pageTheme,
            appTheme: theme,
            boundingWidth: 320,
            storedDetails: [:],
            initialAnchor: "",
            savedScrollBlockId: "",
            savedScrollOffset: 0,
            highlightVersion: 0
        ).build()
    }

    private func mediaBlock(in document: InstantPageBuiltDocument) -> LoomRecord? {
        guard case let .record(fields) = document.record, case let .list(blocks)? = fields["blocks"] else { return nil }
        for block in blocks {
            if case let .record(dict) = block, dict["kind"]?.asString == "media" {
                return dict
            }
        }
        return nil
    }

    func testWebEmbedKeepsItsElementOnlyWhileTheKeyMatches() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "instantPage.article", withExtension: "loomb", subdirectory: "Loom"))
        let document = try Document(data: Data(contentsOf: url), limits: .bundled)
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(), lazy: false, trust: .app)
        func media(_ key: String, height: Int) throws -> Element {
            let tile = Value.record(["key": .string(key), "native": .bool(true), "w": .int(240), "h": .int(height)])
            let block = Value.record(["id": .string("b0"), "kind": .string("media"), "tile": tile, "detailsPath": .list([]), "embedDepth": .int(0)])
            runtime.set("doc", .record(["blocks": .list([block])]))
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
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in image }, icons: { generateIcons(from: $0, bubbled: $1) }, setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
        let presentation = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init(), liquidGlass: false)
        telegramUpdateTheme(presentation, window: nil, animated: false)
        let suite = "InstantPageWebEmbedLockdownTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        LockdownMode.defaults = defaults
        defer {
            defaults.removePersistentDomain(forName: suite)
            LockdownMode.defaults = .standard
        }
        LockdownMode.isEnabled = true

        LockdownMode.setRule(.never, for: .webEmbeds)
        let blocked = build()
        XCTAssertTrue(blocked.hostedEmbeds.isEmpty)
        XCTAssertEqual(mediaBlock(in: blocked)?["blocked"]?.isTruthy, true)

        LockdownMode.setRule(.allow, for: .webEmbeds)
        let allowed = build()
        XCTAssertEqual(allowed.hostedEmbeds.count, 1)
        XCTAssertEqual(mediaBlock(in: allowed)?["blocked"]?.isTruthy, false)

        let url = try XCTUnwrap(Bundle.module.url(forResource: "instantPage.article", withExtension: "loomb", subdirectory: "Loom"))
        let document = try Document(data: Data(contentsOf: url), limits: .bundled)
        let message = "Web embeds are blocked by your Lockdown Mode settings."
        let environment = DefaultEnvironment(strings: ["Lockdown.Blocked.WebEmbeds": message])
        for (page, expected) in [(blocked, [message]), (allowed, [])] {
            let runtime = LoomRuntime(document: document, environment: environment, initialState: ["doc": page.record], lazy: false, trust: .app)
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
