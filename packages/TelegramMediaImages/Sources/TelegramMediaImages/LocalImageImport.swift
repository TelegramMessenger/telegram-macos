import Foundation; import LoomCore
import FoundationUtils
import CoreServices
import ImageIO
import TelegramUtils
import ImageDecodeXPC
import SwiftSignalKit

public func isolatedImageSignal(_ url: URL) -> Signal<LoomPixelImage?, NoError> {
    return Signal { subscriber in
        isolatedImage(contentsOf: url) { image in
            subscriber.putNext(image)
            subscriber.putCompletion()
        }
        return EmptyDisposable
    }
}

func isolatedImageSignal(_ data: Data) -> Signal<LoomPixelImage?, NoError> {
    return Signal { subscriber in
        isolatedImage(data: data) { image in
            subscriber.putNext(image)
            subscriber.putCompletion()
        }
        return EmptyDisposable
    }
}

public func putToTemp(imageData: Data, compress: Bool = true, typeIdentifier: String? = nil) -> Signal<String, NoError> {
    if isPDFImport(imageData) {
        return isolatedImageSignal(imageData) |> mapToSignal { image in
            guard let image else { return .complete() }
            return putToTemp(image: image, compress: compress, typeIdentifier: typeIdentifier)
        }
    }
    return Signal { subscriber in
        let output: (data: Data, type: String)?
        let isTIFF = imageData.starts(with: [0x49, 0x49, 0x2a, 0x00]) || imageData.starts(with: [0x4d, 0x4d, 0x00, 0x2a])
        switch isolatedImportFile(data: imageData, compress: compress, fallbackTypeIdentifier: typeIdentifier ?? (isTIFF ? "public.tiff" : nil)) {
        case let .original(type):
            output = (imageData, type)
        case let .decoded(image, type):
            if compress {
                output = compressImageToJPEG(image, quality: 0.83).map { ($0, "public.jpeg") }
            } else {
                let utType = (typeIdentifier ?? type) as CFString
                let encoded = NSMutableData()
                if let destination = CGImageDestinationCreateWithData(encoded as CFMutableData, utType, 1, nil) {
                    CGImageDestinationAddImage(destination, image, nil)
                    output = CGImageDestinationFinalize(destination) ? (encoded as Data, utType as String) : nil
                } else {
                    output = nil
                }
            }
        case .none:
            output = nil
        }
        if let output {
            let ext = (UTTypeCopyPreferredTagWithClass(output.type as CFString, kUTTagClassFilenameExtension)?.takeRetainedValue() as String?) ?? "jpeg"
            let path = NSTemporaryDirectory() + "tg_image_\(arc4random()).\(ext)"
            if (try? output.data.write(to: URL(fileURLWithPath: path))) != nil {
                subscriber.putNext(path)
            }
        }
        subscriber.putCompletion()
        return EmptyDisposable
    } |> runOn(resourcesQueue)
}
