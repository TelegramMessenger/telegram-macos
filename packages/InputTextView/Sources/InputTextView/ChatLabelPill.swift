import Foundation
import InlineStickerLayer
import LoomCore
import LoomUI
import Colors

public struct ChatLabelPill {
    public let image: LoomPixelImage
    public let size: CGSize
    public let textOrigin: CGPoint

    public init?(_ label: TelegramTextLayout, color: PlatformColor) {
        let centered = label.lines.first?.flush == 0.5
        let width = label.layoutSize.width
        let rects = LoomSelectionShape.lineRects(label.lines.map { ($0.frame, centered ? 0.5 : 0) }, width: width, join: 40, padding: (5, 3, 2))
        guard let last = rects.last, let block = LoomSelectionShape.blockImage(rects, color: color.cgColor, scale: System.backingScale, space: deviceColorSpace, outerRadius: rects.count == 1 ? last.height / 2 : 10, innerRadius: .cornerRadius, flipped: false) else { return nil }
        image = block.image
        size = CGSize(width: width + (centered ? 20 : 10), height: last.maxY)
        textOrigin = centered ? CGPoint(x: 10, y: 2) : CGPoint(x: 5, y: 0)
    }
}
