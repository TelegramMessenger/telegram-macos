import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
@testable import LoomTelegram

final class RevealTests: WindowTestCase {
    private func makeView(_ source: String, height: CGFloat = 300, native: Bool = false) throws -> LoomView {
        let view = try testView(source, 400, height)
        view.hostedViewsFollowScroll = native
        return mountTestView(view, windows: &windows, offscreen: .orderedFront)
    }
    private func cards(_ count: Int = 40, late: Bool = false) -> String {
        var rows = ""
        for i in 0..<count {
            if i > 0 { rows += "RowSeparator()\n" }
            switch late ? 0 : i % 3 {
            case 0: rows += "Row(id: \"r\(i)\") { RowTitle(text: \"Row \(i)\"); Spacer() }\n"
            case 1: rows += "SwitchRow(title: \"Row \(i)\", on: true, id: \"r\(i)\")\n"
            default: rows += "SelectorRow(title: \"Row \(i)\", value: \"v\", id: \"r\(i)\")\n"
            }
        }
        if late {
            return "state late = false\nScreen { SectionGap(); Card { \(rows) if late { RowSeparator(); Row(id: \"late\") { RowTitle(text: \"Late\"); Spacer() } } } }"
        }
        return "Screen { SectionGap(); Card { \(rows) } }"
    }
    private func advanceReveal(_ view: LoomView) {
        view.rustPage?.sync(.motion); view.rustPage?.flushPendingSync()
    }
    private func revealPage(_ view: LoomView) throws -> LoomRustPage { try XCTUnwrap(view.rustPage) }

    private func flashLayers(_ view: LoomView) throws -> [CALayer] {
        func collect(_ l: CALayer) -> [CALayer] {
            (l.name == LoomRevealMotion.flashName ? [l] : []) + (l.sublayers ?? []).flatMap(collect)
        }
        return collect(try XCTUnwrap(view.layer))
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
        let curve = LoomRevealCurveMath.far
        XCTAssertEqual(curve.progress(0), 0)
        XCTAssertEqual(curve.progress(1), 1)
        var point = [Float](repeating: 0, count: 2)
        LoomRevealMotion.far.function.getControlPoint(at: 1, values: &point)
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
        let scroll = try XCTUnwrap(view.firstScroll()), page = try revealPage(view)
        let frame = try XCTUnwrap(page.revealLocation("r20")).frame
        XCTAssertEqual(frame.height, 41, "the row and the divider under it, as TableView's row rect")
        XCTAssertEqual(frame.y, (300 - 41) / 2, accuracy: 1)
        XCTAssertGreaterThan(scroll.scrollOffset.y, 0)
        XCTAssertFalse(page.scrollingToRow)
    }
    private func revealAnimations(_ page: LoomRustPage) -> [LoomRustPage.RevealMotion] {
        guard let motions = page.revealMotions() else { XCTFail("No motion data from the displayed page"); return [] }
        return motions
    }

    func testNearRevealSpringsFromTheCurrentOffset() throws {
        let view = try makeView(cards())
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertTrue(view.reveal(id: "r6", flash: false))
        let animation = try XCTUnwrap(revealAnimations(try revealPage(view)).first), target = animation.target
        XCTAssertGreaterThan(target, 0)
        XCTAssertEqual(animation.from, 0)
        XCTAssertGreaterThan(animation.springDuration, 0)
        XCTAssertEqual(animation.target - animation.residual, animation.from, "an additive residual, so updates during the reveal never snap it")
        XCTAssertEqual(animation.residual, target)
        XCTAssertEqual(animation.endResidual, 0)
        XCTAssertEqual(animation.springDuration / animation.duration, 0.5 / 0.35, accuracy: 0.0001)
        finishReveal(view)
        XCTAssertEqual(scroll.scrollOffset.y, target)
    }

    func testFarRevealStartsOneViewportAwayAndFlashesWhenItEnds() throws {
        let view = try makeView(cards())
        let scroll = try XCTUnwrap(view.firstScroll())
        let beforeReveal = CACurrentMediaTime()
        XCTAssertTrue(view.reveal(id: "r35"))
        let afterReveal = CACurrentMediaTime()
        let animation = try XCTUnwrap(revealAnimations(try revealPage(view)).first), target = animation.target
        XCTAssertEqual(animation.from, target - 300)
        XCTAssertEqual(animation.springDuration, 0)
        XCTAssertEqual(animation.duration, 0.35)
        XCTAssertEqual(animation.target - animation.residual, animation.from)
        XCTAssertEqual(animation.residual, 300)
        let flash = try XCTUnwrap(try flashLayers(view).first)
        let opacity = try XCTUnwrap(flash.animation(forKey: "opacity"))
        let lo = flash.convertTime(beforeReveal, from: nil) + 0.35 - 0.001
        let hi = flash.convertTime(afterReveal, from: nil) + 0.35 + 0.001
        XCTAssertGreaterThanOrEqual(opacity.beginTime, lo, "after a far jump the flash starts when the scroll ends, as TableView's completion runs it")
        XCTAssertLessThanOrEqual(opacity.beginTime, hi, "after a far jump the flash starts when the scroll ends, as TableView's completion runs it")
        finishReveal(view)
        XCTAssertEqual(scroll.scrollOffset.y, target)
    }

    func testFocusPulseAnimatesTheExistingLoomLayerWithoutScrolling() throws {
        let view = try makeView("""
            Screen {
                Rect().frame(width: 100, height: 40).background("accent").opacity(0).id("focus")
                Rect().frame(height: 600)
            }
            """)
        let scroll = try XCTUnwrap(view.firstScroll())
        let layer = try XCTUnwrap(view.attachmentLayer(id: "focus"))
        let start = CACurrentMediaTime()
        view.pulseFocus(id: "focus", since: start)
        let pulse = try XCTUnwrap(layer.animation(forKey: LoomRevealMotion.flashName) as? CASpringAnimation)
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
        XCTAssertNil(try revealPage(view).pendingRevealFlash)
    }

    func testUserScrollCancelsTheReveal() throws {
        let view = try makeView(cards())
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertTrue(view.reveal(id: "r30", flash: false))
        let page = try revealPage(view)
        XCTAssertFalse(revealAnimations(page).isEmpty)
        view.scroll(scroll, by: -40)
        XCTAssertNil(revealAnimations(page).first?.from)
        XCTAssertTrue(revealAnimations(page).isEmpty, "a user scroll freezes the content where it is shown")
        XCTAssertTrue(view.reveal(id: "r10", flash: false))
        XCTAssertTrue(view.reveal(id: "r35", flash: false))
        XCTAssertEqual(revealAnimations(page).count, 1, "a far reveal replaces the running one")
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
        let page = try revealPage(view)
        let until = Date().addingTimeInterval(5)
        while try revealAnimations(page).first?.from != nil || !flashLayers(view).isEmpty, Date() < until {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
            advanceReveal(view)
        }
        XCTAssertNil(revealAnimations(page).first?.from)
        XCTAssertTrue(revealAnimations(page).isEmpty)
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
        view.setAndUpdate("show", .bool(false))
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
        view.rustPage?.flushPendingSync()
        waitUntil({ !view.pendingRevealScheduled }, file: file, line: line)
        drainMainQueue(file: file, line: line)
    }
    private func assertReveal(_ view: LoomView, _ handler: String, _ arguments: [Value], settle: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(view.handle(handler, arguments), file: file, line: line)
        drainReveal(view, file: file, line: line)
        if settle { finishReveal(view) }
    }

    @discardableResult private func finishReveal(_ view: LoomView) -> [LoomRustPage.RevealMotion]? {
        guard let page = view.rustPage, page.isLive else { XCTFail("No active page"); return nil }
        let motions = page.revealMotions()
        let end = (page.clock?() ?? Date().timeIntervalSince1970) + LoomRevealMotion.duration
        page.clock = { end.nextUp }
        advanceReveal(view)
        return motions
    }
    private func lazyRows(_ count: Int, overriding: [Int: Double] = [:]) -> Value {
        let heights: [Int: Double] = [1: 52, 7: 50, 8: 48, 249: 60, 250: 52]
        return .list((0..<count).map { .record(["id": .int($0), "height": .double(overriding[$0] ?? heights[$0] ?? 40)]) })
    }
    private func lazyView(count: Int = 400, topInset: CGFloat = 0, bottomInset: CGFloat = 0, native: Bool = false, heights: [Int: Double] = [:], margin: Int? = nil) throws -> LoomView {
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
        \(margin.map { "meta lazyMargin = \($0)" } ?? "")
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
        return mountTestView(view, windows: &windows, offscreen: .orderedFront)
    }
    private func lazyScroll(count: Int = 400, topInset: CGFloat = 0, bottomInset: CGFloat = 0, native: Bool = false,
                            heights: [Int: Double] = [:], file: StaticString = #filePath, line: UInt = #line) throws -> (LoomView, Element) {
        let view = try lazyView(count: count, topInset: topInset, bottomInset: bottomInset, native: native, heights: heights)
        return (view, try XCTUnwrap(view.firstScroll(), file: file, line: line))
    }

    private func legacyMinimalOffset(rowMinY: CGFloat, rowHeight: CGFloat, edge: String, in scroll: Element, previousHeight: CGFloat = 0, tableBottomInset: CGFloat = 0, currentOffset: CGFloat? = nil) -> CGFloat {
        let topInset = scroll.contentInsetTop, contentBottomInset = scroll.contentInsetBottom
        let clipHeight = scroll.frame.height
        let height = max(0, clipHeight - contentBottomInset)
        let tableHeight = scroll.contentSize.height - topInset - contentBottomInset
        let documentHeight = max(tableHeight, clipHeight)
        var rowRect = CGRect(x: 0, y: round(rowMinY), width: scroll.frame.width, height: rowHeight)
        let bottom = edge == "bottom"
        if bottom { rowRect.origin.y -= (height - rowRect.height) - tableBottomInset }
        let relativeInset = bottom ? previousHeight : -previousHeight, addition = bottom ? 0 : -topInset
        rowRect.origin.y = round(min(max(rowRect.minY + relativeInset, -topInset), documentHeight - height))
        rowRect.origin.y = min(rowRect.origin.y, documentHeight - clipHeight + contentBottomInset)
        if let currentOffset, currentOffset - topInset == rowRect.minY { return currentOffset }
        let clipOrigin = max(rowRect.minY + addition, -topInset)
        let maxOffset = max(0, tableHeight + topInset + contentBottomInset - clipHeight)
        return min(clipOrigin + topInset, maxOffset)
    }

    func testMinimalRevealDoesNotScrollAVisibleLazyRowForEitherEdge() throws {
        let (view, scroll) = try lazyScroll()
        view.scroll(scroll, toOffset: 70, animated: false)
        let row = try XCTUnwrap(view.element(id: "r5"))
        XCTAssertTrue(view.absoluteFrame(scroll).contains(view.absoluteFrame(row)))
        for edge in ["top", "bottom"] {
            assertReveal(view, "showRow", [.string("r5"), .string(edge)])
            XCTAssertNil(view.pendingReveal)
            XCTAssertEqual(scroll.scrollOffset.y, 70)
            XCTAssertTrue(revealAnimations(try revealPage(view)).isEmpty)
        }
    }

    func testMinimalRevealRejectsAnInvalidEdge() throws {
        let (view, scroll) = try lazyScroll()
        assertReveal(view, "showRow", [.string("r250"), .string("center")])
        XCTAssertNil(view.pendingReveal)
        XCTAssertNil(view.element(id: "r250"))
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        XCTAssertTrue(revealAnimations(try revealPage(view)).isEmpty)
    }

    func testMinimalRevealTopEdgePagesDownToTheRowBelow() throws {
        let (view, scroll) = try lazyScroll()
        view.scroll(scroll, toOffset: 30, animated: false)
        let row = try XCTUnwrap(view.element(id: "r8"))
        XCTAssertGreaterThan(view.absoluteFrame(row).minY, view.absoluteFrame(scroll).maxY)
        assertReveal(view, "showRow", [.string("r8"), .string("top")])
        let motions = finishReveal(view)
        let expected = legacyMinimalOffset(rowMinY: 342, rowHeight: 48, edge: "top", in: scroll)
        XCTAssertEqual(scroll.scrollOffset.y, expected)
        XCTAssertEqual(try XCTUnwrap(view.frame(ofElement: row.style.id)).minY, view.absoluteFrame(scroll).minY)
        XCTAssertEqual(motions?.first?.from, expected - scroll.frame.height)
        let animation = try XCTUnwrap(motions?.first)
        XCTAssertEqual(animation.springDuration, 0)
        XCTAssertEqual(animation.duration, 0.35)
    }

    func testMinimalRevealBottomEdgePagesUpToTheRowAbove() throws {
        let (view, scroll) = try lazyScroll(native: true)
        view.scroll(scroll, toOffset: 400, animated: false)
        let row = try XCTUnwrap(view.element(id: "r8"))
        XCTAssertLessThan(view.absoluteFrame(row).maxY, view.absoluteFrame(scroll).minY)
        assertReveal(view, "showRow", [.string("r8"), .string("bottom")], settle: true)
        let expected = legacyMinimalOffset(rowMinY: 342, rowHeight: 48, edge: "bottom", in: scroll)
        XCTAssertEqual(scroll.scrollOffset.y, expected)
        XCTAssertEqual(try XCTUnwrap(view.frame(ofElement: row.style.id)).maxY, view.absoluteFrame(scroll).maxY)
    }

    func testMinimalRevealDownWrapKeepsTheTopEdge() throws {
        let (view, scroll) = try lazyScroll()
        view.scroll(scroll, toOffset: scroll.maxScrollOffset, animated: false)
        XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset)
        let offsetBeforeWrap = scroll.scrollOffset.y
        var notified = false
        view.onScroll = { if $0.scrollOffset.y != offsetBeforeWrap { notified = true } }
        assertReveal(view, "showRow", [.string("r0"), .string("top")], settle: true)
        XCTAssertTrue(notified)
        let row = try XCTUnwrap(view.element(id: "r0"))
        XCTAssertEqual(scroll.scrollOffset.y, legacyMinimalOffset(rowMinY: 0, rowHeight: 40, edge: "top", in: scroll))
        XCTAssertEqual(view.absoluteFrame(row).minY, view.absoluteFrame(scroll).minY)
    }

    func testMinimalRevealTopInsetWrapJumpsAndStopsAnyRunningReveal() throws {
        for inFlight in [false, true] {
            let (view, scroll) = try lazyScroll(topInset: 25.25)
            let page = try revealPage(view)
            if inFlight {
                assertReveal(view, "showRow", [.string("r399"), .string("bottom")])
                XCTAssertFalse(revealAnimations(page).isEmpty)
            } else {
                view.scroll(scroll, toOffset: scroll.maxScrollOffset, animated: false)
            }
            let expected = legacyMinimalOffset(rowMinY: 0, rowHeight: 40, edge: "top", in: scroll, previousHeight: 40, currentOffset: scroll.scrollOffset.y)
            assertReveal(view, "showHighlight", [.string("r0"), .string("top"), .string("r399")])
            XCTAssertEqual(scroll.scrollOffset.y, expected)
            XCTAssertEqual(expected, 0)
            XCTAssertNil(revealAnimations(page).first?.from)
            XCTAssertFalse(revealAnimations(page).contains { $0.residual != 0 })
            XCTAssertTrue(revealAnimations(page).isEmpty)
        }
    }

    func testMinimalRevealUpWrapKeepsTheBottomEdge() throws {
        let (view, scroll) = try lazyScroll()
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        var notified = false
        view.onScroll = { if $0.scrollOffset.y != 0 { notified = true } }
        assertReveal(view, "showRow", [.string("r399"), .string("bottom")], settle: true)
        XCTAssertTrue(notified)
        let row = try XCTUnwrap(view.element(id: "r399"))
        XCTAssertEqual(scroll.scrollOffset.y, legacyMinimalOffset(rowMinY: scroll.contentSize.height - 40, rowHeight: 40, edge: "bottom", in: scroll))
        XCTAssertEqual(view.absoluteFrame(row).maxY, view.absoluteFrame(scroll).maxY)
    }

    func testMinimalRevealTopEdgeLeavesThePreviousRowsHeightAbove() throws {
        let (view, scroll) = try lazyScroll()
        XCTAssertEqual(try XCTUnwrap(view.element(id: "r7")).frame.height, 50)
        assertReveal(view, "showHighlight", [.string("r8"), .string("top"), .string("r7")])
        let row = try XCTUnwrap(view.element(id: "r8"))
        let motions = finishReveal(view)
        let expected = legacyMinimalOffset(rowMinY: 342, rowHeight: 48, edge: "top", in: scroll, previousHeight: 50)
        XCTAssertEqual(scroll.scrollOffset.y, expected)
        XCTAssertEqual(try XCTUnwrap(view.frame(ofElement: row.style.id)).minY, view.absoluteFrame(scroll).minY + 50)
        XCTAssertEqual(motions?.first?.from, 0)
        let spring = try XCTUnwrap(motions?.first)
        XCTAssertGreaterThan(spring.springDuration, 0)
        XCTAssertEqual(spring.duration, 0.35, accuracy: 0.0001)
    }

    func testMinimalRevealBottomEdgeLeavesThePreviousRowsHeightBelow() throws {
        let (view, scroll) = try lazyScroll()
        view.scroll(scroll, toOffset: 400, animated: false)
        XCTAssertEqual(try XCTUnwrap(view.element(id: "r9")).frame.height, 40)
        assertReveal(view, "showHighlight", [.string("r8"), .string("bottom"), .string("r9")], settle: true)
        let row = try XCTUnwrap(view.element(id: "r8"))
        let expected = legacyMinimalOffset(rowMinY: 342, rowHeight: 48, edge: "bottom", in: scroll, previousHeight: 40)
        XCTAssertEqual(scroll.scrollOffset.y, expected)
        XCTAssertEqual(view.absoluteFrame(row).maxY, view.absoluteFrame(scroll).maxY - 40)
    }

    func testMinimalRevealMeasuresAnUnrealizedPreviousRow() throws {
        let (view, scroll) = try lazyScroll()
        XCTAssertNil(view.element(id: "r250"))
        assertReveal(view, "showHighlight", [.string("r8"), .string("top"), .string("r250")], settle: true)
        XCTAssertEqual(scroll.scrollOffset.y, legacyMinimalOffset(rowMinY: 342, rowHeight: 48, edge: "top", in: scroll, previousHeight: 52))
    }

    func testMinimalRevealRoundsFractionalRowsBeforeApplyingEitherEdge() throws {
        let heights = [0: 40.375, 7: 50.25, 8: 48.625, 9: 40.125]
        let cases: [(String, CGFloat, String, CGFloat)] = [("top", 0, "r7", 50.25), ("bottom", 400, "r9", 40.125)]
        for (edge, start, previous, previousHeight) in cases {
            let (view, scroll) = try lazyScroll(heights: heights)
            view.scroll(scroll, toOffset: start, animated: false)
            let row = try XCTUnwrap(view.element(id: "r8"))
            XCTAssertEqual(view.absoluteFrame(row).minY - view.absoluteFrame(scroll).minY + start, 342.625)
            XCTAssertEqual(row.frame.height, 48.625)
            assertReveal(view, "showHighlight", [.string("r8"), .string(edge), .string(previous)], settle: true)
            let expected = legacyMinimalOffset(rowMinY: 342.625, rowHeight: 48.625, edge: edge, in: scroll, previousHeight: previousHeight, currentOffset: start)
            XCTAssertEqual(scroll.scrollOffset.y, expected, edge)
        }
    }

    func testMinimalRevealUsesTheClipHeightForAShortDocument() throws {
        let (view, scroll) = try lazyScroll(count: 6, topInset: 45, bottomInset: 45)
        assertReveal(view, "showRow", [.string("r5"), .string("bottom")], settle: true)
        let expected = legacyMinimalOffset(rowMinY: 212, rowHeight: 40, edge: "bottom", in: scroll, currentOffset: 0)
        XCTAssertEqual(expected, 42)
        XCTAssertEqual(scroll.scrollOffset.y, expected)
    }

    func testMinimalRevealClampsBothEnds() throws {
        let (view, scroll) = try lazyScroll()
        let end = scroll.maxScrollOffset
        assertReveal(view, "showRow", [.string("r399"), .string("top")], settle: true)
        XCTAssertEqual(scroll.scrollOffset.y, legacyMinimalOffset(rowMinY: scroll.contentSize.height - 40, rowHeight: 40, edge: "top", in: scroll))
        XCTAssertEqual(scroll.scrollOffset.y, end)
        assertReveal(view, "showRow", [.string("r0"), .string("bottom")], settle: true)
        XCTAssertEqual(scroll.scrollOffset.y, legacyMinimalOffset(rowMinY: 0, rowHeight: 40, edge: "bottom", in: scroll))
        XCTAssertEqual(scroll.scrollOffset.y, 0)
    }

    func testMinimalRevealBottomInsetCanCoverAnOtherwiseVisibleRow() throws {
        let (view, scroll) = try lazyScroll(topInset: 25.25, bottomInset: 30.5)
        let row = try XCTUnwrap(view.element(id: "r5"))
        let viewport = view.absoluteFrame(scroll)
        XCTAssertTrue(viewport.contains(view.absoluteFrame(row)))
        XCTAssertGreaterThan(view.absoluteFrame(row).maxY, viewport.maxY - scroll.contentInsetBottom)
        assertReveal(view, "showRow", [.string("r5"), .string("bottom")], settle: true)
        XCTAssertEqual(scroll.scrollOffset.y, legacyMinimalOffset(rowMinY: 212, rowHeight: 40, edge: "bottom", in: scroll))
    }

    func testMinimalRevealTopEdgeAppliesTheTopInset() throws {
        let (view, scroll) = try lazyScroll(topInset: 25.25, bottomInset: 30.5)
        assertReveal(view, "showRow", [.string("r8"), .string("top")], settle: true)
        let row = try XCTUnwrap(view.element(id: "r8"))
        XCTAssertEqual(scroll.scrollOffset.y, legacyMinimalOffset(rowMinY: 342, rowHeight: 48, edge: "top", in: scroll))
        XCTAssertEqual(view.absoluteFrame(row).minY, view.absoluteFrame(scroll).minY + scroll.contentInsetTop)
    }

    func testMinimalRevealRealizesAndAlignsAFarLazyRowAfterMeasuringItsNeighbor() throws {
        let (view, scroll) = try lazyScroll()
        XCTAssertNil(view.element(id: "r249"))
        XCTAssertNil(view.element(id: "r250"))
        assertReveal(view, "showRow", [.string("r250"), .string("top")])
        XCTAssertNil(view.pendingReveal)
        XCTAssertEqual(try XCTUnwrap(view.element(id: "r249")).frame.height, 60)
        let row = try XCTUnwrap(view.element(id: "r250"))
        let motions = finishReveal(view)
        let expected = legacyMinimalOffset(rowMinY: 250 * 40 + 12 + 10 + 8 + 20, rowHeight: 52, edge: "top", in: scroll)
        XCTAssertEqual(scroll.scrollOffset.y, expected)
        XCTAssertEqual(try XCTUnwrap(view.frame(ofElement: row.style.id)).minY, view.absoluteFrame(scroll).minY)
        XCTAssertEqual(motions?.first?.from, expected - scroll.frame.height)
    }

    func testMinimalRevealChoosesItsAnimationAfterMeasuringRowsInTheSettle() throws {
        let cases: [(neighborHeight: Double, row: Int, near: Bool)] = [(140, 14, false), (1, 16, true)]
        for (neighborHeight, id, near) in cases {
            let view = try lazyView(heights: [12: neighborHeight], margin: 0)
            let scroll = try XCTUnwrap(view.firstScroll())
            view.scroll(scroll, toOffset: 100, animated: false)
            XCTAssertNil(view.element(id: "r12"))
            let estimatedY = CGFloat(id * 40 + 30)
            let estimatedOffset = legacyMinimalOffset(rowMinY: estimatedY, rowHeight: 40, edge: "bottom", in: scroll)
            XCTAssertEqual(abs(estimatedOffset - 100) <= scroll.frame.height, !near)
            assertReveal(view, "showRow", [.string("r\(id)"), .string("bottom")])
            XCTAssertEqual(try XCTUnwrap(view.element(id: "r12")).frame.height, CGFloat(neighborHeight))
            let motions = finishReveal(view)
            let expected = legacyMinimalOffset(rowMinY: estimatedY + CGFloat(neighborHeight) - 40, rowHeight: 40, edge: "bottom", in: scroll)
            XCTAssertEqual(scroll.scrollOffset.y, expected)
            let animation = try XCTUnwrap(motions?.first)
            XCTAssertEqual(animation.springDuration > 0, near)
            XCTAssertEqual(motions?.first?.from, near ? 100 : expected - scroll.frame.height)
        }
    }

    func testMinimalRevealWaitsForLateLazyRows() throws {
        for native in [false, true] {
            let (view, scroll) = try lazyScroll(count: 40, native: native)
            assertReveal(view, "showRow", [.string("r250"), .string("bottom")])
            XCTAssertEqual(view.pendingReveal?.id, "r250")
            XCTAssertEqual(scroll.scrollOffset.y, 0)
            for _ in 0..<3 {
                view.updateNow()
                XCTAssertFalse(view.pendingRevealScheduled)
            }
            view.setAndUpdate("items", lazyRows(400))
            XCTAssertEqual(scroll.scrollOffset.y, 0)
            drainReveal(view)
            XCTAssertNil(view.pendingReveal)
            finishReveal(view)
            let row = try XCTUnwrap(view.element(id: "r250"))
            XCTAssertEqual(scroll.scrollOffset.y, legacyMinimalOffset(rowMinY: 250 * 40 + 12 + 10 + 8 + 20, rowHeight: 52, edge: "bottom", in: scroll))
            XCTAssertEqual(view.absoluteFrame(row).maxY, view.absoluteFrame(scroll).maxY)
        }
    }

    func testMinimalRevealFinishesPlacementAfterTheLazyScroll() throws {
        let (view, scroll) = try lazyScroll(count: 40, native: true)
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

        view.setAndUpdate("items", lazyRows(400))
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
            let (view, scroll) = try lazyScroll(count: 60, native: native)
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
        let (view, scroll) = try lazyScroll(count: 40)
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
        let (view, scroll) = try lazyScroll(count: 40)
        assertReveal(view, "showRow", [.string("r250"), .string("bottom")])
        XCTAssertEqual(view.pendingReveal?.id, "r250")
        view.setAndUpdate("items", lazyRows(40, overriding: [1: 60]))
        XCTAssertNil(view.pendingReveal)
        view.setAndUpdate("items", lazyRows(400))
        drainReveal(view)
        XCTAssertNil(view.element(id: "r250"))
        XCTAssertEqual(scroll.scrollOffset.y, 0)
    }

    func testUserScrollStopsAMinimalRevealAndDropsTheWaitingRequest() throws {
        for native in [false, true] {
            let (view, scroll) = try lazyScroll(count: 60, native: native)
            let page = try revealPage(view)
            XCTAssertTrue(view.handle("showRow", [.string("r50"), .string("top")]))
            let interrupted = expectation(description: "User scroll interrupts the queued reveal")
            DispatchQueue.main.async {
                XCTAssertFalse(self.revealAnimations(page).isEmpty)
                view.revealMinimalWhenReady(id: "r250", edge: "bottom")
                XCTAssertEqual(view.pendingReveal?.id, "r250")
                view.scrollByUser(scroll, by: -40)
                XCTAssertNil(view.pendingReveal)
                XCTAssertNil(self.revealAnimations(page).first?.from)
                XCTAssertTrue(self.revealAnimations(page).isEmpty)
                interrupted.fulfill()
            }
            wait(for: [interrupted], timeout: 5)
            view.setAndUpdate("items", lazyRows(400))
            drainReveal(view)
            XCTAssertNil(view.pendingReveal)
            XCTAssertNil(revealAnimations(page).first?.from)
            XCTAssertTrue(revealAnimations(page).isEmpty)
            XCTAssertNil(view.element(id: "r250"))
        }
    }

    func testWaitingCenteredRevealIsSupersededByMinimalReveal() throws {
        let (view, scroll) = try lazyScroll(count: 8)
        XCTAssertTrue(view.handle("centerRow", [.string("r8")]))
        XCTAssertEqual(view.pendingReveal?.id, "r8")
        assertReveal(view, "showRow", [.string("r7"), .string("top")])
        waitUntil { self.advanceReveal(view); return view.rustPage?.revealMotions()?.isEmpty == true }
        let expected = legacyMinimalOffset(rowMinY: 292, rowHeight: 50, edge: "top", in: scroll)
        XCTAssertEqual(scroll.scrollOffset.y, expected)
        view.setAndUpdate("items", lazyRows(400))
        drainReveal(view)
        XCTAssertNotNil(view.element(id: "r8"))
        XCTAssertNil(view.pendingReveal)
        XCTAssertEqual(scroll.scrollOffset.y, expected)
    }

    func testDirectRevealSupersedesAWaitingMinimalReveal() throws {
        let (view, scroll) = try lazyScroll(count: 40)
        assertReveal(view, "showRow", [.string("r250"), .string("top")])
        XCTAssertEqual(view.pendingReveal?.id, "r250")
        XCTAssertTrue(view.reveal(id: "r8", animated: false, flash: false))
        XCTAssertNil(view.pendingReveal)
        let target = scroll.scrollOffset.y
        view.setAndUpdate("items", lazyRows(400))
        drainReveal(view)
        XCTAssertEqual(scroll.scrollOffset.y, target)
    }

    func testMinimalRevealKeyRepeatEndsAtTheLastLegacyTarget() throws {
        let (view, scroll) = try lazyScroll()
        for id in [8, 16, 24] {
            assertReveal(view, "showRow", [.string("r\(id)"), .string("top")])
        }
        waitUntil { self.advanceReveal(view); return view.rustPage?.revealMotions()?.isEmpty == true }
        let expected = legacyMinimalOffset(rowMinY: 24 * 40 + 30, rowHeight: 40, edge: "top", in: scroll)
        XCTAssertEqual(scroll.scrollOffset.y, expected)
    }

    func testMinimalRevealDoesNotFlashOrChangeFocus() throws {
        let view = try lazyView()
        let window = try XCTUnwrap(view.window)
        XCTAssertTrue(window.makeFirstResponder(view))
        assertReveal(view, "showRow", [.string("r250"), .string("top")])
        XCTAssertNotNil(view.element(id: "r250"))
        XCTAssertTrue(try flashLayers(view).isEmpty)
        XCTAssertNil(try revealPage(view).pendingRevealFlash)
        XCTAssertNil(view.focusRing.superlayer)
        XCTAssertNil(view.focused)
        XCTAssertTrue(window.firstResponder === view)
    }

    func testClassicRevealStillCentersALazyRow() throws {
        let (view, scroll) = try lazyScroll()
        let row = try XCTUnwrap(view.element(id: "r8"))
        assertReveal(view, "centerRow", [.string("r8")], settle: true)
        XCTAssertEqual(scroll.scrollOffset.y, 342 - (300 - 48) / 2)
        XCTAssertEqual(try XCTUnwrap(view.frame(ofElement: row.style.id)).midY, view.absoluteFrame(scroll).midY)
    }

    func testPendingRevealWaitsUntilTheRowExists() throws {
        let view = try makeView(cards(late: true))
        let scroll = try XCTUnwrap(view.firstScroll())
        view.revealWhenReady(id: "late", flash: false)
        drainReveal(view)
        XCTAssertNotNil(view.pendingReveal)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        view.setAndUpdate("late", .bool(true))
        XCTAssertEqual(scroll.scrollOffset.y, 0, "the reveal runs on the next run-loop turn, after the update")
        drainReveal(view)
        XCTAssertNil(view.pendingReveal)
        XCTAssertGreaterThan(scroll.scrollOffset.y, 0)
        XCTAssertFalse(revealAnimations(try revealPage(view)).isEmpty)
    }

    func testPresentRowIsRevealedOnTheNextTurnAndOnlyOnce() throws {
        let view = try makeView(cards())
        let scroll = try XCTUnwrap(view.firstScroll())
        view.revealWhenReady(id: "r30")
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        let next = expectation(description: "reveal on next turn")
        DispatchQueue.main.async {
            XCTAssertFalse(view.pendingRevealScheduled)
            XCTAssertNil(view.pendingReveal)
            XCTAssertGreaterThan(scroll.scrollOffset.y, 0)
            XCTAssertEqual(try? self.flashLayers(view).count, 1)
            next.fulfill()
        }
        wait(for: [next], timeout: 5)
        let target = scroll.scrollOffset.y
        view.scroll(scroll, by: -100)
        let scrolled = scroll.scrollOffset.y
        XCTAssertLessThan(scrolled, target, "the user scroll starts from where the content is shown")
        view.updateNow()
        drainReveal(view)
        XCTAssertEqual(scroll.scrollOffset.y, scrolled, "a finished reveal does not run again on later updates")
    }

    func testNewPendingRevealReplacesTheOld() throws {
        let view = try makeView(cards(late: true))
        view.revealWhenReady(id: "late")
        view.revealWhenReady(id: "r30", flash: false)
        drainReveal(view)
        XCTAssertNil(view.pendingReveal)
        XCTAssertTrue(try flashLayers(view).isEmpty)
        view.setAndUpdate("late", .bool(true))
        drainReveal(view)
        XCTAssertNil(view.pendingReveal)
        XCTAssertTrue(try flashLayers(view).isEmpty, "the replaced reveal never runs")
    }

    func testScreenRevealsItsFocusOnAppear() throws {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.reveal") { args, call in
            (call.origin as? LoomView)?.revealWhenReady(id: args[0].text, flash: args.count > 1 ? args[1].isTruthy : true)
        }
        let source = "import ui\nstate focus = \"\"\n" + cards(late: true) + "\non appear() { if focus != \"\" { ui.reveal(focus, false) } }"
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: doc, context: context, initialState: ["focus": .string("late")], frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.trust = .app
        _ = mountTestView(view, windows: &windows, offscreen: .hidden)
        XCTAssertTrue(view.handle("appear"))
        XCTAssertEqual(view.pendingReveal?.id, "late")
        view.setAndUpdate("late", .bool(true))
        drainReveal(view)
        XCTAssertNil(view.pendingReveal)
        XCTAssertGreaterThan(try XCTUnwrap(view.firstScroll()).scrollOffset.y, 0)
    }
}
