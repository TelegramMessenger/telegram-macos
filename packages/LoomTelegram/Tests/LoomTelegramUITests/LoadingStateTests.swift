import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class LoadingStateTests: XCTestCase {
    func makeView(_ source: String, size: CGSize = CGSize(width: 400, height: 600)) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(origin: .zero, size: size))
        view.updateNow()
        return view
    }

    func elements(_ view: LoomView, _ kind: NodeKind) -> [Element] {
        var r: [Element] = []
        view.runtime.root.forEachDescendant { if $0.kind == kind { r.append($0) } }
        return r
    }

    func spinnerLayer(_ view: LoomView) -> SpinnerLayer? {
        elements(view, .spinner).first?.renderObject as? SpinnerLayer
    }

    func alpha(_ image: CGImage, _ x: Int, _ y: Int) -> Int {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return Int(bytes[(y * w + x) * 4 + 3])
    }

    func testSpinnerFramesFollowTheFinRampClockwise() throws {
        let color = LoomTheme.rgb(0x000000)
        let key = SpinnerLayer.SpinnerKey(color: ImageLayer.colorKey(color), width: 20, height: 20, scale: 2)
        let frames = try XCTUnwrap(SpinnerLayer.frames(key, color: color))
        XCTAssertEqual(frames.count, 12)
        XCTAssertTrue(SpinnerLayer.frames(key, color: color)?.first === frames[0])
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
        XCTAssertEqual(layer.position.y, element.frame.minY + 10)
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
        view.theme = .dark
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
        view.runtime.set("on", .bool(false))
        view.updateNow()
        XCTAssertNil(layer.superlayer)
        XCTAssertNil(layer.contents)
        XCTAssertNil(layer.animation(forKey: "spin"))
    }

    func testRowLoadingIsCentredAtTheTrailingInset() throws {
        let view = try makeView("""
        Screen {
            Card {
                Row(id: "a") { RowTitle(text: "Loading"); Spacer(); RowLoading() }
                RowSeparator()
                Row(id: "b", height: 48) { RowTitleDesc(title: "Title", desc: "Desc"); Spacer(); RowLoading() }
            }
        }
        """)
        let spinners = elements(view, .spinner)
        XCTAssertEqual(spinners.count, 2)
        let rows = elements(view, .hstack).filter { $0.style.minHeight != nil }
        XCTAssertEqual(rows.count, 2)
        for (spinner, row) in zip(spinners, rows) {
            let layer = try XCTUnwrap(spinner.renderObject as? SpinnerLayer)
            let frame = try XCTUnwrap(view.renderer.layerFrameInRoot(spinner))
            let rowFrame = try XCTUnwrap(view.renderer.layerFrameInRoot(row))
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
        let scroll = try XCTUnwrap(view.firstScroll())
        let fill = try XCTUnwrap(scroll.layoutChildren.first { $0.style.maxHeight == .infinity })
        let search = try XCTUnwrap(elements(view, .text).first { $0.style.text == "Search" })
        XCTAssertEqual(fill.frame.minY, 20 + 41)
        XCTAssertEqual(fill.frame.maxY, 600)
        XCTAssertEqual(scroll.contentSize.height, 620)
        let texts = elements(view, .text)
        let body = try XCTUnwrap(texts.first { $0.style.text == "Nothing found" })
        let header = try XCTUnwrap(texts.first { $0.style.text == "No results" })
        XCTAssertTrue(body.layoutParent === fill)
        XCTAssertEqual(body.frame.minY, ((fill.frame.height - body.frame.height) / 2).rounded(.down))
        XCTAssertEqual((header.layoutParent?.frame.minY ?? 0) + header.frame.maxY, body.frame.minY)

        view.runtime.set("empty", .bool(false))
        view.updateNow()
        XCTAssertTrue(elements(view, .text).first { $0.style.text == "Search" } === search)
        XCTAssertGreaterThan(scroll.contentSize.height, 1000)
        XCTAssertNil(scroll.layoutChildren.first { $0.style.maxHeight == .infinity })
    }

    func testLoadingStateCentresA35ptSpinner() throws {
        let view = try makeView("FillScreen { LoadingState() }")
        let spinner = try XCTUnwrap(elements(view, .spinner).first)
        let frame = try XCTUnwrap(view.renderer.layerFrameInRoot(spinner))
        XCTAssertEqual(frame, CGRect(x: 183, y: 283, width: 35, height: 35))
        XCTAssertEqual(view.firstScroll()?.contentSize.height, 620)
        let whole = try makeView("FillScreen(bottom: 0) { LoadingState() }")
        XCTAssertEqual(whole.firstScroll()?.contentSize.height, 600)
    }

    func testCheckFlipsToSpinnerInOneCommitWithoutAFade() throws {
        let view = try makeView("""
        state loading = false
        Screen { Card { Row(id: "en") { RowTitle(text: "English"); Spacer(); if loading { RowLoading() } else { RowCheck(on: true) } } } }
        """)
        let check = try XCTUnwrap(elements(view, .image).first?.renderObject as? CALayer)
        view.runtime.set("loading", .bool(true))
        view.updateNow()
        XCTAssertNil(check.superlayer)
        XCTAssertNil(check.animation(forKey: "retire"))
        let spinner = try XCTUnwrap(spinnerLayer(view))
        XCTAssertNotNil(spinner.superlayer)
        XCTAssertNil(spinner.animation(forKey: "appear"))
        view.runtime.set("loading", .bool(false))
        view.updateNow()
        XCTAssertNil(spinner.superlayer)
        XCTAssertNil(spinner.animation(forKey: "spin"))
        XCTAssertNotNil((elements(view, .image).first?.renderObject as? CALayer)?.superlayer)
    }

    func testPickingAnotherCheckRowMovesTheCheckWithoutAFade() throws {
        let view = try makeView("""
        state picked = "a"
        Screen { Card { Row(id: "a") { RowTitle(text: "Default"); Spacer(); RowCheck(on: picked == "a") }; RowSeparator(); Row(id: "b") { RowTitle(text: "Note"); Spacer(); RowCheck(on: picked == "b") } } }
        """)
        view.structuralAnimation = 0.2
        func checks() -> [Element] { elements(view, .image).filter { !$0.style.hidden } }
        let old = try XCTUnwrap(checks().first)
        let oldLayer = try XCTUnwrap(old.renderObject as? CALayer)
        let oldFrame = try XCTUnwrap(view.renderer.layerFrameInRoot(old))
        let live = view.metrics.liveLayers
        view.runtime.set("picked", .string("b"))
        view.updateNow()
        XCTAssertFalse(view.hasPendingUpdate)
        XCTAssertNil(old.renderObject, "the old check goes in the same commit")
        XCTAssertNil(oldLayer.animation(forKey: "retire"))
        let now = try XCTUnwrap(checks().first)
        XCTAssertEqual(checks().count, 1)
        XCTAssertFalse(now === old)
        let layer = try XCTUnwrap(now.renderObject as? CALayer)
        XCTAssertNotNil(layer.superlayer)
        XCTAssertTrue(oldLayer.superlayer == nil || oldLayer === layer)
        XCTAssertNil(layer.animation(forKey: "appear"), "legacy sets nextView.isHidden without animating")
        let frame = try XCTUnwrap(view.renderer.layerFrameInRoot(now))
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
        let frame = try XCTUnwrap(view.renderer.layerFrameInRoot(spinner))
        XCTAssertEqual(frame, CGRect(x: 190, y: 20 + 11, width: 20, height: 20))
        XCTAssertEqual(view.firstScroll()?.layoutChildren.first?.layoutChildren[1].frame.height, 42)
    }

    func testSpinningViewsAreFreed() throws {
        weak var weakView: LoomView?
        try autoreleasepool {
            let view = try makeView("""
            state loading = true
            FillScreen { SectionGap(); Card { Row(id: "a") { RowTitle(text: "A"); Spacer(); RowLoading() } }; if loading { LoadingState() } }
            """)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600), styleMask: [.borderless], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = view
            view.updateNow()
            XCTAssertEqual(elements(view, .spinner).count, 2)
            weakView = view
            window.contentView = nil
            window.close()
        }
        let deadline = Date().addingTimeInterval(5)
        while weakView != nil && Date() < deadline {
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        }
        XCTAssertNil(weakView, "LoomView with spinners leaked")
    }

    func testScrollChildrenWithoutFillKeepTheirHeight() throws {
        let view = try makeView("ScrollView { VStack { Text(\"a\") }; VStack { Text(\"b\") }.fillHeight(); VStack { Text(\"c\") } }", size: CGSize(width: 200, height: 300))
        let scroll = try XCTUnwrap(view.firstScroll())
        let children = scroll.layoutChildren
        XCTAssertEqual(children.count, 3)
        XCTAssertEqual(children[1].frame.minY, children[0].frame.maxY)
        XCTAssertEqual(children[1].frame.height, 300 - children[0].frame.height - children[2].frame.height + children[2].frame.height)
        XCTAssertEqual(children[2].frame.minY, 300)
        XCTAssertEqual(scroll.contentSize.height, 300 + children[2].frame.height)
    }
}
