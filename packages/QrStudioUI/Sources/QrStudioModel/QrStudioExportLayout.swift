import Foundation
import LoomGeometry

package enum QrStudioExportCanvas: Equatable {
    case screen(size: CGSize, scale: CGFloat)
    case story

    package var size: CGSize { if case let .screen(size, _) = self { return size }; return CGSize(width: 360.0, height: 640.0) }
    package var scale: CGFloat { if case let .screen(_, scale) = self { return scale }; return 3.0 }
    package var pixelSize: CGSize { CGSize(width: (self.size.width * self.scale).rounded(), height: (self.size.height * self.scale).rounded()) }
}

package enum QrStudioExportLayout {
    package static func cardRect(canvas: CGSize, cardSize: CGSize) -> CGRect {
        let scale = min(1.0, canvas.width * 0.74 / cardSize.width, canvas.height * 0.62 / cardSize.height)
        let width = cardSize.width * scale, height = cardSize.height * scale
        return CGRect(x: (canvas.width - width) * 0.5, y: (canvas.height - height) * 0.5, width: width, height: height)
    }

    package static func cardRect(canvas: CGSize, cardSize: CGSize, screenSize: CGSize, screenCard: CGRect) -> CGRect {
        abs(canvas.width - screenSize.width) < 0.5 && abs(canvas.height - screenSize.height) < 0.5 ? screenCard : self.cardRect(canvas: canvas, cardSize: cardSize)
    }

    package static func map(_ point: CGPoint, screenCard: CGRect, card: CGRect) -> CGPoint {
        let scale = card.width / max(1.0, screenCard.width)
        return CGPoint(x: card.midX + (point.x - screenCard.midX) * scale, y: card.midY + (point.y - screenCard.midY) * scale)
    }
}
