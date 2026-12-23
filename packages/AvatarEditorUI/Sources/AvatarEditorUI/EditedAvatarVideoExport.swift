import Foundation
import AVFoundation
import LoomAppKit
import LoomCore
import LoomGeometry
import TelegramMedia
import TelegramMediaImages
import SwiftSignalKit

struct EditedAvatarVideoRange {
    let timeRange: CMTimeRange
    let thumbnailTime: CMTime
    let keyFrame: Double?

    init?(duration: Double, leftTrim: Double, rightTrim: Double, keyFrame: Double?) {
        guard duration.isFinite, duration > 0, leftTrim.isFinite, rightTrim.isFinite, leftTrim >= 0, rightTrim <= 1, leftTrim < rightTrim, keyFrame?.isFinite != false else { return nil }
        let start = CMTime(seconds: leftTrim * duration, preferredTimescale: 1000)
        let end = CMTime(seconds: rightTrim * duration, preferredTimescale: 1000)
        guard start.isNumeric, end.isNumeric, end > start else { return nil }
        self.timeRange = CMTimeRange(start: start, end: end)
        let thumbnail = min(max(start.seconds, (keyFrame ?? leftTrim) * duration), max(start.seconds, end.seconds - 0.05))
        guard thumbnail.isFinite else { return nil }
        let thumbnailTime = CMTime(seconds: thumbnail, preferredTimescale: 1000)
        self.thumbnailTime = thumbnailTime
        self.keyFrame = keyFrame.map { _ in max(0, thumbnailTime.seconds - start.seconds) }
    }
}

private final class EditedAvatarVideoExport {
    static let queue = Queue(name: "org.telegram.edited-avatar-export")
    private let cancelled = Atomic(value: false)
    private let files = AvatarVideoFiles()
    private let subscriber: Subscriber<VideoAvatarGeneratorState, NoError>
    private var exportSession: AVAssetExportSession?
    private var timer: SwiftSignalKit.Timer?
    private var started = false
    private var finished = false

    init(subscriber: Subscriber<VideoAvatarGeneratorState, NoError>) {
        self.subscriber = subscriber
    }

    deinit {
        self.timer?.invalidate()
        self.exportSession?.cancelExport()
        self.files.removeUnclaimed()
    }

    func start(asset: AVComposition, composition: AVVideoComposition, quality: String, range: EditedAvatarVideoRange) {
        guard !self.started, !self.finished else { return }
        self.started = true
        guard !self.cancelled.with({ $0 }), let exportSession = AVAssetExportSession(asset: asset, presetName: quality), exportSession.supportedFileTypes.contains(.mp4) else {
            self.finish(keyFrame: nil, succeeded: false)
            return
        }
        self.exportSession = exportSession
        exportSession.outputFileType = .mp4
        exportSession.shouldOptimizeForNetworkUse = true
        exportSession.outputURL = URL(fileURLWithPath: self.files.videoPath)
        exportSession.videoComposition = composition
        exportSession.timeRange = range.timeRange
        if #available(OSX 10.14, *) {
            exportSession.fileLengthLimit = 2 * 1024 * 1024
        }
        let imageGenerator = AVAssetImageGenerator(asset: asset)
        imageGenerator.maximumSize = CGSize(width: 640, height: 640)
        imageGenerator.appliesPreferredTrackTransform = true
        imageGenerator.requestedTimeToleranceBefore = .zero
        imageGenerator.requestedTimeToleranceAfter = .zero
        imageGenerator.videoComposition = composition
        guard let image = try? imageGenerator.copyCGImage(at: range.thumbnailTime, actualTime: nil),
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
            self.subscriber.putNext(.progress(min(1, max(0, progress))))
        }, queue: Self.queue)
        self.timer = timer
        timer.start()
        let files = self.files
        exportSession.exportAsynchronously { [weak self, files] in
            Self.queue.async {
                guard let self else {
                    files.removeUnclaimed()
                    return
                }
                guard !self.finished else {
                    files.removeUnclaimed()
                    return
                }
                let succeeded = self.exportSession?.status == .completed && self.exportSession?.error == nil
                self.finish(keyFrame: range.keyFrame, succeeded: succeeded)
            }
        }
    }

    private func finish(keyFrame: Double?, succeeded: Bool) {
        guard !self.finished else { return }
        self.finished = true
        self.timer?.invalidate()
        self.timer = nil
        var completed = succeeded && !self.cancelled.with({ $0 })
        var keyFrame = keyFrame
        if completed {
            let asset = AVURLAsset(url: URL(fileURLWithPath: self.files.videoPath))
            let duration = asset.duration.seconds
            completed = duration.isFinite && duration > 0 && !asset.tracks(withMediaType: .video).isEmpty
            if let value = keyFrame {
                keyFrame = max(0, min(value, duration - 0.05))
            }
        }
        if completed && !self.cancelled.with({ $0 }) {
            self.exportSession = nil
            self.files.transfer()
            self.subscriber.putNext(.complete(thumb: self.files.thumbnailPath, video: self.files.videoPath, keyFrame: keyFrame))
            self.subscriber.putCompletion()
        } else {
            self.exportSession?.cancelExport()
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

func generateEditedAvatarVideo(_ asset: AVComposition, composition: AVVideoComposition, quality: String, leftTrim: Double, rightTrim: Double, keyFrame: Double?) -> Signal<VideoAvatarGeneratorState, NoError> {
    return Signal { subscriber in
        let operation = EditedAvatarVideoExport(subscriber: subscriber)
        EditedAvatarVideoExport.queue.justDispatch {
            guard let range = EditedAvatarVideoRange(duration: asset.duration.seconds, leftTrim: leftTrim, rightTrim: rightTrim, keyFrame: keyFrame) else {
                subscriber.putNext(.error)
                subscriber.putCompletion()
                return
            }
            operation.start(asset: asset, composition: composition, quality: quality, range: range)
        }
        return ActionDisposable {
            operation.cancel()
        }
    }
}

func editedAvatarVideoComposition(track: AVAssetTrack, duration: CMTime, selection: CGRect? = nil, viewSize: CGSize? = nil) -> AVVideoComposition? {
    guard duration.isNumeric, duration > .zero, var geometry = EditedAvatarVideoGeometry(naturalSize: LoomSize(track.naturalSize), transform: LoomTransform(track.preferredTransform)) else { return nil }
    if let selection {
        guard let viewSize, let cropped = geometry.cropped(selection: LoomRect(selection), viewSize: LoomSize(viewSize)) else { return nil }
        geometry = cropped
    }
    let composition = AVMutableVideoComposition()
    composition.renderSize = geometry.size.cgSize
    composition.frameDuration = CMTime(value: 1, timescale: 30)
    let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
    layer.setTransform(geometry.transform.cgAffineTransform, at: .zero)
    let instruction = AVMutableVideoCompositionInstruction()
    instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
    instruction.layerInstructions = [layer]
    composition.instructions = [instruction]
    return composition
}

func prepareEditedAvatarVideo(_ asset: AVAsset) -> (composition: AVMutableComposition, track: AVMutableCompositionTrack)? {
    guard let source = asset.tracks(withMediaType: .video).first, source.timeRange.duration.isNumeric, source.timeRange.duration > .zero, EditedAvatarVideoGeometry(naturalSize: LoomSize(source.naturalSize), transform: LoomTransform(source.preferredTransform)) != nil else { return nil }
    let composition = AVMutableComposition()
    guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
    do {
        try track.insertTimeRange(source.timeRange, of: source, at: .zero)
        track.preferredTransform = source.preferredTransform
        return (composition, track)
    } catch {
        return nil
    }
}

private extension CMTime {
    init(_ time: AvatarVideoTime) {
        self.init(value: time.ticks, timescale: time.timescale)
    }
}

final class AvatarVideoExport {
    private let output = AvatarVideoOutput()
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var observation: NSKeyValueObservation?

    init(codec: String) throws {
        self.writer = try AVAssetWriter(url: URL(fileURLWithPath: self.output.path), fileType: .mp4)
        var settings: [String: Any] = [AVVideoWidthKey: 640, AVVideoHeightKey: 640, AVVideoCodecKey: codec]
        if codec == AVVideoCodecType.h264.rawValue {
            settings[AVVideoCompressionPropertiesKey] = [AVVideoAverageBitRateKey: 1500000, AVVideoMaxKeyFrameIntervalKey: 3]
        }
        guard self.writer.canApply(outputSettings: settings, forMediaType: .video) else {
            throw NSError(domain: "AvatarVideoExport", code: 1)
        }
        self.input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        self.adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: self.input, sourcePixelBufferAttributes: nil)
        guard self.writer.canAdd(self.input) else {
            throw NSError(domain: "AvatarVideoExport", code: 1)
        }
        self.writer.add(self.input)
    }

    func start(queue: DispatchQueue, isCancelled: @escaping () -> Bool, next: @escaping () -> AvatarVideoFrame<CVPixelBuffer>, completed: @escaping (String?) -> Void) {
        guard output.start(completed) else { return }
        guard !isCancelled(), !self.output.finished, self.writer.startWriting(), self.writer.status == .writing else { return self.cancel() }
        self.writer.startSession(atSourceTime: .zero)
        self.observation = self.writer.observe(\.status, options: [.new]) { [weak self] _, _ in
            queue.async { [weak self] in
                guard let self else { return }
                if self.writer.status == .failed || self.writer.status == .cancelled {
                    self.resolve(success: false)
                }
            }
        }
        guard self.writer.status == .writing else { return self.cancel() }
        self.input.requestMediaDataWhenReady(on: queue) { [weak self] in
            guard let self, self.output.phase == .writing else { return }
            while self.input.isReadyForMoreMediaData {
                guard !isCancelled(), self.writer.status == .writing else { return self.cancel() }
                let frame = autoreleasepool { next() }
                guard !self.output.finished, !isCancelled() else { return self.cancel() }
                switch frame {
                case let .frame(buffer, time):
                    guard self.adaptor.append(buffer, withPresentationTime: CMTime(time)) else { return self.cancel() }
                case let .finished(time):
                    self.output.phase = .finishing
                    self.input.markAsFinished()
                    self.writer.endSession(atSourceTime: CMTime(time))
                    self.writer.finishWriting { [weak self] in
                        queue.async { [weak self] in
                            guard let self else { return }
                            self.resolve(success: !isCancelled() && self.writer.status == .completed && self.writer.error == nil)
                        }
                    }
                    return
                case .failed:
                    return self.cancel()
                }
            }
            if isCancelled() || self.writer.status == .failed || self.writer.status == .cancelled {
                self.resolve(success: false)
            }
        }
    }

    func cancel() {
        self.resolve(success: false)
    }

    private func resolve(success: Bool) {
        output.resolve(success: success) {
            observation = nil
            if !success, writer.status == .writing { writer.cancelWriting() }
        }
    }

    deinit {
        if writer.status == .writing { writer.cancelWriting() }
    }
}

final class EditedAvatarVideo {
    let duration: Double
    let renderSize: CGSize
    private let holder: AVAsset
    private let asset: AVComposition
    private let track: AVAssetTrack
    private let item: AVPlayerItem
    private let player: AVPlayer
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?

    init?(path: String) {
        let holder = AVURLAsset(url: URL(fileURLWithPath: path))
        guard let prepared = prepareEditedAvatarVideo(holder),
              canStartAvatarVideo(duration: prepared.composition.duration.seconds),
              let composition = editedAvatarVideoComposition(track: prepared.track, duration: prepared.composition.duration) else { return nil }
        self.holder = holder
        asset = prepared.composition
        track = prepared.track
        duration = prepared.composition.duration.seconds
        renderSize = composition.renderSize
        item = AVPlayerItem(asset: prepared.composition)
        item.videoComposition = composition
        player = AVPlayer(playerItem: item)
    }

    func playerLayer() -> LoomSizedLayer {
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        return LoomSizedLayer(layer: layer) { _ in }
    }

    func seek(to position: Double, in trim: VideoAvatarTrim) -> Double? {
        guard let range = range(trim, keyFrame: position) else { return nil }
        stop()
        item.forwardPlaybackEndTime = CMTimeRangeGetEnd(range.timeRange)
        player.seek(to: range.thumbnailTime, toleranceBefore: .zero, toleranceAfter: .zero)
        return range.thumbnailTime.seconds
    }

    func play(progress: @escaping (Double) -> Void, ended: @escaping () -> Void) {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.032, preferredTimescale: 1_000_000_000), queue: .main) { time in
            if time.isNumeric { progress(time.seconds) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { _ in ended() }
        player.play()
    }

    func stop() {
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

    func thumbnails(crop: VideoAvatarCrop, count: Int, tile: Double) -> Signal<([LoomPixelImage], Bool), NoError>? {
        composition(crop).map { generateVideoScrubberThumbs(for: asset, composition: $0, size: CGSize(width: tile, height: tile), count: count, gradually: true, blur: true) }
    }

    func preview(at frame: Double, in trim: VideoAvatarTrim, crop: VideoAvatarCrop, small: Double) -> Signal<(LoomPixelImage?, LoomPixelImage?), NoError>? {
        guard let composition = composition(crop), let range = range(trim, keyFrame: frame) else { return nil }
        return generateVideoAvatarPreview(for: asset, composition: composition, highSize: crop.rect.size, lowSize: CGSize(width: small, height: small), at: range.thumbnailTime.seconds)
    }

    func export(crop: VideoAvatarCrop, trim: VideoAvatarTrim, frame: Double?) -> Signal<VideoAvatarGeneratorState, NoError>? {
        guard let composition = composition(crop), range(trim, keyFrame: frame) != nil else { return nil }
        return generateEditedAvatarVideo(asset, composition: composition, quality: AVAssetExportPresetMediumQuality, leftTrim: trim.start, rightTrim: trim.end, keyFrame: frame)
    }

    private func composition(_ crop: VideoAvatarCrop) -> AVVideoComposition? {
        editedAvatarVideoComposition(track: track, duration: asset.duration, selection: crop.rect, viewSize: crop.size)
    }

    private func range(_ trim: VideoAvatarTrim, keyFrame: Double?) -> EditedAvatarVideoRange? {
        EditedAvatarVideoRange(duration: duration, leftTrim: trim.start, rightTrim: trim.end, keyFrame: keyFrame)
    }
}
