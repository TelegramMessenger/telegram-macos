import ImageDecodeXPC
import DocumentXPC
import Cocoa
import SwiftSignalKit
import TelegramCore
import FastBlur
import Postbox
import TGUIKit
import AVFoundation
import Accelerate
import ColorPalette
import ThemeSettings
import RangeSet
import ImageIO
import FoundationUtils
import TelegramMediaResources
import Localization
import TelegramUtils
import TelegramContext
import TelegramTheme

public func chatMessageSlotSticker(postbox: Postbox, value: SlotMachineValue, scale: CGFloat, size: NSSize, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    
    let signal: Signal<ImageRenderData, NoError> = postbox.mediaBox.cachedResourceRepresentation(LocalFileReferenceMediaResource(localFilePath: "", randomId: 0), representation: CachedSlotMachineRepresentation(value: value, size: size), complete: true, fetch: true, attemptSynchronously: synchronousLoad) |> map { data in
        if data.complete {
            return ImageRenderData(nil, data.read(), true)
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

func drawPrerenderedSticker(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> DrawingContext? {
    let context = DrawingContext(size: arguments.drawingSize, scale: scale, clear: true)

    let drawingRect = arguments.drawingRect
    let fittedSize = arguments.imageSize
    let fittedRect = CGRect(origin: CGPoint(x: drawingRect.origin.x + floorToScreenPixels(scale, (drawingRect.size.width - fittedSize.width) / 2.0), y: drawingRect.origin.y + floorToScreenPixels(scale, (drawingRect.size.height - fittedSize.height) / 2.0)), size: fittedSize)
    //let fittedRect = arguments.drawingRect

    var fullSizeImage: CGImage?
    if let fullSizeData = data.fullSizeData, data.fullSizeComplete {
        if let image = isolatedCGImage(data: fullSizeData, sourceIdentity: data.fullSizeIdentity) {
            fullSizeImage = image
        }
    }

    var thumbnailImage: CGImage?
    if fullSizeImage == nil, let thumbnailData = data.thumbnailData {
        if let image = isolatedCGImage(data: thumbnailData, sourceIdentity: data.thumbnailIdentity) {
            thumbnailImage = image
        }
    }

    var blurredThumbnailImage: CGImage?
    let thumbnailInset: CGFloat = 10.0
    if let thumbnailImage = thumbnailImage {
        let thumbnailSize = thumbnailImage.size
        var thumbnailContextSize = thumbnailSize.aspectFitted(CGSize(width: 150.0, height: 150.0))
        let thumbnailDrawingSize = thumbnailContextSize
        thumbnailContextSize.width += thumbnailInset * 2.0
        thumbnailContextSize.height += thumbnailInset * 2.0
        let thumbnailContext = DrawingContext(size: thumbnailContextSize, scale: 1.0, clear: true)
        thumbnailContext.withFlippedContext(isHighQuality: false, { c in
            let cgImage = thumbnailImage
            c.setBlendMode(.normal)
            c.interpolationQuality = .medium

            c.draw(cgImage, in: CGRect(origin: CGPoint(x: thumbnailInset, y: thumbnailInset), size: thumbnailDrawingSize))
        })
        stickerThumbnailAlphaBlur(Int32(thumbnailContextSize.width), Int32(thumbnailContextSize.height), Int32(thumbnailContext.bytesPerRow), thumbnailContext.bytes)

        blurredThumbnailImage = thumbnailContext.generateImage()
    }

    context.withFlippedContext(isHighQuality: data.fullSizeData != nil, { c in
        if let color = arguments.emptyColor {
            c.setBlendMode(.normal)
            switch color {
            case let .color(color):
                c.setFillColor(color.cgColor)
            default:
                break
            }
            c.fill(drawingRect)
        } else {
            c.setBlendMode(.copy)
        }

        if let blurredThumbnailImage = blurredThumbnailImage, fullSizeImage == nil {
            c.interpolationQuality = .low
            let thumbnailScaledInset = thumbnailInset * (fittedRect.width / blurredThumbnailImage.size.width)
            c.draw(blurredThumbnailImage, in: fittedRect.insetBy(dx: -thumbnailScaledInset, dy: -thumbnailScaledInset))
        }

        if let fullSizeImage = fullSizeImage {
            let cgImage = fullSizeImage
            c.setBlendMode(.normal)

            c.interpolationQuality = .medium

            c.draw(cgImage, in: fittedRect)
        }
    })

    return context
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

func drawChatMessageStickerPackThumbnail(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat, fullSizeData: Data?) -> DrawingContext? {
    let context = DrawingContext(size: arguments.drawingSize, scale: scale, clear: true)

    let drawingRect = arguments.drawingRect
    let fittedSize = arguments.imageSize
    let fittedRect = CGRect(origin: CGPoint(x: drawingRect.origin.x + floorToScreenPixels(scale, (drawingRect.size.width - fittedSize.width) / 2.0), y: drawingRect.origin.y + floorToScreenPixels(scale, (drawingRect.size.height - fittedSize.height) / 2.0)), size: fittedSize)

    var fullSizeImage: CGImage?
    if let fullSizeData = fullSizeData {
        if let image = isolatedCGImage(data: fullSizeData, sourceIdentity: data.fullSizeIdentity) {
            fullSizeImage = image
        }
    }

    context.withFlippedContext(isHighQuality: fullSizeImage != nil, { c in
        if let color = arguments.emptyColor {
            c.setBlendMode(.normal)
            switch color {
            case let .color(color):
                c.setFillColor(color.cgColor)
            default:
                break
            }
            c.fill(drawingRect)
        } else {
            c.setBlendMode(.copy)
        }

        if let fullSizeImage = fullSizeImage {
            let cgImage = fullSizeImage
            c.setBlendMode(.normal)
            c.interpolationQuality = .medium
            c.draw(cgImage, in: fittedRect)
        }
    })

    return context
}
