import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class AddContactFlowTests: XCTestCase {
    func testRequiredFieldsAndNoteLimitBlockImport() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.runtime.document.meta["analytics"], .string("contacts.add"))
        XCTAssertEqual(flow.runtime.document.meta["button"], .string("Modal.Create"))

        XCTAssertTrue(flow.runtime.handle("primary"))
        XCTAssertEqual(flow.actions, [["shake", "firstName"], ["shake", "phone"], ["focus", "firstName"]])
        XCTAssertEqual(flow.runtime.value(of: "phoneError"), .string("Contacts.PhoneNumber.Invalid"))
        XCTAssertTrue(flow.requests.isEmpty)

        try flow.enter("  ", in: "firstName")
        try flow.enter("+", in: "phone")
        XCTAssertEqual(flow.runtime.value(of: "phoneError"), .string(""))
        let phone = try flow.field("phone")
        flow.runtime.perform(action: try XCTUnwrap(phone.style.onTap), on: phone)
        XCTAssertEqual(Array(flow.actions.suffix(3)), [["shake", "firstName"], ["shake", "phone"], ["focus", "firstName"]])

        try flow.enter("Ada", in: "firstName")
        try flow.enter("", in: "phone")
        flow.submit()
        XCTAssertEqual(Array(flow.actions.suffix(2)), [["shake", "phone"], ["focus", "phone"]])

        try flow.enter("Ada", in: "firstName")
        try flow.enter("+447700900123", in: "phone")
        try flow.enter(String(repeating: "😀", count: 65), in: "note")
        XCTAssertTrue(flow.runtime.handle("primary"))
        _ = flow.runtime.flush()
        XCTAssertEqual(Array(flow.actions.suffix(2)), [["shake", "note"], ["focus", "note"]])
        XCTAssertTrue(flow.requests.isEmpty)
        XCTAssertEqual(flow.runtime.value(of: "request"), .null)
    }

    func testFormattingImportRetryAndSuccess() throws {
        let flow = try Flow()
        try flow.enter("Ada", in: "firstName")
        try flow.enter("Lovelace", in: "lastName")
        try flow.enter("+447700900123", in: "phone")
        let bold: Value = .list([.record(["type": .string("bold"), "offset": .int(0), "length": .int(7)])])
        try flow.enter("Private note\n#conference", entities: bold, in: "note")
        guard case let .record(options) = try flow.field("note").style.rich else { return XCTFail("the note is not rich") }
        XCTAssertEqual(options["entities"], bold)
        XCTAssertEqual(options["emoji"], .bool(true))
        XCTAssertEqual(flow.formatted, ["+447700900123"])
        XCTAssertEqual(try flow.field("phone").style.text, "+44 7700 900123")
        let expected: [String: Value] = [
            "id": .int(1),
            "firstName": .string("Ada"),
            "lastName": .string("Lovelace"),
            "phone": .string("+44 7700 900123"),
            "note": .string("Private note\n#conference"),
            "noteEntities": bold,
        ]

        flow.submit()
        flow.submit()
        XCTAssertEqual(flow.requests, [.record(expected)])
        flow.reply(at: 0, id: 1)
        XCTAssertEqual(flow.runtime.value(of: "phoneError"), .string("Contacts.PhoneNumber.NotRegistred"))
        XCTAssertEqual(flow.runtime.value(of: "request"), .null)
        XCTAssertEqual(flow.cancelledSubscriptions, [1])
        XCTAssertTrue(flow.actions.isEmpty)

        try flow.enter("Edited", in: "lastName")
        XCTAssertEqual(flow.runtime.value(of: "phoneError"), .string(""))
        flow.submit()
        XCTAssertEqual(flow.requests.count, 2)
        XCTAssertEqual(flow.runtime.value(of: "attempt"), .int(2))
        flow.reply(at: 1, id: 2, peer: "123456789012345")
        XCTAssertEqual(flow.actions, [["chat", "123456789012345"], ["done"]])
        XCTAssertEqual(flow.runtime.value(of: "request"), .null)
        XCTAssertEqual(flow.cancelledSubscriptions, [1, 2])
    }

    func testCancellationAllowsRetryAndClosingCancelsTheImport() throws {
        let flow = try Flow()
        try flow.enter("Ada", in: "firstName")
        try flow.enter("+447700900123", in: "phone")
        flow.submit()
        flow.reply(at: 0, id: 1, cancelled: true)
        XCTAssertEqual(flow.runtime.value(of: "phoneError"), .string(""))
        XCTAssertEqual(flow.runtime.value(of: "request"), .null)
        XCTAssertTrue(flow.actions.isEmpty)

        flow.submit()
        flow.reply(at: 0, id: 1, peer: "100")
        XCTAssertEqual(flow.runtime.value(of: "attempt"), .int(2))
        XCTAssertNotEqual(flow.runtime.value(of: "request"), .null)
        XCTAssertTrue(flow.actions.isEmpty)

        XCTAssertFalse(flow.runtime.handle("close"))
        flow.runtime.stopSources()
        XCTAssertEqual(flow.cancelledSubscriptions, [1, 2])
        XCTAssertTrue(flow.actions.isEmpty)
    }

    private final class Flow {
        private(set) var actions: [[String]] = []
        private(set) var formatted: [String] = []
        private(set) var requests: [Value] = []
        private(set) var cancelledSubscriptions: [Int] = []
        private var replies: [(String, LoomCall)] = []
        private(set) var runtime: LoomRuntime!

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/contacts.add.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            let document = try Document(data: compiled.encoded())
            libraries.implement("contacts.formatPhone") { [weak self] args in
                self?.formatted.append(args[0].text)
                return args[0] == .string("+447700900123") ? .string("+44 7700 900123") : args[0]
            }
            libraries.implementSource("contacts.importPhone") { [weak self] args, call, _ in
                guard case let .record(request) = args[1], let id = request["id"]?.asInt else { return {} }
                self?.requests.append(args[1])
                self?.replies.append((args[0].text, call))
                return { [weak self] in self?.cancelledSubscriptions.append(id) }
            }
            libraries.implementAction("ui.shake") { [weak self] args, _ in self?.actions.append(["shake", args[0].text]) }
            libraries.implementAction("ui.focus") { [weak self] args, _ in self?.actions.append(["focus", args[0].text]) }
            libraries.implementAction("navigate.chat") { [weak self] args, _ in self?.actions.append(["chat", args[0].text]) }
            libraries.implementAction("ui.done") { [weak self] _, _ in self?.actions.append(["done"]) }
            runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
            runtime.activateSources()
        }

        func field(_ id: String) throws -> Element {
            _ = runtime.flush()
            var found: Element?
            runtime.root.forEachDescendant { element in
                if element.style.id == id { found = element }
            }
            return try XCTUnwrap(found)
        }

        func enter(_ value: String, in id: String) throws {
            runtime.writeBinding(try field(id), .string(value))
        }

        func enter(_ value: String, entities: Value, in id: String) throws {
            runtime.writeBinding(try field(id), .string(value), newValue: .record(["text": .string(value), "entities": entities]))
        }

        func submit() {
            XCTAssertTrue(runtime.handle("primary"))
            _ = runtime.flush()
        }

        func reply(at index: Int, id: Int, peer: String? = nil, cancelled: Bool = false) {
            guard replies.indices.contains(index) else { return XCTFail("No import reply at index \(index)") }
            let (event, call) = replies[index]
            call.send(event, [.int(id), peer.map(Value.string) ?? .null, .bool(cancelled)])
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            _ = runtime.flush()
        }
    }
}
