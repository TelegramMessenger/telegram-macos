import ImageDecodeXPC
import Cocoa
import LoomAppKit; import Colors; import FoundationUtils
import LoomUI
import ColorPalette
import LoomCore
import TelegramTheme

final class EditImageCanvasMedia: LoomImageSource {
    let cache = EditImageCanvasTextLayoutCache()
    let animator = EditImageCanvasStickerAnimator()
    private let photo: CGImage?
    private var touches: [EditImageDrawTouch] = []
    private var entities: [EditImageCanvasEntity] = []
    private var frames: [Int64: CGImage] = [:]
    private var revisions: [Int64: Int] = [:]
    private var revision = 0
    private var sequence = 0
    private var painting: CGImage?
    private weak var host: LoomLayerHost?
    var blurImage: CGImage? {
        didSet {
            if oldValue !== blurImage { invalidatePaint() }
        }
    }
    var activeTouch: EditImageDrawTouch? {
        didSet { updateStroke() }
    }

    init(photo: CGImage? = nil) {
        self.photo = photo
        animator.updated = { [weak self] frames in
            guard let self else { return }
            for id in Set(self.frames.keys).union(frames.keys) where self.frames[id] !== frames[id] {
                self.revisions[id, default: 0] += 1
            }
            self.frames = frames
            self.publishEntities()
        }
    }

    func makeSurface(size: CGSize, scale: CGFloat, sampling: Bool) -> LoomLayerHost? {
        let id = "imagecanvas.surface"
        guard let document = LoomArtwork.document(id, bundle: .module) else { return nil }
        let surface = LoomArtwork.host(id, document: document, state: ["width": .double(size.width), "height": .double(size.height), "sampling": .bool(sampling), "overlay": .bool(photo == nil)],
            size: size, scale: scale, images: self, rendersInitially: false)
        host = surface
        return surface
    }

    func overlay(_ items: [EditImageCanvasEntity], size: CGSize) -> LoomLayerHost? {
        guard let surface = makeSurface(size: size, scale: 1, sampling: false) else { return nil }
        entities = items
        publishEntities()
        surface.updateNow()
        return surface
    }

    func resize(_ size: CGSize) {
        guard let host, host.size != size else { return }
        invalidatePaint()
        host.set("width", .double(size.width))
        host.set("height", .double(size.height))
        host.size = size
        host.updateNow()
    }

    func update(_ state: EditImageCanvasState) {
        if touches.count != state.touches.count || !touches.elementsEqual(state.touches, by: ===) {
            touches = state.touches
            invalidatePaint()
        }
        if entities != state.entities {
            let ids = Set(state.entities.map(\.id))
            cache.prune(ids)
            revisions = revisions.filter { ids.contains($0.key) }
            for entity in state.entities where entities.first(where: { $0.id == entity.id })?.content != entity.content {
                revisions[entity.id, default: 0] += 1
            }
            entities = state.entities
            animator.update(entities: entities)
            publishEntities()
        }
        host?.set("editing", state.editingEntityId.map { .string(String($0)) } ?? .null)
        host?.updateNow()
    }

    private func invalidatePaint() {
        painting = nil
        revision += 1
        host?.set("painted", .bool(!touches.isEmpty))
        host?.set("revision", .int(revision))
    }

    func updateStroke() {
        sequence += 1
        guard let touch = activeTouch else {
            host?.set("draft", .null)
            return
        }
        let color = EditImageCanvasColor(touch.color)
        host?.set("draft", ["sequence": .int(sequence), "action": .string(touch.action.rawValue),
            "ink": .string("#" + color.hexString), "alpha": .double(color.alpha), "weight": .double(touch.width),
            "width": .double(touch.canvasSize.width), "height": .double(touch.canvasSize.height),
            "points": .list(touch.lines.map { [.double($0.x), .double($0.y)] })])
    }

    private func publishEntities() {
        let values: [Value] = entities.map { entity in
            let size = entity.localSize { cache.boxSize(for: $0, referenceSize: $1) }
            var fields: LoomRecord = ["id": .string(String(entity.id)), "image": .string("asset.\(entity.id).\(revisions[entity.id] ?? 0)"),
                "reference": [.double(entity.referenceSize.width), .double(entity.referenceSize.height)],
                "x": .double(entity.position.x), "y": .double(entity.position.y), "rotation": .double(entity.rotation),
                "zoom": .double(entity.scale), "mirror": .bool(entity.mirrored), "size": [.double(size.width), .double(size.height)]]
            switch entity.content {
            case let .shape(shape):
                fields["kind"] = "shape"
                fields["ink"] = .string("#" + shape.color.hexString)
                fields["alpha"] = .double(shape.color.alpha)
                fields["type"] = .int(shape.type.rawValue)
                fields["stroke"] = .bool(shape.drawType == .stroke)
                fields["weight"] = .double(shape.lineWidth)
            case let .vector(vector):
                fields["kind"] = "vector"
                fields["type"] = .int(vector.type.rawValue)
                fields["ink"] = .string("#" + vector.color.hexString)
                fields["alpha"] = .double(vector.color.alpha)
                fields["weight"] = .double(vector.lineWidth)
                fields["start"] = [.double(vector.start.x), .double(vector.start.y)]
                fields["end"] = [.double(vector.end.x), .double(vector.end.y)]
                fields["mid"] = [.double(vector.mid.x), .double(vector.mid.y)]
            case let .bubble(bubble):
                fields["kind"] = "bubble"
                fields["weight"] = .double(bubble.lineWidth)
                fields["ink"] = .string("#" + bubble.color.hexString)
                fields["alpha"] = .double(bubble.color.alpha)
                fields["stroke"] = .bool(bubble.drawType == .stroke)
                fields["tailX"] = .double(bubble.tailPosition.x)
                fields["tail"] = .double(bubble.tailPosition.y)
            case let .reaction(reaction):
                fields["kind"] = "reaction"
                fields["dark"] = .bool(reaction.isDark)
                fields["template"] = .bool(reaction.isTemplate)
            case .text: fields["kind"] = "text"
            default: fields["kind"] = "media"
            }
            return .record(fields)
        }
        host?.set("items", .list(values))
    }

    func imageSize(_: String, scale _: CGFloat) -> CGSize? { nil }

    func handles(_ name: String) -> Bool {
        name == "photo" || name.hasPrefix("paint.") || name.hasPrefix("combined.") || name.hasPrefix("asset.") || name.hasPrefix("theme:")
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name == "photo" {
            update(photo, false)
        } else if name.hasPrefix("theme:") {
            update(TelegramThemeImage(rawValue: String(name.dropFirst(6))).flatMap { TelegramThemeHooks.shared.image($0)._cgImage }, false)
        } else if name.hasPrefix("asset."), let key = name.split(separator: ".").dropFirst().first, let id = Int64(key),
                  let entity = entities.first(where: { $0.id == id }),
                  let suffix = name.split(separator: ":").last, let zoom = Double(suffix), zoom.isFinite, zoom > 0 {
            update(editImageCanvasAsset(entity, cache: cache, frame: frames[id], size: size, scale: scale, zoom: zoom), false)
        } else if name.hasPrefix("paint.") || name.hasPrefix("combined.") {
            if painting == nil, !touches.isEmpty {
                painting = editImageCanvasPaintBuffer(touches, size: size, scale: scale, blur: blurImage)
            }
            if name.hasPrefix("combined."), let activeTouch {
                update(editImageCanvasPaintBuffer([activeTouch], size: size, scale: scale, blur: blurImage, previous: painting), false)
            } else {
                update(painting, false)
            }
        } else {
            update(nil, false)
        }
        return nil
    }
}

enum EditImageCanvasHandle: Equatable {
    case scaleRotate
    case resize(Int, Int)
    case tail
    case vectorStart
    case vectorEnd
    case vectorMid
}

struct EditImageCanvasSelection {
    let entity: EditImageCanvasEntity
    let contentFrame: CGRect
    let textSize: (EditImageCanvasEntity.Text, CGSize) -> CGSize

    private var viewScale: CGFloat {
        return contentFrame.width / max(1, entity.referenceSize.width)
    }

    func toCanvas(_ point: CGPoint) -> CGPoint {
        return CGPoint(x: contentFrame.minX + point.x * viewScale, y: contentFrame.minY + point.y * viewScale)
    }

    private var canvasTransform: CGAffineTransform {
        let scale = viewScale
        var transform = CGAffineTransform(translationX: contentFrame.minX, y: contentFrame.minY)
        transform = transform.scaledBy(x: scale, y: scale)
        transform = transform.translatedBy(x: entity.position.x, y: entity.position.y)
        transform = transform.rotated(by: entity.rotation)
        transform = transform.scaledBy(x: entity.scale, y: entity.scale)
        return transform
    }

    func handles() -> [(EditImageCanvasHandle, CGPoint)] {
        switch entity.content {
        case let .vector(vector):
            let mid = editImageCanvasVectorMidPoint(start: vector.start, end: vector.end, mid: vector.mid)
            return [(.vectorStart, toCanvas(vector.start)), (.vectorEnd, toCanvas(vector.end)), (.vectorMid, toCanvas(mid))]
        case .text, .sticker, .location, .link, .reaction, .weather:
            let rect = selectionRect
            let transform = canvasTransform
            return [(.scaleRotate, CGPoint(x: rect.minX, y: rect.midY).applying(transform)), (.scaleRotate, CGPoint(x: rect.maxX, y: rect.midY).applying(transform))]
        case let .shape(shape):
            return resizeHandles(size: shape.size)
        case let .bubble(bubble):
            var result = resizeHandles(size: bubble.size)
            let tail = CGPoint(x: -bubble.size.width / 2.0 + bubble.tailPosition.x * bubble.size.width, y: bubble.size.height / 2.0 + bubble.tailPosition.y)
            result.append((.tail, tail.applying(canvasTransform)))
            return result
        }
    }

    private func resizeHandles(size: CGSize) -> [(EditImageCanvasHandle, CGPoint)] {
        let transform = canvasTransform
        var result: [(EditImageCanvasHandle, CGPoint)] = []
        for dy in -1 ... 1 {
            for dx in -1 ... 1 where dx != 0 || dy != 0 {
                let point = CGPoint(x: CGFloat(dx) * size.width / 2.0, y: CGFloat(dy) * size.height / 2.0)
                result.append((.resize(dx, dy), point.applying(transform)))
            }
        }
        return result
    }

    private var selectionRect: CGRect {
        let rect = entity.selectionLocalRect(textSize: textSize)
        let localInset = outlineInset / max(0.001, viewScale * entity.scale)
        return rect.insetBy(dx: -localInset, dy: -localInset)
    }

    private var outlineInset: CGFloat {
        switch entity.content {
        case .sticker:
            return 18
        case .text:
            return 15
        default:
            return 5.5
        }
    }

    var outline: (shape: String, center: CGPoint, size: CGSize)? {
        switch entity.content {
        case .text, .sticker, .location, .link, .reaction, .weather:
            let rect = entity.selectionLocalRect(textSize: textSize)
            let scale = viewScale * entity.scale
            let size = CGSize(width: rect.width * scale + outlineInset * 2, height: rect.height * scale + outlineInset * 2)
            let shape = entity.sticker != nil || entity.isStoryReaction ? "ellipse" : "rounded"
            return (shape, toCanvas(entity.position), size)
        default:
            return nil
        }
    }
}

final class EditImageCanvasTextEditor: NSTextView {
    var attributesKey: EditImageCanvasEntity.Text?
    var onChange: ((String) -> Void)?
    var onCommit: (() -> Void)?

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, let textStorage = self.textStorage {
            self.undoManager?.removeAllActions(withTarget: textStorage)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func keyDown(with event: NSEvent) {
        if (event.keyCode == 36 || event.keyCode == 76) && event.modifierFlags.contains(.command) {
            onCommit?()
            return
        }
        super.keyDown(with: event)
    }

    override func didChangeText() {
        super.didChangeText()
        onChange?(string)
    }
}

private enum EditImageCanvasDragMode {
    case none
    case stroke
    case move(id: Int64, start: NSPoint, original: EditImageCanvasEntity, wasSelected: Bool)
    case handle(id: Int64, handle: EditImageCanvasHandle, start: NSPoint, original: EditImageCanvasEntity)
}

final class EditImageCanvasArea {
    let imageSize: CGSize
    let drawView: EditImageCanvasMedia
    private let container = CALayer()
    private let contentLayer = CALayer()
    private let captionLayer = CALayer()
    private var surface: LoomLayerHost?
    private(set) var size: CGSize
    weak var host: LoomView?
    private(set) var selectedEntity: EditImageCanvasEntity?
    private(set) var snapX = false
    private(set) var snapY = false
    private(set) var rotationGuide: CGFloat?
    private var publishedSize: NSSize = .zero
    private var caption: LoomLayerHost?
    private(set) var textEditor: EditImageCanvasTextEditor?
    private var editorScale: CGFloat = 1
    weak var session: EditImageCanvasSession?

    private(set) var zoom: CGFloat = 1
    private var zoomOffset: CGPoint = .zero
    private var dragMode: EditImageCanvasDragMode = .none
    private var didDrag = false
    private var fillTimer: Timer? { willSet { fillTimer?.invalidate() } }
    private var gestureUndoPushed = false

    init(size: CGSize, image: CGImage) {
        self.imageSize = image.size
        self.size = size
        self.drawView = EditImageCanvasMedia(photo: image)
        container.masksToBounds = true
        surface = drawView.makeSurface(size: .zero, scale: System.backingScale, sampling: false)
        if let surface { contentLayer.addSublayer(surface.layer) }
        container.addSublayer(contentLayer)
        let actions = Dictionary(uniqueKeysWithValues: ["position", "bounds", "frame", "sublayers"].map { ($0, NSNull() as CAAction) })
        for layer in [container, contentLayer, captionLayer] {
            layer.actions = actions
        }
        layoutContent()
    }

    func layer(for name: String) -> LoomHostedLayer? {
        switch name {
        case "canvas:area":
            return EditImageCanvasHostedLayer(container) { [weak self] size in self?.resize(size) }
        case "canvas:caption":
            return EditImageCanvasHostedLayer(captionLayer) { _ in }
        default:
            return nil
        }
    }

    var window: NSWindow? { host?.window }

    private var hostRect: CGRect? {
        guard let host, let element = host.element(id: "canvas-area") else { return nil }
        return host.rect(of: element)
    }

    func hostRect(_ rect: CGRect) -> CGRect {
        rect.offsetBy(dx: hostRect?.minX ?? 0, dy: hostRect?.minY ?? 0)
    }

    func localPoint(fromWindow point: NSPoint) -> CGPoint? {
        guard let host, let rect = hostRect else { return nil }
        let local = host.convert(point, from: nil)
        return rect.contains(local) ? CGPoint(x: local.x - rect.minX, y: local.y - rect.minY) : nil
    }

    func attach(_ window: NSWindow?) {
        drawView.animator.isActive = window != nil
        session?.attachWindow(window as? Window)
    }

    func resize(_ size: CGSize) {
        guard self.size != size else { return }
        self.size = size
        layoutContent()
        if selectedEntity != nil, publishedSize != size {
            publishedSize = size
            DispatchQueue.main.async { [weak self] in
                self?.session?.publishState()
            }
        }
    }

    var baseContentFrame: CGRect {
        let fitted = imageSize.fitted(NSMakeSize(max(1, size.width), max(1, size.height)))
        return CGRect(x: floor((size.width - fitted.width) / 2.0), y: floor((size.height - fitted.height) / 2.0), width: fitted.width, height: fitted.height)
    }

    var contentFrame: CGRect {
        let base = baseContentFrame
        let scaled = NSMakeSize(base.width * zoom, base.height * zoom)
        var x = (size.width - scaled.width) / 2.0 + zoomOffset.x
        var y = (size.height - scaled.height) / 2.0 + zoomOffset.y
        if scaled.width > size.width {
            x = min(0, max(size.width - scaled.width, x))
        } else {
            x = (size.width - scaled.width) / 2.0
        }
        if scaled.height > size.height {
            y = min(0, max(size.height - scaled.height, y))
        } else {
            y = (size.height - scaled.height) / 2.0
        }
        return CGRect(x: x, y: y, width: scaled.width, height: scaled.height)
    }

    var viewScale: CGFloat {
        return contentFrame.width / max(1, imageSize.width)
    }

    deinit {
        fillTimer?.invalidate()
        textEditor?.removeFromSuperview()
    }

    func toReference(_ point: NSPoint) -> CGPoint {
        let frame = contentFrame
        let scale = viewScale
        return CGPoint(x: (point.x - frame.minX) / scale, y: (point.y - frame.minY) / scale)
    }

    func toCanvas(_ point: CGPoint) -> NSPoint {
        let frame = contentFrame
        let scale = viewScale
        return NSPoint(x: frame.minX + point.x * scale, y: frame.minY + point.y * scale)
    }

    var visibleReferenceCenter: CGPoint {
        return toReference(NSMakePoint(size.width / 2.0, size.height / 2.0))
    }

    func setZoom(_ value: CGFloat, anchor: NSPoint?) {
        let anchor = anchor ?? NSMakePoint(size.width / 2.0, size.height / 2.0)
        let reference = toReference(anchor)
        zoom = max(1, min(3, value))
        let base = baseContentFrame
        let scaled = NSMakeSize(base.width * zoom, base.height * zoom)
        let scale = scaled.width / max(1, imageSize.width)
        zoomOffset = CGPoint(x: anchor.x - reference.x * scale - (size.width - scaled.width) / 2.0, y: anchor.y - reference.y * scale - (size.height - scaled.height) / 2.0)
        clampZoomOffset()
        layoutContent()
        session?.publishState()
    }

    private func clampZoomOffset() {
        let current = contentFrame
        zoomOffset = CGPoint(x: current.minX - (size.width - current.width) / 2.0, y: current.minY - (size.height - current.height) / 2.0)
    }

    private func layoutContent() {
        let frame = contentFrame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentLayer.frame = frame
        CATransaction.commit()
        drawView.resize(frame.size)
    }

    var selection: EditImageCanvasSelection? {
        guard let entity = selectedEntity else {
            return nil
        }
        return EditImageCanvasSelection(entity: entity, contentFrame: contentFrame, textSize: { [weak self] text, referenceSize in
            return self?.drawView.cache.boxSize(for: text, referenceSize: referenceSize) ?? .zero
        })
    }

    func update(state: EditImageCanvasState) {
        drawView.update(state)
        selectedEntity = state.editingEntityId == nil ? state.selectedEntity : nil
        publishedSize = size
        if let editingId = state.editingEntityId, let entity = state.entity(editingId), let text = entity.text {
            if textEditor == nil {
                startEditor(entity: entity, text: text)
            } else {
                applyEditor(entity: entity, text: text, resetString: false)
            }
        } else if textEditor != nil {
            stopEditor()
        }
    }

    private func startEditor(entity: EditImageCanvasEntity, text: EditImageCanvasEntity.Text) {
        let editor = EditImageCanvasTextEditor(frame: NSMakeRect(0, 0, 100, 40))
        editor.drawsBackground = false
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isVerticallyResizable = false
        editor.isHorizontallyResizable = false
        editor.textContainerInset = .zero
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.heightTracksTextView = false
        editor.focusRingType = .none
        editor.onChange = { [weak self] string in
            self?.session?.updateEditorText(string)
        }
        editor.onCommit = { [weak self] in
            self?.session?.finishTextEditing(commit: true)
        }
        host?.addSubview(editor)
        textEditor = editor

        applyEditor(entity: entity, text: text, resetString: true)
        window?.makeFirstResponder(editor)
    }

    private func applyEditor(entity: EditImageCanvasEntity, text: EditImageCanvasEntity.Text, resetString: Bool) {
        guard let editor = textEditor else {
            return
        }
        let unit = EditImageCanvasMetrics.unit(entity.referenceSize)
        let layout = drawView.cache.layout(for: entity.id, text: text, referenceSize: entity.referenceSize)
        let placement = layout.placement(in: size, scale: viewScale * entity.scale, locked: resetString ? nil : editorScale)
        editorScale = placement.dimension("scale")
        let k = editorScale
        var key = text
        key.string = ""
        if resetString || editor.attributesKey != key {
            editor.attributesKey = key
            let font = text.font.font(size: layout.metrics.dimension("size") * k)
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = text.alignment.nsAlignment
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: layout.color, .paragraphStyle: paragraph]
            if case let .record(shade) = layout.metrics["shade"] {
                let shadow = NSShadow()
                shadow.shadowColor = NSColor.black.withAlphaComponent(shade.dimension("alpha"))
                shadow.shadowOffset = NSMakeSize(0, -shade.dimension("y") * k)
                shadow.shadowBlurRadius = shade.dimension("blur") * k
                attributes[.shadow] = shadow
            }
            let selection = editor.selectedRange()
            if resetString {
                editor.string = text.string
            }
            if let storage = editor.textStorage, storage.length > 0 {
                storage.setAttributes(attributes, range: NSMakeRange(0, storage.length))
            }
            editor.typingAttributes = attributes
            editor.alignment = text.alignment.nsAlignment
            editor.insertionPointColor = layout.metrics.layoutName("cursor") == "accent" ? nightAccentPalette.accent : .white
            editor.textContainer?.lineFragmentPadding = layout.metrics.dimension("padding") * k
            if !resetString {
                let length = (editor.string as NSString).length
                let location = min(selection.location, length)
                editor.setSelectedRange(NSMakeRange(location, min(selection.length, length - location)))
            }
        }

        let rect = placement.frame("frame")
        let size = rect.size
        editor.textContainer?.size = NSMakeSize(size.width, CGFloat.greatestFiniteMagnitude)
        editor.frame = hostRect(rect)
        caption?.layer.removeFromSuperlayer()
        if let container = editor.textContainer {
            let lines = EditImageCanvasTextLayout.lineFragments(container)
            caption = EditImageCanvasTextLayout.caption(text, fragments: lines, size: size, unit: unit * k, scale: System.backingScale)
            if let layer = caption?.layer {
                let origin = editor.textContainerOrigin
                layer.position = CGPoint(x: rect.minX + origin.x, y: rect.minY + origin.y)
                captionLayer.addSublayer(layer)
            }
        }
        editor.needsDisplay = true
    }

    private func stopEditor() {
        if let editor = textEditor, window?.firstResponder === editor {
            window?.makeFirstResponder(nil)
        }
        textEditor?.removeFromSuperview()
        textEditor = nil
        caption?.layer.removeFromSuperlayer()
        caption = nil
    }

    private func textSize(_ text: EditImageCanvasEntity.Text, _ referenceSize: CGSize) -> CGSize {
        return drawView.cache.boxSize(for: text, referenceSize: referenceSize)
    }

    func hitEntity(at point: NSPoint, state: EditImageCanvasState) -> EditImageCanvasEntity? {
        let reference = toReference(point)
        let tolerance = 8.0 / max(0.0001, viewScale)
        for entity in state.entities.reversed() {
            if entity.contains(reference, tolerance: tolerance, textSize: textSize) {
                return entity
            }
        }
        return nil
    }

    private func hitHandle(at point: NSPoint) -> EditImageCanvasHandle? {
        for (handle, position) in (selection?.handles() ?? []).reversed() {
            if hypot(position.x - point.x, position.y - point.y) <= 12 {
                return handle
            }
        }
        return nil
    }

    func pointer(_ phase: String, at point: CGPoint) {
        let event = Platform.current.input.nativeEvent
        switch phase {
        case "down":
            press(at: point, clickCount: event?.clickCount ?? 1)
        case "drag":
            drag(to: point)
        case "up":
            release(event: event)
        case "menu":
            secondaryPress(at: point, event: event)
        default:
            break
        }
    }

    func press(at point: CGPoint, clickCount: Int = 1) {
        guard let session else {
            return
        }
        let state = session.state
        didDrag = false
        gestureUndoPushed = false
        if state.editingEntityId != nil {
            session.finishTextEditing(commit: true)
            dragMode = .none
            return
        }
        if let selected = state.selectedEntity, let handle = hitHandle(at: point) {
            dragMode = .handle(id: selected.id, handle: handle, start: point, original: selected)
            return
        }
        if let entity = hitEntity(at: point, state: state) {
            if clickCount == 2, entity.isText {
                dragMode = .none
                session.beginTextEditing(entity.id)
                return
            }
            let wasSelected = state.selectedEntityId == entity.id
            if !wasSelected {
                session.updateState(false, { state in
                    state.selectedEntityId = entity.id
                })
            }
            dragMode = .move(id: entity.id, start: point, original: entity, wasSelected: wasSelected)
            return
        }
        if state.selectedEntityId != nil {
            session.updateState(false, { state in
                state.selectedEntityId = nil
            })
            dragMode = .none
            return
        }
        beginStroke(at: point, state: state)
    }

    private func beginStroke(at location: CGPoint, state: EditImageCanvasState) {
        let tool = state.tool
        if tool == .eraser && state.touches.isEmpty {
            dragMode = .none
            return
        }
        guard let toolState = state.tools[tool] else {
            dragMode = .none
            return
        }
        let frame = contentFrame
        let point = CGPoint(x: location.x - frame.minX, y: location.y - frame.minY)
        let width = EditImageCanvasMetrics.strokeWidth(tool: tool, size: toolState.size / zoom, canvasSize: imageSize) * viewScale
        let color = tool.hasColor ? toolState.color : EditImageCanvasColor.white
        drawView.activeTouch = EditImageDrawTouch(action: tool.action, point: point, canvasSize: frame.size, color: color.nsColor, width: width)
        dragMode = .stroke

        let timer = Timer(timeInterval: 0.7, repeats: false) { [weak self] _ in
            self?.fillCanvas()
        }
        fillTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func fillCanvas() {
        fillTimer = nil
        guard case .stroke = dragMode, let touch = drawView.activeTouch, touch.lines.count == 1, let session else {
            return
        }
        let state = session.state
        guard let toolState = state.tools[state.tool] else {
            return
        }
        let action: EditImageDrawTouch.Action
        var color = toolState.color
        switch state.tool {
        case .eraser:
            action = .eraseAll
        case .blur:
            action = .blurAll
        case .marker:
            action = .fill
            color = color.withAlpha(color.alpha * 0.7)
        default:
            action = .fill
        }
        let fill = EditImageDrawTouch(action: action, point: touch.lines[0], canvasSize: touch.canvasSize, color: color.nsColor, width: touch.width)
        drawView.activeTouch = nil
        dragMode = .none
        session.commitStroke(fill)
    }

    func drag(to point: CGPoint) {
        guard let session else {
            return
        }
        switch dragMode {
        case .none:
            break
        case .stroke:
            guard let touch = drawView.activeTouch else {
                return
            }
            let drawPoint = CGPoint(x: point.x - contentFrame.minX, y: point.y - contentFrame.minY)
            let state = session.state
            if let last = touch.lines.last, hypot(last.x - drawPoint.x, last.y - drawPoint.y) < state.tool.filterDistance {
                return
            }
            fillTimer = nil
            touch.addPoint(drawPoint)
            drawView.updateStroke()
        case let .move(id, start, original, _):
            let delta = NSMakePoint(point.x - start.x, point.y - start.y)
            if !didDrag && hypot(delta.x, delta.y) < 2 {
                return
            }
            if !didDrag {
                didDrag = true
                session.beginGestureEdit()
            }
            moveEntity(id: id, original: original, delta: delta)
        case let .handle(id, handle, start, original):
            let delta = NSMakePoint(point.x - start.x, point.y - start.y)
            if !didDrag {
                didDrag = true
                session.beginGestureEdit()
            }
            dragHandle(id: id, handle: handle, original: original, start: start, point: point, delta: delta)
        }
    }

    private func moveEntity(id: Int64, original: EditImageCanvasEntity, delta: NSPoint) {
        let offset = CGPoint(x: delta.x / viewScale, y: delta.y / viewScale)
        if case var .vector(vector) = original.content {
            vector.start = CGPoint(x: vector.start.x + offset.x, y: vector.start.y + offset.y)
            vector.end = CGPoint(x: vector.end.x + offset.x, y: vector.end.y + offset.y)
            updateEntity(id, { entity in
                entity.content = .vector(vector)
            })
            return
        }
        let center = CGPoint(x: imageSize.width / 2.0, y: imageSize.height / 2.0)
        let range = 0.02 * size.width / viewScale
        var position = CGPoint(x: original.position.x + offset.x, y: original.position.y + offset.y)
        let snapX = abs(position.x - center.x) < range
        let snapY = abs(position.y - center.y) < range
        if (snapX && !self.snapX) || (snapY && !self.snapY) {
            performAlignmentFeedback()
        }
        self.snapX = snapX
        self.snapY = snapY
        if snapX {
            position.x = center.x
        }
        if snapY {
            position.y = center.y
        }
        updateEntity(id, { entity in
            entity.position = position
        })
    }

    private func snapRotation(_ rotation: CGFloat) -> (CGFloat, Bool) {
        let step = CGFloat.pi / 4.0
        let nearest = (rotation / step).rounded() * step
        if abs(rotation - nearest) < 0.06 {
            return (nearest, true)
        }
        return (rotation, false)
    }

    private func dragHandle(id: Int64, handle: EditImageCanvasHandle, original: EditImageCanvasEntity, start: NSPoint, point: NSPoint, delta: NSPoint) {
        let referenceDelta = CGPoint(x: delta.x / viewScale, y: delta.y / viewScale)
        switch handle {
        case .scaleRotate:
            dragScaleRotate(id: id, original: original, start: start, point: point)
        case let .resize(dx, dy):
            dragResize(id: id, original: original, dx: CGFloat(dx), dy: CGFloat(dy), referenceDelta: referenceDelta)
        case .tail:
            dragTail(id: id, original: original, point: point)
        case .vectorStart, .vectorEnd, .vectorMid:
            dragVectorPoint(id: id, handle: handle, original: original, referenceDelta: referenceDelta)
        }
    }

    private func performAlignmentFeedback() {
        Platform.current.haptics.perform(.alignment, performanceTime: .now)
    }

    private func updateEntity(_ id: Int64, _ f: (inout EditImageCanvasEntity) -> Void) {
        session?.updateState(false, { state in
            state.updateEntity(id, f)
        })
    }

    private func dragScaleRotate(id: Int64, original: EditImageCanvasEntity, start: NSPoint, point: NSPoint) {
        let center = toCanvas(original.position)
        let from = CGPoint(x: start.x - center.x, y: start.y - center.y)
        let to = CGPoint(x: point.x - center.x, y: point.y - center.y)
        let scale = max(0.05, original.scale * hypot(to.x, to.y) / max(1, hypot(from.x, from.y)))
        let (rotation, snapped) = snapRotation(original.rotation + atan2(to.y, to.x) - atan2(from.y, from.x))
        if snapped && rotationGuide != rotation {
            performAlignmentFeedback()
        }
        rotationGuide = snapped ? rotation : nil
        updateEntity(id, { entity in
            entity.scale = scale
            entity.rotation = rotation
        })
    }

    private func dragResize(id: Int64, original: EditImageCanvasEntity, dx: CGFloat, dy: CGFloat, referenceDelta: CGPoint) {
        let size: CGSize
        var keepAspect = false
        switch original.content {
        case let .shape(shape):
            size = shape.size
            keepAspect = shape.type == .star
        case let .bubble(bubble):
            size = bubble.size
        default:
            return
        }
        let unrotate = CGAffineTransform(rotationAngle: -original.rotation)
        let local = referenceDelta.applying(unrotate)
        let minimum = min(imageSize.width, imageSize.height) * 0.05
        var width = max(minimum, size.width + dx * local.x / original.scale)
        var height = max(minimum, size.height + dy * local.y / original.scale)
        if dx == 0 {
            width = size.width
        }
        if dy == 0 {
            height = size.height
        }
        if keepAspect {
            let side = dy == 0 ? width : (dx == 0 ? height : max(width, height))
            width = side
            height = side
        }
        let shift = CGPoint(x: dx * (width - size.width) / 2.0 * original.scale, y: dy * (height - size.height) / 2.0 * original.scale).applying(CGAffineTransform(rotationAngle: original.rotation))
        updateEntity(id, { entity in
            entity.position = CGPoint(x: original.position.x + shift.x, y: original.position.y + shift.y)
            switch entity.content {
            case var .shape(shape):
                shape.size = NSMakeSize(width, height)
                entity.content = .shape(shape)
            case var .bubble(bubble):
                bubble.size = NSMakeSize(width, height)
                bubble.tailPosition.y = min(bubble.tailPosition.y, height)
                entity.content = .bubble(bubble)
            default:
                break
            }
        })
    }

    private func dragTail(id: Int64, original: EditImageCanvasEntity, point: NSPoint) {
        let local = toReference(point).applying(original.localTransform.inverted())
        updateEntity(id, { entity in
            guard case var .bubble(bubble) = entity.content else {
                return
            }
            let x = (local.x + bubble.size.width / 2.0) / max(1, bubble.size.width)
            let y = local.y - bubble.size.height / 2.0
            bubble.tailPosition = CGPoint(x: max(0, min(1, x)), y: max(0, min(bubble.size.height, y)))
            entity.content = .bubble(bubble)
        })
    }

    private func dragVectorPoint(id: Int64, handle: EditImageCanvasHandle, original: EditImageCanvasEntity, referenceDelta: CGPoint) {
        guard case let .vector(originalVector) = original.content else {
            return
        }
        var vector = originalVector
        switch handle {
        case .vectorStart:
            vector.start = CGPoint(x: originalVector.start.x + referenceDelta.x, y: originalVector.start.y + referenceDelta.y)
        case .vectorEnd:
            vector.end = CGPoint(x: originalVector.end.x + referenceDelta.x, y: originalVector.end.y + referenceDelta.y)
        default:
            let mid = editImageCanvasVectorMidPoint(start: originalVector.start, end: originalVector.end, mid: originalVector.mid)
            vector.mid = editImageCanvasVectorMid(start: originalVector.start, end: originalVector.end, midPoint: CGPoint(x: mid.x + referenceDelta.x, y: mid.y + referenceDelta.y))
        }
        updateEntity(id, { entity in
            entity.content = .vector(vector)
        })
    }

    func release(event: NSEvent? = nil) {
        fillTimer = nil
        guard let session else {
            dragMode = .none
            return
        }
        switch dragMode {
        case .stroke:
            if let touch = drawView.activeTouch {
                drawView.activeTouch = nil
                if touch.action == .drawArrow {
                    let multiplier = imageSize.width / max(1, touch.canvasSize.width)
                    let points = touch.lines.map { CGPoint(x: $0.x * multiplier, y: $0.y * multiplier) }
                    if editImageCanvasArrowHead(points: points, lineWidth: touch.width * multiplier, canvasSize: imageSize) == nil {
                        break
                    }
                }
                session.commitStroke(touch)
            }
        case let .move(id, _, original, wasSelected):
            if !didDrag && original.isStoryReaction {
                session.openStoryReactionPicker(id)
            } else if !didDrag && wasSelected {
                if let content = original.nextBadgeStyle() {
                    session.updateState(true) { state in
                        state.updateEntity(id) { $0.content = content }
                    }
                } else if let event {
                    session.showEntityMenu(id, event: event)
                }
            }
        default:
            break
        }
        let hadGuides = snapX || snapY || rotationGuide != nil
        snapX = false
        snapY = false
        rotationGuide = nil
        dragMode = .none
        didDrag = false
        if hadGuides {
            session.publishState()
        }
    }

    func secondaryPress(at point: CGPoint, event: NSEvent?) {
        guard let session else {
            return
        }
        let state = session.state
        guard state.editingEntityId == nil else {
            return
        }
        if let entity = hitEntity(at: point, state: state) {
            session.updateState(false, { state in
                state.selectedEntityId = entity.id
            })
            if let event {
                session.showEntityMenu(entity.id, event: event)
            }
        }
    }

    func magnify(_ magnification: CGFloat, at point: CGPoint, ended: Bool) {
        guard let session else {
            return
        }
        let state = session.state
        guard state.editingEntityId == nil else {
            return
        }
        defer {
            if ended { gestureUndoPushed = false }
        }
        let factor = 1.0 + magnification
        if let entity = state.selectedEntity, !entity.isVector {
            if !gestureUndoPushed {
                gestureUndoPushed = true
                session.beginGestureEdit()
            }
            let minimum = min(imageSize.width, imageSize.height) * 0.05
            session.updateState(false, { state in
                state.updateEntity(entity.id, { entity in
                    switch entity.content {
                    case var .shape(shape):
                        shape.size = NSMakeSize(max(minimum, shape.size.width * factor), max(minimum, shape.size.height * factor))
                        entity.content = .shape(shape)
                    case var .bubble(bubble):
                        bubble.size = NSMakeSize(max(minimum, bubble.size.width * factor), max(minimum, bubble.size.height * factor))
                        bubble.tailPosition.y *= factor
                        entity.content = .bubble(bubble)
                    case .text:
                        entity.scale = max(0.1, entity.scale * factor)
                    default:
                        entity.scale = max(0.05, entity.scale * factor)
                    }
                })
            })
        } else if state.selectedEntity == nil {
            setZoom(zoom * factor, anchor: point)
        }
    }

    func rotate(_ degrees: CGFloat, ended: Bool) {
        guard let session else {
            return
        }
        let state = session.state
        guard state.editingEntityId == nil, let entity = state.selectedEntity, !entity.isVector else {
            return
        }
        defer {
            if ended { gestureUndoPushed = false }
        }
        if !gestureUndoPushed {
            gestureUndoPushed = true
            session.beginGestureEdit()
        }
        let delta = -degrees * .pi / 180.0
        session.updateState(false, { state in
            state.updateEntity(entity.id, { entity in
                entity.rotation += delta
            })
        })
    }

    func scroll(_ dx: CGFloat, _ dy: CGFloat) {
        guard zoom > 1 else {
            return
        }
        zoomOffset = CGPoint(x: zoomOffset.x + dx, y: zoomOffset.y + dy)
        clampZoomOffset()
        layoutContent()
        if selectedEntity != nil {
            session?.publishState()
        }
    }

    func drop(pasteboard name: String) {
        let pasteboard = Platform.current.pasteboard(named: name)
        guard isolatedImagePasteboardHasImage(pasteboard) else { return }
        isolatedImage(pasteboard: pasteboard) { [weak self] image in
            guard let self, self.window != nil,
                  let cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            self.session?.addSticker(cgImage)
        }
    }

    func makeSnapshot(image: CGImage, state: EditImageCanvasState) -> CGImage? {
        let size = contentFrame.size
        guard size.width > 0, size.height > 0 else { return nil }
        let media = EditImageCanvasMedia(photo: image)
        media.blurImage = drawView.blurImage
        guard let sampling = media.makeSurface(size: size, scale: 1, sampling: true) else { return nil }
        media.update(state)
        return LoomLayerSnapshot.image(of: sampling, space: deviceColorSpace)
    }
}

private final class EditImageCanvasHostedLayer: LoomHostedLayer {
    let layer: CALayer
    private let resized: (CGSize) -> Void

    init(_ layer: CALayer, resized: @escaping (CGSize) -> Void) {
        self.layer = layer
        self.resized = resized
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        resized(size)
    }
}
