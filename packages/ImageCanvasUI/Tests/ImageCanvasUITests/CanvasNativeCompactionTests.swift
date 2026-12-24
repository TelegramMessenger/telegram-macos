import AppKit
@testable import struct InputDataUI.InputDataUIHooks
import enum InputDataUI.LoomScreenSource
import LoomCore
import LoomTelegram
import LoomUI
import LoomAppKit; import FoundationUtils; import Colors
import TelegramTheme
import XCTest
@testable import ImageCanvasUI

func installCanvasHooks(_ image: CGImage) {
    if !(presentation is TelegramPresentationTheme) {
        let icon = NSImage(cgImage: image, size: .zero)
        TelegramThemeHooks.install(.init(image: { _ in LoomImage(icon) }, icons: generateIcons, setDefaultTheme: setDefaultTheme,
            liteMode: { .standart }, darkAppearance: { theme }))
    }
    if InputDataUIHooks.current == nil {
        InputDataUIHooks.install(.init(mainWindow: { fatalError("Unexpected main window access") }))
    }
}

final class CanvasNativeCompactionTests: XCTestCase {
    private func bitmap(_ width: Int, _ height: Int) throws -> CGContext {
        try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    }

    func testCanvasMouseSequenceCommitsAStrokeAndAStationaryFill() throws {
        let image = try XCTUnwrap(bitmap(80, 60).makeImage())
        let session = canvasFixture(image, [])
        let canvas = session.canvas
        canvas.press(at: CGPoint(x: 120, y: 180))
        XCTAssertNotNil(canvas.drawView.activeTouch)
        XCTAssertEqual(canvas.drawView.activeTouch?.lines.first, CGPoint(x: 120 - canvas.contentFrame.minX, y: 180 - canvas.contentFrame.minY))
        canvas.drag(to: CGPoint(x: 160, y: 200))
        canvas.release()
        XCTAssertNil(canvas.drawView.activeTouch)
        XCTAssertEqual(session.state.touches.first?.action, .draw)
        XCTAssertEqual(session.state.touches.first?.lines.count, 2)
        XCTAssertEqual(session.state.touches.count, 1)
        XCTAssertEqual(session.state.undo.count, 1)

        let point = CGPoint(x: 120, y: 180)
        canvas.press(at: point)
        let deadline = Date(timeIntervalSinceNow: 2)
        while session.state.touches.count == 1 && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        canvas.release()
        XCTAssertEqual(session.state.touches.map(\.action), [.draw, .fill])
        XCTAssertEqual(session.state.undo.count, 2)
    }

    func testBubbleContextMenuOrderAndActions() throws {
        let image = try XCTUnwrap(bitmap(80, 60).makeImage())
        let tail = CGPoint(x: 0.16, y: 4)
        let bubble = EditImageCanvasEntity(id: 1, content: .bubble(.init(drawType: .stroke, color: .white, lineWidth: 0.1,
            size: CGSize(width: 25, height: 20), tailPosition: tail)), position: CGPoint(x: 35, y: 28), referenceSize: CGSize(width: 80, height: 60))
        let other = EditImageCanvasEntity(id: 2, content: bubble.content, position: CGPoint(x: 69, y: 50), referenceSize: bubble.referenceSize)
        installCanvasHooks(image)
        let size = CGSize(width: 720, height: 600)
        let screen = canvasFixture(image, [bubble, other])
        let session = screen
        let document = try LoomScreenSource.bundled(id: "media.image_canvas", bundle: .module).document()
        let ui = LoomLibraries([LoomTelegramLibraries.ui])
        var menu: (items: [LoomMenuItem], pick: (Value) -> Void)?
        ui.implementAction("ui.menu") { args, call in
            guard args.count >= 2 else { return XCTFail("Missing menu handler or items") }
            XCTAssertTrue(call.origin is LoomView)
            menu = (LoomMenuItem.parse(args[1]), { call.send(args[0].text, [$0]) })
        }
        func localized(_ key: String) -> String { "localized-" + key }
        var context = LoomUIContext(theme: .light, localize: localized)
        ui.implementAction("ui.publish") { args, _ in args.first.map(session.perform) }
        context.libraries = ui
        let view = LoomView(document: document, context: context, frame: CGRect(origin: .zero, size: size), trust: .app, rendersInitially: false)
        defer { withExtendedLifetime(view) {} }
        let canvas = session.canvas
        session.attach(view)
        let point = canvas.toCanvas(bubble.position)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))

        func item(_ key: String, _ action: String, destructive: Bool = false) -> LoomMenuItem {
            LoomMenuItem(title: localized(key), reply: .list([.string(String(bubble.id)), .string(action)]), destructive: destructive)
        }

        func select(_ index: Int) throws {
            menu = nil
            canvas.secondaryPress(at: point, event: event)
            XCTAssertEqual(session.state.selectedEntityId, bubble.id)
            let shown = try XCTUnwrap(menu)
            XCTAssertEqual(shown.items, [
                item("Message.Context.Delete", "delete", destructive: true),
                item("EditImage.CanvasController.Flip", "flip"),
                item("EditImage.CanvasController.MoveForward", "moveForward"),
                item("EditImage.CanvasController.Duplicate", "duplicate")
            ])
            shown.pick(try XCTUnwrap(shown.items.dropFirst(index).first).reply)
            let delivered = expectation(description: "Canvas menu selection delivered")
            DispatchQueue.main.async { delivered.fulfill() }
            wait(for: [delivered], timeout: 2)
        }

        try select(1)
        guard case let .bubble(flipped)? = session.state.entity(bubble.id)?.content else { return XCTFail("Missing flipped bubble") }
        XCTAssertEqual(flipped.tailPosition.x, 1 - tail.x)
        try select(2)
        XCTAssertEqual(session.state.entities.map(\.id), [other.id, bubble.id])
    }

    func testCancellingOrConfirmingUnchangedTextPreservesRedo() throws {
        let image = try XCTUnwrap(bitmap(800, 600).makeImage())
        let session = canvasFixture(image, [])
        session.addText()
        session.updateEditorText("First")
        session.finishTextEditing(commit: true)
        let id = try XCTUnwrap(session.state.selectedEntityId)
        session.deleteSelected()
        session.restoreHistory(from: \.undo, to: \.redo)

        session.addText()
        session.updateEditorText("Draft")
        session.finishTextEditing(commit: false)
        session.addText()
        session.finishTextEditing(commit: true)
        session.beginTextEditing(id)
        session.finishTextEditing(commit: true)
        XCTAssertEqual(session.state.entities.map(\.id), [id])
        XCTAssertTrue(session.state.canRedo)
        session.restoreHistory(from: \.redo, to: \.undo)
        XCTAssertTrue(session.state.entities.isEmpty)
    }

    func testClearingExistingTextIsOneUndoableDeletion() throws {
        let image = try XCTUnwrap(bitmap(800, 600).makeImage())
        let session = canvasFixture(image, [])
        session.addText()
        session.updateEditorText("First")
        session.finishTextEditing(commit: true)
        let id = try XCTUnwrap(session.state.selectedEntityId)
        session.beginTextEditing(id)
        session.updateEditorText("")
        session.finishTextEditing(commit: true)
        XCTAssertTrue(session.state.entities.isEmpty)
        session.restoreHistory(from: \.undo, to: \.redo)
        XCTAssertEqual(session.state.entity(id)?.text?.string, "First")
        session.restoreHistory(from: \.undo, to: \.redo)
        XCTAssertTrue(session.state.entities.isEmpty)
        XCTAssertFalse(session.state.canUndo)
    }

    func testTextHistoryKeepsIndependentCanvasEdits() throws {
        let image = try XCTUnwrap(bitmap(800, 600).makeImage())
        let session = canvasFixture(image, [])
        session.addSticker(image)
        let sticker = try XCTUnwrap(session.state.selectedEntityId)
        session.addText()
        session.updateEditorText("First")
        session.finishTextEditing(commit: true)
        let text = try XCTUnwrap(session.state.selectedEntityId)

        session.beginTextEditing(text)
        session.updateEditorText("Draft")
        session.deleteEntity(sticker)
        session.finishTextEditing(commit: false)
        XCTAssertNil(session.state.entity(sticker))
        XCTAssertEqual(session.state.entity(text)?.text?.string, "First")
        session.restoreHistory(from: \.undo, to: \.redo)
        XCTAssertNotNil(session.state.entity(sticker))
        XCTAssertEqual(session.state.entity(text)?.text?.string, "First")

        session.beginTextEditing(text)
        session.updateEditorText("Second")
        session.finishTextEditing(commit: true)
        XCTAssertFalse(session.state.canRedo)
        session.restoreHistory(from: \.undo, to: \.redo)
        XCTAssertEqual(session.state.entity(text)?.text?.string, "First")
    }

    func testAChangeAfterTheColorPickerClosesHasItsOwnUndoStep() throws {
        let image = try XCTUnwrap(bitmap(800, 600).makeImage())
        let shape = EditImageCanvasEntity(id: 3, content: .shape(.init(type: .rectangle, drawType: .fill, color: .white, lineWidth: 0.1, size: CGSize(width: 100, height: 100))),
            position: CGPoint(x: 400, y: 300), referenceSize: CGSize(width: 800, height: 600))
        let session = canvasFixture(image, [shape])
        session.updateState(false) { $0.selectedEntityId = shape.id }
        let red = EditImageCanvasColor(red: 1, green: 0, blue: 0, alpha: 1)
        session.showColorPicker()
        session.selectColor(EditImageCanvasColor(red: 0, green: 0, blue: 1, alpha: 1), final: false)
        session.selectColor(red, final: false)
        session.hideColorPicker()
        XCTAssertEqual(session.state.undo.count, 1)
        session.selectColor(EditImageCanvasColor(red: 0, green: 1, blue: 0, alpha: 1), final: true)
        XCTAssertEqual(session.state.undo.count, 2)
        session.restoreHistory(from: \.undo, to: \.redo)
        XCTAssertEqual(session.state.entity(shape.id)?.color, red)
        session.restoreHistory(from: \.undo, to: \.redo)
        XCTAssertEqual(session.state.entity(shape.id)?.color, .white)
    }

    func testCanvasGesturesKeepTheirThresholdsAndUndoSteps() throws {
        let image = try XCTUnwrap(bitmap(800, 600).makeImage())
        let reference = CGSize(width: 800, height: 600)
        let shape = EditImageCanvasEntity(id: 3, content: .shape(.init(type: .rectangle, drawType: .fill, color: .white, lineWidth: 0.1, size: CGSize(width: 100, height: 100))),
            position: CGPoint(x: 400, y: 300), referenceSize: reference)
        let session = canvasFixture(image, [shape])
        let canvas = session.canvas
        let center = canvas.toCanvas(shape.position)
        let edge = canvas.toCanvas(CGPoint(x: 450, y: 300))
        canvas.press(at: CGPoint(x: edge.x + 7, y: edge.y))
        XCTAssertEqual(session.state.selectedEntityId, shape.id)
        canvas.drag(to: CGPoint(x: edge.x + 8.5, y: edge.y))
        canvas.release()
        XCTAssertEqual(session.state.entity(shape.id)?.position, shape.position)
        XCTAssertEqual(session.state.undo.count, 0)

        canvas.press(at: center)
        canvas.drag(to: CGPoint(x: center.x + 30, y: center.y))
        canvas.release()
        XCTAssertEqual(session.state.entity(shape.id)?.position.x ?? 0, 400 + 30 / canvas.viewScale, accuracy: 0.0001)
        XCTAssertEqual(session.state.undo.count, 1)

        canvas.rotate(10, ended: false)
        canvas.rotate(5, ended: false)
        canvas.rotate(0, ended: true)
        XCTAssertEqual(session.state.entity(shape.id)?.rotation ?? 0, -15 * .pi / 180, accuracy: 0.0001)
        XCTAssertEqual(session.state.undo.count, 2)
        canvas.magnify(0.5, at: center, ended: false)
        canvas.magnify(0, at: center, ended: true)
        XCTAssertEqual(session.state.undo.count, 3)

        session.updateState(false) { $0.selectedEntityId = nil }
        canvas.scroll(40, 0)
        XCTAssertEqual(canvas.zoom, 1)
        canvas.magnify(1, at: center, ended: false)
        XCTAssertEqual(canvas.zoom, 2)
        let before = canvas.contentFrame
        canvas.scroll(40, -20)
        XCTAssertEqual(canvas.contentFrame.minX, before.minX + 40, accuracy: 0.0001)
        XCTAssertEqual(canvas.contentFrame.minY, before.minY - 20, accuracy: 0.0001)
    }

    func testPhotoOrientationTransformsStrokeAndEntityInTheSameSpace() {
        let reference = CGSize(width: 120, height: 80)
        let origin = CGPoint(x: 30, y: 20)
        let stroke = EditImageDrawTouch(action: .draw, point: origin, canvasSize: reference, color: PlatformColor(0xff0000), width: 7)
        let shape = EditImageCanvasEntity.Shape(type: .ellipse, drawType: .fill, color: .white, lineWidth: 0.3, size: CGSize(width: 15, height: 10))
        let entity = EditImageCanvasEntity(id: 8, content: .shape(shape), position: origin, rotation: 0.25, referenceSize: reference)
        for orientation in [nil, .right, .down, .left] as [EditedImageData.Orientation?] {
            for flipped in [false, true] {
                let data = EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), orientation: orientation, isHorizontalFlipped: flipped)
                let point = stroke.transform(data)
                let position = entity.transform(data)
                XCTAssertEqual(point.lines.first?.x, position.position.x)
                XCTAssertEqual(point.lines.first?.y, position.position.y)
                XCTAssertEqual(point.width, 7)
                let roundTrip = point.transform(data, restore: true)
                XCTAssertEqual(roundTrip.lines[0].x, origin.x, accuracy: 0.000001)
                XCTAssertEqual(roundTrip.lines[0].y, origin.y, accuracy: 0.000001)
            }
        }
    }

    private func record(_ value: Value?) -> LoomRecord? {
        if case let .record(record)? = value {
            return record
        }
        return nil
    }

    private func number(_ value: Value?) -> CGFloat {
        return CGFloat(value?.asDouble ?? .nan)
    }

    func testCanvasPublishesSelectionGeometryAndGuidesForTheDocument() throws {
        let image = try XCTUnwrap(bitmap(800, 600).makeImage())
        let reference = CGSize(width: 800, height: 600)
        let bubble = EditImageCanvasEntity(id: 1, content: .bubble(.init(drawType: .stroke, color: .white, lineWidth: 0.1,
            size: CGSize(width: 200, height: 100), tailPosition: CGPoint(x: 0.25, y: 40))), position: CGPoint(x: 200, y: 150), rotation: 0.3, referenceSize: reference)
        let session = canvasFixture(image, [bubble])
        let canvas = session.canvas
        XCTAssertNil(record(record(session.stateValue())?["selection"]))

        session.updateState(false) { $0.selectedEntityId = bubble.id }
        let selection = try XCTUnwrap(record(record(session.stateValue())?["selection"]))
        let frame = canvas.contentFrame
        XCTAssertEqual(selection["frame"]?.asList?.map { number($0) }, [frame.minX, frame.minY, frame.width, frame.height])
        XCTAssertEqual(selection["snapX"], .bool(false))
        XCTAssertEqual(selection["guide"], .null)
        XCTAssertNil(selection["outline"])
        let handles = try XCTUnwrap(selection["handles"]?.asList)
        let expected = try XCTUnwrap(canvas.selection).handles()
        XCTAssertEqual(handles.count, 9)
        for (value, (_, point)) in zip(handles, expected) {
            let handle = try XCTUnwrap(value.asList)
            XCTAssertEqual(number(handle[0]), point.x, accuracy: 0.0001)
            XCTAssertEqual(number(handle[1]), point.y, accuracy: 0.0001)
        }
        XCTAssertEqual(handles.map { $0.asList?[2].text }, Array(repeating: "resize", count: 8) + ["tail"])

        let start = canvas.toCanvas(bubble.position)
        let center = canvas.toCanvas(CGPoint(x: reference.width / 2, y: reference.height / 2))
        let target = CGPoint(x: center.x + 1, y: center.y - 1)
        canvas.press(at: start)
        canvas.drag(to: target)
        let snapped = try XCTUnwrap(record(record(session.stateValue())?["selection"]))
        XCTAssertEqual(snapped["snapX"], .bool(true))
        XCTAssertEqual(snapped["snapY"], .bool(true))
        canvas.release()
        let released = try XCTUnwrap(record(record(session.stateValue())?["selection"]))
        XCTAssertEqual(released["snapX"], .bool(false))
        XCTAssertEqual(released["snapY"], .bool(false))
    }

    private func hostedEditor() throws -> (session: EditImageCanvasSession, view: LoomView) {
        let image = try XCTUnwrap(bitmap(80, 60).makeImage())
        installCanvasHooks(image)
        let size = CGSize(width: 720, height: 600)
        let screen = canvasFixture(image, [])
        let document = try LoomScreenSource.bundled(id: "media.image_canvas", bundle: .module).document()
        var context = LoomUIContext(theme: .light, localize: { $0 })
        let ui = LoomLibraries([LoomTelegramLibraries.ui])
        ui.implementAction("ui.publish") { args, _ in args.first.map(screen.perform) }
        context.libraries = ui
        let view = LoomView(document: document, context: context, frame: CGRect(origin: .zero, size: size), trust: .app, rendersInitially: false)
        screen.attach(view)
        view.hostedLayers = screen.configuration.layers
        view.updateNow()
        return (screen, view)
    }

    func testCanvasTextIsTypedInALoomEditorThatOwnsReturnAndTheShortcuts() throws {
        let (session, view) = try hostedEditor()
        let window = Window(contentRect: view.bounds, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        func text() -> String? { session.state.entities.first?.text?.string }
        func key(_ code: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags = []) throws {
            window.firstResponder?.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)))
        }
        session.addText()
        let editor = try XCTUnwrap(session.canvas.textEditor)
        XCTAssertTrue(window.firstResponder === editor.responder)
        XCTAssertTrue(window.hasTextResponder)
        try key(0, "a")
        try key(36, "\r")
        try key(0, "\"")
        XCTAssertEqual(text(), "a\n\"")
        XCTAssertEqual(editor.input.string, text())

        session.updateSelectedText { $0.alignment = .right }
        XCTAssertEqual(editor.input.selectedRange(), NSRange(location: 3, length: 0))
        let style = editor.input.attributedString().attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(style?.alignment, .right)
        XCTAssertFalse(editor.input.layout.lineFragments.isEmpty)

        try key(36, "\r", .command)
        XCTAssertNil(session.state.editingEntityId)
        XCTAssertNil(session.canvas.textEditor)
        XCTAssertFalse(window.hasTextResponder)
        XCTAssertEqual(text(), "a\n\"")

        let id = try XCTUnwrap(session.state.selectedEntityId)
        session.beginTextEditing(id)
        let reopened = try XCTUnwrap(session.canvas.textEditor)
        XCTAssertEqual(reopened.input.string, "a\n\"")
        XCTAssertEqual(reopened.input.selectedRange(), NSRange(location: 3, length: 0))
        session.finishTextEditing(commit: false)
        XCTAssertTrue(view.subviews.isEmpty)
    }

    func testEditorViewTakesClicksOverItsChromeAndLeavesTheRestToTheCanvas() throws {
        let (session, view) = try hostedEditor()
        defer { withExtendedLifetime(view) {} }
        let claims = try XCTUnwrap(view.claimsHitBeforeSubviews)
        let tools = view.rect(of: try XCTUnwrap(view.element(id: "tools-row")))
        let area = view.rect(of: try XCTUnwrap(view.element(id: "canvas-area")))
        let middle = CGPoint(x: area.midX, y: area.midY)
        XCTAssertTrue(claims(CGPoint(x: tools.midX, y: tools.midY)))
        XCTAssertFalse(claims(middle))
        session.showColorPicker()
        XCTAssertTrue(claims(middle))
        session.hideColorPicker()
        XCTAssertFalse(claims(middle))
    }

    func testFontButtonDrawsEachStoryFontAsTheLegacyLabelDid() throws {
        let (session, view) = try hostedEditor()
        defer { withExtendedLifetime(view) {} }
        for font in EditImageCanvasEntity.TextFont.allCases {
            let text = EditImageCanvasEntity.Text(string: "Hi", style: .filled, font: font, alignment: .center, color: .white, fontSize: 0.1, width: 0.5)
            let entity = EditImageCanvasEntity(id: 7, content: .text(text), position: CGPoint(x: 40, y: 30), referenceSize: CGSize(width: 80, height: 60))
            session.updateState(false) { state in
                state.entities = [entity]
                state.selectedEntityId = 7
            }
            view.updateNow()
            let button = try XCTUnwrap(view.element(id: "text-font"), font.title)
            var label: Element?
            button.forEachDescendant { if $0.kind == .text, label == nil { label = $0 } }
            let width = view.rect(of: try XCTUnwrap(label, font.title)).width
            func lineWidth(_ face: LoomFont) -> CGFloat {
                CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: font.title, attributes: [.font: face])), nil, nil, nil))
            }
            let legacy = lineWidth(font.font(size: 15))
            let system = lineWidth(.systemFont(ofSize: 15, weight: .semibold))
            XCTAssertEqual(width, ceil(legacy), font.title)
            if ceil(legacy) != ceil(system) {
                XCTAssertNotEqual(width, ceil(system), font.title)
            }
        }
    }

    func testEyedropperPublishesThePointerPixelForTheLoupe() throws {
        let context = try bitmap(80, 60)
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 80, height: 60))
        let image = try XCTUnwrap(context.makeImage())
        let session = canvasFixture(image, [])
        session.openEyedropperFromPicker()
        XCTAssertEqual(record(session.stateValue())?["eyedropper"], .null)
        let frame = session.canvas.contentFrame
        let point = CGPoint(x: frame.minX + frame.width * 0.25 + 0.5, y: frame.minY + frame.height * 0.75)
        session.hoverEyedropper(hovering: true, at: point)
        let loupe = try XCTUnwrap(record(record(session.stateValue())?["eyedropper"]))
        let width = try XCTUnwrap(loupe["w"]?.asInt)
        let height = try XCTUnwrap(loupe["h"]?.asInt)
        XCTAssertEqual(number(loupe["x"]), point.x)
        XCTAssertEqual(number(loupe["y"]), point.y)
        XCTAssertEqual(loupe["cellX"], .int(Int((point.x - frame.minX) / frame.width * CGFloat(width))))
        XCTAssertEqual(loupe["cellY"], .int(Int((point.y - frame.minY) / frame.height * CGFloat(height))))
        XCTAssertEqual(loupe["color"], .string("#FF0000"))
        let name = try XCTUnwrap(loupe["image"]?.asString)
        XCTAssertTrue(name.hasPrefix("canvas:snapshot:"))
        session.hoverEyedropper(hovering: true, at: CGPoint(x: frame.minX - 1, y: frame.minY))
        XCTAssertEqual(record(session.stateValue())?["eyedropper"], .null)
        session.hoverEyedropper(hovering: true, at: point)
        session.hoverEyedropper(hovering: false, at: point)
        XCTAssertEqual(record(session.stateValue())?["eyedropper"], .null)
        session.hideEyedropper()
        XCTAssertEqual(record(session.stateValue())?["eyedropper"], .null)
    }

    func testEyedropperPicksThePixelUnderThePointer() throws {
        let context = try bitmap(80, 60)
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 80, height: 60))
        let image = try XCTUnwrap(context.makeImage())
        let session = canvasFixture(image, [])
        let frame = session.canvas.contentFrame
        session.openEyedropperFromPicker()
        session.pickEyedropper(at: CGPoint(x: frame.minX - 1, y: frame.midY))
        XCTAssertEqual(record(session.stateValue())?["eyedropperOpen"], .bool(false))
        XCTAssertNotEqual(record(session.stateValue())?["currentColor"], .string("#0000FF"))
        session.openEyedropperFromPicker()
        session.pickEyedropper(at: CGPoint(x: frame.midX, y: frame.midY))
        XCTAssertEqual(record(session.stateValue())?["eyedropperOpen"], .bool(false))
        XCTAssertEqual(record(session.stateValue())?["currentColor"], .string("#0000FF"))
    }

}
