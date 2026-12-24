import Foundation
import LoomCore
import Postbox
import TelegramCore

package enum LoomStickerPackRecords {
    static func thumbnail(_ info: StickerPackCollectionInfo, topItem: StickerPackItem?, preview: Bool = false) -> TelegramMediaFile? {
        guard let thumbnail = info.thumbnail else { return topItem?.file._parse() }
        return TelegramMediaFile(
            fileId: MediaId(namespace: 0, id: info.id.id),
            partialReference: nil,
            resource: thumbnail.resource,
            previewRepresentations: [thumbnail],
            videoThumbnails: [],
            immediateThumbnailData: preview ? info.immediateThumbnailData : nil,
            mimeType: thumbnail.typeHint == .video ? "video/webm" : "application/x-tgsticker",
            size: nil,
            attributes: [.FileName(fileName: preview && thumbnail.typeHint == .video ? "webm-preview" : "sticker.tgs"), .Sticker(displayText: "", packReference: .id(id: info.id.id, accessHash: info.accessHash), maskData: nil)],
            alternativeRepresentations: []
        )
    }

    package static func pack(_ info: StickerPackCollectionInfo, topItem: StickerPackItem?, stored: Int32, installed: Bool?, name: (TelegramMediaFile) -> String, files: inout [TelegramMediaFile]) -> Value {
        var thumbnailName = ""
        if let file = thumbnail(info, topItem: topItem) {
            files.append(file)
            thumbnailName = name(file)
        }
        var fields: [String: Value] = [
            "id": .string(String(info.id.id)),
            "title": .string(info.title),
            "shortName": .string(info.shortName),
            "count": .int(Int(info.count == 0 ? stored : info.count)),
            "stored": .int(Int(stored)),
            "thumbnail": .string(thumbnailName),
            "official": .bool(info.flags.contains(.isOfficial)),
        ]
        if let installed { fields["installed"] = .bool(installed) }
        return .record(LoomRecord(fields))
    }
}
