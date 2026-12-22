#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif

package enum HistoryPointer {
    case down, drag, up, pressure

    package static func contains(_ point: CGPoint, frame: CGRect, contentHeight: CGFloat, showsIndicator: Bool) -> Bool {
        showsIndicator && contentHeight > frame.height + 1 && frame.contains(point) && point.x >= frame.maxX - 12
    }

    package func target<T>(_ captured: inout T?, hit: () -> T?) -> T? {
        if self == .down { captured = hit() }
        let target = captured
        if self == .up { captured = nil }
        return target
    }
}
