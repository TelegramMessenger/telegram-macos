import Cocoa
import HostedRows
import TGUIKit
import Postbox
import TelegramCore
import ChatHistoryModel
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
    static let size: CGFloat = ChatFloatingAvatarNode.size.height
    static let inset: CGFloat = 3
    static let duration: Double = ChatLoomHistoryRowMotion.duration

    struct Span: Equatable {
        var top: CGFloat
        var bottom: CGFloat
        var line: CGFloat

        func interpolated(to target: Span, progress: CGFloat) -> Span {
            let rest = 1 - progress
            return Span(top: target.top + (top - target.top) * rest,
                        bottom: target.bottom + (bottom - target.bottom) * rest,
                        line: target.line + (line - target.line) * rest)
        }
    }

    static func bottom(_ span: Span) -> CGFloat {
        min(span.bottom, max(span.top + size, span.line))
    }

    static func isPinned(_ span: Span) -> Bool {
        span.line < span.bottom && span.line > span.top + size
    }

    static func path(from start: Span, to end: Span) -> [(progress: CGFloat, offset: CGFloat)] {
        let pairs: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (start.top + size, end.top + size, start.bottom, end.bottom),
            (start.top + size, end.top + size, start.line, end.line),
            (start.bottom, end.bottom, start.line, end.line)
        ]
        var cuts: [CGFloat] = [0, 1]
        for (a0, a1, b0, b1) in pairs {
            let slope = (a0 - a1) - (b0 - b1)
            guard abs(slope) > 0.0001 else { continue }
            let progress = 1 - (b1 - a1) / slope
            if progress > 0, progress < 1 {
                cuts.append(progress)
            }
        }
        cuts.sort()
        cuts = cuts.enumerated().filter { $0.offset == 0 || $0.element > cuts[$0.offset - 1] }.map(\.element)
        let final = bottom(end)
        return cuts.map { ($0, bottom(start.interpolated(to: end, progress: $0)) - final) }
    }

    static func followBase(top: CGFloat, bottom: CGFloat, line: CGFloat, offset: CGFloat) -> CGFloat {
        min(bottom, max(top + size, offset + line))
    }

    static func glideKeyframes(top: CGFloat, bottom: CGFloat, line: CGFloat, offset: CGFloat, times pathTimes: [CFTimeInterval], offsets pathOffsets: [CGFloat]) -> (times: [CFTimeInterval], values: [CGFloat]) {
        func avatarBottom(_ viewportTop: CGFloat) -> CGFloat {
            min(bottom, max(top + size, viewportTop + line))
        }
        let base = avatarBottom(offset)
        let runTopCut = top + size - line
        let runBottomCut = bottom - line
        var times: [CFTimeInterval] = []
        var values: [CGFloat] = []
        times.reserveCapacity(pathTimes.count + 4)
        values.reserveCapacity(pathTimes.count + 4)
        for (index, time) in pathTimes.enumerated() {
            let viewportTop = offset + pathOffsets[index]
            if index > 0 {
                let previousTop = offset + pathOffsets[index - 1]
                let previousTime = pathTimes[index - 1]
                func crossing(_ cut: CGFloat) -> CGFloat? {
                    (previousTop - cut) * (viewportTop - cut) < 0 ? (cut - previousTop) / (viewportTop - previousTop) : nil
                }
                func append(_ progress: CGFloat) {
                    times.append(previousTime + (time - previousTime) * Double(progress))
                    values.append(avatarBottom(previousTop + (viewportTop - previousTop) * progress) - base)
                }
                switch (crossing(runTopCut), crossing(runBottomCut)) {
                case let (first?, second?):
                    append(min(first, second))
                    append(max(first, second))
                case let (only?, nil), let (nil, only?):
                    append(only)
                case (nil, nil):
                    break
                }
            }
            times.append(time)
            values.append(avatarBottom(viewportTop) - base)
        }
        return (times, values)
    }

    static func thresholds(top: CGFloat, bottom: CGFloat, line: CGFloat) -> [CGFloat] {
        guard bottom - top > size else { return [] }
        return [bottom - line, top + size - line]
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
        let timing: CAMediaTimingFunction
    }

    private weak var host: ChatLoomHistoryListHost?
    weak var pinnedContainer: NSView? {
        didSet {
            guard oldValue !== pinnedContainer else { return }
            pinnedScene?.removeFromSuperview()
            pinnedScene = nil
            contentScene?.removeFromSuperview()
            contentScene = nil
            invalidate(animated: false)
        }
    }
    private var pinnedScene: ChatFloatingAvatarScene?
    private var contentScene: ChatFloatingAvatarScene?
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
    private var toolTipsArmed = false
    private var toolTipOffset: CGFloat = .nan
    private var glideRelayoutScheduled = false
    private static let residualPrefix = "loom.scroll."
    private static let glideKey = "floatingAvatar.glide"
    private static let glideShiftKey = "floatingAvatar.glideShift"

    private struct GlideFollow {
        let times: [CFTimeInterval]
        let bottoms: [CGFloat]
        let base: CGFloat

        func matches(_ times: [CFTimeInterval], _ values: [CGFloat], base: CGFloat) -> Bool {
            guard times.count == self.times.count, values.count == bottoms.count else { return false }
            for index in times.indices where abs(times[index] - self.times[index]) > 0.000001 || abs(values[index] + base - bottoms[index]) > 0.001 {
                return false
            }
            return true
        }
    }

    private var glideFollows: [ObjectIdentifier: GlideFollow] = [:]
    private let contentHost: CALayer = {
        let layer = CALayer()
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

    func rebuild() {
        removeAll()
        recycled.removeAll()
        classified = []
        band = nil
        layout(motion: nil, animated: false)
    }

    #if LOOM_BENCH
    static var benchmarkLayouts = 0
    static var benchmarkFollows = 0
    static var benchmarkInstalls = 0
    static var benchmarkShifts = 0
    static var benchmarkMInstr: Double = 0
    static var benchmarkMeter: (() -> Double)?
    static var benchmarkMissDetail = ""

    private func metered(_ body: () -> Void) {
        let start = Self.benchmarkMeter?()
        body()
        if let start, let end = Self.benchmarkMeter?() {
            Self.benchmarkMInstr += end - start
        }
    }

    var benchmarkBottomInset: CGFloat { bottomInset }

    var benchmarkPinnedCount: Int { slots.filter { $0.pinned }.count }

    func benchmarkLayer(of item: HostedRowItem) -> CALayer? {
        guard let host else { return nil }
        let items = host.list.presentedItems
        for slot in slots where slot.oldest < items.count && items[slot.newest ... slot.oldest].contains(where: { $0 === item }) {
            return slot.avatar.node?.layer ?? slot.avatar.view?.layer
        }
        return nil
    }

    var benchmarkLayers: [CALayer] {
        var layers: [CALayer] = []
        for scene in [pinnedScene, contentScene] {
            guard let scene, scene.superview != nil else { continue }
            layers += scene.avatars.map { $0.layer }
        }
        for slot in slots {
            if let layer = slot.avatar.view?.layer, slot.avatar.view?.superview != nil {
                layers.append(layer)
            }
        }
        return layers
    }

    func benchmarkHitMisses(viewport: CGRect) -> Int {
        var misses = 0
        for scene in [pinnedScene, contentScene] {
            guard let scene, let container = scene.superview, let contentView = scene.window?.contentView, let frameView = contentView.superview else { continue }
            for node in scene.avatars {
                let rect = scene.windowRect(fromScene: node.control.frame)
                let center = NSPoint(x: rect.midX, y: rect.midY)
                guard viewport.insetBy(dx: 1, dy: 1).contains(center) else { continue }
                let hit = contentView.hitTest(frameView.convert(center, from: nil))
                if let hit, hit !== scene, !hit.isDescendant(of: container), host?.list.loomView.map({ hit.isDescendant(of: $0) }) != true {
                    continue
                }
                if hit !== scene || scene.hitNode(at: scene.scenePoint(fromWindow: center)) !== node.control {
                    misses += 1
                    Self.benchmarkMissDetail = "scene=\(scene === pinnedScene ? "pinned" : "content") hit=\(hit.map { String(describing: type(of: $0)) } ?? "nil") node=\(scene.hitNode(at: scene.scenePoint(fromWindow: center)) === node.control) point=\(scene.scenePoint(fromWindow: center)) bounds=\(scene.sceneBounds) frame=\(node.control.frame) root=\(scene.root.layer.frame)"
                }
            }
        }
        return misses
    }
    #endif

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
        #if LOOM_BENCH
        metered { capture() }
        #else
        capture()
        #endif
    }

    private func capture() {
        motionDepth += 1
        guard motionDepth == 1, isEnabled, before == nil, let host, let scroll = host.list.scrollElement else { return }
        let items = host.list.presentedItems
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

    func scrolled(to target: CGFloat, from: CGFloat, duration: Double, timing: CAMediaTimingFunction) {
        band = nil
        guard isEnabled, !inMotion, let host, let loomView = host.list.loomView, let scroll = host.list.scrollElement else { return }
        var start = from
        if let content = loomView.scrollContentLayers(of: scroll).first {
            var serial = -1
            for key in content.animationKeys() ?? [] where key.hasPrefix(Self.residualPrefix) {
                guard let value = Int(key.dropFirst(Self.residualPrefix.count)), value > serial,
                      let animation = content.animation(forKey: key) as? CABasicAnimation,
                      let delta = (animation.fromValue as? NSValue)?.pointValue.y else { continue }
                serial = value
                start = target - delta
            }
        }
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

    func storyControl(for messageId: MessageId?) -> NSView? {
        guard let messageId, let host else { return nil }
        let items = host.list.presentedItems
        for slot in slots where slot.avatar.storyControl != nil {
            guard slot.oldest < items.count else { continue }
            for row in items[slot.newest ... slot.oldest] {
                if let row = row as? ChatHistoryMessageRow, row.messages.contains(where: { $0.id == messageId }) {
                    return slot.avatar.storyControl
                }
            }
        }
        return nil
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
        contentScene?.refreshHostedToolTips()
    }

    private func scene(pinned: Bool) -> ChatFloatingAvatarScene? {
        guard let container = pinnedContainer else { return nil }
        let existing = pinned ? pinnedScene : contentScene
        if let existing, existing.superview === container {
            if existing.frame != container.bounds {
                existing.frame = container.bounds
            }
            return existing
        }
        existing?.removeFromSuperview()
        let scene = ChatFloatingAvatarScene(frame: container.bounds, flipped: true, rootHost: pinned ? nil : contentHost)
        scene.autoresizingMask = [.width, .height]
        scene.recycle = { [weak self] node in
            self?.recycle(node)
        }
        if !pinned, let pinnedScene, pinnedScene.superview === container {
            container.addSubview(scene, positioned: .below, relativeTo: pinnedScene)
        } else {
            container.addSubview(scene)
        }
        if pinned {
            pinnedScene = scene
        } else {
            contentScene = scene
        }
        return scene
    }

    private func reusableNode(for peerId: PeerId) -> ChatFloatingAvatarNode? {
        if let index = recycled.lastIndex(where: { $0.shownPeer?.id == peerId }) {
            return recycled.remove(at: index)
        }
        return recycled.popLast()
    }

    private func recycle(_ node: ChatFloatingAvatarNode) {
        guard node.scene == nil, recycled.count < 8, !recycled.contains(where: { $0 === node }) else { return }
        node.layer.removeAllAnimations()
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
        #if DEBUG
        ChatFloatingDebug.removes += 1
        #endif
        if let node = slot.avatar.node {
            if let scene = node.scene as? ChatFloatingAvatarScene {
                scene.remove(node, animated: animated)
            } else {
                recycle(node)
            }
        } else if let view = slot.avatar.view {
            if animated, view.superview != nil {
                performSubviewRemoval(view, animated: true, timingFunction: .easeOut)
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
        #if LOOM_BENCH
        Self.benchmarkLayouts += 1
        metered { place(motion: motion, animated: animated, scroll: scrollMotion, previous: previous, fromLine: fromLine) }
        #else
        place(motion: motion, animated: animated, scroll: scrollMotion, previous: previous, fromLine: fromLine)
        #endif
    }

    private func place(motion: ChatLoomHistoryMotion?, animated: Bool, scroll scrollMotion: ScrollMotion?, previous: Before?, fromLine: CGFloat?) {
        guard let host, let loomView = host.list.loomView, let scroll = host.list.scrollElement, let rows = host.list.historyRows else {
            band = nil
            return
        }
        let items = host.list.presentedItems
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
        let oldOffset = scrollMotion?.from ?? previous?.offset ?? offset
        let oldLine = fromLine ?? previous?.line ?? line
        lastOffset = offset
        lastLine = line
        let lineMoves = abs(oldLine - line) > 0.01
        let animates = (animated || lineMoves) && loomView.window != nil
        var shifts: [(layer: CALayer, delta: CGFloat)] = []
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
        var lower = offset - margin / 2
        var upper = offset + margin / 2
        var pinnedNodes: [ChatFloatingAvatarNode] = []
        var contentNodes: [ChatFloatingAvatarNode] = []
        var transitions: [(slot: Slot, old: ChatFloatingAvatarGeometry.Span?, new: ChatFloatingAvatarGeometry.Span, isNew: Bool, inContent: Bool)] = []
        var tracking = false

        for run in runs where visible.length > 0 {
            guard run.oldest < items.count, run.oldest >= visible.location, run.newest < visible.location + visible.length else { continue }
            let top = rows.contentTop(loomRow: rows.loomRow(newest: run.oldest)) + ChatFloatingAvatarGeometry.inset
            let bottom = rows.contentTop(loomRow: rows.loomRow(newest: run.newest)) + rows.height(newest: run.newest) - ChatFloatingAvatarGeometry.inset
            guard bottom > visibleLow, top < visibleHigh else { continue }
            if bottom - top > ChatFloatingAvatarGeometry.size {
                for value in [bottom - line, top + ChatFloatingAvatarGeometry.size - line] {
                    if value <= offset {
                        lower = max(lower, value)
                    } else {
                        upper = min(upper, value)
                    }
                }
            }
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
            let previousTop = existing(found)?.top
            let previousBottom = existing(found)?.bottom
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
                #if DEBUG
                ChatFloatingDebug.creates += 1
                if reusable != nil { ChatFloatingDebug.reuses += 1 }
                #endif
            }
            slot.item = item
            slot.newestId = newestId
            slot.oldestId = oldestId
            slot.newest = run.newest
            slot.oldest = run.oldest
            slot.top = top
            slot.bottom = bottom
            slot.marks.removeAll(keepingCapacity: true)
            for index in [run.newest - 1, run.newest, run.newest + 1, run.oldest - 1, run.oldest, run.oldest + 1] where index >= 0 && index < items.count {
                let rowTop = rows.contentTop(loomRow: rows.loomRow(newest: index))
                slot.marks.append((items[index].stableId, rowTop + ChatFloatingAvatarGeometry.inset, rowTop + rows.height(newest: index) - ChatFloatingAvatarGeometry.inset))
            }

            let span = ChatFloatingAvatarGeometry.Span(top: top - offset, bottom: bottom - offset, line: line)
            var old: ChatFloatingAvatarGeometry.Span?
            if let scrollMotion {
                old = .init(top: top - scrollMotion.from, bottom: bottom - scrollMotion.from, line: oldLine)
            } else if let previous {
                let oldTop = previous.rows[oldestId]?.top ?? motion?.enterOffset[oldestId].map { span.top + $0 } ?? (isNew ? nil : previousTop.map { $0 - oldOffset })
                let oldBottom = previous.rows[newestId]?.bottom ?? motion?.enterOffset[newestId].map { span.bottom + $0 } ?? (isNew ? nil : previousBottom.map { $0 - oldOffset })
                if let oldTop, let oldBottom {
                    old = .init(top: oldTop, bottom: oldBottom, line: oldLine)
                }
            } else if !isNew {
                old = .init(top: span.top, bottom: span.bottom, line: oldLine)
            }
            let pinned = ChatFloatingAvatarGeometry.isPinned(span)
            slot.pinned = pinned
            let avatarBottom = ChatFloatingAvatarGeometry.bottom(span)
            let x = item.leftInset + revealOffset(run: run, items: items, rows: rows, list: host.list, avatarBottom: avatarBottom + offset)
            if releasesReveal, !isNew, abs(slot.x - x) > 0.25, let layer = slot.avatar.node?.layer ?? slot.avatar.view?.layer {
                shifts.append((layer, slot.x - x))
            }
            slot.x = x
            var inContent = false
            if let node = slot.avatar.node {
                inContent = !pinned || glide != nil
                let origin = NSMakePoint(x, (inContent ? avatarBottom + offset : scrollTop + avatarBottom) - ChatFloatingAvatarGeometry.size)
                guard let scene = scene(pinned: !inContent) else { continue }
                if node.scene !== scene {
                    #if DEBUG
                    if node.scene != nil { ChatFloatingDebug.transitions += 1 }
                    #endif
                    (node.scene as? ChatFloatingAvatarScene)?.detach(node)
                    node.layer.removeAnimation(forKey: "opacity")
                }
                let frame = NSRect(origin: origin, size: ChatFloatingAvatarNode.size)
                if node.control.frame != frame {
                    node.control.frame = frame
                }
                if let glide {
                    follow(node.layer, top: top, bottom: bottom, line: line, offset: offset, path: glide)
                } else {
                    stopFollowing(node.layer)
                }
                if inContent {
                    contentNodes.append(node)
                } else {
                    pinnedNodes.append(node)
                }
            } else if let view = slot.avatar.view {
                guard let container = pinnedContainer else { continue }
                if view.superview !== container {
                    view.layer?.removeAnimation(forKey: "opacity")
                    container.addSubview(view)
                }
                tracking = tracking || !pinned
                let frame = NSRect(origin: NSMakePoint(x, scrollTop + avatarBottom - ChatFloatingAvatarGeometry.size), size: view.frame.size)
                if view.frame != frame {
                    view.frame = frame
                }
            }
            transitions.append((slot, old, span, isNew, inContent))
            placed.append(slot)
        }
        for (index, slot) in slots.enumerated() where !claimed[index] {
            remove(slot, animated: animates && scrollMotion == nil)
        }
        slots = placed
        tracksScroll = tracking
        if let pinnedScene {
            pinnedScene.place(pinnedNodes)
            pinnedScene.releaseWhenIdle()
        } else if !pinnedNodes.isEmpty {
            scene(pinned: true)?.place(pinnedNodes)
        }
        if let contentScene {
            contentScene.place(contentNodes)
            contentScene.releaseWhenIdle()
        } else if !contentNodes.isEmpty {
            scene(pinned: false)?.place(contentNodes)
        }

        band = glide == nil ? lower ..< upper : nil
        if glide == nil, !glideFollows.isEmpty { glideFollows.removeAll() }
        toolTipOffset = .nan
        armToolTips()
        for shift in shifts where loomView.window != nil {
            let animation = CABasicAnimation(keyPath: "position.x")
            animation.fromValue = shift.delta
            animation.toValue = 0
            animation.isAdditive = true
            animation.duration = ChatFloatingAvatarGeometry.duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animation.isRemovedOnCompletion = true
            animationKey &+= 1
            shift.layer.add(animation, forKey: "floatingAvatar.\(animationKey)")
        }
        guard animates else { return }
        let duration = scrollMotion?.duration ?? ChatFloatingAvatarGeometry.duration
        let timing = scrollMotion?.timing ?? CAMediaTimingFunction(name: .easeOut)
        let shift = scrollMotion.map { $0.from - offset } ?? 0
        for transition in transitions {
            let slot = transition.slot
            guard let layer = slot.avatar.node?.layer ?? slot.avatar.view?.layer else { continue }
            if let old = transition.old {
                var path = ChatFloatingAvatarGeometry.path(from: old, to: transition.new)
                if shift != 0, transition.inContent {
                    path = path.map { ($0.progress, $0.offset + shift * (1 - $0.progress)) }
                }
                animate(layer, path: path, duration: duration, timing: timing)
            }
            if transition.isNew, scrollMotion == nil {
                layer.animateAlpha(from: 0, to: 1, duration: ChatFloatingAvatarGeometry.duration, timingFunction: .easeOut)
            }
        }
    }

    private func revealOffset(run: ChatFloatingAvatarRun, items: [HostedRowItem], rows: ChatLoomHistoryRows, list: ChatLoomHistoryList, avatarBottom: CGFloat) -> CGFloat {
        guard list.hasDrawnReveals else { return 0 }
        for index in run.newest ... run.oldest {
            guard let item = items[index] as? any ChatFloatingAvatarRow, let reveal = list.drawnReveal(among: [item]) else { continue }
            let top = rows.contentTop(loomRow: rows.loomRow(newest: index))
            if top < avatarBottom, top + rows.height(newest: index) > avatarBottom - ChatFloatingAvatarGeometry.size {
                return reveal.x
            }
        }
        return 0
    }

    private func trackScroll(offset: CGFloat) {
        guard let host, let loomView = host.list.loomView, let scroll = host.list.scrollElement, let height = host.list.historyRows?.viewportHeight else { return }
        let scrollTop = loomView.rect(of: scroll).minY
        let line = currentLine(height: height)
        for slot in slots where !slot.pinned {
            guard let view = slot.avatar.view else { continue }
            let span = ChatFloatingAvatarGeometry.Span(top: slot.top - offset, bottom: slot.bottom - offset, line: line)
            let frame = NSRect(origin: NSMakePoint(slot.x, scrollTop + ChatFloatingAvatarGeometry.bottom(span) - ChatFloatingAvatarGeometry.size), size: view.frame.size)
            if view.frame != frame {
                view.frame = frame
            }
        }
    }

    private func stopFollowing(_ layer: CALayer) {
        layer.removeAnimation(forKey: Self.glideKey)
        layer.removeAnimation(forKey: Self.glideShiftKey)
        glideFollows[ObjectIdentifier(layer)] = nil
    }

    private func follow(_ layer: CALayer, top: CGFloat, bottom: CGFloat, line: CGFloat, offset: CGFloat, path: LoomGlidePath) {
        #if LOOM_BENCH
        Self.benchmarkFollows += 1
        #endif
        let (times, values) = ChatFloatingAvatarGeometry.glideKeyframes(top: top, bottom: bottom, line: line, offset: offset, times: path.times, offsets: path.offsets)
        guard let first = times.first, let last = times.last, values.contains(where: { abs($0) > 0.01 }) else {
            stopFollowing(layer)
            return
        }
        let span = max(last - first, 1.0 / 240)
        let base = ChatFloatingAvatarGeometry.followBase(top: top, bottom: bottom, line: line, offset: offset)
        let id = ObjectIdentifier(layer)
        if let installed = glideFollows[id], installed.matches(times, values, base: base), layer.animation(forKey: Self.glideKey) != nil {
            let shift = installed.base - base
            if shift == 0 {
                if layer.animation(forKey: Self.glideShiftKey) != nil { layer.removeAnimation(forKey: Self.glideShiftKey) }
            } else {
                #if LOOM_BENCH
                Self.benchmarkShifts += 1
                #endif
                let value = NSValue(point: NSMakePoint(0, shift))
                let animation = CABasicAnimation(keyPath: "position")
                animation.fromValue = value
                animation.toValue = value
                animation.isAdditive = true
                animation.fillMode = .both
                animation.isRemovedOnCompletion = false
                animation.beginTime = installed.times[0]
                animation.duration = max((installed.times.last ?? installed.times[0]) - installed.times[0], 1.0 / 240)
                layer.add(animation, forKey: Self.glideShiftKey)
            }
            return
        }
        #if LOOM_BENCH
        Self.benchmarkInstalls += 1
        #endif
        layer.removeAnimation(forKey: Self.glideShiftKey)
        glideFollows[id] = GlideFollow(times: times, bottoms: values.map { $0 + base }, base: base)
        let animation = CAKeyframeAnimation(keyPath: "position")
        animation.values = values.map { NSValue(point: NSMakePoint(0, $0)) }
        animation.keyTimes = times.map { NSNumber(value: ($0 - first) / span) }
        animation.calculationMode = .linear
        animation.isAdditive = true
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        animation.beginTime = first
        animation.duration = span
        layer.add(animation, forKey: Self.glideKey)
    }

    private func existing(_ index: Int?) -> Slot? {
        index.map { slots[$0] }
    }

    private func animate(_ layer: CALayer, path: [(progress: CGFloat, offset: CGFloat)], duration: Double, timing: CAMediaTimingFunction) {
        guard path.contains(where: { abs($0.offset) > 0.01 }) else { return }
        let animation = CAKeyframeAnimation(keyPath: "position")
        animation.values = path.map { NSValue(point: NSMakePoint(0, $0.offset)) }
        animation.keyTimes = path.map { NSNumber(value: Double($0.progress)) }
        animation.calculationMode = .linear
        animation.timingFunction = timing
        animation.duration = duration
        animation.isAdditive = true
        animation.isRemovedOnCompletion = true
        animationKey &+= 1
        layer.add(animation, forKey: "floatingAvatar.\(animationKey)")
    }
}
