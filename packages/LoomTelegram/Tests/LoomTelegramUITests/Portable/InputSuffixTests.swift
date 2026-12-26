import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class InputSuffixTests: InputRowTestCase {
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
