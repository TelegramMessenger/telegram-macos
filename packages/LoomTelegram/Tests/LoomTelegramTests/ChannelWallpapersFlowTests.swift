import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-142), ChannelWallpapersController.swift before this commit:
// - Modal 370 wide with the channel or group title, an Apply button, a close button and the peer_info.wallpaper analytics screen [testModalMetaAndHoverPlaysSticker, testChannelTitleCloseButtonAndTileLabels]
// - Tile accessibility: No Wallpaper, Wallpaper, or "Wallpaper, <emoji>" with Selected as the value [testChannelTitleCloseButtonAndTileLabels]
// - Choose from File row always enabled; a boost level badge when the chat's level is below minChannelCustomWallpaperLevel [testDismiss…, testLoading…]
// - Remove Wallpaper row only while the custom (file) wallpaper is the selected tile; removing selects No Wallpaper [testRemoveCustomAndApplyNoWallpaper]
// - Tiles: the installed custom wallpaper or "No Wallpaper" first, then every chat theme with its emoticon sticker [testLoading…, testInstalled…]
// - Initial selection: the installed emoticon theme, else the first tile [testInstalledThemeCanBeChangedAndApplied, testRemove…]
// - Tapping a tile selects it; hovering a tile plays its sticker [testInstalled…, testModalMetaAndHoverPlaysSticker]
// - Choose from File: photo panel, file under 10 MB and over 500x500 px decoded in the image service, else the custom-background error alert; then the wallpaper crop preview opened with the previous selection [testImport…; decode, size checks and preview: swift ChannelWallpapersLoomLibrary.importFile]
// - The crop preview's result is moved into the wallpaper cache, replaces the first tile and selects it; no wallpaper from the preview selects No Wallpaper [testImport…, testCropperWithoutWallpaperSelectsNoWallpaper; cache move swift]
// - Apply returns the selected tile's wallpaper (nil for No Wallpaper) and closes; closing without Apply returns nothing [testInstalled…, testRemove…, testDismiss…]
// - Leaving the screen cancels a pending decode or preview [testDismissCancelsImportWithoutApplyingAndGroupUsesItsTitle]
// Legacy bug not copied: an installed local image wallpaper (.image, not yet uploaded) showed as No Wallpaper and Apply dropped it; it is the custom tile here.

final class ChannelWallpapersFlowTests: XCTestCase {
    private final class Capabilities {
        var calls: [String] = []
        var update: ((Value) -> Void)?
        var importReply: (LoomCall, String)?

        func finishImport(_ status: String, _ tile: Value = .null) {
            guard let (call, event) = importReply else { return }
            importReply = nil
            call.send(event, [.string(status), tile])
        }
    }

    private func tile(_ id: String, emoji: String = "") -> Value {
        .record(["id": .string(id), "emoji": .string(emoji), "sticker": .string(""), "image": .string(""), "colors": .list([])])
    }

    private func state(custom: Value = .null, installedTheme: String = "", level: Int = 0, loaded: Bool = true, tiles: [Value]? = nil) -> Value {
        .record([
            "ready": .bool(true), "loaded": .bool(loaded), "boostLevel": .int(level), "requiredLevel": .int(5),
            "badgeWidth": .int(60), "iconWidth": .int(24), "custom": custom, "installedTheme": .string(installedTheme),
            "tiles": .list(tiles ?? [tile("theme-A", emoji: "🌊"), tile("theme-B", emoji: "🌙")]),
        ])
    }

    private func make(_ state: Value, isGroup: Bool = false) throws -> (LoomRuntime, Capabilities) {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let url = packages.appendingPathComponent("WallpaperUI/Sources/WallpaperUI/Loom/channel.wallpapers.loom")
        let libraries = LoomTelegramLibraries.registry()
        let capabilities = Capabilities()
        libraries.implementSource("channelWallpapers.state") { _, _, update in
            capabilities.update = update
            update(state)
            return { capabilities.update = nil }
        }
        libraries.implementAction("channelWallpapers.importFile") { args, call in
            capabilities.calls.append("import \(args[0].text)")
            capabilities.importReply = (call, args[1].text)
        }
        libraries.implementAction("channelWallpapers.cancelImport") { _, _ in
            capabilities.calls.append("cancelImport")
            capabilities.importReply = nil
        }
        libraries.implementAction("ui.done") { args, _ in
            capabilities.calls.append("done \(args.first?.asString ?? "dismissed")")
        }
        libraries.implementAction("ui.info") { args, _ in capabilities.calls.append("info \(args[0].text)") }
        let doc = try LoomCompiler.compile(String(contentsOf: url, encoding: .utf8), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let runtime = LoomRuntime(document: doc, initialState: ["isGroup": .bool(isGroup)], lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        drain(runtime)
        return (runtime, capabilities)
    }

    private func drain(_ runtime: LoomRuntime) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        _ = runtime.flush()
    }

    private func element(_ runtime: LoomRuntime, matching predicate: (Element) -> Bool) -> Element? {
        func find(_ element: Element) -> Element? {
            if predicate(element) { return element }
            for child in element.children {
                if let match = find(child) { return match }
            }
            return nil
        }
        return find(runtime.root)
    }

    private func row(_ runtime: LoomRuntime, _ id: String) -> Element? {
        element(runtime) { $0.style.id == id }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(row(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        drain(runtime)
    }

    func testInstalledThemeCanBeChangedAndApplied() throws {
        let (runtime, capabilities) = try make(state(installedTheme: "theme-B"))
        XCTAssertEqual(row(runtime, "theme-B")?.style.accessibilityValue.asString, "VoiceOver.Common.Selected")
        XCTAssertNil(row(runtime, "remove"))
        try tap(runtime, "theme-A")
        capabilities.update?(state(installedTheme: "theme-B", tiles: [tile("theme-B"), tile("theme-A")]))
        drain(runtime)
        XCTAssertEqual(runtime.value(of: "picked"), .string("theme-A"))
        XCTAssertEqual(row(runtime, "theme-A")?.style.accessibilityValue.asString, "VoiceOver.Common.Selected")
        XCTAssertTrue(runtime.handle("primary"))
        drain(runtime)
        XCTAssertEqual(capabilities.calls, ["cancelImport", "done theme-A"])
    }

    func testRemoveCustomAndApplyNoWallpaper() throws {
        let custom = tile("custom")
        let (runtime, capabilities) = try make(state(custom: custom))
        XCTAssertNil(row(runtime, "none"))
        XCTAssertEqual(row(runtime, "custom")?.style.accessibilityValue.asString, "VoiceOver.Common.Selected")
        try tap(runtime, "theme-B")
        XCTAssertNil(row(runtime, "remove"))
        try tap(runtime, "custom")
        try tap(runtime, "remove")
        capabilities.update?(state(custom: custom))
        drain(runtime)
        XCTAssertNil(row(runtime, "custom"))
        XCTAssertNil(row(runtime, "remove"))
        XCTAssertEqual(row(runtime, "none")?.style.accessibilityValue.asString, "VoiceOver.Common.Selected")
        XCTAssertTrue(runtime.handle("primary"))
        drain(runtime)
        XCTAssertEqual(capabilities.calls, ["cancelImport", "done none"])
    }

    func testImportRetainsSelectionOnInvalidFileAndSelectsTheCroppedImage() throws {
        let (runtime, capabilities) = try make(state(installedTheme: "theme-A"))
        try tap(runtime, "choose")
        capabilities.finishImport("invalid")
        drain(runtime)
        XCTAssertEqual(row(runtime, "theme-A")?.style.accessibilityValue.asString, "VoiceOver.Common.Selected")
        try tap(runtime, "choose")
        let imported = tile("imported")
        capabilities.finishImport("applied", imported)
        drain(runtime)
        XCTAssertEqual(runtime.value(of: "importedCustom"), imported)
        XCTAssertEqual(row(runtime, "imported")?.style.accessibilityValue.asString, "VoiceOver.Common.Selected")
        XCTAssertNotNil(row(runtime, "remove"))
        XCTAssertTrue(runtime.handle("primary"))
        drain(runtime)
        XCTAssertEqual(capabilities.calls, ["import theme-A", "info Appearance.CustomBackground.ImageError", "import theme-A", "cancelImport", "done imported"])
    }

    func testDismissCancelsImportWithoutApplyingAndGroupUsesItsTitle() throws {
        let (runtime, capabilities) = try make(state(level: 5), isGroup: true)
        XCTAssertTrue(runtime.handle("appear"))
        drain(runtime)
        XCTAssertEqual(runtime.value(of: "titleKey"), .string("ChannelWallpaper.Title.Group"))
        XCTAssertNil(element(runtime) { $0.style.image == "channelWallpaper:boostBadge" })
        try tap(runtime, "choose")
        XCTAssertTrue(runtime.handle("close"))
        drain(runtime)
        capabilities.finishImport("applied", tile("imported"))
        drain(runtime)
        XCTAssertNil(row(runtime, "imported"))
        XCTAssertEqual(capabilities.calls, ["import none", "cancelImport", "done dismissed"])
    }

    func testLoadingKeepsChooseAvailableAndEmptyGalleryOffersNoWallpaper() throws {
        let (runtime, capabilities) = try make(state(loaded: false, tiles: []))
        XCTAssertNotNil(row(runtime, "choose"))
        XCTAssertNotNil(element(runtime) { $0.style.image == "channelWallpaper:boostBadge" })
        XCTAssertNil(row(runtime, "none"))
        capabilities.update?(state(tiles: []))
        drain(runtime)
        XCTAssertEqual(row(runtime, "none")?.style.accessibilityValue.asString, "VoiceOver.Common.Selected")
        XCTAssertTrue(capabilities.calls.isEmpty)
    }

    func testCropperWithoutWallpaperSelectsNoWallpaper() throws {
        let custom = tile("custom")
        let (runtime, capabilities) = try make(state(custom: custom, installedTheme: "theme-A"))
        try tap(runtime, "choose")
        capabilities.finishImport("applied")
        drain(runtime)
        XCTAssertNil(row(runtime, "custom"))
        XCTAssertEqual(row(runtime, "none")?.style.accessibilityValue.asString, "VoiceOver.Common.Selected")
        XCTAssertTrue(runtime.handle("primary"))
        drain(runtime)
        XCTAssertEqual(capabilities.calls, ["import theme-A", "cancelImport", "done none"])
    }

    func testModalMetaAndHoverPlaysSticker() throws {
        let sticker: Value = .record(["id": .string("theme-A"), "emoji": .string("🌊"), "sticker": .string("sticker-1"), "image": .string(""), "colors": .list([])])
        let (runtime, _) = try make(state(tiles: [sticker]))
        XCTAssertEqual(runtime.document.meta["presentation"], .string("modal"))
        XCTAssertEqual(runtime.document.meta["button"], .string("Modal.Apply"))
        XCTAssertEqual(runtime.document.meta["width"], .int(370))
        XCTAssertEqual(runtime.document.meta["analytics"], .string("peer_info.wallpaper"))
        XCTAssertNotNil(element(runtime) { $0.style.image == "sticker-1:still" })
        let overlay = try XCTUnwrap(row(runtime, "theme-A"))
        runtime.perform(action: try XCTUnwrap(overlay.style.onHover), on: overlay, arguments: [.bool(true)])
        drain(runtime)
        XCTAssertNotNil(element(runtime) { $0.style.image == "sticker-1:play" })
        runtime.perform(action: try XCTUnwrap(overlay.style.onHover), on: overlay, arguments: [.bool(false)])
        drain(runtime)
        XCTAssertNotNil(element(runtime) { $0.style.image == "sticker-1:still" })
    }

    func testChannelTitleCloseButtonAndTileLabels() throws {
        let (runtime, capabilities) = try make(state(custom: tile("custom")))
        XCTAssertEqual(runtime.document.meta["closeButton"], .bool(true))
        XCTAssertEqual(runtime.document.meta["returnKey"], .string("primary"))
        XCTAssertTrue(runtime.handle("appear"))
        drain(runtime)
        XCTAssertEqual(runtime.value(of: "titleKey"), .string("ChannelWallpaper.Title"))
        XCTAssertEqual(row(runtime, "custom")?.style.accessibilityLabel, "VoiceOver.Common.Wallpaper")
        XCTAssertEqual(row(runtime, "theme-A")?.style.accessibilityLabel, "VoiceOver.Common.Wallpaper, 🌊")
        XCTAssertNotEqual(row(runtime, "theme-A")?.style.accessibilityValue.asString, "VoiceOver.Common.Selected")
        try tap(runtime, "remove")
        XCTAssertEqual(row(runtime, "none")?.style.accessibilityLabel, "ChannelWallpaper.NoWallpaper")
        XCTAssertTrue(runtime.handle("close"))
        drain(runtime)
        XCTAssertEqual(capabilities.calls, ["cancelImport", "done dismissed"])
    }
}
