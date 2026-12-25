import Foundation
import LoomCore
import PlatformServices
import SwiftSignalKit
import TelegramMediaImages
#if canImport(AVFoundation)
import AssetBytes

extension AssetThumbnails: @retroactive VideoThumbnailSource {}

public func generateVideoScrubberThumbs<Asset: ThumbnailAsset>(for asset: Asset, composition: Asset.VideoComposition?, size: CGSize, count: Int, gradually: Bool, blur: Bool) -> Signal<([LoomPixelImage], Bool), NoError> {
    asset.thumbnails(composition: composition).scrubber(size: size, count: count, gradually: gradually, blur: blur)
}
#endif

private func editedVideo(_ asset: AnyObject, _ composition: AnyObject) -> VideoThumbnailSource? {
    #if canImport(AVFoundation)
    return AssetThumbnails.fromPlatformAsset(asset, composition: composition)
    #else
    return PortableVideoStills(asset: asset, composition: composition)
    #endif
}

public func generatePlatformVideoScrubberThumbs(asset: AnyObject, composition: AnyObject, size: CGSize, count: Int) -> Signal<([LoomPixelImage], Bool), NoError>? {
    editedVideo(asset, composition)?.scrubber(size: size, count: count, gradually: true, blur: true)
}

public func generatePlatformVideoAvatarPreview(asset: AnyObject, composition: AnyObject, highSize: CGSize, lowSize: CGSize, seconds: Double) -> Signal<(LoomPixelImage?, LoomPixelImage?), NoError>? {
    editedVideo(asset, composition)?.avatarPreview(highSize: highSize, lowSize: lowSize, at: seconds)
}
