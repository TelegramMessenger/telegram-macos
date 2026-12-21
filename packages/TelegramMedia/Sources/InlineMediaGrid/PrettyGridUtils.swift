import Foundation
import Strings
import TelegramCore

import Postbox
import LoomAppKit
import TelegramMediaImages


let kBotInlineTypeSticker:String = "sticker";
let kBotInlineTypeGif:String = "gif";
let kBotInlineTypePhoto:String = "photo";
public enum InputMediaContextEntry : ValueEquatable, Hashable {
    case gif(thumb: ImageMediaReference?, file: FileMediaReference)
    case photo(image:TelegramMediaImage)
    case sticker(thumb: TelegramMediaImage?, file: TelegramMediaFile)

    public func hash(into hasher: inout Hasher) {
        switch self {
        case let .gif(_, file):
            hasher.combine(file.media.fileId.hashValue)
        case let .sticker(_, file):
            hasher.combine(file.fileId.hashValue)
        case let .photo(image):
            hasher.combine(image.imageId.hashValue)

        }
    }

    public func isValueEqual(to rhs: InputMediaContextEntry) -> Bool {
        switch self {
        case let .gif(lhsThumb, lhsFile):
            if case let .gif(rhsThumb, rhsFile) = rhs {
                if !lhsFile.media.isEqual(to: rhsFile.media) {
                    return false
                }
                if (lhsThumb == nil) != (rhsThumb == nil) {
                    return false
                } else if let lhsThumb = lhsThumb, let rhsThumb = rhsThumb, lhsThumb.media != rhsThumb.media {
                    return false
                }
                return true
            } else {
                return false
            }
        case let .sticker(lhsThumb, lhsFile):
            if case let .sticker(rhsThumb, rhsFile) = rhs {
                if !lhsFile.isEqual(to: rhsFile) {
                    return false
                }
                if (lhsThumb == nil) != (rhsThumb == nil) {
                    return false
                } else if let lhsThumb = lhsThumb, let rhsThumb = rhsThumb, lhsThumb != rhsThumb {
                    return false
                }
                return true
            } else {
                return false
            }

        case let .photo(lhsData):
            if case let .photo(rhsData) = rhs {
                if lhsData != rhsData {
                    return false
                }
                return true
            } else {
                return false
            }
        }
    }
}

public struct InputMediaContextRow : ValueEquatable, Hashable {
    public let entries:[InputMediaContextEntry]
    public let results:[ChatContextResult]
    public let messages:[Message]
    public let sizes:[NSSize]
    
    public init(entries:[InputMediaContextEntry], results: [ChatContextResult], sizes: [NSSize], messages: [Message] = []) {
        self.entries = entries
        self.results = results
        self.sizes = sizes
        self.messages = messages
    }
    
    public func hash(into hasher: inout Hasher) {
        for message in messages {
            hasher.combine(message.id)
        }
        for result in results {
            hasher.combine(result.id)
        }
        for entry in entries {
            hasher.combine(entry.hashValue)
        }
    }
    
    public func isValueEqual(to rhs: InputMediaContextRow) -> Bool {
        return self.entries == rhs.entries && self.results == rhs.results && self.sizes == rhs.sizes
    }
}


public struct InputMediaStickersRow : ValueEquatable {
    public let entries:[InputMediaContextEntry]
    public let results:[FoundStickerItem]
    public let sizes:[NSSize]
    public let maxCount:Int
    
    public init(entries: [InputMediaContextEntry], results: [FoundStickerItem], sizes: [NSSize], maxCount: Int) {
        self.entries = entries
        self.results = results
        self.sizes = sizes
        self.maxCount = maxCount
    }

    public func isValueEqual(to rhs: InputMediaStickersRow) -> Bool {
        return self.entries == rhs.entries && self.results == rhs.results && self.sizes == rhs.sizes
    }
}

public func makeStickerEntries(_ stickers: [FoundStickerItem], initialSize: NSSize, maxSize: NSSize = NSMakeSize(80, 80)) -> [InputMediaStickersRow] {
    let width = initialSize.width
    guard !stickers.isEmpty, width.isFinite, width > 0, maxSize.width.isFinite, maxSize.width > 0 else { return [] }
    let columns = max(1, floor(width / maxSize.width))
    let side = floorToScreenPixels(System.backingScale, width / columns)
    guard side > 0, side.isFinite, let perRow = Int(exactly: floor(width / side)), perRow > 0 else { return [] }

    var rows: [InputMediaStickersRow] = []
    rows.reserveCapacity(1 + (stickers.count - 1) / perRow)
    let sizes = Array(repeating: NSSize(width: side, height: side), count: min(perRow, stickers.count))
    var remaining = stickers[...]
    while !remaining.isEmpty {
        let items = remaining.prefix(perRow)
        let entries = items.map { sticker -> InputMediaContextEntry in
            return .sticker(thumb: TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: sticker.file.previewRepresentations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []), file: sticker.file)
        }
        let rowSizes = items.count == sizes.count ? sizes : Array(sizes.prefix(items.count))
        rows.append(InputMediaStickersRow(entries: entries, results: Array(items), sizes: rowSizes, maxCount: perRow))
        remaining = remaining.dropFirst(items.count)
    }
    return rows
}

private func inlineMediaEntry(_ result: ChatContextResult, peer: PeerReference, isSavedGifs: Bool) -> InputMediaContextEntry? {
    switch result {
    case let .externalReference(data):
        switch data.type {
        case kBotInlineTypeGif:
            if let content = data.content {
                var image: ImageMediaReference?
                if let thumbnail = data.thumbnail, let dimensions = thumbnail.dimensions {
                    let tmp = TelegramMediaImage(imageId: MediaId(namespace: 0, id: MediaId.Id(result.id.hashValue)), representations: [TelegramMediaImageRepresentation(dimensions: dimensions, resource: thumbnail.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                    image = isSavedGifs ? ImageMediaReference.savedGif(media: tmp) : ImageMediaReference.attachBot(peer: peer, media: tmp)
                }
                let file = TelegramMediaFile(fileId: MediaId(namespace: 1, id: MediaId.Id(result.id.hashValue)), partialReference: nil, resource: content.resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/gif", size: content.resource.size, attributes: [TelegramMediaFileAttribute.Animated], alternativeRepresentations: [])
                return .gif(thumb: image, file: isSavedGifs ? FileMediaReference.savedGif(media: file) : FileMediaReference.attachBot(peer: peer, media: file))
            }

        case kBotInlineTypePhoto:
            if let content = data.content, let dimensions = content.dimensions {
                var representations: [TelegramMediaImageRepresentation] = []
                if let thumbnail = data.thumbnail, let dimensions = thumbnail.dimensions {
                    representations.append(TelegramMediaImageRepresentation(dimensions: dimensions, resource: thumbnail.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                }
                representations.append(TelegramMediaImageRepresentation(dimensions: dimensions, resource: content.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                let image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: MediaId.Id(result.id.hashValue)), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                return .photo(image: image)
            }
        case kBotInlineTypeSticker:
            if let content = data.content {
                var image: TelegramMediaImage?
                if let thumbnail = data.thumbnail, let dimensions = thumbnail.dimensions {
                    image = TelegramMediaImage(imageId: MediaId(namespace: 1, id: MediaId.Id(result.id.hashValue)), representations: [TelegramMediaImageRepresentation(dimensions: dimensions, resource: thumbnail.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                }
                return .sticker(thumb: image, file: TelegramMediaFile(fileId: MediaId(namespace: 0, id: MediaId.Id(result.id.hashValue)), partialReference: nil, resource: content.resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: content.attributes, alternativeRepresentations: []))
            }
        default:
            break
        }
    case let .internalReference(data):
        switch data.type {
        case kBotInlineTypeGif:
            if let file = data.file {
                var thumb: ImageMediaReference?
                if let image = data.image {
                    thumb = ImageMediaReference.attachBot(peer: peer, media: image)
                } else if !file.previewRepresentations.isEmpty {
                    let tmp = TelegramMediaImage(imageId: MediaId(namespace: 1, id: MediaId.Id(result.id.hashValue)), representations: file.previewRepresentations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                    thumb = isSavedGifs ? ImageMediaReference.savedGif(media: tmp) : ImageMediaReference.attachBot(peer: peer, media: tmp)
                }
                return .gif(thumb: thumb, file: isSavedGifs ? FileMediaReference.savedGif(media: file) : FileMediaReference.attachBot(peer: peer, media: file))
            }

        case kBotInlineTypePhoto:
            if let image = data.image, !image.representations.isEmpty {
                return .photo(image: image)
            }

        case kBotInlineTypeSticker:
            if let file = data.file {
                return .sticker(thumb: data.image, file: file)
            }

        default:
            break
        }
    }
    return nil
}

public func makeMediaEnties(_ results: [ChatContextResult], peer: PeerReference, isSavedGifs: Bool, initialSize: NSSize) -> [InputMediaContextRow] {
    let width = initialSize.width
    guard !results.isEmpty, width.isFinite, width > 0, initialSize.height.isFinite, initialSize.height > 0 else { return [] }
    let columns = max(1, floor(width / 100))
    let count = Int(min(columns, CGFloat(results.count)))
    let tile = NSSize(width: min(width, max(1, floor(width / columns))), height: initialSize.height)
    let sizes = Array(repeating: tile, count: count)
    var rows: [InputMediaContextRow] = []
    var entries: [InputMediaContextEntry] = []
    var items: [ChatContextResult] = []
    rows.reserveCapacity(1 + (results.count - 1) / count)
    for result in results {
        guard let entry = inlineMediaEntry(result, peer: peer, isSavedGifs: isSavedGifs) else { continue }
        if entries.isEmpty {
            entries.reserveCapacity(count)
            items.reserveCapacity(count)
        }
        entries.append(entry)
        items.append(result)
        if entries.count == count {
            rows.append(InputMediaContextRow(entries: entries, results: items, sizes: sizes))
            entries = []
            items = []
        }
    }
    if !entries.isEmpty {
        let remaining = width - tile.width * CGFloat(count)
        if entries.count == 1, remaining > 50, let previous = rows.popLast() {
            let last = NSSize(width: remaining, height: tile.height)
            rows.append(InputMediaContextRow(entries: previous.entries + entries, results: previous.results + items, sizes: sizes + [last]))
        } else {
            rows.append(InputMediaContextRow(entries: entries, results: items, sizes: Array(sizes.prefix(entries.count))))
        }
    }
    return rows
}
