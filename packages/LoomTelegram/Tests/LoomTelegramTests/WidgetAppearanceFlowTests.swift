import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

/*
 Legacy behaviour of WidgetAppearanceController (WidgetAppearance.swift), each covered below:
 1. An Appearance title over System, Dark and Light buttons: System is selected while night mode follows the system, else Dark or Light by the current palette; each button sets its mode.
 2. A Chat Mode title over the Minimalist and Colorful theme previews; the current chat mode is selected and clicking a preview sets it.
 3. The previews show the day or dark default theme, matching the current palette.
 4. The description's Appearance link opens Settings > Appearance.
*/
final class WidgetAppearanceFlowTests: XCTestCase {
    private final class Calls {
        var update: ((Value) -> Void)?
        var actions: [String] = []
    }

    private func source(_ id: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("WidgetUI/Sources/WidgetUI/Loom/\(id).loom"), encoding: .utf8)
    }

    private func screen(_ calls: Calls) throws -> (LoomRuntime, Document) {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("widgetAppearance.state") { _, _, update in
            calls.update = update
            return { calls.actions.append("stopped") }
        }
        libraries.implementAction("widgetAppearance.setMode") { args, _ in calls.actions.append("mode:" + args[0].text) }
        libraries.implementAction("widgetAppearance.setBubbled") { args, _ in calls.actions.append("bubbled:" + (args[0].isTruthy ? "1" : "0")) }
        libraries.implementAction("widgetAppearance.openAppearance") { _, _ in calls.actions.append("appearance") }
        let document = try Document(data: LoomCompiler.compile(source("widget.appearance"), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let strings = ["EmptyChat.Appearance": "Appearance", "EmptyChat.Appearance.System": "System", "EmptyChat.Appearance.Dark": "Dark", "EmptyChat.Appearance.Light": "Light", "EmptyChat.Appearance.ChatMode": "Chat Mode", "EmptyChat.Appearance.Min": "Minimalist", "EmptyChat.Appearance.Colorful": "Colorful"]
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: strings), initialState: [:], libraries: libraries, trust: .app)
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

    private func texts(in runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        var result: [String] = []
        runtime.root.forEachDescendant { if $0.kind == .text { result.append($0.style.text) } }
        return result
    }

    private func images(in runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        var result: [String] = []
        runtime.root.forEachDescendant { if !$0.style.image.isEmpty { result.append($0.style.image) } }
        return result
    }

    private func state(systemBased: Bool = false, isDark: Bool = false, bubbled: Bool, previewRevision: Int = 1, paletteRevision: Int = 1) -> Value {
        .record([
            "systemBased": .bool(systemBased),
            "isDark": .bool(isDark),
            "bubbled": .bool(bubbled),
            "paletteRevision": .int(paletteRevision),
            "previewRevision": .int(previewRevision),
            "monochrome": .bool(false),
            "accentRGB": .int(0),
        ])
    }

    func testModes() throws {
        let calls = Calls()
        let (runtime, document) = try screen(calls)
        XCTAssertEqual(document.meta["analytics"], .string("widget.appearance"))
        XCTAssertEqual(document.meta["ready"], .string("data"))
        XCTAssertTrue(texts(in: runtime).contains("Appearance"))
        XCTAssertNil(element("system", in: runtime))
        calls.update?(state(systemBased: true, isDark: true, bubbled: true))
        for text in ["System", "Dark", "Light", "Chat Mode", "Minimalist", "Colorful"] {
            XCTAssertTrue(texts(in: runtime).contains(text), text)
        }
        XCTAssertEqual(Array(images(in: runtime).prefix(3)), ["widgetAppearance.system.active:1", "widgetAppearance.dark:1", "widgetAppearance.light:1"])
        try tap("system", in: runtime)
        try tap("dark", in: runtime)
        try tap("light", in: runtime)
        XCTAssertEqual(calls.actions, ["mode:system", "mode:dark", "mode:light"])
        calls.update?(state(bubbled: true))
        XCTAssertEqual(Array(images(in: runtime).prefix(3)), ["widgetAppearance.system:1", "widgetAppearance.dark:1", "widgetAppearance.light.active:1"])
        XCTAssertEqual(element("light", in: runtime)?.style.accessibilityLabel, "Light")
        calls.update?(state(bubbled: true, paletteRevision: 2))
        XCTAssertEqual(Array(images(in: runtime).prefix(3)), ["widgetAppearance.system:2", "widgetAppearance.dark:2", "widgetAppearance.light.active:2"])
    }

    func testChatModeAndPreviews() throws {
        let calls = Calls()
        let (runtime, _) = try screen(calls)
        calls.update?(state(isDark: true, bubbled: false))
        XCTAssertTrue(images(in: runtime).contains("widgetAppearance:min:1"))
        XCTAssertTrue(images(in: runtime).contains("widgetAppearance:colorful:1"))
        try tap("colorful", in: runtime)
        try tap("minimalist", in: runtime)
        XCTAssertEqual(calls.actions, ["bubbled:1", "bubbled:0"])
        calls.update?(state(bubbled: false, previewRevision: 2))
        XCTAssertTrue(images(in: runtime).contains("widgetAppearance:min:2"))
        XCTAssertFalse(images(in: runtime).contains("widgetAppearance:min:1"))
    }

    func testAppearanceLink() throws {
        let calls = Calls()
        let (runtime, _) = try screen(calls)
        XCTAssertNotNil(element("desc", in: runtime))
        XCTAssertTrue(runtime.handle("link", [.string("appearance")]))
        XCTAssertEqual(calls.actions, ["appearance"])
    }

    func testTipCardBackdropsUseAlwaysActiveBlur() throws {
        let libraries = LoomTelegramLibraries.registry()
        for id in ["widget.appearance", "widget.appicon", "widget.hiddenspace", "widget.recentpeers", "widget.stickers"] {
            let document = try LoomCompiler.compile(source(id), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(), initialState: [:], libraries: libraries, trust: .app)
            guard case let .record(backdrop) = runtime.root.style.backdrop else {
                XCTFail("Missing backdrop on \(id)")
                continue
            }
            XCTAssertEqual(backdrop["forceBlur"], .bool(true), id)
        }
    }
}
