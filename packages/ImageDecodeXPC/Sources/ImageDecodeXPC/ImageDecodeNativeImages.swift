import Foundation
import ImageDecodeTransport
import PlatformServices
#if canImport(CoreGraphics)
import MacPixels
import PlatformRasterMac

public typealias ImageDecodeImage = CGImage

extension PlatformImage {
    var encodable: AnyObject? { cgImage }
}

public extension ImageDecodeColorSpace {
    static let displayP3 = ImageDecodeColorSpace(MacColorSpaces.native(.displayP3)!)!

    init?(_ colorSpace: CGColorSpace) {
        guard let profile = MacColorSpaces.profile(of: colorSpace) else { return nil }
        self.init(iccData: profile)
    }
}

public extension ImageDecodeOptions {
    init?(displayThumbnail maxPixelSize: CGFloat, colorSpace: CGColorSpace) {
        self.init(displayThumbnail: maxPixelSize)
        if !CFEqual(colorSpace, MacColorSpaces.native(.sRGB)) {
            guard let space = ImageDecodeColorSpace(colorSpace) else { return nil }
            self.displayColorSpace = space
        }
    }
}

public func remoteImageSourceCreateWithData(_ data: CFData, _ _: CFDictionary?) -> RemoteImageSource? { remoteImageSourceCreateWithData(data as Data) }

public func remoteImageSourceCopyPropertiesAtIndex(_ source: RemoteImageSource, _ index: Int, _ _: CFDictionary?) -> CFDictionary? {
    remoteImageSourceCopyPropertiesAtIndex(source, index) as CFDictionary?
}

#else
import Colors
import LoomApp; import LoomCore

public typealias ImageDecodeImage = LoomPixelImage

extension PlatformImage {
    var encodable: AnyObject? { storage.identity }
}

public extension ImageDecodeColorSpace {
    static let displayP3 = ImageDecodeColorSpace(iccData: PlatformColorSpace.displayP3.portableProfile!)!
}

public extension ImageDecodeOptions {
    init?(displayThumbnail maxPixelSize: CGFloat, colorSpace: LoomColorSpace) {
        guard colorSpace.name == LoomColorSpace.sRGB else { return nil }
        self.init(displayThumbnail: maxPixelSize)
    }
}
#endif

private extension ImageDecodeOptions {
    init?(displayThumbnail maxPixelSize: CGFloat) {
        guard maxPixelSize.isFinite, maxPixelSize >= 1, maxPixelSize <= CGFloat(ImageDecodeLimits.maximumSide) else { return nil }
        self.init(maxPixelSize: Int(maxPixelSize), thumbnail: true, transform: true)
    }
}

public extension ImageDecodeResult {
    var image: ImageDecodeImage? { raster?.cgImage }
}

public extension RemoteWebPImageFrame {
    var image: ImageDecodeImage? { raster.cgImage }
}

public extension ImageDecodeClient {
    func stickerThumbnail(_ data: Data, size: CGSize, scale: CGFloat, side: CGFloat = 512, colorRGBA: [Double] = [0, 0, 0, 1], completion: @escaping (ImageDecodeImage?) -> Void) -> ImageDecodeTask {
        stickerRaster(data, size: size, scale: scale, side: side, colorRGBA: colorRGBA) { completion($0?.cgImage) }
    }
}

public func remoteImageSourceCreateImageAtIndex(_ source: RemoteImageSource, _ index: Int, _ options: [String: Any]? = nil) -> ImageDecodeImage? {
    source.image(at: index, options: options)?.cgImage
}

public func remoteImageSourceCreateThumbnailAtIndex(_ source: RemoteImageSource, _ index: Int, _ options: [String: Any]? = nil) -> ImageDecodeImage? {
    source.image(at: index, thumbnail: true, options: options)?.cgImage
}

public func isolatedCGImage(data: Data, maxPixelSize: Int = 4096, client: ImageDecodeClient = .shared, displayColorSpace: ImageDecodeColorSpace? = nil, preservingSourceColorSpace: Bool = false, preservingSourceBitDepth: Bool = false, sourceIdentity: String? = nil) -> ImageDecodeImage? {
    isolatedRaster(data: data, maxPixelSize: maxPixelSize, client: client, displayColorSpace: displayColorSpace, preservingSourceColorSpace: preservingSourceColorSpace, preservingSourceBitDepth: preservingSourceBitDepth, sourceIdentity: sourceIdentity)?.cgImage
}

public func isolatedImportCGImage(data: Data, maxPixelSize: Int = 4096, client: ImageDecodeClient = .shared, preservingSourceColorSpace: Bool = false) -> ImageDecodeImage? {
    isolatedCGImage(data: data, maxPixelSize: maxPixelSize, client: client, preservingSourceColorSpace: preservingSourceColorSpace)
}

public func isolatedCGImage(contentsOf url: URL, displayColorSpace: ImageDecodeColorSpace? = nil) -> ImageDecodeImage? {
    isolatedRaster(contentsOf: url, displayColorSpace: displayColorSpace)?.cgImage
}

public func isolatedEditorImage(contentsOf url: URL, client: ImageDecodeClient = .shared) -> ImageDecodeImage? { isolatedEditorRaster(contentsOf: url, client: client)?.cgImage }

public func isolatedEditorImage(contentsOf url: URL, completion: @escaping (ImageDecodeImage?) -> Void) {
    ImageDecodeClient.synchronousQueue.async {
        let image = isolatedEditorImage(contentsOf: url)
        DispatchQueue.main.async { completion(image) }
    }
}

public func isolatedImage(contentsOf url: URL, client: ImageDecodeClient = .shared, completion: @escaping (ImageDecodeImage?) -> Void) {
    isolatedRaster(contentsOf: url, client: client) { completion($0?.cgImage) }
}

public func isolatedImage(data: Data, client: ImageDecodeClient = .shared, completion: @escaping (ImageDecodeImage?) -> Void) {
    isolatedRaster(data: data, client: client) { completion($0?.cgImage) }
}

public func isolatedImage(pasteboard: PlatformPasteboardReading, client: ImageDecodeClient = .shared, completion: @escaping (ImageDecodeImage?) -> Void) {
    isolatedRaster(pasteboard: pasteboard, client: client) { completion($0?.cgImage) }
}
