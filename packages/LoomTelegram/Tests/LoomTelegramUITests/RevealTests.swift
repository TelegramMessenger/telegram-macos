import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
@testable import LoomTelegram

final class RevealTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String, height: CGFloat = 300, native: Bool = false) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 400, height: height))
        view.hostedViewsFollowScroll = native
        mount(view)
        return view
    }

    private func mount(_ view: LoomView) {
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -12000, y: -12000), size: view.bounds.size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        windows.append(window)
        view.updateNow()
    }

    private func cards(_ count: Int = 40) -> String {
        var rows = ""
        for i in 0..<count {
            if i > 0 { rows += "RowSeparator()\n" }
            switch i % 3 {
            case 0: rows += "Row(id: \"r\(i)\") { RowTitle(text: \"Row \(i)\"); Spacer() }\n"
            case 1: rows += "SwitchRow(title: \"Row \(i)\", on: true, id: \"r\(i)\")\n"
            default: rows += "SelectorRow(title: \"Row \(i)\", value: \"v\", id: \"r\(i)\")\n"
            }
        }
        return "Screen { SectionGap(); Card { \(rows) } }"
    }

    private func scrollLayer(_ view: LoomView) throws -> ScrollLayer {
        try XCTUnwrap(view.firstScroll()?.renderObject as? ScrollLayer)
    }

    private func flashLayers(_ view: LoomView) throws -> [CALayer] {
        func collect(_ l: CALayer) -> [CALayer] {
            (l.name == LoomView.revealFlashName ? [l] : []) + (l.sublayers ?? []).flatMap(collect)
        }
        return collect(try scrollLayer(view))
    }

    func testCentreMathsMatchesTableView() {
        let g = LoomRevealGeometry(viewport: 600, insetTop: 0, insetBottom: 0, contentHeight: 2000, scale: 2)
        XCTAssertEqual(g.centeredOffset(rowY: 1000, rowHeight: 40), 720)
        XCTAssertEqual(g.centeredOffset(rowY: 100, rowHeight: 40), 0, "a row in the top half scrolls to the top")
        XCTAssertEqual(g.centeredOffset(rowY: 1980, rowHeight: 20), 1400, "clamped to the end")
        XCTAssertEqual(g.centeredOffset(rowY: 1000, rowHeight: 41), 721, "half of an odd gap floors to the pixel")
        XCTAssertEqual(g.centeredOffset(rowY: 1000, rowHeight: 700), 1000, "a row taller than the viewport goes to the top")
        XCTAssertNil(LoomRevealGeometry(viewport: 600, insetTop: 0, insetBottom: 0, contentHeight: 400, scale: 2).centeredOffset(rowY: 100, rowHeight: 40))
    }

    func testCentreMathsWithInsets() {
        let g = LoomRevealGeometry(viewport: 600, insetTop: 50, insetBottom: 0, contentHeight: 2050, scale: 2)
        XCTAssertEqual(g.centeredOffset(rowY: 1050, rowHeight: 40), 770)
        XCTAssertEqual(g.centeredOffset(rowY: 60, rowHeight: 40), 50)
        XCTAssertEqual(g.centeredOffset(rowY: 2030, rowHeight: 20), 1450)
        let bottom = LoomRevealGeometry(viewport: 600, insetTop: 50, insetBottom: 30, contentHeight: 2080, scale: 1)
        XCTAssertEqual(bottom.centeredOffset(rowY: 1050, rowHeight: 41), 786)
        XCTAssertEqual(bottom.centeredOffset(rowY: 2040, rowHeight: 41), 1480)
    }

    func testFarCurveMatchesTheClipViewTiming() {
        let curve = LoomRevealCurve.far
        XCTAssertEqual(curve.progress(0), 0)
        XCTAssertEqual(curve.progress(1), 1)
        var point = [Float](repeating: 0, count: 2)
        curve.timingFunction.getControlPoint(at: 1, values: &point)
        XCTAssertEqual(point[0], 0.5)
        XCTAssertEqual(CGFloat(point[1]), 1.0 + 0.4 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(curve.progress(0.5), 0.781, accuracy: 0.001)
        XCTAssertGreaterThan(curve.progress(0.9), 1, "the curve overshoots before it settles")
    }

    func testSelectorAndSwitchRowsCarryTheirId() throws {
        let view = try makeView(cards(6))
        for i in 0..<6 { XCTAssertNotNil(view.element(id: "r\(i)"), "r\(i)") }
        XCTAssertFalse(view.reveal(id: "missing"))
    }

    func testRevealCentresTheRowWithItsSeparator() throws {
        let view = try makeView(cards())
        XCTAssertTrue(view.reveal(id: "r20", animated: false, flash: false))
        let scroll = try XCTUnwrap(view.firstScroll())
        let frame = view.revealRowFrame(try XCTUnwrap(view.element(id: "r20")))
        XCTAssertEqual(frame.height, 41, "the row and the divider under it, as TableView's row rect")
        XCTAssertEqual(frame.minY, (300 - 41) / 2, accuracy: 1)
        XCTAssertGreaterThan(scroll.scrollOffset.y, 0)
        XCTAssertNil(try scrollLayer(view).revealFrom)
    }

    private func revealAnimations(_ layer: ScrollLayer) -> [CAAnimation] {
        (layer.content.animationKeys() ?? []).filter { $0.hasPrefix(LoomView.revealKey) }.compactMap { layer.content.animation(forKey: $0) }
    }

    func testNearRevealSpringsFromTheCurrentOffset() throws {
        let view = try makeView(cards())
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertTrue(view.reveal(id: "r6", flash: false))
        let layer = try scrollLayer(view)
        let target = scroll.scrollOffset.y
        XCTAssertGreaterThan(target, 0)
        XCTAssertEqual(layer.revealFrom?.y, 0)
        let animation = try XCTUnwrap(revealAnimations(layer).first as? CASpringAnimation)
        XCTAssertTrue(animation.isAdditive, "an additive residual, so updates during the reveal never snap it")
        XCTAssertEqual((animation.fromValue as? NSValue)?.pointValue.y, target)
        XCTAssertEqual((animation.toValue as? NSValue)?.pointValue.y, 0)
        XCTAssertEqual(Double(animation.speed), 0.5 / 0.35, accuracy: 0.0001)
    }

    func testFarRevealStartsOneViewportAwayAndFlashesWhenItEnds() throws {
        let view = try makeView(cards())
        let scroll = try XCTUnwrap(view.firstScroll())
        let beforeReveal = CACurrentMediaTime()
        XCTAssertTrue(view.reveal(id: "r35"))
        let afterReveal = CACurrentMediaTime()
        let layer = try scrollLayer(view)
        let target = scroll.scrollOffset.y
        XCTAssertEqual(layer.revealFrom?.y, target - 300)
        let animation = try XCTUnwrap(revealAnimations(layer).first as? CABasicAnimation)
        XCTAssertFalse(animation is CASpringAnimation)
        XCTAssertEqual(animation.duration, 0.35)
        XCTAssertTrue(animation.isAdditive)
        XCTAssertEqual((animation.fromValue as? NSValue)?.pointValue.y, 300)
        let flash = try XCTUnwrap(try flashLayers(view).first)
        let opacity = try XCTUnwrap(flash.animation(forKey: "opacity"))
        let lo = flash.convertTime(beforeReveal, from: nil) + 0.35 - 0.001
        let hi = flash.convertTime(afterReveal, from: nil) + 0.35 + 0.001
        XCTAssertGreaterThanOrEqual(opacity.beginTime, lo, "after a far jump the flash starts when the scroll ends, as TableView's completion runs it")
        XCTAssertLessThanOrEqual(opacity.beginTime, hi, "after a far jump the flash starts when the scroll ends, as TableView's completion runs it")
    }

    func testFocusPulseAnimatesTheExistingLoomLayerWithoutScrolling() throws {
        let view = try makeView("""
            Screen {
                Rect().frame(width: 100, height: 40).background("accent").opacity(0).id("focus")
                Rect().frame(height: 600)
            }
            """)
        let scroll = try XCTUnwrap(view.firstScroll())
        let layer = try XCTUnwrap(view.element(id: "focus")?.renderObject as? CALayer)
        let start = CACurrentMediaTime()
        view.pulseFocus(id: "focus", since: start)
        let pulse = try XCTUnwrap(layer.animation(forKey: LoomView.revealFlashName) as? CASpringAnimation)
        XCTAssertEqual(pulse.keyPath, "opacity")
        XCTAssertEqual(pulse.beginTime, layer.convertTime(start, from: nil), accuracy: 0.0001)
        XCTAssertEqual(pulse.toValue as? Double, 0.5)
        XCTAssertEqual(pulse.duration, 0.5)
        XCTAssertTrue(pulse.autoreverses)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
    }

    func testNearRevealFlashesAtOnce() throws {
        let view = try makeView(cards())
        XCTAssertTrue(view.reveal(id: "r6"))
        let flash = try XCTUnwrap(try flashLayers(view).first)
        let opacity = try XCTUnwrap(flash.animation(forKey: "opacity"))
        XCTAssertEqual(opacity.beginTime, 0, "TableView's scroll listener sees the row visible at once")
        XCTAssertNil(try scrollLayer(view).pendingRevealFlash)
    }

    func testUserScrollCancelsTheReveal() throws {
        let view = try makeView(cards())
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertTrue(view.reveal(id: "r30", flash: false))
        let layer = try scrollLayer(view)
        XCTAssertFalse(revealAnimations(layer).isEmpty)
        view.scroll(scroll, by: -40)
        XCTAssertNil(layer.revealFrom)
        XCTAssertTrue(revealAnimations(layer).isEmpty, "a user scroll freezes the content where it is shown")
        XCTAssertTrue(view.reveal(id: "r10", flash: false))
        XCTAssertTrue(view.reveal(id: "r35", flash: false))
        XCTAssertEqual(revealAnimations(layer).count, 1, "a far reveal replaces the running one")
    }

    func testInterruptedScrollDropsItsFlash() throws {
        let view = try makeView(cards())
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertTrue(view.reveal(id: "r30"))
        XCTAssertEqual(try flashLayers(view).count, 1)
        view.scroll(scroll, by: -40)
        XCTAssertTrue(try flashLayers(view).isEmpty, "TableView runs the flash only when its scroll completes")
        XCTAssertTrue(view.reveal(id: "r10"))
        XCTAssertTrue(view.reveal(id: "r35"))
        XCTAssertEqual(try flashLayers(view).count, 1, "a new reveal drops the previous one's pending flash")
    }

    func testRevealAnimationEndsAndClearsItsState() throws {
        let view = try makeView(cards())
        XCTAssertTrue(view.reveal(id: "r30"))
        let layer = try scrollLayer(view)
        let until = Date().addingTimeInterval(5)
        while try layer.revealFrom != nil || !flashLayers(view).isEmpty, Date() < until {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        XCTAssertNil(layer.revealFrom)
        XCTAssertTrue(revealAnimations(layer).isEmpty)
        XCTAssertTrue(try flashLayers(view).isEmpty, "the flash removes itself")
    }

    func testFlashFillsTheCardRowInTheFocusColour() throws {
        let view = try makeView("Screen { Card { SwitchRow(title: \"A\", on: true, id: \"a\") } }")
        XCTAssertTrue(view.reveal(id: "a"))
        let flash = try XCTUnwrap(try flashLayers(view).first)
        let card = try XCTUnwrap(flash.superlayer)
        XCTAssertTrue(card.masksToBounds, "the card's own rounded clip shapes the flash, as the legacy row container's mask does")
        XCTAssertEqual(card.cornerRadius, 20)
        XCTAssertEqual(flash.frame, CGRect(x: 0, y: 0, width: 360, height: 41), "the row and the card's trailing spacer, the card's width")
        XCTAssertEqual(flash.opacity, 0)
        let opacity = try XCTUnwrap(flash.animation(forKey: "opacity") as? CASpringAnimation)
        XCTAssertTrue(opacity.autoreverses)
        XCTAssertEqual(opacity.toValue as? Double, 0.5)
        XCTAssertEqual(opacity.beginTime, 0)
    }

    func testEachRowOfACardFlashesInsideTheCard() throws {
        let view = try makeView(cards(3))
        XCTAssertTrue(view.reveal(id: "r0"))
        XCTAssertTrue(view.reveal(id: "r1"))
        XCTAssertTrue(view.reveal(id: "r2"))
        let flashes = try flashLayers(view).sorted { $0.frame.minY < $1.frame.minY }
        XCTAssertEqual(flashes.count, 3)
        XCTAssertEqual(Set(flashes.map { ObjectIdentifier($0.superlayer!) }).count, 1)
        XCTAssertEqual(flashes.map { $0.frame.width }, [360, 360, 360])
        XCTAssertEqual(flashes.map { $0.frame.height }, [41, 41, 41])
        XCTAssertEqual(flashes.map { $0.frame.minY }, [0, 41, 82])
    }

    func testFlashLeavesWithItsCard() throws {
        let view = try makeView("state show = true\nScreen { if show { Card { Row(id: \"a\") { RowTitle(text: \"A\"); Spacer() } } } }")
        XCTAssertTrue(view.reveal(id: "a"))
        let flash = try XCTUnwrap(try flashLayers(view).first)
        let card = try XCTUnwrap(flash.superlayer)
        view.runtime.set("show", .bool(false))
        view.updateNow()
        let until = Date().addingTimeInterval(5)
        while card.superlayer != nil, Date() < until { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
        XCTAssertNil(card.superlayer)
        XCTAssertNil(flash.superlayer, "a recycled card layer does not carry the flash to its next element")
    }

    func testFlashOutsideACardCoversTheFullWidth() throws {
        let view = try makeView("Screen { SectionGap(); Row(id: \"a\") { RowTitle(text: \"A\"); Spacer() } }")
        XCTAssertTrue(view.reveal(id: "a"))
        let flash = try XCTUnwrap(try flashLayers(view).first)
        XCTAssertEqual(flash.frame.minX, 0)
        XCTAssertEqual(flash.frame.width, 400)
        XCTAssertEqual(flash.cornerRadius, 0)
    }


    private func lateCards() -> String {
        var rows = ""
        for i in 0..<40 {
            if i > 0 { rows += "RowSeparator()\n" }
            rows += "Row(id: \"r\(i)\") { RowTitle(text: \"Row \(i)\"); Spacer() }\n"
        }
        return "state late = false\nScreen { SectionGap(); Card { \(rows) if late { RowSeparator(); Row(id: \"late\") { RowTitle(text: \"Late\"); Spacer() } } } }"
    }

    private func waitUntil(_ condition: () -> Bool, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005))
        }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    private func drainMainQueue(file: StaticString = #filePath, line: UInt = #line) {
        var ran = false
        DispatchQueue.main.async { ran = true }
        waitUntil({ ran }, file: file, line: line)
    }

    private func drainReveal(_ view: LoomView, file: StaticString = #filePath, line: UInt = #line) {
        waitUntil({ !view.pendingRevealScheduled }, file: file, line: line)
        drainMainQueue(file: file, line: line)
    }

    private func lazyRows(_ count: Int, overriding: [Int: Double] = [:]) -> Value {
        let heights: [Int: Double] = [1: 52, 7: 50, 8: 48, 249: 60, 250: 52]
        return .list((0..<count).map { .record(["id": .int($0), "height": .double(overriding[$0] ?? heights[$0] ?? 40)]) })
    }

    private func lazyView(count: Int = 400, topInset: CGFloat = 0, bottomInset: CGFloat = 0, native: Bool = false, heights: [Int: Double] = [:]) throws -> LoomView {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.revealMinimal") { args, call in
            guard let view = call.origin as? LoomView, let id = args.first?.text, !id.isEmpty, args.count > 1 else { return }
            view.revealMinimalWhenReady(id: id, edge: args[1].text, previous: args.count > 2 ? args[2].text : nil)
        }
        libraries.implementAction("ui.reveal") { args, call in
            (call.origin as? LoomView)?.revealWhenReady(id: args[0].text, flash: args.count > 1 ? args[1].isTruthy : true)
        }
        let source = """
        import ui
        state items = []
        ScrollView {
            List(spacing: 0) {
                for item in items key item.id {
                    Rect().fill("#3366cc").frame(height: item.height).fillWidth().id("r\\(item.id)")
                }
            }
        }
        on showRow(id, edge) { ui.revealMinimal(id, edge) }
        on showHighlight(id, edge, previous) { ui.revealMinimal(id, edge, previous) }
        on centerRow(id) { ui.reveal(id, false) }
        """
        let doc = try Document(data: LoomCompiler.compile(source, libraries: libraries, trust: .user).encoded())
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: doc, context: context, initialState: ["items": lazyRows(count, overriding: heights)], frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: .user)
        view.setScrollInsets(top: topInset, bottom: bottomInset)
        view.hostedViewsFollowScroll = native
        mount(view)
        return view
    }

    private func legacyMinimalOffset(rowMinY: CGFloat, rowHeight: CGFloat, edge: String, in scroll: Element, previousHeight: CGFloat = 0, tableBottomInset: CGFloat = 0, currentOffset: CGFloat? = nil) -> CGFloat {
        let topInset = scroll.contentInsetTop
        let contentBottomInset = scroll.contentInsetBottom
        let clipHeight = scroll.frame.height
        let height = max(0, clipHeight - contentBottomInset)
        let tableHeight = scroll.contentSize.height - topInset - contentBottomInset
        let documentHeight = max(tableHeight, clipHeight)
        var rowRect = CGRect(x: 0, y: round(rowMinY), width: scroll.frame.width, height: rowHeight)
        let relativeInset: CGFloat
        let addition: CGFloat
        if edge == "bottom" {
            rowRect.origin.y -= (height - rowRect.height) - tableBottomInset
            relativeInset = previousHeight
            addition = 0
        } else {
            relativeInset = -previousHeight
            addition = -topInset
        }
        rowRect.origin.y = round(min(max(rowRect.minY + relativeInset, -topInset), documentHeight - height))
        rowRect.origin.y = min(rowRect.origin.y, documentHeight - clipHeight + contentBottomInset)
        if let currentOffset, currentOffset - topInset == rowRect.minY { return currentOffset }
        let clipOrigin = max(rowRect.minY + addition, -topInset)
        let maxOffset = max(0, tableHeight + topInset + contentBottomInset - clipHeight)
        return min(clipOrigin + topInset, maxOffset)
    }

    func testMinimalRevealDoesNotScrollAVisibleLazyRowForEitherEdge() throws {
        let view = try lazyView()
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, toOffset: 70, animated: false)
        let row = try XCTUnwrap(view.element(id: "r5"))
        XCTAssertTrue(view.absoluteFrame(scroll).contains(view.absoluteFrame(row)))
        for edge in ["top", "bottom"] {
            XCTAssertTrue(view.handle("showRow", [.string("r5"), .string(edge)]))
            drainReveal(view)
            XCTAssertNil(view.pendingReveal)
            XCTAssertEqual(scroll.scrollOffset.y, 70)
            XCTAssertTrue(revealAnimations(try scrollLayer(view)).isEmpty)
        }
    }

    func testMinimalRevealRejectsAnInvalidEdge() throws {
        let view = try lazyView()
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertTrue(view.handle("showRow", [.string("r250"), .string("center")]))
        drainReveal(view)
        XCTAssertNil(view.pendingReveal)
        XCTAssertNil(view.element(id: "r250"))
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        XCTAssertTrue(revealAnimations(try scrollLayer(view)).isEmpty)
    }

    func testMinimalRevealTopEdgePagesDownToTheRowBelow() throws {
        let view = try lazyView()
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, toOffset: 30, animated: false)
        let row = try XCTUnwrap(view.element(id: "r8"))
        XCTAssertGreaterThan(view.absoluteFrame(row).minY, view.absoluteFrame(scroll).maxY)
        XCTAssertTrue(view.handle("showRow", [.string("r8"), .string("top")]))
        drainReveal(view)
        let expected = legacyMinimalOffset(rowMinY: 342, rowHeight: 48, edge: "top", in: scroll)
        XCTAssertEqual(scroll.scrollOffset.y, expected)
        XCTAssertEqual(view.absoluteFrame(row).minY, view.absoluteFrame(scroll).minY)
        let layer = try scrollLayer(view)
        XCTAssertEqual(layer.revealFrom?.y, expected - scroll.frame.height)
        let animation = try XCTUnwrap(revealAnimations(layer).first as? CABasicAnimation)
        XCTAssertFalse(animation is CASpringAnimation)
        XCTAssertEqual(animation.duration, 0.35)
    }

    func testMinimalRevealBottomEdgePagesUpToTheRowAbove() throws {
        let view = try lazyView(native: true)
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, toOffset: 400, animated: false)
        let row = try XCTUnwrap(view.element(id: "r8"))
        XCTAssertLessThan(view.absoluteFrame(row).maxY, view.absoluteFrame(scroll).minY)
        XCTAssertTrue(view.handle("showRow", [.string("r8"), .string("bottom")]))
        drainReveal(view)
        let expected = legacyMinimalOffset(rowMinY: 342, rowHeight: 48, edge: "bottom", in: scroll)
        XCTAssertEqual(scroll.scrollOffset.y, expected)
        XCTAssertEqual(view.absoluteFrame(row).maxY, view.absoluteFrame(scroll).maxY)
    }

    func testMinimalRevealDownWrapKeepsTheTopEdge() throws {
        let view = try lazyView()
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, toOffset: scroll.maxScrollOffset, animated: false)
        XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset)
        let offsetBeforeWrap = scroll.scrollOffset.y
        var notified = false
        view.onScroll = { if $0.scrollOffset.y != offsetBeforeWrap { notified = true } }
        XCTAssertTrue(view.handle("showRow", [.string("r0"), .string("top")]))
        drainReveal(view)
        XCTAssertTrue(notified)
        let row = try XCTUnwrap(view.element(id: "r0"))
        XCTAssertEqual(scroll.scrollOffset.y, legacyMinimalOffset(rowMinY: 0, rowHeight: 40, edge: "top", in: scroll))
        XCTAssertEqual(view.absoluteFrame(row).minY, view.absoluteFrame(scroll).minY)
    }

    func testMinimalRevealTopInsetWrapJumpsAndStopsAnyRunningReveal() throws {
        for inFlight in [false, true] {
            let view = try lazyView(topInset: 25.25)
            let scroll = try XCTUnwrap(view.firstScroll())
            let layer = try scrollLayer(view)
            if inFlight {
                XCTAssertTrue(view.handle("showRow", [.string("r399"), .string("bottom")]))
                drainReveal(view)
                XCTAssertFalse(revealAnimations(layer).isEmpty)
            } else {
                view.scroll(scroll, toOffset: scroll.maxScrollOffset, animated: false)
            }
            let expected = legacyMinimalOffset(rowMinY: 0, rowHeight: 40, edge: "top", in: scroll, previousHeight: 40, currentOffset: scroll.scrollOffset.y)
            XCTAssertTrue(view.handle("showHighlight", [.string("r0"), .string("top"), .string("r399")]))
            drainReveal(view)
            XCTAssertEqual(scroll.scrollOffset.y, expected)
            XCTAssertEqual(expected, 0)
            XCTAssertNil(layer.revealFrom)
            XCTAssertFalse(layer.hasResiduals)
            XCTAssertTrue(revealAnimations(layer).isEmpty)
        }
    }

    func testMinimalRevealUpWrapKeepsTheBottomEdge() throws {
        let view = try lazyView()
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        var notified = false
        view.onScroll = { if $0.scrollOffset.y != 0 { notified = true } }
        XCTAssertTrue(view.handle("showRow", [.string("r399"), .string("bottom")]))
        drainReveal(view)
        XCTAssertTrue(notified)
        let row = try XCTUnwrap(view.element(id: "r399"))
        XCTAssertEqual(scroll.scrollOffset.y, legacyMinimalOffset(rowMinY: scroll.contentSize.height - 40, rowHeight: 40, edge: "bottom", in: scroll))
        XCTAssertEqual(view.absoluteFrame(row).maxY, view.absoluteFrame(scroll).maxY)
    }

    func testMinimalRevealTopEdgeLeavesThePreviousRowsHeightAbove() throws {
        let view = try lazyView()
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertEqual(try XCTUnwrap(view.element(id: "r7")).frame.height, 50)
        XCTAssertTrue(view.handle("showHighlight", [.string("r8"), .string("top"), .string("r7")]))
        drainReveal(view)
        let row = try XCTUnwrap(view.element(id: "r8"))
        let expected = legacyMinimalOffset(rowMinY: 342, rowHeight: 48, edge: "top", in: scroll, previousHeight: 50)
        XCTAssertEqual(scroll.scrollOffset.y, expected)
        XCTAssertEqual(view.absoluteFrame(row).minY, view.absoluteFrame(scroll).minY + 50)
        let layer = try scrollLayer(view)
        XCTAssertEqual(layer.revealFrom?.y, 0)
        let spring = try XCTUnwrap(revealAnimations(layer).first as? CASpringAnimation)
        XCTAssertEqual(spring.duration / Double(spring.speed), 0.35, accuracy: 0.0001)
    }

    func testMinimalRevealBottomEdgeLeavesThePreviousRowsHeightBelow() throws {
        let view = try lazyView()
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, toOffset: 400, animated: false)
        XCTAssertEqual(try XCTUnwrap(view.element(id: "r9")).frame.height, 40)
        XCTAssertTrue(view.handle("showHighlight", [.string("r8"), .string("bottom"), .string("r9")]))
        drainReveal(view)
        let row = try XCTUnwrap(view.element(id: "r8"))
        let expected = legacyMinimalOffset(rowMinY: 342, rowHeight: 48, edge: "bottom", in: scroll, previousHeight: 40)
        XCTAssertEqual(scroll.scrollOffset.y, expected)
        XCTAssertEqual(view.absoluteFrame(row).maxY, view.absoluteFrame(scroll).maxY - 40)
    }

    func testMinimalRevealMeasuresAnUnrealizedPreviousRow() throws {
        let view = try lazyView()
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertNil(view.element(id: "r250"))
        XCTAssertTrue(view.handle("showHighlight", [.string("r8"), .string("top"), .string("r250")]))
        drainReveal(view)
        XCTAssertEqual(scroll.scrollOffset.y, legacyMinimalOffset(rowMinY: 342, rowHeight: 48, edge: "top", in: scroll, previousHeight: 52))
    }

    func testMinimalRevealRoundsFractionalRowsBeforeApplyingEitherEdge() throws {
        let heights = [0: 40.375, 7: 50.25, 8: 48.625, 9: 40.125]
        let cases: [(String, CGFloat, String, CGFloat)] = [("top", 0, "r7", 50.25), ("bottom", 400, "r9", 40.125)]
        for (edge, start, previous, previousHeight) in cases {
            let view = try lazyView(heights: heights)
            let scroll = try XCTUnwrap(view.firstScroll())
            view.scroll(scroll, toOffset: start, animated: false)
            let row = try XCTUnwrap(view.element(id: "r8"))
            XCTAssertEqual(view.absoluteFrame(row).minY - view.absoluteFrame(scroll).minY + start, 342.625)
            XCTAssertEqual(row.frame.height, 48.625)
            XCTAssertTrue(view.handle("showHighlight", [.string("r8"), .string(edge), .string(previous)]))
            drainReveal(view)
            let expected = legacyMinimalOffset(rowMinY: 342.625, rowHeight: 48.625, edge: edge, in: scroll, previousHeight: previousHeight, currentOffset: start)
            XCTAssertEqual(scroll.scrollOffset.y, expected, edge)
        }
    }

    func testMinimalRevealUsesTheClipHeightForAShortDocument() throws {
        let view = try lazyView(count: 6, topInset: 45, bottomInset: 45)
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertTrue(view.handle("showRow", [.string("r5"), .string("bottom")]))
        drainReveal(view)
        let expected = legacyMinimalOffset(rowMinY: 212, rowHeight: 40, edge: "bottom", in: scroll, currentOffset: 0)
        XCTAssertEqual(expected, 42)
        XCTAssertEqual(scroll.scrollOffset.y, expected)
    }

    func testMinimalRevealClampsBothEnds() throws {
        let view = try lazyView()
        let scroll = try XCTUnwrap(view.firstScroll())
        let end = scroll.maxScrollOffset
        XCTAssertTrue(view.handle("showRow", [.string("r399"), .string("top")]))
        drainReveal(view)
        XCTAssertEqual(scroll.scrollOffset.y, legacyMinimalOffset(rowMinY: scroll.contentSize.height - 40, rowHeight: 40, edge: "top", in: scroll))
        XCTAssertEqual(scroll.scrollOffset.y, end)
        XCTAssertTrue(view.handle("showRow", [.string("r0"), .string("bottom")]))
        drainReveal(view)
        XCTAssertEqual(scroll.scrollOffset.y, legacyMinimalOffset(rowMinY: 0, rowHeight: 40, edge: "bottom", in: scroll))
        XCTAssertEqual(scroll.scrollOffset.y, 0)
    }

    func testMinimalRevealBottomInsetCanCoverAnOtherwiseVisibleRow() throws {
        let view = try lazyView(topInset: 25.25, bottomInset: 30.5)
        let scroll = try XCTUnwrap(view.firstScroll())
        let row = try XCTUnwrap(view.element(id: "r5"))
        let viewport = view.absoluteFrame(scroll)
        XCTAssertTrue(viewport.contains(view.absoluteFrame(row)))
        XCTAssertGreaterThan(view.absoluteFrame(row).maxY, viewport.maxY - scroll.contentInsetBottom)
        XCTAssertTrue(view.handle("showRow", [.string("r5"), .string("bottom")]))
        drainReveal(view)
        XCTAssertEqual(scroll.scrollOffset.y, legacyMinimalOffset(rowMinY: 212, rowHeight: 40, edge: "bottom", in: scroll))
    }

    func testMinimalRevealTopEdgeAppliesTheTopInset() throws {
        let view = try lazyView(topInset: 25.25, bottomInset: 30.5)
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertTrue(view.handle("showRow", [.string("r8"), .string("top")]))
        drainReveal(view)
        let row = try XCTUnwrap(view.element(id: "r8"))
        XCTAssertEqual(scroll.scrollOffset.y, legacyMinimalOffset(rowMinY: 342, rowHeight: 48, edge: "top", in: scroll))
        XCTAssertEqual(view.absoluteFrame(row).minY, view.absoluteFrame(scroll).minY + scroll.contentInsetTop)
    }

    func testMinimalRevealRealizesAndAlignsAFarLazyRowAfterMeasuringItsNeighbor() throws {
        let view = try lazyView()
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertNil(view.element(id: "r249"))
        XCTAssertNil(view.element(id: "r250"))
        XCTAssertTrue(view.handle("showRow", [.string("r250"), .string("top")]))
        drainReveal(view)
        XCTAssertNil(view.pendingReveal)
        XCTAssertEqual(try XCTUnwrap(view.element(id: "r249")).frame.height, 60)
        let row = try XCTUnwrap(view.element(id: "r250"))
        let expected = legacyMinimalOffset(rowMinY: 250 * 40 + 12 + 10 + 8 + 20, rowHeight: 52, edge: "top", in: scroll)
        XCTAssertEqual(scroll.scrollOffset.y, expected)
        XCTAssertEqual(view.absoluteFrame(row).minY, view.absoluteFrame(scroll).minY)
        XCTAssertEqual(try scrollLayer(view).revealFrom?.y, expected - scroll.frame.height)
    }

    func testMinimalRevealChoosesItsAnimationAfterMeasuringRowsInTheSettle() throws {
        let cases: [(neighborHeight: Double, row: Int, near: Bool)] = [(140, 14, false), (1, 16, true)]
        for (neighborHeight, id, near) in cases {
            let view = try lazyView(heights: [12: neighborHeight])
            view.lazyMargin = 0
            let scroll = try XCTUnwrap(view.firstScroll())
            view.scroll(scroll, toOffset: 100, animated: false)
            XCTAssertNil(view.element(id: "r12"))
            let estimatedY = CGFloat(id * 40 + 30)
            let estimatedOffset = legacyMinimalOffset(rowMinY: estimatedY, rowHeight: 40, edge: "bottom", in: scroll)
            XCTAssertEqual(abs(estimatedOffset - 100) <= scroll.frame.height, !near)
            XCTAssertTrue(view.handle("showRow", [.string("r\(id)"), .string("bottom")]))
            drainReveal(view)
            XCTAssertEqual(try XCTUnwrap(view.element(id: "r12")).frame.height, CGFloat(neighborHeight))
            let expected = legacyMinimalOffset(rowMinY: estimatedY + CGFloat(neighborHeight) - 40, rowHeight: 40, edge: "bottom", in: scroll)
            XCTAssertEqual(scroll.scrollOffset.y, expected)
            let layer = try scrollLayer(view)
            let animation = try XCTUnwrap(revealAnimations(layer).first)
            XCTAssertEqual(animation is CASpringAnimation, near)
            XCTAssertEqual(layer.revealFrom?.y, near ? 100 : expected - scroll.frame.height)
        }
    }

    func testMinimalRevealWaitsForLateLazyRows() throws {
        for native in [false, true] {
            let view = try lazyView(count: 40, native: native)
            let scroll = try XCTUnwrap(view.firstScroll())
            XCTAssertTrue(view.handle("showRow", [.string("r250"), .string("bottom")]))
            drainReveal(view)
            XCTAssertEqual(view.pendingReveal?.id, "r250")
            XCTAssertEqual(scroll.scrollOffset.y, 0)
            for _ in 0..<3 {
                view.updateNow()
                XCTAssertFalse(view.pendingRevealScheduled)
            }
            view.runtime.set("items", lazyRows(400))
            view.updateNow()
            XCTAssertEqual(scroll.scrollOffset.y, 0)
            drainReveal(view)
            XCTAssertNil(view.pendingReveal)
            let row = try XCTUnwrap(view.element(id: "r250"))
            XCTAssertEqual(scroll.scrollOffset.y, legacyMinimalOffset(rowMinY: 250 * 40 + 12 + 10 + 8 + 20, rowHeight: 52, edge: "bottom", in: scroll))
            XCTAssertEqual(view.absoluteFrame(row).maxY, view.absoluteFrame(scroll).maxY)
        }
    }

    func testMinimalRevealFinishesPlacementAfterTheLazyScroll() throws {
        let view = try lazyView(count: 40, native: true)
        let scroll = try XCTUnwrap(view.firstScroll())
        var events: [String] = []
        var lastOffset = scroll.scrollOffset.y
        view.onScroll = { scroll in
            guard lastOffset != scroll.scrollOffset.y else { return }
            lastOffset = scroll.scrollOffset.y
            events.append("didScroll")
        }
        view.revealMinimalWhenReady(id: "r250", edge: "bottom", placementCompletion: {
            events.append("placed")
        })
        drainReveal(view)
        XCTAssertTrue(events.isEmpty)

        view.runtime.set("items", lazyRows(400))
        view.updateNow()
        drainReveal(view)
        XCTAssertGreaterThan(scroll.scrollOffset.y, 0)
        XCTAssertTrue(events.dropLast().contains("didScroll"))
        XCTAssertEqual(events.last, "placed")
        XCTAssertEqual(events.filter { $0 == "placed" }.count, 1)

        view.revealMinimalWhenReady(id: "r250", edge: "bottom", placementCompletion: {
            events.append("visible")
        })
        drainReveal(view)
        XCTAssertEqual(events.last, "visible")
    }

    func testMinimalRevealScrollIsDistinguishedFromUserScroll() throws {
        for native in [false, true] {
            let view = try lazyView(count: 60, native: native)
            let scroll = try XCTUnwrap(view.firstScroll())
            var origins: [Bool] = []
            view.onScroll = { [weak view] _ in origins.append(view?.isPlacingMinimalReveal == true) }
            view.revealMinimalWhenReady(id: "r20", edge: "bottom")
            drainReveal(view)
            XCTAssertTrue(origins.contains(true))
            XCTAssertFalse(view.isPlacingMinimalReveal)
            view.scrollByUser(scroll, by: 40)
            XCTAssertEqual(origins.last, false)
        }
    }

    func testCancellingMinimalRevealFinishesPlacementBeforeUserScroll() throws {
        let view = try lazyView(count: 40)
        let scroll = try XCTUnwrap(view.firstScroll())
        var events: [String] = []
        view.onScroll = { _ in events.append("didScroll") }
        view.revealMinimalWhenReady(id: "r250", edge: "bottom", placementCompletion: {
            events.append("cancelled")
        })
        drainReveal(view)
        XCTAssertTrue(events.isEmpty)

        view.scrollByUser(scroll, by: 40)
        XCTAssertEqual(events, ["cancelled", "didScroll"])
        drainReveal(view)
        XCTAssertEqual(events.filter { $0 == "cancelled" }.count, 1)
    }

    func testReleasingTheViewFinishesAPendingMinimalRevealPlacement() throws {
        let doc = try Document(data: LoomCompiler.compile("ScrollView { VStack { Text(\"a\").id(\"a\") } }").encoded())
        var placed = 0
        weak var released: LoomView?
        autoreleasepool {
            let view = LoomView(document: doc)
            view.revealMinimalWhenReady(id: "missing", edge: "bottom", placementCompletion: { placed += 1 })
            XCTAssertNotNil(view.pendingReveal)
            XCTAssertEqual(placed, 0)
            released = view
        }
        XCTAssertNil(released)
        XCTAssertEqual(placed, 1)
        drainMainQueue()
        XCTAssertEqual(placed, 1)
    }

    func testMinimalRevealExpiresOnTheFirstDataUpdateWithoutTheRow() throws {
        let view = try lazyView(count: 40)
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertTrue(view.handle("showRow", [.string("r250"), .string("bottom")]))
        drainReveal(view)
        XCTAssertEqual(view.pendingReveal?.id, "r250")
        view.runtime.set("items", lazyRows(40, overriding: [1: 60]))
        view.updateNow()
        XCTAssertNil(view.pendingReveal)
        view.runtime.set("items", lazyRows(400))
        view.updateNow()
        drainReveal(view)
        XCTAssertNil(view.element(id: "r250"))
        XCTAssertEqual(scroll.scrollOffset.y, 0)
    }

    func testUserScrollStopsAMinimalRevealAndDropsTheWaitingRequest() throws {
        for native in [false, true] {
            let view = try lazyView(count: 60, native: native)
            let scroll = try XCTUnwrap(view.firstScroll())
            let layer = try scrollLayer(view)
            XCTAssertTrue(view.handle("showRow", [.string("r50"), .string("top")]))
            let interrupted = expectation(description: "User scroll interrupts the queued reveal")
            DispatchQueue.main.async {
                XCTAssertFalse(self.revealAnimations(layer).isEmpty)
                view.revealMinimalWhenReady(id: "r250", edge: "bottom")
                XCTAssertEqual(view.pendingReveal?.id, "r250")
                view.scrollByUser(scroll, by: -40)
                XCTAssertNil(view.pendingReveal)
                XCTAssertNil(layer.revealFrom)
                XCTAssertTrue(self.revealAnimations(layer).isEmpty)
                interrupted.fulfill()
            }
            wait(for: [interrupted], timeout: 5)
            view.runtime.set("items", lazyRows(400))
            view.updateNow()
            drainReveal(view)
            XCTAssertNil(view.pendingReveal)
            XCTAssertNil(layer.revealFrom)
            XCTAssertTrue(revealAnimations(layer).isEmpty)
            XCTAssertNil(view.element(id: "r250"))
        }
    }

    func testWaitingCenteredRevealIsSupersededByMinimalReveal() throws {
        let view = try lazyView(count: 8)
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertTrue(view.handle("centerRow", [.string("r8")]))
        XCTAssertEqual(view.pendingReveal?.id, "r8")
        XCTAssertTrue(view.handle("showRow", [.string("r7"), .string("top")]))
        drainReveal(view)
        let layer = try scrollLayer(view)
        waitUntil { self.revealAnimations(layer).isEmpty }
        let expected = legacyMinimalOffset(rowMinY: 292, rowHeight: 50, edge: "top", in: scroll)
        XCTAssertEqual(scroll.scrollOffset.y, expected)
        view.runtime.set("items", lazyRows(400))
        view.updateNow()
        drainReveal(view)
        XCTAssertNotNil(view.element(id: "r8"))
        XCTAssertNil(view.pendingReveal)
        XCTAssertEqual(scroll.scrollOffset.y, expected)
    }

    func testDirectRevealSupersedesAWaitingMinimalReveal() throws {
        let view = try lazyView(count: 40)
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertTrue(view.handle("showRow", [.string("r250"), .string("top")]))
        drainReveal(view)
        XCTAssertEqual(view.pendingReveal?.id, "r250")
        XCTAssertTrue(view.reveal(id: "r8", animated: false, flash: false))
        XCTAssertNil(view.pendingReveal)
        let target = scroll.scrollOffset.y
        view.runtime.set("items", lazyRows(400))
        view.updateNow()
        drainReveal(view)
        XCTAssertEqual(scroll.scrollOffset.y, target)
    }

    func testMinimalRevealKeyRepeatEndsAtTheLastLegacyTarget() throws {
        let view = try lazyView()
        let scroll = try XCTUnwrap(view.firstScroll())
        for id in [8, 16, 24] {
            XCTAssertTrue(view.handle("showRow", [.string("r\(id)"), .string("top")]))
            drainReveal(view)
        }
        let layer = try scrollLayer(view)
        waitUntil { self.revealAnimations(layer).isEmpty }
        let expected = legacyMinimalOffset(rowMinY: 24 * 40 + 30, rowHeight: 40, edge: "top", in: scroll)
        XCTAssertEqual(scroll.scrollOffset.y, expected)
    }

    func testMinimalRevealDoesNotFlashOrChangeFocus() throws {
        let view = try lazyView()
        let window = try XCTUnwrap(view.window)
        XCTAssertTrue(window.makeFirstResponder(view))
        XCTAssertTrue(view.handle("showRow", [.string("r250"), .string("top")]))
        drainReveal(view)
        XCTAssertNotNil(view.element(id: "r250"))
        XCTAssertTrue(try flashLayers(view).isEmpty)
        XCTAssertNil(try scrollLayer(view).pendingRevealFlash)
        XCTAssertNil(view.focusRing.superlayer)
        XCTAssertNil(view.focused)
        XCTAssertTrue(window.firstResponder === view)
    }

    func testClassicRevealStillCentersALazyRow() throws {
        let view = try lazyView()
        let scroll = try XCTUnwrap(view.firstScroll())
        let row = try XCTUnwrap(view.element(id: "r8"))
        XCTAssertTrue(view.handle("centerRow", [.string("r8")]))
        drainReveal(view)
        XCTAssertEqual(scroll.scrollOffset.y, 342 - (300 - 48) / 2)
        XCTAssertEqual(view.absoluteFrame(row).midY, view.absoluteFrame(scroll).midY)
    }

    func testPendingRevealWaitsUntilTheRowExists() throws {
        let view = try makeView(lateCards())
        let scroll = try XCTUnwrap(view.firstScroll())
        view.revealWhenReady(id: "late", flash: false)
        drainReveal(view)
        XCTAssertNotNil(view.pendingReveal)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        view.runtime.set("late", .bool(true))
        view.updateNow()
        XCTAssertEqual(scroll.scrollOffset.y, 0, "the reveal runs on the next run-loop turn, after the update")
        drainReveal(view)
        XCTAssertNil(view.pendingReveal)
        XCTAssertGreaterThan(scroll.scrollOffset.y, 0)
        XCTAssertFalse(revealAnimations(try scrollLayer(view)).isEmpty)
    }

    func testPresentRowIsRevealedOnTheNextTurnAndOnlyOnce() throws {
        let view = try makeView(cards())
        let scroll = try XCTUnwrap(view.firstScroll())
        view.revealWhenReady(id: "r30")
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        drainReveal(view)
        XCTAssertNil(view.pendingReveal)
        let target = scroll.scrollOffset.y
        XCTAssertGreaterThan(target, 0)
        XCTAssertEqual(try flashLayers(view).count, 1)
        view.scroll(scroll, by: -100)
        let scrolled = scroll.scrollOffset.y
        XCTAssertLessThan(scrolled, target, "the user scroll starts from where the content is shown")
        view.updateNow()
        drainReveal(view)
        XCTAssertEqual(scroll.scrollOffset.y, scrolled, "a finished reveal does not run again on later updates")
    }

    func testNewPendingRevealReplacesTheOld() throws {
        let view = try makeView(lateCards())
        view.revealWhenReady(id: "late")
        view.revealWhenReady(id: "r30", flash: false)
        drainReveal(view)
        XCTAssertNil(view.pendingReveal)
        XCTAssertTrue(try flashLayers(view).isEmpty)
        view.runtime.set("late", .bool(true))
        view.updateNow()
        drainReveal(view)
        XCTAssertNil(view.pendingReveal)
        XCTAssertTrue(try flashLayers(view).isEmpty, "the replaced reveal never runs")
    }

    func testScreenRevealsItsFocusOnAppear() throws {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.reveal") { args, call in
            (call.origin as? LoomView)?.revealWhenReady(id: args[0].text, flash: args.count > 1 ? args[1].isTruthy : true)
        }
        let source = "import ui\nstate focus = \"\"\n" + lateCards() + "\non appear() { if focus != \"\" { ui.reveal(focus, false) } }"
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: doc, context: context, initialState: ["focus": .string("late")], frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.trust = .app
        let window = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        XCTAssertTrue(view.handle("appear"))
        XCTAssertEqual(view.pendingReveal?.id, "late")
        view.runtime.set("late", .bool(true))
        view.updateNow()
        drainReveal(view)
        XCTAssertNil(view.pendingReveal)
        XCTAssertGreaterThan(try XCTUnwrap(view.firstScroll()).scrollOffset.y, 0)
    }
}
