import Foundation

package enum NewsStickyAvatars {
    static let size: CGFloat = 36
    static let topInset: CGFloat = 12
    static let bottomInset: CGFloat = 12
    static let galleryShiftLimit: CGFloat = 60

    package enum Mode: String {
        case own
        case end
        case hidden
    }

    package struct RowAvatar: Equatable {
        package var mode: Mode
        package var x: CGFloat

        package static let own = RowAvatar(mode: .own, x: 0)

        package init(mode: Mode, x: CGFloat) {
            self.mode = mode
            self.x = x
        }
    }

    package struct Row<ID: Hashable> {
        package let id: ID
        package let top: CGFloat
        package let height: CGFloat
        package let galleryTop: CGFloat
        package let galleryHeight: CGFloat
        package let galleryOffset: CGFloat

        package var bottom: CGFloat { top + height }

        package init(id: ID, top: CGFloat, height: CGFloat, galleryTop: CGFloat, galleryHeight: CGFloat, galleryOffset: CGFloat) {
            self.id = id
            self.top = top
            self.height = height
            self.galleryTop = galleryTop
            self.galleryHeight = galleryHeight
            self.galleryOffset = galleryOffset
        }
    }

    package struct Pinned<ID: Hashable>: Equatable {
        package let id: ID
        package let owner: ID
        package let x: CGFloat
        package let y: CGFloat

        package init(id: ID, owner: ID, x: CGFloat, y: CGFloat) {
            self.id = id
            self.owner = owner
            self.x = x
            self.y = y
        }
    }

    package struct Placement<ID: Hashable>: Equatable {
        package var rows: [ID: RowAvatar] = [:]
        package var pinned: [Pinned<ID>] = []

        package init() {}
    }

    package static func place<ID: Hashable>(runs: [[Row<ID>]], viewportTop: CGFloat, viewportInset: CGFloat) -> Placement<ID> {
        var placement = Placement<ID>()
        let pin = viewportTop + topInset
        for run in runs {
            guard let first = run.first, let last = run.last else { continue }
            let attached = first.top + topInset
            let ended = last.bottom - size - bottomInset
            let y = min(pin - attached < 1 ? attached : pin, ended)
            let owner = run.first(where: { $0.top <= y && $0.bottom > y }) ?? first
            let x = shift(of: owner, avatarY: y)
            for row in run {
                placement.rows[row.id] = RowAvatar(mode: .hidden, x: 0)
            }
            if y == ended {
                placement.rows[last.id] = RowAvatar(mode: .end, x: x)
            } else if y == attached {
                placement.rows[first.id] = RowAvatar(mode: .own, x: x)
            } else {
                placement.pinned.append(Pinned(id: first.id, owner: owner.id, x: x, y: viewportInset + topInset))
            }
        }
        return placement
    }

    package static func shift<ID: Hashable>(of row: Row<ID>, avatarY y: CGFloat) -> CGFloat {
        guard row.galleryHeight > 0, row.galleryTop < y + size, row.galleryTop + row.galleryHeight > y else { return 0 }
        return -min(max(0, row.galleryOffset), galleryShiftLimit)
    }
}
