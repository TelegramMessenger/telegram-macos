import Cocoa; import TelegramTheme
import ChatDrawnRows
import HostedRows
import InputDataUI
import LoomCore
import LoomUI
import NeuralActivityViews
import Postbox
import SwiftSignalKit

public enum ChatLoomDrawnActivityMedia {
    public static func layer(token: String, item: @escaping () -> HostedRowItem?) -> LoomHostedLayer? {
        guard token == "activity.spinner", item() is ChatCompactActivityItem else { return nil }
        return ChatLoomDrawnActivitySpinner(item: item)
    }

    public static func control(token: String, item: @escaping () -> HostedRowItem?, size: CGSize) -> LoomNativeControl? {
        guard token == "activity.blackHole", item() is ChatCompactActivityItem else { return nil }
        return ChatLoomDrawnActivityBlackHole(item: item, size: size)
    }

    fileprivate static func mount(_ part: ChatLoomDrawnActivityMotion.Part, id: MessageId, layer: @autoclosure () -> CALayer?, fadeIn: Double) {
        ChatLoomDrawnActivityMotion.add(part, id)
        guard ChatLoomDrawnActivityMotion.consumeFade(part, id) else { return }
        LoomHostMotion.host.play("fade", [.double(0), .double(1), .double(fadeIn)], [.play("fade", on: layer())])
    }
}

private final class ChatLoomDrawnActivitySpinner: LoomHostedLayer {
    let layer = CALayer()
    let playsMedia = true
    let playbackVisibleAncestorID: String? = "activity-spinner"

    private let item: () -> HostedRowItem?
    private weak var host: NSView?
    private var spinner: ChatNeuralActivitySurface?
    private var morphing: ChatNeuralActivitySurface?
    private var id: MessageId?
    private var playable = false

    init(item: @escaping () -> HostedRowItem?) {
        self.item = item
    }

    deinit {
        if let id { ChatLoomDrawnActivityMotion.remove(.spinner, id) }
    }

    func hosted(in view: NSView?) {
        host = view
        updatePlayback()
    }

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        updatePlayback()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard let item = item() as? ChatCompactActivityItem else { return }
        let id = item.message.id
        if let previous = self.id, previous != id {
            spinner?.layer.removeFromSuperlayer()
            spinner = nil
            morphing?.layer.removeFromSuperlayer()
            morphing = nil
            ChatLoomDrawnActivityMotion.remove(.spinner, previous)
        }
        self.id = id
        if item.activity.state == .running {
            let spinner = self.spinner ?? make(id)
            let frame = CGRect(origin: .zero, size: size)
            if spinner.layer.frame != frame { spinner.layer.frame = frame }
            spinner.update(size: size, scale: scale, color: item.presentation.colors.text, space: space)
        } else if let spinner {
            self.spinner = nil
            finish(spinner, item: item, id: id)
        }
    }

    private func make(_ id: MessageId) -> ChatNeuralActivitySurface {
        let side = ChatActivityMetrics.iconSize + ChatActivityMetrics.spinnerOverflow * 2
        let surface = ChatNeuralActivitySurface(cloudSide: side)
        layer.addSublayer(surface.layer)
        spinner = surface
        updatePlayback()
        ChatLoomDrawnActivityMedia.mount(.spinner, id: id, layer: surface.layer, fadeIn: 0.2)
        return surface
    }

    private func updatePlayback() {
        spinner?.setPlaying(playable, in: host?.window)
        morphing?.setPlaying(playable, in: host?.window)
    }

    private func finish(_ surface: ChatNeuralActivitySurface, item: ChatCompactActivityItem, id: MessageId) {
        let symbol = ChatLoomDrawnCard.activityBadgeSymbol(item.activity.state)
        guard host?.window != nil, !ChatCompactActivityItem.reducesMotion,
              let mark = ChatCompactRowsHooks.shared.symbolImage(symbol, item.presentation.colors.background, 9, .bold) else {
            surface.layer.removeFromSuperlayer()
            if morphing == nil { ChatLoomDrawnActivityMotion.remove(.spinner, id) }
            return
        }
        morphing?.layer.removeFromSuperlayer()
        morphing = surface
        surface.morph(radius: ChatActivityMetrics.iconSize / 2, mark: mark, markSize: mark.backingSize) { [weak self, weak surface] in
            guard let self, let surface, self.morphing === surface else { return }
            surface.layer.removeFromSuperlayer()
            self.morphing = nil
            if self.spinner == nil { ChatLoomDrawnActivityMotion.remove(.spinner, id) }
        }
    }
}

private final class ChatLoomDrawnActivityBlackHole: LoomNativeControl {
    private static let document = try? LoomScreenSource.bundled(id: "chat.activity.black-hole", bundle: .module).bundledDocument()
    private static let planner = document.map { LoomRuntime(document: $0, trust: .app) }

    private let currentItem: () -> HostedRowItem?
    private let hole: ChatBlackHoleEffect
    private let clock = MetaDisposable()
    private weak var item: ChatCompactActivityItem?
    private var id: MessageId?
    private var shown: ObjectIdentifier?
    private var shownSize = CGSize.zero
    private var mounted = false
    private var generation = 0

    var view: NSView { hole.view }

    init?(item: @escaping () -> HostedRowItem?, size: CGSize) {
        guard let document = Self.document,
              let hole = ChatBlackHoleEffect(frame: CGRect(origin: .zero, size: size), document: document) else { return nil }
        self.currentItem = item
        self.hole = hole
    }

    deinit {
        clock.dispose()
        if let id {
            ChatLoomDrawnActivityMotion.remove(.bang, id)
            ChatLoomDrawnActivityMotion.remove(.blackHole, id)
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let item = currentItem() as? ChatCompactActivityItem else { return }
        let size = element.frame.size
        let identity = ObjectIdentifier(item)
        guard shown != identity || shownSize != size else { return }
        shown = identity
        shownSize = size

        let id = item.message.id
        if let previous = self.id, previous != id { removeHole(previous) }
        self.item = item
        self.id = id
        let activity = item.activity
        let colors = item.presentation.colors
        guard let planner = Self.planner else { return }
        planner.handle("activity", [
            .bool(activity.compaction != nil), .bool(activity.state == .running), .bool(activity.state == .done),
            .bool(view.window != nil), .bool(mounted && hole.isRunning)
        ])
        let action = planner.value(of: "action")?.asString
        let now = Int32(Date().timeIntervalSince1970)
        switch action {
        case "start", "update":
            if action == "start" {
                removeHole(id)
                mounted = true
                ChatLoomDrawnActivityMedia.mount(.blackHole, id: id, layer: view.layer, fadeIn: hole.fadeIn)
            }
            let metrics = ChatLoomDrawnActivityHeader(item, now: now)
            let facts = Value.record([
                "bleed": .double(ChatActivityMetrics.blackHoleBleed), "icon": .double(ChatActivityMetrics.iconSize),
                "inset": .double(ChatActivityMetrics.textInset), "header": .double(metrics.header),
                "headline": .double(metrics.headline.height), "subtitle": .double(metrics.subtitleSize.height),
                "width": .double(item.contentSize.width), "buttons": .double(item.buttonsWidth)
            ])
            if view.frame.size != size { view.setFrameSize(size) }
            hole.view.theme = LoomTheme(colors: ["text": colors.text.cgColor, "clear": NSColor.clear.cgColor], isDark: colors.isDark)
            hole.configure(facts, headline: activity.headline, subtitle: item.subtitle(now: now),
                           font: .medium(.text), subtitleFont: .normal(.short), color: colors.text, subtitleColor: colors.grayText)
            hole.setRunning(true)
            clock.set(ChatLoomDrawnActivityClock.ticks().start(next: { [weak self] now in
                guard let self, let item = self.item else { return }
                self.hole.updateSubtitle(item.subtitle(now: now))
            }))
        case "finish":
            clock.set(nil)
            ChatLoomDrawnActivityMotion.add(.bang, id)
            hole.onFinished = { [weak self] in self?.finished(id) }
            hole.finish(headline: activity.headline, subtitle: item.subtitle(now: now), font: .medium(.text), subtitleFont: .normal(.short), color: colors.text, subtitleColor: colors.grayText)
        case "remove":
            removeHole(id)
        default:
            break
        }
    }

    private func finished(_ id: MessageId) {
        if let item { ChatLoomDrawnActivityMotion.concealAfterBang(item) }
        ChatLoomDrawnActivityMotion.remove(.bang, id)
        let generation = self.generation
        LoomHostMotion.host.play("fade", [.double(1), .double(0), .double(hole.fadeOut)], [.hold("fade", on: view.layer)]) { [weak self] in
            guard let self, self.generation == generation else { return }
            self.removeHole(id)
        }
    }

    private func removeHole(_ id: MessageId) {
        guard mounted else { return }
        mounted = false
        generation += 1
        clock.set(nil)
        if let item { ChatLoomDrawnActivityMotion.concealAfterBang(item) }
        hole.resetPresentation()
        LoomHostMotion.stop(on: view.layer)
        ChatLoomDrawnActivityMotion.remove(.bang, id)
        ChatLoomDrawnActivityMotion.remove(.blackHole, id)
    }
}
