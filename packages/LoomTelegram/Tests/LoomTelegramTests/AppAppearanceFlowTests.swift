import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

// Legacy behaviour (S-066):
// - title Telegram.AppearanceViewController, analytics screen settingsAppearance, right bar "more" button
// - focusOnItemTag scrolls to and focuses the row (fontSize, theme, autoNight, chatMode, accentColor) -> ui.reveal(focus) on appear
// - theme strip tap (togglePalette): monochrome marks the intro tried; auto-night on -> night-mode confirmation, then auto-night off + apply; otherwise apply directly
// - theme strip menu for a theme with a cloud reference: Edit (creator only), Share, Remove; Remove asks for confirmation, then deleteThemeInteractively (+ reset to default when current)
// - accent list: custom swatch opens CustomAccentColorModalController, a plain accent sets withUpdatedAccentColor, a cloud accent applies its cloud theme
// - accent menu: cloud accents get Share and Remove (no Edit); plain accents get no menu
// - the current accent swatch is shown when it is not in the list
// - dark mode switch: auto-night on -> confirmation, then auto-night off + toggle; otherwise toggle directly
// - bubbles switch -> withUpdatedBubbled
// - chat background row (bubbles only) -> ChatWallpaperModalController morphing from the row
// - your name colour row -> push the select colour controller
// - monochrome content switch and its footer (monochrome palettes only) -> withUpdatedContentFilter
// - text size slider -> withUpdatedFontSize(sizes[index])
// - font row -> font family menu -> withUpdatedFontFamily
// - auto-night row -> push AutoNightSettingsController, value system/scheduled/disabled
// - dock icons: tap on an unselected icon -> updateDockSettings (premium without Premium -> Premium boarding); selected icon does nothing
// - more menu (not on the system theme): New Theme, Export Theme, Share (cloud theme only), Reset (cloud theme or non-basic accent)

final class AppAppearanceFlowTests: XCTestCase {
    private var calls: [String] = []
    private var record: [String: Value] = [:]
    private var autoNightAtClick = false
    private var publish: ((Value) -> Void)?
    private var confirmPalette: (() -> Void)?

    private func makeRuntime(focus: String = "") throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.appearance.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let record = self.record
        libraries.implementSource("appearance.state") { [weak self] _, _, update in
            self?.publish = update
            update(.record(record))
            return {}
        }
        for name in ["autoNight", "nameColor", "newTheme", "exportTheme", "shareCurrent", "reset"] {
            libraries.implementAction("appearance." + name) { [unowned self] _, _ in self.calls.append(name) }
        }
        for name in ["bubbles", "fontSize", "fontFamily", "monochrome", "accent", "chatBackground", "editTheme", "shareTheme", "removeTheme", "dockIcon"] {
            libraries.implementAction("appearance." + name) { [unowned self] args, _ in self.calls.append(name + ":" + args.map { $0.text }.joined(separator: ",")) }
        }
        libraries.implementAction("appearance.toggleDark") { [unowned self] args, call in
            let confirmed = args.first?.isTruthy ?? false
            self.calls.append("toggleDark:\(confirmed)")
            if !confirmed, self.autoNightAtClick {
                call.send("confirmDark", [])
            }
        }
        libraries.implementAction("appearance.pickTheme") { [unowned self] args, _ in
            let id = args[0].text
            self.calls.append("pickTheme:" + id)
            if self.autoNightAtClick {
                self.confirmPalette = { [weak self] in self?.calls.append("applyTheme:" + id) }
            }
        }
        libraries.implementAction("ui.menu") { [unowned self] args, _ in
            let ids = (args[1].asList ?? []).compactMap { value -> String? in if case let .record(r) = value { return r.dictionary["id"]?.text } else { return nil } }
            self.calls.append("menu:" + args[0].text + ":" + ids.joined(separator: ","))
        }
        libraries.implementAction("ui.confirm") { [unowned self] args, _ in self.calls.append("confirm:" + args[0].text) }
        libraries.implementAction("ui.reveal") { [unowned self] args, _ in self.calls.append("reveal:" + args[0].text) }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "Telegram.AppearanceViewController")
        XCTAssertEqual(doc.meta["analytics"], .string("settings.appearance"))
        XCTAssertEqual(doc.meta["rightButton"], .string("more"))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        if !focus.isEmpty { runtime.set("focus", .string(focus)) }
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

    private func base() -> [String: Value] {
        let blue: Value = .record(["hue": .int(215), "saturation": .double(0.75), "brightness": .double(0.97)])
        return [
            "ready": true, "preview": 1, "bubbled": false, "backdrop": .int(0xffffffff), "background": .record(["kind": "plain"]),
            "localThemes": .record(["dayClassic": .record(["id": "dayClassic", "parent": "dayClassic"])]),
            "cloudThemes": .list([
                .record(["id": "c7", "title": "Cloud", "cached": false, "creator": true, "hasFile": true]),
                .record(["id": "c8", "title": "Cloud", "hasSettings": true]),
            ]),
            "cloudSettings": .list([
                .record(["id": "c8", "title": "Cloud", "settings": .list([
                    .record(["base": .int(0), "color": .int(0xfff83b4c), "messages": .list([.int(0xffff7999), .int(0xfff83b4c)])]),
                ])]),
            ]),
            "parent": "dayClassic", "paletteName": "dayClassic", "triedMonochrome": true,
            "paletteAccents": .list([.record(["color": .int(0xff3e88f7), "messages": .list([]), "hsb": blue])]),
            "currentAccent": .int(0xff3e88f7), "currentHSB": blue, "ring": .int(0xffffffff), "dark": false,
            "nameColor": "appearance.nameColor:1", "nameColorWidth": 24, "saturation": 1,
            "fontSize": 13, "families": .list(["system", "serif"]), "fontFamily": "system",
            "dock": .list([]), "activeParent": "dayClassic", "customAccent": true,
        ]
    }

    func testPaintsSkeletonWhenNotReady() throws {
        record = base()
        record["ready"] = .bool(false)
        record["nameColor"] = .string("")
        let runtime = try makeRuntime()
        XCTAssertNil(runtime.document.meta["ready"])
        for id in ["theme_preview", "theme_list", "theme_accent_list", "theme_night_mode", "theme_chat_mode", "name_color", "theme_text_size", "theme_font_family", "theme_auto_night"] {
            XCTAssertNotNil(find(runtime, id), id)
        }
        XCTAssertFalse(collect(runtime.root) { if case let .record(r) = $0.style.gradient { return r["type"] == .string("shimmer") }; return false }.isEmpty)
        XCTAssertTrue(runtime.handle("toggle", [.string("theme_night_mode")]))
        XCTAssertTrue(runtime.handle("open", [.string("theme_auto_night")]))
        XCTAssertTrue(runtime.handle("select", [.string("theme_text_size"), .int(4)]))
        XCTAssertTrue(runtime.handle("rightButton", []))
        XCTAssertEqual(calls, ["menu:moreMenu:new,export,reset"])
    }

    func testMonochromeKeepsItsFirstPositionWhenTheBadgeDisappears() throws {
        record = base()
        record["ready"] = false
        record["triedMonochrome"] = false
        record["localThemes"] = .record([
            "dayClassic": .record(["id": "dayClassic", "parent": "dayClassic"]),
            "monochrome": .record(["id": "monochrome", "parent": "monochrome"]),
        ])
        let runtime = try makeRuntime()
        let publish = try XCTUnwrap(publish)
        record["ready"] = true
        publish(.record(record))
        _ = runtime.flush()
        func themeOrder() -> [String] {
            collect(runtime.root) { $0.style.id.hasPrefix("theme.") }.map { $0.style.id }
        }
        let expected = ["theme.monochrome", "theme.dayClassic", "theme.c7"]
        XCTAssertEqual(themeOrder(), expected)
        XCTAssertNotNil(collect(runtime.root) { $0.style.image == "icon.newBadge" }.first)
        record["triedMonochrome"] = true
        record["parent"] = "monochrome"
        publish(.record(record))
        _ = runtime.flush()
        XCTAssertEqual(themeOrder(), expected)
        XCTAssertNil(collect(runtime.root) { $0.style.image == "icon.newBadge" }.first)
        XCTAssertEqual(find(runtime, "monochrome")?.style.accessibilityValue, .bool(true))

        let reopened = try makeRuntime()
        XCTAssertEqual(collect(reopened.root) { $0.style.id.hasPrefix("theme.") }.map { $0.style.id },
                       ["theme.dayClassic", "theme.monochrome", "theme.c7"])
    }

    func testRowsAndSwitches() throws {
        record = base()
        let runtime = try makeRuntime()
        for id in ["theme_preview", "theme_list", "theme_accent_list", "theme_night_mode", "theme_chat_mode", "name_color", "theme_text_size", "theme_font_family", "theme_auto_night", "theme.c7"] {
            XCTAssertNotNil(find(runtime, id), id)
        }
        XCTAssertNil(find(runtime, "theme_wallpaper"))
        XCTAssertNil(find(runtime, "theme_monochrome_content"))
        XCTAssertNil(find(runtime, "dock_icon"))
        XCTAssertTrue(runtime.handle("toggle", [.string("theme_night_mode")]))
        XCTAssertTrue(runtime.handle("toggle", [.string("theme_chat_mode")]))
        XCTAssertTrue(runtime.handle("open", [.string("name_color")]))
        XCTAssertTrue(runtime.handle("open", [.string("theme_auto_night")]))
        XCTAssertTrue(runtime.handle("select", [.string("theme_text_size"), .int(4)]))
        XCTAssertTrue(runtime.handle("select", [.string("theme_font_family")]))
        XCTAssertTrue(runtime.handle("pickFont", [.string("serif")]))
        XCTAssertEqual(calls, ["toggleDark:false", "bubbles:true", "nameColor", "autoNight", "fontSize:15", "menu:pickFont:system,serif", "fontFamily:serif"])
    }

    func testBubbledMonochromeAndDock() throws {
        record = base()
        record["bubbled"] = .bool(true)
        record["parent"] = "monochrome"
        record["dock"] = .list([.record(["fileName": "Default.icns", "local": true])])
        let runtime = try makeRuntime()
        XCTAssertNotNil(find(runtime, "theme_wallpaper"))
        XCTAssertNotNil(find(runtime, "theme_monochrome_content"))
        XCTAssertNotNil(find(runtime, "dock_icon"))
        XCTAssertTrue(runtime.handle("open", [.string("theme_wallpaper")]))
        XCTAssertTrue(runtime.handle("toggle", [.string("theme_monochrome_content")]))
        XCTAssertEqual(calls, ["chatBackground:theme_wallpaper", "monochrome:true"])
    }

    func testThemesConfirmWhenAutoNightIsOn() throws {
        record = base()
        autoNightAtClick = true
        let runtime = try makeRuntime()
        XCTAssertTrue(runtime.handle("open", [.string("c7")]))
        XCTAssertEqual(calls, ["pickTheme:c7"])
        try XCTUnwrap(confirmPalette)()
        XCTAssertEqual(calls, ["pickTheme:c7", "applyTheme:c7"])
    }

    func testPaletteConfirmationKeepsTheClickedThemeWhenAMenuChangesSelection() throws {
        record = base()
        autoNightAtClick = true
        let runtime = try makeRuntime()
        XCTAssertTrue(runtime.handle("open", [.string("dayClassic")]))
        XCTAssertTrue(runtime.handle("menu", [.string("c7")]))
        XCTAssertFalse(runtime.handle("themeConfirmed", []))
        try XCTUnwrap(confirmPalette)()
        XCTAssertTrue(runtime.handle("themeMenu", [.string("share")]))
        XCTAssertEqual(calls, ["pickTheme:dayClassic", "menu:themeMenu:edit,share,remove", "applyTheme:dayClassic", "shareTheme:c7"])
    }

    func testDarkToggleConfirmsUsingLiveAutoNightInsteadOfTheLastRender() throws {
        record = base()
        autoNightAtClick = true
        let renderedOff = try makeRuntime()
        XCTAssertTrue(renderedOff.handle("toggle", [.string("theme_night_mode")]))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        _ = renderedOff.flush()
        XCTAssertEqual(calls, ["toggleDark:false", "confirm:darkConfirmed"])
        XCTAssertTrue(renderedOff.handle("darkConfirmed", []))
        XCTAssertEqual(calls, ["toggleDark:false", "confirm:darkConfirmed", "toggleDark:true"])

        calls.removeAll()
        record["systemBased"] = true
        autoNightAtClick = false
        let renderedOn = try makeRuntime()
        XCTAssertTrue(renderedOn.handle("toggle", [.string("theme_night_mode")]))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        _ = renderedOn.flush()
        XCTAssertEqual(calls, ["toggleDark:false"])
    }

    func testThemeAndAccentMenus() throws {
        record = base()
        let runtime = try makeRuntime()
        XCTAssertTrue(runtime.handle("menu", [.string("dayClassic")]))
        XCTAssertTrue(runtime.handle("menu", [.string("c7")]))
        XCTAssertTrue(runtime.handle("themeMenu", [.string("remove")]))
        XCTAssertTrue(runtime.handle("removeConfirmed", []))
        XCTAssertTrue(runtime.handle("themeMenu", [.string("edit")]))
        XCTAssertTrue(runtime.handle("themeMenu", [.string("share")]))
        let accent = try XCTUnwrap(find(runtime, "theme_accent_list"))
        XCTAssertFalse(accent.children.isEmpty)
        XCTAssertEqual(calls, ["menu:themeMenu:edit,share,remove", "confirm:removeConfirmed", "removeTheme:c7", "editTheme:c7", "shareTheme:c7"])
    }

    func testMoreMenuAndFocus() throws {
        record = base()
        let runtime = try makeRuntime(focus: "theme_text_size")
        _ = runtime.handle("appear", [])
        XCTAssertTrue(runtime.handle("rightButton", []))
        XCTAssertTrue(runtime.handle("moreMenu", [.string("reset")]))
        XCTAssertEqual(calls, ["reveal:theme_text_size", "menu:moreMenu:new,export,reset", "reset"])
    }

    private func collect(_ root: Element, _ match: (Element) -> Bool) -> [Element] {
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(root)
        return out
    }

    func testThemePickWithoutAutoNightAppliesDirectly() throws {
        record = base()
        let runtime = try makeRuntime()
        XCTAssertTrue(runtime.handle("open", [.string("dayClassic")]))
        XCTAssertEqual(calls, ["pickTheme:dayClassic"])
    }

    func testAccentTapsAndMenus() throws {
        record = base()
        record["activeCloud"] = "c8"
        record["accentBubbles"] = true
        record["paletteAccents"] = .list([.record([
            "color": .int(0xff3e88f7),
            "messages": .list([.int(0x08010203)]),
            "hsb": .record(["hue": .int(215), "saturation": .double(0.75), "brightness": .double(0.97)]),
        ])])
        let runtime = try makeRuntime()
        let list = try XCTUnwrap(find(runtime, "theme_accent_list"))
        let custom = try XCTUnwrap(collect(list) { $0.style.accessibilityLabel == "VoiceOver.Common.CustomColor" && $0.style.onTap != nil }.first)
        let plain = try XCTUnwrap(collect(list) { $0.style.accessibilityLabel == "VoiceOver.Common.Color, VoiceOver.Color.Blue" && $0.style.onTap != nil }.first)
        let cloud = try XCTUnwrap(collect(list) { $0.style.accessibilityLabel == "Cloud" && $0.style.onTap != nil }.first)
        XCTAssertEqual(collect(list) { $0.style.onTap != nil }.count, 3)
        let gradients = collect(list) { $0.style.gradient != .null }.compactMap { element -> Value? in
            guard case let .record(gradient) = element.style.gradient else { return nil }
            return gradient["colors"]
        }
        XCTAssertEqual(gradients, [
            .list(["#01020308", "#01020308"]),
            .list(["#ff7999ff", "#f83b4cff"]),
        ])
        runtime.perform(action: try XCTUnwrap(custom.style.onTap), on: custom)
        runtime.perform(action: try XCTUnwrap(plain.style.onTap), on: plain)
        runtime.perform(action: try XCTUnwrap(cloud.style.onTap), on: cloud)
        runtime.perform(action: try XCTUnwrap(plain.style.onMenu), on: plain)
        runtime.perform(action: try XCTUnwrap(cloud.style.onMenu), on: cloud)
        XCTAssertTrue(runtime.handle("themeMenu", [.string("share")]))
        XCTAssertTrue(runtime.handle("themeMenu", [.string("remove")]))
        XCTAssertTrue(runtime.handle("removeConfirmed", []))
        XCTAssertEqual(calls, ["accent:custom", "accent:a0", "accent:a1", "menu:themeMenu:share,remove", "shareTheme:a1", "confirm:removeConfirmed", "removeTheme:a1"])
    }

    func testDockIconTapsOnlyUnselected() throws {
        record = base()
        record["dockSelection"] = "Default.icns"
        record["dock"] = .list([
            .record(["fileName": "Default.icns", "local": true]),
            .record(["fileName": "Premium.icns", "local": true]),
            .record(["local": true]),
            .record(["fileName": "", "local": true]),
            .record(["fileName": "Downloading.icns", "local": false]),
        ])
        let runtime = try makeRuntime()
        let dock = try XCTUnwrap(find(runtime, "dock_icon"))
        let selected = try XCTUnwrap(collect(dock) { $0.style.accessibilityLabel == "Default" && $0.style.onTap != nil }.first)
        let other = try XCTUnwrap(collect(dock) { $0.style.accessibilityLabel == "Premium" && $0.style.onTap != nil }.first)
        let downloading = try XCTUnwrap(collect(dock) { $0.style.accessibilityLabel == "Downloading" && $0.style.onTap != nil }.first)
        XCTAssertTrue(downloading.style.disabled)
        let unnamed = collect(dock) { $0.style.accessibilityLabel == "AppearanceSettings.DockIcon" && $0.style.onTap != nil }
        XCTAssertEqual(unnamed.count, 2)
        runtime.perform(action: try XCTUnwrap(selected.style.onTap), on: selected)
        runtime.perform(action: try XCTUnwrap(other.style.onTap), on: other)
        for icon in unnamed {
            runtime.perform(action: try XCTUnwrap(icon.style.onTap), on: icon)
        }
        XCTAssertEqual(calls, ["dockIcon:Premium.icns", "dockIcon:2", "dockIcon:"])
    }

    func testMoreButtonIsHiddenForTheSystemTheme() throws {
        record = base()
        record["activeParent"] = "system"
        let runtime = try makeRuntime()
        func hidden() -> Bool? {
            guard case let .record(button)? = runtime.value(of: "more") else { return nil }
            return button["hidden"]?.isTruthy
        }
        XCTAssertEqual(hidden(), true)
        let publish = try XCTUnwrap(publish)
        record["activeParent"] = "dayClassic"
        publish(.record(record))
        _ = runtime.flush()
        XCTAssertEqual(hidden(), false)
        XCTAssertTrue(runtime.handle("rightButton", []))
        XCTAssertEqual(calls, ["menu:moreMenu:new,export,reset"])
        record["activeParent"] = "system"
        publish(.record(record))
        _ = runtime.flush()
        XCTAssertEqual(hidden(), true)
    }

    func testMoreMenuCloudActionsAndSystemTheme() throws {
        record = base()
        record["activeCloud"] = "c7"
        record["customAccent"] = false
        let runtime = try makeRuntime()
        XCTAssertTrue(runtime.handle("rightButton", []))
        XCTAssertTrue(runtime.handle("moreMenu", [.string("new")]))
        XCTAssertTrue(runtime.handle("moreMenu", [.string("export")]))
        XCTAssertTrue(runtime.handle("moreMenu", [.string("share")]))
        XCTAssertEqual(calls, ["menu:moreMenu:new,export,share,reset", "newTheme", "exportTheme", "shareCurrent"])

        calls = []
        record = base()
        record["activeParent"] = "system"
        record["ready"] = .bool(false)
        let system = try makeRuntime()
        XCTAssertTrue(system.handle("rightButton", []))
        XCTAssertEqual(calls, [])
    }
}
