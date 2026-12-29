import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class FormCapabilityTests: XCTestCase {
    func testDateAndTimeMatchTheLegacyDateFormatters() {
        let f = LoomLibraries.standard
        func legacy(_ date: DateFormatter.Style, _ time: DateFormatter.Style) -> DateFormatter {
            let formatter = DateFormatter()
            (formatter.locale, formatter.dateStyle, formatter.timeStyle) = (SystemLocale.dates, date, time)
            return formatter
        }
        let legacyDateTime = legacy(.medium, .short)
        legacyDateTime.doesRelativeDateFormatting = true
        let legacyTime = legacy(.none, .short)
        let now = Date().timeIntervalSince1970.rounded()
        #if os(macOS)
        func dateTime(_ date: Date) -> String { legacyDateTime.string(from: date) }
        #else
        let day = legacy(.medium, .none)
        let nearDays = [now: "Today", now + 86400: "Tomorrow", now - 86400: "Yesterday"]
        func dateTime(_ date: Date) -> String {
            let text = legacyDateTime.string(from: date)
            guard let name = nearDays[date.timeIntervalSince1970] else { return text }
            return text.replacingOccurrences(of: day.string(from: date), with: name)
        }
        #endif
        for seconds in [now, now + 86400, now - 86400, now + 86400 * 40, 1_800_000_000] {
            let date = Date(timeIntervalSince1970: seconds)
            XCTAssertEqual(f.callPure("format.dateTime", [.int(Int(seconds))]), .string(dateTime(date)))
            XCTAssertEqual(f.callPure("format.time", [.double(seconds)]), .string(legacyTime.string(from: date)))
        }
        XCTAssertEqual(f.callPure("format.dateTime", [.null]), .null)
        XCTAssertEqual(f.callPure("format.time", [.string("soon")]), .null)
        XCTAssertEqual(f.function("format.dateTime")?.access, .public)
    }

    func testMenuItemParsingCoversFieldsSlidersSubmenusAndEvents() throws {
        let spans: Value = .list([.record(["text": .string("🎉"), "emoji": .string("42")]), .record(["text": .string(" Work")])])
        let emojiId = Value.int(9_007_199_254_740_993)
        let items = LoomMenuItem.parse(.list([
            .string("Every hour"),
            .record(["title": .string("Remove"), "id": .string("remove"), "destructive": .bool(true), "icon": .string("menu_delete"), "checked": .bool(true), "picks": .bool(false), "iconSpace": .bool(true)]),
            .record(["separator": .bool(true)]),
            .record(["title": .string("Lab News"), "id": .int(1), "avatar": .string("peer:42"), "status": .string("1,250 subscribers"), "ring": .bool(true), "lock": .bool(true)]),
            .record(["title": .string("Work"), "id": .int(0), "image": .string("mainMenuAccount:1"), "badge": .string("12"), "badgeSpace": .bool(true)]),
            .record(["title": .string("Mute"), "icon": .string("menu_mute"), "items": .list([.record(["title": .string("1h"), "id": .int(3600)]), .record(["separator": .bool(true)]), .record(["title": .string("Forever"), "id": .string("forever")])])]),
            .record(["spans": spans, "id": .int(1), "enabled": .bool(false), "hover": .bool(true), "key": .string("⌘R"), "wrap": .int(240)]),
            .record(["title": .string("Bad"), "spans": .string("x"), "wrap": .int(-5), "enabled": .null, "picks": .null]),
            .record(["id": .string("style"), "emoji": emojiId, "checked": .bool(true)]),
        ]))
        XCTAssertEqual(LoomMenuItem.parse(.string("x")), [])
        XCTAssertEqual(items[0].reply, .int(0))
        XCTAssertTrue((items[1].reply, items[1].destructive, items[1].icon, items[1].checked, items[1].picks, items[1].iconSpace) == (.string("remove"), true, "menu_delete", true, false, true))
        XCTAssertTrue(items[2].separator)
        XCTAssertTrue((items[3].avatar, items[3].status, items[3].ring, items[3].lock) == ("peer:42", "1,250 subscribers", true, true))
        XCTAssertTrue((items[4].image, items[4].badge, items[4].badgeSpace) == ("mainMenuAccount:1", "12", true))
        XCTAssertEqual(items[5].submenu.map(\.reply), [.int(3600), .int(1), .string("forever")])
        XCTAssertTrue((items[6].title, items[6].spans, items[6].enabled, items[6].hovers, items[6].key, items[6].wrap) == ("🎉 Work", spans, false, true, "⌘R", 240))
        XCTAssertTrue((items[7].spans, items[7].wrap, items[7].enabled, items[7].picks) == (.null, 0, true, true))
        XCTAssertEqual(items[8].display["emoji"], emojiId)

        let sliders = LoomMenuItem.parse(.list([
            .record(["title": .string("Rate"), "id": .string("rate"), "slider": .record(["min": .double(0.2), "max": .double(2.5), "mid": .int(1), "value": .double(3), "icon": .string("menu_speed")])]),
            .record(["title": .string("Volume"), "slider": .record(["value": .double(0.4), "icon": .string("menu_speaker"), "iconOff": .string("menu_speaker_muted")])]),
            .record(["slider": .record(["icon": .string("speed"), "mutedIcon": .string("slow"), "onChange": .string("rate")])]),
            .record(["title": .string("1.0x"), "follow": .string("x"), "slider": .record(["min": .int(2), "max": .int(2)])]),
            .record(["title": .string("Plain"), "slider": .string("no")]),
        ]))
        let rate = try XCTUnwrap(sliders[0].slider)
        XCTAssertEqual(rate, LoomMenuSlider(min: 0.2, max: 2.5, value: 2.5, mid: 1, icon: "menu_speed"))
        XCTAssertEqual(rate.record, .record(["min": .double(0.2), "max": .double(2.5), "value": .double(2.5), "mid": .double(1)]))
        let volume = try XCTUnwrap(sliders[1].slider)
        XCTAssertTrue((volume.min, volume.max, volume.value, volume.iconOff) == (0, 1, 0.4, "menu_speaker_muted"))
        XCTAssertTrue((sliders[2].sliderEvent, sliders[2].slider?.iconOff, sliders[2].display.isEmpty) == ("rate", "slow", true))
        XCTAssertEqual(sliders[3].display["follow"], .string("x"))
        XCTAssertNil(sliders[3].slider)
        XCTAssertNil(sliders[4].slider)

        XCTAssertEqual(LoomMenuEvents(.record(["open": .string("o"), "close": .string("c"), "slide": .string("r")])),
                       LoomMenuEvents(.record(["open": .string("o"), "close": .string("c"), "slide": .string("r"), "other": .string("x")])))
        let partial = LoomMenuEvents(.record(["open": .string("o"), "close": .string(""), "slide": .null]))
        XCTAssertTrue((partial.open, partial.close, partial.slide) == ("o", nil, nil))
        let none = LoomMenuEvents(.string("hover"))
        XCTAssertTrue((none.open, none.close, none.slide) == (nil, nil, nil))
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
        let runtime = LoomRustSession(document: doc, libraries: libraries, trust: .user)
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
