import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

class InputRowTestCase: XCTestCase {
    func view(_ source: String) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        view.updateNow()
        return view
    }

    func fields(_ view: LoomView) -> [Element] {
        var out: [Element] = []
        view.runtime.root.forEachDescendant { if $0.kind == .textField { out.append($0) } }
        return out
    }
}

final class InputPrefixTests: InputRowTestCase {
    func testInputRowCarriesItsPrefixAndKeepsTheBindingBare() throws {
        let v = try view("""
        state slug = "mytheme"
        state host = "t.me/addtheme/"
        Screen { Card { InputRow(text: $slug, id: "slug", placeholder: "Link", prefix: host) } }
        """)
        let field = try XCTUnwrap(fields(v).first)
        XCTAssertEqual(field.style.prefix, "t.me/addtheme/")
        XCTAssertEqual(field.style.text, "mytheme")
        v.runtime.set("host", .string("t.me/"))
        v.updateNow()
        XCTAssertEqual(field.style.prefix, "t.me/")
        XCTAssertEqual(v.runtime.value(of: "slug"), .string("mytheme"))
    }

    func testAnEmptyPrefixCompilesToNothing() throws {
        let doc = try LoomCompiler.compile("""
        state name = ""
        Screen { Card { InputRow(text: $name, id: "name", placeholder: "Name"); TextField("x", text: $name).prefix("") } }
        """, prelude: LoomPrelude.telegram)
        XCTAssertFalse(doc.nodes.contains { $0.props.contains { $0.key == .prefix } })
        let v = try view("""
        state name = ""
        Screen { Card { InputRow(text: $name, id: "name", placeholder: "Name") } }
        """)
        XCTAssertEqual(try XCTUnwrap(fields(v).first).style.prefix, "")
    }

    func testTextFieldPrefixModifier() throws {
        let v = try view("""
        state name = "bot"
        VStack { TextField("x", text: $name).prefix("@") }
        """)
        XCTAssertEqual(try XCTUnwrap(fields(v).first).style.prefix, "@")
    }
}
