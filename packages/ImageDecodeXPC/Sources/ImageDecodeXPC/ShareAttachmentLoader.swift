import Foundation
import ImageIO
import PlatformServices

public enum ShareLoadedAttachment: Equatable {
    case fileURL(URL)
    case webURL(URL)
    case image(Data)
}

public enum ShareAttachmentLoader {
    private static let urlType = "public.url"
    private static let imageType = "public.image"

    public static func load(_ provider: NSItemProvider, completion: @escaping (ShareLoadedAttachment?) -> Void) {
        let deliver: (ShareLoadedAttachment?) -> Void = { attachment in
            DispatchQueue.main.async { completion(attachment) }
        }
        guard provider.hasItemConformingToTypeIdentifier(urlType) else {
            loadImage(provider, completion: deliver)
            return
        }
        provider.loadItem(forTypeIdentifier: urlType, options: nil) { coding, _ in
            if let attachment = urlAttachment(coding) {
                deliver(attachment)
            } else {
                loadImage(provider, completion: deliver)
            }
        }
    }

    static func urlAttachment(_ coding: NSSecureCoding?) -> ShareLoadedAttachment? {
        var url = coding as? URL
        if url == nil, let data = coding as? Data, let string = String(data: data, encoding: .utf8) {
            url = URL(string: string)
        }
        guard let url else { return nil }
        return url.isFileURL ? .fileURL(url) : .webURL(url)
    }

    static func concreteImageType(of provider: NSItemProvider) -> String? {
        let candidates = provider.registeredTypeIdentifiers.filter {
            $0 != imageType && Platform.current.application.typeIdentifier($0, conformsTo: imageType)
        }
        return preferredImageTypeIdentifiers.first(where: candidates.contains) ?? candidates.first
    }

    private static func loadImage(_ provider: NSItemProvider, completion: @escaping (ShareLoadedAttachment?) -> Void) {
        guard let type = concreteImageType(of: provider) else {
            completion(nil)
            return
        }
        provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
            completion(data.flatMap { $0.isEmpty ? nil : .image($0) })
        }
    }
}

public enum ShareImagePreparation {
    public static func photoJPEG(from data: Data, client: ImageDecodeClient = .shared) -> Data? {
        let options = NSMutableDictionary()
        options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailWithTransform as String)
        options.setValue(1280 as NSNumber, forKey: kCGImageSourceThumbnailMaxPixelSize as String)
        options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailFromImageAlways as String)
        guard let source = remoteImageSourceCreateWithData(data as CFData, nil, client: client),
              let image = remoteImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.83] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
