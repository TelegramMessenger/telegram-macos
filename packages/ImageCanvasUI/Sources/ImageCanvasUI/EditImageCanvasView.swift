import ImageDecodeXPC; import PlatformServices
import CanvasMetrics; import InputDataUI
import Colors; import FoundationUtils
import LoomUI
import ColorPalette
import LoomCore
import TelegramTheme

final class EditImageCanvasMedia: LoomImageSource {
    let cache = EditImageCanvasTextLayoutCache()
    let animator = EditImageCanvasStickerAnimator()
    private let photo: LoomPixelImage?
    private var touches: [EditImageDrawTouch] = []
    private var entities: [EditImageCanvasEntity] = []
    private var frames: [Int64: LoomPixelImage] = [:]
    private var revisions: [Int64: Int] = [:]
    private var revision = 0
    private var sequence = 0
    private var painting: LoomPixelImage?
    private weak var host: LoomLayerHost?
    var blurImage: LoomPixelImage? {
        didSet {
            if oldValue !== blurImage { invalidatePaint() }
        }
    }
    var activeTouch: EditImageDrawTouch? {
        didSet { updateStroke() }
    }

    init(photo: LoomPixelImage? = nil) {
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

    func overlay(_ items: [EditImageCanvasEntity], size: CGSize, scale: CGFloat = 1) -> LoomLayerHost? {
        guard let surface = makeSurface(size: size, scale: scale, sampling: false) else { return nil }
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

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if name == "photo" {
            update(photo, false)
        } else if name.hasPrefix("theme:") {
            update(TelegramThemeImage(rawValue: String(name.dropFirst(6))).flatMap { themeImage($0).cgImage }, false)
        } else if name.hasPrefix("asset."), let key = name.split(separator: ".").dropFirst().first, let id = Int64(key),
                  let entity = entities.first(where: { $0.id == id }),
                  let suffix = name.split(separator: ":").last, let zoom = Double(suffix), zoom.isFinite, zoom > 0 {
            let draw = { [self] in update(editImageCanvasAsset(entity, cache: cache, frame: frames[id], scale: scale * zoom), false) }
            draw()
            #if os(Linux) || os(Windows)
            // The canvas asks from inside its own frame, where a text, a page itself, loses its letters: give it again after the frame.
            if case .text = entity.content { DispatchQueue.main.async(execute: draw) }
            #endif
        } else if name.hasPrefix("paint.") || name.hasPrefix("combined.") {
            if painting == nil, !touches.isEmpty { painting = EditImageCanvasPaint.image(touches, size: size, scale: scale, blur: blurImage) }
            let active = name.hasPrefix("combined.") ? activeTouch : nil
            update(active.map { EditImageCanvasPaint.image([$0], size: size, scale: scale, blur: blurImage, over: painting) } ?? painting, false)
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

    private var placement: CanvasPlacement {
        CanvasPlacement(origin: contentFrame.origin, viewScale: contentFrame.width / max(1, entity.referenceSize.width),
            position: entity.position, rotation: entity.rotation, scale: entity.scale)
    }

    func toCanvas(_ point: CGPoint) -> CGPoint { placement.canvas(point) }

    func handles() -> [(EditImageCanvasHandle, CGPoint)] {
        switch entity.content {
        case let .vector(vector):
            let mid = editImageCanvasVectorMidPoint(start: vector.start, end: vector.end, mid: vector.mid)
            return [(.vectorStart, toCanvas(vector.start)), (.vectorEnd, toCanvas(vector.end)), (.vectorMid, toCanvas(mid))]
        case .text, .sticker, .location, .link, .reaction, .weather:
            return placement.edgeHandles(entity.selectionLocalRect(textSize: textSize).size, inset: outlineInset).map { (.scaleRotate, $0) }
        case let .shape(shape): return resizeHandles(size: shape.size)
        case let .bubble(bubble):
            return resizeHandles(size: bubble.size) + [(.tail, placement.tailHandle(bubble.size, tail: bubble.tailPosition, mirrored: entity.mirrored))]
        }
    }

    private func resizeHandles(size: CGSize) -> [(EditImageCanvasHandle, CGPoint)] {
        placement.resizeHandles(size).map { (.resize($0.dx, $0.dy), $0.point) }
    }

    private var outlineInset: CGFloat {
        switch entity.content {
        case .sticker: return 18
        case .text: return 15
        default: return 5.5
        }
    }

    var outline: (shape: String, center: CGPoint, size: CGSize)? {
        switch entity.content {
        case .text, .sticker, .location, .link, .reaction, .weather:
            let size = placement.outline(entity.selectionLocalRect(textSize: textSize).size, inset: outlineInset)
            let shape = entity.sticker != nil || entity.isStoryReaction ? "ellipse" : "rounded"
            return (shape, toCanvas(entity.position), size)
        default: return nil
        }
    }
}

final class EditImageCanvasTextEditor: PlatformTextEditorHost {
    private(set) lazy var input: PlatformTextEditor = {
        guard let editors = Platform.textEditors else { preconditionFailure("Missing platform text editor") }
        return editors.makeEditor(size: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude), attributes: [:], rules: self)
    }()
    var responder: LoomFocusTarget? { input.surface as? LoomFocusTarget }
    var attributesKey: EditImageCanvasEntity.Text?
    private weak var area: EditImageCanvasArea?

    init(_ area: EditImageCanvasArea) {
        self.area = area
        input.host = self
        input.keepTextAsTyped()
        input.showsFocusRing = false
    }

    func handleEditorKey(_ event: PlatformInputEvent, insertNewline: () -> Void) -> Bool {
        guard event.isReturn(withCommand: true) else { return false }
        area?.session?.finishTextEditing(commit: true)
        return true
    }

    func editorTextChanged() { area?.session?.updateEditorText(input.string) }

    func showEditorMenu(_ commands: [PlatformTextCommand], event: PlatformInputEvent) -> Bool {
        let edits = commands.filter { $0.kind != .paste || Platform.current.pasteboard.hasString }
        guard !edits.isEmpty, let view = input.surface as? LoomView else { return false }
        view.showMenu(LoomMenuHost.editingItems(edits), event: event)
        return true
    }
}

private enum EditImageCanvasDragMode {
    case none
    case stroke
    case move(id: Int64, start: CGPoint, original: EditImageCanvasEntity, wasSelected: Bool)
    case handle(id: Int64, handle: EditImageCanvasHandle, start: CGPoint, original: EditImageCanvasEntity)
}

final class EditImageCanvasArea {
    let drawView: EditImageCanvasMedia
    private let stage = EditImageCanvasStage()
    private let captions = LoomHostedArtwork(playsMedia: false)
    private var surface: LoomLayerHost?
    private var viewport: CanvasViewport
    weak var host: LoomView?
    private(set) var selectedEntity: EditImageCanvasEntity?
    private(set) var snapX = false
    private(set) var snapY = false
    private(set) var rotationGuide: CGFloat?
    private var publishedSize: CGSize = .zero
    private var caption: LoomLayerHost?
    private(set) var textEditor: EditImageCanvasTextEditor?
    private var editorScale: CGFloat = 1
    weak var session: EditImageCanvasSession?

    private var dragMode: EditImageCanvasDragMode = .none
    private var didDrag = false
    private var fillTimer: Timer? { willSet { fillTimer?.invalidate() } }
    private var gestureUndoPushed = false

    init(size: CGSize, image: LoomPixelImage) {
        viewport = CanvasViewport(size: size, imageSize: image.size)
        self.drawView = EditImageCanvasMedia(photo: image)
        (stage.nativeContent as? LoomPlatformLayer)?.masksToBounds = true
        surface = drawView.makeSurface(size: .zero, scale: System.backingScale, sampling: false)
        if let surface { (stage.nativeContent as? LoomPlatformLayer)?.addSublayer(surface.layer) }
        layoutContent()
        stage.resized = { [weak self] size in self?.resize(size) }
        stage.played = { [drawView] in drawView.animator.isActive = $0 }
    }

    func layer(for name: String) -> LoomHostedLayer? {
        switch name {
        case "canvas:area": return stage
        case "canvas:caption": return captions
        default: return nil
        }
    }

    var window: LoomHostWindow? { host?.window }

    private var hostRect: CGRect? {
        guard let host, let element = host.element(id: "canvas-area") else { return nil }
        return host.rect(of: element)
    }

    func hostRect(_ rect: CGRect) -> CGRect {
        rect.offsetBy(dx: hostRect?.minX ?? 0, dy: hostRect?.minY ?? 0)
    }

    func localPoint(fromWindow point: CGPoint) -> CGPoint? {
        guard let host, let rect = hostRect else { return nil }
        let local = host.convert(point, from: nil)
        return rect.contains(local) ? CGPoint(x: local.x - rect.minX, y: local.y - rect.minY) : nil
    }

    func resize(_ size: CGSize) {
        guard self.size != size else { return }
        viewport.size = size
        layoutContent()
        if selectedEntity != nil, publishedSize != size {
            publishedSize = size
            DispatchQueue.main.async { [weak self] in
                self?.session?.publishState()
            }
        }
    }

    var size: CGSize { viewport.size }
    var imageSize: CGSize { viewport.imageSize }
    var zoom: CGFloat { viewport.zoom }
    var contentFrame: CGRect { viewport.contentFrame }
    var viewScale: CGFloat { viewport.scale }
    var visibleReferenceCenter: CGPoint { toReference(viewport.center) }

    deinit {
        fillTimer?.invalidate()
        textEditor?.input.surface.removeFromSuperview()
    }

    func toReference(_ point: CGPoint) -> CGPoint { viewport.reference(point) }

    func toCanvas(_ point: CGPoint) -> CGPoint { viewport.canvas(point) }

    func setZoom(_ value: CGFloat, anchor: CGPoint?) {
        viewport.setZoom(value, anchor: anchor)
        layoutContent()
        session?.publishState()
    }

    private func layoutContent() {
        let frame = contentFrame
        withoutLayerActions { surface?.layer.position = frame.origin }
        drawView.resize(frame.size)
    }

    var selection: EditImageCanvasSelection? {
        guard let entity = selectedEntity else { return nil }
        return EditImageCanvasSelection(entity: entity, contentFrame: contentFrame, textSize: { [weak self] text, referenceSize in
            return self?.drawView.cache.boxSize(for: text, referenceSize: referenceSize) ?? .zero
        })
    }

    func update(state: EditImageCanvasState) {
        drawView.update(state)
        selectedEntity = state.editingEntityId == nil ? state.selectedEntity : nil
        publishedSize = size
        if let editingId = state.editingEntityId, let entity = state.entity(editingId), let text = entity.text {
            let starting = textEditor == nil
            if starting, Platform.textEditors != nil {
                let editor = EditImageCanvasTextEditor(self)
                host?.attachSlot(editor.input.surface, below: nil)
                textEditor = editor
            }
            if let editor = textEditor {
                applyEditor(editor, entity: entity, text: text, resetString: starting)
                if starting { host?.window?.makeFirstResponder(editor.responder) }
            }
        } else if textEditor != nil {
            stopEditor()
        }
    }

    private func applyEditor(_ editor: EditImageCanvasTextEditor, entity: EditImageCanvasEntity, text: EditImageCanvasEntity.Text, resetString: Bool) {
        let input = editor.input, content = input.layout
        let unit = EditImageCanvasMetrics.unit(entity.referenceSize)
        let layout = drawView.cache.layout(for: entity.id, text: text, referenceSize: entity.referenceSize)
        let placement = layout.placement(in: size, scale: viewScale * entity.scale, locked: resetString ? nil : editorScale)
        editorScale = placement.dimension("scale")
        let k = editorScale
        var key = text
        key.string = ""
        if resetString || editor.attributesKey != key {
            editor.attributesKey = key
            var paragraph = PlatformParagraph()
            paragraph.alignment = text.alignment.platformAlignment
            var attributes: [NSAttributedString.Key: Any] = [.font: text.font.font(size: layout.metrics.dimension("size") * k),
                .foregroundColor: layout.color.ink, .paragraphStyle: paragraph.attribute]
            if case let .record(shade) = layout.metrics["shade"] {
                attributes[PlatformTextShadow.key] = PlatformTextShadow(color: PlatformColor.black.withAlphaComponent(shade.dimension("alpha")),
                    offset: CGSize(width: 0, height: -shade.dimension("y") * k), blur: shade.dimension("blur") * k).attribute
            }
            content.linePadding = layout.metrics.dimension("padding") * k
            input.caretColor = layout.metrics.layoutName("cursor") == "accent" ? nightAccentPalette.accent : .white
            input.defaultAttributes = attributes
            if resetString {
                content.text.setAttributedString(NSAttributedString(string: text.string, attributes: attributes))
                input.setSelectedRange(NSRange(location: content.text.length, length: 0))
            } else {
                content.text.setAttributes(attributes, range: NSRange(location: 0, length: content.text.length))
            }
            input.typingAttributes = attributes
        }

        let rect = placement.frame("frame")
        content.size = CGSize(width: rect.width, height: CGFloat.greatestFiniteMagnitude)
        input.surface.frame = hostRect(rect)
        caption?.layer.removeFromSuperlayer()
        caption = EditImageCanvasTextLayout.caption(text, fragments: EditImageCanvasTextLayout.lineFragments(content.lineFragments), size: rect.size, unit: unit * k, scale: System.backingScale)
        if let layer = caption?.layer {
            layer.position = rect.origin
            (captions.nativeContent as? LoomPlatformLayer)?.addSublayer(layer)
        }
        input.redraw(afterEdit: false)
    }

    private func stopEditor() {
        if let editor = textEditor, let window = host?.window, window.focusTarget === editor.responder { window.makeFirstResponder(nil) }
        textEditor?.input.surface.removeFromSuperview()
        textEditor = nil
        caption?.layer.removeFromSuperlayer()
        caption = nil
    }

    private func textSize(_ text: EditImageCanvasEntity.Text, _ referenceSize: CGSize) -> CGSize {
        return drawView.cache.boxSize(for: text, referenceSize: referenceSize)
    }

    func hitEntity(at point: CGPoint, state: EditImageCanvasState) -> EditImageCanvasEntity? {
        let reference = toReference(point)
        let tolerance = 8.0 / max(0.0001, viewScale)
        for entity in state.entities.reversed() {
            if entity.contains(reference, tolerance: tolerance, textSize: textSize) { return entity }
        }
        return nil
    }

    private func hitHandle(at point: CGPoint) -> EditImageCanvasHandle? {
        for (handle, position) in (selection?.handles() ?? []).reversed() {
            if hypot(position.x - point.x, position.y - point.y) <= 12 { return handle }
        }
        return nil
    }

    func pointer(_ phase: String, at point: CGPoint) {
        let event = Platform.current.input.currentEvent
        switch phase {
        case "down": press(at: point, clickCount: event?.clickCount ?? 1)
        case "drag": drag(to: point)
        case "up": release(event: event)
        case "menu": secondaryPress(at: point, event: event)
        default: break
        }
    }

    func press(at point: CGPoint, clickCount: Int = 1) {
        guard let session else { return }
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
        let frame = contentFrame
        let point = CGPoint(x: location.x - frame.minX, y: location.y - frame.minY)
        let width = EditImageCanvasMetrics.strokeWidth(tool: tool, size: state.toolState.size / zoom, canvasSize: imageSize) * viewScale
        let color = tool.hasColor ? state.drawingColor : EditImageCanvasColor.white
        drawView.activeTouch = EditImageDrawTouch(action: tool.action, point: point, canvasSize: frame.size, color: color.platformColor, width: width)
        dragMode = .stroke

        let timer = Timer(fire: Date(timeIntervalSinceNow: 0.7), interval: 0.7, repeats: false) { [weak self] _ in
            self?.fillCanvas()
        }
        fillTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func fillCanvas() {
        fillTimer = nil
        guard case .stroke = dragMode, let touch = drawView.activeTouch, touch.lines.count == 1, let session else { return }
        let state = session.state
        let action: EditImageDrawTouch.Action
        var color = state.toolState.color
        switch state.tool {
        case .eraser: action = .eraseAll
        case .blur: action = .blurAll
        case .marker:
            action = .fill
            color = color.withAlpha(color.alpha * 0.7)
        default: action = .fill
        }
        let fill = EditImageDrawTouch(action: action, point: touch.lines[0], canvasSize: touch.canvasSize, color: color.platformColor, width: touch.width)
        drawView.activeTouch = nil
        dragMode = .none
        session.commitStroke(fill)
    }

    func drag(to point: CGPoint) {
        guard let session else { return }
        switch dragMode {
        case .none: break
        case .stroke:
            guard let touch = drawView.activeTouch else { return }
            let drawPoint = CGPoint(x: point.x - contentFrame.minX, y: point.y - contentFrame.minY)
            let state = session.state
            if let last = touch.lines.last, hypot(last.x - drawPoint.x, last.y - drawPoint.y) < state.tool.filterDistance { return }
            fillTimer = nil
            touch.addPoint(drawPoint)
            drawView.updateStroke()
        case let .move(id, start, original, _):
            let delta = CGPoint(x: point.x - start.x, y: point.y - start.y)
            if !didDrag && hypot(delta.x, delta.y) < 2 { return }
            if !didDrag {
                didDrag = true
                session.beginGestureEdit()
            }
            moveEntity(id: id, original: original, delta: delta)
        case let .handle(id, handle, start, original):
            let delta = CGPoint(x: point.x - start.x, y: point.y - start.y)
            if !didDrag {
                didDrag = true
                session.beginGestureEdit()
            }
            dragHandle(id: id, handle: handle, original: original, start: start, point: point, delta: delta)
        }
    }

    private func moveEntity(id: Int64, original: EditImageCanvasEntity, delta: CGPoint) {
        let offset = CGPoint(x: delta.x / viewScale, y: delta.y / viewScale)
        if case var .vector(vector) = original.content {
            vector.start = CGPoint(x: vector.start.x + offset.x, y: vector.start.y + offset.y)
            vector.end = CGPoint(x: vector.end.x + offset.x, y: vector.end.y + offset.y)
            updateEntity(id, { entity in
                entity.content = .vector(vector)
            })
            return
        }
        let (position, snapX, snapY) = CanvasManipulation.moved(original.position, by: offset, in: viewport)
        if (snapX && !self.snapX) || (snapY && !self.snapY) { performAlignmentFeedback() }
        self.snapX = snapX
        self.snapY = snapY
        updateEntity(id, { entity in
            entity.position = position
        })
    }

    private func dragHandle(id: Int64, handle: EditImageCanvasHandle, original: EditImageCanvasEntity, start: CGPoint, point: CGPoint, delta: CGPoint) {
        let referenceDelta = CGPoint(x: delta.x / viewScale, y: delta.y / viewScale)
        switch handle {
        case .scaleRotate: dragScaleRotate(id: id, original: original, start: start, point: point)
        case let .resize(dx, dy): dragResize(id: id, original: original, dx: dx, dy: dy, referenceDelta: referenceDelta)
        case .tail: dragTail(id: id, original: original, point: point)
        case .vectorStart, .vectorEnd, .vectorMid: dragVectorPoint(id: id, handle: handle, original: original, referenceDelta: referenceDelta)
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

    private func dragScaleRotate(id: Int64, original: EditImageCanvasEntity, start: CGPoint, point: CGPoint) {
        let (scale, rotation, snapped) = CanvasManipulation.turned(scale: original.scale, rotation: original.rotation,
            around: toCanvas(original.position), from: start, to: point)
        if snapped && rotationGuide != rotation { performAlignmentFeedback() }
        rotationGuide = snapped ? rotation : nil
        updateEntity(id, { entity in
            entity.scale = scale
            entity.rotation = rotation
        })
    }

    private func dragResize(id: Int64, original: EditImageCanvasEntity, dx: Int, dy: Int, referenceDelta: CGPoint) {
        let size: CGSize
        var keepAspect = false
        switch original.content {
        case let .shape(shape):
            size = shape.size
            keepAspect = shape.type == .star
        case let .bubble(bubble): size = bubble.size
        default: return
        }
        let (resized, shift) = CanvasManipulation.resized(size, dx: dx, dy: dy, by: referenceDelta, scale: original.scale, rotation: original.rotation,
            minimum: CanvasManipulation.minimumSide(imageSize), keepsAspect: keepAspect)
        updateEntity(id, { entity in
            entity.position = CGPoint(x: original.position.x + shift.x, y: original.position.y + shift.y)
            switch entity.content {
            case var .shape(shape):
                shape.size = resized
                entity.content = .shape(shape)
            case var .bubble(bubble):
                bubble.size = resized
                bubble.tailPosition.y = min(bubble.tailPosition.y, resized.height)
                entity.content = .bubble(bubble)
            default: break
            }
        })
    }

    private func dragTail(id: Int64, original: EditImageCanvasEntity, point: CGPoint) {
        let local = toReference(point).applying(original.localTransform.inverted())
        updateEntity(id, { entity in
            guard case var .bubble(bubble) = entity.content else { return }
            bubble.tailPosition = CanvasManipulation.tail(at: local, of: bubble.size)
            entity.content = .bubble(bubble)
        })
    }

    private func dragVectorPoint(id: Int64, handle: EditImageCanvasHandle, original: EditImageCanvasEntity, referenceDelta: CGPoint) {
        guard case let .vector(originalVector) = original.content else { return }
        var vector = originalVector
        switch handle {
        case .vectorStart: vector.start = CGPoint(x: originalVector.start.x + referenceDelta.x, y: originalVector.start.y + referenceDelta.y)
        case .vectorEnd: vector.end = CGPoint(x: originalVector.end.x + referenceDelta.x, y: originalVector.end.y + referenceDelta.y)
        default:
            let mid = editImageCanvasVectorMidPoint(start: originalVector.start, end: originalVector.end, mid: originalVector.mid)
            vector.mid = editImageCanvasVectorMid(start: originalVector.start, end: originalVector.end, midPoint: CGPoint(x: mid.x + referenceDelta.x, y: mid.y + referenceDelta.y))
        }
        updateEntity(id, { entity in
            entity.content = .vector(vector)
        })
    }

    func release(event: PlatformInputEvent? = nil) {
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
                    if editImageCanvasArrowHead(points: points, lineWidth: touch.width * multiplier, canvasSize: imageSize) == nil { break }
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
        default: break
        }
        let hadGuides = snapX || snapY || rotationGuide != nil
        snapX = false
        snapY = false
        rotationGuide = nil
        dragMode = .none
        didDrag = false
        if hadGuides { session.publishState() }
    }

    private var idleSession: EditImageCanvasSession? { session?.state.editingEntityId == nil ? session : nil }

    func secondaryPress(at point: CGPoint, event: PlatformInputEvent?) {
        guard let session = idleSession else { return }
        let state = session.state
        if let entity = hitEntity(at: point, state: state) {
            session.updateState(false, { state in
                state.selectedEntityId = entity.id
            })
            if let event { session.showEntityMenu(entity.id, event: event) }
        }
    }

    func magnify(_ magnification: CGFloat, at point: CGPoint, ended: Bool) {
        guard let session = idleSession else { return }
        let state = session.state
        defer {
            if ended { gestureUndoPushed = false }
        }
        let factor = 1.0 + magnification
        if let entity = state.selectedEntity, !entity.isVector {
            if !gestureUndoPushed {
                gestureUndoPushed = true
                session.beginGestureEdit()
            }
            let minimum = CanvasManipulation.minimumSide(imageSize)
            session.updateState(false, { state in
                state.updateEntity(entity.id, { entity in
                    switch entity.content {
                    case var .shape(shape):
                        shape.size = CanvasManipulation.magnified(shape.size, by: factor, minimum: minimum)
                        entity.content = .shape(shape)
                    case var .bubble(bubble):
                        bubble.size = CanvasManipulation.magnified(bubble.size, by: factor, minimum: minimum)
                        bubble.tailPosition.y *= factor
                        entity.content = .bubble(bubble)
                    case .text: entity.scale = max(0.1, entity.scale * factor)
                    default: entity.scale = max(0.05, entity.scale * factor)
                    }
                })
            })
        } else if state.selectedEntity == nil {
            setZoom(zoom * factor, anchor: point)
        }
    }

    func rotate(_ degrees: CGFloat, ended: Bool) {
        guard let session = idleSession, let entity = session.state.selectedEntity, !entity.isVector else { return }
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
        guard zoom > 1 else { return }
        viewport.scroll(dx, dy)
        layoutContent()
        if selectedEntity != nil { session?.publishState() }
    }

    func drop(pasteboard name: String) {
        let pasteboard = Platform.current.pasteboard(named: name)
        guard isolatedImagePasteboardHasImage(pasteboard) else { return }
        isolatedImage(pasteboard: pasteboard) { [weak self] image in
            guard let self, self.window != nil,
                  let image else { return }
            self.session?.addSticker(image)
        }
    }

    func makeSnapshot(image: LoomPixelImage, state: EditImageCanvasState) -> LoomPixelImage? {
        let size = contentFrame.size
        guard size.width > 0, size.height > 0 else { return nil }
        let media = EditImageCanvasMedia(photo: image)
        media.blurImage = drawView.blurImage
        guard let sampling = media.makeSurface(size: size, scale: 1, sampling: true) else { return nil }
        media.update(state)
        return LoomArtwork.image(of: sampling, space: deviceColorSpace)
    }
}

final class EditImageCanvasAnimatedPhoto: LoomHostedArtwork {
    private final class Still: SimpleLayer {
        var place: (() -> Void)?
        override func layoutSublayers() { place?() }
    }

    let media = EditImageCanvasMedia()
    private(set) var stickers: LoomLayerHost?
    private var size = CGSize.zero
    private let still = Still()

    init() {
        super.init(still)
        still.contentsGravity = .resizeAspect
        still.place = { [weak self] in self?.place() }
    }

    func show(_ photo: LoomPixelImage, _ entities: [EditImageCanvasEntity]) {
        guard let stickers = media.overlay(entities, size: photo.size, scale: still.contentsScale) else { return }
        (self.stickers, size) = (stickers, photo.size)
        withoutLayerActions {
            still.contents = photo
            still.addSublayer(stickers.layer)
            place()
        }
        media.animator.update(entities: entities.filter { $0.sticker != nil }, width: photo.size.width)
    }

    private func place() {
        guard let stickers, still.bounds.width > 0, still.bounds.height > 0 else { return }
        let fit = min(still.bounds.width / size.width, still.bounds.height / size.height), fitted = CGSize(width: size.width * fit, height: size.height * fit)
        withoutLayerActions {
            stickers.scale = still.contentsScale
            media.resize(fitted)
            stickers.layer.position = CGPoint(x: (still.bounds.width - fitted.width) / 2, y: (still.bounds.height - fitted.height) / 2)
        }
    }

    override func playbackChanged() { media.animator.isActive = isPlayable }
}

private final class EditImageCanvasStage: LoomSlotArtwork {
    var resized: ((CGSize) -> Void)?, played: ((Bool) -> Void)?

    override func playbackChanged() { played?(isPlayable) }
    override func arrangeSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, theme: LoomTheme) { resized?(size) }
}
