import AppKit
import ColorPalette
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI

enum StickyScene: LabScene {
    static let name = "sticky"
    static let summary = "A Loom List with .sticky(cond) rows (pinning, push-off by the next header, fixed headers), at fixed scroll offsets (K-007)"

    static let size = NSSize(width: 400, height: 600)
    static let headerHeight: CGFloat = 30
    static let rowsPerSection = 5

    struct Row {
        var id: Int
        var header: Bool
    }

    static func rows(sections: Int) -> [Row] {
        var out: [Row] = []
        for s in 0..<sections {
            out.append(Row(id: s * 100 + 1_000_000, header: true))
            for r in 0..<rowsPerSection { out.append(Row(id: s * 100 + r, header: false)) }
        }
        return out
    }

    static func colorId(_ r: Row) -> Int { r.header ? (r.id - 1_000_000) / 100 * 7 + 3 : r.id }

    static func value(_ rows: [Row], fixed: Bool, header: CGFloat) -> Value {
        .list(rows.map { .record(["id": .int($0.id), "c": .string(ListsScene.hex(colorId($0))), "h": .double($0.header ? Double(header) : 44), "header": $0.header ? (fixed ? .string("fixed") : .bool(true)) : .bool(false)]) })
    }

    static let loom = """
    ScrollView {
        List(spacing: 0) {
            for item in items key item.id {
                Rect().fill(item.c).frame(height: item.h).fillWidth().sticky(item.header)
            }
        }
    }.frame(width: 400, height: 600).background(.card)
    """

    static func scrollLoom(_ view: LoomView, to y: CGFloat) {
        guard let s = view.firstScroll() else { return }
        view.scroll(s, by: y - s.scrollOffset.y)
    }

    static func variant(_ name: String, sections: Int, fixed: Bool = false, header: CGFloat = headerHeight, scroll: CGFloat) -> LabVariant {
        let rows = rows(sections: sections)
        return LabVariant(name: name, size: size, loom: loom, decls: "state items = []", state: ["items": value(rows, fixed: fixed, header: header)], inputs: [.change],
                          loomAction: { scrollLoom($0, to: scroll) })
    }

    static let sweepSteps = ProcessInfo.processInfo.environment["LAB_SWEEP_STEPS"].flatMap(Int.init) ?? 400
    static let sweepStep: CGFloat = 9

    static func sweep(_ name: String, sticky: Bool) -> LabVariant {
        let all = rows(sections: 200)
        let rows = sticky ? all : all.map { Row(id: $0.id, header: false) }
        return LabVariant(name: name, size: size, loom: loom, decls: "state items = []", state: ["items": value(rows, fixed: false, header: headerHeight)],
        perfLoomAction: { view in
            for i in 1...sweepSteps {
                scrollLoom(view, to: CGFloat(i) * sweepStep)
                view.window?.displayIfNeeded()
                CATransaction.flush()
            }
        },
        )
    }

    static func variants() -> [LabVariant] {
        let section = headerHeight + 44 * CGFloat(rowsPerSection)
        return [
            variant("top", sections: 12, scroll: 0),
            variant("inside", sections: 12, scroll: 100),
            variant("push", sections: 12, scroll: section - 15),
            variant("next", sections: 12, scroll: section + 10),
            variant("far", sections: 12, scroll: section * 5 + 120),
            variant("fixed-push", sections: 12, fixed: true, scroll: section - 15),
            sweep("sweep", sticky: true),
            sweep("sweep-plain", sticky: false),
            variant("far-2k", sections: 2_000, header: 44, scroll: 44 * CGFloat(rowsPerSection + 1) * 1_500 + 120),
        ]
    }
}
