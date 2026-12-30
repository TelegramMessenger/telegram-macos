import Foundation

package enum NewsStickyAvatars {
    package enum Mode: String { case own, end, hidden }

    package struct RowAvatar: Equatable {
        package var mode: Mode
        package var x: CGFloat
        package static let own = RowAvatar(mode: .own, x: 0)
        package init(mode: Mode, x: CGFloat) { (self.mode, self.x) = (mode, x) }
    }

    package struct Pinned<ID: Hashable>: Equatable {
        package let id, owner: ID
        package let x, y: CGFloat
        package init(id: ID, owner: ID, x: CGFloat, y: CGFloat) { (self.id, self.owner, self.x, self.y) = (id, owner, x, y) }
    }

    package struct Placement<ID: Hashable>: Equatable {
        package var rows: [ID: RowAvatar] = [:]
        package var pinned: [Pinned<ID>] = []
        package init() {}
    }
}
