// Legacy behaviour (AutoNightSettingsController, InputDataController), each asserted below or in the Swift library:
// 1. Title AutoNight.Settings.Title, analytics settings.appearance.auto_night, updates without animation; nothing shows until the settings load (meta, nothing renders).
// 2. Disabled, Scheduled and System-based are radio rows checked from the schedule and systemBased flags; each calls its library action (modes, checks).
// 3. Disable sends the theme-mode change when leaving system-based; Scheduled sets 22:00-09:00 and clears system-based; System-based sends the system theme mode once and clears the schedule (AutoNightLoomLibrary, legacy code).
// 4. System-based shows its description; the schedule section shows only with a schedule (checks, modes).
// 5. Hour schedule: From and To show HH:00 and open a 24-hour menu 00:00-23:00; a pick updates only that end of a time schedule (hour menus).
// 6. The Sunset and Sunrise switch turns the sunrise schedule on (then locates in the background, no progress, no alert) or back to 22:00-09:00 (hour menus, sunrise).
// 7. With sunrise: Update Location (accent, current city) locates with the progress and alerts AutoNight.Settings.UpdateLocation.Error on failure; the footer shows sunset and sunrise times, N/A for a zero coordinate, or the N/A text without a sun calculation (sunrise, footer).
// 8. With a schedule or system-based: the preferred theme strip (night accent, system, monochrome dark, then cloud themes with files and the selected cloud theme); picking sets the auto-night theme (hour menus, AutoNightLoomLibrary setTheme).
import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class AutoNightFlowTests: XCTestCase {
    private var calls: [String] = []
    private var settings: [String: Value] = [:]
    private var menuItems: [LoomMenuItem] = []

    private func makeRuntime() throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.autonight.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let settings = self.settings
        libraries.implementSource("autoNight.settings") { _, _, update in
            update(.record(settings))
            return {}
        }
        libraries.implementSource("autoNight.themes") { _, _, update in
            update(.record([
                "local": .list([.record(["id": .string("nightAccent"), "parent": .string("nightAccent"), "image": .string("theme:nightAccent")])]),
                "cloud": .list([.record(["id": .string("c1"), "title": .string("Cloud"), "hasFile": .bool(true), "image": .string("theme:c1"), "thumbnail": .bool(false)])]),
                "localParent": .string("nightAccent"),
                "cloudSelection": .null,
                "extraCloud": .null,
            ]))
            return {}
        }
        for name in ["disable", "schedule", "system"] {
            libraries.implementAction("autoNight." + name) { [unowned self] _, _ in self.calls.append(name) }
        }
        for name in ["sunrise", "from", "to", "setTheme"] {
            libraries.implementAction("autoNight." + name) { [unowned self] args, _ in self.calls.append(name + ":" + args[0].text) }
        }
        libraries.implementAction("autoNight.locate") { [unowned self] args, _ in self.calls.append("locate:" + args[0].text + ":" + args[1].text) }
        libraries.implementAction("ui.menu") { [unowned self] args, _ in
            self.calls.append("menu:" + args[0].text + ":" + String(args[1].asList?.count ?? 0))
            self.menuItems = LoomMenuItem.parse(args[1])
        }
        libraries.implementAction("ui.alert") { [unowned self] args, _ in self.calls.append("alert:" + args[0].text) }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "AutoNight.Settings.Title")
        XCTAssertEqual(doc.meta["analytics"], .string("settings.appearance.auto_night"))
        XCTAssertEqual(doc.meta["ready"], .string("night"))
        XCTAssertEqual(doc.meta["structuralAnimation"], .int(0))
        XCTAssertEqual(doc.meta["backKeyPassThrough"], .bool(true))
        XCTAssertEqual(doc.meta["swipeBackUsesDistanceThreshold"], .bool(true))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func find(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
        visit(runtime.root)
        return found
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        _ = runtime.flush()
    }

    private func base(scheduled: Bool, system: Bool, sunrise: Bool) -> [String: Value] {
        let schedule: Value
        if !scheduled {
            schedule = .null
        } else if sunrise {
            schedule = .record(["kind": .string("sunrise"), "latitude": .double(0), "longitude": .double(0), "geo": .string("Here")])
        } else {
            schedule = .record(["kind": .string("hours"), "from": .int(7), "to": .int(23)])
        }
        return ["ready": .bool(true), "schedule": schedule, "system": .bool(system), "sun": .null]
    }

    func testDisabledShowsOnlyTheModesAndTheyCallTheLibrary() throws {
        settings = base(scheduled: false, system: false, sunrise: false)
        let runtime = try makeRuntime()
        XCTAssertNil(find(runtime, "sunrise"))
        XCTAssertNil(find(runtime, "theme.nightAccent"))
        for id in ["disabled", "scheduled", "system"] { try tap(runtime, id) }
        XCTAssertEqual(calls, ["disable", "schedule", "system"])
    }

    func testHourScheduleMenusAndThemes() throws {
        settings = base(scheduled: true, system: false, sunrise: false)
        let runtime = try makeRuntime()
        XCTAssertNotNil(find(runtime, "from"))
        XCTAssertNil(find(runtime, "update"))
        XCTAssertNotNil(find(runtime, "theme.c1"))
        XCTAssertTrue(runtime.handle("select", [.string("from")]))
        XCTAssertTrue(runtime.handle("pickFrom", [.int(3)]))
        XCTAssertTrue(runtime.handle("select", [.string("to")]))
        XCTAssertTrue(runtime.handle("pickTo", [.int(5)]))
        XCTAssertTrue(runtime.handle("open", [.string("c1")]))
        XCTAssertTrue(runtime.handle("toggle", [.string("sunrise")]))
        XCTAssertEqual(calls, ["menu:pickFrom:24", "from:3", "menu:pickTo:24", "to:5", "setTheme:c1", "sunrise:true", "locate::false"])
    }

    func testSunriseUpdatesLocationWithProgressAndAlertsOnFailure() throws {
        settings = base(scheduled: true, system: false, sunrise: true)
        let runtime = try makeRuntime()
        XCTAssertNil(find(runtime, "from"))
        try tap(runtime, "update")
        XCTAssertTrue(runtime.handle("located", [.bool(true)]))
        XCTAssertTrue(runtime.handle("located", [.bool(false)]))
        XCTAssertTrue(runtime.handle("toggle", [.string("sunrise")]))
        XCTAssertEqual(calls, ["locate:located:true", "alert:AutoNight.Settings.UpdateLocation.Error", "sunrise:false"])
    }

    func testNothingRendersUntilTheSettingsArrive() throws {
        settings = base(scheduled: true, system: false, sunrise: false)
        settings["ready"] = .bool(false)
        let runtime = try makeRuntime()
        XCTAssertNil(find(runtime, "disabled"))
        XCTAssertNil(find(runtime, "from"))
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        var out: [String] = []
        func visit(_ e: Element) { if e.kind == .text, !e.style.hidden { out.append(e.style.text) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func checked(_ runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        return ["disabled", "scheduled", "system"].filter { id in
            var on = false
            func visit(_ e: Element) { if e.kind == .image, e.style.image == "check", !e.style.hidden { on = true }; e.children.forEach(visit) }
            find(runtime, id).map(visit)
            return on
        }
    }

    func testChecksDescriptionHoursAndFooter() throws {
        settings = base(scheduled: false, system: false, sunrise: false)
        XCTAssertEqual(checked(try makeRuntime()), ["disabled"])
        XCTAssertFalse(texts(try makeRuntime()).contains("AutoNight.Settings.SystemBasedDesc"))

        settings = base(scheduled: false, system: true, sunrise: false)
        let system = try makeRuntime()
        XCTAssertEqual(checked(system), ["system"])
        XCTAssertTrue(texts(system).contains("AutoNight.Settings.SystemBasedDesc"))
        XCTAssertNotNil(find(system, "theme.nightAccent"))
        XCTAssertNil(find(system, "sunrise"))

        settings = base(scheduled: true, system: false, sunrise: false)
        let hours = try makeRuntime()
        XCTAssertEqual(checked(hours), ["scheduled"])
        XCTAssertTrue(texts(hours).contains("07:00"))
        XCTAssertTrue(texts(hours).contains("23:00"))
        XCTAssertTrue(runtime(hours, handles: "select", "from"))
        XCTAssertEqual(menuItems.map(\.title), (0..<24).map { String(format: "%02d:00", $0) })
        XCTAssertEqual(menuItems.map(\.reply), (0..<24).map { Value.int($0) })

        settings = base(scheduled: true, system: false, sunrise: true)
        XCTAssertTrue(texts(try makeRuntime()).contains("AutoNight.Settings.Sunrise.Desc.NA"))
        XCTAssertTrue(texts(try makeRuntime()).contains("Here"))
    }

    private func runtime(_ runtime: LoomRuntime, handles event: String, _ arg: String) -> Bool {
        runtime.handle(event, [.string(arg)])
    }

    func testThemeStripScrollRevealSelectionAndLoading() throws {
        settings = base(scheduled: true, system: false, sunrise: false)
        let runtime = try makeRuntime()
        var strip: Element?
        var spinners = 0
        runtime.root.forEachDescendant { element in
            if element.kind == .hscroll { strip = element }
            if element.kind == .spinner { spinners += 1 }
        }
        let hscroll = try XCTUnwrap(strip)
        XCTAssertEqual(hscroll.style.text, "theme.nightAccent")
        XCTAssertEqual(spinners, 1)

        let selectedCard = try XCTUnwrap(find(runtime, "nightAccent"))
        let cloudCard = try XCTUnwrap(find(runtime, "c1"))
        XCTAssertEqual(selectedCard.style.borderWidth, 2)
        XCTAssertEqual(selectedCard.style.borderColor, .token("accentSelect"))
        XCTAssertEqual(selectedCard.style.accessibilityRole, "radioButton")
        XCTAssertEqual(cloudCard.style.borderWidth, 1)
        XCTAssertEqual(cloudCard.style.borderColor, .token("separator"))

        try tap(runtime, "c1")
        XCTAssertEqual(calls, ["setTheme:c1"])
    }
}
