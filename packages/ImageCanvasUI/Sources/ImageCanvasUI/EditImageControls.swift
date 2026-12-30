import ImageDecodeXPC
import FoundationUtils
import Foundation; import LoomCore
import LoomUI
import PhotoEditing
import PlatformServices
import SwiftSignalKit
import TelegramTheme
import TelegramMediaImages

private let editImageCanvasSourceQueue = DispatchQueue(label: "org.telegram.EditImageCanvasSources", qos: .userInitiated)

public struct EditedImageData : Equatable {

    public typealias Orientation = PhotoCut.Turn

    public struct Image : Equatable {
        public let url: URL
        public let image: LoomPixelImage
        public var rect: NSRect = .zero
        public var multiplier: CGSize = NSMakeSize(1, 1)
    }

    public var originalUrl: URL
    public var selectedRect: NSRect = .zero {
        didSet { selectedPixelRect = nil }
    }
    public internal(set) var selectedPixelRect: CGRect?
    public var orientation: Orientation?
    public var dimensions: String = "none"
    public var isHorizontalFlipped: Bool = false
    public var paintings: [EditImageDrawTouch] = []
    public var entities: [EditImageCanvasEntity] = []
    public var images: [Image] = []

    var layers: [String: Image] = [:]
    var history = LoomRecord()

    public init(originalUrl: URL, selectedRect: NSRect = .zero, orientation: Orientation? = nil, dimensions: String = "none", isHorizontalFlipped: Bool = false, paintings: [EditImageDrawTouch] = [], entities: [EditImageCanvasEntity] = [], images: [Image] = []) {
        self.originalUrl = originalUrl
        self.selectedRect = selectedRect
        self.orientation = orientation
        self.dimensions = dimensions
        self.isHorizontalFlipped = isHorizontalFlipped
        self.paintings = paintings
        self.entities = entities
        self.images = images
    }

    public var originalImage: LoomPixelImage? {
        return isolatedEditorImage(contentsOf: originalUrl)
    }

    public var hasntData: Bool {
        return orientation == nil && dimensions == "none" && !isHorizontalFlipped && paintings.isEmpty && entities.isEmpty && images.isEmpty
    }

    public var hasAnimatedStickers: Bool {
        return entities.contains(where: { $0.sticker?.animation != nil })
    }

    public func makeImage(_ image: LoomPixelImage, interface: Bool, applyPainting: Bool = true) -> LoomPixelImage {
        composed(image, crop: interface ? nil : selectedPixelRect, paint: applyPainting, overlays: !interface) ?? image
    }

    public var drawing: (strokes: [EditImageDrawTouch], entities: [EditImageCanvasEntity]) {
        get { (paintings.map { $0.transform(self, restore: true) }, entities.map { $0.transform(self, restore: true) }) }
        set {
            paintings = newValue.strokes.map { $0.transform(self) }
            entities = newValue.entities.map { $0.transform(self) }
        }
    }

    var angle: CGFloat { orientation == .right ? 90 : orientation == .left ? -90 : orientation == .down ? 180 : 0 }

    func composed(_ image: LoomPixelImage, crop: CGRect? = nil, paint: Bool = true, overlays: Bool = true) -> LoomPixelImage? {
        let paints = paint && (!paintings.isEmpty || !entities.isEmpty), overlays = overlays && !images.isEmpty
        guard paints || overlays || crop != nil || orientation != nil || isHorizontalFlipped else { return image }
        guard let cut = PhotoCut(width: image.width, height: image.height, turn: orientation, isMirrored: isHorizontalFlipped, crop: crop) else { return nil }
        let pictures = Platform.current.pictures, source = PlatformImage(image)
        var picture = pictures.picture(source)
        if paints {
            guard let layers = Self.paintLayers(over: image, size: image.size, paintings: paintings, entities: entities) else { return nil }
            picture = layers.reduce(picture) { $1.composited(over: $0) }
        }
        picture = picture.transformed(by: cut.transform)
        for layer in overlays ? images : [] {
            let rect = layer.rect.apply(multiplier: layer.multiplier)
            picture = pictures.picture(PlatformImage(layer.image)).resized(to: rect.size).transformed(by: AffineTransform(translationByX: rect.minX, byY: cut.fullSize.height - rect.maxY)).composited(over: picture)
        }
        return pictures.renderer(matching: source, blendsInLinearLight: false).image(picture, in: cut.frame)?.cgImage
    }

    private static func paintLayers(over image: LoomPixelImage?, size: CGSize, paintings: [EditImageDrawTouch], entities: [EditImageCanvasEntity]) -> [PlatformPicture]? {
        let pictures = Platform.current.pictures, deep = image.map { PlatformImage($0).storage.hasFloatingPointComponents } == true
        let space = (deep ? nil : image?.rgbSpace) ?? LoomRasterSpace.sRGB
        let blurs = paintings.contains { $0.action == .blur || $0.action == .blurAll }, plain = pictures.color(PlatformColor(red: 0, green: 0, blue: 0, alpha: 1))
        let blur = !blurs ? nil : image.map(editImageCanvasBlurredImage) ?? pictures.renderer(managesColor: true).image(plain, in: CGRect(x: 0, y: 0, width: 1, height: 1))?.cgImage
        guard !blurs || blur != nil else { return nil }
        func paint(_ part: EditImageCanvasPaint.Part) -> PlatformPicture? {
            EditImageCanvasPaint.image(paintings, size: size, scale: 1, blur: blur, part: part, space: space).map { pictures.picture(PlatformImage($0)).resized(to: size) }
        }
        var layers: [PlatformPicture] = []
        if let blur, deep {
            guard let mask = paint(.blur) else { return nil }
            layers.append(pictures.picture(PlatformImage(blur)).resized(to: size).applying(.masked(mask, over: pictures.color(PlatformColor(red: 0, green: 0, blue: 0, alpha: 0)), byAlpha: true)))
        }
        if !paintings.isEmpty {
            guard let ink = paint(deep ? .ink : .all) else { return nil }
            layers.append(ink)
        }
        if !entities.isEmpty {
            guard let overlay = onDeepStack({ EditImageCanvasMedia().overlay(entities, size: size).flatMap { LoomArtwork.image(of: $0, space: space) } }) else { return nil }
            layers.append(pictures.picture(PlatformImage(overlay)))
        }
        return layers
    }

    private static let exportQueue = Queue(name: "EditedPhotos", qos: .utility)

    private static let overlayLock = NSLock()

    private static func onDeepStack(_ render: @escaping () -> LoomPixelImage?) -> LoomPixelImage? {
        guard !Thread.isMainThread else { return render() }
        #if os(macOS)
        var image: LoomPixelImage?
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            autoreleasepool { image = overlayLock.withLock(render) }
            done.signal()
        }
        thread.stackSize = 8 << 20
        thread.qualityOfService = .userInitiated
        thread.start()
        done.wait()
        return image
        #else
        return DispatchQueue.main.sync(execute: render)
        #endif
    }

    private func videoPixels(_ size: CGSize) -> CGSize? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        return CGSize(width: max(1, floor(size.width)), height: max(1, floor(size.height)))
    }

    func videoPaintOverlay(size: CGSize) -> LoomPixelImage? {
        guard let pixels = videoPixels(size) else { return nil }
        return Self.drawPaint(over: nil, size: pixels, paintings: paintings, entities: entities)
    }

    private static func drawPaint(over image: LoomPixelImage?, size: CGSize, paintings: [EditImageDrawTouch], entities: [EditImageCanvasEntity]) -> LoomPixelImage? {
        guard let layers = paintLayers(over: image, size: size, paintings: paintings, entities: entities) else { return nil }
        let pictures = Platform.current.pictures, empty = pictures.color(PlatformColor(red: 0, green: 0, blue: 0, alpha: 0)).cropped(to: size.bounds)
        let base = image.map { pictures.picture(PlatformImage($0)) } ?? empty
        return pictures.renderer(matching: image.map { PlatformImage($0) } ?? .empty, blendsInLinearLight: false).image(layers.reduce(base) { $1.composited(over: $0) }, in: size.bounds)?.cgImage
    }

    private func animatedStickers(for size: CGSize) -> [(id: Int64, animation: EditImageCanvasStickerAnimation, size: CGSize)] {
        entities.compactMap { entity in
            guard let sticker = entity.sticker, let animation = sticker.animation else { return nil }
            return (entity.id, animation, editImageCanvasStickerRenderSize(sticker, side: entity.stickerSide(sticker, width: size.width)))
        }
    }

    private func prepareAnimatedLayers(_ image: LoomPixelImage?, size: CGSize, firstAnimated: (EditImageCanvasEntity) -> Bool) -> (LoomPixelImage, [EditImageCanvasEntity])? {
        guard let first = entities.firstIndex(where: firstAnimated),
              let below = Self.drawPaint(over: image, size: size, paintings: paintings, entities: Array(entities[..<first])) else { return nil }
        return (below, Array(entities[first...]))
    }

    private static func replacingStickerFrames(_ entities: [EditImageCanvasEntity], frame: (Int64) -> LoomPixelImage?) -> [EditImageCanvasEntity] {
        entities.map { entity in
            guard var sticker = entity.sticker, let image = frame(entity.id) else { return entity }
            var entity = entity
            sticker.image = image
            entity.content = .sticker(sticker)
            return entity
        }
    }

    private static let videoQueue = Queue(name: "EditImageCanvasVideo")

    private static func makeVideo(_ image: LoomPixelImage, data: EditedImageData, selectedRect: NSRect, isCancelled: @escaping () -> Bool) -> URL? {
        guard data.hasAnimatedStickers, selectedRect.width >= 2, selectedRect.height >= 2 else { return nil }
        let scale = min(1, 1920 / max(selectedRect.width, selectedRect.height))
        var data = data
        var source = image
        var cropRect = selectedRect
        if scale < 1 {
            let size = NSMakeSize(max(1, round(image.size.width * scale)), max(1, round(image.size.height * scale)))
            guard let scaled = PlatformImage(image).resized(width: Int(size.width), height: Int(size.height))?.cgImage else { return nil }
            source = scaled
            cropRect = NSMakeRect(selectedRect.minX * scale, selectedRect.minY * scale, selectedRect.width * scale, selectedRect.height * scale)
            data = data.scaled(x: scale, y: scale)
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
            var perSource = [[LoomPixelImage?]](repeating: [], count: sourceList.count)
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: sourceList.count) { index in
                let images = range.map { sourceList[index].value.image(at: $0) }
                lock.lock()
                perSource[index] = images
                lock.unlock()
            }
            return range.indices.map { offset in
                var images: [Int64: LoomPixelImage] = [:]
                for (index, item) in sourceList.enumerated() { images[item.key] = perSource[index][offset - range.lowerBound] }
                return images
            }
        }, render: { images in
            var frameData = data
            frameData.paintings = []
            frameData.entities = replacingStickerFrames(animatedEntities) { images[$0] }
            return frameData.composed(base, crop: cropRect)
        })
    }

    public func animatedPhoto(_ image: LoomPixelImage) -> LoomHostedArtwork {
        let photo = EditImageCanvasAnimatedPhoto()
        editImageCanvasSourceQueue.async { [weak photo] in
            let width = min(1080, image.width), height = Int((CGFloat(image.height * width) / CGFloat(image.width)).rounded())
            let base = width == image.width ? image : PlatformImage(image).resized(width: width, height: max(1, height))?.cgImage ?? image
            guard let (below, above) = prepareAnimatedLayers(base, size: base.size, firstAnimated: { $0.sticker?.animation != nil }) else { return }
            DispatchQueue.main.async { photo?.show(below, above) }
        }
        return photo
    }

    public func videoOverlay(base: LoomPixelImage) -> ((Double) -> LoomPixelImage?)? {
        videoOverlay(base: base, size: base.size)
    }

    public func videoOverlay(size: CGSize) -> ((Double) -> LoomPixelImage?)? {
        guard let pixels = videoPixels(size) else { return nil }
        if let animated = videoOverlay(base: nil, size: pixels) { return animated }
        guard let overlay = Self.drawPaint(over: nil, size: pixels, paintings: paintings, entities: entities) else { return nil }
        return { _ in overlay }
    }

    private func videoOverlay(base: LoomPixelImage?, size: CGSize) -> ((Double) -> LoomPixelImage?)? {
        let animated = animatedStickers(for: size)
        let animatedIds = Set(animated.map(\.id))
        guard let (below, above) = prepareAnimatedLayers(base, size: size, firstAnimated: { animatedIds.contains($0.id) }) else { return nil }
        let lock = NSLock()
        var sources: [Int64: EditImageCanvasStickerFrameSource] = [:]
        var previousIndex = -1, previousFrame: LoomPixelImage?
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
            if index == previousIndex { return previousFrame }
            let frameEntities = Self.replacingStickerFrames(above) { sources[$0]?.image(at: index) }
            let frame = Self.drawPaint(over: below, size: below.size, paintings: [], entities: frameEntities)
            previousFrame = frame
            previousIndex = index
            return frame
        }
    }

    private func scaled(x: CGFloat, y: CGFloat) -> EditedImageData {
        var data = self
        data.images = images.map { image in
            var image = image
            image.multiplier = CGSize(width: image.multiplier.width * x, height: image.multiplier.height * y)
            return image
        }
        return data
    }

    private typealias ExportSource = (image: LoomPixelImage, data: EditedImageData, crop: CGRect)

    public static func generateNewUrl(data: EditedImageData, selectedRect: NSRect, selectedImageSize: CGSize, allowsAnimation: Bool = false) -> Signal<EditedImageExportResult, NoError> {
        let source = { () -> ExportSource? in
            guard PhotoCut.crop(selectedRect, from: selectedImageSize, to: selectedImageSize) != nil,
                  let image = data.originalImage else {
                return nil
            }
            let size = PhotoCut.size(image.size, turned: data.orientation)
            guard let crop = PhotoCut.crop(selectedRect, from: selectedImageSize, to: size) else { return nil }
            return (image, data.scaled(x: size.width / selectedImageSize.width, y: size.height / selectedImageSize.height), crop)
        }
        guard allowsAnimation, data.hasAnimatedStickers, Platform.current.videoMedia != nil else {
            return .single(source) |> deliverOn(exportQueue) |> map { source in
                guard let (image, scaled, crop) = source() else { return .failure }
                if selectedRect == CGRect(origin: .zero, size: selectedImageSize), data.hasntData {
                    return .success(data.originalUrl)
                }
                return scaled.composed(image, crop: crop).flatMap { editImageExportToTemp($0) }.map { .success($0) } ?? .failure
            }
        }
        return renderAnimatedPhoto(source) |> map { url in
            guard let url else { return .failure }
            EditedPhotoVideos.shared.add(path: url.path)
            return .success(url)
        }
    }

    public func renderAnimatedPhoto(_ image: LoomPixelImage) -> Signal<URL?, NoError> {
        return Self.renderAnimatedPhoto { (image, self, CGRect(origin: .zero, size: image.size)) }
    }

    private static func renderAnimatedPhoto(_ source: @escaping () -> ExportSource?) -> Signal<URL?, NoError> {
        return Signal { subscriber in
            let cancelled = Atomic(value: false)
            videoQueue.async {
                let isCancelled = { cancelled.with { $0 } }
                let url = source().flatMap { self.makeVideo($0.image, data: $0.data, selectedRect: $0.crop, isCancelled: isCancelled) }
                if isCancelled() {
                    if let url { try? FileManager.default.removeItem(at: url) }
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

func editCanvasImage(_ name: String) -> LoomImage? {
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
