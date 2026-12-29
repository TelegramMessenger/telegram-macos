import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class TextFilterFlowTests: XCTestCase {
    func testAllowMatchesEveryInsertedCharacterAndAlwaysAllowsDeleting() {
        XCTAssertTrue(LoomTextFilter.allows("[0-9.,]", "12.5"))
        XCTAssertTrue(LoomTextFilter.allows("[0-9.,]", ","))
        XCTAssertTrue(LoomTextFilter.allows("[0-9.,]", ""))
        XCTAssertFalse(LoomTextFilter.allows("[0-9.,]", "1a"))
        XCTAssertFalse(LoomTextFilter.allows("[0-9.,]", "12 TON"))
        XCTAssertFalse(LoomTextFilter.allows("[0-9]", "1\n2"))
        XCTAssertTrue(LoomTextFilter.allows("", "anything"))
        XCTAssertTrue(LoomTextFilter.allows("[", "an invalid pattern filters nothing"))
        XCTAssertTrue(LoomTextFilter.allows("ab|c", "abcab"))
        XCTAssertFalse(LoomTextFilter.allows("ab|c", "abb"))
    }

    func testTheCacheStaysBoundedAndCorrect() {
        for i in 0..<100 {
            XCTAssertTrue(LoomTextFilter.allows("[\(i % 10)]", "\(i % 10)\(i % 10)"))
            XCTAssertFalse(LoomTextFilter.allows("[\(i % 10)]", "x"))
        }
    }

    func testInputRowCarriesAllowAndTheDocumentClampsWithASilentShake() throws {
        let source = """
        meta presentation = "modal"
        import ui
        state amount = ""
        on input(id, text) {
            if utf16(text) > 4 {
                amount = "1000"
                ui.shake(id, true)
            }
        }
        Screen {
            Card { InputRow(text: $amount, id: "price", allow: "[0-9.,]") }
            Card { InputRow(text: $amount, id: "plain") }
        }
        """
        var shakes: [[Value]] = []
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.shake") { args, _ in shakes.append(args) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRustSession(document: document, environment: DefaultEnvironment(strings: [:]), initialState: [:], libraries: libraries, trust: .app)
        func field(_ id: String) throws -> Element {
            _ = runtime.flush()
            var found: Element?
            func visit(_ e: Element) {
                if e.kind == .textField, e.style.id == id { found = e }
                e.children.forEach(visit)
            }
            visit(runtime.root)
            return try XCTUnwrap(found, id)
        }
        XCTAssertEqual(try field("price").style.allow, "[0-9.,]")
        XCTAssertEqual(try field("plain").style.allow, "")

        runtime.writeBinding(try field("price"), .string("12.5"))
        XCTAssertEqual(runtime.value(of: "amount"), .string("12.5"))
        XCTAssertTrue(shakes.isEmpty)

        runtime.writeBinding(try field("price"), .string("99999"))
        XCTAssertEqual(runtime.value(of: "amount"), .string("1000"))
        XCTAssertEqual(try field("price").style.text, "1000")
        XCTAssertEqual(shakes, [[.string("price"), .bool(true)]])
    }
}
