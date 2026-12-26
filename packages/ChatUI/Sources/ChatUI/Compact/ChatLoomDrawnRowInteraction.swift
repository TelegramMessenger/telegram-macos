import LoomUI
import LoomCore; import Foundation
import PlatformServices
import InputDataUI
import InputView
import SwiftSignalKit

final class ChatLoomDrawnRowInteraction {
    struct HoverText {
        let frame: CGRect
        let layout: ChatDrawnSelectableText
        let selectable: Bool
        var richText: ChatLoomDrawnRichTextHost.Entry?
        var clip: CGRect?
        var rightToLeft = false
        var hitFrame: CGRect?

        func inner(_ point: CGPoint) -> CGPoint {
            CGPoint(x: rightToLeft ? frame.maxX - point.x : point.x - frame.minX, y: point.y - frame.minY)
        }

        func inner(_ rect: CGRect) -> CGRect {
            CGRect(x: rightToLeft ? frame.maxX - rect.maxX : rect.minX - frame.minX, y: rect.minY - frame.minY, width: rect.width, height: rect.height)
        }

        func outer(_ rect: CGRect) -> CGRect {
            CGRect(x: rightToLeft ? frame.maxX - rect.maxX : frame.minX + rect.minX, y: frame.minY + rect.minY, width: rect.width, height: rect.height)
        }

        func contains(_ point: CGPoint) -> Bool {
            guard (hitFrame ?? frame).contains(point), clip?.contains(point) ?? true else { return false }
            guard let richText else { return true }
            let local = inner(point)
            if richText.excludedRects.contains(where: { $0.contains(local) }) { return false }
            guard !selectable else { return true }
            return richText.link(at: local) != nil
        }

        func link(at point: CGPoint) -> (Any, LinkType, NSRange, CGRect)? {
            guard let richText else { return layout.link(at: point) }
            guard let (link, range, rect) = richText.link(at: point) else { return nil }
            let visible = clip.map { rect.intersection(inner($0)) } ?? rect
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
        let text: ChatTextValue
        weak var layout: ChatDrawnSelectableText?
        var timer: SwiftSignalKit.Timer?
        var preview: Disposable?

        init(key: Int, range: NSRange, layout: ChatDrawnSelectableText) {
            self.key = key
            self.range = range
            self.text = layout.value
            self.layout = layout
        }

        func matches(_ layout: ChatDrawnSelectableText) -> Bool {
            (text.string as NSString).isEqual(to: layout.value.string)
        }

        func sameLink(_ link: Any) -> Bool {
            guard range.location != NSNotFound, let previous = text.link(at: range.location)?.value else { return false }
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

    var native: ChatLoomDrawnRowNative?
    var tooltipText: ((Int) -> String?)?
    var linkIsCurrent: ((Int, ChatDrawnSelectableText) -> Bool)?

    private(set) var hostsAllRows: Bool
    private var assistiveTechnologyObservation: PlatformObservation?
    private(set) var tooltip: (key: Int, tips: [CGRect], shown: AnyObject)?
    private weak var tooltipHost: LoomView?
    private var longHover: LongHover?

    static var assistiveTechnologyRunning: Bool {
        Platform.current.accessibility.voiceOverEnabled || Platform.current.accessibility.switchControlEnabled
    }

    static func cursor(at point: CGPoint, over texts: [HoverText]) -> PlatformCursorShape {
        guard let text = texts.last(where: { $0.contains(point) }) else { return .arrow }
        let local = text.inner(point)
        if text.layout.formattedDate(at: local) != nil || text.link(at: local) != nil { return .pointingHand }
        return text.selectable ? .iBeam : .arrow
    }

    static func link(at point: CGPoint, over texts: [HoverText]) -> HoverLink? {
        guard let text = texts.last(where: { $0.contains(point) }) else { return nil }
        let local = text.inner(point)
        guard text.layout.formattedDate(at: local) == nil, let link = text.link(at: local) else { return nil }
        return HoverLink(value: link.0, range: link.2, layout: text.layout)
    }

    init() {
        hostsAllRows = Self.assistiveTechnologyRunning
        assistiveTechnologyObservation = Platform.current.accessibility.observeAssistiveTechnology { [weak self] in
            DispatchQueue.main.async { self?.refreshAssistiveTechnology() }
        }
    }

    deinit {
        assistiveTechnologyObservation?.cancel()
        longHover?.cancel()
    }

    private func refreshAssistiveTechnology() {
        let running = Self.assistiveTechnologyRunning
        guard running != hostsAllRows else { return }
        hostsAllRows = running
        native?.refresh(animated: false)
    }

    func hover(key: Int?, tips: [CGRect], in host: LoomView) {
        let tips = tips.filter { !$0.isEmpty && !$0.isNull && !$0.isInfinite }
        guard let key, !tips.isEmpty else {
            removeTooltip()
            return
        }
        if let tooltip, tooltip.key == key, tooltip.tips == tips, tooltipHost === host { return }
        tooltip = nil
        tooltip = (key, tips, Hosts.current.tooltip(tips, in: host) { [weak self] in self?.tooltipText?(key) ?? "" })
        tooltipHost = host
    }

    func removeTooltip() {
        tooltip = nil
    }

    func hoverLink(key: Int, link: HoverLink?, in view: LoomView) {
        guard let link, link.layout.interactions.longHoverOnLink != nil else { return cancelLongHover() }
        if let current = longHover, current.key == key, current.layout?.isSameText(as: link.layout) == true,
           current.range == link.range || current.sameLink(link.value) { return }
        cancelLongHover()
        let state = LongHover(key: key, range: link.range, layout: link.layout)
        longHover = state
        let value = link.value
        let timer = SwiftSignalKit.Timer(timeout: 1.0, repeat: false, completion: { [weak self, weak state, weak view] in
            guard let self, let state, self.longHover === state else { return }
            state.timer = nil
            guard let view, view.window != nil, let layout = state.layout, state.matches(layout),
                  self.linkIsCurrent?(state.key, layout) ?? true, !LoomMenuPresenter.isShown else {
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
}
