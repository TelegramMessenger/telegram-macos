import CoreGraphics
import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class MonetizationPromoFlowTests: XCTestCase {
    private enum Call: Equatable {
        case openLink([Value])
        case done([Value])
    }

    private final class Calls {
        var values: [Call] = []
    }

    private final class PromoMeasurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: min(101, maxWidth), height: 16)
        }

        func imageSize(_ element: Element) -> CGSize {
            CGSize(width: 24, height: 24)
        }
    }

    private func screenInputs(calls: Calls) throws -> (Document, DefaultEnvironment, LoomLibraries) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let sourceURL = root.appendingPathComponent("packages/MonetizationUI/Sources/MonetizationUI/Loom/monetization.promo.loom")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let stringsData = try Data(contentsOf: root.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings"))
        let strings = try XCTUnwrap(PropertyListSerialization.propertyList(from: stringsData, format: nil) as? [String: String])
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("navigate.link") { args, _ in calls.values.append(.openLink(args)) }
        libraries.implementAction("ui.done") { args, _ in calls.values.append(.done(args)) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        return (document, DefaultEnvironment(strings: strings), libraries)
    }

    private func screen(isBot: Bool, calls: Calls) throws -> LoomRuntime {
        let (document, environment, libraries) = try screenInputs(calls: calls)
        XCTAssertEqual(document.title, "")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["width"], .int(340))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["modalBackground"], .string("card"))
        XCTAssertEqual(document.meta["analytics"], .string("peer_info.monetization.about"))
        XCTAssertEqual(document.meta["button"], .string("Monetization.Intro.Understood"))
        XCTAssertNil(document.meta["returnKey"])
        let runtime = LoomRuntime(document: document, environment: environment, initialState: ["isBot": .bool(isBot)], libraries: libraries, trust: .app)
        _ = runtime.flush()
        return runtime
    }

    func testFirstElementTreeTiming() throws {
        let (document, environment, libraries) = try screenInputs(calls: Calls())
        let elapsed = (0..<31).map { index in
            let start = DispatchTime.now().uptimeNanoseconds
            let runtime = LoomRuntime(document: document, environment: environment, initialState: ["isBot": .bool(index.isMultiple(of: 2))], libraries: libraries, trust: .app)
            _ = runtime.flush()
            var textCount = 0
            runtime.root.forEachDescendant { element in
                if element.kind == .text { textCount += 1 }
            }
            let milliseconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            XCTAssertEqual(textCount, 9)
            return milliseconds
        }
        let warm = elapsed.dropFirst().sorted()
        print(String(format: "Promo first element tree: first %.3f ms, median %.3f ms over %d subsequent runs", elapsed[0], warm[warm.count / 2], warm.count))
    }

    private func element(_ id: String, in runtime: LoomRuntime) throws -> Element {
        var match: Element?
        runtime.root.forEachDescendant { element in
            if element.style.id == id { match = element }
        }
        return try XCTUnwrap(match, "Missing element \(id)")
    }

    private func texts(in element: Element) -> [String] {
        var values: [String] = []
        element.forEachDescendant { child in
            if child.kind == .text { values.append(child.style.text) }
        }
        return values
    }

    private func frameInScreen(_ element: Element) -> CGRect {
        let origin = element.layoutParent.map { frameInScreen($0).origin } ?? .zero
        return element.frame.offsetBy(dx: origin.x + element.style.offsetX, dy: origin.y + element.style.offsetY)
    }

    func testIconsAndOptionTextKeepTheLegacyPositionsAtBothScales() throws {
        for scale: CGFloat in [1, 2] {
            let runtime = try screen(isBot: false, calls: Calls())
            let layout = LayoutEngine(measurer: PromoMeasurer())
            layout.scale = scale
            layout.layout(runtime.root, in: CGSize(width: 339, height: 600))

            let hero = try element("promo-icon", in: runtime)
            XCTAssertEqual(frameInScreen(hero), CGRect(x: 130, y: 10, width: 80, height: 80))
            let heroImage = try XCTUnwrap(hero.children.first)
            let title = try element("promo-title", in: runtime)
            XCTAssertEqual(frameInScreen(title).minY + 25, frameInScreen(heroImage).maxY + 20)

            var previousBottom = frameInScreen(title).maxY
            for (id, imageName) in [("ads", "icon.fragmentAds"), ("split", "icon.fragmentSplitRevenue"), ("withdrawals", "icon.fragmentTonPayment")] {
                let row = try element(id, in: runtime)
                let rowFrame = frameInScreen(row)
                var image: Element?
                var texts: [Element] = []
                row.forEachDescendant {
                    if $0.style.image == imageName { image = $0 }
                    if $0.kind == .text { texts.append($0) }
                    XCTAssertNil($0.style.onTap)
                }
                XCTAssertNil(row.style.onTap)
                XCTAssertEqual(rowFrame.minY, previousBottom + 20)
                XCTAssertEqual(frameInScreen(try XCTUnwrap(image)), CGRect(x: 20, y: rowFrame.minY, width: 24, height: 24))
                XCTAssertEqual(texts.map { frameInScreen($0).origin }, [
                    CGPoint(x: 60, y: rowFrame.minY),
                    CGPoint(x: 60, y: rowFrame.minY + 21)
                ])
                previousBottom = rowFrame.maxY
            }
        }
    }

    func testChannelCopyUsesLocalizedPercentageAndTonLogo() throws {
        let calls = Calls()
        let runtime = try screen(isBot: false, calls: calls)

        XCTAssertEqual(try element("promo-title", in: runtime).style.text, "Earn From Your Channel")
        let ads = try element("ads", in: runtime)
        XCTAssertEqual(texts(in: ads), ["Telegram Ads", "Telegram can display ads in your channel."])
        XCTAssertNil(ads.style.onTap)
        XCTAssertEqual(texts(in: try element("split", in: runtime)), ["50:50 Revenue Split", "You receive 50% of the ad revenue as rewards in TON."])
        XCTAssertEqual(texts(in: try element("withdrawals", in: runtime)), ["Flexible Withdrawals", "You can collect your TON any time."])
        let tonTitle = try element("ton-title", in: runtime)
        let heading = LoomSpans.parse(tonTitle.style.spans)
        XCTAssertEqual(heading.string, "What's 🤡 TON?")
        XCTAssertEqual(heading.images.map { $0.name }, [])
        XCTAssertEqual(heading.emojis.map { $0.id }, ["lottie:ton_logo"])
        XCTAssertEqual(tonTitle.style.accessibilityLabel, "What's  TON?")
        XCTAssertEqual(runtime.value(of: "isBot"), .bool(false))
        XCTAssertEqual(calls.values, [])
    }

    func testBotArticleOpensWithoutClosingThenUnderstoodDismissesWithoutAResult() throws {
        let calls = Calls()
        let runtime = try screen(isBot: true, calls: calls)
        XCTAssertEqual(try element("promo-title", in: runtime).style.text, "Earn From Your Bot")
        XCTAssertEqual(texts(in: try element("ads", in: runtime)), ["Telegram Ads", "Telegram can display ads in your bot."])

        let paragraph = try element("ton-text", in: runtime)
        let markdown = LoomRichMarkdown.parse(paragraph.style.text)
        let url = try XCTUnwrap(markdown.links.first?.target)
        XCTAssertEqual(url, "https://telegram.org/blog/monetization-for-channels")
        XCTAssertEqual(markdown.links.count, 1)
        let linkSpan = try XCTUnwrap(LoomSpans.parse(paragraph.style.spans).runs.first { $0.size == 14 })
        XCTAssertEqual(linkSpan.weight, "medium")
        runtime.perform(action: try XCTUnwrap(paragraph.style.onLink), on: paragraph, arguments: [.string(url)])
        XCTAssertEqual(calls.values, [.openLink([.string(url)])])

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.values, [.openLink([.string(url)]), .done([])])
        XCTAssertEqual(runtime.value(of: "isBot"), .bool(true))
    }

    func testHeaderCloseUsesTheModalDefault() throws {
        let calls = Calls()
        let runtime = try screen(isBot: false, calls: calls)
        XCTAssertFalse(runtime.handle("close"))
        XCTAssertEqual(calls.values, [])
        XCTAssertEqual(runtime.value(of: "isBot"), .bool(false))
    }
}
