import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class PasscodeScreenTests: XCTestCase {
    private var window: NSWindow?

    override func tearDown() {
        window?.close()
        window = nil
        super.tearDown()
    }

    private func view(width: CGFloat) throws -> LoomView {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("PasscodeUI/Sources/PasscodeUI/Loom/settings.passcode.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("passcode.measure") { _, _ in }
        libraries.implementSource("motion.reduced") { _, _, update in update(.bool(false)); return {} }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: width, height: 500), trust: .app)
        view.runtime.libraries = libraries
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 500), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        self.window = window
        view.updateNow()
        return view
    }

    private func segments(_ view: LoomView) -> [NSRect] {
        var result: [NSRect] = []
        view.runtime.root.forEachDescendant { e in
            if e.kind == .zstack, e.style.layoutBox?.width != nil { result.append(view.rect(of: e)) }
        }
        return result
    }

    func testSegmentsAreFlooredThirdsOfTheBarsColumn() throws {
        for width in [480.0, 481.0, 482.0, 520.0, 601.0] as [CGFloat] {
            let view = try view(width: width)
            let rects = segments(view)
            XCTAssertEqual(rects.count, 3)
            var labels: [CGFloat] = []
            view.runtime.root.forEachDescendant { e in
                if e.kind == .text, e.style.font.size == 12 { labels.append(view.rect(of: e).width) }
            }
            let label = ceil(labels.max() ?? 0)
            let bars = width - 68 - label - 12
            let segment = floor((bars - 12) / 3)
            for (i, r) in rects.enumerated() {
                XCTAssertEqual(r.width, segment, "width \(width) segment \(i)")
                XCTAssertEqual(r.minX, 34 + CGFloat(i) * (segment + 6), "width \(width) segment \(i)")
            }
        }
    }

    func testTypingTheNewPasscodeMovesTheMeterAndKeepsThePreviousLevel() throws {
        let view = try view(width: 520)
        var fields: [String: Element] = [:]
        view.runtime.root.forEachDescendant { e in
            if e.kind == .textField { fields[e.style.id] = e }
        }
        let new = try XCTUnwrap(fields["new"])
        let again = try XCTUnwrap(fields["again"])
        XCTAssertTrue(new.style.secure)
        XCTAssertTrue(again.style.secure)
        XCTAssertEqual(new.style.limit, 0)
        XCTAssertEqual(new.style.secretField, "passcode.new")
        XCTAssertNil(new.style.binding)
        XCTAssertTrue(view.runtime.handle("input", [.string("new"), .int(5)]))
        XCTAssertTrue(view.runtime.handle("measured", [.int(2)]))
        XCTAssertEqual(view.runtime.value(of: "level"), .int(2))
        XCTAssertEqual(view.runtime.value(of: "previous"), .int(0))
        XCTAssertTrue(view.runtime.handle("input", [.string("new"), .int(6)]))
        XCTAssertTrue(view.runtime.handle("measured", [.int(2)]))
        XCTAssertEqual(view.runtime.value(of: "level"), .int(2))
        XCTAssertEqual(view.runtime.value(of: "previous"), .int(0))
        XCTAssertTrue(view.runtime.handle("input", [.string("again"), .int(1)]))
        XCTAssertEqual(view.runtime.value(of: "level"), .int(2))
        XCTAssertEqual(view.runtime.value(of: "againLength"), .int(1))
        XCTAssertTrue(view.runtime.handle("input", [.string("new"), .int(0)]))
        XCTAssertTrue(view.runtime.handle("measured", [.int(0)]))
        XCTAssertEqual(view.runtime.value(of: "codeLength"), .int(0))
        XCTAssertEqual(view.runtime.value(of: "level"), .int(0))
        XCTAssertEqual(view.runtime.value(of: "previous"), .int(2))
        view.updateNow()
        var titles: [String] = []
        view.runtime.root.forEachDescendant { e in
            if e.kind == .text, e.style.font.size == 12, e.style.opacity != 0 { titles.append(e.style.text) }
        }
        XCTAssertEqual(titles, [""])
    }
}
