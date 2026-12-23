import SwiftSignalKit
import AVFoundation
import LoomUI
import VideoThumbnailTiming

private func videoEditorThumbnailSize(_ size: CGSize) -> CGSize? {
    let size = size.multipliedByScreenScale()
    guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0, size.width <= 4096, size.height <= 4096 else { return nil }
    return CGSize(width: ceil(size.width), height: ceil(size.height))
}

private func videoEditorThumbnailImage(_ image: CGImage, size: CGSize, blurred: Bool) -> CGImage? {
    let scale = min(size.width / CGFloat(image.width), size.height / CGFloat(image.height))
    let width = max(1, Int(floor(CGFloat(image.width) * scale)))
    let height = max(1, Int(floor(CGFloat(image.height) * scale)))
    var drawing = LoomPictureDrawing(size: CGSize(width: width, height: height), space: CGColorSpaceCreateDeviceRGB())
    drawing.draw(image, in: drawing.bounds, quality: .high)
    guard let thumbnail = drawing.image() else { return nil }
    return blurred ? blurredImage(thumbnail, radius: 15, iterations: 1) : thumbnail
}

private final class VideoEditorImageRequest {
    private let queue = Queue(name: "org.telegram.video-editor-thumbnails")
    private let cancelled = Atomic(value: false)
    private let asset: AVAsset
    private let composition: AVVideoComposition?
    private let size: CGSize
    private let requests: () -> VideoThumbnailRequests?
    private let gradually: Bool
    private var updated: (([CGImage?], Bool) -> Void)?
    private var generator: AVAssetImageGenerator?
    private var pending: VideoThumbnailRequests?
    private var images: [CGImage?] = []
    private var finished = false

    init(asset: AVAsset, composition: AVVideoComposition?, size: CGSize, requests: @escaping () -> VideoThumbnailRequests?, gradually: Bool, updated: @escaping ([CGImage?], Bool) -> Void) {
        self.asset = asset
        self.composition = composition
        self.size = size
        self.requests = requests
        self.gradually = gradually
        self.updated = updated
    }

    func start() {
        self.queue.justDispatch { [weak self] in
            guard let self, !self.cancelled.with({ $0 }) else { return }
            guard let requests = self.requests() else {
                self.finish()
                return
            }
            self.images = Array(repeating: nil, count: requests.count)
            self.pending = requests
            guard !self.cancelled.with({ $0 }) else { return }
            let generator = AVAssetImageGenerator(asset: self.asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = self.size
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            generator.videoComposition = self.composition
            self.generator = generator
            let times = requests.ticks.map { NSValue(time: CMTime(value: $0, timescale: requests.timescale)) }
            generator.generateCGImagesAsynchronously(forTimes: times) { [weak self] time, image, _, result, _ in
                guard let self, time.isNumeric, !self.cancelled.with({ $0 }) else { return }
                self.queue.justDispatch { [weak self] in
                    self?.receive(value: time.value, timescale: time.timescale, epoch: time.epoch, image: result == .succeeded ? image : nil)
                }
            }
        }
    }

    private func receive(value: Int64, timescale: Int32, epoch: Int64, image: CGImage?) {
        guard !self.finished, !self.cancelled.with({ $0 }),
              let slots = self.pending?.take(value: value, timescale: timescale, epoch: epoch) else { return }
        for slot in slots {
            self.images[slot] = image
        }
        if self.pending?.isComplete == true {
            self.finish()
        } else if self.gradually {
            self.updated?(self.images, false)
        }
    }

    private func finish() {
        guard !self.finished, !self.cancelled.with({ $0 }) else { return }
        self.finished = true
        let updated = self.updated
        self.updated = nil
        self.generator = nil
        self.pending = nil
        updated?(self.images, true)
        self.images.removeAll()
    }

    func cancel() {
        guard !self.cancelled.swap(true) else { return }
        self.queue.justDispatch {
            self.updated = nil
            self.generator?.cancelAllCGImageGeneration()
            self.generator = nil
            self.pending = nil
            self.images.removeAll()
        }
    }
}

public func generateVideoScrubberThumbs(for asset: AVAsset, composition: AVVideoComposition?, size: NSSize, count: Int, gradually: Bool, blur: Bool) -> Signal<([CGImage], Bool), NoError> {
    return Signal { subscriber in
        guard let size = videoEditorThumbnailSize(size), count > 0, count <= VideoThumbnailSchedule.maximumCount else {
            subscriber.putNext(([], true))
            subscriber.putCompletion()
            return EmptyDisposable
        }
        var placeholder: CGImage?
        let request = VideoEditorImageRequest(asset: asset, composition: composition, size: size, requests: {
            let duration = asset.duration
            guard duration.isNumeric, let schedule = VideoThumbnailSchedule(durationTicks: duration.value, timescale: duration.timescale, count: count) else { return nil }
            return VideoThumbnailRequests(ticks: schedule.ticks, timescale: schedule.timescale)
        }, gradually: gradually, updated: { images, complete in
            let frames = filledVideoThumbnails(images) { first in
                if blur, placeholder == nil { placeholder = videoEditorThumbnailImage(first, size: size, blurred: true) ?? first }
                return placeholder
            }
            subscriber.putNext((frames, complete))
            if complete { subscriber.putCompletion() }
        })
        request.start()
        return ActionDisposable { request.cancel() }
    }
}

public func generateVideoAvatarPreview(for asset: AVComposition, composition: AVVideoComposition?, highSize: NSSize, lowSize: NSSize, at seconds: Double) -> Signal<(CGImage?, CGImage?), NoError> {
    return Signal { subscriber in
        guard let highSize = videoEditorThumbnailSize(highSize), let lowSize = videoEditorThumbnailSize(lowSize), seconds.isFinite, seconds >= 0 else {
            subscriber.putNext((nil, nil))
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let request = VideoEditorImageRequest(asset: asset, composition: composition, size: highSize, requests: {
            let duration = asset.duration
            guard duration.isNumeric, duration.seconds.isFinite, duration.seconds > 0, seconds < duration.seconds else { return nil }
            let time = CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
            guard time.isNumeric, time >= .zero, time < duration else { return nil }
            return VideoThumbnailRequests(ticks: [time.value], timescale: time.timescale)
        }, gradually: false, updated: { images, _ in
            let image = images.first ?? nil
            let thumbnail = image.flatMap { videoEditorThumbnailImage($0, size: lowSize, blurred: false) }
            subscriber.putNext((image, thumbnail))
            subscriber.putCompletion()
        })
        request.start()
        return ActionDisposable { request.cancel() }
    }
}

public func generatePlatformVideoScrubberThumbs(asset: AnyObject, composition: AnyObject, size: CGSize, count: Int) -> Signal<([CGImage], Bool), NoError>? {
    guard let asset = asset as? AVAsset, let composition = composition as? AVVideoComposition else { return nil }
    return generateVideoScrubberThumbs(for: asset, composition: composition, size: size, count: count, gradually: true, blur: true)
}

public func generatePlatformVideoAvatarPreview(asset: AnyObject, composition: AnyObject, highSize: CGSize, lowSize: CGSize, seconds: Double) -> Signal<(CGImage?, CGImage?), NoError>? {
    guard let asset = asset as? AVComposition, let composition = composition as? AVVideoComposition else { return nil }
    return generateVideoAvatarPreview(for: asset, composition: composition, highSize: highSize, lowSize: lowSize, at: seconds)
}
