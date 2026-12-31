import Foundation; import PlatformServices
import ColorPalette
import ImageDecodeXPC
import InputDataUI
import Strings
import LoomApp; import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import LottiePlayer
import TelegramTheme
import OnDeviceSpeech
import PhotoEditing
import Colors; import FoundationUtils
import TelegramRust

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

extension EditImageCanvasEntity.TextStyle: EditImageCanvasLoomNamed { fileprivate static var loomNames: [String] { ["regular", "filled", "semi"] } }
extension EditImageCanvasEntity.TextAlignment: EditImageCanvasLoomNamed { fileprivate static var loomNames: [String] { ["left", "center", "right"] } }
extension EditImageCanvasEntity.DrawType: EditImageCanvasLoomNamed { fileprivate static var loomNames: [String] { ["fill", "stroke"] } }
extension EditImageCanvasEntity.VectorType: EditImageCanvasLoomNamed { fileprivate static var loomNames: [String] { ["oneSidedArrow", "twoSidedArrow", "line"] } }

private let toolNames = ["pen", "arrow", "marker", "neon", "blur", "eraser"]
private let handleNames = ["scale", "resize", "tail", "start", "end", "mid"]
private let toolsKey = "editImageCanvasTools"
private let selectedToolKey = "editImageCanvasSelectedTool"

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

final class EditImageCanvasSession: LoomScreenLibrary {
    let image: LoomPixelImage
    let canvas: EditImageCanvasArea
    let options: EditImageCanvasOptions
    private let context: (any AccountContextProtocol)?
    private let updatedImage: ([EditImageDrawTouch], [EditImageCanvasEntity]) -> Void
    private let closeHandler: () -> Void
    private let persistToolSettings: Bool

    private(set) var state: EditImageCanvasState
    private var handle: UInt64 = 0
    private(set) var strokes: [UInt64: EditImageDrawTouch] = [:]
    private var payloads: [UInt64: EditImageCanvasEntity.Content] = [:]
    private var numbers: UInt64 = 0
    private var isStickerPickerShown = false
    private var saves = PhotoEditSession<EditImageCanvasSnapshot>()
    private var colorPickerOpen = false
    private var eyedropperOpen = false
    private var eyedropper: EditImageCanvasEyedropperSampler? {
        didSet {
            eyedropperSnapshotName = "canvas:snapshot:" + UUID().uuidString
            eyedropperHover = nil
        }
    }
    private var eyedropperSnapshotName = ""
    private var eyedropperHover: EditImageCanvasEyedropperHover?

    private let exportDisposable = MetaDisposable()
    private let cutoutDisposable = MetaDisposable()
    private let stickerDragPlayerDisposable = MetaDisposable()

    private var reactionPicker: LoomPopoverHandle?
    private var reactionPickerEntityId: Int64?

    private var stickerDragView: LoomPresentationHost?
    private var stickerDragAnimator: EditImageCanvasStickerAnimator?
    private var stickerDragPlayer: LottieLayerPlayer?
    private var stickerDragImageSize: CGSize?
    private var isStickerDragCancelled = false

    private weak var loomView: LoomView?
    private weak var attachedWindow: HandlerWindow?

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
            self?.isStickerPickerShown = isShown
            self?.publishState()
        }
        return picker
    }()

    init(
        image: LoomPixelImage,
        actions: [EditImageDrawTouch],
        entities: [EditImageCanvasEntity],
        context: (any AccountContextProtocol)?,
        updatedImage: @escaping ([EditImageDrawTouch], [EditImageCanvasEntity]) -> Void,
        closeHandler: @escaping () -> Void,
        options: EditImageCanvasOptions,
        savedTools: (states: [String: Any], tool: Int)? = nil,
        persistToolSettings: Bool = true,
        initialViewportSize: CGSize = CGSize(width: 720, height: 600)
    ) {
        self.image = image
        self.state = EditImageCanvasState(touches: actions, entities: entities)
        self.context = context
        self.updatedImage = updatedImage
        self.closeHandler = closeHandler
        self.options = options
        self.persistToolSettings = persistToolSettings
        self.viewportSize = initialViewportSize
        self.canvas = EditImageCanvasArea(image: image)

        canvas.session = self
        open(savedTools ?? (UserDefaults.settings.dictionary(forKey: toolsKey) ?? [:], UserDefaults.settings.integer(forKey: selectedToolKey)))
        canvas.resize(initialViewportSize)
        if state.page.tool == toolNames.firstIndex(of: "blur") || actions.contains(where: { $0.action == .blur || $0.action == .blurAll }) {
            ensureBlurImage()
        }
        canvas.update(state: state)
    }

    deinit {
        cleanup()
        _ = loom_bridge_free(handle)
    }

    private func open(_ saved: (states: [String: Any], tool: Int)) {
        var input = EditImageCanvasWords()
        input.add(viewportSize)
        input.add(image.size)
        input.words.append(UInt64(bitPattern: Int64(saved.tool)))
        for tool in toolNames.indices {
            let values = saved.states["\(tool)"] as? [Double]
            input.add(values?.count == 5)
            if let values, values.count == 5 { input.words += values.map { $0.bitPattern } }
        }
        input.add(options.maximumStoryLinks)
        input.add(options.maximumStoryReactions)
        input.add(state.touches.count)
        for touch in state.touches {
            input.words.append(keep(stroke: touch))
            input.add(EditImageDrawTouch.Action.allCases.firstIndex(of: touch.action) ?? 0)
        }
        input.add(state.entities.count)
        for entity in state.entities {
            var payload: UInt64 = 0
            switch entity.content {
            case .sticker, .location, .link, .reaction, .weather: payload = keep(payload: entity.content)
            case .text, .shape, .bubble, .vector: break
            }
            input.add(id: entity.id)
            input.words.append(payload)
            input.add(entity.content.kind)
            input.add(entity.position)
            input.add(entity.scale, entity.rotation)
            input.add(entity.mirrored)
            input.add(entity.referenceSize)
            input.add(measured(entity))
            input.add(entity.content)
        }
        handle = telegram_canvas_session_open(0, input.words, input.words.count * 8).object ?? 0
    }

    private func keep(stroke: EditImageDrawTouch) -> UInt64 {
        numbers += 1
        strokes[numbers] = stroke
        return numbers
    }

    private func keep(payload: EditImageCanvasEntity.Content) -> UInt64 {
        numbers += 1
        payloads[numbers] = payload
        return numbers
    }

    private func measured(_ entity: EditImageCanvasEntity) -> CGSize {
        entity.localSize { canvas.drawView.cache.boxSize(for: $0, referenceSize: $1) }
    }

    @discardableResult
    func send(_ command: EditImageCanvasCommand, _ arguments: EditImageCanvasWords = EditImageCanvasWords(),
              event: PlatformInputEvent? = nil, publish: Bool = true) -> EditImageCanvasFlags {
        let input = [command.rawValue] + arguments.words
        var output = [UInt64](repeating: 0, count: 256 + strokes.count + payloads.count)
        guard telegram_canvas_session_step(handle, input, input.count * 8, &output, output.count * 8) == TELEGRAM_RUST_DONE else { return [] }
        var answer = EditImageCanvasAnswer(words: output)
        let flags = EditImageCanvasFlags(rawValue: answer.word())
        if flags.contains(.unchanged) { return flags }
        if flags.contains(.pointOnly) {
            canvas.addPoint(answer.point())
            return flags
        }
        guard !flags.contains(.closed) else { return flags }
        let previous = state.page
        answer.page(&state.page)
        switch answer.int() {
        case 1:
            canvas.drawView.activeTouch = stroke(&answer)
        case 2:
            canvas.addPoint(answer.point())
        case 3, 4:
            canvas.drawView.activeTouch = nil
        case 5:
            _ = stroke(&answer)
            canvas.drawView.activeTouch = nil
        default:
            break
        }
        let ask = answer.int(), asked = answer.id()
        let changed = answer.int() != 0
        if changed {
            let entity = answer.entity(withString: false, payloads: payloads, current: state.entity)
            if let index = state.entities.firstIndex(where: { $0.id == entity.id }) { state.entities[index] = entity }
        }
        let released = (0 ..< answer.int()).map { _ in answer.word() }
        let listChanged = flags.contains(.listChanged) || command == .typed
        if listChanged { list() }
        for number in released {
            strokes[number] = nil
            payloads[number] = nil
        }

        if previous.frame != state.page.frame { canvas.layoutContent() }
        if previous.editingEntityId != nil, state.page.editingEntityId == nil { currentWindow?.makeFirstResponder(nil) }
        if flags.contains(.beep) { Platform.current.sounds.beep() }
        if flags.contains(.haptic) { Platform.current.haptics.perform(.alignment, performanceTime: .now) }
        if flags.contains(.needsBlur) { ensureBlurImage() }
        if flags.contains(.saveTools) { saveToolSettings() }
        if flags.contains(.linkLimit) { notify("linkLimit") }
        if flags.contains(.reactionLimit) { notify("reactionLimit") }
        if publish, listChanged || changed || previous != state.page {
            if let id = reactionPickerEntityId, state.selectedEntityId != id { closeStoryReactionPicker() }
            publishState()
        }
        switch ask {
        case 1: if let event { showEntityMenu(asked, event: event) }
        case 2: openStoryReactionPicker(asked)
        case 3:
            if let entity = state.entity(asked) {
                var size = EditImageCanvasWords()
                size.add(id: asked)
                size.add(measured(entity))
                send(.measured, size)
            }
        default: break
        }
        return flags
    }

    private func stroke(_ answer: inout EditImageCanvasAnswer) -> EditImageDrawTouch {
        let number = answer.word(), action = answer.int(), point = answer.point(), canvasSize = answer.size()
        let width = answer.number(), color = answer.color()
        let touch = EditImageDrawTouch(action: EditImageDrawTouch.Action.allCases[action], point: point, canvasSize: canvasSize, color: color.platformColor, width: width)
        strokes[number] = touch
        return touch
    }

    func list() {
        var output = [UInt64](repeating: 0, count: 256)
        let none: [UInt64] = []
        while telegram_canvas_session_list(handle, none, 0, &output, output.count * 8) == TELEGRAM_RUST_DONE {
            guard output[0] <= UInt64(output.count) else {
                output = [UInt64](repeating: 0, count: Int(output[0]))
                continue
            }
            var answer = EditImageCanvasAnswer(words: output)
            state.touches = (0 ..< answer.int()).compactMap { _ -> EditImageDrawTouch? in
                let number = answer.word()
                _ = answer.word()
                return strokes[number]
            }
            state.entities = (0 ..< answer.int()).map { _ in answer.entity(withString: true, payloads: payloads, current: state.entity) }
            return
        }
    }

    func nextNumber() -> UInt64 {
        numbers += 1
        return numbers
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
            if let board = args.first?.asString { addImage(from: Platform.current.pasteboard(named: board)) }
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
        case "clearAll": send(.clear)
        case "flip": send(.flipSelected)
        case "zoomOut": send(.zoomOut)
        case "deselectEntity": send(.deselect)
        case "deleteSelected": send(.deleteSelected)
        case "pasteImage": addImage(from: Platform.current.pasteboard)
        case "finishCancel": finishCancel()
        case "hoverEyedropper":
            guard args.count >= 3, let x = args[1].asDouble, let y = args[2].asDouble else { return }
            self.hoverEyedropper(hovering: args[0].isTruthy, at: CGPoint(x: x, y: y))
        case "pickEyedropper":
            guard args.count >= 2, let x = args[0].asDouble, let y = args[1].asDouble else { return }
            self.pickEyedropper(at: CGPoint(x: x, y: y))
        case "selectTool":
            guard let tool = args.first?.asString.flatMap(toolNames.firstIndex(of:)) else { return }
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
            UserDefaults.settings.set(max(0, min(2, args.first?.asInt ?? 0)), forKey: "editImageCanvasColorPickerSegment")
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
            if let drawType = EditImageCanvasEntity.DrawType(loomName: args.first) { send(.drawType, drawType.rawValue) }
        case "setVectorType":
            if let type = EditImageCanvasEntity.VectorType(loomName: args.first) { send(.vectorType, type.rawValue) }
        case "setTextStyle":
            if let style = EditImageCanvasEntity.TextStyle(loomName: args.first) { send(.textStyle, style.rawValue) }
        case "setTextAlignment":
            if let alignment = EditImageCanvasEntity.TextAlignment(loomName: args.first) { send(.textAlignment, alignment.rawValue) }
        case "setTextFont":
            if let font = args.first?.asInt.flatMap(EditImageCanvasEntity.TextFont.init) { send(.textFont, font.rawValue) }
        case "undo":
            send(.undo)
        case "redo":
            send(.redo)
        case "commitDone", "prepareCancel":
            let event = args.first?.text ?? ""
            (name == "commitDone" ? commitDone : prepareCancel) { [weak self] answer in
                if !event.isEmpty {
                    _ = self?.loomView?.handle(event, [.bool(answer)])
                }
            }
        default: break
        }
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["data"] = stateValue()
        screen.layers = { [canvas] in canvas.layer(for: $0.style.image) }
        screen.images = LoomClosureImageSource(prefix: "canvas:snapshot:") { [weak self] name in
            name == self?.eyedropperSnapshotName ? self?.eyedropper?.snapshot : nil
        }
    }

    func attach(_ screen: LoomScreenController) {
        if options.embeddedInStory { screen.isEmbeddedPage = true }
        screen.onPublish = { [weak screen] command in
            if let view = screen?.loomView, self.loomView !== view { self.attach(view) }
            self.perform(command)
        }
    }

    func attach(_ view: LoomView) {
        stateUpdater = { [weak view] value in _ = view?.handle("canvasChanged", [value]) }

        self.loomView = view
        canvas.host = view
        attachWindow(view.window as? HandlerWindow)
        view.onWindowChange = { [weak self] change in
            if case let .attachment(window) = change { self?.attachWindow(window as? HandlerWindow) }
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

    func attachWindow(_ window: HandlerWindow?) {
        if attachedWindow === window { return }
        detachWindowHandlers()
        attachedWindow = window
        guard let window else { return }

        func bind(_ keys: [KeyboardKey], modifiers: PlatformModifierFlags? = nil, shortcut: String, when canHandle: @escaping () -> Bool = { true }) {
            for key in keys {
                window.set(key, modifiers, with: self, priority: .modal) { [weak self] _ in
                    guard let self, self.currentWindow?.hasTextResponder != true, self.loomView?.isHiddenOrHasHiddenAncestor != true, canHandle() else { return .invokeNext }
                    guard let loomView = self.loomView else { return .invoked }
                    return loomView.handleTaking("windowShortcut", [.string(shortcut)]) ? .invoked : .invokeNext
                }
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
        attachedWindow?.removeAllHandlers(for: self)
        attachedWindow = nil
    }

    private var currentWindow: HandlerWindow? {
        attachedWindow ?? (canvas.window as? HandlerWindow) ?? (loomView?.window as? HandlerWindow) ?? context?.window
    }

    func handleAppear() {
        if let point = options.storyPreviewPoint {
            openStoryPreview(at: point)
            return
        }
        switch options.initialTool {
        case "text":
            addText()
        case "stickers":
            showStickers(anchorId: "mode-sticker")
        case "link":
            editStoryLink(state.entities.last(where: { $0.storyLink != nil })?.id)
        case "location":
            editStoryLocation()
        case "reaction":
            addStoryReaction()
        default:
            break
        }
    }

    func close() {
        cleanup()
        if saves.close() { closeHandler() }
    }

    private func cleanup() {
        detachWindowHandlers()
        cancelStickerDrag()
        stickerPicker?.close()
        closeStoryReactionPicker()
        exportDisposable.set(nil)
        cutoutDisposable.set(nil)
        eyedropper = nil
        if eyedropperOpen {
            eyedropperOpen = false
            Platform.current.cursor.set(.arrow)
        }
    }

    func stateValue() -> Value {
        let state = self.state
        let storyPreviewFrame = options.storyPreviewFrame?(viewportSize) ?? .zero
        let page = state.page
        let toolsList: [Value] = zip(toolNames, page.tools).map { name, tool in
            .record([
                "id": .string(name),
                "color": .string("#" + tool.color.withAlpha(1.0).hexString),
                "size": .double(Double(tool.size)),
            ])
        }

        let selected = state.selectedEntity
        let currentColor = page.color
        let drawType = EditImageCanvasEntity.DrawType(rawValue: page.drawType) ?? .stroke
        let vectorType = EditImageCanvasEntity.VectorType(rawValue: page.vectorType) ?? .oneSidedArrow

        let selectedTextValue: Value = selected?.text.map { text in
            .record([
                "style": .string(text.style.loomName),
                "alignment": .string(text.alignment.loomName),
                "fontId": .int(text.font.drawn.rawValue),
                "fontName": text.font.drawn == .sanFrancisco ? .null : text.font.font(size: 15).drawnName.map(Value.string) ?? .null,
                "fonts": .list(EditImageCanvasEntity.TextFont.offered.map { .int($0.rawValue) }),
            ])
        } ?? .null

        return .record([
            "tool": .string(toolNames[page.tool]),
            "tools": .list(toolsList),
            "selectedKind": .string(selected?.content.loomKind ?? "none"),
            "isStickerPickerShown": .bool(isStickerPickerShown),
            "canUndo": .bool(page.canUndo),
            "canRedo": .bool(page.canRedo),
            "canClear": .bool(page.canClear),
            "isEditingText": .bool(state.editingEntityId != nil),
            "isExporting": .bool(saves.isSaving),
            "stickersAvailable": .bool(stickerPicker != nil),
            "isZoomed": .bool(page.zoom > 1),
            "zoom": .double(Double(page.zoom)),
            "imageWidth": .double(Double(image.size.width)),
            "drawType": .string(drawType.loomName),
            "vectorType": .string(vectorType.loomName),
            "currentColor": .string("#" + currentColor.hexString),
            "currentColorAlpha": .double(Double(currentColor.alpha)),
            "currentRGBA": .list([currentColor.red, currentColor.green, currentColor.blue, currentColor.alpha].map { .double(Double($0)) }),
            "pickerSegment": .int(UserDefaults.settings.integer(forKey: "editImageCanvasColorPickerSegment")),
            "size": page.size.map { .double(Double($0)) } ?? .null,
            "sizePreviewDiameter": .double(Double(page.sizePreview)),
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
        guard eyedropperOpen, let hover = eyedropperHover, let snapshot = eyedropper?.snapshot else {
            return .null
        }
        return .record([
            "x": .double(Double(hover.location.x)),
            "y": .double(Double(hover.location.y)),
            "cellX": .int(hover.x),
            "cellY": .int(hover.y),
            "color": .string("#" + hover.color.hexString),
            "image": .string(eyedropperSnapshotName),
            "w": .int(snapshot.width),
            "h": .int(snapshot.height),
        ])
    }

    func hoverEyedropper(hovering: Bool, at point: CGPoint) {
        guard eyedropperOpen, let eyedropper else { return }
        let hover = hovering ? eyedropper.hover(at: point) : nil
        guard hover != nil || eyedropperHover != nil else { return }
        eyedropperHover = hover
        publishState()
    }

    func pickEyedropper(at point: CGPoint) {
        guard eyedropperOpen, let eyedropper else { return }
        finishEyedropper(color: eyedropper.hover(at: point)?.color)
    }

    private func selectionValue() -> Value {
        guard let selection = state.page.selection else {
            return .null
        }
        let frame = state.page.frame
        var record: [String: Value] = [
            "frame": .list([frame.minX, frame.minY, frame.width, frame.height].map { .double(Double($0)) }),
            "snapX": .bool(state.page.snapX),
            "snapY": .bool(state.page.snapY),
            "handles": .list(selection.handles.map { handle in
                .list([.double(Double(handle.point.x)), .double(Double(handle.point.y)), .string(handleNames[handle.kind])])
            }),
            "guide": state.page.guide.map { angle in
                .list([.double(Double(selection.center.x)), .double(Double(selection.center.y)), .double(Double(angle))])
            } ?? .null,
        ]
        if let outline = selection.outline {
            record["outline"] = .record([
                "shape": .string(outline.isEllipse ? "ellipse" : "rounded"),
                "x": .double(Double(outline.center.x)),
                "y": .double(Double(outline.center.y)),
                "w": .double(Double(outline.size.width)),
                "h": .double(Double(outline.size.height)),
                "rotation": .double(Double(outline.rotation)),
            ])
        }
        return .record(record)
    }

    func publishState() {
        canvas.update(state: state)
        stateUpdater?(stateValue())
    }

    private func saveToolSettings() {
        guard persistToolSettings, state.page.tools.count == toolNames.count else { return }
        UserDefaults.settings.set(Dictionary(uniqueKeysWithValues: state.page.tools.enumerated().map { index, tool in
            ("\(index)", [tool.color.red, tool.color.green, tool.color.blue, tool.color.alpha, tool.size].map { Double($0) })
        }), forKey: toolsKey)
        UserDefaults.settings.set(state.page.tool, forKey: selectedToolKey)
    }

    private func ensureBlurImage() {
        if canvas.drawView.blurImage == nil {
            canvas.drawView.blurImage = editImageCanvasBlurredImage(image)
        }
    }

    private func notify(_ key: String) {
        _ = loomView?.handle("notice", [.string(key)])
    }

    private func send(_ command: EditImageCanvasCommand, _ value: Int) {
        var words = EditImageCanvasWords()
        words.add(value)
        send(command, words)
    }

    private func send(_ command: EditImageCanvasCommand, id: Int64) {
        var words = EditImageCanvasWords()
        words.add(id: id)
        send(command, words)
    }

    func modeDraw(selecting tool: Int? = nil) {
        stickerPicker?.close()
        send(.tool, tool ?? toolNames.count)
    }

    func updateSize(_ value: CGFloat, final: Bool) {
        var words = EditImageCanvasWords()
        words.add(value)
        words.add(final)
        send(.size, words)
    }

    func previewSize(_ value: CGFloat?) {
        var words = EditImageCanvasWords()
        words.add(value != nil)
        words.add(value ?? 0)
        send(.previewSize, words)
    }

    func selectColor(_ color: EditImageCanvasColor, final: Bool) {
        var words = EditImageCanvasWords()
        words.add(color)
        words.add(final)
        send(.color, words)
    }

    func showColorPicker() {
        send(.endContinuous)
        colorPickerOpen = true
        publishState()
    }

    func hideColorPicker() {
        guard colorPickerOpen else { return }
        colorPickerOpen = false
        send(.endContinuous)
        publishState()
    }

    func openEyedropperFromPicker() {
        colorPickerOpen = false
        send(.endContinuous)
        guard let snapshot = canvas.makeSnapshot(image: image, state: state) else {
            publishState()
            return
        }
        eyedropper = EditImageCanvasEyedropperSampler(snapshot: snapshot, contentRect: state.page.frame)
        eyedropperOpen = true
        publishState()
    }

    func finishEyedropper(color: EditImageCanvasColor?) {
        let alpha = state.page.color.alpha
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

    private func addImage(from pasteboard: PlatformPasteboard) {
        guard isolatedImagePasteboardHasImage(pasteboard) else { return }
        isolatedImage(pasteboard: pasteboard) { [weak self] image in
            guard let self, !self.saves.isClosed, self.currentWindow != nil,
                  let image else { return }
            self.addSticker(image, fileId: nil)
        }
    }

    func addSticker(_ image: LoomPixelImage, fileId: Int64? = nil, animation: EditImageCanvasStickerAnimation? = nil, position: CGPoint? = nil) {
        var words = EditImageCanvasWords()
        words.add(id: Int64.random(in: Int64.min ... Int64.max))
        words.words.append(keep(payload: .sticker(.init(image: image, baseSize: image.size, fileId: fileId, animation: animation))))
        words.add(image.size)
        words.add(position != nil)
        words.add(position ?? .zero)
        send(.addSticker, words)
    }

    private func addBadge(_ content: EditImageCanvasEntity.Content) {
        var words = EditImageCanvasWords()
        words.add(id: Int64.random(in: Int64.min ... Int64.max))
        words.words.append(keep(payload: content))
        words.add(content.kind)
        words.add(content)
        words.add(measured(EditImageCanvasEntity(content: content, position: .zero, referenceSize: image.size)))
        send(.addBadge, words)
    }

    private func replacePayload(_ id: Int64, _ content: EditImageCanvasEntity.Content, preview: Bool = false, select: Bool = false) {
        guard let entity = state.entity(id) else { return }
        var replaced = entity
        replaced.content = content
        var words = EditImageCanvasWords()
        words.add(id: id)
        words.words.append(keep(payload: content))
        words.add(preview)
        words.add(measured(replaced))
        words.add(select)
        send(.payload, words)
    }

    private func cancelStickerDrag() {
        guard stickerDragView != nil else { return }
        isStickerDragCancelled = true
        updateStickerDrag(.ended)
    }

    private func stickerDropPosition(_ point: CGPoint) -> CGPoint? {
        guard let local = canvas.localPoint(fromWindow: point), let view = loomView, !chromeClaimsHit(at: view.convert(point, from: nil)), state.page.frame.contains(local) else { return nil }
        return local
    }

    private func updateStickerDrag(_ drag: EditImageCanvasStickerDrag) {
        switch drag {
        case let .moved(image, point):
            guard !isStickerDragCancelled, let content = currentWindow?.contentHost else { return }
            let view: LoomPresentationHost
            if let current = stickerDragView {
                view = current
            } else {
                view = LoomPresentationHost(frame: .zero)
                view.layer?.masksToBounds = true
                content.attachSlot(view, below: nil)
                stickerDragView = view
            }
            if let image = image, stickerDragPlayer == nil, stickerDragAnimator == nil {
                view.layer?.contents = image
                stickerDragImageSize = image.size
            }
            let side = EditImageCanvasReaction.size(in: self.image.size).width * state.page.scale / state.page.zoom
            let size = (stickerDragImageSize ?? CGSize(width: side, height: side)).aspectFitted(CGSize(width: side, height: side))
            let location = content.point(point, fromHost: nil)
            view.frame = CGRect(x: location.x - size.width / 2.0, y: location.y - size.height / 2.0, width: size.width, height: size.height)
            stickerDragPlayer?.resize(size)
            view.layer?.opacity = stickerDropPosition(point) != nil ? 1.0 : 0.5
        case let .preview(pick):
            guard let view = stickerDragView else { return }
            view.layer?.contents = pick.image
            stickerDragImageSize = pick.image.size
            stickerDragAnimator = nil
            stickerDragPlayerDisposable.set(nil)
            stickerDragPlayer?.layer.removeFromSuperlayer()
            stickerDragPlayer = nil
            guard let animation = pick.animation else { return }
            if animation.kind != .video {
                let data = animation.kind == .webm ? animation.path.data(using: .utf8) : animation.contents
                guard let data else { return }
                let side = EditImageCanvasReaction.size(in: self.image.size).width * state.page.scale / state.page.zoom
                let size = pick.image.size.aspectFitted(CGSize(width: side, height: side))
                let player = LottieLayerPlayer(frame: view.bounds)
                view.layer?.addSublayer(player.layer)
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
            guard !isStickerDragCancelled, !saves.isClosed, let position = stickerDropPosition(point) else { return }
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
        guard let kind = spec["kind"]?.asString.flatMap(["rectangle", "ellipse", "star", "bubble", "arrow"].firstIndex(of:)) else { return }
        var words = EditImageCanvasWords()
        words.add(id: Int64.random(in: Int64.min ... Int64.max))
        words.add(kind)
        for key in ["width", "height", "lineWidth", "tailX", "tailY", "half"] {
            words.add(CGFloat(spec[key]?.asDouble ?? 0))
        }
        send(.addShape, words)
    }

    private func menuEvent(for anchor: PlatformHost) -> PlatformInputEvent? {
        if let current = Platform.current.input.currentEvent, current.hostWindow === anchor.hostWindow, [.mouseDown, .mouseUp, .rightMouseDown].contains(current.kind) {
            return current
        }
        return anchor.centeredMenuEvent()
    }

    private func menuContext() -> LoomUIContext? {
        InputDataUIHooks.loomEnvironment(theme.withUpdatedColors(nightAccentPalette))?.context
    }

    private func presentMenu(_ handler: String, data: Value, event: PlatformInputEvent, anchor: PlatformHost) {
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
        var words = EditImageCanvasWords()
        words.add(point)
        words.add(id: Int64.random(in: Int64.min ... Int64.max))
        send(.preview, words)
    }

    func addText() {
        stickerPicker?.close()
        send(.addText, id: Int64.random(in: Int64.min ... Int64.max))
    }

    func beginTextEditing(_ id: Int64) {
        send(.editText, id: id)
    }

    func updateEditorText(_ string: String) {
        guard let entity = state.editingEntityId.flatMap(state.entity), var text = entity.text else { return }
        text.string = string
        var words = EditImageCanvasWords()
        words.add(canvas.drawView.cache.boxSize(for: text, referenceSize: entity.referenceSize))
        words.add(string)
        send(.typed, words)
    }

    func finishTextEditing(commit: Bool) {
        guard state.editingEntityId != nil else { return }
        send(.finishText, commit ? 1 : 0)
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
                self.replacePayload(id, .location(location))
            } else {
                self.addBadge(.location(location))
            }
        }
    }

    private func canAdd(reaction: Bool) -> Bool {
        var words = EditImageCanvasWords()
        words.add(reaction)
        return send(.askAdd, words).isDisjoint(with: [.linkLimit, .reactionLimit])
    }

    private func editStoryLink(_ id: Int64? = nil) {
        guard let window = currentWindow, let pickStoryLink = options.pickStoryLink else { return }
        let existing = id.flatMap { state.entity($0)?.storyLink }
        guard id != nil ? existing != nil : canAdd(reaction: false) else { return }
        pickStoryLink(window, existing) { [weak self] link in
            guard let self, self.canvas.window != nil else { return }
            if let id, existing != nil {
                self.replacePayload(id, .link(link), preview: link.visiblePreview != nil, select: true)
            } else {
                self.addBadge(.link(link))
            }
        }
    }

    private func addStoryReaction() {
        guard canAdd(reaction: true), let heart = editImageCanvasEmojiImage("\u{2764}\u{FE0F}") else { return }
        addBadge(.reaction(EditImageCanvasReaction(reaction: .builtin("\u{2764}"), image: heart)))
    }

    func openStoryReactionPicker(_ id: Int64) {
        guard options.embeddedInStory, let loomView, canvas.window != nil,
              state.selectedEntityId == id, let entity = state.entity(id), let reaction = entity.storyReaction else { return }
        if reactionPickerEntityId == id, reactionPicker?.isShown == true {
            send(.nextStyle, id: id)
            return
        }
        closeStoryReactionPicker()
        let center = canvas.toCanvas(entity.position)
        let side = EditImageCanvasReaction.size(in: entity.referenceSize).width * entity.scale * state.page.scale
        let rect = canvas.hostRect(CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side))
        guard let picker = options.makeStoryReactionPicker?(reaction, { [weak self] selected in
            guard let self, self.state.selectedEntityId == id, self.state.entity(id)?.storyReaction != nil else { return }
            self.closeStoryReactionPicker()
            self.replacePayload(id, .reaction(selected))
        }) else { return }
        reactionPickerEntityId = id
        reactionPicker = LoomPopovers.show(picker, in: loomView, rect: { rect }, isStatic: true)
    }

    private func closeStoryReactionPicker() {
        reactionPicker?.close()
        reactionPicker = nil
        reactionPickerEntityId = nil
    }

    func showEntityMenu(_ id: Int64, event: PlatformInputEvent) {
        guard let entity = state.entity(id), let view = loomView else { return }
        var cutOut = false
        if canLiftSubjects, #available(macOS 14.0, *), case let .sticker(sticker) = entity.content, sticker.fileId == nil, !sticker.isCameraInset {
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
            send(.delete, id: id)
        case "edit":
            switch entity.content {
            case .text: beginTextEditing(id)
            case .location: editStoryLocation(id)
            case .link: editStoryLink(id)
            case .reaction: openStoryReactionPicker(id)
            default: break
            }
        case "flip":
            send(.flip, id: id)
        case "changeStyle":
            send(.nextStyle, id: id)
        case "cutOut":
            if #available(macOS 14.0, *) { cutOutEntity(id) }
        case "moveForward":
            send(.front, id: id)
        case "duplicate":
            var words = EditImageCanvasWords()
            words.add(id: id)
            words.add(id: Int64.random(in: Int64.min ... Int64.max))
            send(.duplicate, words)
        default:
            break
        }
    }

    @available(macOS 14.0, *)
    private func cutOutEntity(_ id: Int64) {
        guard let entity = state.entity(id), case let .sticker(sticker) = entity.content else { return }
        let signal = TextRecognizing.liftSubject(sticker.image, at: nil)
            |> map { subject -> LoomPixelImage? in
                subject.flatMap { editImageCanvasCutoutImage(PlatformImage($0.image), in: $0.rect)?.cgImage }
            }
            |> deliverOnMainQueue
        cutoutDisposable.set(signal.start(next: { [weak self] image in
            guard let self, self.state.entity(id)?.sticker?.image === sticker.image else { return }
            guard let image else {
                self.notify("subjectNotFound")
                return
            }
            guard case var .sticker(cut)? = self.state.entity(id)?.content else { return }
            cut.image = image
            self.replacePayload(id, .sticker(cut))
        }))
    }

    func commitDone(completion: @escaping (Bool) -> Void) {
        guard saves.isEditing else { return }
        finishTextEditing(commit: true)
        saveToolSettings()
        let edit = state.snapshot
        guard let exportImage = options.exportImage else { return apply(edit, completion) }
        let save = saves.save(edit)
        publishState()
        exportDisposable.set(exportImage(edit.touches, edit.entities, { [weak self] in
            guard let self else { return false }
            return self.saves.isCurrent(save, with: self.state.snapshot)
        }, { [weak self] success in
            guard let self else { return }
            switch self.saves.finish(save, succeeded: success, with: self.state.snapshot) {
            case .saved: self.apply(edit, completion)
            case .failed, .overtaken:
                self.publishState()
                completion(false)
            case .ignored: break
            }
        }))
    }

    private func apply(_ edit: EditImageCanvasSnapshot, _ completion: (Bool) -> Void) {
        guard saves.close() else { return }
        updatedImage(edit.touches, edit.entities)
        closeHandler()
        completion(true)
    }

    func prepareCancel(completion: @escaping (Bool) -> Void) {
        guard !saves.isClosed else { return }
        saveToolSettings()
        completion(send(.prepareCancel).contains(.hasChanges))
    }

    func finishCancel() {
        guard saves.close() else { return }
        options.onCancelled?()
        closeHandler()
    }
}

enum EditImageCanvasLoomLibrary {
    static func environment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
        base.derived {
            var context = base.refresh()
            context.theme.colors["accent"] = nightAccentPalette.accent.cgColor
            context.theme.colors["background"] = LoomColor.clear
            return context
        }
    }
}

public func makeImageCanvas(_ image: LoomPixelImage, context: (any AccountContextProtocol)?, actions: [EditImageDrawTouch], entities: [EditImageCanvasEntity], options: EditImageCanvasOptions, keeps: Bool = true, closed: @escaping () -> Void = {}, onResult: ((Value) -> Void)? = nil, updated: @escaping ([EditImageDrawTouch], [EditImageCanvasEntity]) -> Void) -> LoomPresentable? {
    makeMediaEditor("media.image_canvas", context: context, state: ["alone": .bool(options.alone), "embedded": .bool(options.embeddedInStory), "overClosing": .bool(!keeps)],
        host: EditImageCanvasSession(image: image, actions: actions, entities: entities, context: context, updatedImage: updated, closeHandler: closed, options: options),
        analytics: options.analyticsContext, onResult: onResult)
}
