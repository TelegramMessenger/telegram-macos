import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-149):
// - A wallpaper equal to the current theme wallpaper inherits its blur; a pattern without colours gets the default #d6e2ee at 50%
// - Share appears only for colour, gradient and file wallpapers and shares the t.me bg/ link (slug with mode=blur, bg_color, intensity (default 50), rotation; colour hex; gradient hexes with rotation)
// - The close button closes without applying
// - Blurred toggle only for photos and non-pattern files; it toggles blur
// - Colour and Pattern toggles for colour, gradient and pattern wallpapers; rotate button for gradients and patterns
// - The colour and pattern drawers are exclusive; tapping the active toggle closes its drawer
// - Opening the pattern drawer on a plain colour or gradient shows the first pattern
// - Colour drawer: select a swatch, add a colour (duplicates the selected one, at most 4), remove the selected colour from the hex editor, set the colour from the picker or hex editor
// - Rotate: a 2-colour gradient steps 45 degrees and wraps to none at 360; more than 2 colours animates the gradient and resets rotation
// - Pattern drawer lists "none" plus the pattern wallpapers from engine.themes.wallpapers(); choosing one applies it with the current colours and intensity; "none" turns it back into a colour or gradient
// - Intensity slider only while a pattern is applied; it updates the pattern intensity
// - Pattern panel (WallpaperPatternPreviewController, S-266): 80 pt tiles in a horizontal strip, the none tile drawn in the current colours, a checkmark on the selected tile, tiles labelled None and Pattern N
// - Preview shows two sample bubbles and, for a chat, a "not applied to peer" service message
// - Loading progress while the wallpaper resource is fetching
// - Apply for both in a 1:1 chat without Premium opens Premium boarding and keeps the preview open
// - Apply closes only this modal for a custom source and all modals otherwise
// - Apply from gallery, link or settings crops, caches, updates the theme (wallpaper, default, associated theme, bubbles), installs the wallpaper (and saves it for links), then calls onComplete
// - Apply for a chat or message turns bubbles on, uploads a photo through the pending peer media upload manager or calls setChatWallpaper / setExistingChatWallpaper with forBoth, then calls onComplete
// - Apply for a custom source crops, caches and calls onComplete
// - The library-side engine calls above live in WallpaperUI and are not reachable from LoomTests; these tests assert the screen's dispatch to them

final class WallpaperPreviewFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("WallpaperUI/Sources/WallpaperUI/Loom/wallpaper.preview.loom"), encoding: .utf8)
    }

    private func bundledBinary() throws -> Data {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try LoomScreenBuild.binary(at: root.appendingPathComponent("WallpaperUI/Sources/WallpaperUI/Loom/wallpaper.preview.loomb"), profile: .telegram)
    }

    private func sampleState(
        wallpaperKind: String = "gradient",
        colors: [String] = ["#3e6b89", "#9cc4e4"],
        selectedColor: Int = 1,
        rotation: Int = 45,
        showBlur: Bool = false,
        showColor: Bool = true,
        showPattern: Bool = true,
        showRotate: Bool = true,
        isBlurred: Bool = false,
        hasPattern: Bool = false,
        isMultiColor: Bool = false,
        canShare: Bool = true,
        forBothPeerName: String? = nil,
        forBoth: Bool = false,
        requiresPremiumForBoth: Bool = false,
        closeAllOnApply: Bool = true,
        fetching: Bool = false,
        fetchProgress: Double = 0,
        intensity: Int = 80,
        patternImage: String = "",
        patternIntensity: Int = 50,
        invert: Bool = false
    ) -> Value {
        let patterns: [Value] = [
            .record(["id": .string("none"), "isNone": .bool(true), "selected": .bool(!hasPattern), "thumb": .string("")]),
            .record(["id": .string("101"), "isNone": .bool(false), "selected": .bool(hasPattern), "thumb": .string("wpPat:101:k"), "number": .int(1)]),
        ]
        return .record([
            "ready": .bool(true),
            "wallpaperKind": .string(wallpaperKind),
            "colors": .list(colors.map(Value.string)),
            "selectedColor": .int(selectedColor),
            "selectedHex": .string(colors.isEmpty ? "" : colors[min(selectedColor, colors.count - 1)].uppercased()),
            "rotation": .int(rotation),
            "patternImage": .string(patternImage),
            "patternIntensity": .int(patternIntensity),
            "invert": .bool(invert),
            "previewKey": .string("0"),
            "showBlur": .bool(showBlur),
            "showColor": .bool(showColor),
            "showPattern": .bool(showPattern),
            "showRotate": .bool(showRotate),
            "isBlurred": .bool(isBlurred),
            "hasPattern": .bool(hasPattern),
            "isMultiColor": .bool(isMultiColor),
            "canShare": .bool(canShare),
            "forBothPeerName": forBothPeerName.map(Value.string) ?? .null,
            "forBoth": .bool(forBoth),
            "requiresPremiumForBoth": .bool(requiresPremiumForBoth),
            "closeAllOnApply": .bool(closeAllOnApply),
            "fetching": .bool(fetching),
            "fetchProgress": .double(fetchProgress),
            "pillTint": .string("#292b36"),
            "pillTintAlpha": .double(0.5),
            "pillTintSelected": .string("#1e2029"),
            "pillTintSelectedAlpha": .double(0.5),
            "forBothTintSelected": .string("#1e2029"),
            "forBothTintSelectedAlpha": .double(0.5),
            "patterns": .list(patterns),
            "intensity": .int(intensity),
            "themeRev": .int(0),
        ])
    }

    private func makeHarness(initial: Value) throws -> (runtime: LoomRuntime, push: (Value) -> Void, calls: () -> [String], disposed: () -> Bool) {
        let libraries = LoomTelegramLibraries.registry()
        var recorded: [String] = []
        var pushState: ((Value) -> Void)?
        var wasDisposed = false

        libraries.implementSource("wallpaperPreview.state") { _, _, update in
            pushState = update
            update(initial)
            return { wasDisposed = true }
        }
        libraries.implementAction("wallpaperPreview.toggleBlur") { _, _ in recorded.append("toggleBlur") }
        libraries.implementAction("wallpaperPreview.toggleForBoth") { _, _ in recorded.append("toggleForBoth") }
        libraries.implementAction("wallpaperPreview.selectColor") { args, _ in recorded.append("selectColor:\(args[0].asInt ?? -1)") }
        libraries.implementAction("wallpaperPreview.addColor") { _, _ in recorded.append("addColor") }
        libraries.implementAction("wallpaperPreview.removeColor") { _, _ in recorded.append("removeColor") }
        libraries.implementAction("wallpaperPreview.setColor") { args, _ in recorded.append("setColor:\(args[0].text)") }
        libraries.implementAction("wallpaperPreview.rotate") { _, _ in recorded.append("rotate") }
        libraries.implementAction("wallpaperPreview.openPattern") { _, _ in recorded.append("openPattern") }
        libraries.implementAction("wallpaperPreview.selectPattern") { args, _ in recorded.append("selectPattern:\(args[0].text)") }
        libraries.implementAction("wallpaperPreview.setIntensity") { args, _ in recorded.append("setIntensity:\(args[0].asInt ?? -1)") }
        libraries.implementAction("wallpaperPreview.share") { _, _ in recorded.append("share") }
        libraries.implementAction("wallpaperPreview.apply") { _, _ in recorded.append("apply") }
        libraries.implementAction("wallpaperPreview.openPremium") { _, _ in recorded.append("openPremium") }
        libraries.implementAction("ui.done") { _, _ in recorded.append("ui.done") }
        libraries.implementAction("ui.closeModals") { _, _ in recorded.append("ui.closeModals") }

        let compiled = try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded()
        let doc = try Document(data: compiled)
        let environment = DefaultEnvironment(strings: [
            "Channel.Wallpaper.ApplyBoth": "Apply for Me and %@",
            "Chat.WP.Pattern.None": "None",
            "VoiceOver.Wallpaper.PatternItem": "Pattern %1$d",
        ])
        let runtime = LoomRuntime(document: doc, environment: environment, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (
            runtime,
            { value in pushState?(value); _ = runtime.flush() },
            { recorded },
            { wasDisposed }
        )
    }

    private func elementsById(_ root: Element) -> [String: Element] {
        var ids: [String: Element] = [:]
        func visit(_ e: Element) {
            if !e.style.id.isEmpty { ids[e.style.id] = e }
            e.children.forEach(visit)
        }
        visit(root)
        return ids
    }

    private func element(_ runtime: LoomRuntime, label: String) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.accessibilityLabel == label { found = $0 } }
        return found
    }

    private func tapElement(_ runtime: LoomRuntime, label: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let element = element(runtime, label: label), let action = element.style.onTap else {
            XCTFail("Missing tappable element \(label)", file: file, line: line)
            return
        }
        runtime.perform(action: action, on: element)
        _ = runtime.flush()
    }

    private func tap(_ runtime: LoomRuntime, _ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let ids = elementsById(runtime.root)
        guard let element = ids[id], let action = element.style.onTap else {
            XCTFail("Missing tappable element \(id)", file: file, line: line)
            return
        }
        runtime.perform(action: action, on: element)
        _ = runtime.flush()
    }

    func testCompiledBinaryMatchesSource() throws {
        let libraries = LoomTelegramLibraries.registry()
        let compiled = try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded()
        XCTAssertEqual(try bundledBinary(), compiled)
    }

    func testUserTrustRejected() throws {
        let libraries = LoomTelegramLibraries.registry()
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
    }

    private func wallpaperRecords(_ runtime: LoomRuntime) -> [[String: Value]] {
        var found: [[String: Value]] = []
        runtime.root.forEachDescendant {
            if case let .record(g) = $0.style.gradient, g.dictionary["type"]?.text == "wallpaper" {
                found.append(g.dictionary)
            }
        }
        return found
    }

    func testPatternWallpaperDrawsThroughTheEngineWithExplicitInvertAndIntensity() throws {
        let h = try makeHarness(initial: sampleState(
            wallpaperKind: "pattern",
            colors: ["#3e6b89", "#9cc4e4"],
            hasPattern: true,
            patternImage: "wpLoaded:3",
            patternIntensity: 60,
            invert: true
        ))
        let records = wallpaperRecords(h.runtime)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?["pattern"]?.text, "wpLoaded:3")
        XCTAssertEqual(records.first?["intensity"]?.asInt, 60)
        XCTAssertEqual(records.first?["invert"], .bool(true))
        XCTAssertEqual(records.first?["rotation"]?.asInt, 45)
        var mediaKeys: [String] = []
        h.runtime.root.forEachDescendant { if $0.style.image.hasPrefix("wpBg:") { mediaKeys.append($0.style.image) } }
        XCTAssertTrue(mediaKeys.isEmpty)

        h.push(sampleState(wallpaperKind: "pattern", colors: ["#3e6b89", "#9cc4e4"], hasPattern: true, patternImage: "wpLoaded:4", patternIntensity: 60, invert: false))
        XCTAssertEqual(wallpaperRecords(h.runtime).first?["pattern"]?.text, "wpLoaded:4")
        XCTAssertEqual(wallpaperRecords(h.runtime).first?["invert"], .bool(false))
    }

    func testPhotoWallpaperDrawsThePreBlurredImageOverTheCardWithoutColours() throws {
        let h = try makeHarness(initial: sampleState(
            wallpaperKind: "photo",
            colors: [],
            selectedColor: 0,
            rotation: 0,
            showBlur: true,
            showColor: false,
            showPattern: false,
            showRotate: false,
            patternImage: "wpLoaded:2"
        ))
        let records = wallpaperRecords(h.runtime)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?["pattern"]?.text, "wpLoaded:2")
        XCTAssertEqual(records.first?["colors"], .list([]))

        h.push(sampleState(wallpaperKind: "photo", colors: [], selectedColor: 0, rotation: 0, showBlur: true, showColor: false, showPattern: false, showRotate: false, patternImage: ""))
        XCTAssertTrue(wallpaperRecords(h.runtime).isEmpty)
    }

    func testBuiltinWallpaperDrawsOnlyTheCard() throws {
        let h = try makeHarness(initial: sampleState(wallpaperKind: "builtin", colors: [], selectedColor: 0, rotation: 0, showBlur: false, showColor: false, showPattern: false, showRotate: false))
        XCTAssertTrue(wallpaperRecords(h.runtime).isEmpty)
    }

    func testColorDrawerAndSwatchActions() throws {
        let h = try makeHarness(initial: sampleState())
        var ids = elementsById(h.runtime.root)
        XCTAssertNotNil(ids["dismiss"])
        XCTAssertNotNil(ids["share"])
        XCTAssertNotNil(ids["apply"])
        XCTAssertNotNil(ids["toggle-color"])
        XCTAssertNotNil(ids["toggle-pattern"])
        XCTAssertNotNil(ids["rotate-colors"])
        XCTAssertNil(ids["toggle-blur"])
        XCTAssertNil(ids["color-drawer"])

        tap(h.runtime, "toggle-color")
        XCTAssertEqual(h.runtime.value(of: "mode"), .string("color"))
        XCTAssertEqual(h.runtime.value(of: "hexText"), .string("#9CC4E4"))
        ids = elementsById(h.runtime.root)
        XCTAssertNotNil(ids["color-drawer"])
        XCTAssertNotNil(ids["color-picker"])
        XCTAssertNotNil(ids["colors.hex"])

        tapElement(h.runtime, label: "VoiceOver.Common.Color, #3e6b89")
        tapElement(h.runtime, label: "VoiceOver.Common.Add")

        if let picker = ids["color-picker"], let onChange = picker.style.onChange {
            h.runtime.perform(action: onChange, on: picker, arguments: [.string("#112233")])
            _ = h.runtime.flush()
        } else {
            XCTFail("Missing color-picker")
        }

        if let field = ids["colors.hex"], let onChange = field.style.onChange {
            h.runtime.perform(action: onChange, on: field, arguments: [.string("#aabbcc")])
            _ = h.runtime.flush()
        } else {
            XCTFail("Missing hex field")
        }
        XCTAssertEqual(h.runtime.value(of: "hexText"), .string("#AABBCC"))

        tapElement(h.runtime, label: "VoiceOver.Common.Remove")

        XCTAssertEqual(h.calls(), ["selectColor:0", "addColor", "setColor:#112233", "setColor:#AABBCC", "removeColor"])

        h.push(sampleState(colors: ["#111111", "#222222", "#333333", "#444444"], selectedColor: 2, isMultiColor: true))
        XCTAssertEqual(h.runtime.value(of: "hexText"), .string("#333333"))
        XCTAssertEqual(element(h.runtime, label: "VoiceOver.Common.Add")?.style.hidden, true)
        XCTAssertEqual(element(h.runtime, label: "VoiceOver.Common.Color, #333333")?.style.accessibilityValue, .string("VoiceOver.Common.Selected"))
        tapElement(h.runtime, label: "VoiceOver.Common.Color, #444444")
        XCTAssertEqual(h.calls().last, "selectColor:3")

        tap(h.runtime, "rotate-colors")
        XCTAssertEqual(h.runtime.value(of: "phase"), .int(-1))
        XCTAssertEqual(h.calls().last, "rotate")

        tap(h.runtime, "toggle-color")
        XCTAssertEqual(h.runtime.value(of: "mode"), .string("normal"))
        XCTAssertNil(elementsById(h.runtime.root)["color-drawer"])
    }

    func testHexFieldNormalisesAndOnlySetsFullColours() throws {
        let h = try makeHarness(initial: sampleState())
        tap(h.runtime, "toggle-color")
        guard let field = elementsById(h.runtime.root)["colors.hex"], let onChange = field.style.onChange else {
            XCTFail("Missing hex field")
            return
        }
        func type(_ text: String) {
            h.runtime.perform(action: onChange, on: field, arguments: [.string(text)])
            _ = h.runtime.flush()
        }
        type("#ab")
        XCTAssertEqual(h.runtime.value(of: "hexText"), .string("#AB"))
        type("abcdef0")
        XCTAssertEqual(h.runtime.value(of: "hexText"), .string("#ABCDEF"))
        XCTAssertEqual(h.calls(), ["setColor:#ABCDEF"])
        type("abcd")
        XCTAssertEqual(h.runtime.value(of: "hexText"), .string("#ABCD"))
        type("")
        XCTAssertEqual(h.runtime.value(of: "hexText"), .string("#"))
        XCTAssertEqual(h.calls(), ["setColor:#ABCDEF"])
        type("#1a2b3c")
        XCTAssertEqual(h.calls(), ["setColor:#ABCDEF", "setColor:#1A2B3C"])
    }

    func testPatternDrawerAndIntensity() throws {
        let h = try makeHarness(initial: sampleState(hasPattern: false))
        tap(h.runtime, "toggle-pattern")
        XCTAssertEqual(h.runtime.value(of: "mode"), .string("pattern"))
        XCTAssertEqual(h.calls(), ["openPattern"])
        XCTAssertNil(elementsById(h.runtime.root)["intensity-slider"])

        tap(h.runtime, "pattern-101")
        h.push(sampleState(wallpaperKind: "pattern", hasPattern: true, intensity: 60))
        let ids = elementsById(h.runtime.root)
        guard let slider = ids["intensity-slider"], let onChange = slider.style.onChange else {
            XCTFail("Missing intensity-slider")
            return
        }
        h.runtime.perform(action: onChange, on: slider, arguments: [.double(74.6)])
        _ = h.runtime.flush()

        tap(h.runtime, "pattern-none")
        XCTAssertEqual(h.calls(), ["openPattern", "selectPattern:101", "setIntensity:75", "selectPattern:none"])
    }

    func testPatternPanelSelectionAndLabels() throws {
        let h = try makeHarness(initial: sampleState(wallpaperKind: "pattern", hasPattern: true, intensity: 60))
        tap(h.runtime, "toggle-pattern")
        h.push(sampleState(wallpaperKind: "pattern", hasPattern: true, intensity: 60))
        let ids = elementsById(h.runtime.root)
        guard let none = ids["pattern-none"], let first = ids["pattern-101"] else {
            XCTFail("Missing pattern tiles")
            return
        }
        XCTAssertEqual(none.style.accessibilityLabel, "None")
        XCTAssertEqual(first.style.accessibilityLabel, "Pattern 1")
        func checked(_ tile: Element) -> Bool {
            var found = false
            tile.forEachDescendant { if $0.style.image == "icon.chatGroupToggleSelected" { found = true } }
            return found
        }
        XCTAssertTrue(checked(first))
        XCTAssertFalse(checked(none))
        h.push(sampleState(wallpaperKind: "color", hasPattern: false))
        let cleared = elementsById(h.runtime.root)
        XCTAssertTrue(cleared["pattern-none"].map(checked) ?? false)
        XCTAssertFalse(cleared["pattern-101"].map(checked) ?? true)
    }

    func testBlurFetchingShareDismissAndApplyFlows() throws {
        let h = try makeHarness(initial: sampleState(
            wallpaperKind: "photo",
            colors: [],
            showBlur: true,
            showColor: false,
            showPattern: false,
            showRotate: false,
            canShare: false,
            closeAllOnApply: false,
            fetching: true,
            fetchProgress: 0.4
        ))
        let ids = elementsById(h.runtime.root)
        XCTAssertNotNil(ids["toggle-blur"])
        XCTAssertNotNil(ids["fetching-progress"])
        XCTAssertNil(ids["share"])
        XCTAssertNil(ids["toggle-color"])

        tap(h.runtime, "toggle-blur")
        tap(h.runtime, "apply")
        tap(h.runtime, "dismiss")
        XCTAssertEqual(h.calls(), ["toggleBlur", "apply", "ui.done", "ui.done"])
    }

    func testChatForBothPremiumGateAndCleanup() throws {
        var h: (runtime: LoomRuntime, push: (Value) -> Void, calls: () -> [String], disposed: () -> Bool)? = try makeHarness(initial: sampleState(
            forBothPeerName: "Alice",
            forBoth: false,
            requiresPremiumForBoth: true,
            closeAllOnApply: true
        ))
        let getDisposed = h!.disposed
        tap(h!.runtime, "toggle-for-both")
        h!.push(sampleState(forBothPeerName: "Alice", forBoth: true, requiresPremiumForBoth: true, closeAllOnApply: true))
        tap(h!.runtime, "apply")
        XCTAssertEqual(h!.calls(), ["toggleForBoth", "openPremium"])

        h!.push(sampleState(forBothPeerName: "Alice", forBoth: true, requiresPremiumForBoth: false, closeAllOnApply: true))
        tap(h!.runtime, "share")
        tap(h!.runtime, "apply")
        XCTAssertEqual(h!.calls(), ["toggleForBoth", "openPremium", "share", "apply", "ui.closeModals"])

        h = nil
        XCTAssertTrue(getDisposed())
    }

    func testExistingPatternIsNotReplacedWhenOpeningTheDrawer() throws {
        let h = try makeHarness(initial: sampleState(wallpaperKind: "pattern", hasPattern: true, intensity: 60))
        tap(h.runtime, "toggle-pattern")
        XCTAssertEqual(h.runtime.value(of: "mode"), .string("pattern"))
        XCTAssertNotNil(elementsById(h.runtime.root)["intensity-slider"])
        tap(h.runtime, "toggle-pattern")
        XCTAssertEqual(h.runtime.value(of: "mode"), .string("normal"))
        XCTAssertNil(elementsById(h.runtime.root)["pattern-drawer"])
        XCTAssertEqual(h.calls(), [])
    }

    func testColourAndPatternDrawersAreExclusive() throws {
        let h = try makeHarness(initial: sampleState(wallpaperKind: "pattern", hasPattern: true))
        tap(h.runtime, "toggle-color")
        XCTAssertNotNil(elementsById(h.runtime.root)["color-drawer"])
        tap(h.runtime, "toggle-pattern")
        let ids = elementsById(h.runtime.root)
        XCTAssertEqual(h.runtime.value(of: "mode"), .string("pattern"))
        XCTAssertNil(ids["color-drawer"])
        XCTAssertNotNil(ids["pattern-drawer"])
        tap(h.runtime, "toggle-color")
        XCTAssertEqual(h.runtime.value(of: "mode"), .string("color"))
        XCTAssertNil(elementsById(h.runtime.root)["pattern-drawer"])
    }

    func testTwoColourRotateDoesNotAnimatePhase() throws {
        let h = try makeHarness(initial: sampleState(isMultiColor: false))
        tap(h.runtime, "rotate-colors")
        XCTAssertEqual(h.runtime.value(of: "phase"), .int(0))
        XCTAssertEqual(h.calls(), ["rotate"])
    }

    func testColourGuardsIgnoreEmptyValuesAndFullPalette() throws {
        let h = try makeHarness(initial: sampleState(colors: ["#111111", "#222222", "#333333", "#444444"], isMultiColor: true))
        XCTAssertTrue(h.runtime.handle("pickColor", [.string("")]))
        XCTAssertTrue(h.runtime.handle("pickColor", [.null]))
        tap(h.runtime, "toggle-color")
        tapElement(h.runtime, label: "VoiceOver.Common.Add")
        XCTAssertEqual(element(h.runtime, label: "VoiceOver.Common.Add")?.style.hidden, true)
        XCTAssertEqual(h.calls(), [])
    }

    func testForBothHiddenOutsideUserChatsAndPremiumOnlyGatesForBoth() throws {
        let plain = try makeHarness(initial: sampleState())
        let ids = elementsById(plain.runtime.root)
        XCTAssertNil(ids["toggle-for-both"])
        XCTAssertNil(ids["fetching-progress"])

        let h = try makeHarness(initial: sampleState(forBothPeerName: "Alice", forBoth: false, requiresPremiumForBoth: true))
        XCTAssertEqual(elementsById(h.runtime.root)["toggle-for-both"]?.style.accessibilityLabel, "Apply for Me and Alice")
        tap(h.runtime, "apply")
        XCTAssertEqual(h.calls(), ["apply", "ui.closeModals"])
    }
}
