import ChatMessageContent
import Foundation
import LoomCore
import LoomTelegram
import Postbox
import PreviewSenderRules
import TelegramContext

final class MediaGroupPreviewRowItem: PreviewSenderItem {
    struct Tile: Encodable {
        let key: String
        let facts: PreviewSenderFacts
        let x: CGFloat
        let y: CGFloat
        let w: CGFloat
        let h: CGFloat
    }

    private struct Geometry: Encodable {
        let tiles: [Tile]
        let width: CGFloat
        let height: CGFloat
        let albumWidth: CGFloat
        let amount: Int64?
    }

    private let dimensions: CGSize
    private let amount: Int64?
    private let tiles: [Tile]
    let items: [String: MediaPreviewRowItem]
    var height: CGFloat { dimensions.height }
    var photoSide: Int32 { tiles.map(\.facts).filter(\.image).map { max($0.pixelWidth ?? 0, $0.pixelHeight ?? 0) }.max() ?? 0 }

    init(_ initialSize: CGSize, messages: [Message], urls: [URL], keyForURL: (URL) -> String, renderingPreviews: [URL: LoomPixelImage], spoilers: [Bool], payAmount: Int64?, edit: @escaping (URL) -> Void, paint: @escaping (URL) -> Void, delete: @escaping (URL) -> Void, context: any AccountContextProtocol) {
        let layout = GroupedLayout(messages)
        layout.measure(CGSize(width: initialSize.width, height: initialSize.width), preview: true)
        dimensions = layout.dimensions
        amount = payAmount
        var items: [String: MediaPreviewRowItem] = [:]
        var tiles: [Tile] = []
        for (index, shown) in layout.messages.prefix(layout.count).enumerated() {
            guard let i = messages.firstIndex(where: { $0.id == shown.id }),
                  urls.indices.contains(i), spoilers.indices.contains(i), let media = shown.media.first else { continue }
            let url = urls[i]
            let frame = layout.frame(at: index)
            let key = keyForURL(url)
            let item = MediaPreviewRowItem(frame.size, media: media, context: context, isSpoiler: spoilers[i] || payAmount != nil,
                payAmount: nil, renderingPreview: renderingPreviews[url], edit: { edit(url) }, paint: { paint(url) }, delete: { delete(url) })
            items[key] = item
            tiles.append(Tile(key: key, facts: item.facts, x: frame.minX, y: frame.minY, w: frame.width, h: frame.height))
        }
        self.items = items
        self.tiles = tiles
    }

    func geometry(size: CGSize) -> Value {
        let geometry = Geometry(tiles: tiles, width: size.width, height: size.height, albumWidth: dimensions.width, amount: amount)
        return (try? LoomValueEncoder.encode(geometry)) ?? .null
    }
}
