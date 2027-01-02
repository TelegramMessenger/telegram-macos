import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

func testView(_ source: String, _ width: CGFloat = 400, _ height: CGFloat = 300, context: LoomUIContext? = nil, trust: LoomTrust? = nil) throws -> any LoomPageView {
    let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
    let frame = CGRect(x: 0, y: 0, width: width, height: height)
    let view = LoomPlatformView.openPage(document: document, context: context ?? plainContext(), frame: frame, startsSources: false, rendersInitially: false)
    if let trust { view.runtime.trust = trust }
    view.runtime.activateSources()
    return view
}

func drawnTestView(_ source: String, _ width: CGFloat = 400, _ height: CGFloat = 300, context: LoomUIContext? = nil, trust: LoomTrust? = nil) throws -> any LoomPageView {
    let view = try testView(source, width, height, context: context, trust: trust)
    view.updateNow()
    return view
}

func plainContext(_ theme: LoomTheme = .light) -> LoomUIContext { LoomUIContext(theme: theme, localize: { $0 }) }

extension LoomPageView {
    func setAndUpdate(_ name: String, _ value: Value) {
        runtime.set(name, value)
        updateNow()
    }
}

class WindowTestCase: XCTestCase {
    var windows: [TestWindow] = []

    func makeButtonTestView(_ source: String, size: CGSize = CGSize(width: 240, height: 120),
                            theme: LoomTheme = .light, prelude: String? = LoomPrelude.telegram) throws -> any LoomPageView {
        let document = try Document(data: LoomCompiler.compile(source, prelude: prelude).encoded())
        let view = LoomPlatformView.openPage(document: document, context: plainContext(theme), frame: CGRect(origin: .zero, size: size))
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
    func element(_ view: any LoomPageView, withId id: String) -> Element? { element(view) { $0.style.id == id } }

    func firstElement(_ view: any LoomPageView, _ kind: NodeKind, file: StaticString = #filePath, line: UInt = #line) throws -> Element {
        try XCTUnwrap(element(view) { $0.kind == kind }, file: file, line: line)
    }

    func element(_ view: any LoomPageView, _ match: (Element) -> Bool) -> Element? {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, match($0) { found = $0 } }
        return found
    }
}
