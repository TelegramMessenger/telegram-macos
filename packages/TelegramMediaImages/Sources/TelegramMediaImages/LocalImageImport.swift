import Foundation; import LoomCore
import FoundationUtils
import ImageIO
import TelegramUtils
import ImageDecodeXPC
import SwiftSignalKit

func imageFilenameExtension(for typeIdentifier: String, fallback: String) -> String {
    switch typeIdentifier.lowercased() {
    case "public.jpeg": return "jpeg"
    case "public.png": return "png"
    case "public.heic": return "heic"
    case "public.heif": return "heif"
    case "public.heif-standard": return "heif"
    case "public.tiff": return "tiff"
    case "com.compuserve.gif": return "gif"
    case "org.webmproject.webp": return "webp"
    case "com.microsoft.bmp": return "bmp"
    case "com.microsoft.ico": return "ico"
    case "com.adobe.pdf": return "pdf"
    case "public.svg-image": return "svg"
    case "public.jpeg-2000": return "jp2"
    case "com.apple.icns": return "icns"
    case "public.avci": return "avci"
    case "public.avif": return "avif"
    case "com.adobe.photoshop-image": return "psd"
    case "com.truevision.tga-image": return "tga"
    case "com.ilm.openexr-image": return "exr"
    case "com.adobe.raw-image": return "dng"
    case "com.canon.cr2-raw-image": return "cr2"
    case "com.sony.arw-raw-image": return "arw"
    case "public.jpeg-xl": return "jxl"
    case "public.heics": return "heics"
    case "public.mpo-image": return "mpo"
    case "public.radiance": return "pic"
    case "public.pbm": return "pbm"
    case "public.pvr": return "pvr"
    case "com.sgi.sgi-image": return "sgi"
    case "com.apple.pict": return "pict"
    case "com.microsoft.dds": return "dds"
    case "org.nema.dicom": return "dcm"
    case "com.apple.atx": return "atx"
    case "org.khronos.astc": return "astc"
    case "org.khronos.ktx": return "ktx"
    case "org.khronos.ktx2": return "ktx2"
    case "com.canon.cr3-raw-image": return "cr3"
    case "com.canon.crw-raw-image": return "crw"
    case "com.canon.tif-raw-image": return "tif"
    case "com.nikon.raw-image": return "nef"
    case "com.nikon.nrw-raw-image": return "nrw"
    case "com.nikon.nefx-raw-image": return "nefx"
    case "com.sony.raw-image": return "srf"
    case "com.sony.sr2-raw-image": return "sr2"
    case "com.sony.axr-raw-image": return "axr"
    case "com.fuji.raw-image": return "raf"
    case "com.panasonic.raw-image": return "raw"
    case "com.panasonic.rw2-raw-image": return "rw2"
    case "com.leica.raw-image": return "raw"
    case "com.leica.rwl-raw-image": return "rwl"
    case "com.olympus.sr-raw-image": return "orf"
    case "com.olympus.or-raw-image": return "orf"
    case "com.pentax.raw-image": return "pef"
    case "com.samsung.raw-image": return "srw"
    case "com.epson.raw-image": return "erf"
    case "com.kodak.raw-image": return "dcr"
    case "com.konicaminolta.raw-image": return "mrw"
    case "com.phaseone.raw-image": return "iiq"
    case "com.leafamerica.raw-image": return "mos"
    case "com.hasselblad.fff-raw-image": return "fff"
    case "com.hasselblad.3fr-raw-image": return "3fr"
    case "com.dxo.raw-image": return "dxo"
    default: return fallback
    }
}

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
            let ext = imageFilenameExtension(for: output.type, fallback: "jpeg")
            let path = NSTemporaryDirectory() + "tg_image_\(arc4random()).\(ext)"
            if (try? output.data.write(to: URL(fileURLWithPath: path))) != nil {
                subscriber.putNext(path)
            }
        }
        subscriber.putCompletion()
        return EmptyDisposable
    } |> runOn(resourcesQueue)
}
