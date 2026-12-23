import PlatformServices
import HostedRows
import FoundationUtils
import Postbox
import ChatHistoryModel
import Foundation
import LoomCore
import LoomUI

struct ChatFloatingAvatarRun: Equatable {
    var newest: Int
    var oldest: Int
    let author: PeerId
}

enum ChatFloatingAvatarRuns {
    struct Row: Equatable {
        let author: PeerId?
        let continuesNewer: Bool
        let isEmpty: Bool
    }

    static func row(_ item: HostedRowItem) -> Row {
        if let row = item as? any ChatFloatingAvatarRow, row.canHasFloatingPhoto, let author = row.lastMessage?.author?.id {
            return Row(author: author, continuesNewer: continuesNewer(row.itemType), isEmpty: false)
        }
        return Row(author: nil, continuesNewer: false, isEmpty: item.height <= 0)
    }

    static func make(count: Int, covering window: ClosedRange<Int>, row: (Int) -> Row) -> (runs: [ChatFloatingAvatarRun], covered: ClosedRange<Int>) {
        guard count > 0 else { return ([], 0 ... 0) }
        let last = count - 1
        var lo = min(max(0, window.lowerBound), last)
        var hi = min(max(lo, window.upperBound), last)
        while lo > 0, extendsRun(row(lo)) {
            lo -= 1
        }
        while hi < last, extendsRun(row(hi + 1)) {
            hi += 1
        }
        var runs: [ChatFloatingAvatarRun] = []
        runs.reserveCapacity(min(hi - lo + 1, 16))
        var open = false
        for index in lo ... hi {
            let value = row(index)
            if let author = value.author {
                if open, runs[runs.count - 1].author == author, value.continuesNewer {
                    runs[runs.count - 1].oldest = index
                } else {
                    runs.append(ChatFloatingAvatarRun(newest: index, oldest: index, author: author))
                }
                open = true
            } else if !value.isEmpty {
                open = false
            }
        }
        return (runs, lo ... hi)
    }

    private static func extendsRun(_ row: Row) -> Bool {
        row.author != nil ? row.continuesNewer : row.isEmpty
    }

    static func continuesNewer(_ type: ChatItemType) -> Bool {
        if case .Short = type { return true }
        return false
    }
}

enum ChatFloatingAvatarGeometry {
    static var size: CGFloat { ChatHistoryMetrics.current.avatarSize }
    static let inset: CGFloat = 3

    static func bottomInset(_ item: HostedRowItem) -> CGFloat {
        guard let row = item as? any ChatHistoryMessageRow, row.isBubbled else { return inset }
        return row.bubbleGapDelta + ChatHistoryMetrics.bubbleRowMargins / 2 + ChatHistoryMetrics.current.avatarLift
    }
    static let duration: Double = LoomRowMotion.Policy.chatHistory.duration

    struct Span: Equatable {
        var top: CGFloat
        var bottom: CGFloat
        var line: CGFloat
    }

    static func place(_ photos: [Value], offset: CGFloat, line: CGFloat, height: CGFloat, top: CGFloat, mirror: CGFloat?, gliding: Bool) -> (photos: [LoomRecord], still: Range<CGFloat>?) {
        let list = ["offset": offset, "line": line, "height": height, "top": top, "size": size, "shift": ChatHistoryMetrics.current.avatarShift, "mirror": mirror]
        let facts = list.compactMapValues { $0.map { Value.double(Double($0)) } }.merging(["gliding": .bool(gliding)]) { $1 }
        guard motionRuntime?.handle("placePhotos", [.list(photos), .record(LoomRecord(facts))]) == true, case let .record(plan)? = motionRuntime?.value(of: "placement") else { return ([], nil) }
        let still = (plan["still"]?.asList ?? []).compactMap(\.asDouble)
        let photos = (plan["photos"]?.asList ?? []).compactMap { if case let .record(photo) = $0 { photo } else { LoomRecord?.none } }
        return (photos, still.count == 2 ? CGFloat(still[0]) ..< CGFloat(still[1]) : nil)
    }

    private static let motionRuntime = ChatFloatingAvatarSurface.document.map { LoomRuntime(document: $0, trust: .app) }

    private static func value(_ span: Span) -> Value {
        .list([.double(Double(span.top)), .double(Double(span.bottom)), .double(Double(span.line))])
    }

    private static func move(from start: Span, to end: Span, scrollShift: CGFloat, inContent: Bool, duration: Double) -> Bool {
        motionRuntime?.handle("floatingAvatarMove", [value(start), value(end), .double(Double(size)), .double(Double(scrollShift)), .bool(inContent), .double(duration)]) == true
    }

    @discardableResult
    static func run(_ handler: String, _ arguments: [Value], on layer: LoomHostLayer, key: String, timing: PlatformCurve? = nil, completion: (() -> Void)? = nil) -> Bool {
        guard let motionRuntime, motionRuntime.handle(handler, arguments), let motion = motionRuntime.value(of: "motion"), motion != .null, let layer = layer.appKitLayer else { return false }
        return LoomHostedKeyframes.run(motion, on: layer, key: key, timing: timing.map { .curve($0) }, completion: completion)
    }

    @discardableResult
    static func animateMove(_ layer: LoomHostLayer, from start: Span, to end: Span, scrollShift: CGFloat, inContent: Bool, duration: Double, timing: PlatformCurve?, key: String) -> Bool {
        guard let motionRuntime, move(from: start, to: end, scrollShift: scrollShift, inContent: inContent, duration: duration),
              let motion = motionRuntime.value(of: "motion"), motion != .null, let layer = layer.appKitLayer else { return false }
        return LoomHostedKeyframes.run(motion, on: layer, key: key, timing: timing.map { .curve($0) })
    }

    static func followBase(top: CGFloat, bottom: CGFloat, line: CGFloat, offset: CGFloat) -> CGFloat {
        min(bottom, max(top + size, offset + line))
    }

    static func glideKeyframes(top: CGFloat, bottom: CGFloat, line: CGFloat, offset: CGFloat, times: [TimeInterval], offsets: [CGFloat]) -> (times: [TimeInterval], values: [CGFloat]) {
        LoomGlideFollow.keyframes(times: times, offsets: offsets, origin: offset, kinks: [top + size - line, bottom - line],
                                  base: followBase(top: top, bottom: bottom, line: line, offset: offset)) { viewportTop in
            followBase(top: top, bottom: bottom, line: line, offset: viewportTop)
        }
    }
}

final class ChatHistoryFloatingAvatars {
    private final class Slot {
        var avatar: ChatFloatingAvatar
        let author: PeerId
        var newestId: AnyHashable = AnyHashable(0)
        var oldestId: AnyHashable = AnyHashable(0)
        var newest = 0
        var oldest = 0
        weak var item: (any ChatFloatingAvatarRow)?
        var top: CGFloat = 0
        var bottom: CGFloat = 0
        var x: CGFloat = 0
        var facts: Value = .null
        var pinned = false
        var marks: [(id: AnyHashable, top: CGFloat, bottom: CGFloat)] = []

        init(avatar: ChatFloatingAvatar, author: PeerId) {
            self.avatar = avatar
            self.author = author
        }
    }

    private struct Before {
        let offset: CGFloat
        let line: CGFloat
        let rows: [AnyHashable: (top: CGFloat, bottom: CGFloat)]
    }

    struct ScrollMotion {
        let from: CGFloat
        let duration: Double
        let timing: PlatformCurve
    }

    private weak var host: ChatLoomHistoryListHost?
    weak var pinnedContainer: FlippableView? {
        didSet {
            guard oldValue !== pinnedContainer else { return }
            pinnedScene?.reset()
            pinnedScene?.view.removeFromSuperview()
            pinnedScene = nil
            contentScene?.reset()
            contentScene?.view.mountRenderedLayers(in: nil)
            contentScene?.view.removeFromSuperview()
            contentScene = nil
            invalidate(animated: false)
        }
    }
    private var pinnedScene: ChatFloatingAvatarSurface?
    private var contentScene: ChatFloatingAvatarSurface?
    private var slots: [Slot] = []
    private var runs: [ChatFloatingAvatarRun] = []
    private var classified: [(item: ObjectIdentifier, row: ChatFloatingAvatarRuns.Row)?] = []
    private var band: Range<CGFloat>?
    private var motionDepth = 0
    private var before: Before?
    private var lineFrom: CGFloat?
    private var bottomInset: CGFloat = 0
    private var scheduled = false
    private var tracksScroll = false
    private var releasesReveal = false
    private var lastOffset: CGFloat = 0
    private var lastLine: CGFloat = 0
    private var recycled: [ChatFloatingAvatarNode] = []
    private var animationKey = 0
    private weak var queuedContentRelease: ChatFloatingAvatarSurface?
    private var toolTipsArmed = false
    private var toolTipOffset: CGFloat = .nan
    private var glideRelayoutScheduled = false
    private let glideFollower = LoomGlideFollower(key: "floatingAvatar.glide")
    private let contentHost: SimpleLayer = {
        let layer = SimpleLayer()
        layer.anchorPoint = .zero
        layer.zPosition = 500
        layer.actions = ["position": NSNull(), "bounds": NSNull(), "sublayers": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull()]
        return layer
    }()

    var isEnabled = false {
        didSet {
            guard oldValue != isEnabled else { return }
            classified = []
            band = nil
            if isEnabled {
                layout(motion: nil, animated: false)
            } else {
                removeAll()
            }
        }
    }

    init(host: ChatLoomHistoryListHost) {
        self.host = host
    }

    deinit {
        contentHost.removeFromSuperlayer()
    }

    var avatarCount: Int { slots.count }

    func itemsDidChange() {
        classified = []
        band = nil
        guard !inMotion else { return }
        layout(motion: nil, animated: lineFrom != nil)
    }

    private var inMotion: Bool {
        motionDepth > 0 || host?.rowMotionActive == true
    }

    private func visibleGeometry() -> Before {
        var rows: [AnyHashable: (top: CGFloat, bottom: CGFloat)] = [:]
        for slot in slots {
            for mark in slot.marks {
                rows[mark.id] = (mark.top - lastOffset, mark.bottom - lastOffset)
            }
        }
        return Before(offset: lastOffset, line: lastLine, rows: rows)
    }

    func didScroll() {
        guard isEnabled, !inMotion else { return }
        armToolTips()
        if let band, let offset = host?.list.scrollElement?.scrollOffset.y, band.contains(offset) {
            lastOffset = offset
            if tracksScroll {
                trackScroll(offset: offset)
            }
            return
        }
        layout(motion: nil, animated: false)
    }

    func beginMotion() {
        capture()
    }

    private func capture() {
        motionDepth += 1
        guard motionDepth == 1, isEnabled, before == nil, let host, let scroll = host.list.scrollElement else { return }
        let items = host.list.lastList
        guard let rows = host.list.historyRows, rows.count == items.count else {
            before = Before(offset: scroll.scrollOffset.y, line: lineFrom ?? currentLine(height: scroll.frame.height), rows: [:])
            return
        }
        let range = rows.newestRange(intersecting: 0 ... rows.viewportHeight)
        var geometry: [AnyHashable: (top: CGFloat, bottom: CGFloat)] = [:]
        func note(_ index: Int) {
            guard index >= 0, index < items.count else { return }
            let top = rows.top(newest: index)
            geometry[items[index].stableId] = (top + ChatFloatingAvatarGeometry.inset, top + rows.height(newest: index) - ChatFloatingAvatarGeometry.inset)
        }
        if range.length > 0 {
            for index in range.location ..< range.location + range.length {
                note(index)
            }
        }
        for slot in slots {
            note(slot.newest - 1)
            note(slot.newest)
            note(slot.newest + 1)
            note(slot.oldest - 1)
            note(slot.oldest)
            note(slot.oldest + 1)
        }
        before = Before(offset: rows.scrollOffset, line: lineFrom ?? currentLine(height: rows.viewportHeight), rows: geometry)
    }

    func endMotion(_ motion: ChatLoomHistoryMotion) {
        motionDepth = max(0, motionDepth - 1)
        guard motionDepth == 0 else { return }
        if before == nil, !motion.isEmpty, isEnabled, !slots.isEmpty {
            before = visibleGeometry()
        }
        layout(motion: motion, animated: !motion.follows && (!motion.isEmpty || lineFrom != nil))
    }

    func setBottomInset(_ inset: CGFloat, animated: Bool) {
        guard bottomInset != inset else { return }
        if animated, isEnabled, lineFrom == nil, let height = host?.list.scrollElement?.frame.height {
            lineFrom = currentLine(height: height)
        }
        bottomInset = inset
        band = nil
        guard !inMotion, !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduled = false
            guard !self.inMotion, self.band == nil else { return }
            self.layout(motion: nil, animated: self.lineFrom != nil)
        }
    }

    func scrolled(from start: CGFloat, duration: Double, timing: PlatformCurve) {
        band = nil
        guard isEnabled, !inMotion else { return }
        layout(motion: nil, animated: true, scroll: .init(from: start, duration: duration, timing: timing))
    }

    func invalidate(animated: Bool) {
        band = nil
        guard !inMotion else { return }
        layout(motion: nil, animated: animated)
    }

    func glideChanged() {
        band = nil
        guard isEnabled, !inMotion else { return }
        if host?.list.loomView?.isUpdating == false {
            layout(motion: nil, animated: lineFrom != nil)
            return
        }
        guard !glideRelayoutScheduled else { return }
        glideRelayoutScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.glideRelayoutScheduled = false
            guard !self.inMotion, self.band == nil else { return }
            self.layout(motion: nil, animated: self.lineFrom != nil)
        }
    }

    func revealReleased() {
        band = nil
        guard !inMotion else { return }
        releasesReveal = true
        layout(motion: nil, animated: false)
        releasesReveal = false
    }

    func storySlot(for messageId: MessageId?) -> ObjectIdentifier? {
        guard let messageId, let host else { return nil }
        let items = host.list.lastList
        for slot in slots where slot.avatar.view != nil {
            guard slot.oldest < items.count else { continue }
            for row in items[slot.newest ... slot.oldest] {
                if let row = row as? ChatHistoryMessageRow, row.messages.contains(where: { $0.id == messageId }) {
                    return slot.avatar.storyControl.map(ObjectIdentifier.init)
                }
            }
        }
        return nil
    }

    var avatarLayers: [LoomHostLayer] {
        (pinnedScene?.avatars.map(\.layer) ?? []) + (contentScene?.avatars.map(\.layer) ?? [])
    }

    private func currentLine(height: CGFloat) -> CGFloat {
        height - bottomInset
    }

    private func armToolTips() {
        guard !toolTipsArmed, contentScene != nil else { return }
        toolTipsArmed = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.settleToolTips()
        }
    }

    private func settleToolTips() {
        toolTipsArmed = false
        guard let offset = host?.list.scrollElement?.scrollOffset.y else { return }
        if offset != toolTipOffset {
            toolTipOffset = offset
            armToolTips()
            return
        }
        contentScene?.view.refreshProjectedTooltips()
    }

    private var mirror: CGFloat? { LoomView.interfaceRightToLeft ? pinnedContainer?.bounds.width : nil }

    private func pinnedAvatarScene() -> ChatFloatingAvatarSurface? {
        guard let container = pinnedContainer else { return nil }
        if let pinnedScene {
            if pinnedScene.view.superview !== container { container.addSubview(pinnedScene.view) }
            if pinnedScene.view.frame != container.bounds { pinnedScene.view.frame = container.bounds }
            return pinnedScene
        }
        guard let scene = ChatFloatingAvatarSurface(frame: container.bounds) else { return nil }
        scene.recycle = { [weak self] node in self?.recycle(node) }
        container.addSubview(scene.view)
        pinnedScene = scene
        return scene
    }

    private func contentAvatarScene() -> ChatFloatingAvatarSurface? {
        guard let container = pinnedContainer else { return nil }
        if let contentScene, contentScene.view.superview === container {
            if contentScene.view.frame != container.bounds { contentScene.view.frame = container.bounds }
            return contentScene
        }
        contentScene?.reset()
        contentScene?.view.mountRenderedLayers(in: nil)
        contentScene?.view.removeFromSuperview()
        guard let scene = ChatFloatingAvatarSurface(frame: container.bounds, contentLayer: contentHost) else { return nil }
        scene.recycle = { [weak self, weak scene] node in
            guard let self else { return }
            self.recycle(node)
            if let scene { self.releaseContentSceneWhenIdle(scene) }
        }
        if let pinned = pinnedScene?.view, pinned.superview === container {
            container.addSubview(scene.view, positioned: .below, relativeTo: pinned)
        } else {
            container.addSubview(scene.view)
        }
        contentScene = scene
        return scene
    }

    private func releaseContentSceneWhenIdle(_ scene: ChatFloatingAvatarSurface) {
        guard scene.isEmpty, contentScene === scene, queuedContentRelease !== scene else { return }
        queuedContentRelease = scene
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self, weak scene] in
            guard let self, let scene, self.queuedContentRelease === scene else { return }
            self.queuedContentRelease = nil
            guard self.contentScene === scene, scene.isEmpty else { return }
            scene.view.mountRenderedLayers(in: nil)
            scene.view.removeFromSuperview()
            self.contentScene = nil
        }
    }

    private func reusableNode(for peerId: PeerId) -> ChatFloatingAvatarNode? {
        if let index = recycled.lastIndex(where: { $0.shownPeer?.id == peerId }) {
            return recycled.remove(at: index)
        }
        return recycled.popLast()
    }

    private func recycle(_ node: ChatFloatingAvatarNode) {
        guard node.surface == nil, recycled.count < 8, !recycled.contains(where: { $0 === node }) else { return }
        node.layer.removeAllAnimations()
        node.item = nil
        node.contextMenu = nil
        recycled.append(node)
    }

    private func removeAll() {
        for slot in slots {
            remove(slot, animated: false)
        }
        slots = []
        before = nil
        lineFrom = nil
        tracksScroll = false
    }

    private func remove(_ slot: Slot, animated: Bool) {
        if let node = slot.avatar.node {
            if let scene = node.surface {
                scene.remove(node, animated: animated)
            } else {
                recycle(node)
            }
        } else if let view = slot.avatar.view {
            if animated, view.superview != nil {
                performSubviewRemoval(view, animated: true, timingFunction: .easeOut) { [avatar = slot.avatar] _ in
                    withExtendedLifetime(avatar) {}
                }
            } else {
                view.removeFromSuperview()
            }
        }
    }

    private func layout(motion: ChatLoomHistoryMotion?, animated: Bool, scroll scrollMotion: ScrollMotion? = nil) {
        let previous = before
        let fromLine = lineFrom
        before = nil
        lineFrom = nil
        guard isEnabled else { return }
        place(motion: motion, animated: animated, scroll: scrollMotion, previous: previous, fromLine: fromLine)
    }

    private func place(motion: ChatLoomHistoryMotion?, animated: Bool, scroll scrollMotion: ScrollMotion?, previous: Before?, fromLine: CGFloat?) {
        guard let host, let loomView = host.list.loomView, let scroll = host.list.scrollElement, let rows = host.list.historyRows else {
            band = nil
            return
        }
        let items = host.list.lastList
        guard rows.count == items.count else {
            band = nil
            return
        }
        if let content = loomView.scrollContentLayers(of: scroll).first, contentHost.superlayer !== content {
            content.addSublayer(contentHost)
        }
        let glide = loomView.glidePath(of: scroll)
        let scrollTop = loomView.rect(of: scroll).minY
        let offset = rows.scrollOffset
        let height = rows.viewportHeight
        let line = currentLine(height: height)
        let margin = height / 2
        let oldLine = fromLine ?? previous?.line ?? line
        lastOffset = offset
        lastLine = line
        let lineMoves = abs(oldLine - line) > 0.01
        let animates = (animated || lineMoves) && loomView.window != nil
        var shifts: [(layer: LoomHostLayer, delta: CGFloat)] = []
        let visibleLow = min(offset, scrollMotion?.from ?? offset) - margin
        let visibleHigh = max(offset, scrollMotion?.from ?? offset) + height + margin
        let visible = rows.newestRange(intersecting: (visibleLow - offset) ... (visibleHigh - offset))
        if visible.length > 0 {
            if classified.count != items.count {
                classified = Array(repeating: nil, count: items.count)
            }
            runs = ChatFloatingAvatarRuns.make(count: items.count, covering: visible.location ... visible.location + visible.length - 1) { index in
                let item = items[index]
                if let cached = classified[index], cached.item == ObjectIdentifier(item) {
                    return cached.row
                }
                let row = ChatFloatingAvatarRuns.row(item)
                classified[index] = (ObjectIdentifier(item), row)
                return row
            }.runs
        } else {
            runs = []
        }

        var owner: [AnyHashable: Int] = [:]
        owner.reserveCapacity(slots.count * 2)
        for (index, slot) in slots.enumerated() {
            owner[slot.newestId] = index
            owner[slot.oldestId] = index
        }
        var claimed = [Bool](repeating: false, count: slots.count)
        var placed: [Slot] = []
        placed.reserveCapacity(runs.count)
        var pinnedNodes: [ChatFloatingAvatarSurface.Placement] = []
        var contentNodes: [ChatFloatingAvatarSurface.Placement] = []
        contentNodes.reserveCapacity(runs.count)
        var pending: [(slot: Slot, old: ChatFloatingAvatarGeometry.Span?, new: ChatFloatingAvatarGeometry.Span, isNew: Bool)] = []
        pending.reserveCapacity(runs.count)
        var transitions: [(slot: Slot, old: ChatFloatingAvatarGeometry.Span?, new: ChatFloatingAvatarGeometry.Span, isNew: Bool, inContent: Bool)] = []
        transitions.reserveCapacity(runs.count)
        var tracking = false

        for run in runs where visible.length > 0 {
            guard run.oldest < items.count, run.oldest >= visible.location, run.newest < visible.location + visible.length else { continue }
            let top = rows.contentTop(loomRow: rows.loomRow(newest: run.oldest)) + ChatFloatingAvatarGeometry.inset
            let bottom = rows.contentTop(loomRow: rows.loomRow(newest: run.newest)) + rows.height(newest: run.newest) - ChatFloatingAvatarGeometry.bottomInset(items[run.newest])
            guard bottom > visibleLow, top < visibleHigh else { continue }
            guard let item = items[run.newest] as? any ChatFloatingAvatarRow, let peer = item.peer else { continue }
            let newestId = items[run.newest].stableId
            let oldestId = items[run.oldest].stableId

            var found: Int?
            func claim(_ id: AnyHashable) -> Bool {
                guard let candidate = owner[id], !claimed[candidate], slots[candidate].author == run.author else { return false }
                found = candidate
                return true
            }
            if !claim(newestId), !claim(oldestId), run.newest < run.oldest, !claim(items[run.newest + 1].stableId) {
                _ = claim(items[run.oldest - 1].stableId)
            }
            let slot: Slot
            var isNew = found == nil
            if let found {
                claimed[found] = true
                slot = slots[found]
                if !slot.avatar.canPresent(item) {
                    remove(slot, animated: false)
                    slot.avatar = ChatFloatingAvatar(item, reusing: ChatFloatingAvatar.prefersNode(item) ? reusableNode(for: peer.id) : nil)
                    isNew = true
                } else if slot.item !== item {
                    slot.avatar.setPeer(item: item, peer: peer)
                }
            } else {
                let reusable = ChatFloatingAvatar.prefersNode(item) ? reusableNode(for: peer.id) : nil
                slot = Slot(avatar: ChatFloatingAvatar(item, reusing: reusable), author: run.author)
            }
            slot.item = item
            slot.newestId = newestId
            slot.oldestId = oldestId
            slot.newest = run.newest
            slot.oldest = run.oldest
            slot.marks.removeAll(keepingCapacity: true)
            func addMarks(_ lower: Int, _ upper: Int) {
                guard lower <= upper else { return }
                for index in lower ... upper {
                    let rowTop = rows.contentTop(loomRow: rows.loomRow(newest: index))
                    slot.marks.append((items[index].stableId, rowTop + ChatFloatingAvatarGeometry.inset, rowTop + rows.height(newest: index) - ChatFloatingAvatarGeometry.bottomInset(items[index])))
                }
            }
            let lastItem = items.count - 1
            let firstLo = max(0, run.newest - 1)
            let firstHi = min(lastItem, run.newest + 1)
            addMarks(firstLo, firstHi)
            let secondLo = max(firstHi + 1, run.oldest - 1)
            let secondHi = min(lastItem, run.oldest + 1)
            addMarks(secondLo, secondHi)

            let span = ChatFloatingAvatarGeometry.Span(top: top - offset, bottom: bottom - offset, line: line)
            var old: ChatFloatingAvatarGeometry.Span?
            if let scrollMotion {
                old = .init(top: top - scrollMotion.from, bottom: bottom - scrollMotion.from, line: oldLine)
            } else if let previous {
                let oldTop = previous.rows[oldestId]?.top ?? motion?.enterOffset[oldestId].map { span.top + $0 } ?? (isNew ? nil : slot.top - previous.offset)
                let oldBottom = previous.rows[newestId]?.bottom ?? motion?.enterOffset[newestId].map { span.bottom + $0 } ?? (isNew ? nil : slot.bottom - previous.offset)
                if let oldTop, let oldBottom {
                    old = .init(top: oldTop, bottom: oldBottom, line: oldLine)
                }
            } else if !isNew {
                old = .init(top: span.top, bottom: span.bottom, line: oldLine)
            }
            slot.top = top
            slot.bottom = bottom
            slot.facts = .record([
                "top": .double(Double(top)), "bottom": .double(Double(bottom)), "inset": .double(Double(item.leftInset)), "layered": .bool(slot.avatar.node != nil),
                "reveals": reveals(run: run, items: items, rows: rows, list: host.list)
            ])
            pending.append((slot, old, span, isNew))
        }
        let plan = ChatFloatingAvatarGeometry.place(pending.map(\.slot.facts), offset: offset, line: line, height: height, top: scrollTop, mirror: mirror, gliding: glide != nil)
        for (photo, place) in zip(pending, plan.photos) {
            let slot = photo.slot, origin = NSPoint(x: place.number("x"), y: place.number("y")), inContent = place.flag("inContent")
            slot.pinned = place.flag("pinned")
            if releasesReveal, !photo.isNew, abs(slot.x - origin.x) > 0.25, let layer = slot.avatar.node?.layer ?? slot.avatar.view?.layer {
                shifts.append((layer, slot.x - origin.x))
            }
            slot.x = origin.x
            if let node = slot.avatar.node {
                let frame = NSRect(origin: origin, size: ChatFloatingAvatarNode.size)
                guard let scene = inContent ? contentAvatarScene() : pinnedAvatarScene() else { continue }
                if node.surface !== scene {
                    node.surface?.detach(node, updateImmediately: false)
                    node.layer.removeAnimation(forKey: "opacity")
                }
                if let glide, inContent {
                    follow(node.layer, top: slot.top, bottom: slot.bottom, line: line, offset: offset, path: glide)
                } else {
                    stopFollowing(node.layer)
                }
                if inContent {
                    contentNodes.append(.init(node: node, frame: frame))
                } else {
                    pinnedNodes.append(.init(node: node, frame: frame))
                }
            } else if let view = slot.avatar.view {
                guard let container = pinnedContainer else { continue }
                if view.superview !== container {
                    view.layer?.removeAnimation(forKey: "opacity")
                    container.addSubview(view)
                }
                tracking = tracking || !slot.pinned
                let frame = NSRect(origin: origin, size: view.frame.size)
                if view.frame != frame {
                    view.frame = frame
                }
            }
            transitions.append((slot, photo.old, photo.new, photo.isNew, inContent))
            placed.append(slot)
        }
        for (index, slot) in slots.enumerated() where !claimed[index] {
            if glide == nil, let layer = slot.avatar.node?.layer ?? slot.avatar.view?.layer {
                stopFollowing(layer)
            }
            remove(slot, animated: animates && scrollMotion == nil)
        }
        slots = placed
        tracksScroll = tracking
        pinnedScene?.place(pinnedNodes)
        if let contentScene {
            contentScene.place(contentNodes)
            releaseContentSceneWhenIdle(contentScene)
        }

        band = plan.still
        if glide == nil { glideFollower.forgetAll() }
        toolTipOffset = .nan
        armToolTips()
        for shift in shifts where loomView.window != nil {
            animationKey &+= 1
            ChatFloatingAvatarGeometry.run("floatingAvatarShift", [.double(Double(shift.delta)), .double(ChatFloatingAvatarGeometry.duration)],
                                           on: shift.layer, key: "floatingAvatar.\(animationKey)")
        }
        guard animates else { return }
        let duration = scrollMotion?.duration ?? ChatFloatingAvatarGeometry.duration
        let shift = scrollMotion.map { $0.from - offset } ?? 0
        for transition in transitions {
            let slot = transition.slot
            guard let layer = slot.avatar.node?.layer ?? slot.avatar.view?.layer else { continue }
            if let old = transition.old {
                animationKey &+= 1
                ChatFloatingAvatarGeometry.animateMove(layer, from: old, to: transition.new, scrollShift: shift, inContent: transition.inContent,
                                                       duration: duration, timing: scrollMotion?.timing, key: "floatingAvatar.\(animationKey)")
            }
            if transition.isNew, scrollMotion == nil {
                ChatFloatingAvatarGeometry.run("floatingAvatarEnter", [.double(ChatFloatingAvatarGeometry.duration)], on: layer, key: "opacity")
            }
        }
    }

    private func reveals(run: ChatFloatingAvatarRun, items: [HostedRowItem], rows: ChatLoomHistoryRows, list: ChatLoomHistoryList) -> Value {
        guard list.hasDrawnReveals else { return .null }
        return .list((run.newest ... run.oldest).compactMap { index in
            guard let item = items[index] as? any ChatFloatingAvatarRow, let x = list.drawnRevealOffset(for: item) else { return nil }
            let top = rows.contentTop(loomRow: rows.loomRow(newest: index))
            return .list([top, top + rows.height(newest: index), x].map { .double(Double($0)) })
        })
    }

    private func trackScroll(offset: CGFloat) {
        guard let host, let loomView = host.list.loomView, let scroll = host.list.scrollElement, let height = host.list.historyRows?.viewportHeight else { return }
        let moving = slots.filter { !$0.pinned && $0.avatar.view != nil }
        let plan = ChatFloatingAvatarGeometry.place(moving.map(\.facts), offset: offset, line: currentLine(height: height), height: height, top: loomView.rect(of: scroll).minY, mirror: mirror, gliding: false)
        for (slot, place) in zip(moving, plan.photos) {
            guard let view = slot.avatar.view, view.frame.minY != place.number("y") else { continue }
            view.frame.origin.y = place.number("y")
        }
    }

    private func stopFollowing(_ layer: LoomHostLayer) {
        layer.appKitLayer.map(glideFollower.stop)
    }

    private func follow(_ layer: LoomHostLayer, top: CGFloat, bottom: CGFloat, line: CGFloat, offset: CGFloat, path: LoomGlidePath) {
        let (times, values) = ChatFloatingAvatarGeometry.glideKeyframes(top: top, bottom: bottom, line: line, offset: offset, times: path.times, offsets: path.offsets)
        let base = ChatFloatingAvatarGeometry.followBase(top: top, bottom: bottom, line: line, offset: offset)
        guard let layer = layer.appKitLayer else { return }
        _ = glideFollower.follow(layer, times: times, values: values, base: base, content: path.content)
    }
}
