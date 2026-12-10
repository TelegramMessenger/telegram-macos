import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class NewContactFlowTests: XCTestCase {
    private final class Flow {
        let document: Document
        let runtime: LoomRuntime
        var updateCandidate: ((Value) -> Void)?
        var reply: LoomCall?
        var calls: [(String, [Value])] = []

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.newcontact.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            runtime = LoomRuntime(document: document, initialState: ["peerId": .string("42")], trust: .app)
            libraries.implementSource("contacts.candidate") { [weak self] args, _, update in
                self?.calls.append(("candidate", args))
                self?.updateCandidate = update
                return { [weak self] in self?.calls.append(("cancelCandidate", [])) }
            }
            libraries.implementAction("contacts.add") { [weak self] args, call in
                self?.calls.append(("add", args))
                self?.reply = call
            }
            for name in ["shake", "info", "done"] {
                libraries.implementAction("ui.\(name)") { [weak self] args, _ in self?.calls.append((name, args)) }
            }
            runtime.libraries = libraries
            runtime.activateSources()
        }

        func showCandidate(firstName: String = "Avery", phone: String? = nil, canSharePhone: Bool = false) {
            updateCandidate?(.record([
                "firstName": .string(firstName), "lastName": .string("Rivera"),
                "phone": phone.map(Value.string) ?? .null, "displayPhone": phone == nil ? .null : .string("+1 415-555-0123"),
                "avatar": .string("peer:42"), "addExceptionWhenAddingContact": .bool(canSharePhone),
            ]))
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            var result: Element?
            runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
            return result
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(element(id))
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        }

        func respond(_ status: String) throws {
            try XCTUnwrap(reply).send("contactAdded", [.string(status)])
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    func testLoadsCandidateOnceIntoDraftAndTracksPhonePrivacy() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.document.meta["presentation"], .string("modal"))
        XCTAssertEqual(flow.document.meta["width"], .int(300))
        XCTAssertEqual(flow.document.meta["analytics"], .string("contacts.add_known_user"))
        XCTAssertEqual(flow.calls.map(\.0), ["candidate"])
        XCTAssertEqual(flow.calls.first?.1, [.string("42")])
        XCTAssertTrue(flow.runtime.handle("primary"))
        XCTAssertNil(flow.element("firstName"))

        flow.showCandidate(canSharePhone: true)
        XCTAssertEqual(flow.runtime.value(of: "firstName"), .string("Avery"))
        XCTAssertEqual(flow.runtime.value(of: "lastName"), .string("Rivera"))
        XCTAssertNotNil(flow.element("phoneHelp"))
        XCTAssertEqual(flow.runtime.value(of: "sharePhone"), .bool(false))
        try flow.tap("sharePhone")
        XCTAssertEqual(flow.runtime.value(of: "sharePhone"), .bool(true))

        flow.runtime.set("firstName", .string("Edited"))
        flow.showCandidate(firstName: "Updated on server", phone: "14155550123")
        XCTAssertEqual(flow.runtime.value(of: "firstName"), .string("Edited"))
        XCTAssertNil(flow.element("phoneHelp"))
        XCTAssertNil(flow.element("sharePhone"))
        XCTAssertEqual(flow.runtime.value(of: "sharePhone"), .bool(false))
        flow.runtime.stopSources()
        XCTAssertEqual(flow.calls.map(\.0), ["candidate", "cancelCandidate"])
    }

    func testValidatesNamesAndNotesAndSubmitsTheDraftOnce() throws {
        let flow = try Flow()
        flow.showCandidate(canSharePhone: true)
        flow.runtime.set("firstName", .string("  "))
        XCTAssertTrue(flow.runtime.handle("primary"))
        XCTAssertEqual(flow.calls.last?.0, "shake")
        XCTAssertEqual(flow.calls.last?.1, [.string("firstName")])

        flow.runtime.set("firstName", .string("Avery"))
        flow.runtime.set("note", .string(String(repeating: "😀", count: 65)))
        XCTAssertTrue(flow.runtime.handle("primary"))
        XCTAssertEqual(flow.calls.last?.0, "shake")
        XCTAssertEqual(flow.calls.last?.1, [.string("note")])

        flow.runtime.set("note", .string("Met at #WWDC"))
        let bold: Value = .list([.record(["type": .string("bold"), "offset": .int(0), "length": .int(3)])])
        XCTAssertTrue(flow.runtime.handle("input", [.string("note"), .string("Met at #WWDC"), bold]))
        XCTAssertTrue(flow.runtime.handle("input", [.string("firstName"), .string("Avery")]))
        XCTAssertEqual(flow.runtime.value(of: "noteEntities"), bold)
        try flow.tap("sharePhone")
        try flow.tap("lastName")
        XCTAssertEqual(flow.calls.last?.1, [.string("contactAdded"), .string("42"), .string("Avery"), .string("Rivera"), .string(""), .string("Met at #WWDC"), .bool(true), bold])
        XCTAssertTrue(flow.runtime.handle("primary"))
        XCTAssertTrue(flow.runtime.handle("close"))
        XCTAssertEqual(flow.runtime.value(of: "saving"), .bool(true))
        XCTAssertEqual(flow.calls.map(\.0), ["candidate", "shake", "shake", "add"])
        try flow.respond("saved")
        XCTAssertEqual(flow.calls.map(\.0), ["candidate", "shake", "shake", "add", "done"])
        XCTAssertEqual(flow.runtime.value(of: "saving"), .bool(false))
    }

    func testFailureAndCancellationAllowRetryWithoutLosingEdits() throws {
        let flow = try Flow()
        flow.showCandidate(phone: "14155550123")
        flow.runtime.set("lastName", .string(""))
        flow.runtime.set("note", .string("A private note"))
        XCTAssertTrue(flow.runtime.handle("primary"))
        XCTAssertEqual(flow.calls.last?.1, [.string("contactAdded"), .string("42"), .string("Avery"), .string(""), .string("14155550123"), .string("A private note"), .bool(false), .list([])])
        try flow.respond("failed")
        XCTAssertEqual(flow.calls.last?.1, [.string("Error.AnError")])
        XCTAssertEqual(flow.runtime.value(of: "saving"), .bool(false))
        XCTAssertTrue(flow.runtime.handle("primary"))
        try flow.respond("cancelled")
        XCTAssertEqual(flow.calls.map(\.0), ["candidate", "add", "info", "add"])
        XCTAssertEqual(flow.runtime.value(of: "note"), .string("A private note"))
        XCTAssertEqual(flow.runtime.value(of: "saving"), .bool(false))
        XCTAssertTrue(flow.runtime.handle("close"))
        XCTAssertEqual(flow.calls.last?.0, "done")
    }
}
