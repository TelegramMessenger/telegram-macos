import AppKit
import AVFoundation
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramMediaUtils
import TGUIKit

struct VideoAvatarLoomLibrary {
    typealias Confirmation = (Signal<URL, NoError>, @escaping () -> Void) -> Void

    struct Configuration {
        let state: [String: Value]
        let meta: [String: Value]
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory?
        let layers: LoomHostedLayerFactory?
        let images: LoomImageSource
        let onResult: (Value) -> Void
    }

    static func present(context: any AccountContextProtocol, path: String, caption: String, quality: String, signal: (Signal<VideoAvatarGeneratorState, NoError>) -> Void, confirm: Confirmation?) {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        guard let prepared = prepareEditedAvatarVideo(asset),
              let initial = initialAvatarVideoScrubberValues(duration: prepared.composition.duration.seconds),
              let composition = editedAvatarVideoComposition(track: prepared.track, duration: prepared.composition.duration) else {
            signal(.single(.error))
            return
        }
        let session = VideoAvatarLoomSession(asset: prepared.composition, track: prepared.track, holder: asset, composition: composition, quality: quality, confirm: confirm)
        guard let configuration = make(context: context, session: session, caption: caption, videoSize: composition.renderSize, initial: initial),
              let controller = videoAvatarLoomController(context: context, configuration: configuration) else {
            signal(.single(.error))
            return
        }
        showModal(with: controller, for: context.window)
        signal(session.result.get())
    }

    private static func make(context: any AccountContextProtocol, session: VideoAvatarLoomSession, caption: String, videoSize: CGSize, initial: VideoScrubberValues) -> Configuration? {
        guard let contentSize = context.window.contentView?.bounds.size else { return nil }
        let size = CGSize(width: max(1, contentSize.width - 20), height: max(1, contentSize.height - 20))
        let libraries = LoomLibraries([LoomTelegramLibraries.videoAvatar])
        libraries.implementSource("videoAvatar.position") { _, _, update in
            let disposable = session.position.get().start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementSource("videoAvatar.filmstrip") { _, _, update in
            let disposable = session.filmstrip.get().start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementAction("videoAvatar.playback") { args, _ in
            guard let start = args[0].asDouble, let end = args[1].asDouble, let position = args[2].asDouble else { return }
            session.playback(start: start, end: end, position: position, playing: args[3].isTruthy)
        }
        libraries.implementAction("videoAvatar.thumbnails") { args, _ in
            guard let crop = Crop(args[0], size: args[1]), let count = args[2].asInt else { return }
            session.thumbnails(crop: crop, count: count)
        }
        libraries.implementAction("videoAvatar.preview") { args, call in
            guard let request = args[0].asInt, let crop = Crop(args[2], size: args[3]), let start = args[4].asDouble, let end = args[5].asDouble else { return }
            session.preview(request: request, frame: args[1].asDouble, crop: crop, start: start, end: end, animated: args[6].isTruthy, reply: call.send)
        }
        libraries.implementAction("videoAvatar.export") { args, call in
            guard let request = args[0].asInt, let crop = Crop(args[1], size: args[2]), let start = args[3].asDouble, let end = args[4].asDouble else { return }
            session.export(request: request, crop: crop, start: start, end: end, frame: args[5].asDouble, reply: call.send)
        }
        libraries.implementAction("videoAvatar.stop") { _, _ in session.stop() }
        return Configuration(
            state: state(size: size, scale: context.window.backingScaleFactor, caption: caption, videoSize: videoSize, initial: initial),
            meta: ["width": .double(size.width), "height": .double(size.height)],
            libraries: libraries,
            media: { element, changed in
                switch element.style.image {
                case "videoAvatar:cropInput": return VideoAvatarPointerInput(reportsHold: false, changed: changed)
                case "videoAvatar:timelineInput": return VideoAvatarPointerInput(reportsHold: true, changed: changed)
                default: return nil
                }
            },
            layers: { element in
                guard element.style.image == "videoAvatar:player" else { return nil }
                let layer = AVPlayerLayer(player: session.player)
                layer.videoGravity = .resizeAspectFill
                return VideoAvatarMediaLayer(layer)
            },
            images: session.images,
            onResult: session.complete
        )
    }

    static func state(size: CGSize, scale: CGFloat, caption: String, videoSize: CGSize, initial: VideoScrubberValues) -> [String: Value] {
        [
            "viewport": .record(["width": .double(size.width), "height": .double(size.height), "scale": .double(max(1, scale))]),
            "video": .record(["width": .double(videoSize.width), "height": .double(videoSize.height), "minTrim": .double(initial.minDist), "maxTrim": .double(initial.maxDist)]),
            "caption": .string(caption),
            "rangeStart": .double(initial.leftTrim),
            "rangeEnd": .double(initial.rightTrim),
            "playhead": .double(initial.movePos)
        ]
    }

    fileprivate struct Crop: Equatable {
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
}

private final class VideoAvatarLoomSession {
    let player: AVPlayer
    let result = Promise<VideoAvatarGeneratorState>()
    let position = ValuePromise<Value>(.int(0), ignoreRepeated: true)
    let filmstrip = ValuePromise<Value>(.record(["revision": .int(0), "count": .int(0)]), ignoreRepeated: true)
    let images = VideoAvatarLoomImages()
    private let item: AVPlayerItem
    private let asset: AVComposition
    private let track: AVAssetTrack
    private let holder: AVAsset
    private let quality: String
    private let confirm: VideoAvatarLoomLibrary.Confirmation?
    private let thumbnailDisposable = MetaDisposable()
    private let previewDisposable = MetaDisposable()
    private var crop: VideoAvatarLoomLibrary.Crop?
    private var thumbnailGeneration = 0
    private var thumbnailRevision = 0
    private var previewGeneration = 0
    private var playbackGeneration = 0
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var pendingExport: (request: Int, signal: Promise<VideoAvatarGeneratorState>)?

    init(asset: AVComposition, track: AVAssetTrack, holder: AVAsset, composition: AVVideoComposition, quality: String, confirm: VideoAvatarLoomLibrary.Confirmation?) {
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

    func playback(start: Double, end: Double, position: Double, playing: Bool) {
        let duration = asset.duration.seconds
        guard let range = EditedAvatarVideoRange(duration: duration, leftTrim: start, rightTrim: end, keyFrame: position) else { return }
        stopPlayback()
        item.forwardPlaybackEndTime = CMTimeRangeGetEnd(range.timeRange)
        player.seek(to: range.thumbnailTime, toleranceBefore: .zero, toleranceAfter: .zero)
        self.position.set(.double(range.thumbnailTime.seconds / duration))
        guard playing else { return }
        let generation = playbackGeneration
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.032, preferredTimescale: 1_000_000_000), queue: .main) { [weak self] time in
            guard let self, self.playbackGeneration == generation, time.isNumeric, time.seconds.isFinite else { return }
            self.position.set(.double(min(end, max(start, time.seconds / duration))))
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            guard let self, self.playbackGeneration == generation else { return }
            self.playback(start: start, end: end, position: start, playing: true)
        }
        player.play()
    }

    func stop() {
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

    private func composition(_ crop: VideoAvatarLoomLibrary.Crop) -> AVVideoComposition? {
        editedAvatarVideoComposition(track: track, duration: asset.duration, selection: crop.rect, viewSize: crop.size)
    }

    func thumbnails(crop: VideoAvatarLoomLibrary.Crop, count: Int) {
        guard self.crop != crop, let composition = composition(crop), count > 0 else { return }
        self.crop = crop
        thumbnailGeneration += 1
        let generation = thumbnailGeneration
        let request = generateVideoScrubberThumbs(for: asset, composition: composition, size: CGSize(width: 44, height: 44), count: count, gradually: true, blur: true)
            |> delay(0.2, queue: .concurrentDefaultQueue())
            |> deliverOnMainQueue
        thumbnailDisposable.set(request.start(next: { [weak self] frames, _ in
            guard let self, self.thumbnailGeneration == generation else { return }
            self.images.thumbnails = frames
            self.thumbnailRevision += 1
            self.filmstrip.set(.record(["revision": .int(self.thumbnailRevision), "count": .int(frames.count)]))
        }))
    }

    func preview(request: Int, frame: Double?, crop: VideoAvatarLoomLibrary.Crop, start: Double, end: Double, animated: Bool, reply: @escaping (String, [Value]) -> Void) {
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
        let signal = generateVideoAvatarPreview(for: asset, composition: composition, highSize: crop.rect.size, lowSize: CGSize(width: 30, height: 30), at: range.thumbnailTime.seconds)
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
            if animated {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                    guard self?.previewGeneration == generation else { return }
                    reply("previewFly", [.int(request)])
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak self] in
                    guard self?.previewGeneration == generation else { return }
                    reply("previewDone", [.int(request), .bool(true)])
                }
            } else {
                reply("previewDone", [.int(request), .bool(true)])
            }
        }, completed: { [weak self] in
            guard !received, self?.previewGeneration == generation else { return }
            reply("previewDone", [.int(request), .bool(false)])
        }))
    }

    func export(request: Int, crop: VideoAvatarLoomLibrary.Crop, start: Double, end: Double, frame: Double?, reply: @escaping (String, [Value]) -> Void) {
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

final class VideoAvatarLoomImages: LoomImageSource {
    private let corners = generateSelectionAreaCorners(.white)
    var thumbnails: [CGImage] = []
    var cover: CGImage?
    var coverSmall: CGImage?

    func handles(_ name: String) -> Bool { name.hasPrefix("videoAvatar:") }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let parts = name.split(separator: ":")
        guard parts.count > 1 else { return nil }
        let image: CGImage?
        switch parts[1] {
        case "topLeft": image = corners.topLeft
        case "topRight": image = corners.topRight
        case "bottomLeft": image = corners.bottomLeft
        case "bottomRight": image = corners.bottomRight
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

final class VideoAvatarMediaLayer: LoomHostedLayer {
    let layer: CALayer

    init(_ layer: CALayer) { self.layer = layer }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
}

private final class VideoAvatarPointerInput: NSView, LoomNativeControl {
    var view: NSView { self }
    override var isFlipped: Bool { true }
    private let reportsHold: Bool
    private let changed: (Value) -> Void
    private var press: CGPoint?
    private var position: CGPoint = .zero
    private var hold: DispatchWorkItem?
    private var attached = false
    private var appliedAccessibilityLabel = ""

    init(reportsHold: Bool, changed: @escaping (Value) -> Void) {
        self.reportsHold = reportsHold
        self.changed = changed
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let label = element.style.accessibilityLabel
        guard label != appliedAccessibilityLabel else { return }
        appliedAccessibilityLabel = label
        setAccessibilityElement(!label.isEmpty)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
    }

    override func accessibilityPerformPress() -> Bool {
        guard reportsHold else { return false }
        report("activate", at: .zero)
        return true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if attached, window == nil {
            hold?.cancel()
            press = nil
            report("detach", at: .zero)
        }
        attached = window != nil
    }

    override func mouseDown(with event: NSEvent) {
        position = convert(event.locationInWindow, from: nil)
        press = position
        report("down", at: position)
        guard reportsHold else { return }
        hold?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let press = self.press, abs(press.x - self.position.x) <= 2, abs(press.y - self.position.y) <= 2 else { return }
            self.report("hold", at: self.position)
        }
        hold = work
        DispatchQueue.main.asyncAfter(deadline: .now() + LoomView.longPressDelay, execute: work)
    }

    override func mouseDragged(with event: NSEvent) {
        position = convert(event.locationInWindow, from: nil)
        report("drag", at: position)
    }

    override func mouseUp(with event: NSEvent) {
        guard press != nil else { return }
        hold?.cancel()
        hold = nil
        press = nil
        report("up", at: convert(event.locationInWindow, from: nil), clicks: event.clickCount)
    }

    private func report(_ phase: String, at point: CGPoint, clicks: Int = 0) {
        changed(.record(["phase": .string(phase), "x": .double(point.x), "y": .double(point.y), "clicks": .int(clicks)]))
    }
}
