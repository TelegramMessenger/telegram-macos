#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif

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
