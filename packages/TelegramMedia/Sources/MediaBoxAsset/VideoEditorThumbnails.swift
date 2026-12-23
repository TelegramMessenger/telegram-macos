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

public func generateVideoAvatarPreview<Asset: ThumbnailAsset>(for asset: Asset, composition: Asset.VideoComposition?, highSize: CGSize, lowSize: CGSize, at seconds: Double) -> Signal<(LoomPixelImage?, LoomPixelImage?), NoError> {
    asset.thumbnails(composition: composition).avatarPreview(highSize: highSize, lowSize: lowSize, at: seconds)
}
