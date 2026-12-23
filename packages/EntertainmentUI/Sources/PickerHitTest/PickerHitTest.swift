#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

package func pickerHit<Node, Result>(
    at point: CGPoint, visible: CGRect, root: @autoclosure () -> Node, cellPrefix: String?,
    mediaKey: (Node) -> String?, frame: (Node) -> CGRect, children: (Node) -> [Node],
    resolve: (String) -> Result?
) -> Result? {
    guard visible.contains(point) else { return nil }
    func visit(_ node: Node) -> Result? {
        if let key = mediaKey(node), cellPrefix.map({ key.hasPrefix($0) }) ?? true, frame(node).contains(point) {
            return resolve(key)
        }
        for child in children(node) {
            if let result = visit(child) { return result }
        }
        return nil
    }
    return visit(root())
}

package struct PickerAxisLock {
    private var horizontal: Bool?

    package init() {}

    package mutating func swallows(dx: CGFloat, dy: CGFloat, starts: Bool, ends: Bool) -> Bool {
        if starts { horizontal = nil }
        if horizontal == nil, dx != 0 || dy != 0 { horizontal = abs(dx) > abs(dy) }
        defer { if ends { horizontal = nil } }
        return horizontal == true
    }
}
