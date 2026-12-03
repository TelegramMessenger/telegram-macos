import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class FormCapabilityTests: XCTestCase {
    func testDateAndTimeMatchTheLegacyDateFormatters() {
        let f = LoomLibraries.standard
        let legacyDateTime = DateFormatter()
        legacyDateTime.doesRelativeDateFormatting = true
        legacyDateTime.dateStyle = .medium
        legacyDateTime.timeStyle = .short
        let legacyTime = DateFormatter()
        legacyTime.dateStyle = .none
        legacyTime.timeStyle = .short
        let now = Date().timeIntervalSince1970.rounded()
        for seconds in [now, now + 86400, now - 86400, now + 86400 * 40, 1_800_000_000] {
            let date = Date(timeIntervalSince1970: seconds)
            XCTAssertEqual(f.callPure("format.dateTime", [.int(Int(seconds))]), .string(legacyDateTime.string(from: date)))
            XCTAssertEqual(f.callPure("format.time", [.double(seconds)]), .string(legacyTime.string(from: date)))
        }
        XCTAssertEqual(f.callPure("format.dateTime", [.null]), .null)
        XCTAssertEqual(f.callPure("format.time", [.string("soon")]), .null)
        XCTAssertEqual(f.function("format.dateTime")?.access, .public)
    }

    func testMenuItemsReplyWithTheirIdOrIndex() {
        let items = LoomMenuItem.parse(.list([
            .string("Every hour"),
            .record(["title": .string("Every day"), "id": .int(1440)]),
            .record(["separator": .bool(true)]),
            .record(["title": .string("Remove"), "id": .string("remove"), "destructive": .bool(true), "icon": .string("menu_delete")]),
            .record(["title": .string("Plain"), "id": .null]),
        ]))
        XCTAssertEqual(items.map { $0.title }, ["Every hour", "Every day", "", "Remove", "Plain"])
        XCTAssertEqual(items.map { $0.reply }, [.int(0), .int(1440), .int(2), .string("remove"), .int(4)])
        XCTAssertEqual(items.map { $0.separator }, [false, false, true, false, false])
        XCTAssertEqual(items.map { $0.destructive }, [false, false, false, true, false])
        XCTAssertEqual(items.map { $0.icon }, [nil, nil, nil, "menu_delete", nil])
        XCTAssertEqual(LoomMenuItem.parse(.string("x")), [])
    }

    func testMenuItemsCarryPeerRows() {
        let items = LoomMenuItem.parse(.list([
            .record(["title": .string("Send as..."), "enabled": .bool(false)]),
            .record(["title": .string("Lab News"), "id": .int(1), "avatar": .string("peer:42"), "status": .string("1,250 subscribers"), "ring": .bool(true)]),
            .record(["title": .string("Lab Group"), "id": .int(2), "avatar": .string("peer:43"), "status": .string("group"), "lock": .bool(true)]),
        ]))
        XCTAssertEqual(items.map { $0.avatar }, ["", "peer:42", "peer:43"])
        XCTAssertEqual(items.map { $0.status }, ["", "1,250 subscribers", "group"])
        XCTAssertEqual(items.map { $0.ring }, [false, true, false])
        XCTAssertEqual(items.map { $0.lock }, [false, false, true])
        XCTAssertEqual(items.map { $0.reply }, [.int(0), .int(1), .int(2)])
    }

    func testMenuItemsCarryAccountRows() {
        let items = LoomMenuItem.parse(.list([
            .record(["title": .string("Work"), "id": .int(0), "image": .string("mainMenuAccount:1"), "badge": .string("12"), "badgeSpace": .bool(true)]),
            .record(["title": .string("Quiet"), "id": .int(1), "image": .string("mainMenuAccount:2"), "badge": .string(""), "badgeSpace": .bool(true)]),
            .record(["title": .string("Lock Telegram"), "id": .int(2), "icon": .string("menu_lock")]),
        ]))
        XCTAssertEqual(items.map { $0.image }, ["mainMenuAccount:1", "mainMenuAccount:2", ""])
        XCTAssertEqual(items.map { $0.badge }, ["12", "", ""])
        XCTAssertEqual(items.map { $0.badgeSpace }, [true, true, false])
        XCTAssertEqual(items.map { $0.icon }, [nil, nil, "menu_lock"])
    }

    func testMenuItemsCarrySubmenus() {
        let items = LoomMenuItem.parse(.list([
            .record(["title": .string("Mute"), "icon": .string("menu_mute"), "items": .list([
                .record(["title": .string("For 1 Hour"), "id": .int(3600)]),
                .record(["separator": .bool(true)]),
                .record(["title": .string("Forever"), "id": .string("forever")]),
            ])]),
            .record(["title": .string("Remove"), "id": .string("remove")]),
        ]))
        XCTAssertEqual(items.map { $0.submenu.count }, [3, 0])
        XCTAssertEqual(items[0].submenu.map { $0.reply }, [.int(3600), .int(1), .string("forever")])
        XCTAssertEqual(items[0].submenu.map { $0.separator }, [false, true, false])
        XCTAssertEqual(items[0].icon, "menu_mute")
    }

    func testMenuItemsCarryTheCheckedChoice() {
        let items = LoomMenuItem.parse(.list([
            .record(["title": .string("6 hours"), "id": .int(21600)]),
            .record(["title": .string("2 days"), "id": .int(172800), "checked": .bool(true)]),
        ]))
        XCTAssertEqual(items.map { $0.checked }, [false, true])
    }

    func testMenuItemsCarrySpansHoverAndEnabled() {
        let spans: Value = .list([.record(["text": .string("🎉"), "emoji": .string("42")]), .record(["text": .string(" Work")])])
        let items = LoomMenuItem.parse(.list([
            .record(["spans": spans, "id": .int(1), "enabled": .bool(false)]),
            .record(["title": .string("Default"), "id": .int(2), "hover": .bool(true)]),
            .record(["title": .string("Named"), "spans": spans, "enabled": .null]),
            .record(["title": .string("Bad"), "spans": .string("x")]),
        ]))
        XCTAssertEqual(items.map { $0.title }, ["🎉 Work", "Default", "Named", "Bad"])
        XCTAssertEqual(items.map { $0.spans }, [spans, .null, spans, .null])
        XCTAssertEqual(items.map { $0.hovers }, [false, true, false, false])
        XCTAssertEqual(items.map { $0.enabled }, [false, true, true, true])
    }

    func testMenuItemsCarryKeyEquivalentsAndWrapWidths() {
        let items = LoomMenuItem.parse(.list([
            .record(["title": .string("Dictate"), "key": .string("⌘R")]),
            .record(["title": .string("Info"), "wrap": .int(240), "enabled": .bool(false)]),
            .record(["title": .string("Plain"), "wrap": .int(-5)]),
        ]))
        XCTAssertEqual(items.map { $0.key }, ["⌘R", "", ""])
        XCTAssertEqual(items.map { $0.wrap }, [0, 240, 0])
    }

    func testDatePickerStartsAtCurrentMovedAhead() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(LoomDatePick.start(current: .null, ahead: nil, now: now), now.addingTimeInterval(3600))
        XCTAssertEqual(LoomDatePick.start(current: .int(0), ahead: .int(60), now: now), now.addingTimeInterval(3600))
        XCTAssertEqual(LoomDatePick.start(current: .int(1_800_000_000 - 500), ahead: .int(60), now: now), now.addingTimeInterval(60))
        XCTAssertEqual(LoomDatePick.start(current: .int(1_800_000_000 - 500), ahead: nil, now: now), now.addingTimeInterval(-500))
        XCTAssertEqual(LoomDatePick.start(current: .int(1_800_007_200), ahead: .int(60), now: now), now.addingTimeInterval(7200))
    }

    let screen = """
    import ui
    import format

    state every = 60
    state next = 0
    state removed = ""
    state name = ""

    on select(id) { ui.menu("every", ["Every 30 minutes", "Every hour", ["title": "Every day", "id": 1440]]) }
    on every(value) { every = value }
    on menu(id) { if id != "every" { ui.menu("chatMenu", [["title": "Remove", "id": id, "destructive": true, "icon": "menu_delete"]]) } }
    on chatMenu(id) { removed = id }
    on open(id) { if id == "next" { ui.pickDate("picked", next, "Next Run", "Done", 60) } }
    on picked(seconds) { next = seconds }
    on submit(id) { if isEmpty(trim(name)) { ui.shake(id) } }

    Screen {
        Card { InputRow(text: $name, id: "name", placeholder: "Name") }
        Card {
            SelectorRow(title: "Repeat", value: "\\(every)", id: "every")
            RowSeparator()
            Row(id: "next") { RowTitle(text: "Next Run"); Spacer(); RowValue(text: next > 0 ? format.dateTime(next) : "Not set") }
            RowSeparator()
            Row(id: "chat:7") { RowTitle(text: "Chat") }
        }
    }
    """

    func testScreenRunsMenusAndTheDatePickerThroughLibraries() throws {
        let libraries = LoomTelegramLibraries.registry()
        var menus: [(String, [LoomMenuItem])] = []
        var dates: [[Value]] = []
        var reply: LoomCall?
        var shaken: [String] = []
        libraries.implementAction("ui.shake") { args, _ in shaken.append(args[0].text) }
        libraries.implementAction("ui.menu") { args, call in
            menus.append((args[0].text, LoomMenuItem.parse(args[1])))
            reply = call
        }
        libraries.implementAction("ui.pickDate") { args, call in
            dates.append(args)
            reply = call
        }
        XCTAssertThrowsError(try LoomCompiler.compile(screen, prelude: LoomPrelude.telegram, libraries: libraries, trust: .untrusted), "menus and pickers need user trust")
        let doc = try Document(data: LoomCompiler.compile(screen, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user).encoded())
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .user)
        func element(_ id: String) throws -> Element {
            var found: Element?
            func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
            visit(runtime.root)
            return try XCTUnwrap(found, id)
        }
        func drain() {
            let drained = expectation(description: "main queue drained")
            DispatchQueue.main.async { drained.fulfill() }
            wait(for: [drained], timeout: 5)
        }
        func texts() -> [String] {
            var out: [String] = []
            func visit(_ e: Element) { if e.kind == .text { out.append(e.style.text) }; e.children.forEach(visit) }
            visit(runtime.root)
            return out
        }

        let field = try element("name")
        runtime.set("name", .string("  "))
        runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
        XCTAssertEqual(shaken, ["name"], "Return in an empty field shakes it")
        runtime.set("name", .string("Daily digest"))
        runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
        XCTAssertEqual(shaken, ["name"])

        let selector = try element("every")
        runtime.perform(action: try XCTUnwrap(selector.style.onTap), on: selector)
        XCTAssertEqual(menus.last?.0, "every")
        XCTAssertEqual(menus.last?.1.map { $0.title }, ["Every 30 minutes", "Every hour", "Every day"])
        reply?.send("every", [try XCTUnwrap(menus.last?.1[2].reply)])
        drain()
        XCTAssertEqual(runtime.value(of: "every"), .int(1440))

        let chat = try element("chat:7")
        runtime.perform(action: try XCTUnwrap(chat.style.onMenu), on: chat)
        XCTAssertEqual(menus.count, 2)
        XCTAssertEqual(menus.last?.1, [LoomMenuItem(title: "Remove", reply: .string("chat:7"), destructive: true, icon: "menu_delete", separator: false)])
        reply?.send("chatMenu", [try XCTUnwrap(menus.last?.1.first?.reply)])
        drain()
        XCTAssertEqual(runtime.value(of: "removed"), .string("chat:7"))

        XCTAssertTrue(texts().contains("Not set"))
        let next = try element("next")
        runtime.perform(action: try XCTUnwrap(next.style.onTap), on: next)
        XCTAssertEqual(dates, [[.string("picked"), .int(0), .string("Next Run"), .string("Done"), .int(60)]])
        let picked = 1_800_000_000
        reply?.send("picked", [.int(picked)])
        drain()
        XCTAssertEqual(runtime.value(of: "next"), .int(picked))
        _ = runtime.flush()
        let shown = try XCTUnwrap(LoomLibraries.standard.callPure("format.dateTime", [.int(picked)]).text as String?)
        XCTAssertTrue(texts().contains(shown), "the row shows format.dateTime of the picked date")
    }
}
