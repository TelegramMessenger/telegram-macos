import Foundation
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramMediaImages

struct VideoThumbnails: VideoThumbnailSource {
    let source: PlatformVideoThumbnails

    var duration: Time? { source.duration }

    func thumbnailTime(at seconds: Double) -> Time? { source.thumbnailTime(at: seconds) }

    func generate(size: CGSize, ticks: [Int64], timescale: Int32, reply: @escaping Reply) -> () -> Void {
        source.generate(size: size, ticks: ticks, timescale: timescale) { reply($0, $1, $2, $3?.cgImage) }
    }

    static func edited(_ asset: AnyObject, composition: AnyObject) -> VideoThumbnails? {
        Platform.current.videoMedia?.thumbnails(ofAsset: asset, composition: composition).map(VideoThumbnails.init)
    }
}

public func generatePlatformVideoScrubberThumbs(asset: AnyObject, composition: AnyObject, size: CGSize, count: Int) -> Signal<([LoomPixelImage], Bool), NoError>? {
    VideoThumbnails.edited(asset, composition: composition)?.scrubber(size: size, count: count, gradually: true, blur: true)
}

public func generatePlatformVideoAvatarPreview(asset: AnyObject, composition: AnyObject, highSize: CGSize, lowSize: CGSize, seconds: Double) -> Signal<(LoomPixelImage?, LoomPixelImage?), NoError>? {
    VideoThumbnails.edited(asset, composition: composition)?.avatarPreview(highSize: highSize, lowSize: lowSize, at: seconds)
}
