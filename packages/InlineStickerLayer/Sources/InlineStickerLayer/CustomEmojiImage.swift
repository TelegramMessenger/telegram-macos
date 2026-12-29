import Colors
import FoundationUtils
import LoomCore
import Foundation
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils

func inlineStickerTintColor(for file: TelegramMediaFile, textColor: PlatformColor, override: PlatformColor?) -> PlatformColor? {
    if let override { return override }
    if file.paintToText { return textColor }
    if isDefaultStatusesPackId(file.emojiReference) { return theme.colors.accent }
    return nil
}

func inlineStickerImageSignal(for file: TelegramMediaFile, engine: TelegramEngine, reference: FileMediaReference, aspectSize: CGSize, scale: CGFloat, fetched: Bool) -> Signal<ImageDataTransformation, NoError> {
    if file.mimeType == "image/webp" {
        return chatMessageSticker(engine: engine, file: reference, small: aspectSize.width <= 5, scale: scale, fetched: fetched)
    }
    return chatMessageAnimatedSticker(engine: engine, file: reference, small: aspectSize.width <= 5, scale: scale, size: aspectSize, fetched: fetched, thumbAtFrame: 0, isVideo: file.fileName == "webm-preview" || file.isVideoSticker)
}

public func customEmojiImage(_ file: TelegramMediaFile, account: Account, size: NSSize, scale: CGFloat, textColor: PlatformColor, tint: PlatformColor? = nil) -> Signal<LoomPixelImage?, NoError> {
    let aspectSize = file.dimensions?.size.aspectFitted(size) ?? size
    let fill = inlineStickerTintColor(for: file, textColor: textColor, override: tint)
    let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: aspectSize, boundingSize: size, emptyColor: fill.map { .fill($0.cgColor) }, scale: scale)
    let data = inlineStickerImageSignal(for: file, engine: TelegramEngine(account: account), reference: file.packFileReference, aspectSize: aspectSize, scale: scale, fetched: true)
    return data |> map { transformation in
        let context = transformation.execute(arguments, transformation.data)
        return context?.displayImage(content: true)
    }
}
