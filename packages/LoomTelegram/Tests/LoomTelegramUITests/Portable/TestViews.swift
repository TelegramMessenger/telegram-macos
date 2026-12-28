import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

func testView(_ source: String, _ width: CGFloat = 400, _ height: CGFloat = 300, context: LoomUIContext? = nil, trust: LoomTrust? = nil) throws -> LoomView {
    let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
    let frame = CGRect(x: 0, y: 0, width: width, height: height)
    let view = context.map { LoomView(document: document, context: $0, frame: frame) } ?? LoomView(document: document, frame: frame)
    if let trust { view.trust = trust }
    return view
}

func drawnTestView(_ source: String, _ width: CGFloat = 400, _ height: CGFloat = 300, context: LoomUIContext? = nil, trust: LoomTrust? = nil) throws -> LoomView {
    let view = try testView(source, width, height, context: context, trust: trust)
    view.updateNow()
    return view
}

func plainContext(_ theme: LoomTheme = .light) -> LoomUIContext { LoomUIContext(theme: theme, localize: { $0 }) }

extension LoomView {
    func setAndUpdate(_ name: String, _ value: Value) {
        runtime.set(name, value)
        updateNow()
    }
}

class WindowTestCase: XCTestCase {
    var windows: [TestWindow] = []

    func makeButtonTestView(_ source: String, size: CGSize = CGSize(width: 240, height: 120),
                            theme: LoomTheme = .light, prelude: String? = LoomPrelude.telegram) throws -> LoomView {
        let document = try LoomCompiler.compile(source, prelude: prelude)
        let frame = CGRect(origin: .zero, size: size)
        let view = LoomView(document: try Document(data: document.encoded()), theme: theme, frame: frame)
        return mountTestView(view, windows: &windows)
    }

    func closeLastTestWindow() { closeTestWindow(windows.removeLast()) }

    func closeTestWindows(detach: Bool = false) {
        windows.forEach { closeTestWindow($0, detach: detach) }
        windows = []
    }

    override func tearDown() {
        closeTestWindows()
        super.tearDown()
    }
}

extension XCTestCase {
    func element(_ view: LoomView, withId id: String) -> Element? {
        element(view) { $0.style.id == id }
    }

    func firstElement(_ view: LoomView, _ kind: NodeKind, file: StaticString = #filePath, line: UInt = #line) throws -> Element {
        try XCTUnwrap(element(view) { $0.kind == kind }, file: file, line: line)
    }

    func element(_ view: LoomView, _ match: (Element) -> Bool) -> Element? {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, match($0) { found = $0 } }
        return found
    }
}
