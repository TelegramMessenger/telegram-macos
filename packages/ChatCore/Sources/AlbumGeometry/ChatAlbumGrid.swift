import Foundation
import TelegramRust

public struct ChatAlbumGrid {
    public struct Corners: OptionSet, Hashable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }

        public static let topLeft = Corners(rawValue: 1)
        public static let topRight = Corners(rawValue: 2)
        public static let bottomLeft = Corners(rawValue: 4)
        public static let bottomRight = Corners(rawValue: 8)
    }

    public struct Cell {
        public let aspectRatio: CGFloat
        public var layoutFrame = CGRect()
        public var corners: Corners = []

        public var imageFrame: CGRect {
            let frame = layoutFrame.size
            let dx: CGFloat = min(0, frame.width - frame.height * aspectRatio) / 2
            let dy: CGFloat = min(0, frame.height - frame.width / aspectRatio) / 2
            return CGRect(origin: CGPoint(x: dx, y: dy), size: CGSize(width: frame.width - 2 * dx, height: frame.height - 2 * dy))
        }

        public init(size: CGSize, preview: Bool) {
            let ratio = size.width / size.height
            aspectRatio = preview || !ratio.isFinite || ratio <= 0 ? 1 : ratio
        }

        fileprivate init(aspectRatio: CGFloat, layoutFrame: CGRect, corners: Corners) {
            (self.aspectRatio, self.layoutFrame, self.corners) = (aspectRatio, layoutFrame, corners)
        }
    }

    public static func batches<Item>(_ items: [Item], joined: (Item, Item) -> Bool) -> [Range<Int>] {
        var result: [Range<Int>] = [], start = 0
        while start < items.count {
            var end = start + 1
            while end < items.count, end - start < 10, joined(items[start], items[end]) { end += 1 }
            result.append(start ..< end)
            start = end
        }
        return result
    }

    public let cells: [Cell]
    public let size: CGSize

    public init(sizes: [CGSize], maxSize: CGSize, spacing: CGFloat, minWidth minimumWidth: CGFloat = 0, preview: Bool = false, scale: CGFloat) {
        if sizes.isEmpty { (cells, size) = ([], CGSize()); return }
        var input = [Double(maxSize.width), Double(maxSize.height), Double(spacing), Double(minimumWidth), Double(scale)]
        input.reserveCapacity(5 + sizes.count * 2)
        for item in sizes { input.append(Double(item.width)); input.append(Double(item.height)) }
        var output = [Double](repeating: 0, count: 2 + sizes.count * 6)
        guard telegram_album_grid(preview ? 1 : 0, input, input.count * 8, &output, output.count * 8) == TELEGRAM_RUST_DONE else {
            (cells, size) = ([], CGSize()); return
        }
        size = CGSize(width: CGFloat(output[0]), height: CGFloat(output[1]))
        cells = (0 ..< sizes.count).map { index in
            let at = 2 + index * 6
            let frame = CGRect(origin: CGPoint(x: output[at + 1], y: output[at + 2]), size: CGSize(width: output[at + 3], height: output[at + 4]))
            return Cell(aspectRatio: CGFloat(output[at]), layoutFrame: frame, corners: Corners(rawValue: UInt(output[at + 5])))
        }
    }
}
