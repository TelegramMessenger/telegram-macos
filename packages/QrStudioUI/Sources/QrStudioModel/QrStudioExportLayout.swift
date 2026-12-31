import Foundation
import LoomGeometry

package enum QrStudioExportCanvas: Equatable {
    case screen(size: CGSize, scale: CGFloat)
    case story

    package var size: CGSize { if case let .screen(size, _) = self { return size }; return CGSize(width: 360.0, height: 640.0) }
    package var scale: CGFloat { if case let .screen(_, scale) = self { return scale }; return 3.0 }
    package var pixelSize: CGSize { CGSize(width: (self.size.width * self.scale).rounded(), height: (self.size.height * self.scale).rounded()) }
}
