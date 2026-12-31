import ImageDecodeXPC
import SwiftSignalKit
import TelegramCore
import Foundation
import LoomApp; import LoomUI
import FoundationUtils
import TelegramUtils

public func chatMessageSlotSticker(account: Account, value: SlotMachineValue, scale: CGFloat, size: NSSize, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    prerenderedSticker(account: account, resource: LocalFileReferenceMediaResource(localFilePath: "", randomId: 0),
                       representation: CachedSlotMachineRepresentation(value: value, size: size), scale: scale, synchronousLoad: synchronousLoad)
}

func prerenderedStickerTransformation(_ data: EngineRawMediaResourceData, resource: EngineRawMediaResource, representation: EngineRawCachedMediaResourceRepresentation, scale: CGFloat) -> ImageDataTransformation {
    let bytes = data.complete ? data.read() : nil
    return ImageDataTransformation(data: ImageRenderData(nil, bytes, data.complete, fullSizeIdentity: mediaDecodeIdentity(resource, representation: representation, data: bytes)), execute: { arguments, data in
        drawPrerenderedSticker(arguments: arguments, data: data, scale: scale)
    })
}

private func prerenderedSticker(account: Account, resource: EngineRawMediaResource, representation: EngineMediaResourceRepresentation, scale: CGFloat, synchronousLoad: Bool) -> Signal<ImageDataTransformation, NoError> {
    TelegramEngine(account: account).resources.cachedRepresentation(resource: EngineMediaResource(resource), representation: representation, complete: true, attemptSynchronously: synchronousLoad)
    |> map { prerenderedStickerTransformation($0.mediaResourceData, resource: resource, representation: representation, scale: scale) }
    |> runOn(synchronousLoad ? .mainQueue() : resourcesQueue)
}

func drawPrerenderedSticker(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> LoomPicture? {
    let image = data.fullSizeComplete ? data.fullSizeData.flatMap { isolatedCGImage(data: $0, sourceIdentity: data.fullSizeIdentity) } : nil
    let thumbnail = image == nil ? data.thumbnailData.flatMap { isolatedCGImage(data: $0, sourceIdentity: data.thumbnailIdentity) }.flatMap { blurredStickerThumbnail($0) } : nil
    let rect = arguments.centered(arguments.imageSize, scale: scale)
    return arguments.picture(scale: scale, isHighQuality: image != nil) { drawing in
        if case let .color(color)? = arguments.emptyColor { drawing.fill(arguments.drawingRect, color) }
        if let image {
            drawing.draw(image, in: rect, quality: .medium)
        } else if let thumbnail {
            drawing.draw(thumbnail, in: stickerThumbnailRect(thumbnail, in: rect), quality: .low, blend: arguments.emptyColor == nil ? .copy : .normal)
        }
    }
}

public func chatMessageDiceSticker(account: Account, file: TelegramMediaFile, emoji: String, value: String, scale: CGFloat, size: NSSize, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    prerenderedSticker(account: account, resource: file.resource, representation: CachedDiceRepresentation(emoji: emoji, value: value, size: size),
                       scale: scale, synchronousLoad: synchronousLoad)
}
