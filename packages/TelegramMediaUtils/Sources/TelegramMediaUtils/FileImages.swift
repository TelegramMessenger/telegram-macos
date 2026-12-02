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

private func chatMessageFileDatas(account: Account, fileReference: FileMediaReference, pathExtension: String? = nil, progressive: Bool = false, justThumbail: Bool = false, synchronousLoad: Bool = false) -> Signal<ImageRenderData, NoError> {
    if let smallestRepresentation = firstImageRepresentation(fileReference.media.previewRepresentations) {
        let thumbnailResource = smallestRepresentation.resource
        let fullSizeResource = largestImageRepresentation(fileReference.media.previewRepresentations)?.resource ?? smallestRepresentation.resource
        
        let maybeFullSize: Signal<MediaResourceData, NoError>
        if let external = fullSizeResource as? ExternalMusicAlbumArtResource {
            let engine = TelegramEngine(account: account)
            
            maybeFullSize = engine.resources.custom(
                id: fullSizeResource.id.stringRepresentation,
                fetch: EngineMediaResource.Fetch {
                    return fetchExternalMusicAlbumArtResource(engine: engine, file: fileReference, resource: external)
                },
                attemptSynchronously: synchronousLoad
            ) |> map {
                $0.mediaResourceData
            }

        } else {
            maybeFullSize = account.postbox.mediaBox.resourceData(fullSizeResource, pathExtension: pathExtension, attemptSynchronously: synchronousLoad)
        }
        
        let signal = maybeFullSize |> mapToSignal { maybeData -> Signal<ImageRenderData, NoError> in
            
           if maybeData.complete && !justThumbail {
            let fullData = maybeData.read()
            return .single(ImageRenderData(nil, fullData, fullData != nil, fullSizeIdentity: mediaDecodeIdentity(fullSizeResource, data: fullData)))
        } else {
                let fetchedThumbnail = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: fileReference.userLocation, userContentType: fileReference.userContentType, reference: fileReference.resourceReference(thumbnailResource))
                
                let thumbnail = Signal<(Data?, String?), NoError> { subscriber in
                    let fetchedDisposable = fetchedThumbnail.start()
                    let thumbnailDisposable = account.postbox.mediaBox.resourceData(thumbnailResource, pathExtension: pathExtension, attemptSynchronously: synchronousLoad).start(next: { next in
                        let data = next.size == 0 ? nil : next.read()
                        subscriber.putNext((data, mediaDecodeIdentity(thumbnailResource, data: data, complete: next.complete)))
                    }, error: subscriber.putError, completed: subscriber.putCompletion)
                    
                    return ActionDisposable {
                        fetchedDisposable.dispose()
                        thumbnailDisposable.dispose()
                    }
                }
                
                
                let fullSizeDataAndPath = account.postbox.mediaBox.resourceData(fullSizeResource, option: !progressive ? .complete(waitUntilFetchStatus: false) : .incremental(waitUntilFetchStatus: false), attemptSynchronously: synchronousLoad) |> map { next -> Data? in
                    return next.size == 0 || !next.complete ? nil : next.read()
                }
            
                //TODO
                return thumbnail |> mapToSignal { thumbnailData, thumbnailIdentity in
                    return fullSizeDataAndPath |> take(1) |> map { fullSizeData in
                        return ImageRenderData(thumbnailData, fullSizeData, fullSizeData != nil, thumbnailIdentity: thumbnailIdentity, fullSizeIdentity: mediaDecodeIdentity(fullSizeResource, data: fullSizeData))
                    }
                } |> then(Signal({ subscriber -> Disposable in
                    if !maybeData.complete, let fullSizeResource = fullSizeResource as? LocalFileReferenceMediaResource {
                        let data = localFilePhotoData(path: fullSizeResource.localFilePath, justThumbail: justThumbail)
                        subscriber.putNext(ImageRenderData(data.thumbnail, data.fullSize, true))
                    }
                    subscriber.putCompletion()
                    return EmptyDisposable
                }))
            }
            } |> filter({ $0.thumbnailData != nil || $0.fullSizeData != nil })
        
        return signal
    } else {
        return .never()
    }
}

public func putToTemp(image:NSImage, compress: Bool = true, typeIdentifier: String? = nil) -> Signal<String, NoError> {
    return Signal { (subscriber) in

        
        if compress {
            if let data = compressImageToJPEG(image.cgImage(forProposedRect: nil, context: nil, hints: nil)!, quality: compress ? 0.83 : 1.0) {
                let path = NSTemporaryDirectory() + "tg_image_\(arc4random()).jpeg"
                try? data.write(to: URL(fileURLWithPath: path))
                subscriber.putNext(path)
            }
        } else {
            
            var utType = typeIdentifier.map { $0 as CFString } ?? image._cgImage?.utType ?? kUTTypeJPEG
            if typeIdentifier != nil, image._cgImage?.bitmapInfo.contains(.floatComponents) == true {
                utType = kUTTypeTIFF
            }
                        
            //let ext = UTType(utType as String)?.preferredFilenameExtension ?? (utType as String).nsstring.pathExtension
            
            let ext = (UTTypeCopyPreferredTagWithClass(utType, kUTTagClassFilenameExtension)?.takeRetainedValue() as? String) ?? (utType as String).nsstring.pathExtension
            
            let path = NSTemporaryDirectory() + "tg_image_\(arc4random()).\(ext)"
            let options = NSMutableDictionary()
            let mutableData: CFMutableData = NSMutableData() as CFMutableData
            
            
            if let colorDestination = CGImageDestinationCreateWithData(mutableData, utType, 1, nil) {
                CGImageDestinationAddImage(colorDestination, image.cgImage(forProposedRect: nil, context: nil, hints: nil)!, options as CFDictionary)
                if CGImageDestinationFinalize(colorDestination) {
                    try? (mutableData as Data).write(to: URL(fileURLWithPath: path))
                    subscriber.putNext(path)
                }
            }
        }
        
        subscriber.putCompletion()
        
        return EmptyDisposable
    } |> runOn(resourcesQueue)
}

public func chatMessageImageFile(account: Account, fileReference: FileMediaReference, progressive: Bool = false, scale: CGFloat, synchronousLoad: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    let signal = chatMessageFileDatas(account: account, fileReference: fileReference, progressive: progressive, justThumbail: true, synchronousLoad: synchronousLoad)
    
    return signal |> map { data in
        return ImageDataTransformation(data: data, execute: { arguments, data in
            return drawChatMessageImageFile(arguments: arguments, data: data, scale: scale)
        })
    }
}

func drawChatMessageImageFile(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> DrawingContext? {
      let context = DrawingContext(size: arguments.drawingSize, scale: scale, clear: true)

      let drawingRect = arguments.drawingRect
      let fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize)//.fitted(arguments.imageSize)
      let fittedRect = CGRect(origin: CGPoint(x: floorToScreenPixels(System.backingScale, drawingRect.origin.x + floorToScreenPixels(scale, (drawingRect.size.width - fittedSize.width) / 2.0)), y: floorToScreenPixels(System.backingScale, drawingRect.origin.y + floorToScreenPixels(scale, (drawingRect.size.height - fittedSize.height) / 2.0))), size: fittedSize)



      var fullSizeImage: CGImage?

      if let fullSizeData = data.fullSizeData {
          let options = NSMutableDictionary()
         // options.setValue(max(fittedSize.width * 3, fittedSize.height * 3) as NSNumber, forKey: kCGImageSourceThumbnailMaxPixelSize as String)
          options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailFromImageAlways as String)
          options.setValue(false as NSNumber, forKey: kCGImageSourceShouldCache as String)
          options.setValue(false as NSNumber, forKey: kCGImageSourceShouldCacheImmediately as String)
        //  options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailWithTransform as String)

          if let imageSource = remoteImageSourceCreateWithData(fullSizeData as CFData, options, sourceIdentity: data.fullSizeIdentity) {
              if let image = remoteImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) {
                  fullSizeImage = image
              } else if let image = remoteImageSourceCreateImageAtIndex(imageSource, 0, options) {
                  fullSizeImage = image
              }
          }
      }

      let options = NSMutableDictionary()
    //  options.setValue(max(fittedSize.width * 3, fittedSize.height * 3) as NSNumber, forKey: kCGImageSourceThumbnailMaxPixelSize as String)
      options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailFromImageAlways as String)
      options.setValue(false as NSNumber, forKey: kCGImageSourceShouldCache as String)
      options.setValue(false as NSNumber, forKey: kCGImageSourceShouldCacheImmediately as String)
      options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailWithTransform as String)


      var thumbnailImage: CGImage?
      if let thumbnailData = data.thumbnailData, let imageSource = remoteImageSourceCreateWithData(thumbnailData as CFData, options, sourceIdentity: data.thumbnailIdentity), let image = remoteImageSourceCreateThumbnailAtIndex(imageSource, 0, options) {
          thumbnailImage = image
      }

      var blurredThumbnailImage: CGImage?
      if let thumbnailImage = thumbnailImage, fullSizeImage == nil {
          let thumbnailSize = CGSize(width: thumbnailImage.width, height: thumbnailImage.height)
          let thumbnailContextSize = thumbnailSize.aspectFitted(CGSize(width: 150.0, height: 150.0))
          let thumbnailContext = DrawingContext(size: thumbnailContextSize, scale: 1.0, clear: true)
          thumbnailContext.withFlippedContext { c in
              c.interpolationQuality = .none
              c.draw(thumbnailImage, in: CGRect(origin: CGPoint(), size: thumbnailContextSize))
          }
          telegramFastBlur(Int32(thumbnailContextSize.width), Int32(thumbnailContextSize.height), Int32(thumbnailContext.bytesPerRow), thumbnailContext.bytes)

          blurredThumbnailImage = thumbnailContext.generateImage()
      }

      context.withFlippedContext(isHighQuality: data.fullSizeData != nil, { c in
          //c.setBlendMode(.copy)
          if arguments.imageSize.width < arguments.boundingSize.width || arguments.imageSize.height < arguments.boundingSize.height {
              c.setFillColor(theme.colors.transparentBackground.cgColor)
              c.fill(arguments.drawingRect)
          }

          //  c.setBlendMode(.copy)
          if let cgImage = blurredThumbnailImage {
              c.interpolationQuality = .low
              c.draw(cgImage, in: fittedRect)
              c.setBlendMode(.normal)
          }

          if let fullSizeImage = fullSizeImage {
              if arguments.emptyColor == nil {
                  c.interpolationQuality = .medium
                  c.setFillColor(theme.colors.transparentBackground.cgColor)
                  c.fill(fittedRect)
              }
              c.draw(fullSizeImage, in: fittedRect)
          }
      })

      addCorners(context, arguments: arguments, scale: scale)

      return context
}

public func instantPageImageFile(account: Account, fileReference: FileMediaReference, scale: CGFloat, fetched: Bool = false) -> Signal<ImageDataTransformation, NoError> {
    return chatMessageFileDatas(account: account, fileReference: fileReference, progressive: false)
        |> map { data in
            return ImageDataTransformation(data: data, execute: { arguments, data in
                return drawInstantPageImageFile(arguments: arguments, data: data, scale: scale)
            })
    }
}

func drawInstantPageImageFile(arguments: TransformImageArguments, data: ImageRenderData, scale: CGFloat) -> DrawingContext? {
    assertNotOnMainThread()
    let context = DrawingContext(size: arguments.drawingSize, scale: scale, clear: true)

    let drawingRect = arguments.drawingRect
    let fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)

    var fullSizeImage: CGImage?
    var imageOrientation: ImageOrientation = .up
    if let fullSizeData = data.fullSizeData {
        let options = NSMutableDictionary()
        options.setValue(max(fittedSize.width * context.scale, fittedSize.height * context.scale) as NSNumber, forKey: kCGImageSourceThumbnailMaxPixelSize as String)
        options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailFromImageAlways as String)
        options[kCGImageSourceShouldCache as NSString] = false as NSNumber

        if let imageSource = remoteImageSourceCreateWithData(fullSizeData as CFData, options, sourceIdentity: data.fullSizeIdentity), let image = remoteImageSourceCreateThumbnailAtIndex(imageSource, 0, options) {
            imageOrientation = imageOrientationFromSource(imageSource)
            fullSizeImage = image
        }
    }

    let fittedRect = CGRect(origin: CGPoint(x: drawingRect.origin.x + floorToScreenPixels(scale, (drawingRect.size.width - fittedSize.width) / 2.0), y: drawingRect.origin.y + floorToScreenPixels(scale, (drawingRect.size.height - fittedSize.height) / 2.0)), size: fittedSize)

    context.withFlippedContext { c in
        if var fullSizeImage = fullSizeImage {
            if let color = arguments.emptyColor {
                switch color {
                case let .color(color):
                    if imageRequiresInversion(fullSizeImage), let tintedImage = generateTintedImage(image: fullSizeImage, color: color) {
                       fullSizeImage = tintedImage
                    }
                default:
                    break
                }
            }

            c.setBlendMode(.normal)
            c.interpolationQuality = .medium

            drawImage(context: c, image: fullSizeImage, orientation: imageOrientation, in: fittedRect)
        }
    }

    addCorners(context, arguments: arguments, scale: scale)

    return context
}
