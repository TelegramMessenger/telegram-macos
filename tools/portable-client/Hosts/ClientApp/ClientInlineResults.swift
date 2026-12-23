import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientInlineResults {
    struct Tiles: Equatable {
        let results: [ChatContextResult]
        let widths: [CGFloat]
    }

    static let rowHeight: CGFloat = 100

    let bot: PeerId
    let isGrid: Bool
    let switchPeer: ChatContextResultSwitchPeer?
    private(set) var results: [ChatContextResult]
    private(set) var next: String?

    init(_ page: ChatContextResultCollection) {
        (bot, isGrid, switchPeer) = (page.botId, page.presentation == .media, page.switchPeer)
        (results, next) = (page.results, page.nextOffset.flatMap { $0.isEmpty ? nil : $0 })
    }

    mutating func append(_ page: ChatContextResultCollection) {
        let known = Set(results.map(\.id)), added = page.results.filter { !known.contains($0.id) }
        results += added
        next = added.isEmpty ? nil : page.nextOffset.flatMap { $0.isEmpty ? nil : $0 }
    }

    static func tiles(_ results: [ChatContextResult], width: CGFloat) -> [Tiles] {
        let shown = results.filter { media($0) != nil }, columns = max(1, floor(width / 100)), side = max(1, floor(width / columns))
        guard !shown.isEmpty, width > 0 else { return [] }
        let count = min(Int(columns), shown.count)
        var rows = stride(from: 0, to: shown.count, by: count).map { start -> Tiles in
            let part = Array(shown[start ..< min(start + count, shown.count)])
            return Tiles(results: part, widths: part.map { _ in side })
        }
        let rest = width - side * CGFloat(count)
        if rows.count > 1, rest > 50, let last = rows.last, last.results.count == 1 {
            rows.removeLast()
            let previous = rows.removeLast()
            rows.append(Tiles(results: previous.results + last.results, widths: previous.widths + [rest]))
        }
        return rows
    }

    private static func number(_ result: ChatContextResult) -> Int64 { Int64(result.id.hashValue) }

    static func media(_ result: ChatContextResult) -> Media? {
        switch result {
        case let .internalReference(item):
            switch item.type {
            case "gif", "sticker": return item.file
            case "photo": return item.image.flatMap { $0.representations.isEmpty ? nil : $0 }
            default: return nil
            }
        case let .externalReference(item):
            guard let content = item.content else { return nil }
            let preview = item.thumbnail.flatMap(representation)
            switch item.type {
            case "gif", "sticker":
                let isGif = item.type == "gif", kind: TelegramMediaFileAttribute = isGif ? .Animated : .Sticker(displayText: "", packReference: nil, maskData: nil)
                return TelegramMediaFile(fileId: MediaId(namespace: 1, id: number(result)), partialReference: nil, resource: content.resource, previewRepresentations: preview.map { [$0] } ?? [], videoThumbnails: [], immediateThumbnailData: nil,
                                         mimeType: content.mimeType, size: Int64(content.size), attributes: [kind] + content.attributes, alternativeRepresentations: [])
            case "photo": return representation(content).map { picture(result, [preview, $0].compactMap { $0 }) }
            default: return nil
            }
        }
    }

    static func thumbnail(_ result: ChatContextResult) -> Media? {
        switch result {
        case let .internalReference(item):
            if let file = item.file, file.isAnimated || !file.previewRepresentations.isEmpty { return file }
            return item.image
        case let .externalReference(item): return item.thumbnail.flatMap { representation($0, or: 50) }.map { picture(result, [$0]) }
        }
    }

    static func fallback(_ result: ChatContextResult) -> String? {
        guard thumbnail(result) == nil else { return nil }
        if case let .externalReference(item) = result, let host = item.url.flatMap(URL.init(string:))?.host, !host.isEmpty { return host }
        return result.title.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func representation(_ file: TelegramMediaWebFile) -> TelegramMediaImageRepresentation? { representation(file, or: nil) }

    private static func representation(_ file: TelegramMediaWebFile, or side: Int32?) -> TelegramMediaImageRepresentation? {
        let size = file.attributes.lazy.compactMap { attribute -> PixelDimensions? in
            switch attribute {
            case let .ImageSize(size), let .Video(_, size, _, _, _, _, _): return size
            default: return nil
            }
        }.first ?? side.map { PixelDimensions(width: $0, height: $0) }
        return size.map { TelegramMediaImageRepresentation(dimensions: $0, resource: file.resource, progressiveSizes: [], immediateThumbnailData: nil) }
    }

    private static func picture(_ result: ChatContextResult, _ sizes: [TelegramMediaImageRepresentation]) -> TelegramMediaImage {
        TelegramMediaImage(imageId: MediaId(namespace: 1, id: number(result)), representations: sizes, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }
}

extension ClientSuggestions {
    typealias Page = ChatContextResultCollection

    func bot(_ name: String) -> Signal<TelegramUser?, NoError> {
        guard !app.sample else { return .single(ClientSample.inlineBot(name)) }
        return engine.peers.resolvePeerByName(name: name, referrer: nil) |> mapToSignal { result -> Signal<TelegramUser?, NoError> in
            guard case let .result(peer) = result else { return .complete() }
            let user = peer?._asPeer() as? TelegramUser
            return .single(user?.botInfo?.inlinePlaceholder == nil ? nil : user)
        }
    }

    func page(_ bot: PeerId, _ peer: PeerId, _ query: String, _ offset: String) -> Signal<Page?, NoError> {
        guard !app.sample else { return .single(ClientSample.inline(bot, peer, query, offset)) }
        return engine.messages.requestChatContextResults(botId: bot, peerId: peer, query: query, offset: offset) |> map { $0?.results } |> `catch` { _ in .single(nil) }
    }

    static func banned(_ peer: Peer?) -> (until: Int32, isPersonal: Bool)? {
        if let ban = (peer as? TelegramChannel)?.hasBannedPermission(.banSendInline) { return (ban.0, ban.1) }
        return (peer as? TelegramGroup)?.hasBannedPermission(.banSendInline) == true ? (0, false) : nil
    }
}
