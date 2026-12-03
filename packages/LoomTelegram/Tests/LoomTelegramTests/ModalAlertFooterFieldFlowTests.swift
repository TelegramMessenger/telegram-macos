import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ModalAlertFooterFieldFlowTests: XCTestCase {
    static let behaviours = [
        "1. The bundle declares meta richField; without it (a stale bundle) the host keeps the legacy footer1 row",
        "2. The field is drawn in footer1's place, after the footer row and before the footerBottomInset spacer, as a .singleItem card (Card(trailing: 0), RichInputRow 14/12 insets)",
        "3. Legacy InputTextDataRowItem arguments: inputPlaceholder, limit (app config, 70), hasEmoji (emoji button), no transformations, counter when limit > 5",
        "4. The field starts from the record's text and entities once per field revision; a theme refresh (same revision) keeps what was typed",
        "5. Typing updates the text binding and the entities from the field's input event",
        "6. The confirm reads the value: primary and Return complete with action confirm, the selection, fieldText and fieldEntities",
        "7. Return in the field (submit) runs the primary action once",
        "8. Cancel completes without reading the field",
        "9. Modals without a field render no field and keep their confirm result unchanged",
    ]

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("AlertsUI/Sources/AlertsUI/Loom/alerts.modal.loom"), encoding: .utf8)
    }

    private func field(revision: Int = 0, text: String = "", entities: [Value] = [], limit: Int = 70) -> Value {
        .record([
            "revision": .int(revision),
            "id": .string("footer1Field"),
            "placeholder": .string("Verification description"),
            "limit": .int(limit),
            "emoji": .bool(true),
            "transforms": .bool(false),
            "text": .string(text),
            "entities": .list(entities),
        ])
    }

    private func record(revision: Int = 1, footerKey: String = "modalAlert:footer:0", field: Value? = nil) -> Value {
        var fields: [String: Value] = [
            "ready": .bool(true),
            "revision": .int(revision),
            "bgColor": .string("background"),
            "alignment": .string("center"),
            "infoSpans": .list([.record(["text": .string("Verify this bot?")])]),
            "infoColor": .string("#333333ff"),
            "closeOnInfoLink": .bool(true),
            "options": .list([]),
            "descSpans": .list([]),
            "descOnlyWhenEnabled": .bool(false),
            "disclaimer": .string(""),
            "headerKey": .string(""),
            "footerKey": .string(footerKey),
            "footer1Key": .string(""),
            "footerBottomInset": .double(20),
            "ok": .string("Verify"),
            "okColor": .string("accentText"),
            "okTint": .string("accent"),
            "okFitWidth": .double(60),
            "hasSecond": .bool(true),
            "second": .string("Cancel"),
            "secondColor": .string("#333333ff"),
            "secondFitWidth": .double(70),
            "isThird": .bool(false),
            "stacksButtons": .bool(false),
        ]
        if let field { fields["field"] = field }
        return .record(fields)
    }

    private struct Env {
        let document: Document
        let runtime: LoomRuntime
        let calls: () -> [String]
        let doneValues: () -> [Value]
        let push: (Value) -> Void
    }

    private func makeRuntime(initial: Value) throws -> Env {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var doneValues: [Value] = []
        var pushUpdate: ((Value) -> Void)?
        libraries.implementSource("modalAlert.state") { _, _, update in
            pushUpdate = update
            update(initial)
            return {}
        }
        libraries.implementAction("modalAlert.openLink") { _, _ in }
        libraries.implementAction("ui.done") { args, _ in
            calls.append("done")
            doneValues.append(args.first ?? .null)
        }
        libraries.implementAction("ui.shake") { args, _ in calls.append("shake:" + args[0].text) }
        libraries.implementAction("ui.beep") { _, _ in calls.append("beep") }
        libraries.implementAction("ui.pass") { _, _ in calls.append("pass") }
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return Env(document: doc, runtime: runtime, calls: { calls }, doneValues: { doneValues }, push: { pushUpdate?($0) })
    }

    private func elementsById(_ runtime: LoomRuntime) -> [String: Element] {
        var ids: [String: Element] = [:]
        func visit(_ e: Element) {
            if !e.style.id.isEmpty { ids[e.style.id] = e }
            e.children.forEach(visit)
        }
        visit(runtime.root)
        return ids
    }

    private func order(_ runtime: LoomRuntime) -> [String] {
        var ids: [String] = []
        func visit(_ e: Element) {
            if !e.style.id.isEmpty { ids.append(e.style.id) }
            e.children.forEach(visit)
        }
        visit(runtime.root)
        return ids
    }

    private func confirm(_ text: String, _ entities: [Value]) -> Value {
        .record(["action": .string("confirm"), "selected": .list([]), "fieldText": .string(text), "fieldEntities": .list(entities)])
    }

    private let emoji: Value = .record(["type": .string("customEmoji"), "offset": .int(5), "length": .int(2), "text": .string("🙂"), "fileId": .string("5368324170671202286")])

    func testBundleDeclaresRichField() throws {
        let env = try makeRuntime(initial: record(field: field()))
        XCTAssertEqual(env.document.meta["richField"]?.isTruthy, true, Self.behaviours[0])
    }

    func testFieldSitsInFooter1PlaceWithLegacyArguments() throws {
        let env = try makeRuntime(initial: record(field: field()))
        let ids = elementsById(env.runtime)
        let input = try XCTUnwrap(ids["footer1Field"], Self.behaviours[1])
        XCTAssertNil(ids["footer1"], Self.behaviours[1])
        let sequence = order(env.runtime)
        let footerIndex = try XCTUnwrap(sequence.firstIndex(of: "footer"))
        let fieldIndex = try XCTUnwrap(sequence.firstIndex(of: "footer1Field"))
        let primaryIndex = try XCTUnwrap(sequence.firstIndex(of: "primary"))
        XCTAssertLessThan(footerIndex, fieldIndex, Self.behaviours[1])
        XCTAssertLessThan(fieldIndex, primaryIndex, Self.behaviours[1])

        XCTAssertEqual(input.style.placeholder, "Verification description", Self.behaviours[2])
        XCTAssertEqual(input.style.limit, 70, Self.behaviours[2])
        guard case let .record(options) = input.style.rich else { return XCTFail(Self.behaviours[2]) }
        XCTAssertEqual(options["emoji"], .bool(true), Self.behaviours[2])
        XCTAssertEqual(options["transforms"], .bool(false), Self.behaviours[2])
        XCTAssertEqual(options["counter"], .bool(true), Self.behaviours[2])

        let small = try makeRuntime(initial: record(field: field(limit: 5)))
        let smallInput = try XCTUnwrap(elementsById(small.runtime)["footer1Field"])
        guard case let .record(smallOptions) = smallInput.style.rich else { return XCTFail(Self.behaviours[2]) }
        XCTAssertEqual(smallOptions["counter"], .bool(false), Self.behaviours[2])
    }

    func testSeedsOncePerRevisionAndKeepsTypedTextOnRefresh() throws {
        let env = try makeRuntime(initial: record(field: field(text: "Seed", entities: [])))
        XCTAssertEqual(env.runtime.value(of: "fieldText"), .string("Seed"), Self.behaviours[3])

        let input = try XCTUnwrap(elementsById(env.runtime)["footer1Field"])
        env.runtime.writeBinding(input, .string("Team 🙂"), newValue: .record(["entities": .list([emoji])]))
        _ = env.runtime.flush()
        XCTAssertEqual(env.runtime.value(of: "fieldText"), .string("Team 🙂"), Self.behaviours[4])
        XCTAssertEqual(env.runtime.value(of: "fieldEntities"), .list([emoji]), Self.behaviours[4])

        env.push(record(field: field(text: "Seed", entities: [])))
        _ = env.runtime.flush()
        XCTAssertEqual(env.runtime.value(of: "fieldText"), .string("Team 🙂"), Self.behaviours[3])
        XCTAssertEqual(env.runtime.value(of: "fieldEntities"), .list([emoji]), Self.behaviours[3])

        env.push(record(revision: 2, field: field(revision: 1, text: "", entities: [])))
        _ = env.runtime.flush()
        XCTAssertEqual(env.runtime.value(of: "fieldText"), .string(""), Self.behaviours[3])
        XCTAssertEqual(env.runtime.value(of: "fieldEntities"), .list([]), Self.behaviours[3])
    }

    func testPrimaryConfirmsWithTheFieldValue() throws {
        let env = try makeRuntime(initial: record(field: field()))
        let input = try XCTUnwrap(elementsById(env.runtime)["footer1Field"])
        env.runtime.writeBinding(input, .string("Team 🙂"), newValue: .record(["entities": .list([emoji])]))
        _ = env.runtime.flush()
        let primary = try XCTUnwrap(elementsById(env.runtime)["primary"])
        env.runtime.perform(action: try XCTUnwrap(primary.style.onTap), on: primary)
        _ = env.runtime.flush()
        XCTAssertEqual(env.doneValues(), [confirm("Team 🙂", [emoji])], Self.behaviours[5])
    }

    func testReturnConfirmsWithTheFieldValue() throws {
        let env = try makeRuntime(initial: record(field: field()))
        let input = try XCTUnwrap(elementsById(env.runtime)["footer1Field"])
        env.runtime.writeBinding(input, .string("Official"), newValue: .record(["entities": .list([])]))
        _ = env.runtime.flush()
        _ = env.runtime.handle("key", [.string("return")])
        _ = env.runtime.flush()
        XCTAssertEqual(env.doneValues(), [confirm("Official", [])], Self.behaviours[5])
    }

    func testSubmitRunsPrimaryOnce() throws {
        let env = try makeRuntime(initial: record(field: field()))
        let input = try XCTUnwrap(elementsById(env.runtime)["footer1Field"])
        env.runtime.perform(action: try XCTUnwrap(input.style.onTap), on: input)
        _ = env.runtime.flush()
        _ = env.runtime.handle("submit", [.string("footer1Field")])
        _ = env.runtime.flush()
        XCTAssertEqual(env.calls(), ["done"], Self.behaviours[6])
        XCTAssertEqual(env.doneValues(), [confirm("", [])], Self.behaviours[6])
    }

    func testCancelDoesNotReadTheField() throws {
        let env = try makeRuntime(initial: record(field: field(text: "Draft")))
        let secondary = try XCTUnwrap(elementsById(env.runtime)["secondary"])
        env.runtime.perform(action: try XCTUnwrap(secondary.style.onTap), on: secondary)
        _ = env.runtime.flush()
        XCTAssertEqual(env.doneValues(), [.record(["action": .string("cancel")])], Self.behaviours[7])
    }

    func testPlainFooterRequiresTextAndConfirmsTheEditedTitle() throws {
        let field: Value = .record([
            "revision": .int(0), "id": .string("footerField"), "plain": .bool(true),
            "placeholder": .string("Collection name"), "limit": .int(16),
            "text": .string("Original"), "entities": .list([]),
        ])
        let env = try makeRuntime(initial: record(footerKey: "", field: field))
        let input = try XCTUnwrap(elementsById(env.runtime)["footerField"])
        XCTAssertNil(elementsById(env.runtime)["footer"])
        XCTAssertEqual(input.style.limit, 16)
        XCTAssertEqual(input.style.text, "Original")

        env.runtime.writeBinding(input, .string(""))
        _ = env.runtime.flush()
        _ = env.runtime.handle("key", [.string("return")])
        _ = env.runtime.flush()
        XCTAssertEqual(env.calls(), ["shake:footerField"])
        XCTAssertTrue(env.doneValues().isEmpty)

        let edited = try XCTUnwrap(elementsById(env.runtime)["footerField"])
        env.runtime.writeBinding(edited, .string("New title"))
        _ = env.runtime.flush()
        _ = env.runtime.handle("submit", [.string("footerField")])
        _ = env.runtime.flush()
        XCTAssertEqual(env.doneValues(), [confirm("New title", [])])
    }

    func testModalsWithoutAFieldAreUnchanged() throws {
        let env = try makeRuntime(initial: record())
        let ids = elementsById(env.runtime)
        XCTAssertNil(ids["footer1Field"], Self.behaviours[8])
        XCTAssertNotNil(ids["footer"], Self.behaviours[8])
        let primary = try XCTUnwrap(ids["primary"])
        env.runtime.perform(action: try XCTUnwrap(primary.style.onTap), on: primary)
        _ = env.runtime.flush()
        XCTAssertEqual(env.doneValues(), [.record(["action": .string("confirm"), "selected": .list([])])], Self.behaviours[8])
    }
}
