import AVFoundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramMediaImages

func presentVideoAvatar(context: any AccountContextProtocol, path: String, caption: String, quality: String, signal: (Signal<VideoAvatarGeneratorState, NoError>) -> Void, confirm: ((Signal<URL, NoError>, @escaping () -> Void) -> Void)?) {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let prepared = prepareEditedAvatarVideo(asset),
          canStartAvatarVideo(duration: prepared.composition.duration.seconds),
          let composition = editedAvatarVideoComposition(track: prepared.track, duration: prepared.composition.duration),
          let contentSize = context.window.contentView?.bounds.size,
          let environment = (context as? LoomUIContextProviding)?.loomUI else {
        signal(.single(.error))
        return
    }
    let size = CGSize(width: max(1, contentSize.width - 20), height: max(1, contentSize.height - 20))
    let session = VideoAvatarSession(asset: prepared.composition, track: prepared.track, holder: asset, composition: composition, quality: quality, confirm: confirm)
    let state: [String: Value] = [
        "viewport": .record(["width": .double(size.width), "height": .double(size.height), "scale": .double(context.window.backingScaleFactor)]),
        "video": .record(["width": .double(composition.renderSize.width), "height": .double(composition.renderSize.height), "duration": .double(prepared.composition.duration.seconds)]),
        "caption": .string(caption),
    ]
    let libraries = LoomTelegramLibraries.requests { command, args, call in
        session.handle(command, args: args, call: call)
        call.reply(.null)
    }
    guard let screen = LoomScreens.make(
        .bundled(id: "avatar.video", bundle: .module),
        environment: environment,
        account: context,
        state: state,
        libraries: libraries,
        layers: { element in
            guard element.style.image == "videoAvatar:player" else { return nil }
            let layer = AVPlayerLayer(player: session.player)
            layer.videoGravity = .resizeAspectFill
            return VideoAvatarMediaLayer(layer)
        },
        images: session.images,
        meta: ["width": .double(size.width), "height": .double(size.height)],
        onResult: session.complete
    ) as? LoomScreenController else {
        signal(.single(.error))
        return
    }
    session.screen = screen
    LoomScreens.present(screen, for: context.window)
    signal(session.result.get())
}

private struct VideoAvatarCrop: Equatable {
    let rect: CGRect
    let size: CGSize

    init?(_ value: Value, size: Value) {
        guard case let .record(crop) = value, case let .record(bounds) = size,
              let x = crop["x"]?.asDouble, let y = crop["y"]?.asDouble, let side = crop["side"]?.asDouble,
              let width = bounds["width"]?.asDouble, let height = bounds["height"]?.asDouble,
              [x, y, side, width, height].allSatisfy(\.isFinite), side > 0, width > 0, height > 0 else { return nil }
        self.rect = CGRect(x: x, y: y, width: side, height: side)
        self.size = CGSize(width: width, height: height)
    }
}

private final class VideoAvatarSession {
    let player: AVPlayer
    let result = Promise<VideoAvatarGeneratorState>()
    let images = VideoAvatarLoomImages()
    weak var screen: LoomScreenController?
    private let item: AVPlayerItem
    private let asset: AVComposition
    private let track: AVAssetTrack
    private let holder: AVAsset
    private let quality: String
    private let confirm: ((Signal<URL, NoError>, @escaping () -> Void) -> Void)?
    private let thumbnailDisposable = MetaDisposable()
    private let previewDisposable = MetaDisposable()
    private var crop: VideoAvatarCrop?
    private var thumbnailGeneration = 0
    private var thumbnailRevision = 0
    private var previewGeneration = 0
    private var playbackGeneration = 0
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var pendingExport: (request: Int, signal: Promise<VideoAvatarGeneratorState>)?

    init(asset: AVComposition, track: AVAssetTrack, holder: AVAsset, composition: AVVideoComposition, quality: String, confirm: ((Signal<URL, NoError>, @escaping () -> Void) -> Void)?) {
        self.asset = asset
        self.track = track
        self.holder = holder
        self.quality = quality
        self.confirm = confirm
        item = AVPlayerItem(asset: asset)
        item.videoComposition = composition
        player = AVPlayer(playerItem: item)
    }

    deinit {
        stopPlayback()
        thumbnailDisposable.dispose()
        previewDisposable.dispose()
    }

    func handle(_ command: String, args: [Value], call: LoomCall) {
        switch command {
        case "playback":
            guard args.count >= 4, let start = args[0].asDouble, let end = args[1].asDouble, let position = args[2].asDouble else { return }
            playback(start: start, end: end, position: position, playing: args[3].isTruthy)
        case "thumbnails":
            guard args.count >= 4, let crop = VideoAvatarCrop(args[0], size: args[1]), let count = args[2].asInt, let tile = args[3].asDouble, tile > 0 else { return }
            thumbnails(crop: crop, count: count, tile: tile)
        case "preview":
            guard args.count >= 8, let request = args[0].asInt, let crop = VideoAvatarCrop(args[2], size: args[3]), let start = args[4].asDouble, let end = args[5].asDouble, let small = args[6].asDouble, small > 0 else { return }
            preview(request: request, frame: args[1].asDouble, crop: crop, start: start, end: end, small: small, animated: args[7].isTruthy, reply: call.send)
        case "export":
            guard args.count >= 6, let request = args[0].asInt, let crop = VideoAvatarCrop(args[1], size: args[2]), let start = args[3].asDouble, let end = args[4].asDouble else { return }
            export(request: request, crop: crop, start: start, end: end, frame: args[5].asDouble, reply: call.send)
        case "stop":
            stop()
        default:
            break
        }
    }

    private func playback(start: Double, end: Double, position: Double, playing: Bool) {
        let duration = asset.duration.seconds
        guard let range = EditedAvatarVideoRange(duration: duration, leftTrim: start, rightTrim: end, keyFrame: position) else { return }
        stopPlayback()
        item.forwardPlaybackEndTime = CMTimeRangeGetEnd(range.timeRange)
        player.seek(to: range.thumbnailTime, toleranceBefore: .zero, toleranceAfter: .zero)
        screen?.set("playhead", .double(range.thumbnailTime.seconds / duration))
        guard playing else { return }
        let generation = playbackGeneration
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.032, preferredTimescale: 1_000_000_000), queue: .main) { [weak self] time in
            guard let self, self.playbackGeneration == generation, time.isNumeric, time.seconds.isFinite else { return }
            self.screen?.set("playhead", .double(min(end, max(start, time.seconds / duration))))
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            guard let self, self.playbackGeneration == generation else { return }
            self.playback(start: start, end: end, position: start, playing: true)
        }
        player.play()
    }

    private func stop() {
        stopPlayback()
        thumbnailGeneration += 1
        previewGeneration += 1
        thumbnailDisposable.set(nil)
        previewDisposable.set(nil)
        crop = nil
    }

    private func stopPlayback() {
        playbackGeneration += 1
        player.pause()
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
    }

    private func composition(_ crop: VideoAvatarCrop) -> AVVideoComposition? {
        editedAvatarVideoComposition(track: track, duration: asset.duration, selection: crop.rect, viewSize: crop.size)
    }

    private func thumbnails(crop: VideoAvatarCrop, count: Int, tile: Double) {
        guard self.crop != crop, let composition = composition(crop), count > 0 else { return }
        self.crop = crop
        thumbnailGeneration += 1
        let generation = thumbnailGeneration
        let request = generateVideoScrubberThumbs(for: asset, composition: composition, size: CGSize(width: tile, height: tile), count: count, gradually: true, blur: true)
            |> delay(0.2, queue: .concurrentDefaultQueue())
            |> deliverOnMainQueue
        thumbnailDisposable.set(request.start(next: { [weak self] frames, _ in
            guard let self, self.thumbnailGeneration == generation else { return }
            self.images.thumbnails = frames
            self.thumbnailRevision += 1
            self.screen?.set("filmstrip", .record(["revision": .int(self.thumbnailRevision), "count": .int(frames.count)]))
        }))
    }

    private func preview(request: Int, frame: Double?, crop: VideoAvatarCrop, start: Double, end: Double, small: Double, animated: Bool, reply: @escaping (String, [Value]) -> Void) {
        previewGeneration += 1
        let generation = previewGeneration
        previewDisposable.set(nil)
        guard let frame else {
            images.cover = nil
            images.coverSmall = nil
            return
        }
        guard let composition = composition(crop), let range = EditedAvatarVideoRange(duration: asset.duration.seconds, leftTrim: start, rightTrim: end, keyFrame: frame) else {
            reply("previewDone", [.int(request), .bool(false)])
            return
        }
        let signal = generateVideoAvatarPreview(for: asset, composition: composition, highSize: crop.rect.size, lowSize: CGSize(width: small, height: small), at: range.thumbnailTime.seconds)
            |> take(1)
            |> deliverOnMainQueue
        var received = false
        previewDisposable.set(signal.start(next: { [weak self] high, low in
            received = true
            guard let self, self.previewGeneration == generation else { return }
            guard let high, let low else {
                reply("previewDone", [.int(request), .bool(false)])
                return
            }
            self.images.cover = high
            self.images.coverSmall = low
            reply("previewReady", [.int(request), .bool(animated)])
            if !animated {
                reply("previewDone", [.int(request), .bool(true)])
            }
        }, completed: { [weak self] in
            guard !received, self?.previewGeneration == generation else { return }
            reply("previewDone", [.int(request), .bool(false)])
        }))
    }

    private func export(request: Int, crop: VideoAvatarCrop, start: Double, end: Double, frame: Double?, reply: @escaping (String, [Value]) -> Void) {
        guard let composition = composition(crop), EditedAvatarVideoRange(duration: asset.duration.seconds, leftTrim: start, rightTrim: end, keyFrame: frame) != nil else { return }
        let export = Promise<VideoAvatarGeneratorState>()
        export.set(generateEditedAvatarVideo(asset, composition: composition, quality: quality, leftTrim: start, rightTrim: end, keyFrame: frame))
        pendingExport = (request, export)
        let approve = { reply("exportApproved", [.int(request)]) }
        if let confirm {
            let thumbnail = export.get() |> mapToSignal { value -> Signal<URL, NoError> in
                switch value {
                case let .start(thumb), let .complete(thumb, _, _): return .single(URL(fileURLWithPath: thumb))
                case .progress, .error: return .never()
                }
            }
            confirm(thumbnail, approve)
        } else {
            approve()
        }
    }

    func complete(_ value: Value) {
        if let pendingExport, pendingExport.request == value.asInt {
            result.set(pendingExport.signal.get())
        }
        pendingExport = nil
    }
}

private final class VideoAvatarLoomImages: LoomImageSource {
    var thumbnails: [CGImage] = []
    var cover: CGImage?
    var coverSmall: CGImage?

    func handles(_ name: String) -> Bool { name.hasPrefix("videoAvatar:") }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let parts = name.split(separator: ":")
        guard parts.count > 1 else { return nil }
        let image: CGImage?
        switch parts[1] {
        case "cover": image = cover
        case "coverSmall": image = coverSmall
        case "thumb":
            image = parts.count > 2 ? Int(parts[2]).flatMap { thumbnails.indices.contains($0) ? thumbnails[$0] : nil } : nil
        default: image = nil
        }
        update(image, parts[1] == "thumb")
        return nil
    }
}

private final class VideoAvatarMediaLayer: LoomHostedLayer {
    let layer: CALayer

    init(_ layer: CALayer) { self.layer = layer }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
}
