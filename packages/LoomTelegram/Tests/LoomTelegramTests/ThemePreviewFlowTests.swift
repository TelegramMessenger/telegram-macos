import CoreGraphics
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy behaviour (S-138):
// - modal 350x400 without border or header, analytics settings.appearance.theme_preview (ThemePreviewModalController.swift:386-395)
// - local theme previews withUpdatedChatMode(true) at 350x350, no share button (:263-265, :135)
// - cloud theme starts from the current theme and offers share of meUrlPrefix + "addtheme/<slug>" via AppActions.perform(.settingsShareLink, ...) (:266-268, :321-325)
// - bubbles checkbox starts on and toggles bubble/list chat mode of the preview (:271, :118-122, :327-333)
// - cloud theme with effectiveSettings: moveWallpaperToCache of the settings wallpaper (builtin for classic, none otherwise) then preview palette + wallpaper (:340-360)
// - cloud theme with a file: fetchedMediaResource + loadCloudPaletteAndWallpaper; nil result closes the modal and shows UnknownError (:361-379)
// - Set: updateThemeInteractivetly with palette, wallpaper, cloud theme, bubbled, default day/dark theme, isDark, accent, wallpaper, associated theme, then closes (:280-319)
// - close button dismisses without touching appearance (:129-132, :336-337)
// - pending loads are cancelled when the modal goes away (:390-392)

final class ThemePreviewFlowTests: XCTestCase {
    private final class Flow {
        let document: Document
        let runtime: LoomRuntime
        private(set) var calls: [String] = []
        private var update: ((Value) -> Void)?

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let file = root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.themepreview.loom")
            let source = try String(contentsOf: file, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
            libraries.implementSource("themePreview.load") { [weak self] _, _, update in
                self?.update = update
                self?.calls.append("load")
                return { [weak self] in self?.calls.append("cancel") }
            }
            libraries.implementAction("themePreview.apply") { [weak self] args, _ in
                self?.calls.append("apply:\(args[0].isTruthy)")
            }
            libraries.implementAction("themePreview.share") { [weak self] args, _ in
                self?.calls.append("share:\(args[0].text)")
            }
            libraries.implementAction("ui.done") { [weak self] _, _ in self?.calls.append("done") }
            libraries.implementAction("ui.info") { [weak self] args, _ in self?.calls.append("info:\(args[0].text)") }
            runtime.libraries = libraries
            runtime.activateSources()
            _ = runtime.flush()
        }

        static let wallpaperState = Value.record([
            "bubbles": .record(["colors": .list([.string("#112233"), .string("#445566")]), "rotation": .int(45), "pattern": .string("theme-preview:pattern:1"), "intensity": .int(40)]),
            "list": .record(["colors": .list([.string("#778899")]), "rotation": .int(0), "pattern": .string(""), "intensity": .int(50)]),
        ])

        func wallpaper() -> LoomRecord? {
            let element = find { element in
                guard element.kind == .rect, case let .record(fields) = element.style.gradient else { return false }
                return fields["type"]?.asString == "wallpaper"
            }
            guard case let .record(fields)? = element?.style.gradient else { return nil }
            return fields
        }

        func publish(_ status: String, slug: String = "") {
            update?(.record(["status": .string(status), "bubbles": .string("theme-preview:bubbles:\(status)"), "list": .string("theme-preview:list:\(status)"), "wallpaper": Self.wallpaperState, "slug": .string(slug), "glass": .bool(true)]))
            _ = runtime.flush()
        }

        func find(_ match: (Element) -> Bool) -> Element? {
            func visit(_ element: Element) -> Element? {
                if match(element) { return element }
                for child in element.children {
                    if let result = visit(child) { return result }
                }
                return nil
            }
            return visit(runtime.root)
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(find { $0.style.id == id })
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            _ = runtime.flush()
        }
    }

    func testLocalPreviewTogglesArtworkAndAppliesListMode() throws {
        let flow = try Flow()
        flow.publish("ready")
        XCTAssertEqual(flow.document.meta["presentation"], .string("modal"))
        XCTAssertEqual(flow.document.meta["analytics"], .string("settings.appearance.theme_preview"))
        XCTAssertNil(flow.find { $0.style.id == "share" })
        XCTAssertEqual(flow.find { $0.style.image == "theme-preview:bubbles:ready" }?.kind, .media)
        let bubbles = try XCTUnwrap(flow.wallpaper())
        XCTAssertEqual(bubbles["colors"], .list([.string("#112233"), .string("#445566")]))
        XCTAssertEqual(bubbles["pattern"]?.asString, "theme-preview:pattern:1")
        XCTAssertEqual(bubbles["rotation"]?.asInt, 45)
        XCTAssertEqual(bubbles["intensity"]?.asInt, 40)
        XCTAssertEqual(bubbles["invert"]?.isTruthy, false)
        XCTAssertNil(flow.find { $0.style.image == "theme-preview:wallpaper:ready:bubbles" })

        try flow.tap("bubbles")
        XCTAssertEqual(flow.runtime.value(of: "bubbled"), .bool(false))
        XCTAssertEqual(flow.find { $0.style.image == "theme-preview:list:ready" }?.kind, .media)
        let list = try XCTUnwrap(flow.wallpaper())
        XCTAssertEqual(list["colors"], .list([.string("#778899")]))
        XCTAssertEqual(list["pattern"]?.asString, "")
        try flow.tap("apply")
        XCTAssertEqual(flow.calls, ["load", "apply:false", "done"])
    }

    func testCloudPreviewSharesWhileLoadingAndPreservesTheModeWhenItArrives() throws {
        let flow = try Flow()
        flow.publish("loading", slug: "example")
        XCTAssertEqual(flow.find { $0.style.image == "theme-preview:bubbles:loading" }?.kind, .media)
        XCTAssertEqual(try XCTUnwrap(flow.wallpaper())["pattern"]?.asString, "theme-preview:pattern:1")
        XCTAssertFalse(try XCTUnwrap(flow.find { $0.style.id == "apply" }).style.disabled)
        try flow.tap("share")
        try flow.tap("bubbles")
        XCTAssertEqual(flow.find { $0.style.image == "theme-preview:list:loading" }?.kind, .media)
        try flow.tap("apply")
        XCTAssertEqual(flow.calls, ["load", "share:example"])

        flow.publish("ready", slug: "example")
        XCTAssertEqual(flow.runtime.value(of: "bubbled"), .bool(false))
        XCTAssertNotNil(flow.find { $0.style.image == "theme-preview:list:ready" })
        try flow.tap("bubbles")
        try flow.tap("apply")
        XCTAssertEqual(flow.calls, ["load", "share:example", "apply:true", "done"])
    }

    func testDismissAndLoadFailureLeaveAppearanceUntouched() throws {
        let dismissed = try Flow()
        dismissed.publish("loading", slug: "example")
        try dismissed.tap("close")
        dismissed.runtime.stopSources()
        XCTAssertEqual(dismissed.calls, ["load", "done", "cancel"])

        let failed = try Flow()
        failed.publish("failed", slug: "example")
        guard case let .record(preview)? = failed.runtime.value(of: "preview") else {
            return XCTFail("Missing failed preview state")
        }
        XCTAssertEqual(preview["status"], .string("failed"))
        XCTAssertEqual(failed.calls, ["load", "done", "info:UnknownError"])
    }

    func testControlsUseLegacyFramesInTheHeaderlessPreview() throws {
        let flow = try Flow()
        flow.publish("ready", slug: "example")
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 350, height: 350))
        XCTAssertEqual(flow.find { $0.style.id == "close" }?.frame, CGRect(x: 12, y: 12, width: 36, height: 36))
        XCTAssertEqual(flow.find { $0.style.id == "share" }?.frame, CGRect(x: 302, y: 12, width: 36, height: 36))
        let bubbles = try XCTUnwrap(flow.find { $0.style.id == "bubbles" })
        XCTAssertEqual(bubbles.frame.midX, 175, accuracy: 0.5)
        XCTAssertEqual(bubbles.frame.minY, 16)
        let check = try XCTUnwrap(flow.find { $0.style.id == "bubbleCheck" })
        XCTAssertEqual(check.frame.minX, 10)
        XCTAssertEqual(bubbles.frame.minY + check.frame.minY, 22)
        XCTAssertEqual(flow.find { $0.style.id == "apply" }?.frame, CGRect(x: 12, y: 298, width: 326, height: 40))
    }

    func testSetIsIgnoredAfterLoadFailure() throws {
        let flow = try Flow()
        flow.publish("failed", slug: "example")
        try flow.tap("apply")
        XCTAssertEqual(flow.calls, ["load", "done", "info:UnknownError"])
    }

    func testLocalPreviewAppliesBubblesByDefault() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.runtime.value(of: "bubbled"), .bool(true))
        flow.publish("ready")
        try flow.tap("apply")
        XCTAssertEqual(flow.calls, ["load", "apply:true", "done"])
    }
}
