import Cocoa
import HostedRows
import TGUIKit
import LoomUI

final class ChatLoomStickyHeaderContainer: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        if view === self || view is ChatHistoryStickView { return nil }
        return view
    }

    override func isAccessibilityElement() -> Bool { false }
}

struct ChatLoomStickyHeaderLayout: Equatable {
    struct Header: Equatable {
        let row: Int
        let id: AnyHashable
        let top: CGFloat
        let height: CGFloat
    }

    let row: Int
    let id: AnyHashable
    let naturalY: CGFloat
    let height: CGFloat
    private(set) var sectionEnd: CGFloat
    var y: CGFloat
    private(set) var offsetBy: AnyHashable?

    init(row: Int, id: AnyHashable, naturalY: CGFloat, sectionEnd: CGFloat, height: CGFloat, inset: CGFloat) {
        self.row = row
        self.id = id
        self.naturalY = naturalY
        self.sectionEnd = sectionEnd
        self.height = height
        self.y = min(max(inset, naturalY), sectionEnd - height)
    }

    var floating: Bool { abs(y - naturalY) > 0.5 }

    var shown: Bool { y + height > 0 }

    mutating func end(beforeLeading headers: [ChatLoomStickyHeaderLayout]) {
        if let header = headers.first(where: { $0.naturalY > naturalY && $0.naturalY < sectionEnd && abs($0.naturalY + $0.height - sectionEnd) < 1 }) {
            sectionEnd = header.naturalY
            y = min(y, sectionEnd - height)
        }
    }

    mutating func yield(to headers: [ChatLoomStickyHeaderLayout]) {
        for _ in 0 ..< 2 {
            let overlapping = headers.filter { $0.y < y + height && $0.y + $0.height > y }
            if let header = overlapping.max(by: { $0.y + $0.height < $1.y + $1.height }) {
                y = min(sectionEnd - height, max(y, header.y + header.height))
                offsetBy = header.id
            }
        }
    }

    static func make(_ headers: [Header], bottom: CGFloat, viewport: CGFloat, inset: CGFloat) -> [ChatLoomStickyHeaderLayout] {
        var lower = 0
        var upper = headers.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if headers[middle].top <= 0 { lower = middle + 1 } else { upper = middle }
        }
        var result: [ChatLoomStickyHeaderLayout] = []
        var index = max(0, lower - 1)
        while index < headers.count {
            let header = headers[index]
            if header.top >= viewport { break }
            let sectionEnd = index + 1 < headers.count ? headers[index + 1].top : bottom
            if sectionEnd > 0 {
                result.append(ChatLoomStickyHeaderLayout(row: header.row, id: header.id, naturalY: header.top, sectionEnd: sectionEnd, height: header.height, inset: inset))
            }
            index += 1
        }
        return result
    }

    static func stacked(primary: [Header], secondary: [Header], bottom: CGFloat, viewport: CGFloat, inset: CGFloat) -> (primary: [ChatLoomStickyHeaderLayout], secondary: [ChatLoomStickyHeaderLayout]) {
        let primaryLayouts = make(primary, bottom: bottom, viewport: viewport, inset: inset)
        var secondaryLayouts = make(secondary, bottom: bottom, viewport: viewport, inset: inset)
        for index in secondaryLayouts.indices {
            secondaryLayouts[index].end(beforeLeading: primaryLayouts)
            secondaryLayouts[index].yield(to: primaryLayouts)
        }
        return (primaryLayouts, secondaryLayouts)
    }

    static func headers(rows: [Int], items: [HostedRowItem], geometry: ChatLoomHistoryRows) -> [Header] {
        let window = nearbyWindow(geometry)
        let count = min(items.count, geometry.count)
        func row(at index: Int) -> Int { rows[rows.count - 1 - index] }
        var lower = 0
        var upper = rows.count
        while lower < upper {
            let middle = (lower + upper) / 2
            let row = row(at: middle)
            if row >= count || (row >= 0 && geometry.top(newest: row) < window.lowerBound) {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        var result: [Header] = []
        for index in max(0, lower - 1)..<rows.count {
            let row = row(at: index)
            guard row >= 0 && row < count else { continue }
            let top = geometry.top(newest: row)
            result.append(Header(row: row, id: items[row].stableId, top: top, height: geometry.height(newest: row)))
            if top > window.upperBound { break }
        }
        return result
    }

    static func stableSlack(primary: [Header], secondary: [Header], layouts: [ChatLoomStickyHeaderLayout], bottom: CGFloat, viewport: CGFloat, inset: CGFloat) -> CGFloat {
        var lines: [CGFloat] = [inset, 0, viewport, -viewport, viewport * 2]
        for layout in layouts where layout.floating {
            guard abs(layout.y - (layout.sectionEnd - layout.height)) > 0.01 else { return 0 }
            lines.append(layout.y)
            lines.append(layout.y + layout.height)
        }
        var moving: [CGFloat] = [bottom]
        let all = primary + secondary
        for header in all {
            moving.append(header.top)
            moving.append(header.top + header.height)
            for other in all {
                moving.append(header.top - other.height)
            }
            moving.append(bottom - header.height)
        }
        var slack = CGFloat.greatestFiniteMagnitude
        for value in moving {
            for line in lines {
                slack = min(slack, abs(value - line))
            }
        }
        return slack - 1
    }

    static func nearbyWindow(_ geometry: ChatLoomHistoryRows) -> ClosedRange<CGFloat> {
        -geometry.viewportHeight ... geometry.viewportHeight * 2
    }

    static func stickRows(in items: [HostedRowItem], of cls: AnyClass) -> [Int] {
        var rows: [Int] = []
        for (index, item) in items.enumerated() where item.isKind(of: cls) {
            rows.append(index)
        }
        return rows
    }
}

final class ChatLoomHistoryStickyHeaders {
    private struct Key: Hashable {
        let primary: Bool
        let id: AnyHashable
    }

    private struct MountedHeader {
        let view: ChatHistoryStickView
        var naturalY: CGFloat
        var layoutRevision: Int?
        var partner: AnyHashable?
    }

    static let flashTimeout: CFTimeInterval = 2.0

    let container = ChatLoomStickyHeaderContainer()
    private(set) var primaryClass: AnyClass?
    private(set) var secondaryClass: AnyClass?
    private(set) var inset: CGFloat = 0
    private var rows: (primary: [Int], secondary: [Int])?
    private var mounted: [Key: MountedHeader] = [:]
    private var lastLayoutWidth: CGFloat = 0
    private var lastOffset: CGFloat?
    private var stable: (count: Int, scroll: CGFloat, slack: CGFloat, last: CGFloat)?
    private(set) var flashing = false
    private var deadline: CFTimeInterval = 0
    private var timerArmed = false
    private var floatingItems = Set<ObjectIdentifier>()
    private var nearby: [HostedRowItem] = []

    var isActive: Bool { primaryClass != nil || secondaryClass != nil }

    init() {
        container.autoresizingMask = []
    }

    deinit {
        container.removeFromSuperview()
    }

    func attach(above view: NSView) {
        guard let superview = view.superview else { return }
        container.frame = view.frame
        superview.addSubview(container, positioned: .above, relativeTo: view)
    }

    func setClasses(primary: AnyClass?, secondary: AnyClass?) {
        primaryClass = primary
        secondaryClass = secondary
        rows = nil
        lastOffset = nil
        stable = nil
        if !isActive {
            removeAll()
        }
    }

    func setInset(_ inset: CGFloat) -> Bool {
        guard self.inset != inset else { return false }
        self.inset = inset
        stable = nil
        return true
    }

    func invalidateRows() {
        rows = nil
        stable = nil
    }

    func scrolledWithinLayout(scrollOffset: CGFloat, maxScrollOffset: CGFloat, count: Int) -> Bool {
        guard isActive, flashing, let current = stable, current.count == count,
              abs(scrollOffset - current.scroll) < current.slack else { return false }
        let shift = scrollOffset - current.last
        if shift != 0 {
            for index in mounted.indices {
                mounted.values[index].naturalY -= shift
            }
        }
        stable = (current.count, current.scroll, current.slack, scrollOffset)
        lastOffset = maxScrollOffset - scrollOffset
        armTimeout()
        return true
    }

    func updateWidth(_ width: CGFloat) {
        stable = nil
        for header in mounted.values where header.view.frame.width != width {
            let view = header.view
            view.setFrameSize(NSMakeSize(width, view.frame.height))
            view.updateLayout(size: view.frame.size, transition: .immediate)
        }
    }

    private func stickRows(_ items: [HostedRowItem]) -> (primary: [Int], secondary: [Int]) {
        if let rows { return rows }
        let primary = primaryClass.map { ChatLoomStickyHeaderLayout.stickRows(in: items, of: $0) } ?? []
        let secondary = secondaryClass.map { ChatLoomStickyHeaderLayout.stickRows(in: items, of: $0) } ?? []
        let rows = (primary, secondary)
        self.rows = rows
        return rows
    }

    func layout(items: [HostedRowItem], geometry: ChatLoomHistoryRows?, list: ChatLoomHistoryList, followsRows: Bool = false) {
        stable = nil
        guard isActive, let geometry, geometry.count == items.count else { return }
        let rows = stickRows(items)
        let primary = ChatLoomStickyHeaderLayout.headers(rows: rows.primary, items: items, geometry: geometry)
        let secondary = ChatLoomStickyHeaderLayout.headers(rows: rows.secondary, items: items, geometry: geometry)
        let layouts = ChatLoomStickyHeaderLayout.stacked(primary: primary, secondary: secondary, bottom: geometry.bottom, viewport: geometry.viewportHeight, inset: inset)

        let distance = geometry.maxScrollOffset - geometry.scrollOffset
        if let lastOffset, abs(lastOffset - distance) > 0.01 {
            flashing = true
        }
        lastOffset = distance

        var visible = Set<Key>()
        var floating = Set<ObjectIdentifier>()
        let glide = list.loomView.flatMap { view in list.scrollElement.flatMap { view.glidePath(of: $0) } }
        let width = container.frame.width
        let steadyWidth = width == lastLayoutWidth && container.window?.inLiveResize != true
        lastLayoutWidth = width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for (isPrimary, group) in [(false, layouts.secondary), (true, layouts.primary)] {
            for layout in group where layout.shown && layout.floating {
                let item = items[layout.row]
                let key = Key(primary: isPrimary, id: layout.id)
                guard var header = mounted[key] ?? mount(item: item, layout: layout, width: width) else { continue }
                let view = header.view
                visible.insert(key)
                floating.insert(ObjectIdentifier(item))
                header.naturalY = layout.naturalY
                let previousY: CGFloat?
                var follows = false
                if steadyWidth, let previous = header.partner, let partner = layout.offsetBy, previous != partner {
                    previousY = view.layer?.presentation()?.frame.minY ?? view.frame.minY
                } else if followsRows, steadyWidth, view.superview === container, abs(view.frame.minY - layout.y) > 0.25 {
                    previousY = view.layer?.presentation()?.frame.minY ?? view.frame.minY
                    follows = true
                } else {
                    previousY = nil
                }
                let size = NSMakeSize(width, layout.height)
                let sizeChanged = view.frame.size != size
                view.frame = NSRect(origin: NSMakePoint(0, layout.y), size: size)
                if !view.header {
                    view.header = true
                }
                if let previousY {
                    if follows {
                        ChatLoomHistoryStickyHeaders.followRows(view, from: previousY - layout.y)
                    } else {
                        ChatLoomHistoryStickyHeaders.animateOffset(view, from: previousY - layout.y)
                    }
                }
                if let glide {
                    follow(view, layout: layout, primary: isPrimary, headers: (primary, secondary), bottom: geometry.bottom, viewport: geometry.viewportHeight, path: glide)
                } else {
                    view.layer?.removeAnimation(forKey: ChatLoomHistoryStickyHeaders.glideKey)
                }
                header.partner = layout.offsetBy
                let revision = (item as? ChatLoomHistorySeparatorItem)?.layoutRevision
                let refreshed = revision != header.layoutRevision
                header.layoutRevision = revision
                mounted[key] = header
                if view.item !== item {
                    view.set(item: item, animated: false)
                    view.updateLayout(size: view.frame.size, transition: .immediate)
                } else if sizeChanged || refreshed {
                    view.updateLayout(size: view.frame.size, transition: .immediate)
                }
                view.updateIsVisible(!isPrimary || flashing || layout.y - layout.naturalY < layout.height * 0.5, animated: false)
                if view.superview !== container {
                    container.addSubview(view, positioned: isPrimary ? .above : .below, relativeTo: nil)
                }
            }
        }

        if mounted.count != visible.count {
            for key in mounted.keys.filter({ !visible.contains($0) }) {
                mounted.removeValue(forKey: key)?.view.removeFromSuperview()
            }
        }
        floatingItems = floating
        let slack = ChatLoomStickyHeaderLayout.stableSlack(primary: primary, secondary: secondary, layouts: layouts.primary + layouts.secondary,
                                                           bottom: geometry.bottom, viewport: geometry.viewportHeight, inset: inset)
        stable = slack > 0 ? (items.count, geometry.scrollOffset, slack, geometry.scrollOffset) : nil
        let window = ChatLoomStickyHeaderLayout.nearbyWindow(geometry)
        nearby = []
        for group in [primary, secondary] {
            for header in group where window.contains(header.top) { nearby.append(items[header.row]) }
        }
        syncInListRows(list)

        if flashing {
            armTimeout()
        }
    }

    func syncInListRows(_ list: ChatLoomHistoryList) {
        guard isActive else { return }
        for item in nearby {
            guard let stick = list.rowView(for: item) as? ChatHistoryStickView, stick.item === item else { continue }
            stick.updateIsVisible(!floatingItems.contains(ObjectIdentifier(item)), animated: false)
        }
        list.syncDrawnStickRows(floating: floatingItems)
    }

    private func mount(item: HostedRowItem, layout: ChatLoomStickyHeaderLayout, width: CGFloat) -> MountedHeader? {
        guard let viewClass = item.viewClass() as? ChatHistoryStickView.Type else { return nil }
        let view = viewClass.init(frame: NSRect(x: 0, y: layout.y, width: width, height: layout.height))
        view.header = true
        view.set(item: item, animated: false)
        view.updateLayout(size: view.frame.size, transition: .immediate)
        return MountedHeader(view: view, naturalY: layout.naturalY)
    }

    private static let glideKey = "stickGlide"

    private func follow(_ view: NSView, layout: ChatLoomStickyHeaderLayout, primary isPrimary: Bool, headers: (primary: [ChatLoomStickyHeaderLayout.Header], secondary: [ChatLoomStickyHeaderLayout.Header]), bottom: CGFloat, viewport: CGFloat, path: LoomGlidePath) {
        guard let layer = view.layer else { return }
        let inset = self.inset
        func y(at shift: CGFloat, fallback: CGFloat) -> CGFloat {
            func moved(_ header: ChatLoomStickyHeaderLayout.Header) -> ChatLoomStickyHeaderLayout.Header {
                ChatLoomStickyHeaderLayout.Header(row: header.row, id: header.id, top: header.top - shift, height: header.height)
            }
            let layouts = ChatLoomStickyHeaderLayout.stacked(primary: headers.primary.map(moved), secondary: headers.secondary.map(moved), bottom: bottom - shift, viewport: viewport, inset: inset)
            return (isPrimary ? layouts.primary : layouts.secondary).first(where: { $0.id == layout.id })?.y ?? fallback
        }
        let kinks = [layout.naturalY - inset, layout.sectionEnd - layout.height - inset]
        var times: [CFTimeInterval] = []
        var values: [CGFloat] = []
        var last = layout.y
        for (index, time) in path.times.enumerated() {
            let shift = path.offsets[index]
            if index > 0 {
                let previous = path.offsets[index - 1]
                let previousTime = path.times[index - 1]
                let crossings = kinks.compactMap { kink -> CGFloat? in
                    (previous - kink) * (shift - kink) < 0 ? (kink - previous) / (shift - previous) : nil
                }.sorted()
                for progress in crossings {
                    last = y(at: previous + (shift - previous) * progress, fallback: last)
                    times.append(previousTime + (time - previousTime) * Double(progress))
                    values.append(last - layout.y)
                }
            }
            last = y(at: shift, fallback: last)
            times.append(time)
            values.append(last - layout.y)
        }
        guard let first = times.first, let end = times.last, values.contains(where: { abs($0) > 0.01 }) else {
            layer.removeAnimation(forKey: ChatLoomHistoryStickyHeaders.glideKey)
            return
        }
        let span = max(end - first, 1.0 / 240)
        let animation = CAKeyframeAnimation(keyPath: "position")
        animation.values = values.map { NSValue(point: NSMakePoint(0, $0)) }
        animation.keyTimes = times.map { NSNumber(value: ($0 - first) / span) }
        animation.calculationMode = .linear
        animation.isAdditive = true
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        animation.beginTime = layer.convertTime(first, from: path.content)
        animation.duration = span
        layer.add(animation, forKey: ChatLoomHistoryStickyHeaders.glideKey)
    }

    private static func followRows(_ view: NSView, from offset: CGFloat) {
        guard let layer = view.layer, abs(offset) > 0.25 else { return }
        let animation = CABasicAnimation(keyPath: "position")
        animation.fromValue = NSValue(point: NSMakePoint(0, offset))
        animation.toValue = NSValue(point: .zero)
        animation.isAdditive = true
        animation.duration = ChatLoomHistoryRowMotion.duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "stickFollow")
    }

    private static func animateOffset(_ view: NSView, from offset: CGFloat) {
        guard let layer = view.layer, abs(offset) > 0.25 else { return }
        let animation = CABasicAnimation(keyPath: "position")
        animation.fromValue = NSValue(point: NSMakePoint(0, offset))
        animation.toValue = NSValue(point: .zero)
        animation.isAdditive = true
        animation.duration = 0.35
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 1.0 + 0.4 / 3.0, 1.0, 1.0)
        layer.add(animation, forKey: "stickPartner")
    }

    private func armTimeout() {
        deadline = CACurrentMediaTime() + ChatLoomHistoryStickyHeaders.flashTimeout
        guard !timerArmed else { return }
        timerArmed = true
        schedule(after: ChatLoomHistoryStickyHeaders.flashTimeout)
    }

    private func schedule(after delay: CFTimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            let remaining = self.deadline - CACurrentMediaTime()
            if remaining > 0 {
                self.schedule(after: remaining)
                return
            }
            self.timerArmed = false
            self.endFlash()
        }
    }

    func endFlash() {
        flashing = false
        for (key, header) in mounted where key.primary {
            let view = header.view
            view.updateIsVisible(view.frame.minY - header.naturalY < view.frame.height * 0.5, animated: true)
        }
    }

    func updateColors() {
        for header in mounted.values {
            header.view.updateColors()
        }
    }

    func removeAll() {
        stable = nil
        for header in mounted.values {
            header.view.removeFromSuperview()
        }
        mounted.removeAll()
        floatingItems.removeAll()
        nearby.removeAll()
    }
}
