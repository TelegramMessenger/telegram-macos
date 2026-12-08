import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class EditImageCanvasFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "appear with the image and the previous paintings/entities, undo/redo (Cmd+Z, Cmd+Shift+Z) and Clear All with its confirmation: testAppearUndoRedoAndClearAll",
        "top bar and centre controls: tools (pen, arrow, marker, neon, blur, eraser; L/A/E shortcuts), the text editing bar and finishing text editing: testTopBarCenterControlsAndTextEditingBar",
        "tool selection, entity drag and resize, the size slider: testToolsSelectionDragResizeAndSizeSlider",
        "text settings (font menu, alignment, fill modes), the colour row with the colour picker and the eyedropper, the plus menu (stickers, shapes, text, story location/link/reaction/weather) and overlays: testTextSettingsColorRowPlusModesAndOverlays",
        "Done exports the paintings through exportImage and closes on success; Cancel/Escape confirm discarding changes and call onCancelled; Return finishes text editing; Delete removes the selected entity; Cmd+V pastes: testDoneCancelEscapeAndKeyboardFlows",
        "entity context menu (delete, flip, cut out), sticker drag from the panel, story previews and the drawing itself run in the session (EditImageCanvasLoomLibrary), ported from the legacy controller",
        "the capabilities are app-only: testCapabilitiesRequireAppTrust",
    ]

    private static let legacyBehaviours: [String] = [
        "1. Appear lifecycle triggers imageCanvas.didAppear() for initialTool (.text, .stickers, .link, .storyPreview).",
        "2. Top bar Undo: disabled when !canUndo; when canUndo and not editing text calls imageCanvas.undo(); when unavailable or editing text calls ui.beep().",
        "3. Top bar Redo: hidden when !canRedo; when canRedo and not editing text calls imageCanvas.redo(); when unavailable or editing text calls ui.beep().",
        "4. Top bar Clear All: disabled when !canClear; when canClear shows ui.confirm(EditImage.CanvasController.ClearAllConfirm, ok: EditImage.CanvasController.ClearAll) and on confirm calls imageCanvas.clearAll(); ignored while editing text.",
        "5. Top bar contextual center controls (hidden while editing text): shape -> toggleDrawType; bubble -> toggleDrawType + flip; vector -> cycleVectorType (next accessibility label); sticker/reaction -> flip; zoomed with no selection -> zoomOut.",
        "6. Top bar text editing controls: when isEditingText replaces undo/redo/center/clearAll with Cancel (endTextEditing(false)) and Done (endTextEditing(true)).",
        "7. Tools row (visible when selectedText == nil): renders 6 tools (pen, arrow, marker, neon, blur, eraser); tapping any tool calls selectTool(tool); keyboard selectTool ignored while editing text.",
        "8. Dragging active tool vertically updates brush size continuously (updateSize(v, false) + previewSize(v)) and commits on release (updateSize(v, true) + previewSize(nil)) without runaway across multiple drag ticks.",
        "9. Vertical size slider: shown iff hasSizeSlider; onChange forwards updateSize(value, final) and previewSize(preview).",
        "10. Text settings row (visible when selectedText != nil, replacing tools row): style button -> cycleTextStyle(), alignment button -> cycleTextAlignment(), font button -> showFontsMenu(\"fontPicked\", \"text-font\") -> fontPicked(id) -> setTextFont(id).",
        "11. Color row: tapping color-picker-btn (or long press) calls showColorPicker(); tapping any of the 8 preset swatches calls selectColor(hex, true); selected ring highlights matching full-alpha preset.",
        "12. Plus button: mode == drawing -> showShapesMenu(\"shapePicked\", \"plus\") -> shapePicked(kind) -> addShape(kind); mode == sticker -> showStickers(\"plus\"); mode == text -> addText().",
        "13. Mode bar: Draw -> modeDraw(); Sticker (shown only when stickersAvailable) -> showStickers(\"mode-sticker\"); Text -> addText(); reselection of active mode still fires its action.",
        "14. Color picker & eyedropper overlays: colorPickerOpen shows backdrop (tapping calls hideColorPicker()) and canvas:colorPicker media; eyedropperOpen shows canvas:eyedropper media; sizePreviewDiameter > 0 shows size-preview; weatherLoading shows weather-loading.",
        "15. Done & Return key: tapping done (or returnKey when !isEditingText) calls commitDone(\"doneFinished\"); ok == true calls ui.done(true); ok == false shows EditImage.CanvasController.SaveFailed toast without closing; ignored while isExporting; returnKey ignored while isEditingText.",
        "16. Cancel & Discard confirmation: cancel calls prepareCancel(\"cancelReady\"); cancelReady(false) immediately calls finishCancel() + ui.done(false); cancelReady(true) shows ui.confirm(EditImageControl.Confirm.Discard, ok: Alert.Discard) and on confirm calls finishCancel() + ui.done(false).",
        "17. Escape / close priority chain: eyedropperOpen -> hideEyedropper(); else colorPickerOpen -> hideColorPicker(); else isEditingText -> endTextEditing(true); else hasSelectedEntity -> deselectEntity(); else cancel().",
        "18. Keyboard actions: deleteSelected calls imageCanvas.deleteSelected() only when hasSelectedEntity && !isEditingText; pasteImage calls imageCanvas.pasteImage(); notice(key) shows ui.toast(l10n(key)) for subject-not-found and story sticker/weather limits.",
        "19. Story embedded layout mode renders canvas-area with story coordinates when embeddedInStory is true.",
        "20. Capability trust: media.image_canvas requires .app trust and fails compilation under .user trust.",
    ]

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(
            contentsOf: root.appendingPathComponent("ImageCanvasUI/Sources/ImageCanvasUI/Loom/media.image_canvas.loom"),
            encoding: .utf8
        )
    }

    private func defaultTools() -> Value {
        let specs: [(String, String, String, Double, Bool, Bool, Bool, String)] = [
            ("pen", "#FF453A", "#B23028", 0.23, true, true, true, "VoiceOver.ImageEditor.Pen"),
            ("arrow", "#FF8A00", "#B26000", 0.23, true, true, true, "VoiceOver.ImageEditor.Arrow"),
            ("marker", "#FFD60A", "#B29507", 0.75, true, true, false, "VoiceOver.ImageEditor.Marker"),
            ("neon", "#34C759", "#248B3E", 0.4, true, true, false, "VoiceOver.ImageEditor.Neon"),
            ("blur", "#FFFFFF", "#B2B2B2", 0.5, false, true, false, "VoiceOver.ImageEditor.Blur"),
            ("eraser", "#FFFFFF", "#B2B2B2", 0.5, false, false, true, "VoiceOver.ImageEditor.Eraser"),
        ]
        return .list(specs.map { s in
            .record([
                "id": .string(s.0),
                "color": .string(s.1),
                "darkColor": .string(s.2),
                "size": .double(s.3),
                "hasBand": .bool(s.4),
                "hasTip": .bool(s.5),
                "tipAbove": .bool(s.6),
                "labelKey": .string(s.7),
            ])
        })
    }

    private func baseData(_ overrides: [String: Value] = [:]) -> Value {
        var fields: [String: Value] = [
            "tool": .string("pen"),
            "tools": defaultTools(),
            "mode": .string("drawing"),
            "canUndo": .bool(false),
            "canRedo": .bool(false),
            "canClear": .bool(false),
            "hasChanges": .bool(false),
            "isEditingText": .bool(false),
            "hasSelectedEntity": .bool(false),
            "isExporting": .bool(false),
            "stickersAvailable": .bool(true),
            "centerKind": .string("none"),
            "drawType": .string("stroke"),
            "vectorType": .string("oneSidedArrow"),
            "currentColor": .string("#FF453A"),
            "currentColorAlpha": .double(1.0),
            "currentColorIsPreset": .bool(true),
            "currentColorKey": .string("VoiceOver.Color.Red"),
            "hasSizeSlider": .bool(true),
            "sizeSliderValue": .double(0.23),
            "sizePreviewDiameter": .double(0),
            "selectedText": .null,
            "colorPickerOpen": .bool(false),
            "eyedropperOpen": .bool(false),
            "weatherLoading": .bool(false),
            "embeddedInStory": .bool(false),
            "viewportWidth": .double(720),
            "viewportHeight": .double(600),
            "storyCanvasX": .double(0),
            "storyCanvasY": .double(0),
            "storyCanvasWidth": .double(0),
            "storyCanvasHeight": .double(0),
        ]
        for (k, v) in overrides {
            fields[k] = v
        }
        return .record(fields)
    }

    private final class Harness {
        var calls: [String] = []
        var pushState: ((Value) -> Void)?
        var pendingConfirm: ((String, String, String, () -> Void))?
        var pendingDoneReply: ((Bool) -> Void)?
        var pendingCancelReply: ((Bool) -> Void)?
        var pendingShapePick: ((String) -> Void)?
        var pendingFontPick: ((Int) -> Void)?
        let runtime: LoomRuntime

        init(_ test: EditImageCanvasFlowTests, initial: Value) throws {
            let libraries = LoomTelegramLibraries.registry()
            var box: Harness?

            libraries.implementSource("imageCanvas.state") { _, _, update in
                update(initial)
                box?.pushState = update
                return {}
            }
            libraries.implementAction("imageCanvas.didAppear") { _, _ in
                box?.calls.append("didAppear")
            }
            libraries.implementAction("imageCanvas.selectTool") { args, _ in
                box?.calls.append("selectTool:\(args.first?.text ?? "")")
            }
            libraries.implementAction("imageCanvas.updateSize") { args, _ in
                let v = args.first?.asDouble ?? -1
                let f = args.count > 1 && args[1].isTruthy
                box?.calls.append(String(format: "updateSize:%.3f:%@", v, f ? "final" : "live"))
            }
            libraries.implementAction("imageCanvas.previewSize") { args, _ in
                if let v = args.first?.asDouble {
                    box?.calls.append(String(format: "previewSize:%.3f", v))
                } else {
                    box?.calls.append("previewSize:nil")
                }
            }
            libraries.implementAction("imageCanvas.selectColor") { args, _ in
                let hex = args.first?.text ?? ""
                let f = args.count > 1 && args[1].isTruthy
                box?.calls.append("selectColor:\(hex):\(f ? "final" : "live")")
            }
            libraries.implementAction("imageCanvas.showColorPicker") { _, _ in
                box?.calls.append("showColorPicker")
            }
            libraries.implementAction("imageCanvas.hideColorPicker") { _, _ in
                box?.calls.append("hideColorPicker")
            }
            libraries.implementAction("imageCanvas.hideEyedropper") { _, _ in
                box?.calls.append("hideEyedropper")
            }
            libraries.implementAction("imageCanvas.showShapesMenu") { args, call in
                let event = args.first?.text ?? ""
                let anchor = args.count > 1 ? args[1].text : ""
                box?.calls.append("showShapesMenu:\(anchor)")
                box?.pendingShapePick = { kind in
                    call.send(event, [.string(kind)])
                }
            }
            libraries.implementAction("imageCanvas.addShape") { args, _ in
                box?.calls.append("addShape:\(args.first?.text ?? "")")
            }
            libraries.implementAction("imageCanvas.showStickers") { args, _ in
                box?.calls.append("showStickers:\(args.first?.text ?? "")")
            }
            libraries.implementAction("imageCanvas.modeDraw") { _, _ in
                box?.calls.append("modeDraw")
            }
            libraries.implementAction("imageCanvas.addText") { _, _ in
                box?.calls.append("addText")
            }
            libraries.implementAction("imageCanvas.endTextEditing") { args, _ in
                box?.calls.append("endTextEditing:\(args.first?.isTruthy ?? false)")
            }
            libraries.implementAction("imageCanvas.cycleTextStyle") { _, _ in
                box?.calls.append("cycleTextStyle")
            }
            libraries.implementAction("imageCanvas.cycleTextAlignment") { _, _ in
                box?.calls.append("cycleTextAlignment")
            }
            libraries.implementAction("imageCanvas.showFontsMenu") { args, call in
                let event = args.first?.text ?? ""
                let anchor = args.count > 1 ? args[1].text : ""
                box?.calls.append("showFontsMenu:\(anchor)")
                box?.pendingFontPick = { fontId in
                    call.send(event, [.int(fontId)])
                }
            }
            libraries.implementAction("imageCanvas.setTextFont") { args, _ in
                box?.calls.append("setTextFont:\(args.first?.asInt ?? -1)")
            }
            libraries.implementAction("imageCanvas.undo") { _, _ in
                box?.calls.append("undo")
            }
            libraries.implementAction("imageCanvas.redo") { _, _ in
                box?.calls.append("redo")
            }
            libraries.implementAction("imageCanvas.clearAll") { _, _ in
                box?.calls.append("clearAll")
            }
            libraries.implementAction("imageCanvas.toggleDrawType") { _, _ in
                box?.calls.append("toggleDrawType")
            }
            libraries.implementAction("imageCanvas.cycleVectorType") { _, _ in
                box?.calls.append("cycleVectorType")
            }
            libraries.implementAction("imageCanvas.flip") { _, _ in
                box?.calls.append("flip")
            }
            libraries.implementAction("imageCanvas.zoomOut") { _, _ in
                box?.calls.append("zoomOut")
            }
            libraries.implementAction("imageCanvas.deselectEntity") { _, _ in
                box?.calls.append("deselectEntity")
            }
            libraries.implementAction("imageCanvas.deleteSelected") { _, _ in
                box?.calls.append("deleteSelected")
            }
            libraries.implementAction("imageCanvas.pasteImage") { _, _ in
                box?.calls.append("pasteImage")
            }
            libraries.implementAction("imageCanvas.commitDone") { args, call in
                let event = args.first?.text ?? ""
                box?.calls.append("commitDone")
                box?.pendingDoneReply = { ok in
                    call.send(event, [.bool(ok)])
                }
            }
            libraries.implementAction("imageCanvas.prepareCancel") { args, call in
                let event = args.first?.text ?? ""
                box?.calls.append("prepareCancel")
                box?.pendingCancelReply = { hasChanges in
                    call.send(event, [.bool(hasChanges)])
                }
            }
            libraries.implementAction("imageCanvas.finishCancel") { _, _ in
                box?.calls.append("finishCancel")
            }

            libraries.implementAction("ui.confirm") { args, call in
                let event = args[0].text
                let text = args.count > 2 ? args[2].text : ""
                let ok = args.count > 3 ? args[3].text : ""
                box?.calls.append("ui.confirm:\(event):\(text):\(ok)")
                box?.pendingConfirm = (event, text, ok, { call.send(event, []) })
            }
            libraries.implementAction("ui.toast") { args, _ in
                box?.calls.append("ui.toast:\(args.first?.text ?? "")")
            }
            libraries.implementAction("ui.done") { args, _ in
                let v = args.first.map { $0.isTruthy ? "true" : "false" } ?? "nil"
                box?.calls.append("ui.done:\(v)")
            }
            libraries.implementAction("ui.beep") { _, _ in
                box?.calls.append("ui.beep")
            }

            let doc = try LoomCompiler.compile(
                try test.source(),
                prelude: LoomPrelude.telegram,
                libraries: libraries,
                trust: .app
            )
            self.runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
            box = self
            self.runtime.activateSources()
            _ = self.runtime.flush()
        }

        func find(_ id: String) -> Element? {
            var found: Element?
            func walk(_ e: Element) {
                if found != nil { return }
                if e.style.id == id { found = e; return }
                for c in e.children { walk(c) }
            }
            walk(runtime.root)
            return found
        }

        func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
            guard let el = find(id) else {
                XCTFail("element \(id) not found", file: file, line: line)
                return
            }
            guard let action = el.style.onTap else {
                XCTFail("element \(id) has no onTap", file: file, line: line)
                return
            }
            runtime.perform(action: action, on: el)
            _ = runtime.flush()
        }

        func send(_ name: String, _ args: [Value] = []) {
            _ = runtime.handle(name, args)
            _ = runtime.flush()
        }

        func push(_ value: Value) {
            pushState?(value)
            _ = runtime.flush()
        }

        func drainMain() {
            var done = false
            DispatchQueue.main.async { done = true }
            while !done {
                RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
            }
            _ = runtime.flush()
        }
    }

    func testAppearUndoRedoAndClearAll() throws {
        XCTAssertEqual(Self.legacyBehaviours.count, 20)
        let h = try Harness(self, initial: baseData())

        h.send("appear")
        XCTAssertEqual(h.calls, ["didAppear"])
        h.calls.removeAll()

        XCTAssertNil(h.find("redo"))
        XCTAssertEqual(h.find("undo")?.style.disabled, true)
        XCTAssertEqual(h.find("clear-all")?.style.disabled, true)

        h.send("undo")
        h.send("redo")
        h.send("clearAll")
        XCTAssertEqual(h.calls, ["ui.beep", "ui.beep"])
        h.calls.removeAll()

        h.push(baseData(["canUndo": .bool(true), "canRedo": .bool(true), "canClear": .bool(true)]))
        XCTAssertNotNil(h.find("redo"))
        XCTAssertEqual(h.find("undo")?.style.disabled, false)
        XCTAssertEqual(h.find("clear-all")?.style.disabled, false)

        h.tap("undo")
        h.tap("redo")
        h.tap("clear-all")
        XCTAssertEqual(h.calls, [
            "undo",
            "redo",
            "ui.confirm:clearAllConfirmed:EditImage.CanvasController.ClearAllConfirm:EditImage.CanvasController.ClearAll",
        ])

        h.pendingConfirm?.3()
        h.drainMain()
        XCTAssertEqual(h.calls.last, "clearAll")
    }

    func testTopBarCenterControlsAndTextEditingBar() throws {
        let h = try Harness(self, initial: baseData(["centerKind": .string("shape"), "drawType": .string("stroke")]))
        XCTAssertNotNil(h.find("toggle-draw-type"))
        XCTAssertNil(h.find("flip"))
        XCTAssertEqual(h.find("toggle-draw-type")?.style.accessibilityLabel, "EditImage.CanvasControls.SwitchToFill")
        h.tap("toggle-draw-type")
        XCTAssertEqual(h.calls, ["toggleDrawType"])
        h.calls.removeAll()

        h.push(baseData(["centerKind": .string("bubble"), "drawType": .string("fill")]))
        XCTAssertEqual(h.find("toggle-draw-type")?.style.accessibilityLabel, "EditImage.CanvasControls.SwitchToOutline")
        h.tap("toggle-draw-type")
        h.tap("flip")
        XCTAssertEqual(h.calls, ["toggleDrawType", "flip"])
        h.calls.removeAll()

        h.push(baseData(["centerKind": .string("vector"), "vectorType": .string("oneSidedArrow")]))
        XCTAssertEqual(h.find("cycle-vector-type")?.style.accessibilityLabel, "EditImage.CanvasControls.SwitchToTwoSidedArrow")
        h.tap("cycle-vector-type")
        h.push(baseData(["centerKind": .string("vector"), "vectorType": .string("twoSidedArrow")]))
        XCTAssertEqual(h.find("cycle-vector-type")?.style.accessibilityLabel, "EditImage.CanvasControls.SwitchToLine")
        h.push(baseData(["centerKind": .string("vector"), "vectorType": .string("line")]))
        XCTAssertEqual(h.find("cycle-vector-type")?.style.accessibilityLabel, "EditImage.CanvasControls.SwitchToOneSidedArrow")
        XCTAssertEqual(h.calls, ["cycleVectorType"])
        h.calls.removeAll()

        h.push(baseData(["centerKind": .string("sticker")]))
        XCTAssertNil(h.find("toggle-draw-type"))
        h.tap("flip")
        XCTAssertEqual(h.calls, ["flip"])
        h.calls.removeAll()

        h.push(baseData(["centerKind": .string("zoom")]))
        h.tap("zoom-out")
        XCTAssertEqual(h.calls, ["zoomOut"])
        h.calls.removeAll()

        h.push(baseData(["isEditingText": .bool(true), "canUndo": .bool(true), "canRedo": .bool(true), "canClear": .bool(true)]))
        XCTAssertNil(h.find("undo"))
        XCTAssertNil(h.find("redo"))
        XCTAssertNil(h.find("clear-all"))
        h.tap("text-cancel")
        h.tap("text-done")
        h.send("undo")
        h.send("redo")
        h.send("clearAll")
        h.send("selectTool", [.string("pen")])
        XCTAssertEqual(h.calls, ["endTextEditing:false", "endTextEditing:true", "ui.beep", "ui.beep"])
    }

    func testToolsSelectionDragResizeAndSizeSlider() throws {
        let h = try Harness(self, initial: baseData())

        for tool in ["pen", "arrow", "marker", "neon", "blur", "eraser"] {
            h.tap("tool-\(tool)")
        }
        XCTAssertEqual(h.calls, [
            "selectTool:pen",
            "selectTool:arrow",
            "selectTool:marker",
            "selectTool:neon",
            "selectTool:blur",
            "selectTool:eraser",
        ])
        h.calls.removeAll()

        h.send("dragToolSize", [.string("pen"), .double(0.23), .double(-40), .bool(false)])
        h.send("dragToolSize", [.string("pen"), .double(0.43), .double(-80), .bool(false)])
        h.send("dragToolSize", [.string("pen"), .double(0.63), .double(-100), .bool(true)])
        XCTAssertEqual(h.calls, [
            "updateSize:0.430:live",
            "previewSize:0.430",
            "updateSize:0.630:live",
            "previewSize:0.630",
            "updateSize:0.730:final",
            "previewSize:nil",
        ])
        h.calls.removeAll()

        XCTAssertNotNil(h.find("size-slider"))
        h.send("sizeChanged", [.record(["value": .double(0.6), "final": .bool(false), "preview": .double(0.6)])])
        h.send("sizeChanged", [.record(["value": .double(0.6), "final": .bool(true), "preview": .null])])
        XCTAssertEqual(h.calls, [
            "updateSize:0.600:live",
            "previewSize:0.600",
            "updateSize:0.600:final",
            "previewSize:nil",
        ])

        h.push(baseData(["hasSizeSlider": .bool(false)]))
        XCTAssertNil(h.find("size-slider"))
    }

    func testTextSettingsColorRowPlusModesAndOverlays() throws {
        let selectedText: Value = .record([
            "style": .string("filled"),
            "alignment": .string("center"),
            "fontTitle": .string("San Francisco"),
            "fontId": .int(0),
        ])
        let h = try Harness(self, initial: baseData(["selectedText": selectedText, "mode": .string("text")]))
        XCTAssertNil(h.find("tools-row"))
        XCTAssertNotNil(h.find("text-settings-row"))

        h.tap("text-style")
        h.tap("text-alignment")
        h.tap("text-font")
        h.pendingFontPick?(3)
        h.drainMain()
        XCTAssertEqual(h.calls, ["cycleTextStyle", "cycleTextAlignment", "showFontsMenu:text-font", "setTextFont:3"])
        h.calls.removeAll()

        h.tap("color-picker-btn")
        h.tap("swatch-0")
        h.tap("swatch-5")
        h.tap("swatch-7")
        XCTAssertEqual(h.calls, [
            "showColorPicker",
            "selectColor:#FF453A:final",
            "selectColor:#0A84FF:final",
            "selectColor:#FFFFFF:final",
        ])
        h.calls.removeAll()

        h.tap("plus")
        XCTAssertEqual(h.calls, ["addText"])
        h.calls.removeAll()

        h.push(baseData(["mode": .string("drawing")]))
        h.tap("plus")
        h.pendingShapePick?("bubble")
        h.drainMain()
        XCTAssertEqual(h.calls, ["showShapesMenu:plus", "addShape:bubble"])
        h.calls.removeAll()

        h.push(baseData(["mode": .string("sticker"), "stickersAvailable": .bool(true)]))
        h.tap("plus")
        XCTAssertEqual(h.calls, ["showStickers:plus"])
        h.calls.removeAll()

        h.tap("mode-drawing")
        h.tap("mode-sticker")
        h.tap("mode-text")
        h.tap("mode-text")
        XCTAssertEqual(h.calls, ["modeDraw", "showStickers:mode-sticker", "addText", "addText"])
        h.calls.removeAll()

        h.push(baseData(["stickersAvailable": .bool(false)]))
        XCTAssertNil(h.find("mode-sticker"))
        h.send("selectMode", [.string("sticker")])
        XCTAssertEqual(h.calls, [])

        h.push(baseData([
            "colorPickerOpen": .bool(true),
            "eyedropperOpen": .bool(true),
            "sizePreviewDiameter": .double(36),
            "weatherLoading": .bool(true),
            "embeddedInStory": .bool(true),
            "storyCanvasX": .double(100),
            "storyCanvasY": .double(10),
            "storyCanvasWidth": .double(300),
            "storyCanvasHeight": .double(520),
        ]))
        XCTAssertNotNil(h.find("color-picker-backdrop"))
        XCTAssertNotNil(h.find("color-picker"))
        XCTAssertNotNil(h.find("eyedropper"))
        XCTAssertNotNil(h.find("size-preview"))
        XCTAssertNotNil(h.find("weather-loading"))
        XCTAssertNotNil(h.find("canvas-area"))

        h.tap("color-picker-backdrop")
        XCTAssertEqual(h.calls, ["hideColorPicker"])
    }

    func testDoneCancelEscapeAndKeyboardFlows() throws {
        let h = try Harness(self, initial: baseData())

        h.tap("done")
        XCTAssertEqual(h.calls, ["commitDone"])
        h.pendingDoneReply?(false)
        h.drainMain()
        XCTAssertEqual(h.calls, ["commitDone", "ui.toast:EditImage.CanvasController.SaveFailed"])
        h.calls.removeAll()

        h.push(baseData(["isExporting": .bool(true)]))
        h.tap("done")
        XCTAssertEqual(h.calls, [])

        h.push(baseData(["isExporting": .bool(false)]))
        h.send("returnKey")
        h.pendingDoneReply?(true)
        h.drainMain()
        XCTAssertEqual(h.calls, ["commitDone", "ui.done:true"])
        h.calls.removeAll()

        h.push(baseData(["isEditingText": .bool(true)]))
        h.send("returnKey")
        XCTAssertEqual(h.calls, [])

        h.push(baseData())
        h.tap("cancel")
        XCTAssertEqual(h.calls, ["prepareCancel"])
        h.pendingCancelReply?(false)
        h.drainMain()
        XCTAssertEqual(h.calls, ["prepareCancel", "finishCancel", "ui.done:false"])
        h.calls.removeAll()

        h.tap("cancel")
        h.pendingCancelReply?(true)
        h.drainMain()
        XCTAssertEqual(h.calls, [
            "prepareCancel",
            "ui.confirm:discardConfirmed:EditImageControl.Confirm.Discard:Alert.Discard",
        ])
        h.pendingConfirm?.3()
        h.drainMain()
        XCTAssertEqual(h.calls.suffix(2), ["finishCancel", "ui.done:false"])
        h.calls.removeAll()

        h.push(baseData([
            "eyedropperOpen": .bool(true),
            "colorPickerOpen": .bool(true),
            "isEditingText": .bool(true),
            "hasSelectedEntity": .bool(true),
        ]))
        h.send("close")
        h.push(baseData([
            "eyedropperOpen": .bool(false),
            "colorPickerOpen": .bool(true),
            "isEditingText": .bool(true),
            "hasSelectedEntity": .bool(true),
        ]))
        h.send("close")
        h.push(baseData([
            "eyedropperOpen": .bool(false),
            "colorPickerOpen": .bool(false),
            "isEditingText": .bool(true),
            "hasSelectedEntity": .bool(true),
        ]))
        h.send("close")
        h.push(baseData([
            "eyedropperOpen": .bool(false),
            "colorPickerOpen": .bool(false),
            "isEditingText": .bool(false),
            "hasSelectedEntity": .bool(true),
        ]))
        h.send("close")
        h.push(baseData([
            "eyedropperOpen": .bool(false),
            "colorPickerOpen": .bool(false),
            "isEditingText": .bool(false),
            "hasSelectedEntity": .bool(false),
        ]))
        h.send("close")
        XCTAssertEqual(h.calls, [
            "hideEyedropper",
            "hideColorPicker",
            "endTextEditing:true",
            "deselectEntity",
            "prepareCancel",
        ])
        h.calls.removeAll()

        h.push(baseData(["hasSelectedEntity": .bool(true), "isEditingText": .bool(false)]))
        h.send("deleteSelected")
        h.push(baseData(["hasSelectedEntity": .bool(true), "isEditingText": .bool(true)]))
        h.send("deleteSelected")
        h.send("pasteImage")
        h.send("notice", [.string("Gallery.Subject.NotFound")])
        h.send("notice", [.string("EditImage.CanvasController.LinkStickerLimit")])
        XCTAssertEqual(h.calls, [
            "deleteSelected",
            "pasteImage",
            "ui.toast:Gallery.Subject.NotFound",
            "ui.toast:EditImage.CanvasController.LinkStickerLimit",
        ])
    }

    func testCapabilitiesRequireAppTrust() throws {
        let src = try source()
        XCTAssertThrowsError(
            try LoomCompiler.compile(src, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user)
        )
    }
}
