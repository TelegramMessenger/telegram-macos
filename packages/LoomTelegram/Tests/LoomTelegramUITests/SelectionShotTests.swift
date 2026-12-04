import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class SelectionShotTests: XCTestCase {
    static let words = "Loom draws selection as one smooth shape across lines. Short line.\nA much longer line follows here so the shape has to step out to the right edge and back.\nTiny.\nThe fourth line is long enough to wrap across the bubble width again at six hundred points.\nEnd."

    static let cases: [(String, NSRange)] = [
        ("1line", NSRange(location: 5, length: 20)),
        ("2line-short-over-long", NSRange(location: 56, length: 60)),
        ("2line-long-over-short", NSRange(location: 90, length: 70)),
        ("5line", NSRange(location: 10, length: 260))
    ]

    func make(_ source: String, dark: Bool) throws -> (LoomView, NSWindow) {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 600, height: 360))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.theme = dark ? .dark : .light
        view.updateNow()
        return (view, window)
    }

    func text(_ view: LoomView, id: String? = nil) -> Element? {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.kind == .text, $0.style.text.hasPrefix("Loom draws") { found = $0 } }
        return found
    }

    func escaped(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
    }

    func testShots() throws {
        guard let dir = ProcessInfo.processInfo.environment["SELECTION_SHOTS"] else { throw XCTSkip("set SELECTION_SHOTS") }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let plain = """
        Screen {
            Footer(text: "\(escaped(Self.words))", selectable: true)
        }
        """
        for dark in [false, true] {
            for (name, range) in Self.cases {
                let (view, window) = try make(plain, dark: dark)
                let e = try XCTUnwrap(text(view))
                view.setTextSelection(e, range)
                view.updateNow()
                let png = try XCTUnwrap(view.snapshotPNG(scale: 2))
                try png.write(to: URL(fileURLWithPath: "\(dir)/plain-\(name)-\(dark ? "night" : "day").png"))
                _ = window
            }
        }
        for dark in [false, true] {
            for (name, range) in Self.cases {
                let bubble: (String) -> String = { path in
                    """
                    Screen {
                        ZStack(alignment: .topLeading) {
                            ZStack(alignment: .topLeading) {
                                Rect().background("#3390ec").opacity(0.3).frame(width: 520, height: 300).mask(path: "\(path.isEmpty ? "M0 0 Z" : path)").animation(duration: 0)
                                Text("\(self.escaped(Self.words))").font(.body).foreground("text").frame(width: 480).offset(x: 12, y: 10).id("t")
                            }.frame(width: 504, height: 160).background("#e8f0fb").cornerRadius(14).clip()
                        }.padding(20)
                    }
                    """
                }
                let (probe, probeWindow) = try make(bubble(""), dark: dark)
                let e = try XCTUnwrap(text(probe))
                let box = try XCTUnwrap(e.textLayout as? TextBox)
                let rects = box.selectionRects(range)
                let height = rects.map(\.height).min() ?? 16
                let path = LoomSelectionShape.path(rects, radius: LoomSelectionShape.radius(lineHeight: height))
                let data = LoomSelectionShape.svg(path, offset: CGPoint(x: 12 + e.style.padding.leading, y: 10 + e.style.padding.top))
                _ = probeWindow
                let (view, window) = try make(bubble(data), dark: dark)
                let png = try XCTUnwrap(view.snapshotPNG(scale: 2))
                try png.write(to: URL(fileURLWithPath: "\(dir)/bubble-\(name)-\(dark ? "night" : "day").png"))
                _ = window
            }
        }
    }

    func testDragMainThreadCost() throws {
        guard ProcessInfo.processInfo.environment["SELECTION_BENCH"] != nil else { throw XCTSkip("set SELECTION_BENCH") }
        let (view, window) = try make("""
        Screen {
            Footer(text: "\(escaped(Self.words))", selectable: true)
        }
        """, dark: false)
        let e = try XCTUnwrap(text(view))
        let length = (Self.words as NSString).length
        let start = CFAbsoluteTimeGetCurrent()
        for step in 0..<400 {
            view.setTextSelection(e, NSRange(location: 3, length: 1 + (step * 7) % (length - 4)))
            CATransaction.flush()
        }
        let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000 / 400
        print("selection-drag-bench: \(String(format: "%.3f", ms)) ms per update")
        _ = window
    }
}
