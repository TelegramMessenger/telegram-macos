import Foundation
import LoomCore
import XCTest
import LoomTelegram

final class TelegramLibraryCatalogTests: XCTestCase {
    func testBuildingBundledRegistryKeepsStandardAndTelegramFunctionsIsolated() throws {
        let standard = LoomLibraries.standard
        let catalog = try TelegramLibraryCatalog(data: Data(contentsOf: LoomTelegramLibraries.bundledCatalogURL))
        let first = catalog.registry()
        let second = catalog.registry()
        XCTAssertEqual(second.libraries.filter { standard.libraries[$0.key] != nil }, standard.libraries)
        XCTAssertNil(standard.libraries["monetization"])
        XCTAssertNotNil(second.function("monetization.authorizeWithdrawal"))
        XCTAssertNil(second.libraries["mock"])
        XCTAssertNotNil(second.function("ui.confirm", kind: .action))
        XCTAssertNotNil(second.function("ui.confirm", kind: .async))
        first.implement("text.digits") { _ in .string("overridden") }
        XCTAssertEqual(first.callPure("text.digits", [.string("a1b2")]), .string("overridden"))
        XCTAssertEqual(second.callPure("text.digits", [.string("a1b2")]), .string("12"))
        XCTAssertEqual(standard.callPure("text.digits", [.string("a1b2")]), .string("12"))
    }

    func testBundledCatalogPreservesLibraryScopesAndDeclarations() {
        let registry = LoomTelegramLibraries.registry()

        for library in LoomTelegramLibraries.declarations {
            XCTAssertEqual(registry.libraries[library.name], library)
        }
        XCTAssertEqual(registry.libraries["monetization"], LoomTelegramLibraries.library("monetization"))
        XCTAssertTrue(LoomTelegramLibraries.declarations.contains(LoomTelegramLibraries.library("monetization")))
        XCTAssertNil(registry.libraries["mock"])
        XCTAssertEqual(LoomTelegramLibraries.library("mock"), LoomTelegramLibraries.mockups)
        XCTAssertEqual(registry.function("monetization.authorizeWithdrawal")?.sensitive, .money)
    }

    func testLongBindingsDecodeInOrderAndRejectMissingIntegers() {
        let registry = LoomTelegramLibraries.registry()
        var saved: [Int] = []
        registry.bindAction("ai.saveRoutine") { (a: Int, b: Int, c: Int, d: Int, e: Int, f: Int, g: Int, _: LoomCall) in saved = [a, b, c, d, e, f, g] }
        let call = LoomCall(send: { _, _ in })
        registry.callAction("ai.saveRoutine", [1, 2, 3, 4, 5, 6, 7], call)
        registry.callAction("ai.saveRoutine", [7, 6, 5, 4, 3, 2], call)
        XCTAssertEqual(saved, [1, 2, 3, 4, 5, 6, 7])
        registry.declare(LoomLibrary(name: "test", summary: "", functions: [LoomFunction("mixed", ["id", "counts", "name"], optional: 1, summary: ""), LoomFunction("empty", summary: "")]))
        registry.bindPure("test.mixed") { (id: Int64, counts: [Int32], name: String?) in [String(id), String(counts.count), name ?? "none"] }
        XCTAssertEqual(registry.callPure("test.mixed", ["9223372036854775807", [2, 3]]), ["9223372036854775807", "2", "none"])
        XCTAssertEqual(registry.callPure("test.mixed", [1, [2147483648], "x"]), .null)
        registry.bindPure("test.empty") { true }
        XCTAssertEqual(registry.callPure("test.empty", []), true)
        registry.bindPure("assistantSidebar.symbol") { (a: String, b: Int, c: Int, d: String) in [a, String(b), String(c), d] }
        XCTAssertEqual(registry.callPure("assistantSidebar.symbol", ["x", 3, 4, "y"]), ["x", "3", "4", "y"])
        XCTAssertEqual(registry.callPure("assistantSidebar.symbol", ["x", 3, .null, "y"]), .null)
    }

    func testCatalogReadsEscapesAndSkipsNestedMetadataBeforeTheLibraryName() throws {
        let json = #"[{"functions":[{"name":"go","kind":"action","access":"app","summary":"\uD83C\uDF1F\n\"go\"","parameters":["x"],"optional": 1}],"meta":[null,{"x":true}],"name":"test","summary":""}]"#
        let catalog = try TelegramLibraryCatalog(data: Data(json.utf8))
        XCTAssertEqual(catalog.registry().libraries["test"]?.functions, [LoomFunction("test.go", ["x"], optional: 1, kind: .action, access: .app, summary: "🌟\n\"go\"")])
    }

    func testCatalogRejectsInvalidFunctionDeclarations() {
        let invalid = [
            #"{"name":"tap","kind":"action","access":"app","summary":"","future":1e}"#,
            #"{"name":"tap","kind":"action","access":"app","summary":"\uD83C"}"#,
            #"{"name":"tap","kind":"action","access":"app","summary":"","parameters":["x",]}"#,
            #"{"name":"tap","kind":"action","access":"unknown","summary":""}"#,
            #"{"name":"tap","kind":"action","access":"app","sensitive":"unknown","summary":""}"#,
            #"{"name":"tap","kind":"action","access":"app","optional":1,"summary":""}"#,
            #"{"name":"tap","kind":"action","access":"app","parameters":["x"],"optional":1.0,"summary":""}"#,
            #"{"name":"tap","kind":"action","access":"app","access":"public","summary":""}"#,
        ]
        for function in invalid {
            let catalog = #"[{"name":"feature","summary":"","functions":[\#(function)]}]"#
            XCTAssertThrowsError(try TelegramLibraryCatalog(data: Data(catalog.utf8)))
        }
    }
}
