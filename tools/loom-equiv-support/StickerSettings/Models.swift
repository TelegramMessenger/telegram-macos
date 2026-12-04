import Foundation

struct ItemCollectionId: Hashable {
    var namespace: Int32 = 0
    var id: Int64
}

struct Parsed<Model> {
    let value: Model

    func _parse() -> Model { value }
}

enum ThumbnailKind {
    case animation
    case video
}

struct Thumbnail {
    let resource: String
    let typeHint: ThumbnailKind
}

struct MediaId {
    let namespace: Int32
    let id: Int64
}

struct TelegramMediaFile {
    enum PackReference {
        case id(id: Int64, accessHash: Int64)
    }

    enum Attribute {
        case FileName(fileName: String)
        case Sticker(displayText: String, packReference: PackReference, maskData: String?)
    }

    let fileId: MediaId
    let partialReference: String?
    let resource: String
    let previewRepresentations: [Thumbnail]
    let videoThumbnails: [Thumbnail]
    let immediateThumbnailData: Data?
    let mimeType: String
    let size: Int64?
    let attributes: [Attribute]
    let alternativeRepresentations: [TelegramMediaFile]

    init(fileId: MediaId, partialReference: String? = nil, resource: String, previewRepresentations: [Thumbnail] = [],
         videoThumbnails: [Thumbnail] = [], immediateThumbnailData: Data? = nil, mimeType: String = "application/x-tgsticker",
         size: Int64? = nil, attributes: [Attribute] = [], alternativeRepresentations: [TelegramMediaFile] = []) {
        self.fileId = fileId
        self.partialReference = partialReference
        self.resource = resource
        self.previewRepresentations = previewRepresentations
        self.videoThumbnails = videoThumbnails
        self.immediateThumbnailData = immediateThumbnailData
        self.mimeType = mimeType
        self.size = size
        self.attributes = attributes
        self.alternativeRepresentations = alternativeRepresentations
    }
}

struct StickerPackCollectionInfo {
    let id: ItemCollectionId
    let title: String
    let shortName: String
    let count: Int32
    let thumbnail: Thumbnail?
    let accessHash: Int64 = 18
}

struct StickerPackItem {
    let file: Parsed<TelegramMediaFile>
}

struct FeaturedStickerPackItem {
    let info: Parsed<StickerPackCollectionInfo>
    let topItems: [StickerPackItem]
}

struct ArchivedStickerPackItem {
    let info: StickerPackCollectionInfo
    let topItems: [StickerPackItem]
}

struct ItemCollectionInfoEntry {
    let info: Any
    let firstItem: Any?
    let count: Int32
}

final class LoomStickerFiles {
    private(set) var files: [Int64: TelegramMediaFile] = [:]

    func register(_ file: TelegramMediaFile) -> String {
        files[file.fileId.id] = file
        return "sticker:" + String(file.fileId.id)
    }
}
