import Foundation
import PlatformServices

#if os(macOS)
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
#endif

public enum ShareImagePreparation {
    public static func photoJPEG(from data: Data, client: ImageDecodeClient = .shared) -> Data? {
        isolatedRaster(data: data, maxPixelSize: 1280, client: client)?.encodable.flatMap { Platform.current.jpegData($0, quality: 0.83, preservingColorProfile: true) }
    }
}
