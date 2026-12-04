import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class BusinessMessageFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the enable switch toggles the greeting or away message; Done is enabled only when the draft differs from the saved settings",
        "without a shortcut message the create row opens the message editor; Done with none shakes it",
        "the shortcut preview row (MessageRowItem): the account avatar, the medium title, the message's chatListText with its fonts, strikethrough, custom emoji and spoiler marks, and the message count",
        "a click on the preview opens the editor with the shortcut id; its context menu Remove deletes the shortcut and turns the message off",
        "a pending shortcut without a server id can't be saved or removed until the id arrives",
        "away: always, outside business hours or a custom schedule; custom picks start and end dates and keeps start before end; only-when-offline switch",
        "greeting: the inactivity period selector (7, 14, 21, 28 days)",
        "recipients: all chats except or only selected chats, each list picked through the chat picker and kept separately; a click or the context menu removes a chat",
        "selected recipients with no chats shake the include row and the selected choice on Done",
        "Done saves the draft with the shortcut id, shows the updated toast and closes",
    ]

    private final class Flow {
        let runtime: LoomRuntime
        var calls: [(String, [Value])] { trace.calls }
        private let trace: Trace

        private final class Trace {
            var calls: [(String, [Value])] = []
            var updateShortcut: ((Value) -> Void)?
            var updateRecipients: ((Value) -> Void)?
        }

        init(kind: String, saved: [String: Value] = [:], shortcut: Value = .null, environment: DefaultEnvironment = DefaultEnvironment()) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let path = "BusinessUI/Sources/BusinessUI/Loom/business.message.loom"
            let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let trace = Trace()
            self.trace = trace
            let defaults: [String: Value] = [
                "enabled": .bool(false),
                "shortcutId": .null,
                "recipientMode": .string("all"),
                "include": .list([]),
                "exclude": .list([]),
                "schedule": .string("always"),
                "start": .null,
                "end": .null,
                "offline": .bool(true),
                "period": .int(7),
            ]
            let settings = defaults.merging(saved) { _, value in value }
            libraries.implementSource("businessMessage.data") { _, _, update in
                trace.updateShortcut = { shortcut in
                    update(.record(["saved": .record(settings), "shortcut": shortcut]))
                }
                trace.updateShortcut?(shortcut)
                return { trace.updateShortcut = nil }
            }
            libraries.implementSource("businessMessage.recipients") { args, _, update in
                trace.updateRecipients = update
                update(.list((args[0].asList ?? []).map {
                    .record(["id": $0, "avatar": .string("peer:\($0.text)"), "title": .string("Peer \($0.text)"), "isContact": .bool(true)])
                }))
                return { trace.updateRecipients = nil }
            }
            libraries.implement("businessMessage.now") { _ in .int(1_800_000_000) }
            libraries.implement("businessMessage.dateLabel") { args in .string("Date \(args[0].text)") }

            for action in [
                "businessMessage.openEditor", "businessMessage.deleteShortcut", "businessMessage.pickRecipients", "businessMessage.save",
                "ui.pickDate", "ui.menu", "ui.shake", "ui.toast", "ui.done",
            ] {
                libraries.implementAction(action) { args, _ in trace.calls.append((action, args)) }
            }

            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            runtime = LoomRuntime(document: document, environment: environment, libraries: libraries, trust: .app)
            runtime.set("kind", .string(kind))
            runtime.activateSources()
            flush()
        }

        func row(_ id: String, in element: Element? = nil) -> Element? {
            guard let element = element ?? runtime.root else { return nil }
            if element.style.id == id { return element }
            return element.children.lazy.compactMap { self.row(id, in: $0) }.first
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(row(id))
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            flush()
        }

        func select(_ id: String, index: Int) throws {
            let element = try XCTUnwrap(row(id))
            runtime.perform(action: try XCTUnwrap(element.style.onChange), on: element, arguments: [.int(index)])
            flush()
        }

        func menu(_ id: String) throws {
            let element = try XCTUnwrap(row(id))
            runtime.perform(action: try XCTUnwrap(element.style.onMenu), on: element)
            flush()
        }

        func updateShortcut(_ shortcut: Value) {
            trace.updateShortcut?(shortcut)
            flush()
        }

        func updateRecipients(_ recipients: [Value]) {
            trace.updateRecipients?(.list(recipients))
            flush()
        }

        func event(_ event: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(event, args))
            flush()
        }

        var changed: Bool { runtime.value(of: "changed")?.isTruthy == true }

        var draft: [String: Value] {
            guard case let .record(record)? = runtime.value(of: "draft") else { return [:] }
            return record.dictionary
        }

        private func flush() {
            _ = runtime.flush()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            _ = runtime.flush()
        }
    }

    private func reply(_ id: Value = .int(21)) -> Value {
        .record([
            "id": id,
            "avatar": .string("peer:100"),
            "title": .string("Lab User"),
            "spans": .list([.record(["text": .string("Thanks for your message.")])]),
            "count": .int(2),
        ])
    }

    func testShortcutPreviewShowsTheRichMessageText() throws {
        let spans: Value = .list([
            .record(["text": .string("Bold, ")]),
            .record(["text": .string("italic"), "italic": .bool(true)]),
            .record(["text": .string(" and ")]),
            .record(["text": .string("code"), "mono": .bool(true), "weight": .string("medium")]),
            .record(["text": .string(" "), "strike": .bool(false)]),
            .record(["text": .string("struck"), "strike": .bool(true)]),
            .record(["text": .string(" ⣿⣿⣿ ")]),
            .record(["text": .string("👍"), "emoji": .string("5368324170671202286")]),
        ])
        let preview: Value = .record([
            "id": .int(21), "avatar": .string("peer:100"), "title": .string("Lab User"), "spans": spans, "count": .int(12),
        ])
        let flow = try Flow(kind: "away", saved: ["enabled": .bool(true), "shortcutId": .int(21)], shortcut: preview)
        let row = try XCTUnwrap(flow.row("message"))
        var texts: [Element] = []
        var images: [String] = []
        row.forEachDescendant { element in
            if element.kind == .text { texts.append(element) }
            if element.kind == .image { images.append(element.style.image) }
        }
        XCTAssertEqual(images, ["peer:100"])
        XCTAssertEqual(texts.map { $0.style.text }, ["Lab User", LoomSpans.plainText(spans), "12"])
        XCTAssertEqual(texts[1].style.spans, spans)
        XCTAssertEqual(texts[1].style.lineLimit, 4)
        XCTAssertEqual(texts[0].style.lineLimit, 1)
        XCTAssertEqual(row.style.minHeight, 70)

        try flow.tap("message")
        XCTAssertEqual(flow.calls.last?.0, "businessMessage.openEditor")
        XCTAssertEqual(flow.calls.last?.1, [.int(21)])
        try flow.menu("message")
        XCTAssertEqual(flow.calls.last?.0, "ui.menu")
        guard case let .list(items)? = flow.calls.last?.1.last, case let .record(item)? = items.first else { return XCTFail("no menu items") }
        XCTAssertEqual(item["id"], .int(21))
        XCTAssertEqual(item["destructive"], .bool(true))
    }

    func testMissingShortcutShakesCreateRowAndOpensEditor() throws {
        let flow = try Flow(kind: "away")
        XCTAssertFalse(flow.changed)
        XCTAssertNil(flow.row("create_message"))
        try flow.tap("enabled")
        XCTAssertTrue(flow.changed)
        flow.event("done")
        XCTAssertEqual(flow.calls.map(\.0), ["ui.shake"])
        XCTAssertEqual(flow.calls.last?.1.first, .string("create_message"))
        try flow.tap("create_message")
        XCTAssertEqual(flow.calls.last?.0, "businessMessage.openEditor")
        XCTAssertEqual(flow.calls.last?.1, [.null])
    }

    func testAwaySchedulePicksBothDatesAndSaves() throws {
        let flow = try Flow(kind: "away", saved: ["enabled": .bool(true), "shortcutId": .int(21)], shortcut: reply())
        XCTAssertFalse(flow.changed)
        XCTAssertNotNil(flow.row("only_offline"))
        try flow.tap("schedule_outside")
        XCTAssertEqual(flow.draft["schedule"], .string("outside"))
        try flow.tap("schedule_always")
        XCTAssertFalse(flow.changed)

        try flow.tap("schedule_custom")
        XCTAssertEqual(flow.draft["start"], .int(1_800_000_000))
        XCTAssertEqual(flow.draft["end"], .int(1_800_604_800))
        try flow.tap("start_time")
        XCTAssertEqual(flow.calls.last?.0, "ui.pickDate")
        XCTAssertEqual(flow.calls.last?.1.prefix(2).map { $0 }, [.string("startPicked"), .int(1_800_000_000)])
        flow.event("startPicked", [.int(1_800_700_000)])
        XCTAssertEqual(flow.draft["end"], .int(1_800_786_400))
        try flow.tap("end_time")
        XCTAssertEqual(flow.calls.last?.0, "ui.pickDate")
        XCTAssertEqual(flow.calls.last?.1.prefix(2).map { $0 }, [.string("endPicked"), .int(1_800_786_400)])
        flow.event("endPicked", [.int(1_800_200_000)])
        XCTAssertEqual(flow.draft["start"], .int(1_800_113_600))
        try flow.tap("only_offline")
        XCTAssertEqual(flow.draft["offline"], .bool(false))

        flow.event("done")
        XCTAssertEqual(flow.calls.map(\.0), ["ui.pickDate", "ui.pickDate", "businessMessage.save", "ui.toast", "ui.done"])
        XCTAssertEqual(flow.calls[2].1, [.record(flow.draft), .int(21)])
    }

    func testRecipientsRetainEachListAndRemoveFromEitherMenu() throws {
        let flow = try Flow(kind: "away", saved: [
            "enabled": .bool(true), "shortcutId": .int(21), "exclude": .list([.string("101")]),
        ], shortcut: reply())
        try flow.tap("recipient_selected")
        flow.event("done")
        XCTAssertEqual(flow.calls.map(\.0), ["ui.shake", "ui.shake"])
        XCTAssertEqual(flow.calls.map { $0.1[0] }, [.string("include_chats"), .string("recipient_selected")])

        try flow.tap("include_chats")
        XCTAssertEqual(flow.calls.last?.1, [.string("recipientsPicked"), .string("selected"), .list([])])
        flow.event("recipientsPicked", [.string("selected"), .list([.string("201"), .string("202")])])
        try flow.tap("201")
        XCTAssertEqual(flow.calls.last?.0, "ui.menu")
        XCTAssertEqual(flow.calls.last?.1.first, .string("recipientRemoved"))
        flow.event("recipientRemoved", [.list([.string("selected"), .string("201")])])
        XCTAssertNil(flow.row("201"))
        XCTAssertNotNil(flow.row("202"))
        XCTAssertEqual(flow.draft["include"], .list([.string("202")]))

        try flow.tap("recipient_all")
        XCTAssertFalse(flow.changed)
        XCTAssertNil(flow.row("202"))
        try flow.menu("101")
        XCTAssertEqual(flow.calls.last?.0, "ui.menu")
        flow.event("recipientRemoved", [.list([.string("all"), .string("101")])])
        XCTAssertEqual(flow.draft["exclude"], .list([]))
        try flow.tap("recipient_selected")
        XCTAssertNotNil(flow.row("202"))
        flow.event("done")
        XCTAssertEqual(flow.calls.suffix(3).map(\.0), ["businessMessage.save", "ui.toast", "ui.done"])
    }

    func testRecipientSubtitlesUseTheLanguageAtDelivery() throws {
        let recipients: [Value] = [
            .record(["id": "1", "title": "Alice", "isContact": true]),
            .record(["id": "2", "title": "Bob", "isContact": false]),
            .record(["id": "3", "title": "New chats", "isContact": .null]),
            .record(["id": "4", "title": "Older record", "status": "Saved subtitle"]),
        ]
        let ids: Value = .list(["1", "2", "3", "4"])
        let environment = DefaultEnvironment(strings: ["Business.Message.Contact": "contact", "Business.Message.NonContact": "non contact"])
        let flow = try Flow(kind: "away", saved: ["enabled": true, "exclude": ids], environment: environment)
        flow.updateRecipients(recipients)

        func texts(_ id: String) throws -> [String] {
            let row = try XCTUnwrap(flow.row(id))
            var texts: [String] = []
            row.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
            return texts
        }
        XCTAssertEqual(try texts("1"), ["Alice", "contact"])
        XCTAssertEqual(try texts("2"), ["Bob", "non contact"])
        XCTAssertEqual(try texts("3"), ["New chats"])
        XCTAssertEqual(try texts("4"), ["Older record", "Saved subtitle"])

        environment.strings = ["Business.Message.Contact": "Updated contact", "Business.Message.NonContact": "Updated non contact"]
        flow.runtime.refreshEnvironment()
        _ = flow.runtime.flush()
        XCTAssertEqual(try texts("1"), ["Alice", "contact"])
        XCTAssertEqual(try texts("2"), ["Bob", "non contact"])

        flow.updateRecipients(recipients)
        XCTAssertEqual(try texts("1"), ["Alice", "Updated contact"])
        XCTAssertEqual(try texts("2"), ["Bob", "Updated non contact"])
        XCTAssertEqual(try texts("3"), ["New chats"])
        XCTAssertEqual(try texts("4"), ["Older record", "Saved subtitle"])
    }

    func testGreetingInactivityAndShortcutRemoval() throws {
        let flow = try Flow(kind: "greetings", saved: [
            "enabled": .bool(true), "shortcutId": .int(21), "recipientMode": .string("selected"),
        ], shortcut: reply())
        XCTAssertFalse(flow.changed)
        XCTAssertNotNil(flow.row("schedule_always"))
        XCTAssertNotNil(flow.row("schedule_outside"))
        XCTAssertNil(flow.row("only_offline"))
        XCTAssertNil(flow.row("start_time"))
        XCTAssertNil(flow.row("end_time"))
        try flow.tap("schedule_custom")
        XCTAssertNotNil(flow.row("start_time"))
        XCTAssertNotNil(flow.row("end_time"))
        XCTAssertFalse(flow.changed)
        try flow.tap("start_time")
        XCTAssertEqual(flow.calls.last?.1.first, .string("startPicked"))
        try flow.tap("end_time")
        XCTAssertEqual(flow.calls.last?.1.first, .string("endPicked"))
        try flow.select("period", index: 2)
        XCTAssertTrue(flow.changed)
        XCTAssertEqual(flow.draft["period"], .int(21))
        try flow.tap("message")
        XCTAssertEqual(flow.calls.last?.1, [.int(21)])
        try flow.menu("message")
        XCTAssertEqual(flow.calls.last?.0, "ui.menu")
        XCTAssertEqual(flow.calls.last?.1.first, .string("shortcutRemoved"))
        flow.event("shortcutRemoved", [.int(21)])
        XCTAssertEqual(flow.draft["enabled"], .bool(false))
        XCTAssertNil(flow.row("message"))
        flow.event("done")
        XCTAssertEqual(flow.calls.map(\.0), [
            "ui.pickDate", "ui.pickDate", "businessMessage.openEditor", "ui.menu", "businessMessage.deleteShortcut", "businessMessage.save", "ui.toast", "ui.done",
        ])
        XCTAssertEqual(flow.calls[5].1, [.record(flow.draft), .null])
    }

    func testGreetingSavesSelectedChatsAndInactivityPeriod() throws {
        let flow = try Flow(kind: "greetings", shortcut: reply())
        try flow.tap("enabled")
        try flow.tap("recipient_selected")
        try flow.tap("include_chats")
        flow.event("recipientsPicked", [.string("selected"), .list([.string("201")])])
        try flow.select("period", index: 3)
        flow.event("done")

        XCTAssertEqual(flow.draft["period"], .int(28))
        XCTAssertEqual(flow.draft["include"], .list([.string("201")]))
        XCTAssertEqual(flow.calls.map(\.0), ["businessMessage.pickRecipients", "businessMessage.save", "ui.toast", "ui.done"])
        XCTAssertEqual(flow.calls.first { $0.0 == "businessMessage.save" }?.1, [.record(flow.draft), .int(21)])
    }

    func testPendingShortcutCannotSaveUntilItHasServerId() throws {
        let flow = try Flow(kind: "greetings", shortcut: reply(.null))
        try flow.tap("enabled")
        flow.event("done")
        XCTAssertEqual(flow.calls.map(\.0), ["ui.shake"])
        XCTAssertEqual(flow.calls.last?.1.first, .string("message"))
        try flow.menu("message")
        XCTAssertEqual(flow.calls.count, 1)

        try flow.select("period", index: 1)
        flow.updateShortcut(reply())
        XCTAssertEqual(flow.draft["period"], .int(14))
        flow.event("done")
        XCTAssertEqual(flow.calls.suffix(3).map(\.0), ["businessMessage.save", "ui.toast", "ui.done"])
    }
}
