import Foundation

package func pickerHit<Node, Result>(
    at point: CGPoint, visible: CGRect, root: @autoclosure () -> Node, cellPrefix: String?,
    mediaKey: (Node) -> String?, frame: (Node) -> CGRect, children: (Node) -> [Node],
    resolve: (String) -> Result?
) -> Result? {
    func spans(_ value: CGFloat, _ start: CGFloat, _ length: CGFloat) -> Bool { value >= min(start, start + length) && value < max(start, start + length) }
    func covers(_ rect: CGRect) -> Bool { spans(point.x, rect.origin.x, rect.size.width) && spans(point.y, rect.origin.y, rect.size.height) }
    guard covers(visible) else { return nil }
    func visit(_ node: Node) -> Result? {
        if let key = mediaKey(node), cellPrefix.map({ key.hasPrefix($0) }) ?? true, covers(frame(node)) {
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
