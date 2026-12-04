import AppKit
import LoomCore
import LoomUI

enum ListsStabilityScene: LabScene {
    static let name = "lists-stability"
    static let summary = "E-138: updates above, at and below what the user reads, on a scrolled Loom List that keeps its anchor; frames at 0/25/50/75/100 % show what moves"

    typealias Row = ListsScene.Row
    static let size = NSSize(width: 400, height: 600)

    static func loom(bottom: Bool) -> String {
        """
        ScrollView\(bottom ? "(anchor: .bottom)" : "") {
            List(spacing: 0) {
                for item in items key item.id {
                    Rect().fill(item.c).frame(height: item.h).fillWidth()
                }
            }
        }.frame(width: 400, height: 600).background(.card)
        """
    }

    static func scrollLoom(_ view: NSView, to y: CGFloat?) {
        guard let lv = view as? LoomView ?? view.subviews.compactMap({ $0 as? LoomView }).first, let s = lv.firstScroll() else { return }
        lv.scroll(s, toOffset: y ?? s.maxScrollOffset, animated: false)
    }

    static func variant(_ name: String, before: [Row], after: [Row], scroll: CGFloat?, bottom: Bool = false) -> LabVariant {
        LabVariant(name: name, size: size, loom: loom(bottom: bottom), decls: "state items = []", state: ["items": ListsScene.value(before)],
                   inputs: [.act(legacy: { _ in }, loom: { scrollLoom($0, to: scroll) })],
                   animate: .update,
                   perfLoomUpdate: ["items": ListsScene.value(after)],
                   loomSetup: { $0.structuralAnimation = 0.2 })
    }

    static func variants() -> [LabVariant] {
        let heights: [CGFloat] = [44, 60, 44, 90, 44, 30, 44, 60]
        let base = (0..<60).map { Row(id: $0, height: heights[$0 % heights.count]) }
        var insertAbove = base
        let added = (0..<3).map { Row(id: 1000 + $0, height: 60) }
        insertAbove.insert(contentsOf: added, at: 2)
        var growAbove = base
        growAbove[5].height = 200
        var deleteAnchor = base
        let firstVisible = 18
        deleteAnchor.remove(at: firstVisible)
        var insertInside = base
        insertInside.insert(Row(id: 2000, height: 90), at: firstVisible + 3)
        var chatGrow = base
        chatGrow[chatGrow.count - 1].height = 160
        var chatAppend = base
        chatAppend.append(Row(id: 3000, height: 90))
        var loadMore = base
        loadMore.insert(contentsOf: (0..<20).map { Row(id: 4000 + $0, height: heights[$0 % heights.count]) }, at: 0)
        let middle: CGFloat = 900
        return [
            variant("insert-above", before: base, after: insertAbove, scroll: middle),
            variant("insert-above-saved", before: base, after: insertAbove, scroll: middle),
            variant("grow-above", before: base, after: growAbove, scroll: middle),
            variant("delete-first-visible", before: base, after: deleteAnchor, scroll: middle),
            variant("insert-inside", before: base, after: insertInside, scroll: middle),
            variant("load-more-top", before: base, after: loadMore, scroll: middle),
            variant("chat-grow-at-bottom", before: base, after: chatGrow, scroll: nil, bottom: true),
            variant("chat-append-at-bottom", before: base, after: chatAppend, scroll: nil, bottom: true),
        ]
    }
}
