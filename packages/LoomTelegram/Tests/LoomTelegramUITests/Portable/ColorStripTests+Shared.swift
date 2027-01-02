import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class ColorStripTests: WindowTestCase {
    func make(_ colors: [String], selected: Int = 0, add: Bool = true, transparent: Bool = false, width: CGFloat = 350) throws -> any LoomPageView {
        let list = "[" + colors.map { "\"\($0)\"" }.joined(separator: ", ") + "]"
        let doc = try LoomCompiler.compile("""
        state colors = \(list)
        state selected = \(selected)
        state hex = ""
        VStack(spacing: 0, alignment: .leading) { ColorStrip(colors: colors, selected: selected, hex: $hex, add: \(add), transparent: \(transparent), id: "strip").frame(width: \(Int(width))) }
        """, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
        let view = LoomPlatformView.openPage(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: width, height: 38), trust: .app)
        mountWindow(view)
        view.updateNow()
        return view
    }

    func testColorStripIsFreed() throws {
        weak var weakView: (any LoomPageView)?
        try autoreleasepool {
            let view = try make(["#2481cc", "#ff8800"], selected: 0)
            view.setAndUpdate("selected", .int(1))
            weakView = view
            closeTestWindows(detach: true)
        }
        let deadline = Date().addingTimeInterval(1.5)
        while weakView != nil && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertNil(weakView, "Page leaked")
    }
}
