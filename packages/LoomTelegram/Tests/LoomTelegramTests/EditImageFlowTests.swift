import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class EditImageFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "1. Borderless clear fixed-size modal over a blurred backdrop that replaces an editor already open (headerless, modalBackground clear, background clear, analytics media_editor.image, ready gate on data, returnKey done).",
        "2. Canvas & Reset: mounts Media(\"editImage.canvas\") (kept mounted and hidden when elementsHidden); shows RESET button when !elementsHidden && canReset, tapping invokes editImage.reset(); hides and ignores reset when canReset == false.",
        "3. Controls bar (EditImageControls, S-295): width 350 without cutout / 400 with cutout, height 40, #303030, cornerRadius 6; Cancel (Modal.Cancel), Rotate, Flip, Draw, Aspect Ratio, optional Cutout, Done (custom doneString or Navigation.Done).",
        "4. Tool hover & selection: hovering swaps icon editImage:<kind>:normal <-> editImage:<kind>:hover; the orientation, flip, drawings and crop ratio determine the button accessibility values.",
        "5. Rotate (button + Cmd+R): calls editImage.rotate().",
        "6. Flip (button): calls editImage.flip().",
        "7. Draw (button + Cmd+D): calls editImage.openDraw().",
        "8. Aspect Ratio / Dimensions: a. Plain mode with no crop ratio: opens ui.menu(\"dimensionPicked\", ...) with all 9 SelectionRectDimensions.all items (original, square, 2x3, 3x5, 3x4, 4x5, 5x7, 9x16, 16x9); picking invokes editImage.setDimensions(choice). b. Plain mode with a crop ratio: directly calls editImage.setDimensions(\"none\") without opening a menu. c. Fixed crop ratio (.disableSizes): button stays visible, tap is a no-op, dimensionPicked is ignored.",
        "9. Cutout: shown when the caller enables cutout and the system supports it; tap calls editImage.openCutout(\"cutoutApplied\"); cutoutApplied closes via ui.done(\"cutout\") without cancel; ignored when unavailable.",
        "10. Save / Return key: a. Done button / Return key calls editImage.save(\"saveResult\"); blocked while isExporting == true. b. saveResult(\"saved\") closes via ui.done(\"saved\") without editImage.cancel(). c. saveResult(\"saveFailed\") stays open and shows ui.toast(EditImage.ModalController.SaveFailed). d. saveResult(\"editsChanged\") stays open and shows ui.toast(EditImage.ModalController.EditsChanged). e. [swift] EditImageSession.save: exportGeneration check, stale-edit check before and after confirm callback, url == originalUrl ? nil : currentData, export cancellation on close.",
        "11. Cancel / Escape / Backdrop click: Cancel button, Escape (key escape), backdropCancel, reset-backdrop and controls-backdrop (clicks inside the editor outside the image) invoke editImage.cancel() and ui.done(\"cancelled\") exactly once (tapping controls bar itself does not cancel); closing the modal from outside (dim click, close all) closes without the cancel callback, like legacy close(), and a result already produced is still delivered.",
        "12. Hidden chrome while child modal (EditImageCanvasController / EditImageCutoutController) is open: elementsHidden hides canvas, reset and controls and blocks all editing/save/backdrop actions; explicit close still dismisses.",
        "13. Pasted overlay image keyboard & clipboard shortcuts: Delete (on key(\"delete\") / deleteImage) -> editImage.deleteSelectedImage() (other keys or delete while elementsHidden call ui.pass()), Cmd+Z -> editImage.undo(), Cmd+Shift+Z -> editImage.redo(), Copy -> editImage.copy(), Paste (pasteImage) -> editImage.paste().",
        "14. [swift] EditImageSession: isolated async image load, isolated paste decode, overlay drag/8-handle resize/select/bring-to-front, SelectionRectView crop & circle cap, initial .disableSizes 200x200 centered crop, window resize modal sizing, analyticsContext propagation.",
    ]

    private final class Harness {
        var calls: [String] = []
        var toasts: [String] = []
        var doneResults: [Value] = []
        var passedKeys = 0
        var lastMenuEvent: String?
        var lastMenuItems: [Value] = []
        var pushState: ((Value) -> Void)?
    }

    private func makeState(
        canReset: Bool? = nil,
        elementsHidden: Bool = false,
        orientation: String? = nil,
        isHorizontalFlipped: Bool = false,
        paintingCount: Int = 0,
        entityCount: Int = 0,
        dimensions: String = "none",
        fixedDimensions: String? = nil,
        didApplyInitialSettings: Bool = true,
        canCutOut: Bool = false,
        cutoutAvailable: Bool = true,
        doneString: String? = nil,
        isExporting: Bool = false
    ) -> Value {
        .record([
            "ready": .bool(true),
            "canReset": canReset.map(Value.bool) ?? .null,
            "elementsHidden": .bool(elementsHidden),
            "orientation": orientation.map(Value.string) ?? .null,
            "isHorizontalFlipped": .bool(isHorizontalFlipped),
            "paintingCount": .int(paintingCount),
            "entityCount": .int(entityCount),
            "dimensions": .string(dimensions),
            "fixedDimensions": fixedDimensions.map(Value.string) ?? .null,
            "didApplyInitialSettings": .bool(didApplyInitialSettings),
            "canCutOut": .bool(canCutOut),
            "cutoutAvailable": .bool(cutoutAvailable),
            "doneString": doneString.map(Value.string) ?? .null,
            "isExporting": .bool(isExporting),
        ])
    }

    private func makeScreen(initial: Value, harness: Harness) throws -> (Document, LoomRuntime) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AvatarEditorUI/Sources/AvatarEditorUI/Loom/avatar.editimage.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()

        libraries.implementSource("editImage.state") { _, _, update in
            harness.pushState = update
            update(initial)
            return {}
        }
        libraries.implementAction("editImage.rotate") { _, _ in
            harness.calls.append("rotate")
        }
        libraries.implementAction("editImage.flip") { _, _ in
            harness.calls.append("flip")
        }
        libraries.implementAction("editImage.setDimensions") { args, _ in
            harness.calls.append("setDimensions:\(args.first?.text ?? "")")
        }
        libraries.implementAction("editImage.openDraw") { _, _ in
            harness.calls.append("openDraw")
        }
        libraries.implementAction("editImage.openCutout") { args, _ in
            harness.calls.append("openCutout:\(args.first?.text ?? "")")
        }
        libraries.implementAction("editImage.reset") { _, _ in
            harness.calls.append("reset")
        }
        libraries.implementAction("editImage.save") { args, _ in
            harness.calls.append("save:\(args.first?.text ?? "")")
        }
        libraries.implementAction("editImage.cancel") { _, _ in
            harness.calls.append("cancel")
        }
        libraries.implementAction("editImage.deleteSelectedImage") { _, _ in
            harness.calls.append("deleteSelectedImage")
        }
        libraries.implementAction("editImage.undo") { _, _ in
            harness.calls.append("undo")
        }
        libraries.implementAction("editImage.redo") { _, _ in
            harness.calls.append("redo")
        }
        libraries.implementAction("editImage.copy") { _, _ in
            harness.calls.append("copy")
        }
        libraries.implementAction("editImage.paste") { _, _ in
            harness.calls.append("paste")
        }
        libraries.implementAction("ui.done") { args, _ in
            harness.doneResults.append(args.first ?? .null)
        }
        libraries.implementAction("ui.toast") { args, _ in
            harness.toasts.append(args.first?.text ?? "")
        }
        libraries.implementAction("ui.menu") { args, _ in
            harness.lastMenuEvent = args.first?.text
            if args.count > 1, case let .list(items) = args[1] {
                harness.lastMenuItems = items
            } else {
                harness.lastMenuItems = []
            }
        }
        libraries.implementAction("ui.pass") { _, _ in
            harness.passedKeys += 1
        }

        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: [:]), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (document, runtime)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        for child in root.children {
            if let found = element(id, in: child) { return found }
        }
        return nil
    }

    private func firstText(in root: Element) -> String? {
        if root.kind == .text { return root.style.text }
        for child in root.children {
            if let text = firstText(in: child) { return text }
        }
        return nil
    }

    private func firstImage(in root: Element) -> String? {
        if root.kind == .image { return root.style.image }
        for child in root.children {
            if let image = firstImage(in: child) { return image }
        }
        return nil
    }

    private func tap(_ id: String, on runtime: LoomRuntime, file: StaticString = #filePath, line: UInt = #line) {
        guard let target = element(id, in: runtime.root) else {
            XCTFail("Missing element \(id)", file: file, line: line)
            return
        }
        guard let action = target.style.onTap else {
            XCTFail("Element \(id) has no onTap", file: file, line: line)
            return
        }
        runtime.perform(action: action, on: target)
        _ = runtime.flush()
    }

    private func hover(_ id: String, entering: Bool, on runtime: LoomRuntime, file: StaticString = #filePath, line: UInt = #line) {
        guard let target = element(id, in: runtime.root) else {
            XCTFail("Missing element \(id)", file: file, line: line)
            return
        }
        guard let action = target.style.onHover else {
            XCTFail("Element \(id) has no onHover", file: file, line: line)
            return
        }
        runtime.perform(action: action, on: target, arguments: [.bool(entering)])
        _ = runtime.flush()
    }

    func testMetaLayoutControlsAndCustomDoneTitle() throws {
        let harness = Harness()
        let (doc, runtime) = try makeScreen(initial: makeState(canCutOut: false, doneString: ""), harness: harness)

        XCTAssertEqual(doc.meta["presentation"]?.asString, "modal")
        XCTAssertEqual(doc.meta["size"]?.asString, "fixed")
        XCTAssertEqual(doc.meta["header"]?.isTruthy, false)
        XCTAssertEqual(doc.meta["modalBackground"]?.asString, "clear")
        XCTAssertEqual(doc.meta["background"]?.asString, "clear")
        XCTAssertEqual(doc.meta["backdrop"]?.asString, "blur")
        XCTAssertEqual(doc.meta["single"]?.isTruthy, true)
        XCTAssertEqual(doc.meta["analytics"]?.asString, "media_editor.image")
        XCTAssertEqual(doc.meta["ready"]?.asString, "data")
        XCTAssertEqual(doc.meta["returnKey"]?.asString, "done")

        let canvas = try XCTUnwrap(element("canvas", in: runtime.root))
        XCTAssertEqual(canvas.kind, .media)
        XCTAssertEqual(canvas.style.image, "editImage.canvas")
        XCTAssertFalse(canvas.style.hidden)

        XCTAssertNotNil(element("reset", in: runtime.root))
        let controls = try XCTUnwrap(element("controls", in: runtime.root))
        XCTAssertEqual(controls.style.width, 350)
        XCTAssertEqual(controls.style.height, 40)
        XCTAssertNotNil(element("cancel", in: runtime.root))
        XCTAssertNotNil(element("tool-rotate", in: runtime.root))
        XCTAssertNotNil(element("tool-flip", in: runtime.root))
        XCTAssertNotNil(element("tool-draw", in: runtime.root))
        XCTAssertNotNil(element("tool-sizes", in: runtime.root))
        XCTAssertNil(element("tool-cutout", in: runtime.root))

        let done = try XCTUnwrap(element("done", in: runtime.root))
        XCTAssertEqual(firstText(in: done), "Navigation.Done")

        harness.pushState?(makeState(canCutOut: true, doneString: "Set"))
        _ = runtime.flush()
        let wideControls = try XCTUnwrap(element("controls", in: runtime.root))
        XCTAssertEqual(wideControls.style.width, 400)
        XCTAssertNotNil(element("tool-cutout", in: runtime.root))
        let customDone = try XCTUnwrap(element("done", in: runtime.root))
        XCTAssertEqual(firstText(in: customDone), "Set")
    }

    func testToolsHoverSelectionAndActions() throws {
        let harness = Harness()
        let (_, runtime) = try makeScreen(
            initial: makeState(orientation: "up", isHorizontalFlipped: true, entityCount: 1, canCutOut: true),
            harness: harness
        )

        let rotateButton = try XCTUnwrap(element("tool-rotate", in: runtime.root))
        XCTAssertEqual(firstImage(in: rotateButton), "editImage:rotate:normal")
        XCTAssertEqual(rotateButton.style.accessibilityValue, .bool(true))
        XCTAssertEqual(try XCTUnwrap(element("tool-flip", in: runtime.root)).style.accessibilityValue, .bool(true))
        XCTAssertEqual(try XCTUnwrap(element("tool-draw", in: runtime.root)).style.accessibilityValue, .bool(true))
        XCTAssertEqual(try XCTUnwrap(element("tool-sizes", in: runtime.root)).style.accessibilityValue, .bool(false))

        hover("tool-rotate", entering: true, on: runtime)
        XCTAssertEqual(firstImage(in: try XCTUnwrap(element("tool-rotate", in: runtime.root))), "editImage:rotate:hover")
        hover("tool-rotate", entering: false, on: runtime)
        XCTAssertEqual(firstImage(in: try XCTUnwrap(element("tool-rotate", in: runtime.root))), "editImage:rotate:normal")

        tap("tool-rotate", on: runtime)
        tap("tool-flip", on: runtime)
        tap("tool-draw", on: runtime)
        tap("reset", on: runtime)
        XCTAssertEqual(harness.calls, ["rotate", "flip", "openDraw", "reset"])

        harness.calls.removeAll()
        harness.pushState?(makeState(canReset: false))
        _ = runtime.flush()
        XCTAssertNil(element("reset", in: runtime.root))
        XCTAssertTrue(runtime.handle("reset"))
        XCTAssertTrue(harness.calls.isEmpty)
    }

    func testDimensionsMenuToggleAndDisabledSizes() throws {
        let harness = Harness()
        let (_, runtime) = try makeScreen(initial: makeState(), harness: harness)

        tap("tool-sizes", on: runtime)
        XCTAssertEqual(harness.lastMenuEvent, "dimensionPicked")
        let ids = harness.lastMenuItems.compactMap { item -> String? in
            if case let .record(r) = item { return r["id"]?.asString }
            return nil
        }
        XCTAssertEqual(ids, ["original", "square", "2x3", "3x5", "3x4", "4x5", "5x7", "9x16", "16x9"])

        XCTAssertTrue(runtime.handle("dimensionPicked", [.string("square")]))
        _ = runtime.flush()
        XCTAssertEqual(harness.calls, ["setDimensions:square"])

        harness.calls.removeAll()
        harness.lastMenuEvent = nil
        harness.pushState?(makeState(dimensions: "square"))
        _ = runtime.flush()

        XCTAssertEqual(try XCTUnwrap(element("tool-sizes", in: runtime.root)).style.accessibilityValue, .bool(true))
        tap("tool-sizes", on: runtime)
        XCTAssertNil(harness.lastMenuEvent)
        XCTAssertEqual(harness.calls, ["setDimensions:none"])

        harness.calls.removeAll()
        harness.lastMenuEvent = nil
        harness.pushState?(makeState(fixedDimensions: "square", didApplyInitialSettings: false))
        _ = runtime.flush()
        XCTAssertEqual(element("tool-sizes", in: runtime.root)?.style.accessibilityValue, .bool(true))
        tap("tool-sizes", on: runtime)
        XCTAssertTrue(runtime.handle("dimensionPicked", [.string("16x9")]))
        _ = runtime.flush()
        XCTAssertNil(harness.lastMenuEvent)
        XCTAssertTrue(harness.calls.isEmpty)
    }

    func testCutoutFlowAndGuardWhenUnavailable() throws {
        let harness = Harness()
        let (_, runtime) = try makeScreen(initial: makeState(canCutOut: false), harness: harness)
        XCTAssertNil(element("tool-cutout", in: runtime.root))
        XCTAssertTrue(runtime.handle("cutout"))
        _ = runtime.flush()
        XCTAssertTrue(harness.calls.isEmpty)

        harness.pushState?(makeState(canCutOut: true, cutoutAvailable: false))
        _ = runtime.flush()
        XCTAssertNil(element("tool-cutout", in: runtime.root))
        XCTAssertTrue(runtime.handle("cutout"))
        XCTAssertTrue(harness.calls.isEmpty)

        harness.pushState?(makeState(canCutOut: true))
        _ = runtime.flush()
        tap("tool-cutout", on: runtime)
        XCTAssertEqual(harness.calls, ["openCutout:cutoutApplied"])

        XCTAssertTrue(runtime.handle("cutoutApplied"))
        _ = runtime.flush()
        XCTAssertEqual(harness.doneResults, [.string("cutout")])
        XCTAssertFalse(harness.calls.contains("cancel"))

        XCTAssertTrue(runtime.handle("cutoutApplied"))
        _ = runtime.flush()
        XCTAssertEqual(harness.doneResults.count, 1)
    }

    func testSaveExportPipelineToastsAndDoubleExportGuard() throws {
        let harness = Harness()
        let (_, runtime) = try makeScreen(initial: makeState(isExporting: false), harness: harness)

        tap("done", on: runtime)
        XCTAssertEqual(harness.calls, ["save:saveResult"])

        harness.pushState?(makeState(isExporting: true))
        _ = runtime.flush()
        tap("done", on: runtime)
        XCTAssertTrue(runtime.handle("done"))
        _ = runtime.flush()
        XCTAssertEqual(harness.calls.count, 1)

        harness.pushState?(makeState(isExporting: false))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("saveResult", [.string("saveFailed")]))
        XCTAssertTrue(runtime.handle("saveResult", [.string("editsChanged")]))
        _ = runtime.flush()
        XCTAssertEqual(harness.toasts, ["EditImage.ModalController.SaveFailed", "EditImage.ModalController.EditsChanged"])
        XCTAssertTrue(harness.doneResults.isEmpty)

        XCTAssertTrue(runtime.handle("done"))
        _ = runtime.flush()
        XCTAssertEqual(harness.calls, ["save:saveResult", "save:saveResult"])

        XCTAssertTrue(runtime.handle("saveResult", [.string("saved")]))
        _ = runtime.flush()
        XCTAssertEqual(harness.doneResults, [.string("saved")])
        XCTAssertFalse(harness.calls.contains("cancel"))

        XCTAssertTrue(runtime.handle("close"))
        _ = runtime.flush()
        XCTAssertEqual(harness.doneResults.count, 1)
        XCTAssertFalse(harness.calls.contains("cancel"))
    }

    func testCancelEscapeBackdropAndControlsTapCatcher() throws {
        do {
            let harness = Harness()
            let (_, runtime) = try makeScreen(initial: makeState(), harness: harness)

            tap("controls", on: runtime)
            XCTAssertTrue(harness.calls.isEmpty)
            XCTAssertTrue(harness.doneResults.isEmpty)

            tap("cancel", on: runtime)
            XCTAssertEqual(harness.calls, ["cancel"])
            XCTAssertEqual(harness.doneResults, [.string("cancelled")])

            XCTAssertTrue(runtime.handle("close"))
            _ = runtime.flush()
            XCTAssertEqual(harness.calls, ["cancel"])
            XCTAssertEqual(harness.doneResults.count, 1)
        }

        do {
            let harness = Harness()
            let (_, runtime) = try makeScreen(initial: makeState(), harness: harness)
            XCTAssertTrue(runtime.handle("close"))
            _ = runtime.flush()
            XCTAssertTrue(harness.calls.isEmpty)
            XCTAssertEqual(harness.doneResults, [.string("closed")])
        }

        do {
            let harness = Harness()
            let (_, runtime) = try makeScreen(initial: makeState(), harness: harness)
            XCTAssertTrue(runtime.handle("key", [.string("escape")]))
            _ = runtime.flush()
            XCTAssertEqual(harness.calls, ["cancel"])
            XCTAssertEqual(harness.doneResults, [.string("cancelled")])
            XCTAssertEqual(harness.passedKeys, 0)
        }

        do {
            let harness = Harness()
            let (_, runtime) = try makeScreen(initial: makeState(), harness: harness)
            tap("reset-backdrop", on: runtime)
            XCTAssertEqual(harness.calls, ["cancel"])
            XCTAssertEqual(harness.doneResults, [.string("cancelled")])
        }

        do {
            let harness = Harness()
            let (_, runtime) = try makeScreen(initial: makeState(), harness: harness)
            tap("controls-backdrop", on: runtime)
            XCTAssertEqual(harness.calls, ["cancel"])
            XCTAssertEqual(harness.doneResults, [.string("cancelled")])
        }

        do {
            let harness = Harness()
            let (_, runtime) = try makeScreen(initial: makeState(), harness: harness)
            XCTAssertTrue(runtime.handle("backdropCancel"))
            _ = runtime.flush()
            XCTAssertEqual(harness.calls, ["cancel"])
            XCTAssertEqual(harness.doneResults, [.string("cancelled")])
        }
    }

    func testElementsHiddenBlocksEditingButAllowsExplicitClose() throws {
        let harness = Harness()
        let (_, runtime) = try makeScreen(initial: makeState(elementsHidden: true, canCutOut: true), harness: harness)

        let canvas = try XCTUnwrap(element("canvas", in: runtime.root))
        XCTAssertTrue(canvas.style.hidden)
        XCTAssertNil(element("reset", in: runtime.root))
        XCTAssertNil(element("controls", in: runtime.root))

        for event in ["rotate", "flip", "draw", "tapDimensions", "cutout", "reset", "done", "backdropCancel", "deleteImage", "undo", "redo", "copy", "pasteImage"] {
            XCTAssertTrue(runtime.handle(event))
        }
        XCTAssertTrue(runtime.handle("key", [.string("delete")]))
        _ = runtime.flush()
        XCTAssertTrue(harness.calls.isEmpty)
        XCTAssertTrue(harness.doneResults.isEmpty)
        XCTAssertEqual(harness.passedKeys, 1)

        XCTAssertTrue(runtime.handle("close"))
        _ = runtime.flush()
        XCTAssertTrue(harness.calls.isEmpty)
        XCTAssertEqual(harness.doneResults, [.string("closed")])
    }

    func testOverlayKeyboardAndClipboardHandlers() throws {
        let harness = Harness()
        let (_, runtime) = try makeScreen(initial: makeState(), harness: harness)

        XCTAssertTrue(runtime.handle("key", [.string("delete")]))
        XCTAssertTrue(runtime.handle("key", [.string("search")]))
        XCTAssertTrue(runtime.handle("undo"))
        XCTAssertTrue(runtime.handle("redo"))
        XCTAssertTrue(runtime.handle("copy"))
        XCTAssertTrue(runtime.handle("pasteImage"))
        XCTAssertTrue(runtime.handle("rotate"))
        XCTAssertTrue(runtime.handle("draw"))
        _ = runtime.flush()

        XCTAssertEqual(harness.calls, ["deleteSelectedImage", "undo", "redo", "copy", "paste", "rotate", "openDraw"])
        XCTAssertEqual(harness.passedKeys, 1)
    }
}
