import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class InputSuffixTests: XCTestCase {
    private func view(_ source: String) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        view.updateNow()
        return view
    }

    private func fields(_ view: LoomView) -> [Element] {
        var out: [Element] = []
        view.runtime.root.forEachDescendant { if $0.kind == .textField { out.append($0) } }
        return out
    }

    func testInputRowSuffixFollowsTheTextAndKeepsTheBindingBare() throws {
        let v = try view("""
        state username = "my"
        func ending(text) = text == "" ? "" : "bot"
        Screen { Card { InputRow(text: $username, id: "username", prefix: "@", suffix: ending(username)) } }
        """)
        let field = try XCTUnwrap(fields(v).first)
        XCTAssertEqual(field.style.prefix, "@")
        XCTAssertEqual(field.style.suffix, "bot")
        XCTAssertEqual(field.style.text, "my")
        v.runtime.set("username", .string(""))
        v.updateNow()
        XCTAssertEqual(field.style.suffix, "")
        XCTAssertEqual(v.runtime.value(of: "username"), .string(""))
    }

    func testAnEmptySuffixCompilesToNothing() throws {
        let doc = try LoomCompiler.compile("""
        state name = ""
        Screen { Card { InputRow(text: $name, id: "name", placeholder: "Name"); TextField("x", text: $name).suffix("") } }
        """, prelude: LoomPrelude.telegram)
        XCTAssertFalse(doc.nodes.contains { $0.props.contains { $0.key == .suffix } })
    }

    func testTextFieldSuffixModifier() throws {
        let v = try view("""
        state name = "news"
        VStack { TextField("x", text: $name).prefix("@").suffix("_bot") }
        """)
        let field = try XCTUnwrap(fields(v).first)
        XCTAssertEqual(field.style.suffix, "_bot")
        XCTAssertEqual(field.style.prefix, "@")
    }
}
