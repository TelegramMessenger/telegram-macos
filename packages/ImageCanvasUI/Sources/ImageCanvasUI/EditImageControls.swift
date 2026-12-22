import ImageDecodeXPC
import FoundationUtils
import Cocoa
import LoomAppKit
import LoomUI
import SwiftSignalKit
import TelegramTheme
import TelegramMediaImages

private let editImageCanvasSourceQueue = DispatchQueue(label: "org.telegram.EditImageCanvasSources", qos: .userInitiated)

public struct EditedImageData : Equatable {

    public enum UndoRedoAction : Equatable {
        case images([Image], AnyHashable?)
    }

    public struct Image : Equatable {
        public let url: URL
        public let img: NSImage
        public let stableId: AnyHashable
        public var rect: NSRect
        public var multiplier: CGSize = NSMakeSize(1, 1)
        public var rotation: CGFloat

        public init(url: URL, img: NSImage, stableId: AnyHashable, rect: NSRect, multiplier: CGSize = NSMakeSize(1, 1), rotation: CGFloat) {
            self.url = url
            self.img = img
            self.stableId = stableId
            self.rect = rect
            self.multiplier = multiplier
            self.rotation = rotation
        }

        public init(url: URL, image: CGImage, stableId: AnyHashable, rect: NSRect, multiplier: CGSize, rotation: CGFloat) {
            self.init(url: url, img: NSImage(cgImage: image, size: image.size), stableId: stableId, rect: rect, multiplier: multiplier, rotation: rotation)
        }
    }

    public var originalUrl: URL
    public var selectedRect: NSRect = .zero {
        didSet { selectedPixelRect = nil }
    }
    var selectedPixelRect: CGRect?
    public var orientation: CGImagePropertyOrientation?
    public var dimensions: String = "none"
    public var isHorizontalFlipped: Bool = false
    public var paintings: [EditImageDrawTouch] = []
    public var entities: [EditImageCanvasEntity] = []
    public var selectedImage: AnyHashable?
    public var images: [Image] = []

    public var undo: [UndoRedoAction] = []
    public var redo: [UndoRedoAction] = []

    public init(originalUrl: URL, selectedRect: NSRect = .zero, orientation: CGImagePropertyOrientation? = nil, dimensions: String = "none", isHorizontalFlipped: Bool = false, paintings: [EditImageDrawTouch] = [], entities: [EditImageCanvasEntity] = [], images: [Image] = []) {
        self.originalUrl = originalUrl
        self.selectedRect = selectedRect
        self.orientation = orientation
        self.dimensions = dimensions
        self.isHorizontalFlipped = isHorizontalFlipped
        self.paintings = paintings
        self.entities = entities
        self.images = images
    }

    public var hasntData: Bool {
        return orientation == nil && dimensions == "none" && !isHorizontalFlipped && paintings.isEmpty && entities.isEmpty && images.isEmpty
    }

    public var hasAnimatedStickers: Bool {
        return entities.contains(where: { $0.sticker?.animation != nil })
    }

    public func makeImage(_ image: CGImage, interface: Bool, applyPainting: Bool = true) -> CGImage {
        return EditedImageData.makeImage(image, data: self, interface: interface, applyPainting: applyPainting) ?? image
    }

    var angle: CGFloat { orientation == .right ? 90 : orientation == .left ? -90 : orientation == .down ? 180 : 0 }

    func canvasPage(_ image: CGImage, crop: CGRect, overlays: Bool, paint: Bool) -> Data? {
        let size = exportImageSize(image.size)
        var box = CGRect(origin: .zero, size: crop.integral.size)
        guard !box.isEmpty, size.bounds.contains(crop.integral) else { return nil }
        let bytes = NSMutableData()
        guard let sink = CGDataConsumer(data: bytes), let page = CGContext(consumer: sink, mediaBox: &box, nil) else { return nil }
        page.beginPDFPage(nil)
        page.translateBy(x: -crop.integral.minX, y: crop.integral.maxY - size.height)
        page.saveGState()
        page.translateBy(x: size.width / 2, y: size.height / 2)
        if isHorizontalFlipped { page.scaleBy(x: -1, y: 1) }
        page.rotate(by: angle * .pi / 180)
        page.translateBy(x: -image.size.width / 2, y: -image.size.height / 2)
        page.draw(image, in: image.size.bounds)
        if paint && (!paintings.isEmpty || !entities.isEmpty) {
            let strokes = paintings[(paintings.lastIndex { $0.action == .eraseAll }.map { $0 + 1 } ?? 0)...]
            let needsBlur = strokes.contains { $0.action == .blur || $0.action == .blurAll }
            let blur = needsBlur ? editImageCanvasBlurredImage(image) : nil
            guard !needsBlur || blur != nil else { page.endPDFPage(); page.closePDF(); return nil }
            page.translateBy(x: 0, y: image.size.height)
            page.scaleBy(x: 1, y: -1)
            let erasers = strokes.indices.filter { strokes[$0].action == .clear }
            for index in strokes.indices where strokes[index].action != .clear {
                page.saveGState()
                for clear in erasers where clear > index { clipCanvasEraser(strokes[clear], size: image.size, context: page) }
                applyPaint(strokes[index], for: page, imageSize: image.size, blurImage: blur)
                page.restoreGState()
            }
            applyEntities(entities, for: page, size: image.size)
        }
        page.restoreGState()
        if overlays {
            for layer in images {
                let rect = layer.rect.apply(multiplier: layer.multiplier)
                guard let bitmap = layer.img._cgImage else { page.endPDFPage(); page.closePDF(); return nil }
                page.draw(bitmap, in: CGRect(x: rect.minX, y: size.height - rect.maxY, width: rect.width, height: rect.height))
            }
        }
        page.endPDFPage()
        page.closePDF()
        return bytes as Data
    }

    func raster(_ image: CGImage, crop: CGRect? = nil, paint: Bool = true) -> CGImage? {
        if crop == nil, orientation == nil, !isHorizontalFlipped, !paint || (paintings.isEmpty && entities.isEmpty) { return image }
        let rect = crop ?? exportImageSize(image.size).bounds
        guard let page = canvasPage(image, crop: rect, overlays: crop != nil, paint: paint),
              let result = isolatedCGImage(data: page, maxPixelSize: ImageDecodeLimits.maximumSide,
                                           preservingSourceColorSpace: image.bitmapInfo.contains(.floatComponents)),
              result.size == rect.integral.size else { return nil }
        return result
    }

    fileprivate static func makeImage(_ image: CGImage, data: EditedImageData, interface: Bool, applyPainting: Bool = true) -> CGImage? {
        var image: CGImage = image
        var orientation = data.orientation
        
        if !data.paintings.isEmpty || !data.entities.isEmpty, applyPainting {
            guard let painted = drawPaint(over: image, size: image.size, paintings: data.paintings, entities: data.entities) else { return nil }
            image = painted
        }
        
        if data.isHorizontalFlipped {
            switch orientation {
            case .left?: orientation = .leftMirrored
            case .right?: orientation = .rightMirrored
            case .down?: orientation = .downMirrored
            default: orientation = nil
            }
        }
        if let orientation {
            guard let oriented = LoomImageTransform.undoOrientation(orientation, of: image) else { return nil }
            image = oriented
        } else if data.isHorizontalFlipped {
            return LoomImageTransform.undoOrientation(.upMirrored, of: image)
        }

        guard !data.images.isEmpty, !interface else { return image }
        return editImageCanvasGenerateImage(image.size, colorSpace: image.colorSpace) { size, context in
            context.clear(size.bounds)
            context.draw(image, in: size.bounds)
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
            for image in data.images {
                context.draw(image.img.precomposed(flipVertical: true), in: image.rect.apply(multiplier: image.multiplier))
            }
        }
    }

    private func videoPixels(_ size: CGSize) -> CGSize? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        return CGSize(width: max(1, floor(size.width)), height: max(1, floor(size.height)))
    }

    func videoPaintOverlay(size: CGSize) -> CGImage? {
        guard let pixels = videoPixels(size) else { return nil }
        return Self.drawPaint(over: nil, size: pixels, paintings: paintings, entities: entities)
    }

    private static func drawPaint(over image: CGImage?, size: CGSize, paintings: [EditImageDrawTouch], entities: [EditImageCanvasEntity]) -> CGImage? {
        let colorSpace = image == nil ? deviceColorSpace : image?.colorSpace
        let needsBlur = paintings.contains { $0.action == .blur || $0.action == .blurAll }
        let blurImage = needsBlur ? editImageCanvasBlurredImage(image, size: size, colorSpace: colorSpace) : nil
        guard !needsBlur || blurImage != nil else { return nil }
        var painted = false
        let result = editImageCanvasGenerateImage(size, colorSpace: colorSpace, flipped: true) { size, context in
            let rect = NSMakeRect(0, 0, size.width, size.height)
            context.clear(rect)

            if let image {
                editImageCanvasDrawUpright(image, in: rect, context: context)
            }

            if let paints = editImageCanvasGenerateImage(size, colorSpace: colorSpace, draw: { size, ctx in
                ctx.clear(rect)
                applyPaints(paintings, for: ctx, imageSize: size, blurImage: blurImage)
                applyEntities(entities, for: ctx, size: size)
            }) {
                context.draw(paints, in: rect)
                painted = true
            }

        }
        return painted ? result : nil
    }

    private func animatedStickers(for size: CGSize) -> [(id: Int64, animation: EditImageCanvasStickerAnimation, size: CGSize)] {
        entities.compactMap { entity in
            guard let sticker = entity.sticker, let animation = sticker.animation else { return nil }
            let side = max(sticker.baseSize.width, sticker.baseSize.height) * entity.scale * size.width / max(1, entity.referenceSize.width)
            return (entity.id, animation, editImageCanvasStickerRenderSize(sticker, side: side))
        }
    }

    private func prepareAnimatedLayers(_ image: CGImage?, size: CGSize, firstAnimated: (EditImageCanvasEntity) -> Bool) -> (CGImage, [EditImageCanvasEntity])? {
        guard let first = entities.firstIndex(where: firstAnimated),
              let below = Self.drawPaint(over: image, size: size, paintings: paintings, entities: Array(entities[..<first])) else { return nil }
        return (below, Array(entities[first...]))
    }

    private static func replacingStickerFrames(_ entities: [EditImageCanvasEntity], frame: (Int64) -> CGImage?) -> [EditImageCanvasEntity] {
        entities.map { entity in
            guard var sticker = entity.sticker, let image = frame(entity.id) else { return entity }
            var entity = entity
            sticker.image = image
            entity.content = .sticker(sticker)
            return entity
        }
    }

    private static let videoQueue = Queue(name: "EditImageCanvasVideo")

    private static func makeVideo(_ image: CGImage, data: EditedImageData, selectedRect: NSRect, isCancelled: @escaping () -> Bool) -> URL? {
        guard data.hasAnimatedStickers, selectedRect.width >= 2, selectedRect.height >= 2 else {
            return nil
        }
        let scale = min(1, 1920 / max(selectedRect.width, selectedRect.height))
        var data = data
        var source = image
        var cropRect = selectedRect
        if scale < 1 {
            let size = NSMakeSize(max(1, round(image.size.width * scale)), max(1, round(image.size.height * scale)))
            guard let scaled = editImageCanvasGenerateImage(size, colorSpace: image.colorSpace, draw: { size, context in
                context.interpolationQuality = .high
                context.draw(image, in: NSMakeRect(0, 0, size.width, size.height))
            }) else {
                return nil
            }
            source = scaled
            cropRect = NSMakeRect(selectedRect.minX * scale, selectedRect.minY * scale, selectedRect.width * scale, selectedRect.height * scale)
            data.images = data.images.map { image in
                var image = image
                image.multiplier = NSMakeSize(image.multiplier.width * scale, image.multiplier.height * scale)
                return image
            }
        }
        cropRect = NSMakeRect(round(cropRect.minX), round(cropRect.minY), max(2, floor(cropRect.width / 2) * 2), max(2, floor(cropRect.height / 2) * 2))

        var sources: [Int64: EditImageCanvasStickerFrameSource] = [:]
        for item in data.animatedStickers(for: source.size) {
            sources[item.id] = EditImageCanvasStickerFrameSource(animation: item.animation, size: item.size)
        }
        guard let frameCount = sources.values.map(\.frameCount).max(),
              let (base, animatedEntities) = data.prepareAnimatedLayers(source, size: source.size, firstAnimated: { sources[$0.id] != nil }) else { return nil }
        let sourceList = Array(sources)
        return editImageCanvasWriteVideo(size: cropRect.size, frameCount: min(frameCount, editImageCanvasAnimationFps * 10), isCancelled: isCancelled, prepare: { range in
            var perSource = [[CGImage?]](repeating: [], count: sourceList.count)
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: sourceList.count) { index in
                let images = range.map { sourceList[index].value.image(at: $0) }
                lock.lock()
                perSource[index] = images
                lock.unlock()
            }
            return range.indices.map { offset in
                var images: [Int64: CGImage] = [:]
                for (index, item) in sourceList.enumerated() {
                    images[item.key] = perSource[index][offset - range.lowerBound]
                }
                return images
            }
        }, render: { images in
            var frameData = data
            frameData.paintings = []
            frameData.entities = replacingStickerFrames(animatedEntities) { images[$0] }
            return self.makeImage(base, data: frameData, interface: false)?.cropping(to: cropRect)
        })
    }

    public func videoOverlay(base: CGImage) -> ((Double) -> CGImage?)? {
        videoOverlay(base: base, size: base.size)
    }

    public func videoOverlay(size: CGSize) -> ((Double) -> CGImage?)? {
        guard let pixels = videoPixels(size) else { return nil }
        if let animated = videoOverlay(base: nil, size: pixels) { return animated }
        guard let overlay = Self.drawPaint(over: nil, size: pixels, paintings: paintings, entities: entities) else { return nil }
        return { _ in overlay }
    }

    private func videoOverlay(base: CGImage?, size: CGSize) -> ((Double) -> CGImage?)? {
        let animated = animatedStickers(for: size)
        let animatedIds = Set(animated.map(\.id))
        guard let (below, above) = prepareAnimatedLayers(base, size: size, firstAnimated: { animatedIds.contains($0.id) }) else { return nil }
        let lock = NSLock()
        var sources: [Int64: EditImageCanvasStickerFrameSource] = [:]
        var previousIndex = -1
        var previousFrame: CGImage?
        let prepareSources = {
            for item in animated {
                guard let source = EditImageCanvasStickerFrameSource(animation: item.animation, size: item.size) else { continue }
                lock.lock()
                sources[item.id] = source
                previousIndex = -1
                lock.unlock()
            }
        }
        if Thread.isMainThread {
            editImageCanvasSourceQueue.async(execute: prepareSources)
        } else {
            prepareSources()
        }
        return { time in
            let index = Int(max(0, time.isFinite ? time : 0) * Double(editImageCanvasAnimationFps))
            lock.lock()
            defer { lock.unlock() }
            if index == previousIndex {
                return previousFrame
            }
            let frameEntities = Self.replacingStickerFrames(above) { sources[$0]?.image(at: index) }
            let frame = Self.drawPaint(over: below, size: below.size, paintings: [], entities: frameEntities)
            previousFrame = frame
            previousIndex = index
            return frame
        }
    }

    private func exportImageSize(_ size: CGSize) -> CGSize {
        switch orientation {
        case .left, .right, .leftMirrored, .rightMirrored:
            return CGSize(width: size.height, height: size.width)
        default:
            return size
        }
    }

    private func exportData(imageSize: CGSize, selectedImageSize: CGSize) -> EditedImageData {
        let outputSize = exportImageSize(imageSize)
        var data = self
        data.images = images.map { image in
            var image = image
            image.multiplier = CGSize(width: image.multiplier.width * outputSize.width / selectedImageSize.width,
                                     height: image.multiplier.height * outputSize.height / selectedImageSize.height)
            return image
        }
        return data
    }

    public static func generateNewUrl(data: EditedImageData, selectedRect: NSRect, selectedImageSize: CGSize, drawPaintings: Bool = true, allowsAnimation: Bool = false) -> Signal<EditedImageExportResult, NoError> {
        let still: Signal<EditedImageExportResult, NoError> = Signal { subscriber in
            guard editImageExportRect(selectedRect, selectedImageSize: selectedImageSize, outputImageSize: selectedImageSize) != nil,
                  let image = isolatedEditorImage(contentsOf: data.originalUrl) else {
                subscriber.putNext(.failure)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            if selectedRect == CGRect(origin: .zero, size: selectedImageSize), data.hasntData {
                subscriber.putNext(.success(data.originalUrl))
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let exportData = data.exportData(imageSize: image.size, selectedImageSize: selectedImageSize)
            guard let crop = editImageExportRect(selectedRect, selectedImageSize: selectedImageSize, outputImageSize: exportData.exportImageSize(image.size)),
                  let cropped = exportData.raster(image, crop: crop, paint: drawPaintings) else {
                subscriber.putNext(.failure)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            if let url = editImageExportToTemp(cropped) {
                subscriber.putNext(.success(url))
            } else {
                subscriber.putNext(.failure)
            }
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(resourcesQueue)

        guard allowsAnimation, drawPaintings, data.hasAnimatedStickers,
              editImageExportRect(selectedRect, selectedImageSize: selectedImageSize, outputImageSize: selectedImageSize) != nil else {
            return still
        }
        let video = renderAnimatedPhoto(data: data) {
            isolatedEditorImage(contentsOf: data.originalUrl)
        } selectedRect: { image in
            editImageExportRect(selectedRect, selectedImageSize: selectedImageSize, outputImageSize: data.exportImageSize(image.size)) ?? .zero
        } exportData: { image in
            data.exportData(imageSize: image.size, selectedImageSize: selectedImageSize)
        }
        return video |> mapToSignal { url in
            if let url {
                EditedPhotoVideos.shared.add(path: url.path)
                return .single(.success(url))
            }
            return .single(.failure)
        }
    }

    public func renderAnimatedPhoto(_ image: CGImage) -> Signal<URL?, NoError> {
        return Self.renderAnimatedPhoto(data: self, image: { image }, selectedRect: { CGRect(origin: .zero, size: $0.size) })
    }

    private static func renderAnimatedPhoto(data: EditedImageData, image: @escaping () -> CGImage?,
                                            selectedRect: @escaping (CGImage) -> CGRect,
                                            exportData: ((CGImage) -> EditedImageData)? = nil) -> Signal<URL?, NoError> {
        return Signal { subscriber in
            let cancelled = Atomic(value: false)
            videoQueue.async {
                let isCancelled = { cancelled.with { $0 } }
                let url = image().flatMap { self.makeVideo($0, data: exportData?($0) ?? data, selectedRect: selectedRect($0), isCancelled: isCancelled) }
                if isCancelled() {
                    if let url {
                        try? FileManager.default.removeItem(at: url)
                    }
                    return
                }
                subscriber.putNext(url)
                subscriber.putCompletion()
            }
            return ActionDisposable {
                _ = cancelled.swap(true)
            }
        }
    }

}

func editCanvasImage(_ name: String) -> NSImage? {
    TelegramVectorIcons.image(named: name)
}

extension EditedImageData {
    func strokeAngle(restoring: Bool) -> CGFloat {
        restoring ? -angle * (isHorizontalFlipped && abs(angle) == 90 ? 3 : 1) : angle
    }
}

extension EditImageCanvasEntity {
    func transform(_ data: EditedImageData, restore: Bool = false) -> Self {
        transformed(angle: data.strokeAngle(restoring: restore), flipped: data.isHorizontalFlipped)
    }
}

extension EditImageDrawTouch {
    func transform(_ data: EditedImageData, restore: Bool = false) -> EditImageDrawTouch {
        let mapping = EditImageCanvasTransform(size: canvasSize, angle: data.strokeAngle(restoring: restore), flipped: data.isHorizontalFlipped)
        return .init(action: action, lines: lines.map(mapping.apply), canvasSize: mapping.size, color: color, width: width)
    }
}
