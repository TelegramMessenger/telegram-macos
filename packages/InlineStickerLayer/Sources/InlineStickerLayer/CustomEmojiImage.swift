import Colors
import FoundationUtils
import LoomCore
import Foundation
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils

public func customEmojiImage(_ file: TelegramMediaFile, account: Account, size: NSSize, scale: CGFloat, textColor: PlatformColor, tint: PlatformColor? = nil) -> Signal<LoomPixelImage?, NoError> {
    let aspectSize = file.dimensions?.size.aspectFitted(size) ?? size
    let reference: FileMediaReference
    if let pack = file.stickerReference ?? file.emojiReference {
        reference = .stickerPack(stickerPack: pack, media: file)
    } else {
        reference = .standalone(media: file)
    }
    var fill: PlatformColor?
    if isDefaultStatusesPackId(file.emojiReference) { fill = theme.colors.accent }
    if file.paintToText { fill = textColor }
    if let tint { fill = tint }
    let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: aspectSize, boundingSize: size, emptyColor: fill.map { .fill($0.cgColor) }, scale: scale)
    let data: Signal<ImageDataTransformation, NoError>
    if file.mimeType == "image/webp" {
        data = chatMessageSticker(postbox: account.postbox, file: reference, small: aspectSize.width <= 5, scale: scale, fetched: true)
    } else {
        data = chatMessageAnimatedSticker(postbox: account.postbox, file: reference, small: aspectSize.width <= 5, scale: scale, size: aspectSize, fetched: true, thumbAtFrame: 0, isVideo: file.fileName == "webm-preview" || file.isVideoSticker)
    }
    return data |> map { transformation in
        let context = transformation.execute(arguments, transformation.data)
        return context?.displayImage(content: true)
    }
}
