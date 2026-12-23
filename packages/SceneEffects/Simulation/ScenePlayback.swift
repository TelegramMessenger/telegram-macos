import Foundation
import LoomGeometry

package struct ScenePlayback<Content> {
    package private(set) var content: Content?
    private var size = CGSize.zero

    package init() {}

    package mutating func set(_ content: Content?) -> Bool {
        self.content = content
        return size != .zero
    }

    package mutating func resize(_ next: CGSize) -> Bool {
        guard next != size else { return false }
        guard next.width.isFinite, next.height.isFinite, next.width > 0, next.height > 0 else {
            size = .zero
            return false
        }
        size = next
        return true
    }
}
