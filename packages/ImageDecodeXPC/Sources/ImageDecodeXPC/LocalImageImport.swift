import AppKit
import CoreServices
import Foundation

public func isPDFImport(_ data: Data) -> Bool {
    return data.starts(with: Data("%PDF-".utf8))
}

public func isolatedImportCGImage(data: Data, maxPixelSize: Int = 4096, client: ImageDecodeClient = .shared, preservingSourceColorSpace: Bool = false) -> CGImage? {
    return isolatedCGImage(data: data, maxPixelSize: maxPixelSize, client: client, preservingSourceColorSpace: preservingSourceColorSpace)
}

private func importedImage(_ data: Data?, client: ImageDecodeClient, completion: @escaping (NSImage?) -> Void) {
    guard let data else {
        DispatchQueue.main.async { completion(nil) }
        return
    }
    var options = ImageDecodeOptions(maxPixelSize: ImageDecodeLimits.maximumSide)
    options.preserveSourceColorSpace = true
    client.decode(data, options: options) { result in
        DispatchQueue.main.async {
            completion(result?.image.map { NSImage(cgImage: $0, size: CGSize(width: $0.width, height: $0.height)) })
        }
    }
}

public func isolatedImage(contentsOf url: URL, client: ImageDecodeClient = .shared, completion: @escaping (NSImage?) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
        importedImage(isolatedImageData(contentsOf: url), client: client, completion: completion)
    }
}

public func isolatedImage(data: Data, client: ImageDecodeClient = .shared, completion: @escaping (NSImage?) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
        importedImage(data, client: client, completion: completion)
    }
}

protocol ImageImportPasteboard {
    func availableType(from types: [NSPasteboard.PasteboardType]) -> NSPasteboard.PasteboardType?
    func data(forType type: NSPasteboard.PasteboardType) -> Data?
    func string(forType type: NSPasteboard.PasteboardType) -> String?
    func propertyList(forType type: NSPasteboard.PasteboardType) -> Any?
}

extension NSPasteboard: ImageImportPasteboard {}

private func imagePasteboardType(_ pasteboard: ImageImportPasteboard) -> NSPasteboard.PasteboardType? {
    let preferred = ["public.jpeg", "public.heic", "public.heif", "public.png"].map { NSPasteboard.PasteboardType($0) }
    return pasteboard.availableType(from: preferred + [.tiff] + NSImage.imageTypes.map { NSPasteboard.PasteboardType($0) })
}

public func isImportableImageFile(_ url: URL) -> Bool {
    guard url.isFileURL, let type = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, url.pathExtension as CFString, nil)?.takeRetainedValue() else { return false }
    return NSImage.imageTypes.contains { UTTypeConformsTo(type, $0 as CFString) }
}

private func imagePasteboardURL(_ pasteboard: ImageImportPasteboard) -> URL? {
    guard let url = anyPasteboardURL(pasteboard), isImportableImageFile(url) else { return nil }
    return url
}

private func anyPasteboardURL(_ pasteboard: ImageImportPasteboard) -> URL? {
    if let value = pasteboard.string(forType: .fileURL), let url = URL(string: value), url.isFileURL {
        return url
    }
    if let paths = pasteboard.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String], let path = paths.first {
        return URL(fileURLWithPath: path)
    }
    return nil
}

public func isolatedImagePasteboardData(_ pasteboard: NSPasteboard) -> (type: NSPasteboard.PasteboardType, data: Data)? {
    return isolatedImagePasteboardData(pasteboard as ImageImportPasteboard)
}

func isolatedImagePasteboardData(_ pasteboard: ImageImportPasteboard) -> (type: NSPasteboard.PasteboardType, data: Data)? {
    guard let type = imagePasteboardType(pasteboard), let data = pasteboard.data(forType: type) else {
        return nil
    }
    return (type, data)
}

public func isolatedImagePasteboardHasImage(_ pasteboard: NSPasteboard) -> Bool {
    return isolatedImagePasteboardHasImage(pasteboard as ImageImportPasteboard)
}

func isolatedImagePasteboardHasImage(_ pasteboard: ImageImportPasteboard) -> Bool {
    return imagePasteboardType(pasteboard) != nil || imagePasteboardURL(pasteboard) != nil
}

public func isolatedImage(pasteboard: NSPasteboard, client: ImageDecodeClient = .shared, completion: @escaping (NSImage?) -> Void) {
    isolatedImage(pasteboard: pasteboard as ImageImportPasteboard, client: client, completion: completion)
}

func isolatedImage(pasteboard: ImageImportPasteboard, client: ImageDecodeClient, completion: @escaping (NSImage?) -> Void) {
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
    case decoded(CGImage, typeIdentifier: String)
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
    for maximum in [ImageDecodeLimits.maximumSide, min(ImageDecodeLimits.maximumSide, max(4096, longSide / 2)), 4096] {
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

public func isolatedEditorImage(contentsOf url: URL, client: ImageDecodeClient = .shared) -> CGImage? {
    guard let data = isolatedImageData(contentsOf: url) else { return nil }
    guard let size = isolatedImportPixelSize(data: data, client: client) else { return nil }
    var options = ImageDecodeOptions(maxPixelSize: min(ImageDecodeLimits.maximumSide, Int(max(size.width, size.height))))
    options.preserveSourceColorSpace = true
    options.preserveSourceBitDepth = true
    return client.decodeSynchronously(data, options: options)?.image
}
