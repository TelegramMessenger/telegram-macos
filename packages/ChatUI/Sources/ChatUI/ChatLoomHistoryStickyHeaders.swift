import LoomAppKit
import Foundation
import PlatformMac
import LoomCore
import PlatformServices
import HostedRows
import LoomUI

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
            var best: ChatLoomStickyHeaderLayout?
            var bestBottom: CGFloat = -.greatestFiniteMagnitude
            for header in headers where header.y < y + height && header.y + header.height > y {
                let bottom = header.y + header.height
                if best == nil || bottom > bestBottom {
                    best = header
                    bestBottom = bottom
                }
            }
            guard let header = best else {
                break
            }
            y = min(sectionEnd - height, max(y, bestBottom))
            offsetBy = header.id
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

    static func stableSlack(primary: [Header], secondary: [Header], primaryLayouts: [ChatLoomStickyHeaderLayout], secondaryLayouts: [ChatLoomStickyHeaderLayout], bottom: CGFloat, viewport: CGFloat, inset: CGFloat) -> CGFloat {
        var fy0: CGFloat = 0
        var fb0: CGFloat = 0
        var fy1: CGFloat = 0
        var fb1: CGFloat = 0
        var floatingCount = 0
        var extraLines: [CGFloat] = []

        func recordFloating(_ group: [ChatLoomStickyHeaderLayout]) -> Bool {
            for layout in group where layout.floating {
                guard abs(layout.y - (layout.sectionEnd - layout.height)) > 0.01 else { return false }
                let top = layout.y
                let end = layout.y + layout.height
                if floatingCount == 0 {
                    fy0 = top
                    fb0 = end
                } else if floatingCount == 1 {
                    fy1 = top
                    fb1 = end
                } else {
                    extraLines.append(top)
                    extraLines.append(end)
                }
                floatingCount += 1
            }
            return true
        }

        guard recordFloating(primaryLayouts), recordFloating(secondaryLayouts) else {
            return 0
        }

        var h0: CGFloat = 0
        var h1: CGFloat = 0
        var hCount = 0
        var extraHeights: [CGFloat] = []

        func recordHeight(_ height: CGFloat) {
            if hCount == 0 {
                h0 = height
                hCount = 1
            } else if height == h0 {
                return
            } else if hCount == 1 {
                h1 = height
                hCount = 2
            } else if height == h1 {
                return
            } else if !extraHeights.contains(height) {
                extraHeights.append(height)
            }
        }

        for header in primary { recordHeight(header.height) }
        for header in secondary { recordHeight(header.height) }

        let negViewport = -viewport
        let doubleViewport = viewport * 2
        var slack = CGFloat.greatestFiniteMagnitude

        func check(_ value: CGFloat) {
            var d = min(abs(value - inset), abs(value))
            d = min(d, abs(value - viewport))
            d = min(d, abs(value - negViewport))
            d = min(d, abs(value - doubleViewport))
            if floatingCount > 0 {
                d = min(d, abs(value - fy0))
                d = min(d, abs(value - fb0))
                if floatingCount > 1 {
                    d = min(d, abs(value - fy1))
                    d = min(d, abs(value - fb1))
                    if !extraLines.isEmpty {
                        for line in extraLines {
                            d = min(d, abs(value - line))
                        }
                    }
                }
            }
            if d < slack {
                slack = d
            }
        }

        check(bottom)

        func scan(_ headers: [Header]) {
            for header in headers {
                let top = header.top
                check(top)
                check(top + header.height)
                if hCount > 0 {
                    check(top - h0)
                    if hCount > 1 {
                        check(top - h1)
                        if !extraHeights.isEmpty {
                            for h in extraHeights {
                                check(top - h)
                            }
                        }
                    }
                }
                check(bottom - header.height)
                if slack == 0 {
                    return
                }
            }
        }

        scan(primary)
        if slack > 0 {
            scan(secondary)
        }
        return slack - 1
    }

    static func floatsDuringGlide(_ layout: ChatLoomStickyHeaderLayout, offsets: [CGFloat], inset: CGFloat) -> Bool {
        guard layout.shown, !offsets.isEmpty else { return false }
        if layout.floating { return true }
        for shift in offsets {
            let naturalY = layout.naturalY - shift
            let sectionEnd = layout.sectionEnd - shift
            if sectionEnd > 0, naturalY < inset - 0.5 {
                let y = min(max(inset, naturalY), sectionEnd - layout.height)
                if abs(y - naturalY) > 0.5 && y + layout.height > 0 {
                    return true
                }
            }
        }
        return false
    }

    static func nearbyWindow(_ geometry: ChatLoomHistoryRows) -> ClosedRange<CGFloat> {
        -geometry.viewportHeight ... geometry.viewportHeight * 2
    }

    static func glideKeyframes(layout: ChatLoomStickyHeaderLayout, primary isPrimary: Bool,
                               primaryHeaders: [Header], secondaryHeaders: [Header],
                               bottom: CGFloat, viewport: CGFloat, inset: CGFloat,
                               times pathTimes: [TimeInterval], offsets pathOffsets: [CGFloat]) -> (times: [TimeInterval], values: [CGFloat]) {
        let count = min(pathTimes.count, pathOffsets.count)
        guard count > 0 else { return ([], []) }
        let sourceHeaders = isPrimary ? primaryHeaders : secondaryHeaders
        let headerIndex = sourceHeaders.firstIndex(where: { $0.id == layout.id })
        let baseNaturalY = headerIndex.map { sourceHeaders[$0].top } ?? layout.naturalY
        let baseHeight = headerIndex.map { sourceHeaders[$0].height } ?? layout.height
        let baseSectionEnd: CGFloat
        if let idx = headerIndex {
            baseSectionEnd = idx + 1 < sourceHeaders.count ? sourceHeaders[idx + 1].top : bottom
        } else {
            baseSectionEnd = layout.sectionEnd
        }

        func y(at shift: CGFloat) -> CGFloat? {
            guard headerIndex != nil else { return nil }
            let naturalY = baseNaturalY - shift
            let sectionEnd = baseSectionEnd - shift
            guard naturalY < viewport, sectionEnd > 0 else { return nil }
            var currentSectionEnd = sectionEnd
            var currentY = min(max(inset, naturalY), currentSectionEnd - baseHeight)
            if isPrimary {
                return currentY
            }
            let pCount = primaryHeaders.count
            if pCount == 0 {
                return currentY
            }
            var lower = 0
            var upper = pCount
            while lower < upper {
                let middle = (lower + upper) / 2
                if primaryHeaders[middle].top <= shift { lower = middle + 1 } else { upper = middle }
            }
            let start = max(0, lower - 1)
            var endIdx = start
            while endIdx < pCount {
                let pHeader = primaryHeaders[endIdx]
                let pNaturalY = pHeader.top - shift
                if pNaturalY >= viewport { break }
                let pSectionEnd = (endIdx + 1 < pCount ? primaryHeaders[endIdx + 1].top : bottom) - shift
                if pSectionEnd > 0, pNaturalY > naturalY, pNaturalY < currentSectionEnd, abs(pNaturalY + pHeader.height - currentSectionEnd) < 1 {
                    currentSectionEnd = pNaturalY
                    currentY = min(currentY, currentSectionEnd - baseHeight)
                    break
                }
                endIdx += 1
            }
            for _ in 0 ..< 2 {
                var found = false
                var bestBottom: CGFloat = -.greatestFiniteMagnitude
                var idx = start
                while idx < pCount {
                    let pHeader = primaryHeaders[idx]
                    let pNaturalY = pHeader.top - shift
                    if pNaturalY >= viewport { break }
                    let pSectionEnd = (idx + 1 < pCount ? primaryHeaders[idx + 1].top : bottom) - shift
                    if pSectionEnd > 0 {
                        let pY = min(max(inset, pNaturalY), pSectionEnd - pHeader.height)
                        if pY < currentY + baseHeight && pY + pHeader.height > currentY {
                            let bottomEdge = pY + pHeader.height
                            if !found || bottomEdge > bestBottom {
                                found = true
                                bestBottom = bottomEdge
                            }
                        }
                    }
                    idx += 1
                }
                guard found else { break }
                currentY = min(currentSectionEnd - baseHeight, max(currentY, bestBottom))
            }
            return currentY
        }

        return LoomGlideFollow.keyframes(times: Array(pathTimes.prefix(count)), offsets: Array(pathOffsets.prefix(count)),
                                         kinks: [layout.naturalY - inset, layout.sectionEnd - layout.height - inset], base: layout.y, position: y)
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
        enum Content {
            case topic(ChatLoomHistoryTopicMount)
            case date(ChatLoomHistoryDateMount)
        }

        let content: Content
        var view: LoomView {
            switch content {
            case let .topic(mount): return mount.view
            case let .date(mount): return mount.view
            }
        }
        var naturalY: CGFloat
        var y: CGFloat
        var layoutRevision: Int?
        var partner: AnyHashable?

        func render() {
            switch content {
            case let .topic(mount):
                mount.render()
            case let .date(mount):
                mount.render()
            }
        }

        func slidePartner(from offset: CGFloat) {
            if case let .topic(mount) = content { mount.slidePartner(from: offset) }
        }

        func update(item: HostedRowItem, relayout: Bool, visible: Bool) {
            switch content {
            case let .topic(mount):
                guard let topic = item as? ChatLoomHistoryTopicItem, mount.item !== topic || relayout else { return }
                mount.update(item: topic, hidden: false)
            case let .date(mount):
                guard let date = item as? ChatLoomHistoryDateItem else { return }
                if mount.item !== date || relayout {
                    mount.update(item: date, visible: visible)
                } else {
                    mount.setVisible(visible)
                }
            }
        }
    }

    static let flashTimeout: TimeInterval = 2.0

    private weak var historyView: LoomView?
    private(set) var primaryClass: AnyClass?
    private(set) var secondaryClass: AnyClass?
    private(set) var inset: CGFloat = 0
    private var rows: (primary: [Int], secondary: [Int])?
    private var mounted: [Key: MountedHeader] = [:]
    private var lastLayoutWidth: CGFloat = 0
    private var lastOffset: CGFloat?
    private var stable: (count: Int, scroll: CGFloat, slack: CGFloat, last: CGFloat)?
    private(set) var flashing = false
    private var deadline: TimeInterval = 0
    private var timerArmed = false
    private var floatingItems = Set<ObjectIdentifier>()
    private var pointerMonitor: PlatformObservation?
    private let glideFollower = LoomGlideFollower(key: ChatLoomHistoryStickyHeaders.glideKey)

    var isActive: Bool { primaryClass != nil || secondaryClass != nil }

    deinit {
        if let pointerMonitor { pointerMonitor.cancel() }
        for header in mounted.values { header.view.removeFromSuperview() }
    }

    static func mountView(_ view: LoomView, above anchor: LoomView, history: LoomView) {
        guard let parent = history.superview else { return }
        parent.addSubview(view, positioned: .above, relativeTo: anchor)
        history.followViewportSlides(view)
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
            header.render()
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

    struct GlidePath {
        let times: [TimeInterval]
        let offsets: [CGFloat]
        let content: CALayer
    }

    func layout(items: [HostedRowItem], geometry: ChatLoomHistoryRows?, list: ChatLoomHistoryList, followsRows: Bool = false, glide glideOverride: GlidePath? = nil, mountAbove: ((LoomView, LoomView) -> Void)? = nil) {
        stable = nil
        let history = list.view
        guard isActive, let parent = history.superview, let geometry, geometry.count == items.count else { return }
        historyView = history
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
        let glide = glideOverride ?? list.loomView.flatMap { view in list.scrollElement.flatMap { view.glidePath(of: $0) } }.map {
            GlidePath(times: $0.times, offsets: $0.offsets, content: $0.content)
        }
        let width = history.bounds.width
        let steadyWidth = width == lastLayoutWidth && history.window?.inLiveResize != true && history.enclosingChatHistoryModel?.isLiveResizing != true
        let viewportDisplacement = history.layer.flatMap { layer in
            layer.presentation().map { $0.frame.minY - layer.frame.minY }
        } ?? 0
        lastLayoutWidth = width
        lazy var top = parent.subviews.lazy.compactMap { $0 as? LoomView }.last { candidate in
            self.mounted.values.contains { $0.view === candidate }
        } ?? history
        Platform.current.compositor.batch(animated: false) {
            func applyGroup(_ group: [ChatLoomStickyHeaderLayout], isPrimary: Bool) {
                for layout in group where layout.shown && (layout.floating || (glide.map { ChatLoomStickyHeaderLayout.floatsDuringGlide(layout, offsets: $0.offsets, inset: inset) } ?? false)) {
                    let item = items[layout.row]
                    let key = Key(primary: isPrimary, id: layout.id)
                    guard var header = mounted[key] ?? mount(item: item, layout: layout, width: width, list: list) else { continue }
                    let view = header.view
                    visible.insert(key)
                    floating.insert(ObjectIdentifier(item))
                    header.naturalY = layout.naturalY
                    header.y = layout.y
                    let frame = history.convert(NSRect(x: 0, y: layout.y, width: width, height: layout.height), to: parent)
                    let previousY: CGFloat?
                    var follows = false
                    if steadyWidth, let previous = header.partner, let partner = layout.offsetBy, previous != partner {
                        previousY = view.layer?.presentation().map { $0.frame.minY - viewportDisplacement } ?? view.frame.minY
                    } else if followsRows, steadyWidth, view.superview === parent, abs(view.frame.minY - frame.minY) > 0.25 {
                        previousY = view.layer?.presentation().map { $0.frame.minY - viewportDisplacement } ?? view.frame.minY
                        follows = true
                    } else {
                        previousY = nil
                    }
                    let sizeChanged = view.frame.size != frame.size
                    if view.frame != frame {
                        view.frame = frame
                    }
                    if let previousY {
                        if follows {
                            ChatLoomHistoryStickyHeaders.followRows(view, from: previousY - frame.minY)
                        } else {
                            header.slidePartner(from: previousY - frame.minY)
                        }
                    }
                    if let glide {
                        follow(view, layout: layout, primary: isPrimary, headers: (primary, secondary), bottom: geometry.bottom, viewport: geometry.viewportHeight, path: glide)
                    } else if let layer = view.layer {
                        glideFollower.stop(layer)
                    }
                    header.partner = layout.offsetBy
                    let revision = (item as? ChatLoomHistorySeparatorItem)?.layoutRevision
                    let refreshed = revision != header.layoutRevision
                    header.layoutRevision = revision
                    mounted[key] = header
                    header.update(item: item, relayout: sizeChanged || refreshed,
                                  visible: !isPrimary || flashing || layout.y - layout.naturalY < layout.height * 0.5)
                    if view.superview !== parent {
                        let previousTop = top
                        let anchor = isPrimary ? previousTop : history
                        if let mountAbove {
                            mountAbove(view, anchor)
                            list.loomView?.followViewportSlides(view)
                        } else if let history = list.loomView {
                            Self.mountView(view, above: anchor, history: history)
                        }
                        if isPrimary || previousTop === history { top = view }
                    }
                    if case let .date(mount) = header.content {
                        mount.pointerMoved(windowPoint: history.window?.pointerLocation)
                    }
                }
            }
            applyGroup(layouts.secondary, isPrimary: false)
            applyGroup(layouts.primary, isPrimary: true)

            if mounted.count != visible.count {
                for key in mounted.keys.filter({ !visible.contains($0) }) {
                    mounted.removeValue(forKey: key)?.view.removeFromSuperview()
                }
            }
            floatingItems = floating
            updatePointerMonitor()
            let slack = ChatLoomStickyHeaderLayout.stableSlack(primary: primary, secondary: secondary, primaryLayouts: layouts.primary, secondaryLayouts: layouts.secondary,
                                                               bottom: geometry.bottom, viewport: geometry.viewportHeight, inset: inset)
            stable = glide == nil && slack > 0 ? (items.count, geometry.scrollOffset, slack, geometry.scrollOffset) : nil
            syncInListRows(list)

            if flashing {
                armTimeout()
            }
        }
    }

    func syncInListRows(_ list: ChatLoomHistoryList) {
        list.syncHostedSeparators(floating: floatingItems)
        list.syncDrawnStickRows(floating: floatingItems)
    }

    private func mount(item: HostedRowItem, layout: ChatLoomStickyHeaderLayout, width: CGFloat, list: ChatLoomHistoryList) -> MountedHeader? {
        let frame = NSRect(x: 0, y: layout.y, width: width, height: layout.height)
        if let topic = item as? ChatLoomHistoryTopicItem {
            guard let mount = ChatLoomHistoryTopicMount(item: topic, frame: frame, floating: true, list: list) else { return nil }
            return MountedHeader(content: .topic(mount), naturalY: layout.naturalY, y: layout.y, layoutRevision: topic.layoutRevision)
        }
        if let date = item as? ChatLoomHistoryDateItem {
            guard let mount = list.mountFloatingDate(date, frame: frame) else { return nil }
            return MountedHeader(content: .date(mount), naturalY: layout.naturalY, y: layout.y, layoutRevision: date.layoutRevision)
        }
        return nil
    }

    private static let glideKey = "stickGlide"

    private func follow(_ view: LoomView, layout: ChatLoomStickyHeaderLayout, primary isPrimary: Bool, headers: (primary: [ChatLoomStickyHeaderLayout.Header], secondary: [ChatLoomStickyHeaderLayout.Header]), bottom: CGFloat, viewport: CGFloat, path: GlidePath) {
        guard let layer = view.layer else { return }
        let (times, values) = ChatLoomStickyHeaderLayout.glideKeyframes(layout: layout, primary: isPrimary, primaryHeaders: headers.primary, secondaryHeaders: headers.secondary,
                                                                        bottom: bottom, viewport: viewport, inset: inset, times: path.times, offsets: path.offsets)
        glideFollower.follow(layer, times: times, values: values, base: layout.y, content: path.content)
    }

    private static func followRows(_ view: LoomView, from offset: CGFloat) {
        guard let layer = view.layer, abs(offset) > 0.25 else { return }
        layer.add(LoomRowMotion.slide(from: NSMakePoint(0, offset), duration: LoomRowMotion.Policy.chatHistory.duration, timing: LoomRowMotion.Policy.chatHistory.timing), forKey: "stickFollow")
    }

    private func armTimeout() {
        deadline = PlatformClock.now + ChatLoomHistoryStickyHeaders.flashTimeout
        guard !timerArmed else { return }
        timerArmed = true
        schedule(after: ChatLoomHistoryStickyHeaders.flashTimeout)
    }

    private func schedule(after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            let remaining = self.deadline - PlatformClock.now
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
            let visible = header.y - header.naturalY < header.view.frame.height * 0.5
            switch header.content {
            case let .date(mount):
                mount.pointerMoved(windowPoint: historyView?.window?.pointerLocation)
                mount.setVisible(visible, animated: true)
            case .topic: break
            }
        }
    }

    func updateColors() {
        for header in mounted.values {
            header.render()
        }
    }

    private func updatePointerMonitor() {
        let showsDate = mounted.values.contains { if case .date = $0.content { return true } else { return false } }
        if showsDate, pointerMonitor == nil {
            pointerMonitor = Platform.current.input.monitorLocal(matching: [.mouseMoved, .mouseEntered, .mouseExited]) { [weak self] event in
                guard let self, let window = self.historyView?.window, window === event.window else { return event }
                let point = event.type == .mouseExited ? window.pointerLocation : event.locationInWindow
                for header in self.mounted.values {
                    if case let .date(mount) = header.content { mount.pointerMoved(windowPoint: point) }
                }
                return event
            }
        } else if !showsDate, let pointerMonitor {
            pointerMonitor.cancel()
            self.pointerMonitor = nil
        }
    }

    func removeAll() {
        stable = nil
        for header in mounted.values {
            header.view.removeFromSuperview()
        }
        mounted.removeAll()
        updatePointerMonitor()
        floatingItems.removeAll()
    }
}
