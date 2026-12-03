import Cocoa
import HostedRows
import TGUIKit

final class ChatDraftLift {
    enum Row {
        case liveDraft
        case prompt
        case message
        case other
    }

    struct Pending {
        fileprivate let absorb: CGFloat
        fileprivate let item: HostedRowItem?
        fileprivate let atBottom: Bool
        fileprivate let wasEmpty: Bool
        fileprivate let repin: Bool
    }

    static let gap: CGFloat = 10

    private weak var table: ChatHistoryViewport?
    private let spacerId: AnyHashable
    private let base: () -> CGFloat
    private let apply: (CGFloat) -> Void
    private let classify: (HostedRowItem) -> Row
    private let setAnchor: (HostedRowItem, HostedRowResizeAnchor?) -> Void
    private(set) var anchor: AnyHashable?
    private(set) var space: CGFloat = 0
    private var adjusting = 0
    private var releaseAfterScroll = false

    init(table: ChatHistoryViewport, spacerId: AnyHashable, base: @escaping () -> CGFloat, apply: @escaping (CGFloat) -> Void, classify: @escaping (HostedRowItem) -> Row, setAnchor: @escaping (HostedRowItem, HostedRowResizeAnchor?) -> Void) {
        self.table = table
        self.spacerId = spacerId
        self.base = base
        self.apply = apply
        self.classify = classify
        self.setAnchor = setAnchor
    }

    var isActive: Bool {
        return anchor != nil
    }

    func prepare(_ transition: ChatHistoryTransition) -> Pending {
        guard let table else {
            return Pending(absorb: 0, item: nil, atBottom: false, wasEmpty: true, repin: false)
        }
        adjusting += 1
        let atBottom = table.isAtBottom && !table.isAnimateScrolling
        var absorb: CGFloat = 0
        var anchored: HostedRowItem?
        var repin = false
        if anchor != nil, atBottom, !table.liveScrolling, let resized = resizedRows(transition, table: table), resized.inRange > 0 {
            repin = true
            if transition.inserted.isEmpty, transition.deleted.isEmpty, case .none = transition.state, resized.total == 1, let row = resized.row {
                let clip = table.clipBounds
                if row.delta > 0 {
                    let room = table.documentSize.height + row.delta - clip.height - clip.minY
                    absorb = floor(max(0, min(row.delta, space, room)))
                    if absorb >= 0.5 {
                        anchored = row.item
                        setAnchor(row.item, HostedRowResizeAnchor(from: 0, to: row.delta - absorb))
                        repin = false
                    } else {
                        absorb = 0
                    }
                } else if table.documentSize.height - clip.height - clip.minY >= 0 {
                    let grow = -row.delta
                    set(space + grow, animated: false, keepVisible: false)
                    table.setClipOrigin(NSMakePoint(0, clip.minY + grow), cancel: false)
                    anchored = row.item
                    setAnchor(row.item, .top)
                    repin = false
                }
            }
        }
        return Pending(absorb: absorb, item: anchored, atBottom: atBottom, wasEmpty: table.isEmpty, repin: repin)
    }

    func finish(_ pending: Pending, _ transition: ChatHistoryTransition) {
        guard let table else {
            return
        }
        defer {
            adjusting -= 1
        }
        if let item = pending.item {
            setAnchor(item, nil)
        }
        guard table.item(stableId: spacerId) != nil else {
            if space > 0 || anchor != nil {
                anchor = nil
                space = 0
                apply(0)
            }
            return
        }
        if pending.absorb > 0 {
            let y = table.clipBounds.minY
            set(space - pending.absorb, animated: false, keepVisible: false)
            table.setClipOrigin(NSMakePoint(0, max(0, y - pending.absorb)), cancel: false)
        }
        let atBottom = pending.atBottom && table.isAtBottom
        if anchor != nil, !pending.atBottom {
            anchor = nil
        }
        if pending.atBottom, !pending.wasEmpty, !transition.inserted.isEmpty, let candidate = arrival(transition, table: table) {
            anchor = candidate
            if let required = required() {
                set(required, animated: true, keepVisible: false)
            }
        } else if anchor != nil {
            if pending.repin || !transition.inserted.isEmpty || !transition.deleted.isEmpty {
                if let required = required(), !isEmptyBelowAnchor(table) {
                    if atBottom {
                        set(required, animated: true, keepVisible: false)
                    }
                } else {
                    anchor = nil
                    set(0, animated: atBottom, keepVisible: !atBottom)
                }
            }
        } else if space >= 0.5 {
            if atBottom {
                set(0, animated: true, keepVisible: false)
            } else {
                retire()
            }
        }
        if space < 0.5 {
            anchor = nil
        }
    }

    func insetChanged(by delta: CGFloat) {
        guard anchor != nil, space >= 0.5, let table, table.isAtBottom else {
            return
        }
        space = max(0, space - delta)
        apply(space)
        if space < 0.5 {
            anchor = nil
        }
    }

    func update() {
        guard anchor != nil, adjusting == 0, let table, table.isAtBottom, !table.isAnimateScrolling, let required = required() else {
            return
        }
        adjusting += 1
        set(required, animated: false, keepVisible: false)
        adjusting -= 1
        if space < 0.5 {
            anchor = nil
        }
    }

    func scrolled(byUser: Bool) {
        guard adjusting == 0, byUser, space >= 0.5, let table, !table.isAtBottom else {
            return
        }
        if table.liveScrolling || table.isAnimateScrolling {
            releaseAfterScroll = true
            return
        }
        anchor = nil
        retire()
    }

    func scrollEnded() {
        guard releaseAfterScroll else {
            return
        }
        releaseAfterScroll = false
        guard adjusting == 0, space >= 0.5, let table, !table.isAtBottom else {
            return
        }
        anchor = nil
        retire()
    }

    private func retire() {
        guard let table, !table.liveScrolling, !table.isAnimateScrolling else {
            return
        }
        let y = table.clipBounds.minY
        let retired = min(space, y)
        guard retired >= 0.5 else {
            return
        }
        adjusting += 1
        set(space - retired, animated: false, keepVisible: false)
        table.setClipOrigin(NSMakePoint(0, y - retired), cancel: false)
        adjusting -= 1
    }

    func release() {
        guard let table, !table.isAtBottom else {
            return
        }
        anchor = nil
        guard space >= 0.5 else {
            return
        }
        adjusting += 1
        set(0, animated: false, keepVisible: true)
        adjusting -= 1
    }

    func required() -> CGFloat? {
        guard let table, let anchor, let anchorItem = table.item(stableId: anchor), let spacer = table.item(stableId: spacerId), let anchorIndex = table.index(of: anchorItem), let spacerIndex = table.index(of: spacer), anchorIndex > spacerIndex else {
            return nil
        }
        let viewport = table.frame.height - table.contentInsets.top
        let below = table.rectOf(index: anchorIndex).maxY - table.rectOf(index: spacerIndex + 1).minY
        return max(0, floor(viewport - ChatDraftLift.gap - base() - below))
    }

    private func isEmptyBelowAnchor(_ table: ChatHistoryViewport) -> Bool {
        guard let anchor, let anchorItem = table.item(stableId: anchor), let anchorIndex = table.index(of: anchorItem), let spacer = table.item(stableId: spacerId), let spacerIndex = table.index(of: spacer) else {
            return true
        }
        for index in spacerIndex + 1 ..< anchorIndex where classify(table.item(at: index)) != .other {
            return false
        }
        return true
    }

    private func resizedRows(_ transition: ChatHistoryTransition, table: ChatHistoryViewport) -> (total: Int, inRange: Int, row: (item: HostedRowItem, delta: CGFloat)?)? {
        guard let anchor, let anchorItem = table.item(stableId: anchor), let anchorIndex = table.index(of: anchorItem), let spacer = table.item(stableId: spacerId), let spacerIndex = table.index(of: spacer) else {
            return nil
        }
        var total = 0
        var inRange = 0
        var row: (item: HostedRowItem, delta: CGFloat)?
        for (_, item) in transition.updated {
            guard let previous = table.item(stableId: item.stableId), let index = table.index(of: previous) else {
                continue
            }
            let delta = ceil(item.height) - table.rectOf(index: index).height
            if abs(delta) < 0.5 {
                continue
            }
            total += 1
            if index > spacerIndex, index <= anchorIndex {
                inRange += 1
                row = (item, delta)
            }
        }
        return (total, inRange, row)
    }

    private func arrival(_ transition: ChatHistoryTransition, table: ChatHistoryViewport) -> AnyHashable? {
        for (_, item) in transition.inserted where classify(item) == .liveDraft {
            guard let current = table.item(stableId: item.stableId), let draftIndex = table.index(of: current) else {
                continue
            }
            var candidate: (id: AnyHashable, index: Int)?
            var index = draftIndex + 1
            search: while index < table.count {
                let row = table.item(at: index)
                switch classify(row) {
                case .prompt:
                    candidate = (row.stableId, index)
                    break search
                case .message, .liveDraft:
                    break search
                case .other:
                    index += 1
                }
            }
            guard let candidate else {
                continue
            }
            if let anchor, let anchorItem = table.item(stableId: anchor), let anchorIndex = table.index(of: anchorItem), anchorIndex <= candidate.index {
                continue
            }
            return candidate.id
        }
        return nil
    }

    private func set(_ value: CGFloat, animated: Bool, keepVisible: Bool) {
        let value = max(0, value)
        guard abs(value - space) >= 0.5, let table else {
            return
        }
        space = value
        apply(value)
        guard let spacer = table.item(stableId: spacerId), let index = table.index(of: spacer) else {
            return
        }
        if animated, spacer.view != nil {
            table.noteHeightOfRowWithVerticalAnimation(index)
        } else if keepVisible {
            let visible = table.visibleItems()
            table.noteHeightOfRow(index, false)
            table.saveScrollState(visible)
        } else {
            table.noteHeightOfRow(index, false)
        }
    }
}
