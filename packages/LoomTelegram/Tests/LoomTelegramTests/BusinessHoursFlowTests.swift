import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class BusinessHoursFlowTests: XCTestCase {
    private func source(_ name: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("BusinessUI/Sources/BusinessUI/Loom/\(name).loom"), encoding: .utf8)
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func row(_ runtime: LoomRuntime, _ id: String) -> Element? {
        elements(runtime, { $0.style.id == id }).first
    }

    private func texts(_ runtime: LoomRuntime, _ id: String) -> [String] {
        guard let row = row(runtime, id) else { return [] }
        var out: [String] = []
        func visit(_ e: Element) { if e.kind == .text { out.append(e.style.text) }; e.children.forEach(visit) }
        visit(row)
        return out
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(row(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
        _ = runtime.flush()
    }

    private func tapSwitch(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(row(runtime, id), id)
        var target: Element?
        func visit(_ e: Element) { if target == nil { if e !== row, e.style.onTap != nil { target = e } else { e.children.forEach(visit) } } }
        row.children.forEach(visit)
        let control = try XCTUnwrap(target, id)
        runtime.perform(action: try XCTUnwrap(control.style.onTap), on: control)
        _ = runtime.flush()
    }

    private func set(_ id: Int, _ from: Int, _ to: Int) -> Value {
        .record(["id": .int(id), "from": .int(from), "to": .int(to)])
    }

    private func day(_ open: Bool, _ sets: [Value] = []) -> Value {
        .record(["open": .bool(open), "hours": .list(sets)])
    }

    private func clock(_ minutes: Int) -> String {
        "\(minutes / 60):\(String(format: "%02d", minutes % 60))"
    }

    private final class Calls {
        var list: [String] = []
        var invalid = false
    }

    private func stubs(_ calls: Calls, hours: Value, zones: Value) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("business.hours") { _, call, update in
            if case let .record(current) = call.current, current["ready"]?.isTruthy == true { return {} }
            update(hours)
            return {}
        }
        libraries.implementSource("business.timezones") { _, _, update in
            update(zones)
            return {}
        }
        libraries.implement("business.schedule") { args in
            guard args[0].isTruthy, !args[1].text.isEmpty else { return .null }
            if calls.invalid { return .string("invalid") }
            return .record(["timezone": args[1], "days": args[2]])
        }
        libraries.implement("business.time") { args in .string(self.clock(args[0].asInt ?? 0)) }
        libraries.implementAction("business.save") { args, _ in calls.list.append("save \(args[0].text)") }
        libraries.implementAction("business.pickTimezone") { args, _ in calls.list.append("pickTimezone \(args[0].text) \(args[1].text)") }
        libraries.implementAction("business.pickHours") { args, _ in calls.list.append("pickHours \(args.map { $0.text }.joined(separator: " "))") }
        libraries.implementAction("business.openDay") { args, _ in calls.list.append("openDay \(args[0].text) \(args[1].text) \(args[3].text) \(args[2].text)") }
        libraries.implementAction("ui.info") { args, _ in calls.list.append("info \(args[0].text)") }
        libraries.implementAction("ui.toast") { args, _ in calls.list.append("toast \(args[0].text)") }
        libraries.implementAction("ui.done") { _, _ in calls.list.append("done") }
        return libraries
    }

    private func savedHours(enabled: Bool, timezone: String) -> Value {
        let days: [Value] = [day(true, [set(0, 540, 1080)]), day(true, [set(0, 540, 780), set(1, 840, 1080)]), day(true), day(false), day(false), day(false), day(false)]
        let saved: Value = enabled ? .record(["timezone": .string(timezone), "days": .list(days)]) : .null
        return .record(["ready": .bool(true), "enabled": .bool(enabled), "timezone": .string(enabled ? timezone : ""), "days": .list(days), "saved": saved])
    }

    private let zones: Value = .record(["ready": .bool(true), "local": .string("Asia/Tashkent"), "items": .list([
        .record(["id": .string("Asia/Tashkent"), "title": .string("Tashkent"), "offset": .int(18000)]),
        .record(["id": .string("Asia/Kathmandu"), "title": .string("Kathmandu"), "offset": .int(20700)]),
        .record(["id": .string("America/St_Johns"), "title": .string("St. John's"), "offset": .int(-12600)]),
    ])])

    private func screen(_ calls: Calls, enabled: Bool = true, timezone: String = "Asia/Kathmandu") throws -> LoomRuntime {
        let libraries = stubs(calls, hours: savedHours(enabled: enabled, timezone: timezone), zones: zones)
        let doc = try Document(data: LoomCompiler.compile(try source("business.hours"), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("settings.business.hours"))
        XCTAssertEqual(doc.meta["doneEnabled"], .string("changed"))
        XCTAssertEqual(doc.meta["done"], .string("Navigation.Done"))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    func testShowsSavedHoursAndTimezone() throws {
        let runtime = try screen(Calls())
        XCTAssertEqual(texts(runtime, "day.0"), ["Weekday.Monday", "9:00 - 18:00"])
        XCTAssertEqual(texts(runtime, "day.1"), ["Weekday.Tuesday", "9:00 - 13:00, 14:00 - 18:00"])
        XCTAssertEqual(texts(runtime, "day.2"), ["Weekday.Wednesday", "Business.Hours.24Hours"])
        XCTAssertEqual(texts(runtime, "day.3"), ["Weekday.Thursday", "Business.Hours.Closed"])
        XCTAssertEqual(texts(runtime, "timezone").prefix(2), ["Business.Hours.Timezone", "Kathmandu, Business.Hours.UTC+5:45"])
        XCTAssertEqual(runtime.value(of: "changed"), .bool(false))
    }

    func testOffsetsAndTheLocalZoneWhenNothingIsSaved() throws {
        let runtime = try screen(Calls(), timezone: "America/St_Johns")
        XCTAssertEqual(texts(runtime, "timezone")[1], "St. John's, Business.Hours.UTC-3:30")
        let off = try screen(Calls(), enabled: false)
        XCTAssertNil(row(off, "day.0"))
        try tap(off, "enabled")
        XCTAssertEqual(texts(off, "timezone")[1], "Tashkent, Business.Hours.UTC+5")
        XCTAssertEqual(texts(off, "day.0"), ["Weekday.Monday", "9:00 - 18:00"])
        XCTAssertEqual(off.value(of: "changed"), .bool(true))
        try tap(off, "enabled")
        XCTAssertEqual(off.value(of: "changed"), .bool(false))
    }

    func testDaySwitchTogglesTheDayAndDoneFollowsChanges() throws {
        let runtime = try screen(Calls())
        try tapSwitch(runtime, "day.0")
        XCTAssertEqual(texts(runtime, "day.0"), ["Weekday.Monday", "Business.Hours.Closed"])
        XCTAssertEqual(runtime.value(of: "changed"), .bool(true))
        try tapSwitch(runtime, "day.3")
        XCTAssertEqual(texts(runtime, "day.3"), ["Weekday.Thursday", "Business.Hours.24Hours"])
        try tapSwitch(runtime, "day.3")
        try tapSwitch(runtime, "day.0")
        XCTAssertEqual(texts(runtime, "day.0"), ["Weekday.Monday", "Business.Hours.24Hours"])
        XCTAssertEqual(runtime.value(of: "changed"), .bool(true), "reopening a day opens it for 24 hours, as the legacy switch did")
    }

    func testDayRowOpensTheDayScreenAndTakesItsChanges() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try tap(runtime, "day.4")
        XCTAssertEqual(calls.list, ["openDay dayChanged 4 Weekday.Friday {hours: [], open: false}"])
        runtime.handle("dayChanged", [.int(4), day(true, [set(0, 600, 720)])])
        XCTAssertEqual(texts(runtime, "day.4"), ["Weekday.Friday", "10:00 - 12:00"])
        XCTAssertEqual(runtime.value(of: "changed"), .bool(true))
    }

    func testTimezonePickAndSave() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try tap(runtime, "timezone")
        runtime.handle("zonePicked", [.string("Asia/Tashkent")])
        _ = runtime.flush()
        XCTAssertEqual(texts(runtime, "timezone")[1], "Tashkent, Business.Hours.UTC+5")
        XCTAssertEqual(runtime.value(of: "changed"), .bool(true))
        runtime.handle("done")
        XCTAssertEqual(calls.list.first, "pickTimezone zonePicked Asia/Kathmandu")
        XCTAssertTrue(calls.list[1].hasPrefix("save {days: "))
        XCTAssertTrue(calls.list[1].hasSuffix("timezone: Asia/Tashkent}"))
        XCTAssertEqual(Array(calls.list.suffix(2)), ["toast Business.Updated", "done"])
    }

    func testOverlappingHoursShowTheErrorAndDoNotSave() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        calls.invalid = true
        runtime.handle("done")
        XCTAssertEqual(calls.list, ["info Business.Hours.IntersectionError"])
    }

    private func dayScreen(_ calls: Calls, _ initial: Value) throws -> LoomRuntime {
        let libraries = stubs(calls, hours: .null, zones: .null)
        let doc = try Document(data: LoomCompiler.compile(try source("business.hours.day"), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("settings.business.hours.day"))
        let runtime = LoomRuntime(document: doc, initialState: ["day": initial, "title": .string("Monday")], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func sets(_ runtime: LoomRuntime) -> [String] {
        guard case let .record(fields)? = runtime.value(of: "day"), let list = fields["hours"]?.asList else { return [] }
        return list.map { set in
            guard case let .record(f) = set else { return "" }
            return "\(f["id"]?.text ?? "") \(f["from"]?.text ?? "")-\(f["to"]?.text ?? "")"
        }
    }

    func testDayScreenAddsEditsAndRemovesSets() throws {
        let calls = Calls()
        let runtime = try dayScreen(calls, day(true, [set(0, 540, 780)]))
        XCTAssertEqual(texts(runtime, "from.0"), ["Business.Hours.Set.OpeningTime", "9:00"])
        XCTAssertEqual(texts(runtime, "to.0"), ["Business.Hours.Set.ClosingTime", "13:00"])
        try tap(runtime, "add")
        XCTAssertEqual(sets(runtime), ["0 540-780", "1 781-1321"])
        try tap(runtime, "to.1")
        XCTAssertEqual(calls.list, ["pickHours picked 781 1321 Monday"])
        runtime.handle("picked", [.int(1440), .int(840)])
        XCTAssertEqual(sets(runtime), ["0 540-780", "1 840-1440"])
        XCTAssertNil(row(runtime, "add"), "a day that reaches midnight can't take another set")
        try tap(runtime, "remove.0")
        XCTAssertEqual(sets(runtime), ["1 840-1440"])
        XCTAssertNil(row(runtime, "from.0"))
        try tap(runtime, "remove.1")
        XCTAssertNotNil(row(runtime, "add"))
        try tap(runtime, "add")
        XCTAssertEqual(sets(runtime), ["0 540-1080"])
    }

    func testDayScreenSwitchClosesAndOpensForTheWholeDay() throws {
        let runtime = try dayScreen(Calls(), day(true, [set(0, 540, 780)]))
        try tap(runtime, "open")
        XCTAssertEqual(runtime.value(of: "day"), day(false))
        XCTAssertNil(row(runtime, "from.0"))
        XCTAssertNotNil(row(runtime, "add"))
        try tap(runtime, "open")
        XCTAssertEqual(runtime.value(of: "day"), day(true))
        let late = try dayScreen(Calls(), day(true, [set(0, 1000, 1438)]))
        try tap(late, "add")
        XCTAssertEqual(sets(late), ["0 1000-1438"], "no set starts at 23:59 or later, as in the legacy screen")
        let later = try dayScreen(Calls(), day(true, [set(0, 1000, 1437)]))
        try tap(later, "add")
        XCTAssertEqual(sets(later), ["0 1000-1437", "1 1438-1440"])
        XCTAssertNil(row(later, "add"))
    }
}
