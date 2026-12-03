import CoreGraphics

enum NewsStickyAvatars {
    static let size: CGFloat = 36
    static let topInset: CGFloat = 12
    static let bottomInset: CGFloat = 12
    static let galleryShiftLimit: CGFloat = 60

    enum Mode: String {
        case own
        case end
        case hidden
    }

    struct RowAvatar: Equatable {
        var mode: Mode
        var x: CGFloat

        static let own = RowAvatar(mode: .own, x: 0)
    }

    struct Row<ID: Hashable> {
        let id: ID
        let top: CGFloat
        let height: CGFloat
        let galleryTop: CGFloat
        let galleryHeight: CGFloat
        let galleryOffset: CGFloat

        var bottom: CGFloat { top + height }
    }

    struct Pinned<ID: Hashable>: Equatable {
        let id: ID
        let owner: ID
        let x: CGFloat
        let y: CGFloat
    }

    struct Placement<ID: Hashable>: Equatable {
        var rows: [ID: RowAvatar] = [:]
        var pinned: [Pinned<ID>] = []
    }

    static func place<ID: Hashable>(runs: [[Row<ID>]], viewportTop: CGFloat, viewportInset: CGFloat) -> Placement<ID> {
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

    static func shift<ID: Hashable>(of row: Row<ID>, avatarY y: CGFloat) -> CGFloat {
        guard row.galleryHeight > 0, row.galleryTop < y + size, row.galleryTop + row.galleryHeight > y else { return 0 }
        return -min(max(0, row.galleryOffset), galleryShiftLimit)
    }
}
