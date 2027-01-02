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
        state seen = []
        on select(id, i) { seen = seen + ["select " + str(i)] }
        on add(id) { seen = seen + ["add"] }
        on remove(id) { seen = seen + ["remove"] }
        on hex(id, text) { seen = seen + ["hex " + text] }
        VStack(spacing: 0, alignment: .leading) { ColorStrip(colors: colors, selected: selected, hex: $hex, add: \(add), transparent: \(transparent), id: "strip").frame(width: \(Int(width))) }
        """, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
        let view = LoomPlatformView.openPage(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: width, height: 38), trust: .app)
        mountWindow(view)
        view.updateNow()
        return view
    }

    func seen(_ view: any LoomPageView) -> [String] {
        view.runtime.value(of: "seen")?.asList?.compactMap(\.asString) ?? []
    }

    func testClicksEmitTheLegacyActions() throws {
        for (p, expected) in [(CGPoint(x: 60, y: 19), "select 1"), (CGPoint(x: 325, y: 19), "add"), (CGPoint(x: 280, y: 19), "remove")] {
            let view = try make(["#2481cc", "#ff8800"], selected: 0)
            sendClick(view, p)
            XCTAssertEqual(seen(view), [expected])
            closeLastTestWindow()
        }
        let view = try make(["#2481cc", "#ff8800"], selected: 0)
        defer { closeLastTestWindow() }
        let field = try XCTUnwrap(view.element(withId: "strip.hex"))
        XCTAssertEqual(field.style.limit, 7)
        XCTAssertEqual(field.style.allow, "[#0-9a-fA-F]")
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
