import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

/*
 Legacy behaviour of WidgetAppIconController (WidgetAppIconController.swift), each covered below:
 1. A Dock Icon title and an Application Icons button with the favorite icon; the button reshuffles the sample.
 2. A wallpaper card with a light blurred box of the sampled icons, four per row; the box appears once the icons load.
 3. The selected icon has an accent outline and dot; a premium icon for a non-premium user shows a lock; a downloading icon shows a spinner and cannot be pressed.
 4. Pressing an icon that is not selected sets it (the library opens Premium for a locked one); pressing the selected icon does nothing.
 5. The description's Appearance link opens Settings > Appearance.
 6. Each icon is a button labelled with its name, the box a Dock Icon group.
*/
final class WidgetAppIconFlowTests: XCTestCase {
    private final class Calls {
        var update: ((Value) -> Void)?
        var actions: [String] = []
    }

    private func screen(_ calls: Calls) throws -> (LoomRuntime, Document) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("WidgetUI/Sources/WidgetUI/Loom/widget.appicon.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("widgetAppIcon.state") { _, _, update in
            calls.update = update
            return { calls.actions.append("stopped") }
        }
        libraries.implementAction("widgetAppIcon.select") { args, _ in calls.actions.append("select:" + args[0].text) }
        libraries.implementAction("widgetAppIcon.shuffle") { _, _ in calls.actions.append("shuffle") }
        libraries.implementAction("widgetAppIcon.openAppearance") { _, _ in calls.actions.append("appearance") }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: try englishFlowEnvironment(), initialState: [:], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, document)
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        var result: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
        return result
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(element(id, in: runtime))
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
    }

    private func icon(_ id: String, index: Int, name: String? = nil, selected: Bool = false, locked: Bool = false, loading: Bool = false) -> Value {
        .record(["id": .string(id), "image": .string(loading ? "" : "appearance.dock:" + id), "selected": .bool(selected), "locked": .bool(locked), "loading": .bool(loading), "name": .string(name ?? id), "x": .int(20 + (index % 4) * 60), "y": .int(20 + (index / 4) * 70)])
    }

    private var sample: Value {
        .record(["icons": .list([icon("Default", index: 0, selected: true), icon("Premium", index: 1, locked: true), icon("Retro", index: 2), icon("Night", index: 3, loading: true), icon("Black", index: 4)]), "boxHeight": .int(170)])
    }

    func testTitleShuffleAndLink() throws {
        let calls = Calls()
        let (runtime, document) = try screen(calls)
        XCTAssertEqual(document.meta["analytics"], .string("widget.app_icon"))
        XCTAssertEqual(document.meta["ready"], .string("data"))
        XCTAssertEqual(runtime.renderedTexts(), ["Dock Icon", "Application Icons", "Find more app icons and theme options in Settings > [Appearance](appearance)."])
        XCTAssertNil(element("dock", in: runtime))
        try tap("shuffle", in: runtime)
        XCTAssertEqual(calls.actions, ["shuffle"])
        XCTAssertTrue(runtime.handle("link", [.string("appearance")]))
        XCTAssertEqual(calls.actions, ["shuffle", "appearance"])
    }

    func testIconsAndSelection() throws {
        let calls = Calls()
        let (runtime, _) = try screen(calls)
        calls.update?(sample)
        XCTAssertNotNil(element("dock", in: runtime))
        for id in ["Default", "Premium", "Retro", "Night", "Black"] {
            XCTAssertNotNil(element("icon." + id, in: runtime), id)
        }
        XCTAssertEqual(element("icon.Black", in: runtime)?.style.accessibilityLabel, "Black")
        try tap("icon.Default", in: runtime)
        XCTAssertTrue(calls.actions.isEmpty)
        try tap("icon.Retro", in: runtime)
        try tap("icon.Premium", in: runtime)
        XCTAssertEqual(calls.actions, ["select:Retro", "select:Premium"])
        XCTAssertEqual(element("icon.Night", in: runtime)?.style.disabled, true)
        XCTAssertNotEqual(element("icon.Retro", in: runtime)?.style.disabled, true)

        var lockImages = 0
        runtime.root.forEachDescendant { if $0.style.image == "icon.premiumLock" { lockImages += 1 } }
        XCTAssertEqual(lockImages, 1)
    }

    func testIconNamesAndUnnamedFallback() throws {
        let calls = Calls()
        let (runtime, _) = try screen(calls)
        calls.update?(.record(["icons": .list([icon("0", index: 0, name: "", loading: true), icon("Deep_Blue.icns", index: 1, name: "Deep Blue")]), "boxHeight": .int(100)]))
        XCTAssertEqual(element("dock", in: runtime)?.style.accessibilityLabel, "APP ICON")
        XCTAssertEqual(element("icon.0", in: runtime)?.style.accessibilityLabel, "APP ICON")
        XCTAssertEqual(element("icon.Deep_Blue.icns", in: runtime)?.style.accessibilityLabel, "Deep Blue")
    }
}
