import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class WallpaperPickerFlowTests: XCTestCase {
    func testWallpaperSelectionMenuAndFileImport() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../WallpaperUI/Sources/WallpaperUI/Loom/wallpaper.picker.loom")
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var publish: ((Value) -> Void)?
        var reply: (() -> Void)?
        var cancels = 0
        var menu: [Value]?
        libraries.implementSource("wallpaperPicker.items") { _, _, update in
            publish = update
            return { cancels += 1; publish = nil }
        }
        for name in ["preview", "apply", "delete"] {
            libraries.implementAction("wallpaperPicker.\(name)") { args, _ in calls.append("\(name):\(args[0].text)") }
        }
        libraries.implementAction("wallpaperPicker.cancelImport") { _, _ in calls.append("cancelImport") }
        libraries.implementAction("wallpaperPicker.importFile") { args, call in
            calls.append("import")
            reply = { call.send(args[0].text, [.string("invalid")]) }
        }
        libraries.implementAction("ui.done") { _, _ in calls.append("close") }
        libraries.implementAction("ui.info") { args, _ in calls.append(args[0].text) }
        libraries.implementAction("ui.menu") { args, _ in menu = args }
        let document = try LoomCompiler.compile(String(contentsOf: source, encoding: .utf8), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        XCTAssertEqual(document.encoded(), try LoomScreenBuild.binary(at: source.deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram))
        XCTAssertEqual(document.title, "Chat.WP.BackgroundTitle")
        XCTAssertEqual(document.meta["button"], .string("Chat.WP.SelectFromFile"))
        XCTAssertEqual(document.meta["width"], .int(380))
        XCTAssertNotNil(libraries.violation(document, trust: .user))

        let environment = DefaultEnvironment(strings: [
            "VoiceOver.Wallpaper.Item": "Wallpaper %1$d, %2$@",
            "VoiceOver.Wallpaper.Gradient": "Gradient",
        ])
        var runtime: LoomRuntime? = LoomRuntime(document: document, environment: environment, lazy: false, libraries: libraries, trust: .app)
        runtime?.activateSources()
        let selected = item("selected", kind: "pattern", preview: true, cloud: true, selected: true, thumb: "wallpaperPicker:file-1")
        let deletable = item("other", kind: "photo", preview: true, cloud: true, selected: false, thumb: "wallpaperPicker:file-2")
        let builtin = item("builtin", kind: "builtin", preview: false, cloud: true, selected: false, colors: ["#dbddbb", "#6ba587"], thumb: "wallpaperPicker:builtin")
        let none = item("default", kind: "default", preview: false, cloud: false, selected: false)
        let gradient = item("gradient", kind: "gradient", preview: true, cloud: false, selected: false, colors: ["#112233", "#445566"], rotation: 30)
        let gallery = Value.record(["ready": .bool(true), "items": .list([none, selected, builtin, deletable, gradient]), "phase": .int(0)])
        try XCTUnwrap(publish)(gallery)
        drainRuntime()
        _ = runtime?.flush()

        func descendants(_ match: (Element) -> Bool) -> [Element] {
            var found: [Element] = []
            runtime?.root.forEachDescendant { element in
                if match(element) { found.append(element) }
            }
            return found
        }
        XCTAssertTrue(descendants { $0.kind == .media }.isEmpty)
        let tile = try XCTUnwrap(descendants { $0.style.id == "gradient" }.first)
        XCTAssertEqual(tile.style.accessibilityLabel, "Wallpaper 5, Gradient")
        XCTAssertEqual(tile.style.pressScale, 1.03, accuracy: 0.0001)
        var chrome: Element?
        var drawn: LoomRecord?
        tile.forEachDescendant { element in
            if element.style.cornerRadius == 10 { chrome = element }
            if case let .record(fields) = element.style.gradient, fields["type"]?.asString == "wallpaper" { drawn = fields }
        }
        let card = try XCTUnwrap(chrome)
        XCTAssertEqual(card.style.width, 106)
        XCTAssertEqual(card.style.height, 163)
        XCTAssertTrue(card.style.clip)
        XCTAssertEqual(card.style.borderWidth, 1)
        XCTAssertEqual(card.style.borderColor, .token("separator"))
        let wallpaper = try XCTUnwrap(drawn)
        XCTAssertEqual(wallpaper["colors"], .list([.string("#112233"), .string("#445566")]))
        XCTAssertEqual(wallpaper["rotation"]?.asInt, 30)
        XCTAssertEqual(descendants { $0.style.image == "icon.chatGroupToggleSelected" }.count, 1)
        let thumbs = descendants { $0.kind == .image && $0.style.image.hasPrefix("wallpaperPicker:") }.map(\.style.image).sorted()
        XCTAssertEqual(thumbs, ["wallpaperPicker:builtin", "wallpaperPicker:file-1", "wallpaperPicker:file-2"])
        try XCTUnwrap(publish)(gallery)
        drainRuntime()
        _ = runtime?.flush()
        XCTAssertEqual(descendants { $0.kind == .image && $0.style.image.hasPrefix("wallpaperPicker:") }.map(\.style.image).sorted(), thumbs)

        func click(_ id: String, menu: Bool = false) throws {
            var match: Element?
            runtime?.root.forEachDescendant { element in
                if element.style.id == id { match = element }
            }
            let view = try XCTUnwrap(match)
            let action = try XCTUnwrap(menu ? view.style.onMenu : view.style.onTap)
            runtime?.perform(action: action, on: view)
        }

        try click("selected", menu: true)
        try click("builtin", menu: true)
        XCTAssertNil(menu)
        try click("other", menu: true)
        XCTAssertEqual(menu?.first, .string("deleteWallpaper"))
        let item = try XCTUnwrap(menu?.last?.asList?.first)
        guard case let .record(fields) = item else { return XCTFail("Expected a menu item") }
        XCTAssertEqual(fields["id"], .string("other"))
        XCTAssertTrue(runtime?.handle("deleteWallpaper", [.string("selected")]) == true)
        XCTAssertTrue(runtime?.handle("deleteWallpaper", [.string("other")]) == true)
        try click("selected")
        try click("default")
        XCTAssertTrue(runtime?.handle("primary") == true)
        try XCTUnwrap(reply)()
        drainRuntime()
        XCTAssertTrue(runtime?.handle("close") == true)
        XCTAssertEqual(calls, ["delete:other", "preview:selected", "cancelImport", "close", "apply:default", "import", "Appearance.CustomBackground.ImageError", "cancelImport", "close"])

        runtime = nil
        XCTAssertEqual(cancels, 1)
        XCTAssertNil(publish)
    }

    private func item(_ id: String, kind: String, preview: Bool, cloud: Bool, selected: Bool, colors: [String] = [], rotation: Int = 0, thumb: String = "") -> Value {
        .record([
            "id": .string(id), "kind": .string(kind), "preview": .bool(preview), "cloud": .bool(cloud), "selected": .bool(selected),
            "colors": .list(colors.map { .string($0) }), "rotation": .int(rotation), "thumb": .string(thumb),
        ])
    }

    private func drainRuntime() {
        let settled = expectation(description: "Loom delivered its event")
        DispatchQueue.main.async { settled.fulfill() }
        wait(for: [settled], timeout: 1)
    }
}
