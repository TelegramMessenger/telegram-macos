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
