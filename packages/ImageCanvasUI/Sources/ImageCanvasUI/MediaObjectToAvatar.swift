import ImageDecodeXPC
import Foundation
import LoomApp
import PlatformServices
import TelegramCore
import SwiftSignalKit
import FoundationUtils; import LoomUI; import TelegramTheme
import ColorPalette
import ThemeSettings
import LottiePlayer
import TelegramMediaImages
import TelegramMedia
import TelegramContext
import FeatureNavigation

private func avatarPatternBackground(_ signal: Signal<ImageDataTransformation, NoError>, arguments: TransformImageArguments) -> Signal<LoomPixelImage, NoError> {
    signal |> filter { $0.data.fullSizeComplete } |> take(1) |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> mapToSignal { value in
        guard value.data.fullSizeData != nil, let image = value.execute(arguments, value.data)?.makeImage() else { return .complete() }
        return .single(image)
    }
}

let avatarVideoMaximumBytes: Int64 = 2 * 1024 * 1024
let editedAvatarMaximumSide: CGFloat = 480

private final class StickerToMp4Context {
    static let queue: Queue = Queue(name: "org.telegram.sticker-to-mp4")
    
    private let update: (VideoAvatarState) -> Void
    private let cancelled: Atomic<Bool>
    private var processingStarted = false
    private var completed = false
    private var thumbnailPath: String?

    private let dataDisposable = MetaDisposable()
    private let fileReference: FileMediaReference
    private let context: any AccountContextProtocol
    private let background: Signal<LoomPixelImage, NoError>
    private let zoom: CGFloat
    private let offset: CGPoint
    init(context: any AccountContextProtocol, background: Signal<LoomPixelImage, NoError>, zoom: CGFloat, offset: CGPoint, fileReference: FileMediaReference, cancelled: Atomic<Bool>, update: @escaping (VideoAvatarState) -> Void) {
        self.update = update
        self.cancelled = cancelled
        self.context = context
        self.background = background
        self.fileReference = fileReference
        self.zoom = zoom
        self.offset = offset
    }
    
    deinit {
        dataDisposable.dispose()
        if let thumbnailPath {
            try? FileManager.default.removeItem(atPath: thumbnailPath)
        }
    }

    func start() {
        guard !self.cancelled.with({ $0 }) else { return }
        let signal = avatarMediaResourcePath(context: self.context, fileReference: self.fileReference)
        let type: LottieAnimationType
        if fileReference.media.isWebm {
            type = .webm
        } else if fileReference.media.mimeType == "image/webp" {
            type = .webp
        } else {
            type = .lottie
        }
        dataDisposable.set((combineLatest(signal, background |> castError(AvatarMediaPreparationError.self) |> then(.fail(.generic)) |> take(1)) |> take(1) |> deliverOn(StickerToMp4Context.queue)).start(next: { [weak self] path, background in
            guard let self, !self.cancelled.with({ $0 }), !self.completed else { return }
            self.processingStarted = true
            let data: Data?
            switch type {
            case .webm:
                data = path.data(using: .utf8)
            default:
                data = try? Data(contentsOf: URL(fileURLWithPath: path))
            }
            guard let data else {
                self.finish(path: nil)
                return
            }
            let animation = LottieAnimation(compressed: data, key: .init(key: .bundle("_convert_file_\(path)"), size: NSMakeSize(640, 640), backingScale: 1), type: type)
            self.process(animation, background: background)
        }, error: { [weak self] _ in
            self?.finish(path: nil)
        }, completed: { [weak self] in
            guard let self, !self.processingStarted else { return }
            self.finish(path: nil)
        }))
    }

    private func process(_ lottie: LottieAnimation, background: LoomPixelImage) {
        guard !self.completed, !self.cancelled.with({ $0 }), let renderer = lottie.initialize() else {
            self.finish(path: nil)
            return
        }
        let fps: Int
        switch lottie.type {
        case .lottie:
            fps = renderer.mainFps
        default:
            fps = renderer.fps
        }
        guard var sequence = AvatarVideoFrameSequence(startFrame: renderer.startFrame, endFrame: renderer.endFrame, fps: fps), let firstFrame = lottie.type == .lottie ? renderer.renderWaiting(at: renderer.startFrame, timeout: 5.0) : renderer.render(at: renderer.startFrame, frames: [], previousFrame: nil), let image = firstFrame.image else {
            self.finish(path: nil)
            return
        }
        let thumbPath = NSTemporaryDirectory() + "tgs_\(UUID().uuidString).jpg"
        self.thumbnailPath = thumbPath
        guard let thumbnail = avatarCompositedImage(from: image, zoom: self.zoom, offset: self.offset, background: background) else {
            self.finish(path: nil)
            return
        }
        guard writeCachedImage(thumbnail, to: URL(fileURLWithPath: thumbPath), quality: 0.6) else {
            self.finish(path: nil)
            return
        }
        self.update(.start(thumb: thumbPath))
        let start = sequence
        var sample = start
        guard let fps = sample.next()?.time.timescale else {
            self.finish(path: nil)
            return
        }
        let count = Int((Double(start.duration.ticks) * Double(fps) / Double(start.duration.timescale)).rounded(.up))
        var previousFrame: RenderedFrame? = firstFrame
        let cancelled = self.cancelled
        let url = editImageCanvasWriteVideo(size: CGSize(width: 640, height: 640), frameCount: count, fps: Int(fps), bitRate: 1_500_000, keyFrameInterval: 30, maximumBytes: avatarVideoMaximumBytes, batchSize: 1, isCancelled: { cancelled.with { $0 } }, prepare: { range in
            if range.lowerBound == 0 {
                (sequence, previousFrame) = (start, firstFrame)
            }
            var frames: [LoomPixelImage?] = []
            for _ in range {
                guard let sample = sequence.next() else { break }
                let rendered = sample.frame == renderer.startFrame ? firstFrame : (lottie.type == .lottie ? renderer.renderWaiting(at: sample.frame, timeout: 5.0) : renderer.render(at: sample.frame, frames: [], previousFrame: previousFrame))
                guard let rendered, let image = rendered.image else {
                    if lottie.type == .webm, sample.frame >= renderer.endFrame, sample.time.ticks > 0 { break }
                    return frames + [nil]
                }
                previousFrame = rendered
                frames.append(avatarCompositedImage(from: image, zoom: self.zoom, offset: self.offset, background: background))
                self.update(.progress(sample.progress))
            }
            return frames
        }, render: { $0 })
        self.finish(path: url?.path)
    }

    private func finish(path: String?) {
        guard !self.completed else { return }
        self.completed = true
        self.dataDisposable.dispose()
        if let path, let thumbnailPath = self.thumbnailPath, !self.cancelled.with({ $0 }) {
            self.thumbnailPath = nil
            self.update(.complete(thumb: thumbnailPath, video: path, keyFrame: nil))
        } else {
            if let path {
                try? FileManager.default.removeItem(atPath: path)
            }
            if let thumbnailPath = self.thumbnailPath {
                self.thumbnailPath = nil
                try? FileManager.default.removeItem(atPath: thumbnailPath)
            }
            self.update(.error)
        }
    }

    func cancel() {
        _ = self.cancelled.swap(true)
        self.finish(path: nil)
    }

}

struct MediaObjectToAvatar {
    enum Background {
        case colors([Int])
        case pattern(Wallpaper, ColorPalette)
    }

    let context: any AccountContextProtocol
    let background: Background
    let zoom: CGFloat
    let offset: CGPoint

    private var isPlaced: Bool { zoom.isFinite && zoom > 0 && offset.x.isFinite && offset.y.isFinite }

    private var backdrop: Signal<LoomPixelImage, NoError> {
        guard isPlaced else { return .complete() }
        switch background {
        case let .colors(colors):
            return Signal { subscriber in
                if let image = avatarBackgroundImage(colors, side: 640) {
                    subscriber.putNext(image)
                }
                subscriber.putCompletion()
                return EmptyDisposable
            }
        case let .pattern(wallpaper, palette):
            guard case let .file(_, file, _, _, _) = wallpaper else { return .complete() }
            let size = NSMakeSize(640, 640)
            return avatarPatternBackground(avatarPatternWallpaperSignal(account: context.account, file: file, fallbackSize: size, scale: 2, palette: palette),
                arguments: avatarPatternWallpaperArguments(wallpaper: wallpaper, targetSize: size, boundingSize: size))
        }
    }

    func picture(text: String, size: CGFloat) -> Signal<LoomPixelImage, NoError> {
        backdrop |> mapToSignal { avatarMonogramImage(text, size: size, background: $0).map { .single($0) } ?? .complete() }
    }

    func picture(sticker file: TelegramMediaFile) -> Signal<LoomPixelImage, NoError> {
        combineLatest(backdrop |> castError(AvatarMediaPreparationError.self) |> then(.fail(.generic)) |> take(1), avatarMediaResourcePath(context: context, fileReference: .standalone(media: file)))
            |> take(1)
            |> deliverOn(StickerToMp4Context.queue)
            |> mapToSignal { [zoom, offset] background, path in
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)), let webp = isolatedCGImage(data: data, maxPixelSize: 512), let image = avatarCompositedImage(from: webp, zoom: zoom, offset: offset, background: background) else { return .fail(.generic) }
                return .single(image)
            }
            |> `catch` { _ in .complete() }
    }

    func video(_ file: TelegramMediaFile) -> Signal<VideoAvatarState, NoError> {
        guard isPlaced else { return .single(.error) }
        let queue = StickerToMp4Context.queue
        guard file.isAnimated && file.isVideo else {
            return Signal { subscriber in
                let cancelled = Atomic(value: false)
                let work = QueueLocalObject(queue: queue) {
                    StickerToMp4Context(context: context, background: backdrop, zoom: zoom, offset: offset, fileReference: .standalone(media: file), cancelled: cancelled, update: subscriber.putNext)
                }
                work.with { $0.start() }
                return ActionDisposable {
                    _ = cancelled.swap(true)
                    work.with { $0.cancel() }
                }
            }
            |> distinctUntilChanged
            |> take(until: { state in
                switch state {
                case .complete, .error: SignalTakeAction(passthrough: true, complete: true)
                case .start, .progress: SignalTakeAction(passthrough: true, complete: false)
                }
            })
        }
        return avatarMediaResourcePath(context: context, fileReference: .standalone(media: file))
            |> deliverOn(queue)
            |> mapToSignal { path in AvatarVideoFiles.prepare(path: path, identity: file.resource.id.stringRepresentation, queue: queue) }
            |> map { files in
                files.transfer()
                return .complete(thumb: files.thumbnailPath, video: files.videoPath, keyFrame: nil)
            }
            |> `catch` { _ in .single(.error) }
            |> then(.single(.error))
            |> take(1)
    }
}
