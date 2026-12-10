import Foundation
import Cocoa
import TelegramCore
import Postbox
import TGUIKit
import TelegramTheme
import TelegramMediaResources

public extension TelegramMediaFile {
    var elapsedSize: Int64 {
        if let size = size {
            return size
        }
        if let resource = resource as? LocalFileReferenceMediaResource, let size = resource.size {
            return Int64(size)
        }
        return 0
    }
}

public func mediaResource(from media:Media?) -> TelegramMediaResource? {
    if let media = media as? TelegramMediaFile {
        return media.resource
    } else if let media = media as? TelegramMediaImage {
        return largestImageRepresentation(media.representations)?.resource
    }
    return nil
}

public func mediaResourceMIMEType(from media:Media?) -> String? {
    if let media = media as? TelegramMediaFile {
        return media.mimeType
    } else if media is TelegramMediaImage {
        return "image/jpeg"
    }
    return nil
}

public func mediaResourceName(from media:Media?, ext:String?) -> String {
    
    let dateFormatter = DateFormatter()
    dateFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let ext = ext ?? ".file"
    if let media = media as? TelegramMediaFile {
        return media.fileName ?? "FILE " + dateFormatter.string(from: Date()) + "." + ext
    } else if media is TelegramMediaImage {
        return "IMAGE " + dateFormatter.string(from: Date())  + "." + ext
    }
    return "FILE " + dateFormatter.string(from: Date())  + "." + ext
}

public func fileExtenstion(_ file: TelegramMediaFile) -> String {
    return fileExt(file.mimeType) ?? file.fileName?.nsstring.pathExtension ?? ""
}

public protocol LocalMediaBoxResource: TelegramMediaResource {}

private func isStoredLocally(_ resource: TelegramMediaResource) -> Bool {
    resource is LocalFileMediaResource || resource is LocalFileReferenceMediaResource || resource is LocalMediaBoxResource
}

public extension TelegramMediaImage {
    var isLocalResource: Bool {
        representations.last.map { isStoredLocally($0.resource) } ?? false
    }
}

public extension TelegramMediaFile {
    var isLocalResource: Bool {
        isStoredLocally(resource)
    }
}

public extension TelegramMediaImage {
    convenience init(dimension: PixelDimensions, immediateThumbnailData: Data?) {
        self.init(imageId: .init(namespace: 0, id: 0), representations: [.init(dimensions: dimension, resource: LocalBundleResource(name: "", ext: ""), progressiveSizes: [], immediateThumbnailData: immediateThumbnailData)], immediateThumbnailData: immediateThumbnailData, reference: nil, partialReference: nil, flags: [])

    }
}
