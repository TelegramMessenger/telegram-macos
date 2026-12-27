import Foundation
import TelegramRust

package enum NewsStickyAvatars {
    package enum Mode: String { case own, end, hidden }

    package struct RowAvatar: Equatable {
        package var mode: Mode
        package var x: CGFloat
        package static let own = RowAvatar(mode: .own, x: 0)
        package init(mode: Mode, x: CGFloat) { (self.mode, self.x) = (mode, x) }
    }

    package struct Row<ID: Hashable> {
        package let id: ID
        package let top, height, galleryTop, galleryHeight, galleryOffset: CGFloat
        package var bottom: CGFloat { top + height }
        package init(id: ID, top: CGFloat, height: CGFloat, galleryTop: CGFloat, galleryHeight: CGFloat, galleryOffset: CGFloat) {
            (self.id, self.top, self.height, self.galleryTop, self.galleryHeight, self.galleryOffset) = (id, top, height, galleryTop, galleryHeight, galleryOffset)
        }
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

    package static func place<ID: Hashable>(runs: [[Row<ID>]], viewportTop: CGFloat, viewportInset: CGFloat) -> Placement<ID> {
        var placement = Placement<ID>()
        guard !runs.isEmpty else { return placement }
        var input: [UInt64] = [Double(viewportTop).bitPattern, Double(viewportInset).bitPattern, UInt64(runs.count)]
        for run in runs {
            input.append(UInt64(run.count))
            for row in run {
                input.append(contentsOf: [Double(row.top).bitPattern, Double(row.height).bitPattern, Double(row.galleryTop).bitPattern, Double(row.galleryHeight).bitPattern, Double(row.galleryOffset).bitPattern])
            }
        }
        var output = [UInt64](repeating: 0, count: runs.count * 4)
        guard telegram_news_avatars_place(0, input, input.count * 8, &output, output.count * 8) == TELEGRAM_RUST_DONE else { return placement }
        for (index, run) in runs.enumerated() {
            guard let first = run.first, let last = run.last else { continue }
            for row in run { placement.rows[row.id] = RowAvatar(mode: .hidden, x: 0) }
            let base = index * 4, x = CGFloat(Double(bitPattern: output[base + 2]))
            switch output[base] {
            case 1: placement.rows[first.id] = RowAvatar(mode: .own, x: x)
            case 2: placement.rows[last.id] = RowAvatar(mode: .end, x: x)
            case 3: placement.pinned.append(Pinned(id: first.id, owner: run[Int(output[base + 1])].id, x: x, y: CGFloat(Double(bitPattern: output[base + 3]))))
            default: break
            }
        }
        return placement
    }
}
