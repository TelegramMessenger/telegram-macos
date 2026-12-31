import Foundation
import LoomGeometry

package enum QrStudioCardMetrics {
    package static let width: CGFloat = 300.0
    package static let cornerRadius: CGFloat = 40.0
    package static let codeSide: CGFloat = 200.0
    package static let codeOrigin = CGPoint(x: (width - codeSide) * 0.5, y: 50.0)
    package static func height(showsUsername: Bool) -> CGFloat {
        250.0 + (showsUsername ? 69.0 : 50.0)
    }

    package static func cardSize(showsUsername: Bool) -> CGSize {
        CGSize(width: self.width, height: self.height(showsUsername: showsUsername))
    }
}
