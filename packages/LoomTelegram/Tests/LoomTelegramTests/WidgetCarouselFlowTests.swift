// Legacy behaviour (WidgetController, EmptyChatViewController's tips carousel), each asserted below:
// 1. Cards in order: the leading cards (hidden space), Appearance, App Icon only in BETA/STABLE, Stickers, Recent Peers (testArrowsPreserveLeadingOrderAndIncludeAppIconAfterAppearanceInBetaOrStable, testBothButtonsRemainAvailableAndWrapThroughTheDefaultOrder).
// 2. Previous and Next are always shown and wrap around at both ends (testBothButtonsRemainAvailableAndWrapThroughTheDefaultOrder).
// 3. Left and Right arrows (backKeyAction/nextKeyAction) page the same way and are always taken; other keys go on (testArrowsPreserveLeadingOrderAndIncludeAppIconAfterAppearanceInBetaOrStable, testUnrelatedKeysPassThroughAndIdleOrPointerMovementDoesNotAdvance).
// 4. The screen is ready when the starting card is ready; paging doesn't wait again; the subscription ends with the screen (testStartsOnAppearanceAndWaitsOnlyForTheInitialCard, testSeededParityCardKeepsItsInitialReadinessSubscriptionWhenPaging).
// 5. The auto-advance timer was commented out in legacy, so idling or moving the pointer never pages (testUnrelatedKeysPassThroughAndIdleOrPointerMovementDoesNotAdvance).
// 6. The buttons sit 10 pt under the 320 pt card, flush with its edges (testNavigationSitsTenPointsBelowThe320PointCardAndLinesUpWithItsEdges).
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class WidgetCarouselFlowTests: XCTestCase {
    func testStartsOnAppearanceAndWaitsOnlyForTheInitialCard() throws {
        let (runtime, calls) = try open()
        try assertCard("appearance", at: 0, in: runtime)
        XCTAssertEqual(calls.readyCards, ["widgetCarousel:appearance"])
        XCTAssertEqual(runtime.value(of: "firstReady"), .bool(false))

        try tap("next", in: runtime)
        try assertCard("stickers", at: 1, in: runtime)
        calls.ready?(.bool(true))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "firstReady"), .bool(true))

        try tap("previous", in: runtime)
        try assertCard("appearance", at: 0, in: runtime)
        XCTAssertEqual(calls.readyCards, ["widgetCarousel:appearance"])
        XCTAssertEqual(runtime.value(of: "firstReady"), .bool(true))
        runtime.stopSources()
        XCTAssertEqual(calls.cancelled, 1)
    }

    func testBothButtonsRemainAvailableAndWrapThroughTheDefaultOrder() throws {
        let (runtime, calls) = try open()
        for (index, card) in [(2, "recentPeers"), (1, "stickers"), (0, "appearance")] {
            try tap("previous", in: runtime)
            try assertCard(card, at: index, in: runtime)
        }
        for (index, card) in [(1, "stickers"), (2, "recentPeers"), (0, "appearance")] {
            try tap("next", in: runtime)
            try assertCard(card, at: index, in: runtime)
        }
        XCTAssertEqual(calls.readyCards, ["widgetCarousel:appearance"])
        XCTAssertEqual(calls.passedKeys, 0)
    }

    func testArrowsPreserveLeadingOrderAndIncludeAppIconAfterAppearanceInBetaOrStable() throws {
        let (runtime, calls) = try open(state: [
            "leadingCards": .list(["widgetCarousel:leading:0", "widgetCarousel:leading:1"]),
            "includesAppIcon": .bool(true),
        ])
        try assertCard("leading:0", at: 0, in: runtime)
        let forward = [(1, "leading:1"), (2, "appearance"), (3, "appIcon"), (4, "stickers"), (5, "recentPeers"), (0, "leading:0")]
        for (index, card) in forward {
            XCTAssertTrue(runtime.handle("key", ["right"]))
            _ = runtime.flush()
            try assertCard(card, at: index, in: runtime)
        }
        XCTAssertTrue(runtime.handle("key", ["left"]))
        _ = runtime.flush()
        try assertCard("recentPeers", at: 5, in: runtime)
        XCTAssertEqual(calls.readyCards, ["widgetCarousel:leading:0"])
        XCTAssertEqual(calls.passedKeys, 0)
    }

    func testUnrelatedKeysPassThroughAndIdleOrPointerMovementDoesNotAdvance() throws {
        let (runtime, calls) = try open()
        for key: Value in ["search", "escape", "return", "up", "down"] {
            XCTAssertTrue(runtime.handle("key", [key]))
        }
        XCTAssertFalse(runtime.handle("tick", [.double(10)]))
        XCTAssertFalse(runtime.handle("hover", [.bool(true)]))
        XCTAssertFalse(runtime.handle("hover", [.bool(false)]))
        _ = runtime.flush()
        try assertCard("appearance", at: 0, in: runtime)
        XCTAssertEqual(calls.passedKeys, 5)
        XCTAssertEqual(calls.readyCards, ["widgetCarousel:appearance"])
    }

    func testSeededParityCardKeepsItsInitialReadinessSubscriptionWhenPaging() throws {
        let (runtime, calls) = try open(state: ["selected": .int(2), "initialSelection": .int(2)])
        try assertCard("recentPeers", at: 2, in: runtime)
        try tap("next", in: runtime)
        try assertCard("appearance", at: 0, in: runtime)
        XCTAssertEqual(calls.readyCards, ["widgetCarousel:recentPeers"])
    }

    func testNavigationSitsTenPointsBelowThe320PointCardAndLinesUpWithItsEdges() throws {
        let (runtime, _) = try open()
        let size = CGSize(width: 501, height: 370)
        let layout = LayoutEngine(measurer: CarouselMeasurer())
        for scale: CGFloat in [1, 2] {
            layout.scale = scale
            layout.layout(runtime.root, in: size)
            let card = try frameInRoot(element("card", in: runtime))
            let previous = try frameInRoot(element("previous", in: runtime))
            let next = try frameInRoot(element("next", in: runtime))
            XCTAssertEqual(card, CGRect(x: 91, y: 0, width: 320, height: 320))
            XCTAssertEqual(previous, CGRect(x: 91, y: 330, width: 98, height: 32))
            XCTAssertEqual(next, CGRect(x: 313, y: 330, width: 98, height: 32))
            var icons: [String: CGRect] = [:]
            runtime.root.forEachDescendant {
                if $0.kind == .image { icons[$0.style.image] = frameInRoot($0) }
            }
            XCTAssertEqual(icons["icon.widgetCarouselPrevious"], CGRect(x: 105, y: 341, width: 6, height: 10))
            XCTAssertEqual(icons["icon.widgetCarouselNext"], CGRect(x: 391, y: 341, width: 6, height: 10))
        }
    }

    private final class Calls {
        var readyCards: [String] = []
        var ready: ((Value) -> Void)?
        var cancelled = 0
        var passedKeys = 0
    }

    private func open(state: [String: Value] = [:]) throws -> (LoomRuntime, Calls) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("WidgetUI/Sources/WidgetUI/Loom/widget.carousel.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let calls = Calls()
        libraries.implementSource("widgetCarousel.firstReady") { args, _, update in
            calls.readyCards.append(args[0].text)
            calls.ready = update
            return {
                calls.cancelled += 1
                calls.ready = nil
            }
        }
        libraries.implementAction("ui.pass") { _, _ in calls.passedKeys += 1 }
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let document = try Document(data: compiled.encoded())
        let runtime = LoomRuntime(document: document, initialState: state, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, calls)
    }

    private func element(_ id: String, in runtime: LoomRuntime) throws -> Element {
        var matches: [Element] = []
        runtime.root.forEachDescendant { if $0.style.id == id { matches.append($0) } }
        XCTAssertEqual(matches.count, 1, id)
        return try XCTUnwrap(matches.first, id)
    }

    private func frameInRoot(_ element: Element) -> CGRect {
        var frame = element.frame
        var parent = element.layoutParent
        while let ancestor = parent {
            frame = frame.offsetBy(dx: ancestor.frame.minX, dy: ancestor.frame.minY)
            parent = ancestor.layoutParent
        }
        return frame
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let button = try element(id, in: runtime)
        XCTAssertFalse(button.style.disabled)
        runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        _ = runtime.flush()
    }

    private func assertCard(_ card: String, at index: Int, in runtime: LoomRuntime) throws {
        XCTAssertEqual(runtime.value(of: "selected")?.asInt, index)
        XCTAssertEqual(try element("card", in: runtime).style.image, "widgetCarousel:\(card)")
        XCTAssertFalse(try element("previous", in: runtime).style.disabled)
        XCTAssertFalse(try element("next", in: runtime).style.disabled)
    }

    private final class CarouselMeasurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: 60, height: 16) }
        func imageSize(_ element: Element) -> CGSize { CGSize(width: 6, height: 10) }
    }
}
