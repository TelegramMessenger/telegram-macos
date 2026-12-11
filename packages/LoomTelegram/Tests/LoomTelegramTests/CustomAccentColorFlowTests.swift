import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class CustomAccentColorFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "a 350x380 header-less content area with a 50 pt footer and the Modal.Set button, analytics settings.appearance.accent_color",
        "a 50 pt band with the Apply Color To segment: Accent always, Messages only in bubbles mode with transparent font drawing",
        "picking a segment switches the colour picker to the accent (one colour) or the outgoing bubble colours: customAccentColor.select(index)",
        "every picker change re-tints the preview theme: a ColorPicker change is customAccentColor.pick(hex), a swatch tap customAccentColor.swatch(index), add and remove customAccentColor.add() and remove(), a full #RRGGBB typed in the hex field customAccentColor.pick(hex) after the document upper-cases it and adds the leading #",
        "the 170 pt preview shows three sample messages over the 220 pt chat wallpaper or background, rebuilt with every re-tint (appearance.preview:<revision>)",
        "the picker is a 160 pt drawn block at the bottom: a 38 pt ColorStrip (swatches, hex field, add, remove) over a 122 pt ColorPicker, with the add button only on the Messages segment",
        "Set sends the accent and outgoing bubble colours to the appearance screen immediately and starts closing 100 ms later",
    ]

    private final class Calls {
        var push: ((Value) -> Void)?
        var selected: [Int] = []
        var picked: [Value] = []
        var swatches: [Int] = []
        var added = 0
        var removed = 0
        var saved = 0
        var dismissalDelay: LoomCall?
        var onDismiss: (() -> Void)?
        var log: [String] = []
    }

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.accent_color.loom"), encoding: .utf8)
    }

    private func state(bubbled: Bool, transparent: Bool, selected: Int = 0, revision: Int = 1, colors: [String] = ["#2481cc"], index: Int = 0) -> Value {
        let components: [Value] = colors.map { hex in
            let rgb = Int(hex.dropFirst(), radix: 16)!
            return .list([16, 8, 0].map { .double(Double((rgb >> $0) & 255) / 255) })
        }
        return .record(["ready": .bool(true), "bubbled": .bool(bubbled), "supportsTransparentFontDrawing": .bool(transparent),
                        "selected": .int(selected), "revision": .int(revision), "backdrop": .int(0xffffffff),
                        "colors": .list(components), "index": .int(index)])
    }

    private func make(_ calls: Calls) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("customAccentColor.state") { _, _, update in
            calls.push = update
            return {}
        }
        libraries.implementAction("customAccentColor.select") { args, _ in calls.selected.append(args[0].asInt ?? -1) }
        libraries.implementAction("customAccentColor.pick") { args, _ in calls.picked.append(args[0]) }
        libraries.implementAction("customAccentColor.swatch") { args, _ in calls.swatches.append(args[0].asInt ?? -1) }
        libraries.implementAction("customAccentColor.add") { _, _ in calls.added += 1 }
        libraries.implementAction("customAccentColor.remove") { _, _ in calls.removed += 1 }
        libraries.implementAction("customAccentColor.save") { _, _ in
            calls.saved += 1
            calls.log.append("save")
        }
        libraries.implementAsync("time.sleep") { args, call in
            XCTAssertEqual(args.first?.asInt, 100)
            calls.log.append("delay")
            calls.dismissalDelay = call
        }
        libraries.implementAction("ui.done") { _, _ in
            calls.log.append("done")
            calls.onDismiss?()
        }

        let src = try source()
        XCTAssertThrowsError(try LoomCompiler.compile(src, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
        let doc = try Document(data: LoomCompiler.compile(src, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["size"], .string("fixed"))
        XCTAssertEqual(doc.meta["width"]?.asInt, 350)
        XCTAssertEqual(doc.meta["height"]?.asInt, 380)
        XCTAssertEqual(doc.meta["button"], .string("Modal.Set"))
        XCTAssertEqual(doc.meta["buttonHeight"]?.asInt, 50)
        XCTAssertEqual(doc.meta["analytics"], .string("settings.appearance.accent_color"))
        let runtime = LoomRuntime(document: doc, environment: DefaultEnvironment(strings: [:]), initialState: [:], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        runtime.handle("appear")
        _ = runtime.flush()
        return runtime
    }

    private func push(_ calls: Calls, _ runtime: LoomRuntime, _ value: Value) throws {
        try XCTUnwrap(calls.push)(value)
        _ = runtime.flush()
    }

    private func element(_ runtime: LoomRuntime, id: String) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return found
    }

    private func media(_ runtime: LoomRuntime) -> [String] {
        var keys: [String] = []
        runtime.root.forEachDescendant { if $0.style.image.hasPrefix("appearance.preview:") { keys.append($0.style.image) } }
        return keys
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        var out: [String] = []
        func visit(_ e: Element) { if !e.style.text.isEmpty { out.append(e.style.text) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    func testSegmentsFollowBubblesMode() throws {
        let calls = Calls()
        let runtime = try make(calls)
        try push(calls, runtime, state(bubbled: false, transparent: false))
        XCTAssertTrue(texts(runtime).contains("Appearance.Theme.Accent"))
        XCTAssertFalse(texts(runtime).contains("Appearance.Theme.Accent.Messages"))

        try push(calls, runtime, state(bubbled: true, transparent: true))
        XCTAssertTrue(texts(runtime).contains("Appearance.Theme.Accent.Messages"))

        XCTAssertTrue(runtime.handle("select", [.string("mode"), .int(1)]))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("select", [.string("mode"), .int(0)]))
        _ = runtime.flush()
        XCTAssertEqual(calls.selected, [1, 0])
    }

    func testPreviewFollowsTheRevisionAndThePickerIsDrawn() throws {
        let calls = Calls()
        let runtime = try make(calls)
        func background(in preview: Element) -> Element? {
            var result: Element?
            preview.forEachDescendant { if $0.kind == .rect { result = $0 } }
            return result
        }

        try push(calls, runtime, state(bubbled: false, transparent: false, revision: 3))
        XCTAssertEqual(media(runtime), ["appearance.preview:3"])
        let preview = try XCTUnwrap(element(runtime, id: "preview"))
        XCTAssertEqual(preview.style.height, 170)
        XCTAssertEqual(preview.children.first { $0.kind == .media }?.style.height, 170)
        XCTAssertEqual(background(in: preview)?.style.height, 220)
        XCTAssertEqual(element(runtime, id: "picker")?.style.height, 160)
        XCTAssertNotNil(element(runtime, id: "colors.hex"))
        XCTAssertEqual(element(runtime, id: "colorPicker")?.style.height, 122)
        XCTAssertEqual(element(runtime, id: "colorPicker")?.kind, .colorPicker)
        let segment = try XCTUnwrap(element(runtime, id: "segment"))
        XCTAssertEqual(segment.style.height, 50)
        XCTAssertTrue(segment.style.aboveNatives)
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 350, height: 380))
        XCTAssertEqual(segment.frame.minY, 0)
        XCTAssertEqual(preview.frame.minY, 50)
        XCTAssertEqual(element(runtime, id: "picker")?.frame.minY, 220)
        XCTAssertEqual(runtime.document.meta["modalBackground"], .string("accentModalBackground"))
        XCTAssertEqual(runtime.document.meta["background"], .string("accentModalBackground"))

        try push(calls, runtime, state(bubbled: true, transparent: true, revision: 4))
        XCTAssertEqual(media(runtime), ["appearance.preview:4"])
        let bubblePreview = try XCTUnwrap(element(runtime, id: "preview"))
        let wallpaper = try XCTUnwrap(background(in: bubblePreview))
        XCTAssertEqual(wallpaper.style.height, 220)
        XCTAssertNotEqual(wallpaper.style.gradient, .null)
    }

    func testAddButtonFollowsTheSegmentAndTheColourCount() throws {
        let calls = Calls()
        let runtime = try make(calls)
        func addHidden() throws -> Bool {
            var found: Element?
            runtime.root.forEachDescendant { if $0.style.accessibilityLabel == "VoiceOver.Common.Add" { found = $0 } }
            return try XCTUnwrap(found).style.hidden
        }
        try push(calls, runtime, state(bubbled: true, transparent: true, selected: 0, colors: ["#2481cc"]))
        XCTAssertTrue(try addHidden())
        try push(calls, runtime, state(bubbled: true, transparent: true, selected: 1, colors: ["#ff0000", "#00ff00"], index: 1))
        XCTAssertFalse(try addHidden())
        try push(calls, runtime, state(bubbled: true, transparent: true, selected: 1, colors: ["#ff0000", "#00ff00", "#0000ff", "#ffff00"], index: 3))
        XCTAssertTrue(try addHidden())
    }

    func testPickerFollowsTheSelectedColour() throws {
        let calls = Calls()
        let runtime = try make(calls)
        try push(calls, runtime, state(bubbled: true, transparent: true, selected: 1, colors: ["#ff0000", "#00ff00"], index: 1))
        let picker = try XCTUnwrap(element(runtime, id: "colorPicker"))
        XCTAssertEqual(picker.style.markers.asString, "#00FF00")
        XCTAssertEqual(runtime.value(of: "hexText"), .string("#00FF00"))
        try push(calls, runtime, state(bubbled: true, transparent: true, selected: 1, revision: 2, colors: ["#ff0000", "#00ff00"], index: 0))
        XCTAssertEqual(try XCTUnwrap(element(runtime, id: "colorPicker")).style.markers.asString, "#FF0000")
        XCTAssertEqual(runtime.value(of: "hexText"), .string("#FF0000"))
    }

    func testSelectingTheSameSwatchRestoresTheFullHex() throws {
        let calls = Calls()
        let runtime = try make(calls)
        try push(calls, runtime, state(bubbled: true, transparent: true, selected: 1, revision: 1, colors: ["#ff0000", "#00ff00"], index: 1))
        XCTAssertEqual(runtime.value(of: "hexText"), .string("#00FF00"))
        runtime.set("hexText", .string("#24"))
        XCTAssertTrue(runtime.handle("hex", [.string("colors"), .string("#24")]))
        XCTAssertTrue(runtime.handle("select", [.string("colors"), .int(1)]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "hexText"), .string("#24"))
        try push(calls, runtime, state(bubbled: true, transparent: true, selected: 1, revision: 2, colors: ["#ff0000", "#00ff00"], index: 1))
        XCTAssertEqual(runtime.value(of: "hexText"), .string("#00FF00"))
    }

    func testPickerChangesReachTheLibrary() throws {
        let calls = Calls()
        let runtime = try make(calls)
        try push(calls, runtime, state(bubbled: true, transparent: true, selected: 1, colors: ["#ff0000", "#00ff00"], index: 1))
        let picker = try XCTUnwrap(element(runtime, id: "colorPicker"))
        runtime.perform(action: try XCTUnwrap(picker.style.onChange), on: picker, arguments: [.string("#0000ff")])
        _ = runtime.flush()
        XCTAssertEqual(calls.picked, [.string("#0000ff")])
        XCTAssertEqual(runtime.value(of: "hexText"), .string("#00FF00"))

        XCTAssertTrue(runtime.handle("select", [.string("colors"), .int(0)]))
        XCTAssertTrue(runtime.handle("add", [.string("colors")]))
        XCTAssertTrue(runtime.handle("remove", [.string("colors")]))
        XCTAssertTrue(runtime.handle("hex", [.string("colors"), .string("12ab")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "hexText"), .string("#12AB"))
        XCTAssertEqual(calls.picked, [.string("#0000ff")])
        XCTAssertTrue(runtime.handle("hex", [.string("colors"), .string("12abef")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "hexText"), .string("#12ABEF"))
        XCTAssertEqual(calls.swatches, [0])
        XCTAssertEqual(calls.selected, [])
        XCTAssertEqual(calls.added, 1)
        XCTAssertEqual(calls.removed, 1)
        XCTAssertEqual(calls.picked, [.string("#0000ff"), .string("#12ABEF")])
    }

    func testSetSavesImmediatelyAndWaitsBeforeClosing() throws {
        let calls = Calls()
        let runtime = try make(calls)
        try push(calls, runtime, state(bubbled: false, transparent: false))
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls.log, ["save", "delay"])
        XCTAssertEqual(calls.saved, 1)

        let dismissed = expectation(description: "Set closes the modal after the delay")
        calls.onDismiss = { dismissed.fulfill() }
        try XCTUnwrap(calls.dismissalDelay).reply(.bool(true))
        wait(for: [dismissed], timeout: 1)
        XCTAssertEqual(calls.log, ["save", "delay", "done"])
    }

    func testClosingWhileWaitingCancelsTheDelayedDismissal() throws {
        let calls = Calls()
        let runtime = try make(calls)
        try push(calls, runtime, state(bubbled: false, transparent: false))
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        let delay = try XCTUnwrap(calls.dismissalDelay)

        XCTAssertTrue(runtime.handle("willDisappear"))
        XCTAssertTrue(delay.isCancelled)
        delay.reply(.bool(true))
        XCTAssertEqual(runtime.pendingAwaitCount, 0)
        XCTAssertEqual(calls.log, ["save", "delay"])
    }
}
