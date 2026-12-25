import Foundation
import LoomCore
import LottiePlayer
import MediaDecodeXPC
import PlatformServices
import SwiftSignalKit
import TelegramMediaImages
#if canImport(AVFoundation)
import AssetBytes

extension AssetThumbnails: @retroactive VideoThumbnailSource {}
#endif

private func video(path: String) -> Signal<VideoThumbnailSource?, NoError> {
    #if canImport(AVFoundation)
    return .single(AssetFile(url: URL(fileURLWithPath: path)).thumbnails)
    #else
    return Signal { subscriber in
        let cancelled = Atomic(value: false)
        IsolatedVideoSource.open(path: path, isCancelled: { cancelled.with { $0 } }) { source in
            subscriber.putNext(source.map(DecodedThumbnails.init))
            subscriber.putCompletion()
        }
        return ActionDisposable { _ = cancelled.swap(true) }
    }
    #endif
}

private func editedVideo(_ asset: AnyObject, _ composition: AnyObject) -> VideoThumbnailSource? {
    #if canImport(AVFoundation)
    return AssetThumbnails.fromPlatformAsset(asset, composition: composition)
    #else
    return PortableVideoStills(asset: asset, composition: composition)
    #endif
}

public func videoFileScrubberThumbs(path: String, size: CGSize, count: Int) -> Signal<([LoomPixelImage], Bool), NoError> {
    video(path: path) |> mapToSignal { $0?.scrubber(size: size, count: count, gradually: true, blur: true) ?? .single(([], true)) }
}

public func generatePlatformVideoScrubberThumbs(asset: AnyObject, composition: AnyObject, size: CGSize, count: Int) -> Signal<([LoomPixelImage], Bool), NoError>? {
    editedVideo(asset, composition)?.scrubber(size: size, count: count, gradually: true, blur: true)
}

public func generatePlatformVideoAvatarPreview(asset: AnyObject, composition: AnyObject, highSize: CGSize, lowSize: CGSize, seconds: Double) -> Signal<(LoomPixelImage?, LoomPixelImage?), NoError>? {
    editedVideo(asset, composition)?.avatarPreview(highSize: highSize, lowSize: lowSize, at: seconds)
}

public extension VideoThumbnailSource {
    func thumbnailTime(at seconds: Double) -> Time? { PlatformVideoTime(seconds: seconds, timescale: 1_000_000_000).map { ($0.ticks, $0.timescale) } }
}

struct DecodedThumbnails: VideoThumbnailSource {
    let source: IsolatedVideoSource

    var duration: Time? { (source.info.duration.value, source.info.duration.timescale) }

    func generate(size: CGSize, ticks: [Int64], timescale: Int32, reply: @escaping Reply) -> () -> Void {
        let queue = DispatchQueue(label: "org.telegram.video-thumbnails.decoded", qos: .userInitiated)
        var remaining = ticks[...]
        func seek() {
            guard let tick = remaining.first else { return source.setOnAvailable(nil) }
            if tick > 0 { source.seek(toTimestamp: MediaDecodeTimestamp(value: tick, timescale: timescale)) }
            queue.async(execute: take)
        }
        func take() {
            guard let tick = remaining.first else { return }
            switch source.takeFrame(loop: false) {
            case .waiting: return
            case .end, .failed:
                for tick in remaining { reply(tick, timescale, 0, nil) }
                remaining = []
            case let .value(frame):
                reply(tick, timescale, 0, frame.image(info: source.info, maximumSize: size)?.cgImage)
                remaining.removeFirst()
            }
            seek()
        }
        source.setOnAvailable { queue.async(execute: take) }
        queue.async(execute: seek)
        return {
            queue.async {
                remaining = []
                source.setOnAvailable(nil)
            }
        }
    }
}

extension PortableVideoStills: @retroactive VideoThumbnailSource {
    public var duration: Time? { length.map { ($0.ticks, $0.timescale) } }

    public func generate(size: CGSize, ticks: [Int64], timescale: Int32, reply: @escaping Reply) -> () -> Void {
        let request = read(ticks: ticks, timescale: timescale, maximumSize: size) { tick, image in reply(tick, timescale, 0, image?.cgImage) }
        return { request.cancel() }
    }
}
