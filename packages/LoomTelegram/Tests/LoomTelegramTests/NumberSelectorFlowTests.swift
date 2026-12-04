import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class NumberSelectorFlowTests: XCTestCase {
    private final class Calls {
        var parsed: [Value] = []
        var formatted: [Value] = []
        var results: [Value] = []
    }

    private func screen(base: Value = .null, placeholder: String = "Enter number", format: @escaping (Int) -> String = {
        [1234: "1,234", 12345: "12,345"][$0] ?? String($0)
    }) throws -> (LoomRuntime, Calls) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("InputDataUI/Sources/InputDataUI/Loom/input.number.loom"), encoding: .utf8)
        let builtins = LoomTelegramLibraries.registry()
        let libraries = LoomTelegramLibraries.registry()
        let calls = Calls()
        libraries.implement("text.number") { args in
            calls.parsed.append(contentsOf: args)
            return builtins.callPure("text.number", args)
        }
        libraries.implement("format.number") { args in
            calls.formatted.append(contentsOf: args)
            guard let number = args.first?.asInt else { return .null }
            return .string(format(number))
        }
        libraries.implementAction("ui.done") { args, _ in
            calls.results.append(contentsOf: args)
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["width"], .int(300))
        XCTAssertEqual(document.meta["height"], .int(300))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["analytics"], .string("app.number_input"))
        let runtime = LoomRuntime(document: document, initialState: ["base": base, "placeholder": .string(placeholder)], libraries: libraries, trust: .app)
        XCTAssertTrue(runtime.handle("appear"))
        _ = runtime.flush()
        return (runtime, calls)
    }

    private func input(in runtime: LoomRuntime) throws -> Element {
        func find(_ element: Element) -> Element? {
            if element.style.id == "value" { return element }
            return element.children.lazy.compactMap(find).first
        }
        return try XCTUnwrap(find(runtime.root))
    }

    func testFormatsEditsAndSubmitsTheNumber() throws {
        let (runtime, calls) = try screen(base: .int(1234))
        let field = try input(in: runtime)
        XCTAssertEqual(field.style.placeholder, "Enter number")
        XCTAssertEqual(field.style.limit, 5)
        XCTAssertEqual(runtime.value(of: "value"), .string("1,234"))

        runtime.writeBinding(field, .string("0"))
        XCTAssertEqual(runtime.value(of: "value"), .string("1"))
        runtime.writeBinding(field, .string("12a34"))
        XCTAssertEqual(runtime.value(of: "value"), .string("1,234"))
        runtime.writeBinding(field, .string("12345"))
        XCTAssertEqual(runtime.value(of: "value"), .string("12,345"))

        runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
        XCTAssertEqual(calls.parsed, [.string("0"), .string("12a34"), .string("12345")])
        XCTAssertEqual(calls.formatted, [.int(1234), .int(1), .int(1234), .int(12345)])
        XCTAssertEqual(calls.results, [.int(12345)])
        XCTAssertEqual(runtime.value(of: "base"), .int(12345))
    }

    func testAnAbsentValueOrClearedFieldReturnsNil() throws {
        let (empty, emptyCalls) = try screen()
        XCTAssertEqual(empty.value(of: "value"), .string(""))
        XCTAssertFalse(empty.handle("close"))
        XCTAssertFalse(empty.handle("closeButton"))
        XCTAssertTrue(emptyCalls.results.isEmpty)
        XCTAssertTrue(empty.handle("primary"))
        XCTAssertEqual(emptyCalls.results, [.null])
        XCTAssertTrue(emptyCalls.formatted.isEmpty)

        let (prefilled, calls) = try screen(base: .int(25))
        prefilled.writeBinding(try input(in: prefilled), .string(""))
        XCTAssertEqual(prefilled.value(of: "value"), .string(""))
        XCTAssertEqual(prefilled.value(of: "base"), .null)
        XCTAssertTrue(prefilled.handle("primary"))
        XCTAssertEqual(calls.parsed, [.string("")])
        XCTAssertEqual(calls.results, [.null])
    }

    func testSaveKeepsTheOriginalNumberWhenTheDisplayCannotBeParsedAsASCIIDigits() throws {
        let (runtime, calls) = try screen(base: .int(1234), format: { _ in "١٬٢٣٤" })
        XCTAssertEqual(runtime.value(of: "value"), .string("١٬٢٣٤"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.formatted, [.int(1234)])
        XCTAssertTrue(calls.parsed.isEmpty)
        XCTAssertEqual(calls.results, [.int(1234)])

        let (zero, zeroCalls) = try screen(base: .int(0))
        XCTAssertEqual(zero.value(of: "value"), .string("0"))
        XCTAssertTrue(zero.handle("primary"))
        XCTAssertEqual(zeroCalls.results, [.int(0)])
    }

    func testLegacyVariantsFieldStructureAndLimit() throws {
        let cases: [(Value, String)] = [(.null, ""), (.int(25), "25"), (.int(1234), "1,234")]
        for (base, expected) in cases {
            let (runtime, _) = try screen(base: base, placeholder: "EditInvitation.EnterNumber")
            var items: [Element] = []
            runtime.root.forEachDescendant { if $0.kind == .textField || $0.kind == .text { items.append($0) } }
            XCTAssertEqual(items.map(\.kind), [.textField])
            XCTAssertEqual(items[0].style.id, "value")
            XCTAssertFalse(items[0].style.secure)
            XCTAssertEqual(items[0].style.placeholder, "EditInvitation.EnterNumber")
            XCTAssertEqual(items[0].style.limit, 5)
            XCTAssertEqual(runtime.value(of: "value"), .string(expected))
        }
    }
}
