import Foundation
import LoomGeometry

package enum SnapshotCrop: Equatable {
    case unchanged
    case region(CGRect)

    package static func resolve(pixels: CGSize, content: CGSize, windowHeight: CGFloat, scale: CGFloat) -> Self? {
        guard scale > 0, content.width > 0, content.height > 0, pixels.width > 0, pixels.height > 0,
              abs(pixels.width - content.width * scale) <= 2 else { return nil }
        let height = content.height * scale
        if abs(pixels.height - height) <= 2 { return .unchanged }
        let inset = windowHeight * scale - height
        guard inset > 2, abs(pixels.height - windowHeight * scale) <= 2, inset.rounded() < pixels.height else { return nil }
        return .region(CGRect(x: 0, y: inset.rounded(), width: pixels.width, height: pixels.height - inset.rounded()))
    }
}
