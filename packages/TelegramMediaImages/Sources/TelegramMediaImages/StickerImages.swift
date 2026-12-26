import ImageDecodeXPC
import SwiftSignalKit
import TelegramCore
import Foundation
import Postbox
import LoomUI
import FoundationUtils
import TelegramUtils

public func chatMessageSlotSticker(postbox: Postbox, value: SlotMachineValue, scale: CGFloat, size: NSSize, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    prerenderedSticker(postbox: postbox, resource: LocalFileReferenceMediaResource(localFilePath: "", randomId: 0),
                       representation: CachedSlotMachineRepresentation(value: value, size: size), scale: scale, synchronousLoad: synchronousLoad)
}

func prerenderedStickerTransformation(_ data: MediaResourceData, resource: MediaResource, representation: CachedMediaResourceRepresentation, scale: CGFloat) -> ImageDataTransformation {
    let bytes = data.complete ? data.read() : nil
    return ImageDataTransformation(data: ImageRenderData(nil, bytes, data.complete, fullSizeIdentity: mediaDecodeIdentity(resource, representation: representation, data: bytes)), execute: { arguments, data in
        drawPrerenderedSticker(arguments: arguments, data: data, scale: scale)
    })
}

private func prerenderedSticker(postbox: Postbox, resource: MediaResource, representation: CachedMediaResourceRepresentation, scale: CGFloat, synchronousLoad: Bool) -> Signal<ImageDataTransformation, NoError> {
    postbox.mediaBox.cachedResourceRepresentation(resource, representation: representation, complete: true, fetch: true, attemptSynchronously: synchronousLoad)
    |> map { prerenderedStickerTransformation($0, resource: resource, representation: representation, scale: scale) }
    |> runOn(synchronousLoad ? .mainQueue() : resourcesQueue)
}

func drawPrerenderedSticker(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> LoomPicture? {
    let image = data.fullSizeComplete ? data.fullSizeData.flatMap { isolatedCGImage(data: $0, sourceIdentity: data.fullSizeIdentity) } : nil
    let thumbnail = image == nil ? data.thumbnailData.flatMap { isolatedCGImage(data: $0, sourceIdentity: data.thumbnailIdentity) }.flatMap { blurredStickerThumbnail($0) } : nil
    let rect = arguments.centered(arguments.imageSize, scale: scale)
    var drawing = LoomPictureDrawing(size: arguments.drawingSize, scale: scale.isZero ? System.backingScale : scale)
    drawing.isHighQuality = image != nil
    if case let .color(color)? = arguments.emptyColor { drawing.fill(arguments.drawingRect, color) }
    if let image {
        drawing.draw(image, in: rect, quality: .medium)
    } else if let thumbnail {
        drawing.draw(thumbnail, in: stickerThumbnailRect(thumbnail, in: rect), quality: .low, blend: arguments.emptyColor == nil ? .copy : .normal)
    }
    return drawing.render()
}

public func chatMessageDiceSticker(postbox: Postbox, file: TelegramMediaFile, emoji: String, value: String, scale: CGFloat, size: NSSize, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    prerenderedSticker(postbox: postbox, resource: file.resource, representation: CachedDiceRepresentation(emoji: emoji, value: value, size: size),
                       scale: scale, synchronousLoad: synchronousLoad)
}
