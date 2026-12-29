import Foundation
import ChatModeTypes
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils

extension ChatLoomDrawnWebpage {
    static func addArticleProgress(_ layout: WPArticleLayout, image: TelegramMediaImage, frame: CGRect, token: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard !layout.smallThumb, let item = chrome.rowItem,
              let representation = image.representationForDisplayAtSize(PixelDimensions(1280, 1280)) else { return true }
        let resource = representation.resource.id.stringRepresentation
        let id = "wpProgress.\(resource)"
        let local = ChatLoomDrawnRichStatus.Local(id: id) { .string(statusName($0)) }
        let status = ChatLoomDrawnRichStatus.snapshot("article:\(token):\(resource)", item: item, local: local) {
            layout.context.engine.resources.status(resource: EngineMediaResource(representation.resource), approximateSynchronousValue: false) |> map { .init($0._asStatus()) }
        }
        let play = layout.isFullImageSize ? ExternalVideo.playIcon(layout.content) : nil
        return chrome.element(custom("wpProgress", id: id, frame: frame, Progress(
            st: status.map(statusName),
            play: play.map { ChatLoomDrawnRecord.mark(ChatLoomDrawnGeneratedImages.name($0), frame: CGRect(origin: .zero, size: $0.backingSize)) }
        )))
    }

    private static func statusName(_ snapshot: ChatLoomDrawnRichSnapshot) -> String {
        ChatLoomDrawnRichMediaStatus.fetching(snapshot.status)?.state ?? "local"
    }

    private static func custom(_ kind: String, id: String, media: String? = nil, frame: CGRect, _ facts: some LoomEncodableRecord) -> ChatLoomDrawnElement {
        var element = media.map { ChatLoomDrawnElement.media(id, kind: "wp", argument: $0, frame) } ?? .rect(id, frame, color: .clear)
        element.custom = kind
        if case let .record(record) = facts.loomValue { element.extra = Dictionary(uniqueKeysWithValues: record.map { ($0.key, $0.value) }) }
        return element
    }

    private struct Progress: LoomEncodableRecord {
        let st: String?
        let play: Value?
    }

    private struct Stickers: LoomEncodableRecord {
        struct File: Encodable {
            var still: String?
            let media: String
        }

        let files: [File]
    }

    private struct Auction: LoomEncodableRecord {
        struct Filter: Encodable {
            let saturation: Double
            let tint: Int?
        }

        let title: String
        let left, end, now: Int
        let start: Int?
        let sold: Bool
        let skew: Double
        let colors: [Int]
        let filter: Filter
        let still, star: String?
    }

    private static func still(_ file: TelegramMediaFile, side: CGFloat, account: Account) -> String? {
        guard file.mimeType == "image/webp", !file.isAnimatedSticker, !file.isVideoSticker, !file.isWebm else { return nil }
        return staticSticker(file, id: "", frame: CGRect(x: 0, y: 0, width: side, height: side), account: account, small: false).name
    }

    static func addStickerPreview(_ layout: WPArticleLayout, frame: CGRect, token: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let emoji = layout.aiTextStyleEmojiFileId
        let files: [Stickers.File] = emoji.map { [.init(media: "~\($0)")] } ?? layout.stickerFiles.enumerated().map { index, file in
            .init(still: still(file, side: 50, account: layout.context.account), media: "~\(index)")
        }
        return chrome.element(custom("wpStickers", id: "wpStickers", media: "\(emoji == nil ? "tile" : "emoji").\(token)", frame: frame, Stickers(files: files)))
    }

    static func addAuction(_ layout: WPArticleLayout, attribute: TelegramMediaWebpageGiftAuctionAttribute, frame: CGRect, token: String,
                           to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let gift = attribute.gift.generic, filter = theme.contentFilter
        let particle = ChatLoomDrawnWebpageMedia.icon("wpAuctionParticle") { themeImage(.starReactionParticle).precomposed(.white) }
        return chrome.element(custom("wpAuction", id: "wpAuction.\(token).\(attribute.endDate)", media: gift.map { "prize.\(token)~\($0.file.fileId.id)" }, frame: frame, Auction(
            title: gift?.title ?? "", left: Int(gift?.availability?.remains ?? 0), end: Int(attribute.endDate), now: Int(layout.context.timestamp),
            start: gift?.auctionStartDate.map(Int.init), sold: gift?.soldOut != nil, skew: layout.context.timeDifference,
            colors: (gift?.background).map { [Int($0.edgeColor), Int($0.centerColor)] } ?? [],
            filter: .init(saturation: filter.saturation, tint: filter.tint.map(Int.init)),
            still: gift.flatMap { still($0.file, side: 60, account: layout.context.account) }, star: particle.map(ChatLoomDrawnGeneratedImages.name)
        )))
    }
}
