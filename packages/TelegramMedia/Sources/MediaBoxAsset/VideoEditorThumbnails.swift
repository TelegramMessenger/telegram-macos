#if canImport(AVFoundation)
import AssetBytes
import Foundation
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramMediaImages

extension AssetThumbnails: @retroactive VideoThumbnailSource {}

public func generateVideoScrubberThumbs<Asset: ThumbnailAsset>(for asset: Asset, composition: Asset.VideoComposition?, size: CGSize, count: Int, gradually: Bool, blur: Bool) -> Signal<([LoomPixelImage], Bool), NoError> {
    asset.thumbnails(composition: composition).scrubber(size: size, count: count, gradually: gradually, blur: blur)
}

public func generatePlatformVideoScrubberThumbs(asset: AnyObject, composition: AnyObject, size: CGSize, count: Int) -> Signal<([LoomPixelImage], Bool), NoError>? {
    AssetThumbnails.fromPlatformAsset(asset, composition: composition)?.scrubber(size: size, count: count, gradually: true, blur: true)
}

public func generatePlatformVideoAvatarPreview(asset: AnyObject, composition: AnyObject, highSize: CGSize, lowSize: CGSize, seconds: Double) -> Signal<(LoomPixelImage?, LoomPixelImage?), NoError>? {
    AssetThumbnails.fromPlatformAsset(asset, composition: composition)?.avatarPreview(highSize: highSize, lowSize: lowSize, at: seconds)
}
#endif
