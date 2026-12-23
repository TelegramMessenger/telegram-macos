import SwiftSignalKit
import Foundation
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

public protocol VideoThumbnailSource {
    typealias Time = (value: Int64, timescale: Int32)
    typealias Reply = (Int64, Int32, Int64, CGImage?) -> Void
    var duration: Time? { get }
    func thumbnailTime(at seconds: Double) -> Time?
    func generate(size: CGSize, ticks: [Int64], timescale: Int32, reply: @escaping Reply) -> () -> Void
}

public extension VideoThumbnailSource {
    private func request(size: CGSize, count: Int, seconds: Double? = nil, gradually: Bool, update: @escaping ([CGImage?], Bool) -> Void) -> Disposable {
        let request = VideoThumbnailRequest<CGImage>(gradually: gradually, requests: {
            if let seconds {
                guard let time = self.thumbnailTime(at: seconds) else { return nil }
                return VideoThumbnailRequests(ticks: [time.value], timescale: time.timescale)
            }
            guard let duration = self.duration, let schedule = VideoThumbnailSchedule(durationTicks: duration.value, timescale: duration.timescale, count: count) else { return nil }
            return VideoThumbnailRequests(ticks: schedule.ticks, timescale: schedule.timescale)
        }, generate: { requests, reply in
            self.generate(size: size, ticks: requests.ticks, timescale: requests.timescale, reply: reply)
        }, update: update)
        return ActionDisposable { request.cancel() }
    }

    func scrubber(size: CGSize, count: Int, gradually: Bool, blur: Bool) -> Signal<([CGImage], Bool), NoError> {
        return Signal { subscriber in
            guard let size = videoEditorThumbnailSize(size), count > 0, count <= VideoThumbnailSchedule.maximumCount else {
                subscriber.putNext(([], true))
                subscriber.putCompletion()
                return EmptyDisposable
            }
            var placeholder: CGImage?
            return self.request(size: size, count: count, gradually: gradually) { images, complete in
                let frames = filledVideoThumbnails(images) { first in
                    if blur, placeholder == nil { placeholder = videoEditorThumbnailImage(first, size: size, blurred: true) ?? first }
                    return placeholder
                }
                subscriber.putNext((frames, complete))
                if complete { subscriber.putCompletion() }
            }
        }
    }

    func avatarPreview(highSize: CGSize, lowSize: CGSize, at seconds: Double) -> Signal<(CGImage?, CGImage?), NoError> {
        return Signal { subscriber in
            guard let highSize = videoEditorThumbnailSize(highSize), let lowSize = videoEditorThumbnailSize(lowSize), seconds.isFinite, seconds >= 0 else {
                subscriber.putNext((nil, nil))
                subscriber.putCompletion()
                return EmptyDisposable
            }
            return self.request(size: highSize, count: 1, seconds: seconds, gradually: false) { images, _ in
                let image = images.first ?? nil
                let thumbnail = image.flatMap { videoEditorThumbnailImage($0, size: lowSize, blurred: false) }
                subscriber.putNext((image, thumbnail))
                subscriber.putCompletion()
            }
        }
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
