import ChatCore
import Foundation
import LoomApp
import LoomTelegram
import PlatformServices
import PreviewSenderRules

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
    var height: CGFloat { dimensions.height }
    var photoSide: Int32 { tiles.map(\.facts).filter(\.image).map { max($0.pixelWidth ?? 0, $0.pixelHeight ?? 0) }.max() ?? 0 }

    init(width: CGFloat, indices: Range<Int>, payAmount: Int64?, sizeFor: (Int) -> CGSize, makeItem: (Int, CGSize) -> (String, MediaPreviewRowItem)) {
        let grid = ChatAlbumGrid(sizes: indices.map(sizeFor), maxSize: CGSize(width: width, height: width), spacing: 4, preview: true, scale: Platform.current.screens.main?.backingScaleFactor ?? 2)
        amount = payAmount
        dimensions = grid.size
        tiles = indices.enumerated().map { offset, index in
            let frame = grid.cells.indices.contains(offset) ? grid.cells[offset].layoutFrame : .zero
            let (key, item) = makeItem(index, frame.size)
            return Tile(key: key, facts: item.facts, x: frame.minX, y: frame.minY, w: frame.width, h: frame.height)
        }
    }

    func geometry(size: CGSize) -> Value {
        let geometry = Geometry(tiles: tiles, width: size.width, height: size.height, albumWidth: dimensions.width, amount: amount)
        return (try? LoomValueEncoder.encode(geometry)) ?? .null
    }
}
