import Foundation
import LoomCore
import PlatformServices
import SwiftSignalKit
import LottiePlayer
import TelegramMedia
import Postbox
import MediaDecodeXPC

public struct EditImageCanvasStickerAnimation: Equatable, Codable {
    public enum Kind: String, Codable {
        case lottie
        case webm
        case video
    }

    private final class RestoredFile {
        let url: URL

        init(data: Data, kind: Kind) throws {
            let ext: String
            switch kind {
            case .lottie: ext = "tgs"
            case .webm: ext = "webm"
            case .video: ext = "mp4"
            }
            url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
            try data.write(to: url, options: .atomic)
        }

        deinit {
            try? FileManager.default.removeItem(at: url)
        }
    }

    public let kind: Kind
    public let path: String
    private let restoredFile: RestoredFile?

    public init(kind: Kind, path: String) {
        self.kind = kind
        self.path = path
        self.restoredFile = nil
    }

    private enum CodingKeys: String, CodingKey {
        case kind, data
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        kind = try values.decode(Kind.self, forKey: .kind)
        let file = try RestoredFile(data: values.decode(Data.self, forKey: .data), kind: kind)
        restoredFile = file
        path = file.url.path
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(kind, forKey: .kind)
        guard let data = MediaBoxContent.read(path: path) else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: path])
        }
        try values.encode(data, forKey: .data)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        return lhs.kind == rhs.kind && lhs.path == rhs.path
    }
}

let editImageCanvasAnimationFps: Int = 30

final class EditImageCanvasStickerFrameSource {
    let frameCount: Int
    private let render: (Int) -> LoomPixelImage?

    init?(animation: EditImageCanvasStickerAnimation, size: CGSize) {
        switch animation.kind {
        case .lottie:
            guard let data = MediaBoxContent.read(path: animation.path) else {
                return nil
            }
            let lottie = LottieAnimation(compressed: data, key: .init(key: .bundle("edit_canvas_\(animation.path)"), size: size, backingScale: 1), type: .lottie, cachePurpose: .none)
            guard let container = lottie.initialize(), container.endFrame > container.startFrame, container.mainFps > 0 else {
                return nil
            }
            let startFrame = container.startFrame
            let endFrame = container.endFrame
            let fps = Double(container.mainFps)
            self.frameCount = max(1, Int(Double(endFrame - startFrame) / fps * Double(editImageCanvasAnimationFps)))
            self.render = { index in
                let frame = min(endFrame - 1, startFrame + Int32(Double(index) * fps / Double(editImageCanvasAnimationFps)))
                return container.renderWaiting(at: frame, timeout: 5.0)?.image
            }
        case .webm:
            guard let reader = EditImageCanvasWebmReader(path: animation.path) else {
                return nil
            }
            self.frameCount = reader.frameCount
            self.render = reader.image(at:)
        case .video:
            guard let reader = Platform.current.videoMedia?.makeFrameReader(path: animation.path, pathExtension: "mp4", targetFps: editImageCanvasAnimationFps, openByteSource: editImageCanvasVideoByteSource(path: animation.path)) else {
                return nil
            }
            self.frameCount = reader.frameCount
            self.render = { index in
                reader.image(at: index).flatMap { Platform.current.nativeImage($0, as: LoomPixelImage.self) }
            }
        }
    }

    func image(at index: Int) -> LoomPixelImage? {
        return render(index % frameCount)
    }
}

private final class EditImageCanvasWebmReader {
    private let source: IsolatedVideoSource
    private let available = DispatchSemaphore(value: 0)
    private let fps: Double
    private var position = -1
    private var reachedEnd = false
    private var current: LoomPixelImage?
    let frameCount: Int

    init?(path: String) {
        guard let source = IsolatedVideoSource.openAndWait(path: path) else { return nil }
        self.source = source
        source.setOnAvailable { [available] in _ = available.signal() }
        var count = 0, lastPosition = 0.0
        while count < 1800, let frame = Self.next(source, available) {
            count += 1
            lastPosition = max(lastPosition, frame.presentationTimestamp?.seconds ?? 0)
        }
        guard count > 0 else { return nil }
        if source.framerate > 0 {
            fps = Double(source.framerate)
        } else if count > 1, lastPosition > 0 {
            fps = Double(count - 1) / lastPosition
        } else {
            fps = Double(editImageCanvasAnimationFps)
        }
        frameCount = max(1, Int((Double(count) / fps * Double(editImageCanvasAnimationFps)).rounded()))
        source.seek(toTimestamp: .zero)
    }

    private static func next(_ source: IsolatedVideoSource, _ available: DispatchSemaphore) -> MediaDecodeVideoFrame? {
        let deadline = DispatchTime.now() + 10
        while true {
            switch source.takeFrame(loop: false) {
            case let .value(frame): return frame
            case .waiting: guard available.wait(timeout: deadline) == .success else { return nil }
            case .end, .failed: return nil
            }
        }
    }

    func image(at index: Int) -> LoomPixelImage? {
        let target = Int(Double(index) * fps / Double(editImageCanvasAnimationFps))
        if target < position {
            source.seek(toTimestamp: .zero)
            position = -1
            reachedEnd = false
        }
        var latest: MediaDecodeVideoFrame?
        while position < target, !reachedEnd {
            guard let frame = Self.next(source, available) else {
                reachedEnd = true
                break
            }
            position += 1
            latest = frame
        }
        if let latest {
            current = isolatedMediaImage(latest, info: source.info, maximumSize: CGSize(width: source.info.width, height: source.info.height))
        }
        return current
    }
}

private func editImageCanvasVideoByteSource(path: String) -> (() -> PlatformVideoByteSource?)? {
    if !URL(fileURLWithPath: path).pathExtension.isEmpty, !MediaBoxContent.isProtected(path: path) {
        return nil
    }
    return {
        MediaBoxContent.reader(path: path).map { reader in
            PlatformVideoByteSource(size: reader.contentSize) { reader.readData(offset: $0, count: $1) }
        }
    }
}

public func editImageCanvasVideoPreview(path: String) -> LoomPixelImage? {
    Platform.current.videoMedia?.previewImage(path: path, pathExtension: "mp4", maximumSize: CGSize(width: 1024, height: 1024), openByteSource: editImageCanvasVideoByteSource(path: path)).flatMap {
        Platform.current.nativeImage($0, as: LoomPixelImage.self)
    }
}

func editImageCanvasStickerRenderSize(_ sticker: EditImageCanvasEntity.Sticker, side: CGFloat) -> CGSize {
    let side = max(64, min(1024, side))
    let size = sticker.baseSize.aspectFitted(NSMakeSize(side, side))
    return NSMakeSize(max(1, round(size.width)), max(1, round(size.height)))
}

final class EditImageCanvasStickerAnimator {
    private struct Item: Equatable {
        let animation: EditImageCanvasStickerAnimation
        let size: CGSize
    }

    private final class Sources {
        var values: [Int64: (Item, EditImageCanvasStickerFrameSource?)] = [:]
    }

    private let queue = Queue(name: "EditImageCanvasStickerAnimator")
    private let sources = Sources()
    private var items: [Int64: Item] = [:]
    private var timer: SwiftSignalKit.Timer?
    private var startTime: Double = ProcessInfo.processInfo.systemUptime
    private var rendering = false
    var isActive: Bool = false {
        didSet {
            if oldValue != isActive {
                updateTimer()
            }
        }
    }
    var updated: (([Int64: LoomPixelImage]) -> Void)?

    func update(entities: [EditImageCanvasEntity]) {
        var items: [Int64: Item] = [:]
        for entity in entities {
            if let sticker = entity.canvasStickerArtwork, let animation = sticker.animation {
                items[entity.id] = Item(animation: animation, size: editImageCanvasStickerRenderSize(sticker, side: 512))
            }
        }
        guard items != self.items else {
            return
        }
        self.items = items
        updateTimer()
        if items.isEmpty {
            updated?([:])
        }
    }

    private func updateTimer() {
        if isActive, !items.isEmpty {
            if timer == nil {
                let timer = SwiftSignalKit.Timer(timeout: 1.0 / Double(editImageCanvasAnimationFps), repeat: true, completion: { [weak self] in
                    self?.tick()
                }, queue: .mainQueue())
                self.timer = timer
                timer.start()
            }
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    private func tick() {
        guard !rendering else {
            return
        }
        rendering = true
        let items = self.items
        let index = Int((ProcessInfo.processInfo.systemUptime - startTime) * Double(editImageCanvasAnimationFps))
        let sources = self.sources
        queue.async { [weak self] in
            var images: [Int64: LoomPixelImage] = [:]
            sources.values = sources.values.filter { items[$0.key] == $0.value.0 }
            for (id, item) in items {
                let source: EditImageCanvasStickerFrameSource?
                if let current = sources.values[id] {
                    source = current.1
                } else {
                    source = EditImageCanvasStickerFrameSource(animation: item.animation, size: item.size)
                    sources.values[id] = (item, source)
                }
                if let image = source?.image(at: index) {
                    images[id] = image
                }
            }
            Queue.mainQueue().async {
                guard let self else {
                    return
                }
                self.rendering = false
                if self.items == items {
                    self.updated?(images)
                }
            }
        }
    }

    deinit {
        timer?.invalidate()
    }
}

func editImageCanvasWriteVideo<Frame>(size: CGSize, frameCount: Int, isCancelled: () -> Bool, prepare: (Range<Int>) -> [Frame], render: (Frame) -> LoomPixelImage?) -> URL? {
    let url = URL(fileURLWithPath: NSTemporaryDirectory() + "edited_\(UUID().uuidString).mp4")
    guard frameCount > 0, let writer = Platform.current.videoMedia?.makeFrameWriter(url: url, size: size, fps: editImageCanvasAnimationFps) else {
        return nil
    }

    let fail: () -> URL? = {
        writer.cancel()
        try? FileManager.default.removeItem(at: url)
        return nil
    }

    let batchSize = max(1, min(8, ProcessInfo.processInfo.activeProcessorCount))
    for batchStart in stride(from: 0, to: frameCount, by: batchSize) {
        if isCancelled() {
            return fail()
        }
        let range = batchStart ..< min(frameCount, batchStart + batchSize)
        let frames = prepare(range)
        var images: [LoomPixelImage?] = Array(repeating: nil, count: range.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: range.count) { offset in
            let image = autoreleasepool {
                render(frames[offset])
            }
            lock.lock()
            images[offset] = image
            lock.unlock()
        }
        for (offset, index) in range.enumerated() {
            let appended: Bool = autoreleasepool {
                guard let image = images[offset], let platformImage = Platform.current.image(image) else {
                    return false
                }
                return writer.append(platformImage, atFrame: index)
            }
            if !appended {
                return fail()
            }
        }
    }
    guard writer.finish(frameCount: frameCount) else {
        try? FileManager.default.removeItem(at: url)
        return nil
    }
    return url
}
