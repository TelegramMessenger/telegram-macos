import ImageDecodeXPC
import FoundationUtils
import Cocoa
import TGUIKit
import SwiftSignalKit
import ColorPalette
import Localization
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

        public func new(_ stableId: AnyHashable) -> Image {
            return .init(url: self.url, img: self.img, stableId: stableId, rect: self.rect, multiplier: self.multiplier, rotation: self.rotation)
        }
    }

    public var originalUrl: URL
    public var selectedRect: NSRect = .zero
    public var orientation: ImageOrientation?
    public var dimensions: SelectionRectDimensions  = .none
    public var isHorizontalFlipped: Bool = false
    public var paintings: [EditImageDrawTouch] = []
    public var entities: [EditImageCanvasEntity] = []
    public var selectedImage: AnyHashable?
    public var images: [Image] = []

    public var undo: [UndoRedoAction] = []
    public var redo: [UndoRedoAction] = []

    public init(originalUrl: URL, selectedRect: NSRect = .zero, orientation: ImageOrientation? = nil, dimensions: SelectionRectDimensions = .none, isHorizontalFlipped: Bool = false, paintings: [EditImageDrawTouch] = [], entities: [EditImageCanvasEntity] = [], selectedImage: AnyHashable? = nil, images: [Image] = [], undo: [UndoRedoAction] = [], redo: [UndoRedoAction] = []) {
        self.originalUrl = originalUrl
        self.selectedRect = selectedRect
        self.orientation = orientation
        self.dimensions = dimensions
        self.isHorizontalFlipped = isHorizontalFlipped
        self.paintings = paintings
        self.entities = entities
        self.selectedImage = selectedImage
        self.images = images
        self.undo = undo
        self.redo = redo
    }

    public var hasntData: Bool {
        return orientation == nil && dimensions == .none && !isHorizontalFlipped && paintings.isEmpty && entities.isEmpty && images.isEmpty
    }

    public var hasAnimatedStickers: Bool {
        return entities.contains(where: { $0.sticker?.animation != nil })
    }

    public func makeImage(_ image: CGImage, interface: Bool, applyPainting: Bool = true) -> CGImage {
        return EditedImageData.makeImage(image, data: self, interface: interface, applyPainting: applyPainting) ?? image
    }

    public func isNeedToRegenerate(_ data: EditedImageData?) -> Bool {
        if let other = data {
            if other.orientation != self.orientation {
                return true
            }
            if other.isHorizontalFlipped != self.isHorizontalFlipped {
                return true
            }
            if other.paintings != self.paintings {
                return true
            }
            if other.entities != self.entities {
                return true
            }
            return false
        } else {
            return true
        }
    }
    
    fileprivate static func makeImage(_ image: CGImage, data: EditedImageData, interface: Bool, applyPainting: Bool = true) -> CGImage? {
        var image: CGImage = image
        var orientation = data.orientation
        
        if !data.paintings.isEmpty || !data.entities.isEmpty, applyPainting {
            let blurImage = data.needsBlurImage ? editImageCanvasBlurredImage(image) : nil
            guard !data.needsBlurImage || blurImage != nil,
                  let painted = drawPaint(image, paintings: data.paintings, entities: data.entities, blurImage: blurImage) else { return nil }
            image = painted
        }
        
        if data.isHorizontalFlipped, let temp = orientation {
            switch temp {
            case .left:
                orientation = .leftMirrored
            case .right:
                orientation = .rightMirrored
            case .down:
                orientation = .downMirrored
            default:
                orientation = nil
            }
        }
        if let orientation = orientation {
            guard let oriented = image.createMatchingBackingDataWithImage(orienation: orientation, keepColorSpace: true) else { return nil }
            image = oriented
        } else if data.isHorizontalFlipped {
            return editImageCanvasGenerateImage(image.size, colorSpace: image.colorSpace) { size, ctx in
                ctx.translateBy(x: size.width / 2.0, y: size.height / 2.0)
                ctx.scaleBy(x: -1.0, y: 1.0)
                ctx.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
                
                ctx.draw(image, in: NSMakeRect(0, 0, size.width, size.height))
                
                ctx.translateBy(x: size.width / 2.0, y: size.height / 2.0)
                ctx.scaleBy(x: -1.0, y: 1.0)
                ctx.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
            }
        }
        
        if !data.images.isEmpty, !interface {
            guard let composited = editImageCanvasGenerateImage(image.size, colorSpace: image.colorSpace, draw: { size, context in
                let rect = NSMakeRect(0, 0, size.width, size.height)
                context.clear(rect)
                
                context.draw(image, in: rect)
                
                context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
                context.scaleBy(x: 1.0, y: -1.0)
                context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
                
                for image in data.images {
                    context.draw(image.img.precomposed(flipVertical: true), in: image.rect.apply(multiplier: image.multiplier))
                }
            }) else { return nil }
            image = composited
        }
        
        return image
    }
    
    private static func drawPaint(_ image: CGImage, paintings: [EditImageDrawTouch], entities: [EditImageCanvasEntity], blurImage: CGImage?) -> CGImage? {
        var painted = false
        let result = editImageCanvasGenerateImage(image.size, colorSpace: image.colorSpace, flipped: true) { size, context in
            let rect = NSMakeRect(0, 0, size.width, size.height)
            context.clear(rect)

            context.saveGState()
            context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
            context.scaleBy(x: 1, y: -1.0)
            context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
            context.draw(image, in: rect)
            context.restoreGState()

            if let paints = editImageCanvasGenerateImage(size, colorSpace: image.colorSpace, draw: { size, ctx in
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

    private var needsBlurImage: Bool {
        return paintings.contains(where: { $0.action == .blur || $0.action == .blurAll })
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
        for entity in data.entities {
            guard let sticker = entity.sticker, let animation = sticker.animation else {
                continue
            }
            let side = max(sticker.baseSize.width, sticker.baseSize.height) * entity.scale * source.size.width / max(1, entity.referenceSize.width)
            sources[entity.id] = EditImageCanvasStickerFrameSource(animation: animation, size: editImageCanvasStickerRenderSize(sticker, side: side))
        }
        guard let frameCount = sources.values.map({ $0.frameCount }).max() else {
            return nil
        }
        guard let firstAnimated = data.entities.firstIndex(where: { sources[$0.id] != nil }) else {
            return nil
        }
        let blurImage = data.needsBlurImage ? editImageCanvasBlurredImage(source) : nil
        guard !data.needsBlurImage || blurImage != nil,
              let base = drawPaint(source, paintings: data.paintings, entities: Array(data.entities[..<firstAnimated]), blurImage: blurImage) else { return nil }
        let animatedEntities = Array(data.entities[firstAnimated...])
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
            frameData.entities = animatedEntities.map { entity in
                guard var sticker = entity.sticker, let image = images[entity.id] else {
                    return entity
                }
                var entity = entity
                sticker.image = image
                entity.content = .sticker(sticker)
                return entity
            }
            return self.makeImage(base, data: frameData, interface: false)?.cropping(to: cropRect)
        })
    }

    public func videoOverlay(base: CGImage) -> ((Double) -> CGImage?)? {
        let animated = entities.compactMap { entity -> (id: Int64, animation: EditImageCanvasStickerAnimation, size: CGSize)? in
            guard let sticker = entity.sticker, let animation = sticker.animation else { return nil }
            let side = max(sticker.baseSize.width, sticker.baseSize.height) * entity.scale * base.size.width / max(1, entity.referenceSize.width)
            return (entity.id, animation, editImageCanvasStickerRenderSize(sticker, side: side))
        }
        guard let first = entities.firstIndex(where: { entity in animated.contains(where: { $0.id == entity.id }) }) else { return nil }
        let blurImage = needsBlurImage ? editImageCanvasBlurredImage(base) : nil
        guard !needsBlurImage || blurImage != nil,
              let below = Self.drawPaint(base, paintings: paintings, entities: Array(entities[..<first]), blurImage: blurImage) else { return nil }
        let above = Array(entities[first...])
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
            let frameEntities = above.map { entity in
                guard var sticker = entity.sticker, let frame = sources[entity.id]?.image(at: index) else { return entity }
                var entity = entity
                sticker.image = frame
                entity.content = .sticker(sticker)
                return entity
            }
            let frame = Self.drawPaint(below, paintings: [], entities: frameEntities, blurImage: nil)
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
            guard let rendered = self.makeImage(image, data: exportData, interface: false, applyPainting: drawPaintings),
                  let cropRect = editImageExportRect(selectedRect, selectedImageSize: selectedImageSize, outputImageSize: rendered.size),
                  let cropped = rendered.cropping(to: cropRect) else {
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

public final class EditImageControlsArguments {
    public let cancel:()->Void
    public let success: () -> Void
    public let flip: () -> Void
    public let selectionDimensions: (SelectionRectDimensions) -> Void
    public let rotate: () -> Void
    public let draw: ()->Void
    public let getDoneString:()->String?
    public let cutout: (()->Void)?
    public init(cancel:@escaping()->Void, success: @escaping()->Void, flip: @escaping()->Void, selectionDimensions: @escaping(SelectionRectDimensions)->Void, rotate: @escaping() -> Void, draw: @escaping()->Void, getDoneString:@escaping()->String?, cutout: (()->Void)? = nil) {
        self.cancel = cancel
        self.success = success
        self.flip = flip
        self.rotate = rotate
        self.getDoneString = getDoneString
        self.selectionDimensions = selectionDimensions
        self.draw = draw
        self.cutout = cutout
    }
}

