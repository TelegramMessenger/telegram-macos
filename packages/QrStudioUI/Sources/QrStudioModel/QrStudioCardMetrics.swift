import Foundation
import LoomGeometry

package enum QrStudioCardMetrics {
    package static let width: CGFloat = 300.0
    package static let cornerRadius: CGFloat = 40.0
    package static let codeSide: CGFloat = 200.0
    package static let codeOrigin = CGPoint(x: (width - codeSide) * 0.5, y: 50.0)
    package static let pillReserve: CGFloat = 40.0
    package static let groupShift: CGFloat = -9.5

    package static func height(showsUsername: Bool) -> CGFloat {
        250.0 + (showsUsername ? 69.0 : 50.0)
    }

    package static func cardCenterY(screenHeight: CGFloat, showsUsername: Bool) -> CGFloat {
        let cardHeight = self.height(showsUsername: showsUsername)
        return screenHeight / 2.0 + self.groupShift - (cardHeight + self.pillReserve) / 2.0 + cardHeight / 2.0
    }

    package static func cardSize(showsUsername: Bool) -> CGSize {
        CGSize(width: self.width, height: self.height(showsUsername: showsUsername))
    }

    package static func cardCenter(screen: CGSize, showsUsername: Bool) -> CGPoint {
        CGPoint(x: screen.width * 0.5, y: self.cardCenterY(screenHeight: screen.height, showsUsername: showsUsername))
    }

    package static func cardRect(screen: CGSize, cardSize: CGSize, showsUsername: Bool) -> CGRect {
        let center = self.cardCenter(screen: screen, showsUsername: showsUsername)
        return CGRect(x: center.x - cardSize.width * 0.5, y: center.y - cardSize.height * 0.5, width: cardSize.width, height: cardSize.height)
    }
}
