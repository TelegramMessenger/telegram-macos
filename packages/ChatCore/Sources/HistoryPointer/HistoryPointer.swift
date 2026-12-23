import Foundation; import PlatformServices

package enum HistoryPointer {
    case down, drag, up, pressure

    package static func toggleSelection<ID: Hashable & Comparable>(_ id: ID, in selected: inout Set<ID>, anchor: ID?, event: PlatformInputEvent?) -> ID? {
        let added = selected.insert(id).inserted
        if !added { selected.remove(id) }
        guard let event, !event.modifiers.contains(.shift) else { return anchor }
        return added ? id : (selected.lazy.filter { $0 > id }.min() ?? id)
    }

    package static func contains(_ point: CGPoint, frame: CGRect, contentHeight: CGFloat, showsIndicator: Bool) -> Bool {
        guard showsIndicator, contentHeight > abs(frame.size.height) + 1 else { return false }
        let x = frame.origin.x, endX = x + frame.size.width
        let y = frame.origin.y, endY = y + frame.size.height
        return point.y >= min(y, endY) && point.y < max(y, endY)
            && point.x >= min(x, endX) && point.x < max(x, endX) && point.x >= max(x, endX) - 12
    }

    package func target<T>(_ captured: inout T?, hit: () -> T?) -> T? {
        if self == .down { captured = hit() }
        defer { if self == .up { captured = nil } }
        return captured
    }
}
