import Cocoa
import IdentifiedEquatable
import TelegramCore

import Postbox
import TGUIKit
import TelegramMediaImages
import GIFContainer
import MediaFetchPolicy


public let kBotInlineTypeSticker:String = "sticker";
public let kBotInlineTypeGif:String = "gif";
public let kBotInlineTypePhoto:String = "photo";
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
    
    public func isFilled(for width:CGFloat) -> Bool {
        let sum:CGFloat = sizes.reduce(0, { (acc, size) -> CGFloat in
            return acc + size.width
        })
        if sum >= width {
            return true
        } else {
            return false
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

public func makeStickerEntries(_ stickers:[FoundStickerItem], initialSize:NSSize, maxSize:NSSize = NSMakeSize(80, 80)) -> [InputMediaStickersRow] {
    let s = floorToScreenPixels(System.backingScale, initialSize.width/floor(initialSize.width/maxSize.width))
    let perRow = Int(initialSize.width / s)
    
    var entries:[InputMediaContextEntry] = []
    var sizes:[NSSize] = []
    var items:[FoundStickerItem] = []
    
    var rows:[InputMediaStickersRow] = []
    var stickers = stickers
    
    while !stickers.isEmpty {
        let sticker = stickers[0]
        entries.append(.sticker(thumb: TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: sticker.file.previewRepresentations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []), file: sticker.file))
        sizes.append(NSMakeSize(s, s))
        items.append(sticker)
        if entries.count == perRow {
            rows.append(InputMediaStickersRow(entries: entries, results: items, sizes: sizes, maxCount: perRow))
            entries = []
            sizes = []
            items = []
        }
        stickers.removeFirst()
    }
    
    if !entries.isEmpty {
        rows.append(InputMediaStickersRow(entries: entries, results: items, sizes: sizes, maxCount: perRow))
    }
    
    return rows
}

public func makeMediaEnties(_ results:[ChatContextResult], peer: PeerReference, isSavedGifs: Bool, initialSize:NSSize) -> [InputMediaContextRow] {
    var entries:[InputMediaContextEntry] = []
    var rows:[InputMediaContextRow] = []
    

    var dimensions:[NSSize] = []
    var removeResultIndexes:[Int] = []
    var results = results
    for i in 0 ..< results.count {
        let result = results[i]
        
        var dimension:NSSize = NSZeroSize
        switch result  {
        case let .externalReference(data):
            switch data.type {
            case kBotInlineTypeGif:
                if let content = data.content {
                    var image:ImageMediaReference? = nil
                    if let thumbnail = data.thumbnail, let dimensions = thumbnail.dimensions {
                        let tmp = TelegramMediaImage(imageId: MediaId(namespace: 0, id: MediaId.Id(result.id.hashValue)), representations: [TelegramMediaImageRepresentation(dimensions: dimensions, resource: thumbnail.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                        image = isSavedGifs ? ImageMediaReference.savedGif(media: tmp) : ImageMediaReference.attachBot(peer: peer, media: tmp)
                    }
                    let file = TelegramMediaFile(fileId: MediaId(namespace: 1, id: MediaId.Id(result.id.hashValue)), partialReference: nil, resource: content.resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/gif", size: content.resource.size, attributes: [TelegramMediaFileAttribute.Animated], alternativeRepresentations: [])
                    entries.append(.gif(thumb: image, file: isSavedGifs ? FileMediaReference.savedGif(media: file) : FileMediaReference.attachBot(peer: peer, media: file)))
                } else {
                    removeResultIndexes.append(i)
                }
                
            case kBotInlineTypePhoto:
                var image:TelegramMediaImage? = nil
                if let content = data.content, let dimensions = content.dimensions {
                    var representations: [TelegramMediaImageRepresentation] = []
                    if let thumbnail = data.thumbnail, let dimensions = thumbnail.dimensions {
                        representations.append(TelegramMediaImageRepresentation(dimensions: dimensions, resource: thumbnail.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                    }
                    representations.append(TelegramMediaImageRepresentation(dimensions: dimensions, resource: content.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                    image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: MediaId.Id(result.id.hashValue)), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                }
                if let image = image {
                    entries.append(.photo(image: image))
                } else {
                    removeResultIndexes.append(i)
                }
            case kBotInlineTypeSticker:
                if let content = data.content {
                    var image:TelegramMediaImage? = nil
                    if let thumbnail = data.thumbnail, let dimensions = thumbnail.dimensions {
                        image = TelegramMediaImage(imageId: MediaId(namespace: 1, id: MediaId.Id(result.id.hashValue)), representations: [TelegramMediaImageRepresentation(dimensions: dimensions, resource: thumbnail.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                    }
                    entries.append(.sticker(thumb: image, file: TelegramMediaFile(fileId: MediaId(namespace: 0, id: MediaId.Id(result.id.hashValue)), partialReference: nil, resource: content.resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: content.attributes, alternativeRepresentations: [])))
                } else {
                    removeResultIndexes.append(i)
                }
            default:
                removeResultIndexes.append(i)
            }
        case let .internalReference(data):
            switch data.type {
            case kBotInlineTypeGif:
                if let file = data.file {
                    dimension = file.videoSize
                    var thumb: ImageMediaReference? = nil
                    if let image = data.image {
                        thumb = ImageMediaReference.attachBot(peer: peer, media: image)
                    } else if !file.previewRepresentations.isEmpty {
                        let tmp = TelegramMediaImage(imageId: MediaId(namespace: 1, id: MediaId.Id(result.id.hashValue)), representations: file.previewRepresentations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                        thumb =  isSavedGifs ? ImageMediaReference.savedGif(media: tmp) : ImageMediaReference.attachBot(peer: peer, media: tmp)
                    }
                    entries.append(.gif(thumb: thumb, file: isSavedGifs ? FileMediaReference.savedGif(media: file) : FileMediaReference.attachBot(peer: peer, media: file)))
                } else {
                    removeResultIndexes.append(i)
                }
            
            case kBotInlineTypePhoto:
                if let image = data.image, let representation = image.representations.last {
                    dimension = representation.dimensions.size
                    entries.append(.photo(image: image))
                } else {
                    removeResultIndexes.append(i)
                }
                
            case kBotInlineTypeSticker:
                if let file = data.file {
                    dimension = file.imageSize
                    entries.append(.sticker(thumb: data.image, file: file))
                } else {
                    removeResultIndexes.append(i)
                }
                
            default:
                removeResultIndexes.append(i)
            }
        }
        dimensions.append(dimension)
    }
    
    for i in removeResultIndexes.reversed() {
        results.remove(at: i)
    }
    var fitted:[[NSSize]] = []
    let _:Int = Int(round(initialSize.width / initialSize.height))
    
    let rowCount = Int(floor(initialSize.width / 100))
    
    while !dimensions.isEmpty {
        //let row = fitPrettyDimensions(dimensions, isLastRow: f > dimensions.count, fitToHeight: false, perSize:initialSize)
        var row:[NSSize] = []
        
        while !dimensions.isEmpty && row.count < rowCount {
            dimensions.removeFirst()
            row.append(NSMakeSize(floor(initialSize.width / CGFloat(rowCount)), initialSize.height))
        }
        
        fitted.append(row)
    }
    
    
    if fitted.count >= 2, fitted[fitted.count - 1].count == 1 && fitted[fitted.count - 2].reduce(0, { $0 + $1.width}) < (initialSize.width - 50) {
        let width = fitted[fitted.count - 2].reduce(0, { $0 + $1.width})
        let last = fitted.removeLast()
        fitted[fitted.count - 1] = fitted[fitted.count - 1] + [NSMakeSize(initialSize.width - width, last[0].height)]
    }
    
    for row in fitted {
        let subentries = Array(entries.prefix(row.count))
        let subresult = Array(results.prefix(row.count))
        rows.append(InputMediaContextRow(entries: subentries, results: subresult, sizes: row))
        
        if entries.count >= row.count {
            entries.removeSubrange(0 ..< row.count)
        }
        if results.count >= row.count {
            results.removeSubrange(0 ..< row.count)
        }

    }
    return rows
}

