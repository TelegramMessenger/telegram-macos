import ImageDecodeXPC
import SwiftSignalKit
import TelegramCore
import Foundation
import Postbox
import LoomUI
import RangeSet
import FoundationUtils
import TelegramUtils

public func chatMessageSlotSticker(postbox: Postbox, value: SlotMachineValue, scale: CGFloat, size: NSSize, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    let resource = LocalFileReferenceMediaResource(localFilePath: "", randomId: 0)
    let representation = CachedSlotMachineRepresentation(value: value, size: size)
    let signal: Signal<ImageRenderData, NoError> = postbox.mediaBox.cachedResourceRepresentation(resource, representation: representation, complete: true, fetch: true, attemptSynchronously: synchronousLoad) |> map { data in
        if data.complete {
            let bytes = data.read()
            return ImageRenderData(nil, bytes, true, fullSizeIdentity: mediaDecodeIdentity(resource, representation: representation, data: bytes))
        } else {
            return ImageRenderData(nil, nil, false)
        }
        } |> runOn(synchronousLoad ? .mainQueue() : resourcesQueue)
    
    return signal |> map { data in
        return ImageDataTransformation(data: data, execute: { arguments, data in
            return drawPrerenderedSticker(arguments: arguments, data: data, scale: scale)
        })
    }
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
    
    
    let representation = CachedDiceRepresentation(emoji: emoji, value: value, size: size)
    let signal: Signal<ImageRenderData, NoError> = postbox.mediaBox.cachedResourceRepresentation(file.resource, representation: representation, complete: true, fetch: true, attemptSynchronously: synchronousLoad) |> map { data in
        if data.complete {
            let bytes = data.read()
            return ImageRenderData(nil, bytes, true, fullSizeIdentity: mediaDecodeIdentity(file.resource, representation: representation, data: bytes))
        } else {
            return ImageRenderData(nil, nil, false)
        }
    } |> runOn(synchronousLoad ? .mainQueue() : resourcesQueue)
    
    return signal |> map { data in
        return ImageDataTransformation(data: data, execute: { arguments, data in
            return drawPrerenderedSticker(arguments: arguments, data: data, scale: scale)
        })
    }
}
