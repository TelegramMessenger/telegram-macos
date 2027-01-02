import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class LoadingStateTests: WindowTestCase {
    func makeView(_ source: String, size: CGSize = CGSize(width: 400, height: 600)) throws -> any LoomPageView {
        let view = try drawnTestView(source, size.width, size.height)
        view.updateNow()
        return view
    }

    func elements(_ view: any LoomPageView, _ kind: NodeKind) -> [Element] {
        view.elements(where: { $0.kind == kind }, limit: .max)
    }

    func spinnerLayer(_ view: any LoomPageView) -> CALayer? {
        elements(view, .spinner).first.flatMap { view.attachmentLayer(for: $0) }
    }

    func alpha(_ image: CGImage, _ x: Int, _ y: Int) -> Int {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return Int(bytes[(y * w + x) * 4 + 3])
    }

    func testSpinnerFramesFollowTheFinRampClockwise() throws {
        let view = try makeView("VStack { Spinner().color(\"#000000\"); Spinner().color(\"#000000\") }")
        let runs = try elements(view, .spinner).map { try XCTUnwrap((view.attachmentLayer(for: $0)?.animation(forKey: "spin") as? CAKeyframeAnimation)?.values as? [CGImage]) }
        let frames = try XCTUnwrap(runs.first)
        XCTAssertEqual(frames.count, 12)
        XCTAssertTrue(runs.last?.first === frames[0])
        XCTAssertEqual(frames[0].width, 40)
        XCTAssertGreaterThan(alpha(frames[0], 20, 33), 250)
        XCTAssertEqual(Double(alpha(frames[0], 20, 7)), 255 * pow(0.85, 6), accuracy: 4)
        XCTAssertGreaterThan(alpha(frames[1], 13, 31), 240)
        XCTAssertLessThan(alpha(frames[1], 20, 33), 230)
    }

    func testSpinnerAnimatesInTheRenderServer() throws {
        let view = try makeView("VStack { Spinner().padding(bottom: 2) }")
        let layer = try XCTUnwrap(spinnerLayer(view))
        XCTAssertEqual(layer.bounds.size, CGSize(width: 20, height: 20))
        let element = try XCTUnwrap(elements(view, .spinner).first)
        XCTAssertEqual(element.frame.height, 22)
        XCTAssertEqual(layer.frame.midY, element.frame.minY + 10)
        let spin = try XCTUnwrap(layer.animation(forKey: "spin") as? CAKeyframeAnimation)
        XCTAssertEqual(spin.keyPath, "contents")
        XCTAssertEqual(spin.values?.count, 12)
        XCTAssertEqual(spin.keyTimes?.count, 13)
        XCTAssertEqual(spin.calculationMode, .discrete)
        XCTAssertEqual(spin.duration, 0.48, accuracy: 0.0001)
        XCTAssertEqual(spin.repeatCount, .infinity)
        XCTAssertTrue((layer.contents as CFTypeRef?) === (spin.values?.first as CFTypeRef?))
        XCTAssertNil(layer.sublayers)
    }

    func testThemeSwitchRecoloursAndKeepsThePhase() throws {
        let view = try makeView("VStack { Spinner() }")
        let before = try XCTUnwrap(spinnerLayer(view)?.animation(forKey: "spin"))
        let contents = spinnerLayer(view)?.contents as CFTypeRef?
        view.replaceTheme(.dark)
        let layer = try XCTUnwrap(spinnerLayer(view))
        let after = try XCTUnwrap(layer.animation(forKey: "spin"))
        XCTAssertEqual(after.beginTime, before.beginTime)
        XCTAssertFalse((layer.contents as CFTypeRef?) === contents)
    }

    func testRemovedSpinnerIsRecycledClean() throws {
        let view = try makeView("""
        state on = true
        VStack { if on { Spinner() } }
        """)
        let layer = try XCTUnwrap(spinnerLayer(view))
        _ = mountTestView(view, windows: &windows)
        view.pausesWhenInactive = true
        XCTAssertEqual(layer.speed, 0)
        view.setAndUpdate("on", .bool(false))
        XCTAssertEqual(layer.speed, 1)
        XCTAssertFalse(try XCTUnwrap(view as? LoomMacPageView).renderer.pausedLayers.contains(layer))
        XCTAssertNil(layer.superlayer)
        XCTAssertNil(layer.contents)
        XCTAssertNil(layer.animation(forKey: "spin"))
    }

    func testRowLoadingIsCentredAtTheTrailingInset() throws {
        let view = try makeView(uiFixture("loading-accessories"))
        let spinners = elements(view, .spinner)
        XCTAssertEqual(spinners.count, 2)
        let rows = elements(view, .hstack).filter { $0.style.minHeight != nil }
        XCTAssertEqual(rows.count, 2)
        for (spinner, row) in zip(spinners, rows) {
            let layer = try XCTUnwrap(view.attachmentLayer(for: spinner))
            let frame = try XCTUnwrap(view.attachmentLayer(for: spinner).map { $0.convert($0.bounds, to: view.layer) })
            let rowFrame = try XCTUnwrap(view.pageRect(id: row.style.id))
            XCTAssertEqual(layer.bounds.size, CGSize(width: 20, height: 20))
            XCTAssertEqual(frame.maxX, 400 - 20 - 14)
            XCTAssertEqual(frame.minY - rowFrame.minY, ((rowFrame.height - 20) / 2).rounded(.down))
        }
    }

    func testEmptyStateFillsTheRestOfTheViewportAndKeepsRowsAbove() throws {
        let view = try makeView("""
        state empty = true
        FillScreen {
            SectionGap()
            Card { Row(id: "search") { RowTitle(text: "Search") } }
            if empty { EmptyState(text: "Nothing found", header: "No results") } else { Card { for i in range(40) { Row(id: i) { RowTitle(text: "Row \\(i)") } } } }
        }
        """)
        let scroll = try firstElement(view, .scroll)
        let fill = try XCTUnwrap(scroll.layoutChildren.first { $0.style.maxHeight == .infinity })
        let search = try XCTUnwrap(elements(view, .text).first { $0.style.text == "Search" })
        func fillingChild() -> Element? { view.elements(where: { $0.node != scroll.node && $0.style.maxHeight == .infinity }, limit: 1).first }
        XCTAssertEqual(fillingChild()?.node, fill.node)
        XCTAssertEqual(fill.frame.minY, 20 + 41)
        XCTAssertEqual(fill.frame.maxY, 600)
        XCTAssertEqual(scroll.contentSize.height, 620)
        let texts = RenderedInspection.elements(in: fill, limit: .max) { $0.kind == .text }
        let body = try XCTUnwrap(texts.first { $0.style.text == "Nothing found" })
        let header = try XCTUnwrap(texts.first { $0.style.text == "No results" })
        XCTAssertTrue(body.layoutParent === fill)
        XCTAssertEqual(body.frame.minY - fill.frame.minY, ((fill.frame.height - body.frame.height) / 2).rounded(.down))
        XCTAssertEqual(header.frame.maxY, body.frame.minY)

        view.setAndUpdate("empty", .bool(false))
        XCTAssertEqual(elements(view, .text).first { $0.style.text == "Search" }?.node, search.node)
        XCTAssertGreaterThan(try XCTUnwrap(view.pageScroll).contentSize.height, 1000)
        XCTAssertNil(fillingChild())
    }

    func testLoadingStateCentresA35ptSpinner() throws {
        let view = try makeView("FillScreen { LoadingState() }")
        let spinner = try XCTUnwrap(elements(view, .spinner).first)
        let frame = try XCTUnwrap(view.attachmentLayer(for: spinner).map { $0.convert($0.bounds, to: view.layer) })
        XCTAssertEqual(frame, CGRect(x: 183, y: 283, width: 35, height: 35))
        XCTAssertEqual(view.pageScroll?.contentSize.height, 620)
        let whole = try makeView("FillScreen(bottom: 0) { LoadingState() }")
        XCTAssertEqual(whole.pageScroll?.contentSize.height, 600)
    }

    func testCheckFlipsToSpinnerInOneCommitWithoutAFade() throws {
        let view = try makeView("""
        state loading = false
        Screen { Card { Row(id: "en") { RowTitle(text: "English"); Spacer(); if loading { RowLoading() } else { RowCheck(on: true) } } } }
        """)
        let check = try XCTUnwrap(elements(view, .image).first.flatMap { view.attachmentLayer(for: $0) })
        view.setAndUpdate("loading", .bool(true))
        XCTAssertNil(check.superlayer)
        XCTAssertNil(check.animation(forKey: "retire"))
        let spinner = try XCTUnwrap(paintLayers(view, "en").first { $0.animation(forKey: "spin") != nil })
        XCTAssertNotNil(spinner.superlayer)
        XCTAssertNil(spinner.animation(forKey: "appear"))
        view.setAndUpdate("loading", .bool(false))
        XCTAssertNil(spinner.superlayer)
        XCTAssertNil(spinner.animation(forKey: "spin"))
        XCTAssertNotNil((elements(view, .image).first.flatMap { view.attachmentLayer(for: $0) })?.superlayer)
    }

    func testPickingAnotherCheckRowMovesTheCheckWithoutAFade() throws {
        let view = try makeView("""
        state picked = "a"
        Screen { Card { Row(id: "a") { RowTitle(text: "Default"); Spacer(); RowCheck(on: picked == "a") }; RowSeparator(); Row(id: "b") { RowTitle(text: "Note"); Spacer(); RowCheck(on: picked == "b") } } }
        """)
        view.structuralAnimation = 0.2
        func checks() -> [Element] { elements(view, .image).filter { view.attachmentLayer(for: $0) != nil } }
        let old = try XCTUnwrap(checks().first)
        let oldLayer = try XCTUnwrap(view.attachmentLayer(for: old))
        let oldFrame = try XCTUnwrap(view.attachmentLayer(for: old).map { $0.convert($0.bounds, to: view.layer) })
        let live = view.metrics.liveLayers
        view.setAndUpdate("picked", .string("b"))
        XCTAssertFalse(view.hasPendingUpdate)
        XCTAssertNil(view.attachmentLayer(for: old), "the old check goes in the same commit")
        XCTAssertNil(oldLayer.animation(forKey: "retire"))
        let now = try XCTUnwrap(checks().first)
        XCTAssertEqual(checks().count, 1)
        XCTAssertEqual(view.elements(where: { $0.kind == .image && !$0.style.hidden }).count, 1)
        XCTAssertFalse(now === old)
        let layer = try XCTUnwrap(view.attachmentLayer(for: now))
        XCTAssertNotNil(layer.superlayer)
        XCTAssertTrue(oldLayer.superlayer == nil || oldLayer === layer)
        XCTAssertNil(layer.animation(forKey: "appear"), "legacy sets nextView.isHidden without animating")
        let frame = try XCTUnwrap(view.attachmentLayer(for: now).map { $0.convert($0.bounds, to: view.layer) })
        XCTAssertEqual(frame.minX, oldFrame.minX)
        XCTAssertEqual(frame.size, oldFrame.size)
        XCTAssertEqual(frame.minY - oldFrame.minY, 41)
        XCTAssertEqual(view.metrics.liveLayers, live)
        var animated: [CALayer] = []
        func visit(_ l: CALayer) {
            if !(l.animationKeys() ?? []).isEmpty { animated.append(l) }
            l.sublayers?.forEach(visit)
        }
        visit(try XCTUnwrap(view.layer))
        XCTAssertTrue(animated.isEmpty)
    }

    func testLoadingRowCentresItsSpinner() throws {
        let view = try makeView("Screen { SectionGap(); Card { LoadingRow() } }")
        let spinner = try XCTUnwrap(elements(view, .spinner).first)
        let frame = try XCTUnwrap(view.attachmentLayer(for: spinner).map { $0.convert($0.bounds, to: view.layer) })
        XCTAssertEqual(frame, CGRect(x: 190, y: 20 + 11, width: 20, height: 20))
        XCTAssertEqual(try firstElement(view, .scroll).layoutChildren.first?.layoutChildren[1].frame.height, 42)
    }

    func testSpinningViewsAreFreed() throws {
        weak var weakView: (any LoomPageView)?
        try autoreleasepool {
            let view = try makeView("""
            state loading = true
            FillScreen { SectionGap(); Card { Row(id: "a") { RowTitle(text: "A"); Spacer(); RowLoading() } }; if loading { LoadingState() } }
            """)
            _ = mountTestView(view, windows: &windows)
            XCTAssertEqual(elements(view, .spinner).count, 2)
            weakView = view
            closeTestWindows(detach: true)
        }
        let deadline = Date().addingTimeInterval(5)
        while weakView != nil && Date() < deadline {
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        }
        XCTAssertNil(weakView, "any LoomPageView with spinners leaked")
    }

    func testScrollChildrenWithoutFillKeepTheirHeight() throws {
        let view = try makeView("ScrollView { VStack { Text(\"a\") }; VStack { Text(\"b\") }.fillHeight(); VStack { Text(\"c\") } }", size: CGSize(width: 200, height: 300))
        let scroll = try firstElement(view, .scroll)
        let children = scroll.layoutChildren
        XCTAssertEqual(children.count, 3)
        XCTAssertEqual(children[1].frame.minY, children[0].frame.maxY)
        XCTAssertEqual(children[1].frame.height, 300 - children[0].frame.height - children[2].frame.height + children[2].frame.height)
        XCTAssertEqual(children[2].frame.minY, 300)
        XCTAssertEqual(scroll.contentSize.height, 300 + children[2].frame.height)
    }
}
