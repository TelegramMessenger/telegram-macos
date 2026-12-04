import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

private final class PaddedNative: LoomNativeControl {
    let view = NSView()
    let kind: NodeKind
    init(_ kind: NodeKind) { self.kind = kind }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class NativePaddingTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func context(_ made: @escaping (PaddedNative) -> Void) -> LoomUIContext {
        LoomUIContext(theme: .light, localize: { $0 }, nativeControls: [.segments], makeNativeControl: { e, _ in
            guard e.kind == .segments else { return nil }
            let n = PaddedNative(.segments)
            made(n)
            return n
        })
    }

    private func makeView(_ source: String, width: CGFloat = 400, height: CGFloat = 300, made: @escaping (PaddedNative) -> Void) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let context = context(made)
        let view = LoomView(document: try Document(data: doc.encoded()), context: context, frame: NSRect(x: 0, y: 0, width: width, height: height), trust: .app)
        view.media = { e, _ in
            let n = PaddedNative(.media)
            made(n)
            return n
        }
        view.mediaMeasure = { _, width in CGSize(width: width, height: 120) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func element(_ view: LoomView, _ kind: NodeKind) throws -> Element {
        var found: Element? = view.runtime.root.kind == kind ? view.runtime.root : nil
        view.runtime.root.forEachDescendant { if $0.kind == kind, found == nil { found = $0 } }
        return try XCTUnwrap(found)
    }

    private func assertInset(_ view: LoomView, _ natives: [PaddedNative], file: StaticString = #filePath, line: UInt = #line) throws {
        for kind in [NodeKind.media, .segments] {
            let e = try element(view, kind)
            let native = try XCTUnwrap(natives.last { $0.kind == kind }, file: file, line: line)
            let rect = view.frameInRoot(e)
            let content = CGRect(x: rect.minX + 20, y: rect.minY, width: rect.width - 40, height: rect.height)
            let placed = try XCTUnwrap(native.view.superview, file: file, line: line).convert(native.view.frame, to: view)
            XCTAssertEqual(placed.minX, content.minX, accuracy: 0.5, "\(kind) left", file: file, line: line)
            XCTAssertEqual(placed.width, content.width, accuracy: 0.5, "\(kind) width", file: file, line: line)
            XCTAssertEqual(placed.height, content.height, accuracy: 0.5, "\(kind) height", file: file, line: line)
            XCTAssertEqual(view.rect(of: e).minX, content.minX, accuracy: 0.5, "\(kind) drawn box", file: file, line: line)
            XCTAssertEqual(view.rect(of: e).width, content.width, accuracy: 0.5, "\(kind) drawn box", file: file, line: line)
        }
    }

    private func placed(_ native: PaddedNative, in view: LoomView) throws -> CGRect {
        try XCTUnwrap(native.view.superview).convert(native.view.frame, to: view)
    }

    func testAReloadedDocumentReplacesItsNativeViews() throws {
        var natives: [PaddedNative] = []
        let made: (PaddedNative) -> Void = { natives.append($0) }
        let view = try makeView("""
        Screen {
            Media("card").id("card")
            Segments(titles: ["A", "B"], selected: 0).fillWidth().id("tabs")
        }
        """, made: made)
        XCTAssertEqual(try placed(try XCTUnwrap(natives.last { $0.kind == .media }), in: view).width, 400, accuracy: 0.5)
        let reloaded = try Document(data: LoomCompiler.compile("""
        Screen {
            VStack(spacing: 0) { Media("card").fillWidth().id("card") }.padding(h: 20)
            VStack(spacing: 0) { Segments(titles: ["A", "B"], selected: 0).fillWidth().id("tabs") }.padding(h: 20)
        }
        """, prelude: LoomPrelude.telegram).encoded())
        view.trust = .user
        view.update(context: context(made), document: reloaded)
        let drained = expectation(description: "drain")
        DispatchQueue.main.async {
            DispatchQueue.main.async { drained.fulfill() }
        }
        wait(for: [drained], timeout: 5)
        for kind in [NodeKind.media, .segments] {
            let e = try element(view, kind)
            let rect = view.frameInRoot(e)
            XCTAssertEqual(rect.minX, 20, accuracy: 0.5, "\(kind) layout")
            XCTAssertEqual(rect.width, 360, accuracy: 0.5, "\(kind) layout")
            let frame = try placed(try XCTUnwrap(natives.last { $0.kind == kind }), in: view)
            XCTAssertEqual(frame.minX, rect.minX, accuracy: 0.5, "\(kind) left after the reload")
            XCTAssertEqual(frame.width, rect.width, accuracy: 0.5, "\(kind) width after the reload")
            XCTAssertEqual(frame.height, rect.height, accuracy: 0.5, "\(kind) height after the reload")
        }
    }

    func testPaddedNativeViewsTakeTheContentRect() throws {
        var natives: [PaddedNative] = []
        let view = try makeView("""
        state rows = ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l", "m", "n"]
        Screen {
            Media("card").padding(h: 20).id("card")
            Segments(titles: ["A", "B"], selected: 0).padding(h: 20).fillWidth().id("tabs")
            for r in rows key r { Text(r).padding(10) }
        }
        """, made: { natives.append($0) })
        try assertInset(view, natives)
        view.setFrameSize(NSSize(width: 360, height: 300))
        view.updateNow()
        try assertInset(view, natives)
        let scroll = try element(view, .scroll)
        view.scroll(scroll, by: 60)
        view.updateNow()
        try assertInset(view, natives)
    }
}
