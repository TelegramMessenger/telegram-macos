import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class PixelSnapTests: XCTestCase {
    let source = """
    ScrollView {
        VStack(spacing: 3.3, alignment: .leading) {
            Text("Title").padding(leading: 10.3, top: 7.7)
            HStack(spacing: 0) { Rect().frame(width: 16.5, height: 16.5).fill(.accent); Spacer(); Text("Value").padding(trailing: 13.25) }.padding(h: 14).frame(height: 40.4).background(.card)
            Rect().frame(height: 0.75).fill(.separator).padding(leading: 20.6)
            for i in range(40) { Text("Row \\(i)").padding(h: 9.1, v: 4.45) }
        }
    }
    """

    private func misaligned(_ view: LoomView, scale: CGFloat) -> [String] {
        var out: [String] = []
        func visit(_ l: CALayer) {
            if l !== view.content, l.superlayer != nil, !l.isHidden {
                let r = l.convert(l.bounds, to: view.content)
                for v in [r.minX, r.minY, r.maxX, r.maxY] {
                    let p = v * scale
                    if abs(p - p.rounded()) > 0.001 { out.append("\(type(of: l)) \(r)"); break }
                }
            }
            l.sublayers?.forEach(visit)
        }
        visit(view.content)
        return out
    }

    private func makeView(scale: CGFloat) throws -> LoomView {
        let doc = try LoomCompiler.compile(source)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 333, height: 300))
        view.renderer.scale = scale
        view.forceFullRender()
        return view
    }

    func testEveryLayerSitsOnDevicePixels() throws {
        for scale: CGFloat in [1, 2] {
            let view = try makeView(scale: scale)
            XCTAssertEqual(misaligned(view, scale: scale), [], "scale \(scale)")
            guard let scroll = view.firstScroll() else { return XCTFail("no scroll") }
            for dy: CGFloat in [3.37, 11.6, 0.29, 47.05] {
                view.scroll(scroll, by: dy)
                XCTAssertEqual(misaligned(view, scale: scale), [], "scale \(scale) after scrolling to \(scroll.scrollOffset.y)")
            }
        }
    }

    func testIntegralLayoutIsUntouched() throws {
        let doc = try LoomCompiler.compile("VStack(spacing: 0) { Text(\"a\").padding(leading: 14, top: 12); Rect().frame(width: 20, height: 1).fill(.separator) }")
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        view.updateNow()
        view.runtime.root.forEachDescendant { e in
            guard let l = e.renderObject as? CALayer else { return }
            let r = l.convert(l.bounds, to: view.content)
            let expected = e.kind == .image || e.kind == .divider ? r : e.frame
            XCTAssertEqual(r, expected)
        }
    }

    func testPreludeLayoutLiteralsAreWholePoints() throws {
        let pattern = try NSRegularExpression(pattern: "\\.(padding|frame|offset|cornerRadius)\\([^)]*\\b\\d+\\.\\d+")
        let text = LoomPrelude.telegram
        let hits = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { (text as NSString).substring(with: $0.range) }
        XCTAssertEqual(hits, [])
        let spacing = try NSRegularExpression(pattern: "(VStack|HStack|ZStack)\\(spacing: \\d+\\.\\d+")
        XCTAssertEqual(spacing.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)), 0)
    }
}
