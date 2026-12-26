import PlatformServices
import Foundation
import ImageDecodeXPC
import FoundationUtils; import Colors

public let playerPlayThumb = ThemeGlyph.play.precomposed(.white)

public enum PreviewOptions: UInt32 {
    case media = 1
    case file = 8
}

private let senderPictureExtensions: Set<String> = ["jpg", "jpeg", "jpe", "jfif", "png", "heic", "heif", "tif", "tiff"]
private let senderPictureTypes: Set<String> = ["public.jpeg", "public.heic", "public.heif", "public.png", "public.tiff"]
private let senderPictureSizes = NSCache<NSString, NSNumber>()

public func senderPictureSize(_ url: URL) -> CGSize? {
    guard senderPictureExtensions.contains(url.pathExtension.lowercased()) else { return nil }
    let key = Platform.current.regularFiles.version(ofFile: url.path).map { "\(url.path):\($0.size):\($0.stamp)" as NSString }
    if let known = key.flatMap({ senderPictureSizes.object(forKey: $0) })?.int64Value { return CGSize(width: Int(known >> 32), height: Int(known & 0xffff_ffff)) }
    guard let source = remoteImageSourceCreateWithURL(url), remoteImageSourceGetCount(source) == 1, senderPictureTypes.contains(remoteImageSourceGetType(source) ?? ""),
          let properties = remoteImageSourceCopyPropertiesAtIndex(source, 0), let width = (properties["PixelWidth"] as? NSNumber)?.intValue, let height = (properties["PixelHeight"] as? NSNumber)?.intValue,
          (1 ... Int(Int32.max)).contains(width), (1 ... Int(Int32.max)).contains(height) else { return nil }
    let orientation = (properties["Orientation"] as? NSNumber)?.intValue ?? 1
    guard (1 ... 8).contains(orientation) else { return nil }
    let size = orientation >= 5 ? (width: height, height: width) : (width: width, height: height)
    if let key { senderPictureSizes.setObject(NSNumber(value: Int64(size.width) << 32 | Int64(size.height)), forKey: key) }
    return CGSize(width: size.width, height: size.height)
}

public func takeSenderOptions(for urls:[URL]) -> [PreviewOptions] {
    var options:[PreviewOptions] = []
    if urls.count > 1 { DispatchQueue.concurrentPerform(iterations: urls.count) { _ = senderPictureSize(urls[$0]) } }
    for url in urls {
        let mime = MIMEType(url.path)
        let isImage = mime.hasPrefix("image")
        if isImage {
            guard let size = senderPictureSize(url) ?? isolatedCGImage(contentsOf: url).map({ CGSize(width: $0.width, height: $0.height) }) else {
                continue
            }
            if size.width / 10 > size.height || size.height < 40 || size.height / 10 > size.width || size.width < 40 {
                continue
            }
            if mime == "image/webp" {
                options.removeAll(where: { $0 == .media })
                continue
            }
        }

        let media = isImage || mime.hasSuffix("gif") || MediaFileKinds.isSentAsFilm(mimeType: mime)
        let option: PreviewOptions = media ? .media : .file
        if !options.contains(option) {
            options.append(option)
        }
    }

    if options.isEmpty {
        options.append(.file)
    }
    
    return options
}
