import LoomUI
import Foundation
import PlatformServices
import LoomCore
import TelegramMedia
import TelegramMediaImages
import SwiftSignalKit

private final class EditedAvatarVideoExport {
    static let queue = Queue(name: "org.telegram.edited-avatar-export")
    private let cancelled = Atomic(value: false)
    private let files = AvatarVideoFiles()
    private let subscriber: Subscriber<VideoAvatarGeneratorState, NoError>
    private var exportSession: PlatformVideoFileExport?
    private var timer: SwiftSignalKit.Timer?
    private var started = false
    private var finished = false

    init(subscriber: Subscriber<VideoAvatarGeneratorState, NoError>) {
        self.subscriber = subscriber
    }

    deinit {
        self.timer?.invalidate()
        self.exportSession?.cancel()
        self.files.removeUnclaimed()
    }

    func start(session: PlatformVideoEditSession, composition: AnyObject, range: EditedAvatarVideoRange) {
        guard !self.started, !self.finished else { return }
        self.started = true
        guard !self.cancelled.with({ $0 }),
              let startTime = PlatformVideoTime(ticks: range.startTicks, timescale: EditedAvatarVideoRange.timescale),
              let endTime = PlatformVideoTime(ticks: range.endTicks, timescale: EditedAvatarVideoRange.timescale),
              let thumbnailTime = PlatformVideoTime(ticks: range.thumbnailTicks, timescale: EditedAvatarVideoRange.timescale),
              let request = PlatformVideoFileExportRequest(asset: session.nativeAsset, composition: composition,
                  output: URL(fileURLWithPath: self.files.videoPath), startTime: startTime,
                  endTime: endTime, maximumBytes: 2 * 1024 * 1024),
              let exportSession = Platform.current.makeVideoFileExport(request) else {
            self.finish(keyFrame: nil, succeeded: false)
            return
        }
        self.exportSession = exportSession
        guard let thumbnail = session.thumbnail(composition: composition, time: thumbnailTime, maximumSize: CGSize(width: 640, height: 640)), let image = thumbnail.cgImage,
              writeCachedImage(image, to: URL(fileURLWithPath: self.files.thumbnailPath), quality: 0.3), !self.cancelled.with({ $0 }) else {
            self.finish(keyFrame: nil, succeeded: false)
            return
        }
        self.subscriber.putNext(.start(thumb: self.files.thumbnailPath))
        guard !self.cancelled.with({ $0 }) else {
            self.finish(keyFrame: nil, succeeded: false)
            return
        }
        let timer = SwiftSignalKit.Timer(timeout: 0.05, repeat: true, completion: { [weak self] in
            guard let self, !self.finished, !self.cancelled.with({ $0 }), let progress = self.exportSession?.progress, progress.isFinite else { return }
            self.subscriber.putNext(.progress(Float(min(1, max(0, progress)))))
        }, queue: Self.queue)
        self.timer = timer
        timer.start()
        let files = self.files
        exportSession.start { [weak self, files] succeeded in
            Self.queue.async {
                guard let self else {
                    files.removeUnclaimed()
                    return
                }
                guard !self.finished else {
                    files.removeUnclaimed()
                    return
                }
                self.finish(keyFrame: range.keyFrame, succeeded: succeeded)
            }
        }
    }

    private func finish(keyFrame: Double?, succeeded: Bool) {
        guard !self.finished else { return }
        self.finished = true
        self.timer?.invalidate()
        self.timer = nil
        let completed = succeeded && !self.cancelled.with({ $0 })
        var keyFrame = keyFrame
        if completed, let value = keyFrame, let duration = self.exportSession?.duration {
            keyFrame = max(0, min(value, duration - 0.05))
        }
        if completed && !self.cancelled.with({ $0 }) {
            self.exportSession = nil
            self.files.transfer()
            self.subscriber.putNext(.complete(thumb: self.files.thumbnailPath, video: self.files.videoPath, keyFrame: keyFrame))
            self.subscriber.putCompletion()
        } else {
            self.exportSession?.cancel()
            self.exportSession = nil
            self.files.removeUnclaimed()
            if !self.cancelled.with({ $0 }) {
                self.subscriber.putNext(.error)
                self.subscriber.putCompletion()
            }
        }
    }

    func cancel() {
        _ = self.cancelled.swap(true)
        Self.queue.async {
            self.finish(keyFrame: nil, succeeded: false)
        }
    }
}

func generateEditedAvatarVideo(_ session: PlatformVideoEditSession, composition: AnyObject, leftTrim: Double, rightTrim: Double, keyFrame: Double?) -> Signal<VideoAvatarGeneratorState, NoError> {
    return Signal { subscriber in
        let operation = EditedAvatarVideoExport(subscriber: subscriber)
        EditedAvatarVideoExport.queue.justDispatch {
            guard let range = EditedAvatarVideoRange(duration: session.duration, leftTrim: leftTrim, rightTrim: rightTrim, keyFrame: keyFrame) else {
                subscriber.putNext(.error)
                subscriber.putCompletion()
                return
            }
            operation.start(session: session, composition: composition, range: range)
        }
        return ActionDisposable {
            operation.cancel()
        }
    }
}

final class AvatarVideoExport {
    private let output = AvatarVideoOutput()
    private let encoder: PlatformVideoEncoder

    init(codec: String) throws {
        let format: PlatformVideoEncoderConfiguration.Codec
        switch codec {
        case "avc1": format = .h264
        case "hvc1": format = .hevc
        default: throw NSError(domain: "AvatarVideoExport", code: 1)
        }
        guard let configuration = PlatformVideoEncoderConfiguration(
            output: URL(fileURLWithPath: output.path), width: 640, height: 640,
            codec: format, bitRate: 1_500_000, keyFrameInterval: 3
        ), let encoder = Platform.current.makeVideoEncoder(configuration) else {
            throw NSError(domain: "AvatarVideoExport", code: 1)
        }
        self.encoder = encoder
    }

    func start(queue: DispatchQueue, isCancelled: @escaping () -> Bool, next: @escaping () -> AvatarVideoFrame<PlatformImage>, completed: @escaping (String?) -> Void) {
        guard output.start(completed) else { return }
        encoder.start(on: queue, cancelled: isCancelled, next: {
            switch next() {
            case let .frame(buffer, time):
                guard let timestamp = PlatformVideoTime(ticks: time.ticks, timescale: time.timescale) else { return .failed }
                return .image(buffer, timestamp)
            case let .finished(time):
                guard let timestamp = PlatformVideoTime(ticks: time.ticks, timescale: time.timescale) else { return .failed }
                return .finished(timestamp)
            case .failed: return .failed
            }
        }, completed: { [weak self] success in
            guard let self else { return }
            self.output.resolve(success: success) {}
        })
    }

    func cancel() {
        output.resolve(success: false) { encoder.cancel() }
    }
}

private final class EditedAvatarVideoLayer: LoomLayerProvider {
    let nativeContent: LoomHostLayer
    init(_ layer: LoomHostLayer) { nativeContent = layer }
    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        if size.width.isFinite, size.height.isFinite, nativeContent.bounds.size != size { nativeContent.bounds = CGRect(origin: .zero, size: size) }
    }
}

final class EditedAvatarVideo {
    let duration: Double
    let renderSize: CGSize
    private let session: PlatformVideoEditSession
    private let geometry: EditedAvatarVideoGeometry

    init?(path: String) {
        guard let session = Platform.current.makeVideoEditSession(url: URL(fileURLWithPath: path)),
              canStartAvatarVideo(duration: session.duration) else { return nil }
        guard let geometry = EditedAvatarVideoGeometry(naturalSize: session.naturalSize, transform: session.transform),
              let composition = Self.composition(session, geometry),
              session.configurePlayback(composition: composition) else { return nil }
        self.session = session
        self.geometry = geometry
        self.duration = session.duration
        self.renderSize = geometry.size
    }

    func playerLayer() -> LoomHostedLayer? { (session.playbackLayer() as? LoomHostLayer).map(EditedAvatarVideoLayer.init) }

    func seek(to position: Double, in trim: VideoAvatarTrim) -> Double? {
        guard let range = range(trim, keyFrame: position),
              let time = PlatformVideoTime(ticks: range.thumbnailTicks, timescale: EditedAvatarVideoRange.timescale),
              let end = PlatformVideoTime(ticks: range.endTicks, timescale: EditedAvatarVideoRange.timescale) else { return nil }
        session.seek(time: time, end: end)
        return range.thumbnailTime
    }

    func play(progress: @escaping (Double) -> Void, ended: @escaping () -> Void) {
        session.play(progress: progress, ended: ended)
    }

    func stop() { session.stop() }

    func thumbnails(crop: VideoAvatarCrop, count: Int, tile: Double) -> Signal<([LoomPixelImage], Bool), NoError>? {
        composition(crop).flatMap { generatePlatformVideoScrubberThumbs(asset: session.nativeAsset, composition: $0, size: CGSize(width: tile, height: tile), count: count) }
    }

    func preview(at frame: Double, in trim: VideoAvatarTrim, crop: VideoAvatarCrop, small: Double) -> Signal<(LoomPixelImage?, LoomPixelImage?), NoError>? {
        guard let composition = composition(crop), let range = range(trim, keyFrame: frame) else { return nil }
        return generatePlatformVideoAvatarPreview(asset: session.nativeAsset, composition: composition, highSize: crop.rect.size, lowSize: CGSize(width: small, height: small), seconds: range.thumbnailTime)
    }

    func export(crop: VideoAvatarCrop, trim: VideoAvatarTrim, frame: Double?) -> Signal<VideoAvatarGeneratorState, NoError>? {
        guard let composition = composition(crop), range(trim, keyFrame: frame) != nil else { return nil }
        return generateEditedAvatarVideo(session, composition: composition, leftTrim: trim.start, rightTrim: trim.end, keyFrame: frame)
    }

    private static func composition(_ session: PlatformVideoEditSession, _ geometry: EditedAvatarVideoGeometry) -> AnyObject? {
        session.composition(size: geometry.size, transform: geometry.transform)
    }

    private func composition(_ crop: VideoAvatarCrop) -> AnyObject? {
        geometry.cropped(selection: crop.rect, viewSize: crop.size).flatMap { Self.composition(session, $0) }
    }

    private func range(_ trim: VideoAvatarTrim, keyFrame: Double?) -> EditedAvatarVideoRange? {
        EditedAvatarVideoRange(duration: duration, leftTrim: trim.start, rightTrim: trim.end, keyFrame: keyFrame)
    }
}
