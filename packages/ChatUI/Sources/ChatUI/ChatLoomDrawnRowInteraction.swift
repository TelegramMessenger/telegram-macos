import Cocoa
import TGUIKit
import Strings
import SwiftSignalKit

final class ChatLoomDrawnRowPromotions {
    enum Reason {
        case pointer
        case menu
        case swipe
        case focus
        case transition
    }

    struct Probe: Equatable {
        var menuOpen = false
        var revealing = false
        var animatingFocus = false
        var selectingText = false

        var isBusy: Bool {
            menuOpen || revealing || animatingFocus || selectingText
        }
    }

    private struct Hold {
        var until: CFAbsoluteTime
        var menuSince: CFAbsoluteTime?
        var menuShown = false
    }

    static let menuTimeout: CFTimeInterval = 5
    static let swipeSettle: CFTimeInterval = 0.5
    static let focusDuration: CFTimeInterval = 2.5
    static let transitionDuration: CFTimeInterval = 0.35

    static func duration(_ reason: Reason, doubleClick: CFTimeInterval) -> CFTimeInterval {
        switch reason {
        case .pointer, .menu:
            return max(doubleClick, 0)
        case .swipe:
            return swipeSettle
        case .focus:
            return focusDuration
        case .transition:
            return transitionDuration
        }
    }

    private var holds: [Int: Hold] = [:]

    var keys: Set<Int> { Set(holds.keys) }
    var isEmpty: Bool { holds.isEmpty }

    func contains(_ key: Int) -> Bool {
        holds[key] != nil
    }

    @discardableResult
    func hold(_ keys: [Int], _ reason: Reason, now: CFAbsoluteTime, doubleClick: CFTimeInterval) -> [Int] {
        let until = now + Self.duration(reason, doubleClick: doubleClick)
        var added: [Int] = []
        for key in keys {
            var hold: Hold
            if let current = holds[key] {
                hold = current
                hold.until = max(hold.until, until)
            } else {
                hold = Hold(until: until)
                added.append(key)
            }
            if reason == .menu {
                hold.menuSince = now
                hold.menuShown = false
            }
            holds[key] = hold
        }
        return added
    }

    func expire(now: CFAbsoluteTime, buttonsPressed: Bool, probe: (Int) -> Probe?) -> [Int] {
        guard !buttonsPressed else { return [] }
        var released: [Int] = []
        for (key, current) in holds {
            var hold = current
            if let state = probe(key) {
                if state.menuOpen { hold.menuShown = true }
                let menuPending = hold.menuSince.map { !hold.menuShown && now - $0 < Self.menuTimeout } ?? false
                if state.isBusy || hold.until > now || menuPending {
                    holds[key] = hold
                    continue
                }
            }
            holds[key] = nil
            released.append(key)
        }
        return released.sorted()
    }

    func removeAll() {
        holds.removeAll()
    }
}

final class ChatLoomDrawnRowInteraction: NSObject, NSViewToolTipOwner {
    enum Tip: Equatable {
        case date
        case text(String)
        case link(origin: CGPoint)
    }

    struct PlacedTip: Equatable {
        let rect: CGRect
        let tip: Tip

        func offsetBy(dx: CGFloat, dy: CGFloat) -> PlacedTip {
            let tip: Tip
            if case let .link(origin) = self.tip {
                tip = .link(origin: CGPoint(x: origin.x + dx, y: origin.y + dy))
            } else {
                tip = self.tip
            }
            return PlacedTip(rect: rect.offsetBy(dx: dx, dy: dy), tip: tip)
        }
    }

    struct HoverText {
        let frame: CGRect
        let layout: ChatDrawnSelectableText
        let selectable: Bool
        var richText: ChatLoomDrawnRichTextHost.Entry?
        var clip: CGRect?

        func contains(_ point: CGPoint) -> Bool {
            guard frame.contains(point), clip?.contains(point) ?? true else { return false }
            guard let richText else { return true }
            let local = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
            if richText.excludedRects.contains(where: { $0.contains(local) }) { return false }
            guard !selectable else { return true }
            return richText.link(at: local) != nil
        }

        func link(at point: CGPoint) -> (Any, LinkType, NSRange, CGRect)? {
            guard let richText else { return layout.link(at: point) }
            guard let (link, range, rect) = richText.link(at: point) else { return nil }
            let visible = clip.map { rect.intersection($0.offsetBy(dx: -frame.minX, dy: -frame.minY)) } ?? rect
            return (link, link.type, range, visible)
        }
    }

    struct HoverLink {
        let value: Any
        let range: NSRange
        let layout: ChatDrawnSelectableText
    }

    private final class LongHover {
        let key: Int
        let range: NSRange
        let text: NSAttributedString
        weak var layout: ChatDrawnSelectableText?
        var timer: SwiftSignalKit.Timer?
        var preview: Disposable?

        init(key: Int, range: NSRange, layout: ChatDrawnSelectableText) {
            self.key = key
            self.range = range
            self.text = layout.attributedString.copy() as? NSAttributedString ?? layout.attributedString
            self.layout = layout
        }

        func matches(_ layout: ChatDrawnSelectableText) -> Bool {
            text === layout.attributedString || text.isEqual(to: layout.attributedString)
        }

        func sameLink(_ link: Any) -> Bool {
            guard range.location != NSNotFound, range.location < text.length,
                  let previous = text.attribute(.link, at: range.location, effectiveRange: nil) else { return false }
            if let previous = previous as? String, let link = link as? String { return previous == link }
            return (previous as AnyObject) === (link as AnyObject)
        }

        func cancel() {
            let timer = self.timer, preview = self.preview
            self.timer = nil
            self.preview = nil
            timer?.invalidate()
            preview?.dispose()
        }
    }

    let promotions = ChatLoomDrawnRowPromotions()
    var native: ChatLoomDrawnRowNative?
    var probe: ((Int) -> ChatLoomDrawnRowPromotions.Probe?)?
    var released: (([Int]) -> Void)?
    var assistiveTechnologyChanged: (() -> Void)?
    var tooltipText: ((Int) -> String?)?
    var linkTooltipText: ((Int, CGPoint) -> String?)?
    var linkIsCurrent: ((Int, ChatDrawnSelectableText) -> Bool)?

    private(set) var hostsAllRows: Bool
    private var timer: Foundation.Timer?
    private var observations: [NSKeyValueObservation] = []
    private weak var tooltipHost: NSView?
    private(set) var tooltip: (key: Int, tips: [PlacedTip], tags: [NSView.ToolTipTag])?
    private var longHover: LongHover?

    var longHoverTarget: (key: Int, range: NSRange)? {
        longHover.map { ($0.key, $0.range) }
    }

    static var assistiveTechnologyRunning: Bool {
        NSWorkspace.shared.isVoiceOverEnabled || NSWorkspace.shared.isSwitchControlEnabled
    }

    static func cursor(at point: CGPoint, over texts: [HoverText]) -> NSCursor {
        guard let text = texts.last(where: { $0.contains(point) }) else { return .arrow }
        let local = CGPoint(x: point.x - text.frame.minX, y: point.y - text.frame.minY)
        if text.layout.formattedDate(at: local) != nil || text.link(at: local) != nil { return .pointingHand }
        return text.selectable ? .iBeam : .arrow
    }

    static func link(at point: CGPoint, over texts: [HoverText]) -> HoverLink? {
        guard let text = texts.last(where: { $0.contains(point) }) else { return nil }
        let local = CGPoint(x: point.x - text.frame.minX, y: point.y - text.frame.minY)
        guard text.layout.formattedDate(at: local) == nil, let link = text.link(at: local) else { return nil }
        return HoverLink(value: link.0, range: link.2, layout: text.layout)
    }

    static func linkTips(_ layout: ChatDrawnSelectableText, origin: CGPoint) -> [PlacedTip] {
        layout.toolTipRects.map { PlacedTip(rect: $0.offsetBy(dx: origin.x, dy: origin.y), tip: .link(origin: origin)) }
    }

    static func linkTooltip(_ layout: ChatDrawnSelectableText, at point: CGPoint) -> String? {
        guard let link = layout.link(at: point), let resolved = layout.interactions.resolveLink(link.0)?.removingPercentEncoding else { return nil }
        return resolved.prefixWithDots(70)
    }

    override init() {
        hostsAllRows = Self.assistiveTechnologyRunning
        super.init()
        let workspace = NSWorkspace.shared
        observations = [
            workspace.observe(\.isVoiceOverEnabled) { [weak self] _, _ in
                DispatchQueue.main.async { self?.refreshAssistiveTechnology() }
            },
            workspace.observe(\.isSwitchControlEnabled) { [weak self] _, _ in
                DispatchQueue.main.async { self?.refreshAssistiveTechnology() }
            }
        ]
    }

    deinit {
        timer?.invalidate()
        observations.forEach { $0.invalidate() }
        if let tooltip, let host = tooltipHost { tooltip.tags.forEach(host.removeToolTip) }
        longHover?.cancel()
    }

    private(set) var flightHosts: [Int: Int] = [:]

    func hosts(_ key: Int) -> Bool {
        if flightHosts[key] != nil { return true }
        guard native == nil else { return false }
        return hostsAllRows || promotions.contains(key)
    }

    func holdForFlight(_ key: Int) {
        flightHosts[key, default: 0] += 1
    }

    @discardableResult
    func releaseFlight(_ key: Int) -> Bool {
        guard let count = flightHosts[key] else { return false }
        if count > 1 {
            flightHosts[key] = count - 1
            return false
        }
        flightHosts[key] = nil
        return true
    }

    @discardableResult
    func hold(_ keys: [Int], _ reason: ChatLoomDrawnRowPromotions.Reason) -> [Int] {
        guard !keys.isEmpty else { return [] }
        let added = promotions.hold(keys, reason, now: CFAbsoluteTimeGetCurrent(), doubleClick: NSEvent.doubleClickInterval)
        scheduleExpiry()
        return added
    }

    private func scheduleExpiry() {
        guard timer == nil, !promotions.isEmpty else { return }
        let timer = Foundation.Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.expire()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func expire() {
        let released = promotions.expire(now: CFAbsoluteTimeGetCurrent(), buttonsPressed: NSEvent.pressedMouseButtons != 0) { [weak self] key in
            self?.probe?(key)
        }
        if promotions.isEmpty {
            timer?.invalidate()
            timer = nil
        }
        if !released.isEmpty {
            self.released?(released)
        }
    }

    private func refreshAssistiveTechnology() {
        let running = Self.assistiveTechnologyRunning
        guard running != hostsAllRows else { return }
        hostsAllRows = running
        if let native {
            native.refresh(animated: false)
            return
        }
        assistiveTechnologyChanged?()
    }

    func hover(key: Int?, tips: [PlacedTip], in host: NSView) {
        let tips = tips.filter { !$0.rect.isEmpty && !$0.rect.isNull && !$0.rect.isInfinite }
        guard let key, !tips.isEmpty else {
            removeTooltip()
            return
        }
        if let tooltip, tooltip.key == key, tooltip.tips == tips, tooltipHost === host { return }
        removeTooltip()
        tooltipHost = host
        tooltip = (key, tips, tips.map { host.addToolTip($0.rect, owner: self, userData: nil) })
    }

    func removeTooltip() {
        if let tooltip, let host = tooltipHost {
            tooltip.tags.forEach(host.removeToolTip)
        }
        tooltip = nil
        tooltipHost = nil
    }

    func hoverLink(key: Int, link: HoverLink?, in view: NSView) {
        guard let link, link.layout.interactions.longHoverOnLink != nil else {
            cancelLongHover()
            return
        }
        if let current = longHover, current.key == key, current.layout === link.layout,
           current.range == link.range || current.sameLink(link.value) { return }
        cancelLongHover()
        let state = LongHover(key: key, range: link.range, layout: link.layout)
        longHover = state
        let value = link.value
        let timer = SwiftSignalKit.Timer(timeout: 1.0, repeat: false, completion: { [weak self, weak state, weak view] in
            guard let self, let state, self.longHover === state else { return }
            state.timer = nil
            guard let view, view.window != nil, let layout = state.layout, state.matches(layout),
                  self.linkIsCurrent?(state.key, layout) ?? true, !contextMenuOnScreen() else {
                self.cancelLongHover()
                return
            }
            let disposable = layout.interactions.longHoverOnLink?(value, view)
            guard self.longHover === state else {
                disposable?.dispose()
                return
            }
            state.preview = disposable
        }, queue: .mainQueue())
        state.timer = timer
        timer.start()
    }

    func cancelLongHover() {
        let state = longHover
        longHover = nil
        state?.cancel()
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard let tooltip, view === tooltipHost, let index = tooltip.tags.firstIndex(of: tag) else { return "" }
        switch tooltip.tips[index].tip {
        case .date:
            return tooltipText?(tooltip.key) ?? ""
        case let .text(text):
            return text
        case let .link(origin):
            return linkTooltipText?(tooltip.key, CGPoint(x: point.x - origin.x, y: point.y - origin.y)) ?? ""
        }
    }
}
