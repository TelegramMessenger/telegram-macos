import ImageDecodeXPC
import Foundation
import AppKit
import AVFoundation
import ImageIO
import CoreServices
import TelegramCore
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramMedia
import TelegramTheme
import CoreMedia


public func transformOutgoingMessageMedia(postbox: Postbox, network: Network, reference: AnyMediaReference, opportunistic: Bool) -> Signal<AnyMediaReference?, NoError> {
    switch reference.media {
    case let file as TelegramMediaFile:
        let signal = Signal<(MediaResourceData, String?), NoError> { subscriber in
            let fetch = fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: .other, userContentType: MediaResourceUserContentType(file: file), reference: reference.resourceReference(file.resource), statsCategory: .file).start()
            let extSignal: Signal<String?, NoError> = resourceType(mimeType: file.mimeType)
            let dataSignal: Signal<(MediaResourceData, String?), NoError> = extSignal |> mapToSignal { ext -> Signal<(MediaResourceData, String?), NoError> in
                let resourceSignal: Signal<MediaResourceData, NoError> = postbox.mediaBox.resourceData(file.resource, option: .complete(waitUntilFetchStatus: true))
                return resourceSignal |> map { result -> (MediaResourceData, String?) in
                    (result, ext)
                }
            }
            let data = dataSignal.start(next: { next in
                subscriber.putNext(next)
                if next.0.complete {
                    subscriber.putCompletion()
                }
            })
            return ActionDisposable {
                fetch.dispose()
                data.dispose()
            }
        }
        let result: Signal<(MediaResourceData, String?), NoError> = opportunistic ? (signal |> take(1)) : signal
        return result |> mapToSignal { data -> Signal<AnyMediaReference?, NoError> in
            if data.0.complete {
                let buildSignal: Signal<AnyMediaReference?, NoError> = makeTransformedOutgoingFileSignal(postbox: postbox, file: file, data: data)
                let queue: Queue = opportunistic ? Queue.mainQueue() : Queue(queue: ImageDecodeClient.synchronousQueue)
                return buildSignal |> runOn(queue)
            } else if opportunistic {
                return .single(nil)
            } else {
                return .complete()
            }
        }
    default:
        return .single(nil)
    }
}

private func makeTransformedOutgoingFileSignal(postbox: Postbox, file: TelegramMediaFile, data: (MediaResourceData, String?)) -> Signal<AnyMediaReference?, NoError> {
    return Signal<AnyMediaReference?, NoError> { subscriber in
        let resource = file.resource as? LocalFileReferenceMediaResource
        var size = resource?.size
        if resource == nil {
            size = Int64(data.0.size)
        }
        var thumbImage: CGImage? = nil
        let thumbedFile: String
        let thumbedExtension: String
        if let resource = resource {
            thumbedFile = resource.localFilePath
            thumbedExtension = resource.localFilePath.nsstring.pathExtension
        } else {
            thumbedFile = data.0.storagePath
            if file.isVideo && file.isAnimated {
                thumbedExtension = "mp4"
            } else {
                thumbedExtension = file.fileName?.nsstring.pathExtension ?? data.1 ?? "mp4"
            }
        }
        if file.mimeType.hasPrefix("image/") {
            if let thumbData = MediaBoxContent.read(path: thumbedFile) {
                let options = NSMutableDictionary()
                options.setValue(320 as NSNumber, forKey: kCGImageSourceThumbnailMaxPixelSize as String)
                options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailFromImageAlways as String)
                options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailWithTransform as String)
                if let imageSource = remoteImageSourceCreateWithData(thumbData as CFData, nil) {
                    thumbImage = remoteImageSourceCreateThumbnailAtIndex(imageSource, 0, options)
                }
            }
        } else if file.mimeType.hasPrefix("video/") {
            let asset = mediaBoxAsset(path: thumbedFile, pathExtension: thumbedExtension.isEmpty ? "mp4" : thumbedExtension)
            let imageGenerator = AVAssetImageGenerator(asset: asset)
            imageGenerator.maximumSize = CGSize(width: 320, height: 320)
            imageGenerator.appliesPreferredTrackTransform = true
            thumbImage = try? imageGenerator.copyCGImage(at: CMTime(seconds: 0.0, preferredTimescale: asset.duration.timescale), actualTime: nil)
        }
        if let image = thumbImage {
            let options = NSMutableDictionary()
            options.setValue(320 as NSNumber, forKey: kCGImageDestinationImageMaxPixelSize as String)
            let colorQuality: Float = 0.2
            options.setObject(colorQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
            options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailWithTransform as String)
            let mutableData: CFMutableData = NSMutableData() as CFMutableData
            if let colorDestination = CGImageDestinationCreateWithData(mutableData, kUTTypeJPEG, 1, options) {
                CGImageDestinationSetProperties(colorDestination, nil)
                CGImageDestinationAddImage(colorDestination, image, options as CFDictionary)
                if CGImageDestinationFinalize(colorDestination) {
                    let thumbnailResource = LocalFileMediaResource(fileId: arc4random64(), isSecretRelated: false)
                    postbox.mediaBox.storeResourceData(thumbnailResource.id, data: mutableData as Data)
                    let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(image.size), resource: thumbnailResource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
                    let updatedFile = file.withUpdatedSize(Int64(size ?? 0)).withUpdatedPreviewRepresentations([representation])
                    subscriber.putNext(AnyMediaReference.standalone(media: updatedFile))
                    return EmptyDisposable
                }
            }
        }
        subscriber.putNext(AnyMediaReference.standalone(media: file.withUpdatedSize(Int64(size ?? 0))))
        subscriber.putCompletion()
        return EmptyDisposable
    }
}
