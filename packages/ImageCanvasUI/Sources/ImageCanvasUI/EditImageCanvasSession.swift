import Cocoa
import ColorPalette
import ImageDecodeXPC
import InputDataUI
import Strings
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import LottiePlayer
import TelegramTheme
import OnDeviceSpeech
import LoomAppKit; import Colors; import ColorEquality; import FoundationUtils

private protocol EditImageCanvasLoomNamed: RawRepresentable where RawValue == Int {
    static var loomNames: [String] { get }
}

private extension EditImageCanvasLoomNamed {
    init?(loomName: Value?) {
        guard let index = loomName?.asString.flatMap(Self.loomNames.firstIndex(of:)) else { return nil }
        self.init(rawValue: index)
    }

    var loomName: String { Self.loomNames[rawValue] }
}

extension EditImageCanvasTool: EditImageCanvasLoomNamed { fileprivate static var loomNames: [String] { ["pen", "arrow", "marker", "neon", "blur", "eraser"] } }
extension EditImageCanvasEntity.TextStyle: EditImageCanvasLoomNamed { fileprivate static var loomNames: [String] { ["regular", "filled", "semi"] } }
extension EditImageCanvasEntity.TextAlignment: EditImageCanvasLoomNamed { fileprivate static var loomNames: [String] { ["left", "center", "right"] } }
extension EditImageCanvasEntity.DrawType: EditImageCanvasLoomNamed { fileprivate static var loomNames: [String] { ["fill", "stroke"] } }
extension EditImageCanvasEntity.VectorType: EditImageCanvasLoomNamed { fileprivate static var loomNames: [String] { ["oneSidedArrow", "twoSidedArrow", "line"] } }

private extension EditImageCanvasHandle {
    var loomKind: String {
        switch self {
        case .scaleRotate: return "scale"
        case .resize: return "resize"
        case .tail: return "tail"
        case .vectorStart: return "start"
        case .vectorEnd: return "end"
        case .vectorMid: return "mid"
        }
    }
}

private extension EditImageCanvasEntity.Content {
    var loomKind: String {
        switch self {
        case .shape: return "shape"
        case .bubble: return "bubble"
        case .vector: return "vector"
        case .sticker: return "sticker"
        case .reaction: return "reaction"
        case .text: return "text"
        case .location: return "location"
        case .link: return "link"
        case .weather: return "weather"
        }
    }
}

private func parseCanvasHexColor(_ hex: String) -> EditImageCanvasColor? {
    let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
    guard cleaned.count == 6 || cleaned.count == 8, let value = UInt64(cleaned, radix: 16) else {
        return nil
    }
    if cleaned.count == 6 {
        return EditImageCanvasColor(rgb: UInt32(value))
    }
    let rgb = UInt32((value >> 8) & 0xffffff)
    let alpha = CGFloat(value & 0xff) / 255.0
    return EditImageCanvasColor(rgb: rgb, alpha: alpha)
}

private final class EditImageCanvasImageCache {
    static let shared = EditImageCanvasImageCache()

    private var snapshots: [String: CGImage] = [:]
    private var snapshotGeneration = 0

    func register(snapshot: CGImage) -> String {
        snapshotGeneration += 1
        let name = "canvas:snapshot:\(snapshotGeneration)"
        snapshots[name] = snapshot
        return name
    }

    func unregister(snapshot name: String) {
        snapshots.removeValue(forKey: name)
    }

    func image(named name: String) -> CGImage? {
        snapshots[name]
    }
}

final class EditImageCanvasSession {
    let image: CGImage
    let canvas: EditImageCanvasArea
    let options: EditImageCanvasOptions
    private let context: (any AccountContextProtocol)?
    private let initialTouches: [EditImageDrawTouch]
    private let initialEntities: [EditImageCanvasEntity]
    private let updatedImage: ([EditImageDrawTouch], [EditImageCanvasEntity]) -> Void
    private let closeHandler: () -> Void
    private let persistToolSettings: Bool

    var state: EditImageCanvasState
    private var originalTextEntity: EditImageCanvasEntity?
    private var isContinuousChange = false
    private var isClosing = false
    private var isExporting = false
    private var didCallCloseHandler = false
    private var didHandleAppear = false
    private var colorPickerOpen = false
    private var eyedropperOpen = false
    private var sizePreviewDiameter: CGFloat = 0
    private var eyedropper: EditImageCanvasEyedropperSampler? {
        didSet {
            if let name = eyedropperSnapshotName {
                EditImageCanvasImageCache.shared.unregister(snapshot: name)
            }
            eyedropperSnapshotName = eyedropper.map { EditImageCanvasImageCache.shared.register(snapshot: $0.snapshot) }
            eyedropperHover = nil
        }
    }
    private var eyedropperSnapshotName: String?
    private var eyedropperHover: EditImageCanvasEyedropperHover?

    private let exportDisposable = MetaDisposable()
    private let cutoutDisposable = MetaDisposable()
    private let stickerDragPlayerDisposable = MetaDisposable()

    private var reactionPicker: LoomPopoverHandle?
    private var reactionPickerEntityId: Int64?

    private var stickerDragView: LoomPresentationHost?
    private var stickerDragAnimator: EditImageCanvasStickerAnimator?
    private var stickerDragPlayer: LottiePlayerView?
    private var stickerDragImageSize: CGSize?
    private var isStickerDragCancelled = false

    private let keyHandlerOwner = NSObject()
    private weak var loomView: LoomView?
    private weak var attachedWindow: Window?

    var stateUpdater: ((Value) -> Void)?
    private var viewportSize: CGSize

    private lazy var stickerPicker: EditImageCanvasStickerPicker? = {
        guard let context = self.context else {
            return nil
        }
        let picker = AppActions.perform(.imageCanvasMakeStickerPicker, context, options.embeddedInStory) ?? nil
        picker?.visibilityChanged = { [weak self] isShown in
            if !isShown, Platform.current.input.pressedMouseButtons & 1 != 0 {
                self?.cancelStickerDrag()
            }
            self?.updateState(false, { state in
                state.isStickerPickerShown = isShown
            })
        }
        return picker
    }()

    init(
        image: CGImage,
        actions: [EditImageDrawTouch],
        entities: [EditImageCanvasEntity],
        context: (any AccountContextProtocol)?,
        updatedImage: @escaping ([EditImageDrawTouch], [EditImageCanvasEntity]) -> Void,
        closeHandler: @escaping () -> Void,
        options: EditImageCanvasOptions,
        initialToolSettings: (tools: [EditImageCanvasTool: EditImageCanvasToolState], selected: EditImageCanvasTool)? = nil,
        persistToolSettings: Bool = true,
        initialViewportSize: CGSize = NSMakeSize(720, 600)
    ) {
        let settings = initialToolSettings ?? EditImageCanvasToolSettings.load()
        self.image = image
        self.state = EditImageCanvasState(tool: settings.selected, tools: settings.tools, touches: actions, entities: entities)
        self.context = context
        self.initialTouches = actions
        self.initialEntities = entities
        self.updatedImage = updatedImage
        self.closeHandler = closeHandler
        self.options = options
        self.persistToolSettings = persistToolSettings
        self.viewportSize = initialViewportSize
        self.canvas = EditImageCanvasArea(size: initialViewportSize, image: image)

        canvas.session = self
        if state.tool == .blur || state.touches.contains(where: { $0.action == .blur || $0.action == .blurAll }) {
            ensureBlurImage()
        }
        canvas.update(state: state)
    }

    deinit {
        cleanup()
    }

    func beginGestureEdit() {
        pushUndo()
        publishState()
    }

    func commitStroke(_ touch: EditImageDrawTouch) {
        updateState(true) { $0.touches.append(touch) }
    }

    func updateEditorText(_ string: String) {
        guard let id = state.editingEntityId else { return }
        updateState(false) { state in
            state.updateEntity(id) { entity in
                entity.updateText { $0.string = string }
            }
        }
    }

    func perform(_ command: Value) {
        guard case let .list(values) = command, let name = values.first?.asString else { return }
        let args = Array(values.dropFirst())
        switch name {
        case "pointer":
            if args.count == 3, let x = args[1].asDouble, let y = args[2].asDouble { canvas.pointer(args[0].text, at: CGPoint(x: x, y: y)) }
        case "pinch":
            guard args.count == 4, let scale = args[0].asDouble, let x = args[1].asDouble, let y = args[2].asDouble else { return }
            canvas.magnify(CGFloat(scale), at: CGPoint(x: x, y: y), ended: args[3].isTruthy)
        case "twist":
            if args.count == 2, let angle = args[0].asDouble { canvas.rotate(CGFloat(angle), ended: args[1].isTruthy) }
        case "pan":
            if args.count == 2, let x = args[0].asDouble, let y = args[1].asDouble { canvas.scroll(CGFloat(x), CGFloat(y)) }
        case "dropImage":
            if let board = args.first?.asString { canvas.drop(pasteboard: board) }
        case "resized":
            guard let size = loomView?.bounds.size, size.width > 1, size.height > 1, size != viewportSize else { return }
            viewportSize = size
            publishState()
        case "didAppear": handleAppear()
        case "showColorPicker": showColorPicker()
        case "hideColorPicker": hideColorPicker()
        case "hideEyedropper": hideEyedropper()
        case "openEyedropper": openEyedropperFromPicker()
        case "modeDraw": modeDraw()
        case "addText": addText()
        case "clearAll": clearAll()
        case "flip": flipSelected()
        case "zoomOut": zoomOut()
        case "deselectEntity": deselectEntity()
        case "deleteSelected": deleteSelected()
        case "pasteImage": pasteImage()
        case "finishCancel": finishCancel()
        case "hoverEyedropper":
            guard args.count >= 3, let x = args[1].asDouble, let y = args[2].asDouble else { return }
            self.hoverEyedropper(hovering: args[0].isTruthy, at: NSPoint(x: x, y: y))
        case "pickEyedropper":
            guard args.count >= 2, let x = args[0].asDouble, let y = args[1].asDouble else { return }
            self.pickEyedropper(at: NSPoint(x: x, y: y))
        case "selectTool":
            guard let tool = EditImageCanvasTool(loomName: args.first) else { return }
            self.modeDraw(selecting: tool)
        case "updateSize":
            guard let value = args.first?.asDouble else { return }
            let final = args.count > 1 && args[1].isTruthy
            self.updateSize(CGFloat(value), final: final)
        case "previewSize":
            let value = args.first?.asDouble.map { CGFloat($0) }
            self.previewSize(value)
        case "selectColor":
            guard let hex = args.first?.asString, let color = parseCanvasHexColor(hex) else { return }
            let final = args.count > 1 && args[1].isTruthy
            self.selectColor(color, final: final)
        case "setColor":
            let components = args.prefix(4).compactMap { $0.asDouble.map { CGFloat($0) } }
            guard components.count == 4 else { return }
            self.selectColor(EditImageCanvasColor(red: components[0], green: components[1], blue: components[2], alpha: components[3]), final: false)
        case "setPickerSegment":
            UserDefaults.standard.set(max(0, min(2, args.first?.asInt ?? 0)), forKey: "editImageCanvasColorPickerSegment")
            self.publishState()
        case "menu":
            guard args.count >= 2 else { return }
            self.openMenu(handler: args[0].text, anchorId: args[1].text)
        case "entityAction":
            guard args.count >= 2, let id = Int64(args[0].text) else { return }
            self.entityAction(id, action: args[1].text)
        case "addShape":
            if case let .record(spec)? = args.first { self.addShape(spec) }
        case "showStickers":
            guard let anchor = args.first?.asString, !anchor.isEmpty else { return }
            self.showStickers(anchorId: anchor)
        case "endTextEditing":
            self.finishTextEditing(commit: args.first?.isTruthy ?? true)
        case "setDrawType":
            guard let drawType = EditImageCanvasEntity.DrawType(loomName: args.first) else { return }
            self.updateSelectedContent { content in
                if case var .shape(shape) = content { shape.drawType = drawType; content = .shape(shape) }
                if case var .bubble(bubble) = content { bubble.drawType = drawType; content = .bubble(bubble) }
            }
        case "setVectorType":
            guard let type = EditImageCanvasEntity.VectorType(loomName: args.first), case var .vector(vector)? = self.state.selectedEntity?.content else { return }
            vector.type = type
            self.updateSelectedContent { $0 = .vector(vector) }
        case "setTextStyle":
            if let style = EditImageCanvasEntity.TextStyle(loomName: args.first) { self.updateSelectedText { $0.style = style } }
        case "setTextAlignment":
            if let alignment = EditImageCanvasEntity.TextAlignment(loomName: args.first) { self.updateSelectedText { $0.alignment = alignment } }
        case "setTextFont":
            guard let raw = args.first?.asInt, let font = EditImageCanvasEntity.TextFont(rawValue: raw) else { return }
            self.updateSelectedText { text in
                text.font = font
            }
        case "undo":
            self.restoreHistory(from: \.undo, to: \.redo)
        case "redo":
            self.restoreHistory(from: \.redo, to: \.undo)
        case "commitDone":
            let event = args.first?.text ?? ""
            self.commitDone { [weak self] ok in
                if !event.isEmpty {
                    _ = self?.loomView?.handle(event, [.bool(ok)])
                }
            }
        case "prepareCancel":
            let event = args.first?.text ?? ""
            self.prepareCancel { [weak self] hasChanges in
                if !event.isEmpty {
                    _ = self?.loomView?.handle(event, [.bool(hasChanges)])
                }
            }
        default: break
        }
    }

    func connect(_ screen: LoomScreenController) {
        screen.onPublish = { [weak screen] command in
            if let view = screen?.loomView, self.loomView !== view { self.attach(view) }
            self.perform(command)
        }
    }

    func attach(_ view: LoomView) {
        stateUpdater = { [weak view] value in _ = view?.handle("canvasChanged", [value]) }

        self.loomView = view
        canvas.host = view
        canvas.attach(view.window)
        view.onWindowChange = { [weak self] change in
            if case let .attachment(window) = change { self?.canvas.attach(window) }
        }
        view.claimsHitBeforeSubviews = { [weak self] point in
            self?.chromeClaimsHit(at: point) ?? false
        }
        if view.bounds.width > 1 && view.bounds.height > 1 {
            viewportSize = view.bounds.size
        }
        stateUpdater?(stateValue())
    }

    func chromeClaimsHit(at point: CGPoint) -> Bool {
        if colorPickerOpen || eyedropperOpen {
            return true
        }
        guard let loomView else { return false }
        let chromeIds = ["top-bar", "tools-row", "text-settings-row", "color-row", "mode-row", "size-slider"]
        for id in chromeIds {
            if let element = loomView.element(id: id), loomView.rect(of: element).contains(point) {
                return true
            }
        }
        return false
    }

    func attachWindow(_ window: Window?) {
        if attachedWindow === window { return }
        detachWindowHandlers()
        attachedWindow = window
        guard let window else { return }

        func bind(_ keys: [KeyboardKey], modifiers: NSEvent.ModifierFlags? = nil, shortcut: String, when canHandle: @escaping () -> Bool = { true }) {
            for key in keys {
                window.set(handler: { [weak self] _ in
                    guard let self, !self.isTextInputActive, canHandle() else { return .invokeNext }
                    guard let loomView = self.loomView else { return .invoked }
                    return loomView.handleTaking("windowShortcut", [.string(shortcut)]) ? .invoked : .invokeNext
                }, with: keyHandlerOwner, for: key, priority: .modal, modifierFlags: modifiers)
            }
        }
        bind([.Z], modifiers: [.command], shortcut: "undo")
        bind([.Z], modifiers: [.command, .shift], shortcut: "redo")
        bind([.Delete, .ForwardDelete], shortcut: "delete")
        bind([.V], modifiers: [.command], shortcut: "paste") { isolatedImagePasteboardHasImage(Platform.current.pasteboard) }
        bind([.L], shortcut: "L")
        bind([.A], shortcut: "A")
        bind([.E], shortcut: "E")
    }

    private func detachWindowHandlers() {
        attachedWindow?.removeAllHandlers(for: keyHandlerOwner)
        attachedWindow = nil
    }

    private var currentWindow: Window? {
        attachedWindow ?? (canvas.window as? Window) ?? (loomView?.window as? Window) ?? context?.window
    }

    private var isTextInputActive: Bool {
        currentWindow?.firstResponder is NSText
    }

    private var hasChanges: Bool {
        let sameTouches = state.touches.count == initialTouches.count && zip(state.touches, initialTouches).allSatisfy { $0 === $1 }
        return !sameTouches || state.entities != initialEntities
    }

    func handleAppear() {
        guard !didHandleAppear else { return }
        didHandleAppear = true
        guard let tool = options.initialTool else { return }
        switch tool {
        case .text:
            addText()
        case .stickers:
            showStickers(anchorId: "mode-sticker")
        case .link:
            editStoryLink(state.entities.last(where: { $0.storyLink != nil })?.id)
        case let .storyPreview(point):
            openStoryPreview(at: point)
        }
    }

    func handleClose() {
        cleanup()
        if !isClosing {
            isClosing = true
            invokeCloseHandler()
        }
    }

    private func cleanup() {
        detachWindowHandlers()
        cancelStickerDrag()
        stickerPicker?.close()
        closeStoryReactionPicker()
        exportDisposable.set(nil)
        cutoutDisposable.set(nil)
        stickerDragPlayerDisposable.set(nil)
        stickerDragView?.removeFromSuperview()
        stickerDragView = nil
        eyedropper = nil
        if eyedropperOpen {
            eyedropperOpen = false
            Platform.current.cursor.set(.arrow)
        }
    }

    private func invokeCloseHandler() {
        guard !didCallCloseHandler else { return }
        didCallCloseHandler = true
        closeHandler()
    }

    func stateValue() -> Value {
        let state = self.state
        let storyPreviewFrame = options.storyPreviewFrame?(viewportSize) ?? .zero
        let toolsList: [Value] = EditImageCanvasTool.allCases.map { tool in
            let toolState = state.tools[tool] ?? EditImageCanvasToolSettings.defaults()[tool]!
            return .record([
                "id": .string(tool.loomName),
                "color": .string("#" + toolState.color.withAlpha(1.0).hexString),
                "size": .double(Double(toolState.size)),
            ])
        }

        let selected = state.selectedEntity
        let currentColor = state.currentColor
        var drawType = "stroke"
        var vectorType = "oneSidedArrow"
        switch selected?.content {
        case let .shape(value): drawType = value.drawType.loomName
        case let .bubble(value): drawType = value.drawType.loomName
        case let .vector(value): vectorType = value.type.loomName
        default: break
        }

        let selectedTextValue: Value = selected?.text.map { text in
            .record([
                "style": .string(text.style.loomName),
                "alignment": .string(text.alignment.loomName),
                "fontId": .int(text.font.rawValue),
            ])
        } ?? .null

        return .record([
            "tool": .string(state.tool.loomName),
            "tools": .list(toolsList),
            "selectedKind": .string(selected?.content.loomKind ?? "none"),
            "isStickerPickerShown": .bool(state.isStickerPickerShown),
            "canUndo": .bool(state.canUndo),
            "canRedo": .bool(state.canRedo),
            "canClear": .bool(state.canClear),
            "isEditingText": .bool(state.editingEntityId != nil),
            "isExporting": .bool(isExporting),
            "stickersAvailable": .bool(stickerPicker != nil),
            "isZoomed": .bool(canvas.zoom > 1),
            "zoom": .double(Double(canvas.zoom)),
            "imageWidth": .double(Double(image.size.width)),
            "drawType": .string(drawType),
            "vectorType": .string(vectorType),
            "currentColor": .string("#" + currentColor.hexString),
            "currentColorAlpha": .double(Double(currentColor.alpha)),
            "currentRGBA": .list([currentColor.red, currentColor.green, currentColor.blue, currentColor.alpha].map { .double(Double($0)) }),
            "pickerSegment": .int(UserDefaults.standard.integer(forKey: "editImageCanvasColorPickerSegment")),
            "size": state.currentSizeValue.map { .double(Double($0)) } ?? .null,
            "sizePreviewDiameter": .double(Double(sizePreviewDiameter)),
            "selectedText": selectedTextValue,
            "colorPickerOpen": .bool(colorPickerOpen),
            "eyedropperOpen": .bool(eyedropperOpen),
            "embeddedInStory": .bool(options.embeddedInStory),
            "viewportWidth": .double(Double(viewportSize.width)),
            "viewportHeight": .double(Double(viewportSize.height)),
            "storyCanvasX": .double(Double(storyPreviewFrame.minX)),
            "storyCanvasY": .double(Double(storyPreviewFrame.minY)),
            "storyCanvasWidth": .double(Double(storyPreviewFrame.width)),
            "storyCanvasHeight": .double(Double(storyPreviewFrame.height)),
            "selection": selectionValue(),
            "eyedropper": eyedropperValue(),
        ])
    }

    private func eyedropperValue() -> Value {
        guard eyedropperOpen, let hover = eyedropperHover, let snapshot = eyedropper?.snapshot, let name = eyedropperSnapshotName else {
            return .null
        }
        return .record([
            "x": .double(Double(hover.location.x)),
            "y": .double(Double(hover.location.y)),
            "cellX": .int(hover.x),
            "cellY": .int(hover.y),
            "color": .string("#" + hover.color.hexString),
            "image": .string(name),
            "w": .int(snapshot.width),
            "h": .int(snapshot.height),
        ])
    }

    func hoverEyedropper(hovering: Bool, at point: NSPoint) {
        guard eyedropperOpen, let eyedropper else { return }
        let hover = hovering ? eyedropper.hover(at: point) : nil
        guard hover != nil || eyedropperHover != nil else { return }
        eyedropperHover = hover
        publishState()
    }

    func pickEyedropper(at point: NSPoint) {
        guard eyedropperOpen, let eyedropper else { return }
        finishEyedropper(color: eyedropper.hover(at: point)?.color)
    }

    private func selectionValue() -> Value {
        guard let selection = canvas.selection else {
            return .null
        }
        let frame = canvas.contentFrame
        var record: [String: Value] = [
            "frame": .list([frame.minX, frame.minY, frame.width, frame.height].map { .double(Double($0)) }),
            "snapX": .bool(canvas.snapX),
            "snapY": .bool(canvas.snapY),
            "handles": .list(selection.handles().map { handle, point in
                .list([.double(Double(point.x)), .double(Double(point.y)), .string(handle.loomKind)])
            }),
            "guide": canvas.rotationGuide.map { angle in
                let center = selection.toCanvas(selection.entity.position)
                return .list([.double(Double(center.x)), .double(Double(center.y)), .double(Double(angle))])
            } ?? .null,
        ]
        if let outline = selection.outline {
            record["outline"] = .record([
                "shape": .string(outline.shape),
                "x": .double(Double(outline.center.x)),
                "y": .double(Double(outline.center.y)),
                "w": .double(Double(outline.size.width)),
                "h": .double(Double(outline.size.height)),
                "rotation": .double(Double(selection.entity.rotation)),
            ])
        }
        return .record(record)
    }

    func publishState() {
        canvas.update(state: state)
        stateUpdater?(stateValue())
    }

    private var historySnapshot: EditImageCanvasSnapshot {
        guard let id = state.editingEntityId else { return state.snapshot }
        var committed = state
        if let originalTextEntity {
            committed.updateEntity(id) { $0 = originalTextEntity }
        } else {
            committed.entities.removeAll { $0.id == id }
        }
        return committed.snapshot
    }

    private func pushUndo() {
        state.undo.append(historySnapshot)
        if state.undo.count > 100 {
            state.undo.removeFirst(state.undo.count - 100)
        }
        state.redo.removeAll()
    }

    func updateState(_ undoable: Bool, _ f: (inout EditImageCanvasState) -> Void) {
        if undoable {
            pushUndo()
        }
        f(&state)
        if let id = state.selectedEntityId, state.entity(id) == nil {
            state.selectedEntityId = nil
        }
        if let id = reactionPickerEntityId, state.selectedEntityId != id {
            closeStoryReactionPicker()
        }
        publishState()
    }

    private func updateContinuously(final: Bool, _ f: (inout EditImageCanvasState) -> Void) {
        updateState(!isContinuousChange && state.editingEntityId == nil, f)
        isContinuousChange = !final
    }

    private func saveToolSettings() {
        guard persistToolSettings else { return }
        EditImageCanvasToolSettings.save(state.tools, selected: state.tool)
    }

    private func ensureBlurImage() {
        if canvas.drawView.blurImage == nil {
            canvas.drawView.blurImage = editImageCanvasBlurredImage(image)
        }
    }

    private func notify(_ key: String) {
        _ = loomView?.handle("notice", [.string(key)])
    }

    func modeDraw(selecting tool: EditImageCanvasTool? = nil) {
        stickerPicker?.close()
        finishTextEditing(commit: true)
        if tool == .blur { ensureBlurImage() }
        updateState(false) { state in
            if let tool { state.tool = tool }
            state.selectedEntityId = nil
        }
        if tool != nil { saveToolSettings() }
    }

    func updateSize(_ value: CGFloat, final: Bool) {
        let clamped = max(0, min(1, value))
        if let entity = state.selectedEntity {
            updateContinuously(final: final, { state in
                state.updateEntity(entity.id, { entity in
                    entity.setSizeValue(clamped)
                })
            })
        } else {
            updateState(false, { state in
                state.tools[state.tool]?.size = clamped
            })
            if final {
                saveToolSettings()
            }
        }
    }

    func previewSize(_ value: CGFloat?) {
        let next: CGFloat
        if let value, state.selectedEntity == nil {
            let diameter = EditImageCanvasMetrics.strokeWidth(tool: state.tool, size: value / canvas.zoom, canvasSize: image.size) * canvas.viewScale
            next = max(4, diameter)
        } else {
            next = 0
        }
        guard next != sizePreviewDiameter else { return }
        sizePreviewDiameter = next
        publishState()
    }

    func selectColor(_ color: EditImageCanvasColor, final: Bool) {
        if let entity = state.selectedEntity, entity.color != nil {
            updateContinuously(final: final, { state in
                state.updateEntity(entity.id, { entity in
                    entity.setColor(color)
                })
            })
        } else {
            updateState(false, { state in
                state.selectedEntityId = nil
                if !state.tool.hasColor {
                    state.tool = .pen
                }
                state.tools[state.tool]?.color = color
            })
            if final {
                saveToolSettings()
            }
        }
    }

    func showColorPicker() {
        isContinuousChange = false
        colorPickerOpen = true
        publishState()
    }

    func hideColorPicker() {
        guard colorPickerOpen else { return }
        colorPickerOpen = false
        publishState()
    }

    func openEyedropperFromPicker() {
        colorPickerOpen = false
        isContinuousChange = false
        guard let snapshot = canvas.makeSnapshot(image: image, state: state) else {
            publishState()
            return
        }
        eyedropper = EditImageCanvasEyedropperSampler(snapshot: snapshot, contentRect: canvas.contentFrame)
        eyedropperOpen = true
        publishState()
    }

    func finishEyedropper(color: EditImageCanvasColor?) {
        let alpha = state.currentColor.alpha
        hideEyedropper()
        if let color {
            selectColor(color.withAlpha(alpha), final: true)
        }
    }

    func hideEyedropper() {
        guard eyedropperOpen else { return }
        eyedropperOpen = false
        eyedropper = nil
        Platform.current.cursor.set(.arrow)
        publishState()
    }

    func restoreHistory(
        from source: WritableKeyPath<EditImageCanvasState, [EditImageCanvasSnapshot]>,
        to destination: WritableKeyPath<EditImageCanvasState, [EditImageCanvasSnapshot]>
    ) {
        guard state.editingEntityId == nil, let last = state[keyPath: source].popLast() else {
            Platform.current.sounds.beep()
            return
        }
        state[keyPath: destination].append(state.snapshot)
        if last.touches.contains(where: { $0.action == .blur || $0.action == .blurAll }) {
            ensureBlurImage()
        }
        updateState(false) { state in
            state.touches = last.touches
            state.entities = last.entities
        }
    }

    func clearAll() {
        guard state.canClear else { return }
        updateState(true, { state in
            state.touches = []
            state.entities = []
            state.selectedEntityId = nil
        })
    }

    func updateSelectedContent(_ f: (inout EditImageCanvasEntity.Content) -> Void) {
        guard let entity = state.selectedEntity else { return }
        updateState(true) { state in state.updateEntity(entity.id) { f(&$0.content) } }
    }

    func flipSelected() {
        guard let entity = state.selectedEntity else { return }
        flipEntity(entity.id)
    }

    func flipEntity(_ id: Int64) {
        updateState(true, { state in
            state.updateEntity(id, { entity in
                switch entity.content {
                case .sticker, .reaction:
                    entity.mirrored.toggle()
                case var .bubble(bubble):
                    bubble.tailPosition.x = 1.0 - bubble.tailPosition.x
                    entity.content = .bubble(bubble)
                default:
                    break
                }
            })
        })
    }

    func zoomOut() {
        canvas.setZoom(1, anchor: nil)
    }

    func deselectEntity() {
        guard state.selectedEntityId != nil else { return }
        updateState(false, { state in
            state.selectedEntityId = nil
        })
    }

    func deleteSelected() {
        guard state.editingEntityId == nil, let id = state.selectedEntityId else { return }
        deleteEntity(id)
    }

    func deleteEntity(_ id: Int64) {
        updateState(true, { state in
            state.entities.removeAll(where: { $0.id == id })
            if state.selectedEntityId == id {
                state.selectedEntityId = nil
            }
        })
    }

    func pasteImage() {
        let pasteboard = Platform.current.pasteboard
        guard isolatedImagePasteboardHasImage(pasteboard) else { return }
        isolatedImage(pasteboard: pasteboard) { [weak self] image in
            guard let self, !self.isClosing, self.currentWindow != nil,
                  let cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            self.addSticker(cgImage, fileId: nil)
        }
    }

    private func newEntityPosition(verticalOnly: Bool) -> CGPoint {
        let reference = image.size
        var position = canvas.visibleReferenceCenter
        if state.entities.contains(where: { hypot($0.position.x - position.x, $0.position.y - position.y) < reference.width * 0.05 }) {
            position.y += reference.width * 0.1
            if !verticalOnly {
                position.x += reference.width * 0.1
            }
        }
        return position
    }

    private func addEntity(_ entity: EditImageCanvasEntity) {
        finishTextEditing(commit: true)
        updateState(true, { state in
            state.entities.append(entity)
            state.selectedEntityId = entity.id
        })
    }

    func addSticker(_ image: CGImage, fileId: Int64? = nil, animation: EditImageCanvasStickerAnimation? = nil, position: CGPoint? = nil) {
        let reference = self.image.size
        let side = EditImageCanvasReaction.size(in: reference).width
        let baseSize = image.size.aspectFitted(NSMakeSize(side, side))
        let sticker = EditImageCanvasEntity.Sticker(image: image, baseSize: baseSize, fileId: fileId, animation: animation)
        let entity = EditImageCanvasEntity(content: .sticker(sticker), position: position ?? newEntityPosition(verticalOnly: false), scale: 1.0 / canvas.zoom, referenceSize: reference)
        addEntity(entity)
    }

    private func cancelStickerDrag() {
        guard stickerDragView != nil else { return }
        isStickerDragCancelled = true
        updateStickerDrag(.ended)
    }

    private func stickerDropPosition(_ point: NSPoint) -> CGPoint? {
        guard let local = canvas.localPoint(fromWindow: point), let view = loomView, !chromeClaimsHit(at: view.convert(point, from: nil)), canvas.contentFrame.contains(local) else { return nil }
        return canvas.toReference(local)
    }

    private func updateStickerDrag(_ drag: EditImageCanvasStickerDrag) {
        switch drag {
        case let .moved(image, point):
            guard !isStickerDragCancelled, let contentView = currentWindow?.contentView else { return }
            let view: LoomPresentationHost
            if let current = stickerDragView {
                view = current
            } else {
                view = LoomPresentationHost(frame: .zero)
                view.layer?.masksToBounds = true
                contentView.addSubview(view)
                stickerDragView = view
            }
            if let image = image, stickerDragPlayer == nil, stickerDragAnimator == nil {
                view.layer?.contents = image
                stickerDragImageSize = image.size
            }
            let side = EditImageCanvasReaction.size(in: self.image.size).width * canvas.viewScale / canvas.zoom
            let size = (stickerDragImageSize ?? NSMakeSize(side, side)).aspectFitted(NSMakeSize(side, side))
            let location = contentView.convert(point, from: nil)
            view.frame = CGRect(x: location.x - size.width / 2.0, y: location.y - size.height / 2.0, width: size.width, height: size.height)
            view.layer?.opacity = stickerDropPosition(point) != nil ? 1.0 : 0.5
        case let .preview(pick):
            guard let view = stickerDragView else { return }
            view.layer?.contents = pick.image
            stickerDragImageSize = pick.image.size
            stickerDragAnimator = nil
            stickerDragPlayerDisposable.set(nil)
            stickerDragPlayer?.removeFromSuperview()
            stickerDragPlayer = nil
            guard let animation = pick.animation else { return }
            if animation.kind != .video {
                let data = animation.kind == .webm ? animation.path.data(using: .utf8) : MediaBoxContent.read(path: animation.path)
                guard let data else { return }
                let side = EditImageCanvasReaction.size(in: self.image.size).width * canvas.viewScale / canvas.zoom
                let size = pick.image.size.aspectFitted(NSMakeSize(side, side))
                let player = LottiePlayerView(frame: view.bounds)
                player.autoresizingMask = [.width, .height]
                view.addSubview(player)
                stickerDragPlayer = player
                stickerDragPlayerDisposable.set((player.state |> deliverOnMainQueue).start(next: { [weak view] state in
                    if state == .playing {
                        view?.layer?.contents = nil
                    }
                }))
                player.set(LottieAnimation(compressed: data, key: LottieAnimationEntryKey(key: .bundle("edit_canvas_drag_\(animation.path)"), size: size), type: animation.kind == .webm ? .webm : .lottie, cachePurpose: .none))
                return
            }
            let sticker = EditImageCanvasEntity.Sticker(image: pick.image, baseSize: pick.image.size, fileId: pick.fileId, animation: animation)
            let animator = EditImageCanvasStickerAnimator()
            animator.updated = { [weak view] images in
                if let image = images.values.first {
                    view?.layer?.contents = image
                }
            }
            animator.update(entities: [EditImageCanvasEntity(content: .sticker(sticker), position: .zero, referenceSize: pick.image.size)])
            animator.isActive = true
            stickerDragAnimator = animator
        case .ended:
            stickerDragAnimator = nil
            stickerDragPlayerDisposable.set(nil)
            stickerDragPlayer = nil
            stickerDragImageSize = nil
            stickerDragView?.removeFromSuperview()
            stickerDragView = nil
        case let .dropped(pick, point):
            guard !isStickerDragCancelled, !isClosing, let position = stickerDropPosition(point) else { return }
            finishTextEditing(commit: true)
            addSticker(pick.image, fileId: pick.fileId, animation: pick.animation, position: position)
            stickerPicker?.close()
        }
    }

    func showStickers(anchorId: String) {
        finishTextEditing(commit: true)
        guard let anchor = loomView?.popoverAnchor(id: anchorId) else { return }
        isStickerDragCancelled = false
        stickerPicker?.show(for: anchor, select: { [weak self] pick in
            self?.addSticker(pick.image, fileId: pick.fileId, animation: pick.animation)
        }, drag: { [weak self] drag in
            self?.updateStickerDrag(drag)
        })
    }

    func addShape(_ spec: LoomRecord) {
        let number = { (key: String) in CGFloat(spec[key]?.asDouble ?? 0) }
        let color = state.drawingColor
        let position = newEntityPosition(verticalOnly: false)
        let size = NSMakeSize(number("width"), number("height"))
        let content: EditImageCanvasEntity.Content
        switch spec["kind"]?.asString {
        case "rectangle": content = .shape(.init(type: .rectangle, drawType: .stroke, color: color, lineWidth: number("lineWidth"), size: size))
        case "ellipse": content = .shape(.init(type: .ellipse, drawType: .stroke, color: color, lineWidth: number("lineWidth"), size: size))
        case "star": content = .shape(.init(type: .star, drawType: .stroke, color: color, lineWidth: number("lineWidth"), size: size))
        case "bubble": content = .bubble(.init(drawType: .stroke, color: color, lineWidth: number("lineWidth"), size: size, tailPosition: CGPoint(x: number("tailX"), y: number("tailY"))))
        case "arrow": content = .vector(.init(type: .oneSidedArrow, color: color, lineWidth: number("lineWidth"), start: CGPoint(x: position.x - number("half"), y: position.y), end: CGPoint(x: position.x + number("half"), y: position.y), mid: CGPoint(x: 0.5, y: 0)))
        default: return
        }
        addEntity(EditImageCanvasEntity(content: content, position: position, referenceSize: image.size))
    }

    private func menuEvent(for anchor: NSView) -> NSEvent? {
        if let current = Platform.current.input.nativeEvent,
           current.window === anchor.window,
           current.type == .leftMouseDown || current.type == .leftMouseUp || current.type == .rightMouseDown {
            return current
        }
        guard let window = anchor.window else { return nil }
        let point = anchor.convert(NSPoint(x: anchor.bounds.midX, y: anchor.bounds.midY), to: nil)
        return NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

    private func menuContext() -> LoomUIContext? {
        InputDataUIHooks.shared.loomEnvironment(theme.withUpdatedColors(nightAccentPalette))?.context
    }

    private func presentMenu(_ handler: String, data: Value, event: NSEvent, anchor: NSView) {
        guard let view = loomView else { return }
        var options = LoomMenuOptions(event: event, anchor: anchor)
        options.style = LoomMenuDocument.style(nightAccentPalette)
        options.context = menuContext()
        view.withMenu(options) {
            _ = view.handle(handler, [data])
        }
    }

    func openMenu(handler: String, anchorId: String) {
        guard let anchor = loomView?.popoverAnchor(id: anchorId), let event = menuEvent(for: anchor) else { return }
        presentMenu(handler, data: .null, event: event, anchor: anchor)
    }

    private func openStoryPreview(at point: CGPoint) {
        let reference = CGPoint(x: point.x * canvas.imageSize.width, y: point.y * canvas.imageSize.height)
        if let entity = canvas.hitEntity(at: canvas.toCanvas(reference), state: state) {
            updateState(false, { $0.selectedEntityId = entity.id })
            if entity.isStoryReaction {
                openStoryReactionPicker(entity.id)
            }
        } else {
            addText()
        }
    }

    func addText() {
        stickerPicker?.close()
        finishTextEditing(commit: true)
        let reference = image.size
        let text = EditImageCanvasEntity.Text(string: "", style: .filled, font: .sanFrancisco, alignment: .center, color: .white, fontSize: 0.08, width: floor(reference.width * 0.9))
        let entity = EditImageCanvasEntity(content: .text(text), position: newEntityPosition(verticalOnly: true), scale: 1.0 / canvas.zoom, referenceSize: reference)
        updateState(false, { state in
            state.entities.append(entity)
            state.selectedEntityId = entity.id
            state.editingEntityId = entity.id
        })
    }

    func beginTextEditing(_ id: Int64) {
        guard state.editingEntityId == nil, let entity = state.entity(id), entity.isText else { return }
        originalTextEntity = entity
        updateState(false, { state in
            state.selectedEntityId = id
            state.editingEntityId = id
        })
    }

    func finishTextEditing(commit: Bool) {
        guard let id = state.editingEntityId else { return }
        if commit, let entity = state.entity(id) {
            let empty = entity.text?.string.isEmpty == true
            if (empty ? nil : entity) != originalTextEntity {
                pushUndo()
            }
            if empty {
                state.entities.removeAll { $0.id == id }
            }
        } else {
            state.entities = historySnapshot.entities
        }
        originalTextEntity = nil
        updateState(false, { state in
            state.editingEntityId = nil
            state.selectedEntityId = state.entity(id) == nil ? nil : id
        })
        currentWindow?.makeFirstResponder(nil)
    }

    func updateSelectedText(_ f: @escaping (inout EditImageCanvasEntity.Text) -> Void) {
        guard let entity = state.selectedEntity, entity.isText else { return }
        updateState(state.editingEntityId == nil) { state in
            state.updateEntity(entity.id) { $0.updateText(f) }
        }
    }

    private func editStoryLocation(_ id: Int64? = nil) {
        guard let window = currentWindow, let pickStoryLocation = options.pickStoryLocation else { return }
        var current: EditImageCanvasLocation?
        if let id, let entity = state.entity(id), case let .location(location) = entity.content {
            current = location
        }
        pickStoryLocation(window, current) { [weak self] location in
            guard let self, self.canvas.window != nil else { return }
            if let id {
                self.updateState(true, { state in
                    state.updateEntity(id) { entity in
                        var updated = location
                        if case let .location(previous) = entity.content {
                            updated.style = previous.style
                            updated.customColor = previous.customColor
                        }
                        entity.content = .location(updated)
                    }
                })
            } else {
                self.addEntity(EditImageCanvasEntity(content: .location(location), position: self.newEntityPosition(verticalOnly: true), scale: 1 / self.canvas.zoom, referenceSize: self.image.size))
            }
        }
    }

    private func canAddStoryLink() -> Bool {
        let linkCount = state.entities.filter { $0.storyLink != nil }.count
        guard linkCount >= options.maximumStoryLinks else { return true }
        notify("linkLimit")
        return false
    }

    private func editStoryLink(_ id: Int64? = nil) {
        guard let window = currentWindow, let pickStoryLink = options.pickStoryLink else { return }
        let existing = id.flatMap { state.entity($0)?.storyLink }
        guard id != nil ? existing != nil : canAddStoryLink() else { return }
        pickStoryLink(window, existing) { [weak self] link in
            guard let self, self.canvas.window != nil else { return }
            if let id, let existing {
                var updated = link
                updated.preserveAppearance(of: existing)
                self.updateState(true, { state in
                    state.updateEntity(id) { $0.content = .link(updated) }
                    state.selectedEntityId = state.entity(id)?.id
                })
            } else {
                self.addEntity(EditImageCanvasEntity(content: .link(link), position: self.newEntityPosition(verticalOnly: true), scale: 1 / self.canvas.zoom, referenceSize: self.image.size))
            }
        }
    }

    private func canAddStoryReaction() -> Bool {
        let count = state.entities.filter(\.isStoryReaction).count
        guard count >= options.maximumStoryReactions else { return true }
        notify("reactionLimit")
        return false
    }

    func openStoryReactionPicker(_ id: Int64) {
        guard let entity = state.entity(id),
              let reaction = entity.storyReaction,
              let makeStoryReactionPicker = options.makeStoryReactionPicker,
              state.selectedEntityId == id,
              let loomView, canvas.window != nil else { return }
        if reactionPickerEntityId == id, reactionPicker?.isShown == true, let content = entity.nextBadgeStyle() {
            updateState(true, { state in state.updateEntity(id) { $0.content = content } })
            return
        }
        closeStoryReactionPicker()
        let center = canvas.toCanvas(entity.position)
        let size = EditImageCanvasReaction.size(in: entity.referenceSize)
        let side = size.width * entity.scale * canvas.viewScale
        let rect = canvas.hostRect(CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side))
        guard let picker = makeStoryReactionPicker(reaction.reaction, { [weak self] newReaction in
            guard let self, self.state.selectedEntityId == id, let previous = self.state.entity(id)?.storyReaction else { return }
            var updated = newReaction
            updated.isDark = previous.isDark
            self.closeStoryReactionPicker()
            self.updateState(true, { state in state.updateEntity(id) { $0.content = .reaction(updated) } })
        }) else { return }
        reactionPickerEntityId = id
        reactionPicker = LoomPopovers.show(picker, in: loomView, rect: { rect }, isStatic: true)
    }

    private func closeStoryReactionPicker() {
        reactionPicker?.close()
        reactionPicker = nil
        reactionPickerEntityId = nil
    }

    func showEntityMenu(_ id: Int64, event: NSEvent) {
        guard let entity = state.entity(id), let view = loomView else { return }
        var cutOut = false
        if #available(macOS 14.0, *), case let .sticker(sticker) = entity.content, sticker.fileId == nil, !sticker.isCameraInset {
            TextRecognizing.prewarmSubjectLifting()
            cutOut = true
        }
        let facts: Value = .record([
            "id": .string(String(id)),
            "kind": .string(entity.content.loomKind),
            "cutOut": .bool(cutOut),
            "moveForward": .bool(state.entities.last?.id != id),
        ])
        presentMenu("entityMenu", data: facts, event: event, anchor: view)
    }

    func entityAction(_ id: Int64, action: String) {
        guard let entity = state.entity(id) else { return }
        switch action {
        case "delete":
            deleteEntity(id)
        case "edit":
            switch entity.content {
            case .text: beginTextEditing(id)
            case .location: editStoryLocation(id)
            case .link: editStoryLink(id)
            case .reaction: openStoryReactionPicker(id)
            default: break
            }
        case "flip":
            flipEntity(id)
        case "changeStyle":
            guard let content = entity.nextBadgeStyle() else { return }
            updateState(true) { state in state.updateEntity(id) { $0.content = content } }
        case "cutOut":
            if #available(macOS 14.0, *) { cutOutEntity(id) }
        case "moveForward":
            updateState(true) { state in
                if let index = state.entities.firstIndex(where: { $0.id == id }) {
                    let entity = state.entities.remove(at: index)
                    state.entities.append(entity)
                }
            }
        case "duplicate":
            if entity.storyLink != nil, !canAddStoryLink() { return }
            if entity.isStoryReaction, !canAddStoryReaction() { return }
            let copy = entity.duplicate()
            updateState(true) { state in
                state.entities.append(copy)
                state.selectedEntityId = copy.id
            }
        default:
            break
        }
    }

    @available(macOS 14.0, *)
    private func cutOutEntity(_ id: Int64) {
        guard let entity = state.entity(id), case let .sticker(sticker) = entity.content else { return }
        let signal = TextRecognizing.liftSubject(sticker.image, at: nil)
            |> map { subject -> CGImage? in
                subject.flatMap(editImageCanvasCutoutImage)
            }
            |> deliverOnMainQueue
        cutoutDisposable.set(signal.start(next: { [weak self] image in
            guard let self, self.state.entity(id)?.sticker?.image === sticker.image else { return }
            guard let image else {
                self.notify("subjectNotFound")
                return
            }
            self.updateState(true, { state in
                state.updateEntity(id, { entity in
                    if case var .sticker(sticker) = entity.content {
                        sticker.image = image
                        entity.content = .sticker(sticker)
                    }
                })
            })
        }))
    }

    func commitDone(completion: @escaping (Bool) -> Void) {
        guard !isClosing, !isExporting else { return }
        finishTextEditing(commit: true)
        saveToolSettings()
        let touches = state.touches.map { $0.copy() }
        let entities = state.entities
        if let exportImage = options.exportImage {
            isExporting = true
            publishState()
            exportDisposable.set(exportImage(touches, entities, { [weak self] in
                guard let self, !self.isClosing else { return false }
                return self.state.touches == touches && self.state.entities == entities
            }, { [weak self] success in
                guard let self, !self.isClosing else { return }
                self.isExporting = false
                guard success else {
                    self.publishState()
                    completion(false)
                    return
                }
                self.isClosing = true
                self.updatedImage(touches, entities)
                self.invokeCloseHandler()
                completion(true)
            }))
        } else {
            isClosing = true
            updatedImage(touches, entities)
            invokeCloseHandler()
            completion(true)
        }
    }

    func prepareCancel(completion: @escaping (Bool) -> Void) {
        guard !isClosing else { return }
        saveToolSettings()
        completion(hasChanges)
    }

    func finishCancel() {
        let cb = isClosing ? nil : options.onCancelled
        isClosing = true
        cb?()
        invokeCloseHandler()
    }
}

enum EditImageCanvasLoomLibrary {
    struct Screen {
        let configuration: LoomScreenConfiguration
        let session: EditImageCanvasSession
    }

    static func environment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
        base.derived {
            var context = base.refresh()
            context.theme.colors["accent"] = nightAccentPalette.accent.cgColor
            context.theme.colors["background"] = CGColor.clear
            let fallback = context.theme.images
            context.theme.images = { name in
                if let image = EditImageCanvasImageCache.shared.image(named: name) {
                    return image
                }
                return fallback?(name)
            }
            return context
        }
    }

    static func make(
        image: CGImage,
        actions: [EditImageDrawTouch],
        entities: [EditImageCanvasEntity],
        context: (any AccountContextProtocol)?,
        updatedImage: @escaping ([EditImageDrawTouch], [EditImageCanvasEntity]) -> Void,
        closeHandler: @escaping () -> Void,
        options: EditImageCanvasOptions,
        initialToolSettings: (tools: [EditImageCanvasTool: EditImageCanvasToolState], selected: EditImageCanvasTool)? = nil,
        persistToolSettings: Bool = true,
        fixedViewportSize: CGSize? = nil
    ) -> Screen {
        let session = EditImageCanvasSession(
            image: image,
            actions: actions,
            entities: entities,
            context: context,
            updatedImage: updatedImage,
            closeHandler: closeHandler,
            options: options,
            initialToolSettings: initialToolSettings,
            persistToolSettings: persistToolSettings,
            initialViewportSize: fixedViewportSize ?? NSMakeSize(720, 600)
        )
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomScreenModal = { screen, interactions, modalSize in
            let modal = LoomScreenModal(screen, modalInteractions: interactions, size: modalSize)
            session.connect(screen)
            screen.analyticsContext = options.analyticsContext
            modal.analyticsContext = options.analyticsContext
            return modal
        }

        var meta = fixedViewportSize.map(editorSizeMeta) ?? [:]
        if options.embeddedInStory {
            meta["presentation"] = .string("embedded")
        }
        if options.alone && !options.embeddedInStory {
            meta["backdrop"] = .string("blur")
        }

        return Screen(configuration: LoomScreenConfiguration(state: ["data": session.stateValue()], layers: { session.canvas.layer(for: $0.style.image) },
            modal: modal, meta: meta, onClose: session.handleClose), session: session)
    }
}
