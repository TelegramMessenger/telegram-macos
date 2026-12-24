import Foundation
import PlatformServices

public func isPDFImport(_ data: Data) -> Bool {
    return data.starts(with: Data("%PDF-".utf8))
}

public func isolatedImportCGImage(data: Data, maxPixelSize: Int = 4096, client: ImageDecodeClient = .shared, preservingSourceColorSpace: Bool = false) -> ImageDecodeImage? {
    return isolatedCGImage(data: data, maxPixelSize: maxPixelSize, client: client, preservingSourceColorSpace: preservingSourceColorSpace)
}

private func importedImage(_ data: Data?, client: ImageDecodeClient, completion: @escaping (ImageDecodeImage?) -> Void) {
    guard let data else { return DispatchQueue.main.async { completion(nil) } }
    var options = ImageDecodeOptions(maxPixelSize: ImageDecodeLimits.maximumSide)
    options.preserveSourceColorSpace = true
    client.decode(data, options: options) { result in
        DispatchQueue.main.async {
            completion(result?.image)
        }
    }
}

public func isolatedImage(contentsOf url: URL, client: ImageDecodeClient = .shared, completion: @escaping (ImageDecodeImage?) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async { importedImage(isolatedImageData(contentsOf: url), client: client, completion: completion) }
}

public func isolatedImage(data: Data, client: ImageDecodeClient = .shared, completion: @escaping (ImageDecodeImage?) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async { importedImage(data, client: client, completion: completion) }
}

private var importableImageTypes: [String] { Platform.current.application.readableImageTypes + ["com.adobe.pdf", "public.svg-image"] }
let preferredImageTypeIdentifiers = ["public.jpeg", "public.heic", "public.heif", "public.png", "public.tiff"]

private func imagePasteboardType(_ pasteboard: PlatformPasteboardReading) -> PlatformPasteboardType? {
    let preferred = preferredImageTypeIdentifiers.map { PlatformPasteboardType($0) }
    return pasteboard.availableType(from: preferred + importableImageTypes.map { PlatformPasteboardType($0) })
}

public func isImportableImageFile(_ url: URL) -> Bool {
    let application = Platform.current.application
    guard url.isFileURL, let type = application.typeIdentifier(forFileExtension: url.pathExtension) else { return false }
    return importableImageTypes.contains { application.typeIdentifier(type, conformsTo: $0) }
}

private func imagePasteboardURL(_ pasteboard: PlatformPasteboardReading) -> URL? {
    guard let url = anyPasteboardURL(pasteboard), isImportableImageFile(url) else { return nil }
    return url
}

private func anyPasteboardURL(_ pasteboard: PlatformPasteboardReading) -> URL? {
    if let value = pasteboard.string(forType: .fileURL), let url = URL(string: value), url.isFileURL {
        return url
    }
    if let paths = pasteboard.filePaths, let path = paths.first {
        return URL(fileURLWithPath: path)
    }
    return nil
}

public func isolatedImagePasteboardData(_ pasteboard: PlatformPasteboardReading) -> (type: PlatformPasteboardType, data: Data)? {
    guard let type = imagePasteboardType(pasteboard), let data = pasteboard.data(forType: type) else {
        return nil
    }
    return (type, data)
}

public func isolatedImagePasteboardHasImage(_ pasteboard: PlatformPasteboardReading) -> Bool {
    return imagePasteboardType(pasteboard) != nil || imagePasteboardURL(pasteboard) != nil
}

public func isolatedImage(pasteboard: PlatformPasteboardReading, client: ImageDecodeClient = .shared, completion: @escaping (ImageDecodeImage?) -> Void) {
    if let content = isolatedImagePasteboardData(pasteboard) {
        isolatedImage(data: content.data, client: client, completion: completion)
    } else if let url = imagePasteboardURL(pasteboard) {
        isolatedImage(contentsOf: url, client: client, completion: completion)
    } else {
        DispatchQueue.main.async { completion(nil) }
    }
}

public enum ImageImportFile {
    case original(typeIdentifier: String)
    case decoded(ImageDecodeImage, typeIdentifier: String)
}

private let photoImportTypes: Set<String> = ["public.jpeg", "public.png", "public.heic", "public.heif"]
private let fileImportTypes: Set<String> = photoImportTypes.union(["com.compuserve.gif", "org.webmproject.webp"])

public func isolatedImportFile(data: Data, compress: Bool, fallbackTypeIdentifier: String? = nil, client: ImageDecodeClient = .shared) -> ImageImportFile? {
    guard !isPDFImport(data) else { return nil }
    let fallback = fallbackTypeIdentifier.map { ImageImportFile.original(typeIdentifier: $0) }
    let outcome = client.decodeSynchronouslyWithStatus(data, options: ImageDecodeOptions(probeOnly: true))
    if case .terminalFailure = outcome, client.isPayloadPoisoned(data) { return nil }
    guard let probe = outcome.result,
          let type = probe.typeIdentifier else { return fallback }
    if (compress ? photoImportTypes : fileImportTypes).contains(type) {
        return .original(typeIdentifier: type)
    }
    let longSide = Int(max(probe.originalSize.width, probe.originalSize.height))
    var candidates: [Int] = []
    for maximum in [ImageDecodeLimits.maximumSide, min(ImageDecodeLimits.maximumSide, max(4096, longSide / 2)), 4096] where !candidates.contains(maximum) {
        candidates.append(maximum)
    }
    for maximum in candidates {
        let outcome = client.decodeSynchronouslyWithStatus(data, options: ImageDecodeOptions(maxPixelSize: maximum))
        if case .terminalFailure = outcome, client.isPayloadPoisoned(data) { return nil }
        if let image = outcome.result?.image {
            return .decoded(image, typeIdentifier: type)
        }
    }
    return .original(typeIdentifier: type)
}

public func isolatedImportPixelSize(data: Data, client: ImageDecodeClient = .shared) -> CGSize? {
    guard let probe = client.decodeSynchronouslyWithStatus(data, options: ImageDecodeOptions(probeOnly: true)).result else { return nil }
    let size = probe.originalSize
    return probe.orientation >= 5 ? CGSize(width: size.height, height: size.width) : size
}

public func isolatedEditorImage(contentsOf url: URL, completion: @escaping (ImageDecodeImage?) -> Void) {
    ImageDecodeClient.synchronousQueue.async {
        let image = isolatedEditorImage(contentsOf: url)
        DispatchQueue.main.async { completion(image) }
    }
}

public func isolatedEditorImage(contentsOf url: URL, client: ImageDecodeClient = .shared) -> ImageDecodeImage? {
    guard let data = isolatedImageData(contentsOf: url) else { return nil }
    var options = ImageDecodeOptions(maxPixelSize: ImageDecodeLimits.maximumSide)
    options.preserveSourceColorSpace = true
    options.preserveSourceBitDepth = true
    return client.decodeSynchronously(data, options: options)?.image
}
