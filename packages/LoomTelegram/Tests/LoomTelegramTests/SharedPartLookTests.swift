import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class SharedPartLookTests: TelegramLoomTestCase {
    private func layout(_ source: String, state: [String: Value] = [:]) throws -> LoomRuntime {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source, prelude: LoomPrelude.telegram), initialState: state)
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 400, height: 400))
        return runtime
    }

    private func elements(_ runtime: LoomRuntime, _ kind: NodeKind) -> [Element] {
        var found: [Element] = []
        runtime.root.forEachDescendant { if $0.kind == kind { found.append($0) } }
        return found
    }

    private func drawn(_ element: Element) -> CGRect {
        sequence(first: element, next: \.parent).reduce(absolute(element)) { $0.offsetBy(dx: $1.style.offsetX, dy: $1.style.offsetY) }
    }

    func testSlideshowDotsAreCenteredAndTakeTapsAroundThem() throws {
        let runtime = try layout("""
        let slide = ["w": 200, "h": 100, "x": 0, "y": 0, "r": 0, "c": "#000000", "i": "slide", "row": 1, "first": 0, "position": 1, "pc": false,
            "pages": [["id": "a", "image": "a"], ["id": "b", "image": "b"], ["id": "c", "image": "c"]]]
        ZStack(alignment: .topLeading) { RtRtSlide(e: slide) }
        """)
        XCTAssertEqual(elements(runtime, .circle).map(drawn), [85, 97, 109].map { CGRect(x: $0, y: 85, width: 6, height: 6) })
        var taps: [CGRect] = []
        runtime.root.forEachDescendant { if $0.style.onTap != nil { taps.append(drawn($0)) } }
        XCTAssertEqual(taps, [82, 94, 106].map { CGRect(x: $0, y: 82, width: 12, height: 12) })
    }

    func testASenderPictureFadesInWithTheRestOfItsBubble() throws {
        let runtime = try layout("""
        state shown = []
        ZStack(alignment: .topLeading) { BubbleChrome(c: ["k": 1, "av": shown, "lines": [], "boxes": [], "parts": []], upd: "move") }
        """, state: ["shown": .list([.record(["p": .int(7), "n": .string("avatar"), "x": .int(4), "y": .int(6), "w": .int(36), "h": .int(36), "bw": .int(0), "bc": .string("#000000")])])])
        let picture = try XCTUnwrap(elements(runtime, .image).first)
        XCTAssertEqual(drawn(picture), CGRect(x: 4, y: 6, width: 36, height: 36))
        let fading = sequence(first: picture, next: \.parent).filter { !$0.kind.isTransparent && $0.style.transition == "fade|fade" }
        XCTAssertEqual(fading.count, 1)
    }

    func testAPluginIconKeepsItsSizeAboveTheGap() throws {
        let runtime = try layout("""
        VStack(spacing: 0, alignment: .leading) { PluginTile(icon: "plugin", kind: "install"); Rect().frame(width: 10, height: 10).id("below") }
        """)
        let picture = try XCTUnwrap(elements(runtime, .image).first)
        XCTAssertEqual(picture.frame.size, CGSize(width: 56, height: 56))
        XCTAssertEqual(picture.style.padding.bottom, 0)
        XCTAssertEqual(absolute(try XCTUnwrap(find(runtime, "below"))).minY - absolute(picture).minY, 64)
    }

    func testTheCaptionOfTheConfirmationSliderStaysOnOneLine() throws {
        let runtime = try layout("""
        state shimmer = true
        ConfirmSlider(progress: 0, ink: "accent", caption: "Slide to confirm", shimmer: shimmer)
        """)
        let caption = try XCTUnwrap(find(runtime, "label"))
        XCTAssertEqual(caption.kind, .text)
        XCTAssertEqual(caption.style.lineLimit, 1)
    }
}
