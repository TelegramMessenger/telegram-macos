import Foundation
import TelegramCore
import Postbox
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

private let mediaResourceNameDateFormatterLock = NSLock()
private let mediaResourceNameDateFormatter = fileNameDateFormatter("yyyy-MM-dd HH:mm:ss")

func fileNameDateFormatter(_ format: String) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = format
    return formatter
}

public func savedFileDate(_ date: Date = Date()) -> String { fileNameDateFormatter("yyyy-MM-dd HH.mm.ss").string(from: date) }

public func mediaResourceName(from media:Media?, ext:String?) -> String {
    if let media = media as? TelegramMediaFile, let fileName = media.fileName {
        return fileName
    }
    mediaResourceNameDateFormatterLock.lock()
    let timestamp = mediaResourceNameDateFormatter.string(from: Date())
    mediaResourceNameDateFormatterLock.unlock()
    let resolvedExt = ext ?? "file"
    if media is TelegramMediaImage {
        return "IMAGE " + timestamp + "." + resolvedExt
    }
    return "FILE " + timestamp + "." + resolvedExt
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
