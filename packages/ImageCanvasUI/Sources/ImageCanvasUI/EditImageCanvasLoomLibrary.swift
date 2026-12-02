import AppAnalytics
import Cocoa
import ColorPalette
import ImageDecodeXPC
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TextRecognizing
import TGUIKit

enum EditImageCanvasShapeKind: String {
    case rectangle
    case ellipse
    case bubble
    case star
    case arrow
}

private extension EditImageCanvasTool {
    var loomId: String {
        switch self {
        case .pen: return "pen"
        case .arrow: return "arrow"
        case .marker: return "marker"
        case .neon: return "neon"
        case .blur: return "blur"
        case .eraser: return "eraser"
        }
    }

    init?(loomId: String) {
        switch loomId {
        case "pen": self = .pen
        case "arrow": self = .arrow
        case "marker": self = .marker
        case "neon": self = .neon
        case "blur": self = .blur
        case "eraser": self = .eraser
        default: return nil
        }
    }

    var labelKey: String {
        switch self {
        case .pen: return "VoiceOver.ImageEditor.Pen"
        case .arrow: return "VoiceOver.ImageEditor.Arrow"
        case .marker: return "VoiceOver.ImageEditor.Marker"
        case .neon: return "VoiceOver.ImageEditor.Neon"
        case .blur: return "VoiceOver.ImageEditor.Blur"
        case .eraser: return "VoiceOver.ImageEditor.Eraser"
        }
    }

    var hasBand: Bool {
        switch self {
        case .pen, .arrow, .marker, .neon: return true
        case .blur, .eraser: return false
        }
    }

    var hasTip: Bool {
        self != .eraser
    }

    var tipAbove: Bool {
        switch self {
        case .pen, .arrow, .eraser: return true
        case .marker, .neon, .blur: return false
        }
    }
}

private extension EditImageCanvasMode {
    var loomName: String {
        switch self {
        case .drawing: return "drawing"
        case .sticker: return "sticker"
        case .text: return "text"
        }
    }
}

private extension EditImageCanvasEntity.TextStyle {
    var loomName: String {
        switch self {
        case .regular: return "regular"
        case .filled: return "filled"
        case .semi: return "semi"
        }
    }
}

private extension EditImageCanvasEntity.TextAlignment {
    var loomName: String {
        switch self {
        case .left: return "left"
        case .center: return "center"
        case .right: return "right"
        }
    }
}

private extension EditImageCanvasEntity.DrawType {
    var loomName: String {
        switch self {
        case .fill: return "fill"
        case .stroke: return "stroke"
        }
    }
}

private extension EditImageCanvasEntity.VectorType {
    var loomName: String {
        switch self {
        case .oneSidedArrow: return "oneSidedArrow"
        case .twoSidedArrow: return "twoSidedArrow"
        case .line: return "line"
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
    private let cache = NSCache<NSString, CGImage>()

    func image(named name: String) -> CGImage? {
        guard name.hasPrefix("canvas:") else { return nil }
        let key = name as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let built = build(name) else { return nil }
        cache.setObject(built, forKey: key)
        return built
    }

    private func build(_ name: String) -> CGImage? {
        switch name {
        case "canvas:undo":
            return NSImage(resource: .iconEditImageUndo).precomposed(.white)
        case "canvas:redo":
            return NSImage(resource: .iconEditImageUndo).precomposed(.white, flipHorizontal: true)
        case "canvas:close":
            return EditImageCanvasGlyph.close()
        case "canvas:check":
            return EditImageCanvasGlyph.check()
        case "canvas:shapeFill":
            return NSImage(resource: .iconEditImageShapeFill).precomposed(.white)
        case "canvas:shapeStroke":
            return NSImage(resource: .iconEditImageShapeStroke).precomposed(.white)
        case "canvas:entityFlip":
            return NSImage(resource: .iconEditImageEntityFlip).precomposed(.white)
        case "canvas:zoomOut":
            return NSImage(resource: .iconEditImageZoomOut).precomposed(.white)
        case "canvas:vector:oneSidedArrow":
            return EditImageCanvasGlyph.vector(.oneSidedArrow)
        case "canvas:vector:twoSidedArrow":
            return EditImageCanvasGlyph.vector(.twoSidedArrow)
        case "canvas:vector:line":
            return EditImageCanvasGlyph.vector(.line)
        case "canvas:textStyle:regular":
            return NSImage(resource: .iconEditImageTextDefault).precomposed()
        case "canvas:textStyle:filled":
            return NSImage(resource: .iconEditImageTextFilled).precomposed()
        case "canvas:textStyle:semi":
            return NSImage(resource: .iconEditImageTextSemi).precomposed()
        case "canvas:textAlign:left":
            return EditImageCanvasGlyph.alignment(.left)
        case "canvas:textAlign:center":
            return EditImageCanvasGlyph.alignment(.center)
        case "canvas:textAlign:right":
            return EditImageCanvasGlyph.alignment(.right)
        case "canvas:fontArrow":
            return NSImage(resource: .iconEditImageFontArrow).precomposed(.white)
        case "canvas:spectrum":
            return NSImage(resource: .iconEditImageRoundSpectrum).precomposed()
        case "canvas:add":
            return NSImage(resource: .iconEditImageAdd).precomposed(.white)
        case "canvas:videoRotate":
            return NSImage(resource: .iconEditVideoRotate).precomposed(.white)
        case "canvas:videoFlip":
            return NSImage(resource: .iconEditVideoFlip).precomposed(.white)
        case "canvas:videoFlip:on":
            return NSImage(resource: .iconEditVideoFlip).precomposed(nightAccentPalette.accent)
        case "canvas:videoAspect":
            return NSImage(resource: .iconEditVideoAspect).precomposed(.white)
        case "canvas:videoAspect:on":
            return NSImage(resource: .iconEditVideoAspect).precomposed(nightAccentPalette.accent)
        case "canvas:videoTools":
            return NSImage(resource: .iconEditVideoTools).precomposed(.white)
        case "canvas:videoTools:on":
            return NSImage(resource: .iconEditVideoTools).precomposed(nightAccentPalette.accent)
        case "canvas:videoTint":
            return NSImage(resource: .iconEditVideoTint).precomposed(.white)
        case "canvas:videoTint:on":
            return NSImage(resource: .iconEditVideoTint).precomposed(nightAccentPalette.accent)
        case "canvas:toolShadow:pen":
            return NSImage(resource: .iconEditImageToolPenShadow).precomposed()
        case "canvas:toolShadow:arrow":
            return NSImage(resource: .iconEditImageToolArrowShadow).precomposed()
        case "canvas:toolShadow:marker":
            return NSImage(resource: .iconEditImageToolMarkerShadow).precomposed()
        case "canvas:toolShadow:neon":
            return NSImage(resource: .iconEditImageToolNeonShadow).precomposed()
        case "canvas:toolShadow:blur":
            return NSImage(resource: .iconEditImageToolBlurShadow).precomposed()
        case "canvas:toolShadow:eraser":
            return NSImage(resource: .iconEditImageToolEraserShadow).precomposed()
        case "canvas:toolBg:pen":
            return NSImage(resource: .iconEditImageToolPen).precomposed()
        case "canvas:toolBg:arrow":
            return NSImage(resource: .iconEditImageToolArrow).precomposed()
        case "canvas:toolBg:marker":
            return NSImage(resource: .iconEditImageToolMarker).precomposed()
        case "canvas:toolBg:neon":
            return NSImage(resource: .iconEditImageToolNeon).precomposed()
        case "canvas:toolBg:blur":
            return NSImage(resource: .iconEditImageToolBlur).precomposed()
        case "canvas:toolBg:eraser":
            return NSImage(resource: .iconEditImageToolEraser).precomposed()
        default:
            break
        }
        if name.hasPrefix("canvas:videoEditor:") {
            let parts = name.dropFirst("canvas:videoEditor:".count).split(separator: ":").map(String.init)
            guard let icon = parts.first else { return nil }
            let tint: NSColor = parts.last == "on" ? nightAccentPalette.accent : .white
            switch icon {
            case "crop":
                return NSImage(resource: .iconEditVideoCrop).precomposed(tint)
            case "paint":
                return NSImage(resource: .iconEditVideoPaint).precomposed(tint)
            case "tools":
                return NSImage(resource: .iconEditVideoTools).precomposed(tint)
            case "sound":
                return NSImage(resource: .iconEditVideoSound).precomposed(.white)
            case "gif":
                return NSImage(resource: .iconEditVideoGif).precomposed(nightAccentPalette.accent)
            case "quality":
                guard parts.count >= 2 else { return nil }
                return editVideoQualityIcon(parts[1], color: tint)
            default:
                return nil
            }
        }
        if name.hasPrefix("canvas:toolTip:") {
            let parts = name.dropFirst("canvas:toolTip:".count).split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            let tool = parts[0]
            if tool == "blur" {
                return NSImage(resource: .iconEditImageToolBlurTip).precomposed()
            }
            guard let color = parseCanvasHexColor(parts[1]) else { return nil }
            let tint = color.withAlpha(1.0).nsColor
            switch tool {
            case "pen":
                return NSImage(resource: .iconEditImageToolPenTip).precomposed(tint)
            case "arrow":
                return NSImage(resource: .iconEditImageToolArrowTip).precomposed(tint)
            case "marker":
                return NSImage(resource: .iconEditImageToolMarkerTip).precomposed(tint)
            case "neon":
                return NSImage(resource: .iconEditImageToolNeonTip).precomposed(tint)
            default:
                return nil
            }
        }
        if name.hasPrefix("canvas:fontLabel:"),
           let raw = Int(name.dropFirst("canvas:fontLabel:".count)),
           let font = EditImageCanvasEntity.TextFont(rawValue: raw) {
            let attributed = NSAttributedString(string: font.title, attributes: [.font: font.font(size: 15), .foregroundColor: NSColor.white])
            let line = CTLineCreateWithAttributedString(attributed)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let width = ceil(CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading)))
            let height = ceil(ascent + descent)
            return generateImage(NSMakeSize(max(1, width), max(1, height)), contextGenerator: { bounds, ctx in
                ctx.clear(bounds.bounds)
                ctx.textMatrix = .identity
                ctx.textPosition = CGPoint(x: 0, y: descent)
                CTLineDraw(line, ctx)
            })
        }
        return nil
    }
}

private final class EditImageCanvasAreaHostView: NSView {
    let canvas: EditImageCanvasArea
    var onWindowChange: ((Window?) -> Void)?
    var shouldPassThrough: ((NSPoint) -> Bool)?

    init(canvas: EditImageCanvasArea) {
        self.canvas = canvas
        super.init(frame: .zero)
        wantsLayer = true
        layer?.zPosition = -1
        addSubview(canvas)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        canvas.frame = bounds
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        canvas.frame = NSRect(origin: .zero, size: newSize)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?(window as? Window)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let shouldPassThrough, shouldPassThrough(point) {
            return nil
        }
        return super.hitTest(point)
    }
}

private final class EditImageCanvasAreaControl: LoomNativeControl {
    let view: NSView
    private weak var session: EditImageCanvasSession?

    init(session: EditImageCanvasSession) {
        self.session = session
        let host = EditImageCanvasAreaHostView(canvas: session.canvas)
        self.view = host
        host.onWindowChange = { [weak session] window in
            session?.attachWindow(window)
        }
        host.shouldPassThrough = { [weak session] point in
            session?.shouldCanvasPassThrough(pointInSuperview: point) ?? false
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let session else { return }
        session.canvas.update(state: session.state)
    }
}

private final class EditImageCanvasSizeSliderControl: LoomNativeControl {
    let view: NSView
    private let slider = EditImageCanvasSizeSlider(frame: NSMakeRect(0, 0, 30, 240))

    init(session: EditImageCanvasSession, changed: @escaping (Value) -> Void) {
        self.view = slider
        slider.value = session.state.currentSizeValue ?? 0.5
        slider.onChange = { value, final in
            changed(.record([
                "value": .double(Double(value)),
                "final": .bool(final),
                "preview": final ? .null : .double(Double(value)),
            ]))
        }
        slider.onPreview = { value in
            session.previewSize(value)
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let raw = element.style.image.dropFirst("canvas:sizeSlider:".count)
        if let v = Double(raw) {
            slider.value = CGFloat(v)
        }
    }
}

private final class EditImageCanvasColorPickerControl: LoomNativeControl {
    let view: NSView
    private let picker: EditImageCanvasColorPickerView
    private weak var session: EditImageCanvasSession?

    init(session: EditImageCanvasSession) {
        self.session = session
        let picker = EditImageCanvasColorPickerView(color: session.state.currentColor)
        picker.layer?.zPosition = 10
        picker.onChange = { [weak session] color in
            session?.selectColor(color, final: false)
        }
        picker.onClose = { [weak session] in
            session?.hideColorPicker()
        }
        picker.onEyedropper = { [weak session] in
            session?.openEyedropperFromPicker()
        }
        self.picker = picker
        self.view = picker
        picker.layer?.animateAlpha(from: 0, to: 1, duration: 0.15)
        picker.layer?.animateScaleSpring(from: 0.9, to: 1, duration: 0.3)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let session else { return }
        picker.updateColor(session.state.currentColor)
    }
}

private final class EditImageCanvasEyedropperControl: LoomNativeControl {
    let view: NSView

    init?(session: EditImageCanvasSession) {
        guard let snapshot = session.eyedropperSnapshot else { return nil }
        let eyedropper = EditImageCanvasEyedropperView(frame: session.canvas.bounds, snapshot: snapshot, contentRect: session.canvas.contentFrame)
        eyedropper.layer?.zPosition = 10
        eyedropper.onPick = { [weak session] color in
            session?.finishEyedropper(color: color)
        }
        self.view = eyedropper
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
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
    private var isContinuousChange = false
    private var isClosing = false
    private var isExporting = false
    private var didCallCloseHandler = false
    private var didHandleAppear = false
    private var colorPickerOpen = false
    private var eyedropperOpen = false
    private var sizePreviewDiameter: CGFloat = 0
    private var onCancelled: (() -> Void)?
    private var initialTool: EditImageCanvasInitialTool?
    var eyedropperSnapshot: CGImage?

    private let exportDisposable = MetaDisposable()
    private let cutoutDisposable = MetaDisposable()
    private let stickerDragPlayerDisposable = MetaDisposable()

    private let reactionAnchor = Control(frame: .zero)
    private var reactionPicker: ViewController?
    private var reactionPickerEntityId: Int64?

    private var stickerDragView: ImageView?
    private var stickerDragAnimator: EditImageCanvasStickerAnimator?
    private var stickerDragPlayer: LottiePlayerView?
    private var stickerDragImageSize: CGSize?
    private var isStickerDragCancelled = false

    private let keyHandlerOwner = NSObject()
    private weak var loomView: LoomView?
    private weak var attachedWindow: Window?
    weak var modal: LoomModalController?
    weak var screen: LoomScreenController?

    private var stateUpdater: ((Value) -> Void)?
    private var frameObserver: NSObjectProtocol?
    private var windowResizeObserver: NSObjectProtocol?
    private var viewportSize: CGSize

    private lazy var stickerPicker: EditImageCanvasStickerPicker? = {
        guard let context = self.context else {
            return nil
        }
        let picker = AppActions.perform(.imageCanvasMakeStickerPicker, context, options.embeddedInStory) ?? nil
        picker?.visibilityChanged = { [weak self] isShown in
            if !isShown, NSEvent.pressedMouseButtons & 1 != 0 {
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
        self.onCancelled = options.onCancelled
        self.initialTool = options.initialTool
        self.persistToolSettings = persistToolSettings
        self.viewportSize = initialViewportSize
        self.canvas = EditImageCanvasArea(frame: NSRect(origin: .zero, size: initialViewportSize), image: image)

        setupCanvasInteraction()
        if state.tool == .blur || state.touches.contains(where: { $0.action == .blur || $0.action == .blurAll }) {
            ensureBlurImage()
        }
        canvas.update(state: state)
    }

    deinit {
        cleanup()
    }

    private func setupCanvasInteraction() {
        canvas.interaction = EditImageCanvasInteraction(
            state: { [weak self] in
                self?.state ?? EditImageCanvasState(tool: .pen, tools: EditImageCanvasToolSettings.defaults(), touches: [], entities: [])
            },
            update: { [weak self] undoable, f in
                self?.updateState(undoable, f)
            },
            pushUndo: { [weak self] in
                self?.pushUndo()
                self?.publishState()
            },
            commitStroke: { [weak self] touch in
                self?.updateState(true, { state in
                    state.touches.append(touch)
                })
            },
            showEntityMenu: { [weak self] id, event, view in
                self?.showEntityMenu(id, event: event, view: view)
            },
            openReaction: { [weak self] id in
                self?.openStoryReactionPicker(id)
            },
            beginTextEditing: { [weak self] id in
                self?.beginTextEditing(id)
            },
            endTextEditing: { [weak self] commit in
                self?.finishTextEditing(commit: commit)
            },
            textChanged: { [weak self] string in
                guard let self, let id = self.state.editingEntityId else { return }
                self.updateState(false, { state in
                    state.updateEntity(id, { entity in
                        if case var .text(text) = entity.content {
                            text.string = string
                            entity.content = .text(text)
                        }
                    })
                })
            },
            addImageSticker: { [weak self] image in
                self?.addSticker(image, fileId: nil)
            },
            zoomChanged: { [weak self] in
                self?.publishState()
            }
        )
    }

    func subscribe(origin: NSView?, update: @escaping (Value) -> Void) -> () -> Void {
        self.stateUpdater = update
        if let view = origin as? LoomView {
            self.loomView = view
            if view.bounds.width > 1 && view.bounds.height > 1 {
                viewportSize = view.bounds.size
            }
            view.postsFrameChangedNotifications = true
            if let existing = frameObserver {
                NotificationCenter.default.removeObserver(existing)
            }
            frameObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: view,
                queue: .main
            ) { [weak self, weak view] _ in
                guard let self, let view else { return }
                let size = view.bounds.size
                if size.width > 1 && size.height > 1 && size != self.viewportSize {
                    self.viewportSize = size
                    self.publishState()
                }
            }
        }
        update(stateValue())
        return { [weak self] in
            self?.stateUpdater = nil
            if let observer = self?.frameObserver {
                NotificationCenter.default.removeObserver(observer)
                self?.frameObserver = nil
            }
        }
    }

    func shouldCanvasPassThrough(pointInSuperview point: NSPoint) -> Bool {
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

        if let modal, !options.embeddedInStory {
            resizeModal(modal: modal, window: window)
            windowResizeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification,
                object: window,
                queue: .main
            ) { [weak self, weak modal, weak window] _ in
                guard let self, let modal, let window else { return }
                self.resizeModal(modal: modal, window: window)
            }
        }

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self, !self.isTextInputActive else { return .invokeNext }
            _ = self.loomView?.handle("undo")
            return .invoked
        }, with: keyHandlerOwner, for: .Z, priority: .modal, modifierFlags: [.command])

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self, !self.isTextInputActive else { return .invokeNext }
            _ = self.loomView?.handle("redo")
            return .invoked
        }, with: keyHandlerOwner, for: .Z, priority: .modal, modifierFlags: [.command, .shift])

        let deleteHandler: (NSEvent) -> KeyHandlerResult = { [weak self] _ in
            guard let self, !self.isTextInputActive, self.state.editingEntityId == nil, self.state.selectedEntityId != nil else {
                return .invokeNext
            }
            _ = self.loomView?.handle("deleteSelected")
            return .invoked
        }
        window.set(handler: deleteHandler, with: keyHandlerOwner, for: .Delete, priority: .modal)
        window.set(handler: deleteHandler, with: keyHandlerOwner, for: .ForwardDelete, priority: .modal)

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self, !self.isTextInputActive else { return .invokeNext }
            if isolatedImagePasteboardHasImage(NSPasteboard.general) {
                _ = self.loomView?.handle("pasteImage")
                return .invoked
            }
            return .invokeNext
        }, with: keyHandlerOwner, for: .V, priority: .modal, modifierFlags: [.command])

        let toolHandler: (EditImageCanvasTool) -> (NSEvent) -> KeyHandlerResult = { [weak self] tool in
            return { _ in
                guard let self, !self.isTextInputActive, self.state.editingEntityId == nil else {
                    return .invokeNext
                }
                _ = self.loomView?.handle("selectTool", [.string(tool.loomId)])
                return .invoked
            }
        }
        window.set(handler: toolHandler(.pen), with: keyHandlerOwner, for: .L, priority: .modal)
        window.set(handler: toolHandler(.arrow), with: keyHandlerOwner, for: .A, priority: .modal)
        window.set(handler: toolHandler(.eraser), with: keyHandlerOwner, for: .E, priority: .modal)
    }

    private func resizeModal(modal: LoomModalController, window: Window) {
        guard let contentSize = window.contentView?.frame.size, contentSize.width > 1, contentSize.height > 1 else { return }
        let inset = min(40, max(16, (contentSize.height - 600) / 2))
        let target = NSMakeSize(max(320, contentSize.width - inset * 2), max(400, contentSize.height - inset * 2))
        modal.modal?.resize(with: target, animated: false)
    }

    private func detachWindowHandlers() {
        if let observer = windowResizeObserver {
            NotificationCenter.default.removeObserver(observer)
            windowResizeObserver = nil
        }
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
        guard let tool = initialTool else { return }
        initialTool = nil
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
        if let observer = frameObserver {
            NotificationCenter.default.removeObserver(observer)
            frameObserver = nil
        }
        cancelStickerDrag()
        stickerPicker?.close()
        closeStoryReactionPicker()
        exportDisposable.set(nil)
        cutoutDisposable.set(nil)
        stickerDragPlayerDisposable.set(nil)
        stickerDragView?.removeFromSuperview()
        stickerDragView = nil
        eyedropperSnapshot = nil
        if eyedropperOpen {
            eyedropperOpen = false
            NSCursor.arrow.set()
        }
    }

    private func invokeCloseHandler() {
        guard !didCallCloseHandler else { return }
        didCallCloseHandler = true
        closeHandler()
    }

    func stateValue() -> Value {
        EditImageCanvasLoomLibrary.stateRecord(
            state: state,
            isZoomed: canvas.zoom > 1,
            stickersAvailable: stickerPicker != nil,
            hasChanges: hasChanges,
            isExporting: isExporting,
            sizePreviewDiameter: sizePreviewDiameter,
            colorPickerOpen: colorPickerOpen,
            eyedropperOpen: eyedropperOpen,
            weatherLoading: false,
            embeddedInStory: options.embeddedInStory,
            viewportSize: viewportSize,
            storyPreviewFrame: options.storyPreviewFrame?(viewportSize) ?? .zero
        )
    }

    func publishState() {
        canvas.update(state: state)
        stateUpdater?(stateValue())
    }

    private func pushUndo() {
        state.undo.append(state.snapshot)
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
        if let loomView, loomView.handle("notice", [.string(key)]) {
            return
        }
        if let window = currentWindow {
            showModalText(for: window, text: localizedString(key))
        }
    }

    func selectTool(_ tool: EditImageCanvasTool) {
        stickerPicker?.close()
        if state.editingEntityId != nil {
            finishTextEditing(commit: true)
        }
        if tool == .blur {
            ensureBlurImage()
        }
        updateState(false, { state in
            state.tool = tool
            state.selectedEntityId = nil
        })
        saveToolSettings()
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
        eyedropperSnapshot = snapshot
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
        eyedropperSnapshot = nil
        NSCursor.arrow.set()
        publishState()
    }

    func undo() {
        guard state.editingEntityId == nil, let last = state.undo.popLast() else {
            NSSound.beep()
            return
        }
        state.redo.append(state.snapshot)
        if last.touches.contains(where: { $0.action == .blur || $0.action == .blurAll }) {
            ensureBlurImage()
        }
        updateState(false, { state in
            state.touches = last.touches
            state.entities = last.entities
        })
    }

    func redo() {
        guard state.editingEntityId == nil, let last = state.redo.popLast() else {
            NSSound.beep()
            return
        }
        state.undo.append(state.snapshot)
        if last.touches.contains(where: { $0.action == .blur || $0.action == .blurAll }) {
            ensureBlurImage()
        }
        updateState(false, { state in
            state.touches = last.touches
            state.entities = last.entities
        })
    }

    func clearAll() {
        guard state.canClear else { return }
        updateState(true, { state in
            state.touches = []
            state.entities = []
            state.selectedEntityId = nil
        })
    }

    func toggleDrawType() {
        guard let entity = state.selectedEntity else { return }
        updateState(true, { state in
            state.updateEntity(entity.id, { entity in
                switch entity.content {
                case var .shape(shape):
                    shape.drawType = shape.drawType == .fill ? .stroke : .fill
                    entity.content = .shape(shape)
                case var .bubble(bubble):
                    bubble.drawType = bubble.drawType == .fill ? .stroke : .fill
                    entity.content = .bubble(bubble)
                default:
                    break
                }
            })
        })
    }

    func cycleVectorType() {
        guard let entity = state.selectedEntity else { return }
        updateState(true, { state in
            state.updateEntity(entity.id, { entity in
                if case var .vector(vector) = entity.content {
                    vector.type = vector.type.next
                    entity.content = .vector(vector)
                }
            })
        })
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
        let pasteboard = NSPasteboard.general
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
        if state.editingEntityId != nil {
            finishTextEditing(commit: true)
        }
        updateState(true, { state in
            state.entities.append(entity)
            state.selectedEntityId = entity.id
        })
    }

    private var stickerBaseSide: CGFloat {
        let reference = image.size
        return max(10.0, min(reference.width, reference.height) * 0.25)
    }

    func addSticker(_ image: CGImage, fileId: Int64?, animation: EditImageCanvasStickerAnimation? = nil, position: CGPoint? = nil) {
        let reference = self.image.size
        let side = stickerBaseSide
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
        let local = canvas.convert(point, from: nil)
        guard let contentView = canvas.window?.contentView,
              let hit = contentView.hitTest(contentView.superview?.convert(point, from: nil) ?? point),
              hit.isDescendant(of: canvas),
              canvas.contentFrame.contains(local) else {
            return nil
        }
        return canvas.toReference(local)
    }

    private func updateStickerDrag(_ drag: EditImageCanvasStickerDrag) {
        switch drag {
        case let .moved(image, point):
            guard !isStickerDragCancelled, let contentView = currentWindow?.contentView else { return }
            let view: ImageView
            if let current = stickerDragView {
                view = current
            } else {
                view = ImageView()
                view.isEventLess = true
                view.isAccessibilityDecorative = true
                contentView.addSubview(view)
                stickerDragView = view
            }
            if let image = image, stickerDragPlayer == nil, stickerDragAnimator == nil {
                view.image = image
                stickerDragImageSize = image.size
            }
            let side = stickerBaseSide * canvas.viewScale / canvas.zoom
            let size = (stickerDragImageSize ?? NSMakeSize(side, side)).aspectFitted(NSMakeSize(side, side))
            let location = contentView.convert(point, from: nil)
            view.frame = CGRect(x: location.x - size.width / 2.0, y: location.y - size.height / 2.0, width: size.width, height: size.height)
            view.layer?.opacity = stickerDropPosition(point) != nil ? 1.0 : 0.5
        case let .preview(pick):
            guard let view = stickerDragView else { return }
            view.image = pick.image
            stickerDragImageSize = pick.image.size
            stickerDragAnimator = nil
            stickerDragPlayerDisposable.set(nil)
            stickerDragPlayer?.removeFromSuperview()
            stickerDragPlayer = nil
            guard let animation = pick.animation else { return }
            if animation.kind != .video {
                let data = animation.kind == .webm ? animation.path.data(using: .utf8) : MediaBoxContent.read(path: animation.path)
                guard let data else { return }
                let side = stickerBaseSide * canvas.viewScale / canvas.zoom
                let size = pick.image.size.aspectFitted(NSMakeSize(side, side))
                let player = LottiePlayerView(frame: view.bounds)
                player.autoresizingMask = [.width, .height]
                view.addSubview(player)
                stickerDragPlayer = player
                stickerDragPlayerDisposable.set((player.state |> deliverOnMainQueue).start(next: { [weak view] state in
                    if state == .playing {
                        view?.image = nil
                    }
                }))
                player.set(LottieAnimation(compressed: data, key: LottieAnimationEntryKey(key: .bundle("edit_canvas_drag_\(animation.path)"), size: size), type: animation.kind == .webm ? .webm : .lottie, cachePurpose: .none))
                return
            }
            let sticker = EditImageCanvasEntity.Sticker(image: pick.image, baseSize: pick.image.size, fileId: pick.fileId, animation: animation)
            let animator = EditImageCanvasStickerAnimator()
            animator.updated = { [weak view] images in
                if let image = images.values.first {
                    view?.image = image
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
            if state.editingEntityId != nil {
                finishTextEditing(commit: true)
            }
            addSticker(pick.image, fileId: pick.fileId, animation: pick.animation, position: position)
            stickerPicker?.close()
        }
    }

    func showStickers(anchorId: String) {
        if state.editingEntityId != nil {
            finishTextEditing(commit: true)
        }
        guard let anchor = loomView?.popoverAnchor(id: anchorId) else { return }
        isStickerDragCancelled = false
        stickerPicker?.show(for: anchor, select: { [weak self] pick in
            self?.addSticker(pick.image, fileId: pick.fileId, animation: pick.animation)
        }, drag: { [weak self] drag in
            self?.updateStickerDrag(drag)
        })
    }

    func modeDraw() {
        stickerPicker?.close()
        if state.editingEntityId != nil {
            finishTextEditing(commit: true)
        }
        updateState(false, { state in
            state.selectedEntityId = nil
        })
    }

    func addShape(_ kind: EditImageCanvasShapeKind) {
        let reference = image.size
        let zoom = canvas.zoom
        let width = round(reference.width * 0.5) / zoom
        let color = state.drawingColor
        let position = newEntityPosition(verticalOnly: false)
        let content: EditImageCanvasEntity.Content
        switch kind {
        case .rectangle:
            content = .shape(.init(type: .rectangle, drawType: .stroke, color: color, lineWidth: 0.15, size: NSMakeSize(width, round(width * 0.75))))
        case .ellipse:
            content = .shape(.init(type: .ellipse, drawType: .stroke, color: color, lineWidth: 0.15, size: NSMakeSize(width, round(width * 0.75))))
        case .star:
            content = .shape(.init(type: .star, drawType: .stroke, color: color, lineWidth: 0.15, size: NSMakeSize(width, width)))
        case .bubble:
            let height = round(width * 0.7)
            content = .bubble(.init(drawType: .stroke, color: color, lineWidth: 0.15, size: NSMakeSize(width, height), tailPosition: CGPoint(x: 0.16, y: height * 0.18)))
        case .arrow:
            let half = reference.width * 0.25 / zoom
            content = .vector(.init(type: .oneSidedArrow, color: color, lineWidth: 0.3, start: CGPoint(x: position.x - half, y: position.y), end: CGPoint(x: position.x + half, y: position.y), mid: CGPoint(x: 0.5, y: 0)))
        }
        addEntity(EditImageCanvasEntity(content: content, position: position, referenceSize: reference))
    }

    private func menuEvent(for anchor: NSView) -> NSEvent? {
        if let current = Control.currentInteractionEvent ?? NSApp.currentEvent,
           current.window === anchor.window,
           current.type == .leftMouseDown || current.type == .leftMouseUp || current.type == .rightMouseDown {
            return current
        }
        guard let window = anchor.window else { return nil }
        let point = anchor.convert(NSPoint(x: anchor.bounds.midX, y: anchor.bounds.midY), to: nil)
        return NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

    func showShapesMenu(anchorId: String, pick: @escaping (String) -> Void) {
        guard let anchor = loomView?.popoverAnchor(id: anchorId), let event = menuEvent(for: anchor) else { return }
        let menu = ContextMenu(presentation: .current(nightAccentPalette))
        let items: [(String, NSImage, EditImageCanvasShapeKind)] = [
            (L.editImage.canvasControllerShapeRectangle, NSImage(resource: .iconEditImageShapeRectangle), .rectangle),
            (L.editImage.canvasControllerShapeEllipse, NSImage(resource: .iconEditImageShapeEllipse), .ellipse),
            (L.editImage.canvasControllerShapeBubble, NSImage(resource: .iconEditImageShapeBubble), .bubble),
            (L.editImage.canvasControllerShapeStar, NSImage(resource: .iconEditImageShapeStar), .star),
            (L.editImage.canvasControllerShapeArrow, NSImage(resource: .iconEditImageShapeArrow), .arrow),
        ]
        for (title, image, kind) in items {
            menu.addItem(ContextMenuItem(title, handler: {
                pick(kind.rawValue)
            }, image: image))
        }
        AppMenu(menu: menu).show(event: event, view: anchor)
    }

    func showFontsMenu(anchorId: String, pick: @escaping (Int) -> Void) {
        guard let anchor = loomView?.popoverAnchor(id: anchorId), let event = menuEvent(for: anchor) else { return }
        let menu = ContextMenu(presentation: .current(nightAccentPalette))
        for font in EditImageCanvasEntity.TextFont.allCases {
            let title = NSAttributedString(string: font.title, attributes: [.font: font.font(size: 15), .foregroundColor: NSColor.white])
            menu.addItem(ContextMenuItem(font.title, handler: {
                pick(font.rawValue)
            }, attributedTitle: title))
        }
        AppMenu(menu: menu).show(event: event, view: anchor)
    }

    private func openStoryPreview(at point: CGPoint) {
        canvas.layoutSubtreeIfNeeded()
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
        if state.editingEntityId != nil {
            finishTextEditing(commit: true)
        }
        let reference = image.size
        let text = EditImageCanvasEntity.Text(string: "", style: .filled, font: .sanFrancisco, alignment: .center, color: .white, fontSize: 0.08, width: floor(reference.width * 0.9))
        let entity = EditImageCanvasEntity(content: .text(text), position: newEntityPosition(verticalOnly: true), scale: 1.0 / canvas.zoom, referenceSize: reference)
        updateState(true, { state in
            state.entities.append(entity)
            state.selectedEntityId = entity.id
            state.editingEntityId = entity.id
        })
    }

    func beginTextEditing(_ id: Int64) {
        guard state.editingEntityId == nil, state.entity(id)?.isText == true else { return }
        updateState(true, { state in
            state.selectedEntityId = id
            state.editingEntityId = id
        })
    }

    func finishTextEditing(commit: Bool) {
        guard let id = state.editingEntityId else { return }
        if !commit, let before = state.undo.popLast() {
            state.entities = before.entities
        }
        if state.entity(id)?.text?.string.isEmpty == true {
            state.entities.removeAll(where: { $0.id == id })
        }
        if commit, let before = state.undo.last, before.entities == state.entities {
            state.undo.removeLast()
        }
        updateState(false, { state in
            state.editingEntityId = nil
            state.selectedEntityId = state.entity(id) == nil ? nil : id
        })
        currentWindow?.makeFirstResponder(nil)
    }

    func updateSelectedText(_ f: @escaping (inout EditImageCanvasEntity.Text) -> Void) {
        guard let entity = state.selectedEntity, entity.isText else { return }
        let undoable = state.editingEntityId == nil
        updateState(undoable, { state in
            state.updateEntity(entity.id, { entity in
                if case var .text(text) = entity.content {
                    f(&text)
                    entity.content = .text(text)
                }
            })
        })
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
        notify("EditImage.CanvasController.LinkStickerLimit")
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
        notify("EditImage.CanvasController.ReactionStickerLimit")
        return false
    }

    private func openStoryReactionPicker(_ id: Int64) {
        guard let entity = state.entity(id),
              let reaction = entity.storyReaction,
              let makeStoryReactionPicker = options.makeStoryReactionPicker,
              state.selectedEntityId == id,
              canvas.window != nil else { return }
        if reactionPickerEntityId == id, reactionPicker?.popover?.isShown == true, let content = entity.nextBadgeStyle() {
            updateState(true, { state in state.updateEntity(id) { $0.content = content } })
            return
        }
        closeStoryReactionPicker()
        let center = canvas.toCanvas(entity.position)
        let size = EditImageCanvasReaction.size(in: entity.referenceSize)
        let side = size.width * entity.scale * canvas.viewScale
        reactionAnchor.frame = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        reactionAnchor.isEventLess = true
        canvas.addSubview(reactionAnchor)
        guard let picker = makeStoryReactionPicker(reaction.reaction, { [weak self] newReaction in
            guard let self, self.state.selectedEntityId == id, let previous = self.state.entity(id)?.storyReaction else { return }
            var updated = newReaction
            updated.isDark = previous.isDark
            self.closeStoryReactionPicker()
            self.updateState(true, { state in state.updateEntity(id) { $0.content = .reaction(updated) } })
        }) else { return }
        reactionPicker = picker
        reactionPickerEntityId = id
        showPopover(for: reactionAnchor, with: picker, static: true)
    }

    private func closeStoryReactionPicker() {
        reactionPicker?.closePopover()
        reactionPicker = nil
        reactionPickerEntityId = nil
        reactionAnchor.removeFromSuperview()
    }

    private func showEntityMenu(_ id: Int64, event: NSEvent, view: NSView) {
        guard let entity = state.entity(id) else { return }
        let menu = ContextMenu(presentation: .current(nightAccentPalette))
        menu.addItem(ContextMenuItem(L.message.contextDelete, handler: { [weak self] in
            self?.deleteEntity(id)
        }, itemMode: .destruct))
        switch entity.content {
        case .text:
            menu.addItem(ContextMenuItem(L.message.contextEdit, handler: { [weak self] in
                self?.beginTextEditing(id)
            }))
        case .location:
            menu.addItem(ContextMenuItem(L.message.contextEdit, handler: { [weak self] in
                self?.editStoryLocation(id)
            }))
        case .link:
            menu.addItem(ContextMenuItem(L.message.contextEdit, handler: { [weak self] in
                self?.editStoryLink(id)
            }))
        case .reaction:
            menu.addItem(ContextMenuItem(L.message.contextEdit, handler: { [weak self] in
                self?.openStoryReactionPicker(id)
            }))
            menu.addItem(ContextMenuItem(L.editImage.canvasControllerFlip, handler: { [weak self] in
                self?.flipEntity(id)
            }))
        case .sticker, .bubble:
            menu.addItem(ContextMenuItem(L.editImage.canvasControllerFlip, handler: { [weak self] in
                self?.flipEntity(id)
            }))
        default:
            break
        }
        if let content = entity.nextBadgeStyle() {
            menu.addItem(ContextMenuItem(L.editImage.canvasControllerChangeStyle, handler: { [weak self] in
                self?.updateState(true, { state in state.updateEntity(id) { $0.content = content } })
            }))
        }
        if #available(macOS 14.0, *), case let .sticker(sticker) = entity.content, sticker.fileId == nil, !sticker.isCameraInset {
            TextRecognizing.prewarmSubjectLifting()
            menu.addItem(ContextMenuItem(L.editImage.canvasControllerCutOut, handler: { [weak self] in
                self?.cutOutEntity(id)
            }))
        }
        if state.entities.last?.id != id {
            menu.addItem(ContextMenuItem(L.editImage.canvasControllerMoveForward, handler: { [weak self] in
                self?.updateState(true, { state in
                    if let index = state.entities.firstIndex(where: { $0.id == id }) {
                        let entity = state.entities.remove(at: index)
                        state.entities.append(entity)
                    }
                })
            }))
        }
        if entity.storyWeather == nil {
            menu.addItem(ContextMenuItem(L.editImage.canvasControllerDuplicate, handler: { [weak self] in
                guard let self, let entity = self.state.entity(id) else { return }
                if entity.storyLink != nil, !self.canAddStoryLink() { return }
                if entity.isStoryReaction, !self.canAddStoryReaction() { return }
                let copy = entity.duplicate()
                self.updateState(true, { state in
                    state.entities.append(copy)
                    state.selectedEntityId = copy.id
                })
            }))
        }
        AppMenu(menu: menu).show(event: event, view: view)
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
            guard let self else { return }
            guard let image else {
                self.notify("Gallery.Subject.NotFound")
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
        if state.editingEntityId != nil {
            finishTextEditing(commit: true)
        }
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
        if state.editingEntityId != nil {
            finishTextEditing(commit: false)
        }
        saveToolSettings()
        completion(hasChanges)
    }

    func finishCancel() {
        let cb = isClosing ? nil : onCancelled
        isClosing = true
        onCancelled = nil
        cb?()
        invokeCloseHandler()
    }
}

enum EditImageCanvasLoomLibrary {
    struct Screen {
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController
        let meta: [String: Value]
        let onClose: () -> Void
        let session: EditImageCanvasSession
    }

    static func environment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
        let resolver = base.resolver
        return LoomUIEnvironment(
            overrides: resolver.directory,
            signer: resolver.signer,
            requireSignatures: resolver.requireSignatures,
            overrideTrust: resolver.overrideTrust
        ) {
            var context = base.refresh()
            context.theme.colors["accent"] = nightAccentPalette.accent.cgColor
            context.theme.colors["background"] = NSColor.clear.cgColor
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

    static func stateRecord(
        state: EditImageCanvasState,
        isZoomed: Bool,
        stickersAvailable: Bool,
        hasChanges: Bool,
        isExporting: Bool,
        sizePreviewDiameter: CGFloat,
        colorPickerOpen: Bool,
        eyedropperOpen: Bool,
        weatherLoading: Bool,
        embeddedInStory: Bool,
        viewportSize: CGSize,
        storyPreviewFrame: CGRect
    ) -> Value {
        let toolsList: [Value] = EditImageCanvasTool.allCases.map { tool in
            let toolState = state.tools[tool] ?? EditImageCanvasToolSettings.defaults()[tool]!
            let opaque = toolState.color.withAlpha(1.0)
            let dark = opaque.multipliedBrightness(0.7)
            return .record([
                "id": .string(tool.loomId),
                "color": .string("#" + opaque.hexString),
                "darkColor": .string("#" + dark.hexString),
                "size": .double(Double(toolState.size)),
                "hasBand": .bool(tool.hasBand),
                "hasTip": .bool(tool.hasTip),
                "tipAbove": .bool(tool.tipAbove),
                "labelKey": .string(tool.labelKey),
            ])
        }

        let editing = state.editingEntityId != nil
        var centerKind = "none"
        var drawType = "stroke"
        var vectorType = "oneSidedArrow"
        if !editing {
            if let entity = state.selectedEntity {
                switch entity.content {
                case let .shape(shape):
                    centerKind = "shape"
                    drawType = shape.drawType.loomName
                case let .bubble(bubble):
                    centerKind = "bubble"
                    drawType = bubble.drawType.loomName
                case let .vector(vector):
                    centerKind = "vector"
                    vectorType = vector.type.loomName
                case .sticker, .reaction:
                    centerKind = "sticker"
                case .text, .location, .link, .weather:
                    centerKind = "none"
                }
            } else if isZoomed {
                centerKind = "zoom"
            }
        }

        let currentColor = state.currentColor
        let isPreset = currentColor.alpha >= 1.0 && EditImageCanvasToolSettings.presets.contains(where: { $0.isSameRGB(currentColor) })
        let selectedTextValue: Value
        if let entity = state.selectedEntity, let text = entity.text {
            selectedTextValue = .record([
                "style": .string(text.style.loomName),
                "alignment": .string(text.alignment.loomName),
                "fontTitle": .string(text.font.title),
                "fontId": .int(text.font.rawValue),
            ])
        } else {
            selectedTextValue = .null
        }

        return .record([
            "tool": .string(state.tool.loomId),
            "tools": .list(toolsList),
            "mode": .string(state.mode.loomName),
            "canUndo": .bool(state.canUndo),
            "canRedo": .bool(state.canRedo),
            "canClear": .bool(state.canClear),
            "hasChanges": .bool(hasChanges),
            "isEditingText": .bool(editing),
            "hasSelectedEntity": .bool(state.selectedEntityId != nil),
            "isExporting": .bool(isExporting),
            "stickersAvailable": .bool(stickersAvailable),
            "centerKind": .string(centerKind),
            "drawType": .string(drawType),
            "vectorType": .string(vectorType),
            "currentColor": .string("#" + currentColor.hexString),
            "currentColorAlpha": .double(Double(currentColor.alpha)),
            "currentColorIsPreset": .bool(isPreset),
            "currentColorName": .string(editImageCanvasColorName(currentColor)),
            "hasSizeSlider": .bool(state.currentSizeValue != nil),
            "sizeSliderValue": .double(Double(state.currentSizeValue ?? 0.5)),
            "sizePreviewDiameter": .double(Double(sizePreviewDiameter)),
            "selectedText": selectedTextValue,
            "colorPickerOpen": .bool(colorPickerOpen),
            "eyedropperOpen": .bool(eyedropperOpen),
            "weatherLoading": .bool(weatherLoading),
            "embeddedInStory": .bool(embeddedInStory),
            "viewportWidth": .double(Double(viewportSize.width)),
            "viewportHeight": .double(Double(viewportSize.height)),
            "storyCanvasX": .double(Double(storyPreviewFrame.minX)),
            "storyCanvasY": .double(Double(storyPreviewFrame.minY)),
            "storyCanvasWidth": .double(Double(storyPreviewFrame.width)),
            "storyCanvasHeight": .double(Double(storyPreviewFrame.height)),
        ])
    }

    static func initialModalSize(context: (any AccountContextProtocol)?) -> CGSize {
        let window = context?.window ?? NSApp.keyWindow ?? NSApp.mainWindow
        if let contentSize = window?.contentView?.frame.size, contentSize.width > 1, contentSize.height > 1 {
            let inset = min(40, max(16, (contentSize.height - 600) / 2))
            return NSMakeSize(max(320, contentSize.width - inset * 2), max(400, contentSize.height - inset * 2))
        }
        return NSMakeSize(720, 600)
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
        let size = fixedViewportSize ?? initialModalSize(context: context)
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
            initialViewportSize: size
        )
        let libraries = LoomLibraries([LoomTelegramLibraries.imageCanvas])

        libraries.implementSource("imageCanvas.state") { _, call, update in
            session.subscribe(origin: call.origin as? NSView, update: update)
        }
        libraries.implementAction("imageCanvas.didAppear") { _, _ in
            session.handleAppear()
        }
        libraries.implementAction("imageCanvas.selectTool") { args, _ in
            guard let id = args.first?.asString, let tool = EditImageCanvasTool(loomId: id) else { return }
            session.selectTool(tool)
        }
        libraries.implementAction("imageCanvas.updateSize") { args, _ in
            guard let value = args.first?.asDouble else { return }
            let final = args.count > 1 && args[1].isTruthy
            session.updateSize(CGFloat(value), final: final)
        }
        libraries.implementAction("imageCanvas.previewSize") { args, _ in
            let value = args.first?.asDouble.map { CGFloat($0) }
            session.previewSize(value)
        }
        libraries.implementAction("imageCanvas.selectColor") { args, _ in
            guard let hex = args.first?.asString, let color = parseCanvasHexColor(hex) else { return }
            let final = args.count > 1 && args[1].isTruthy
            session.selectColor(color, final: final)
        }
        libraries.implementAction("imageCanvas.showColorPicker") { _, _ in
            session.showColorPicker()
        }
        libraries.implementAction("imageCanvas.hideColorPicker") { _, _ in
            session.hideColorPicker()
        }
        libraries.implementAction("imageCanvas.hideEyedropper") { _, _ in
            session.hideEyedropper()
        }
        libraries.implementAction("imageCanvas.showShapesMenu") { args, call in
            guard args.count >= 2 else { return }
            let event = args[0].text
            let anchor = args[1].text
            session.showShapesMenu(anchorId: anchor) { kind in
                call.send(event, [.string(kind)])
            }
        }
        libraries.implementAction("imageCanvas.addShape") { args, _ in
            guard let raw = args.first?.asString, let kind = EditImageCanvasShapeKind(rawValue: raw) else { return }
            session.addShape(kind)
        }
        libraries.implementAction("imageCanvas.showStickers") { args, _ in
            guard let anchor = args.first?.asString, !anchor.isEmpty else { return }
            session.showStickers(anchorId: anchor)
        }
        libraries.implementAction("imageCanvas.modeDraw") { _, _ in
            session.modeDraw()
        }
        libraries.implementAction("imageCanvas.addText") { _, _ in
            session.addText()
        }
        libraries.implementAction("imageCanvas.endTextEditing") { args, _ in
            session.finishTextEditing(commit: args.first?.isTruthy ?? true)
        }
        libraries.implementAction("imageCanvas.cycleTextStyle") { _, _ in
            session.updateSelectedText { text in
                text.style = text.style.next
            }
        }
        libraries.implementAction("imageCanvas.cycleTextAlignment") { _, _ in
            session.updateSelectedText { text in
                text.alignment = text.alignment.next
            }
        }
        libraries.implementAction("imageCanvas.showFontsMenu") { args, call in
            guard args.count >= 2 else { return }
            let event = args[0].text
            let anchor = args[1].text
            session.showFontsMenu(anchorId: anchor) { fontId in
                call.send(event, [.int(fontId)])
            }
        }
        libraries.implementAction("imageCanvas.setTextFont") { args, _ in
            guard let raw = args.first?.asInt, let font = EditImageCanvasEntity.TextFont(rawValue: raw) else { return }
            session.updateSelectedText { text in
                text.font = font
            }
        }
        libraries.implementAction("imageCanvas.undo") { _, _ in
            session.undo()
        }
        libraries.implementAction("imageCanvas.redo") { _, _ in
            session.redo()
        }
        libraries.implementAction("imageCanvas.clearAll") { _, _ in
            session.clearAll()
        }
        libraries.implementAction("imageCanvas.toggleDrawType") { _, _ in
            session.toggleDrawType()
        }
        libraries.implementAction("imageCanvas.cycleVectorType") { _, _ in
            session.cycleVectorType()
        }
        libraries.implementAction("imageCanvas.flip") { _, _ in
            session.flipSelected()
        }
        libraries.implementAction("imageCanvas.zoomOut") { _, _ in
            session.zoomOut()
        }
        libraries.implementAction("imageCanvas.deselectEntity") { _, _ in
            session.deselectEntity()
        }
        libraries.implementAction("imageCanvas.deleteSelected") { _, _ in
            session.deleteSelected()
        }
        libraries.implementAction("imageCanvas.pasteImage") { _, _ in
            session.pasteImage()
        }
        libraries.implementAction("imageCanvas.commitDone") { args, call in
            let event = args.first?.text ?? ""
            session.commitDone { ok in
                if !event.isEmpty {
                    call.send(event, [.bool(ok)])
                }
            }
        }
        libraries.implementAction("imageCanvas.prepareCancel") { args, call in
            let event = args.first?.text ?? ""
            session.prepareCancel { hasChanges in
                if !event.isEmpty {
                    call.send(event, [.bool(hasChanges)])
                }
            }
        }
        libraries.implementAction("imageCanvas.finishCancel") { _, _ in
            session.finishCancel()
        }

        let media: LoomNativeControlFactory = { element, changed in
            let key = element.style.image
            if key == "canvas:area" {
                return EditImageCanvasAreaControl(session: session)
            }
            if key.hasPrefix("canvas:sizeSlider:") {
                return EditImageCanvasSizeSliderControl(session: session, changed: changed)
            }
            if key == "canvas:colorPicker" {
                return EditImageCanvasColorPickerControl(session: session)
            }
            if key == "canvas:eyedropper" {
                return EditImageCanvasEyedropperControl(session: session)
            }
            return nil
        }

        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController = { screen, interactions, modalSize in
            let modal = LoomModalController(screen, modalInteractions: interactions, size: modalSize)
            screen.analyticsContext = options.analyticsContext
            modal.analyticsContext = options.analyticsContext
            session.modal = modal
            session.screen = screen
            return modal
        }

        var meta: [String: Value] = [
            "width": .double(Double(size.width)),
            "height": .double(Double(size.height)),
        ]
        if options.embeddedInStory {
            meta["presentation"] = .string("embedded")
        }
        if options.alone && !options.embeddedInStory {
            meta["backdrop"] = .string("blur")
        }

        return Screen(
            libraries: libraries,
            media: media,
            modal: modal,
            meta: meta,
            onClose: {
                session.handleClose()
            },
            session: session
        )
    }
}
