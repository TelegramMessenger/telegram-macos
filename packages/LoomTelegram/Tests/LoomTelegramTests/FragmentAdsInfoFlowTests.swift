import CoreGraphics
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy behaviour (S-131):
// - one 370 pt modal for sponsored messages (FragmentAdsInfoController, analytics chat.sponsored_info) and search ads (SearchAdAboutController, analytics search.ad_info), empty title so no header and no close button
// - Fragment Ads logo badge, title and intro text, options: privacy, revenue split (sponsored only, Option2.Info with "%"), removal (Option3.Info, or Search.Ad.About.Remove for search ads)
// - the info block renders Fragment.AdsInfo.Block.Text as markdown; its link opens as an external link
// - sponsored messages show a More button (VoiceOver.Common.More) that shows adMenuItems(message, chatInteraction) as a context menu; search ads have none
// - the single OK button (Fragment.AdsInfo.OK) closes the modal; button area uses the background colour

final class FragmentAdsInfoFlowTests: XCTestCase {
    private let adPlatform = "https://ads.telegram.org"
    private let blockText = "Build an ad. [Learn More >](https://ads.telegram.org)"

    private final class Calls {
        var actions: [String] = []
        var markdown: [String] = []
    }

    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: min(120, maxWidth), height: 15)
        }

        func imageSize(_ element: Element) -> CGSize {
            CGSize(width: 24, height: 24)
        }
    }

    private func screen(_ calls: Calls, searchAd: Bool, hasAdMenu: Bool, implementLibrary: Bool = true) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("MonetizationUI/Sources/MonetizationUI/Loom/monetization.fragment_ads_info.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        if implementLibrary {
            libraries.implement("monetization.adInfoRuns") { args in
                calls.markdown.append(args[0].text)
                return .list([.record(["text": .string("Build an ad. ")]), .record(["text": .string("Learn More >"), "link": .string(self.adPlatform)])])
            }
            libraries.implementAction("monetization.showAdMenu") { _, _ in calls.actions.append("menu") }
        }
        libraries.implementAction("navigate.link") { args, _ in calls.actions.append("link \(args[0].text)") }
        libraries.implementAction("ui.done") { args, _ in
            XCTAssertTrue(args.isEmpty)
            calls.actions.append("done")
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("Fragment.AdsInfo.OK"))
        XCTAssertNil(document.meta["closeButton"])
        XCTAssertNil(document.meta["returnKey"])
        XCTAssertEqual(document.meta["width"], .int(370))
        XCTAssertEqual(document.meta["background"], .string("card"))
        XCTAssertEqual(document.meta["modalBackground"], .string("card"))
        XCTAssertEqual(document.meta["analytics"], .string("chat.sponsored_info"))
        let translations = [
            "Fragment.AdsInfo.Block.Text": blockText,
            "Fragment.AdsInfo.Option2.Info": "50%@ of revenue goes to the channel owner.",
            "Fragment.AdsInfo.Option3.Info": "Premium members and eligible channels can remove ads.",
            "Search.Ad.About.Remove": "Premium members can remove search ads.",
        ]
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: translations), initialState: ["searchAd": .bool(searchAd), "hasAdMenu": .bool(hasAdMenu)], libraries: libraries, trust: .app)
        _ = runtime.flush()
        return runtime
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { element in
            if element.style.id == id { found = element }
        }
        return found
    }

    private func descendants(_ kind: NodeKind, in element: Element) -> [Element] {
        var result: [Element] = []
        element.forEachDescendant {
            if $0.kind == kind { result.append($0) }
        }
        return result
    }

    private func frameInScreen(_ element: Element) -> CGRect {
        guard let parent = element.layoutParent else { return element.frame }
        let origin = frameInScreen(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func followLearnMore(in runtime: LoomRuntime) throws {
        let text = try XCTUnwrap(element("learn-more", in: runtime))
        runtime.perform(action: try XCTUnwrap(text.style.onLink), on: text, arguments: [.string(adPlatform)])
    }

    func testChannelAdShowsRevenueAndOpensItsMenuAndLink() throws {
        let calls = Calls()
        let runtime = try screen(calls, searchAd: false, hasAdMenu: true)
        let button = try XCTUnwrap(element("more", in: runtime))
        XCTAssertEqual(button.style.accessibilityLabel, "VoiceOver.Common.More")
        let options = try XCTUnwrap(element("options", in: runtime))
        XCTAssertEqual(descendants(.image, in: options).map { $0.style.image }, ["icon.fragmentAdsLock", "icon.fragmentAdsRevenue", "icon.fragmentAdsRemoval"])
        XCTAssertEqual(descendants(.text, in: options).map { $0.style.text }, [
            "Fragment.AdsInfo.Option1.Title", "Fragment.AdsInfo.Option1.Info",
            "Fragment.AdsInfo.Option2.Title", "50% of revenue goes to the channel owner.",
            "Fragment.AdsInfo.Option3.Title", "Premium members and eligible channels can remove ads.",
        ])
        let firstOption = try XCTUnwrap(options.layoutChildren.first)
        XCTAssertEqual(firstOption.style.accessibilityLabel, "Fragment.AdsInfo.Option1.Title")
        XCTAssertEqual(firstOption.style.accessibilityValue, .string("Fragment.AdsInfo.Option1.Info"))
        XCTAssertEqual(calls.markdown, [blockText])
        XCTAssertEqual(element("learn-more", in: runtime)?.style.spans.asList, [
            .string("Build an ad. "),
            .record(["text": .string("Learn More >"), "link": .string(adPlatform), "size": .int(14), "weight": .string("medium")]),
        ])
        XCTAssertTrue(calls.actions.isEmpty)
        runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        try followLearnMore(in: runtime)
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["menu", "link \(adPlatform)", "done"])
        XCTAssertEqual(runtime.value(of: "searchAd"), .bool(false))
        XCTAssertEqual(runtime.value(of: "hasAdMenu"), .bool(true))
    }

    func testSearchAdHidesChannelActionsAndUsesSearchRemovalCopy() throws {
        let calls = Calls()
        let runtime = try screen(calls, searchAd: true, hasAdMenu: true)
        XCTAssertNil(element("more", in: runtime))
        let options = try XCTUnwrap(element("options", in: runtime))
        XCTAssertEqual(descendants(.image, in: options).map { $0.style.image }, ["icon.fragmentAdsLock", "icon.fragmentAdsRemoval"])
        XCTAssertEqual(descendants(.text, in: options).map { $0.style.text }, [
            "Fragment.AdsInfo.Option1.Title", "Fragment.AdsInfo.Option1.Info",
            "Fragment.AdsInfo.Option3.Title", "Premium members can remove search ads.",
        ])
        try followLearnMore(in: runtime)
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["link \(adPlatform)", "done"])
        XCTAssertEqual(runtime.value(of: "searchAd"), .bool(true))
    }

    func testChannelAdWithoutMenuContextDoesNotShowAnInertButton() throws {
        let calls = Calls()
        let runtime = try screen(calls, searchAd: false, hasAdMenu: false)
        XCTAssertNil(element("more", in: runtime))
        let options = try XCTUnwrap(element("options", in: runtime))
        XCTAssertEqual(descendants(.image, in: options).count, 3)
        XCTAssertEqual(runtime.value(of: "hasAdMenu"), .bool(false))
        XCTAssertTrue(calls.actions.isEmpty)
    }

    func testScreenFlushesWithoutPerScreenLibraryForLeakSweep() throws {
        let calls = Calls()
        let runtime = try screen(calls, searchAd: false, hasAdMenu: false, implementLibrary: false)
        XCTAssertNotNil(element("learn-more", in: runtime))
        XCTAssertEqual(element("learn-more", in: runtime)?.style.spans, .null)
    }

    func testBadgeOptionsAndInfoBlockMatchLegacyMetrics() throws {
        let runtime = try screen(Calls(), searchAd: false, hasAdMenu: true)
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 370, height: 620))
        let badge = try XCTUnwrap(element("badge", in: runtime))
        let logo = try XCTUnwrap(badge.children.first)
        XCTAssertTrue(badge.style.clip)
        XCTAssertEqual(frameInScreen(badge), CGRect(x: 145, y: 20, width: 80, height: 80))
        XCTAssertEqual(logo.frame, CGRect(x: 0, y: 0, width: 90, height: 90))
        XCTAssertEqual(logo.style.offsetX, -5)
        XCTAssertEqual(logo.style.offsetY, -5)
        let more = try XCTUnwrap(element("more", in: runtime))
        XCTAssertEqual(frameInScreen(more), CGRect(x: 320, y: 20, width: 30, height: 30))
        let intro = try XCTUnwrap(element("intro", in: runtime))
        XCTAssertEqual(frameInScreen(intro).minY, 125)
        let options = try XCTUnwrap(element("options", in: runtime))
        let icons = descendants(.image, in: options).map(frameInScreen)
        let texts = descendants(.text, in: options).map(frameInScreen)
        XCTAssertEqual(icons.map { $0.minX }, [20, 20, 20])
        XCTAssertEqual(icons.first?.minY, frameInScreen(intro).maxY + 20)
        XCTAssertEqual(Set(texts.map { $0.minX }), [60])
        for i in 0..<3 {
            XCTAssertEqual(texts[i * 2].minY, icons[i].minY)
            XCTAssertEqual(texts[i * 2 + 1].minY, texts[i * 2].maxY + 5)
        }
        XCTAssertEqual(icons[1].minY, texts[1].maxY + 20)
        let infoBlock = try XCTUnwrap(element("info-block", in: runtime))
        XCTAssertEqual(frameInScreen(infoBlock).minX, 20)
        XCTAssertEqual(frameInScreen(infoBlock).width, 330)
        XCTAssertEqual(frameInScreen(infoBlock).minY, texts[5].maxY + 20)
    }
}
