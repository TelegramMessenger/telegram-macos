import Colors
import Foundation; import PlatformServices; import TelegramTheme
import HostedRows
import InputDataUI
import LoomCore
import LoomUI
import NeuralActivityViews
import TelegramCore
import SwiftSignalKit

enum ChatLoomDrawnActivityMedia {
    static func layer(token: String, item: @escaping () -> HostedRowItem?) -> LoomHostedLayer? {
        guard token == "activity.spinner", item() is ChatCompactActivityItem else { return nil }
        return ChatLoomDrawnActivitySpinner(item: item)
    }

    static func control(token: String, item: @escaping () -> HostedRowItem?, size: CGSize) -> LoomNativeControl? {
        guard token == "activity.blackHole", item() is ChatCompactActivityItem else { return nil }
        return ChatLoomDrawnActivityBlackHole(item: item, size: size)
    }

    fileprivate static func mount(_ part: ChatLoomDrawnActivityMotion.Part, id: EngineMessage.Id) -> Bool {
        ChatLoomDrawnActivityMotion.add(part, id)
        return ChatLoomDrawnActivityMotion.consumeFade(part, id)
    }
}

private final class ChatLoomDrawnActivitySpinner: LoomSlotArtwork {
    private let item: () -> HostedRowItem?
    private var spinner: ChatNeuralActivitySurface?
    private var morphing: ChatNeuralActivitySurface?
    private var id: EngineMessage.Id?

    init(item: @escaping () -> HostedRowItem?) {
        self.item = item
        super.init(visibleAncestor: "activity-spinner")
    }

    deinit {
        if let id { ChatLoomDrawnActivityMotion.remove(.spinner, id) }
    }

    override func hostChanged() { updatePlayback() }
    override func playbackChanged() { updatePlayback() }

    override func arrangeSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, theme: LoomTheme) {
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
            spinner.update(size: size, scale: scale, tint: item.presentation.colors.text.cgColor, space: colorSpace)
        } else if let spinner {
            self.spinner = nil
            finish(spinner, item: item, id: id)
        }
    }

    private func make(_ id: EngineMessage.Id) -> ChatNeuralActivitySurface {
        let side = ChatActivityMetrics.iconSize + ChatActivityMetrics.spinnerOverflow * 2
        let surface = ChatNeuralActivitySurface(cloudSide: side)
        layer.addSublayer(surface.layer)
        spinner = surface
        updatePlayback()
        if ChatLoomDrawnActivityMedia.mount(.spinner, id: id) {
            LoomHostMotion.host.play("fade", [.double(0), .double(1), .double(0.2)], [.play("fade", on: surface.layer)])
        }
        return surface
    }

    private func updatePlayback() {
        spinner?.setPlaying(isPlayable, in: host?.window)
        morphing?.setPlaying(isPlayable, in: host?.window)
    }

    private func finish(_ surface: ChatNeuralActivitySurface, item: ChatCompactActivityItem, id: EngineMessage.Id) {
        let symbol = ChatLoomDrawnCard.activityBadgeSymbol(item.activity.state)
        guard host?.window != nil, !ChatCompactActivityItem.reducesMotion,
              let mark = Hosts.current.symbol(symbol, color: item.presentation.colors.background, size: 9, weight: .bold) else {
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

private final class ChatLoomDrawnActivityBlackHole: LoomSlotView {
    private static let document = try? LoomScreenSource.bundled(id: "chat.activity.black-hole", bundle: .module).bundledDocument()

    private let currentItem: () -> HostedRowItem?
    private let hole: LoomView
    private let clock = MetaDisposable()
    private var parts = Set<ChatLoomDrawnActivityMotion.Part>()
    private weak var item: ChatCompactActivityItem?
    private var id: EngineMessage.Id?
    private var shown: ObjectIdentifier?
    private var shownSize = CGSize.zero

    init?(item: @escaping () -> HostedRowItem?, size: CGSize) {
        guard let document = Self.document else { return nil }
        #if canImport(Metal) && !LOOM_PORTABLE
        LoomShaders.register(bundle: .module)
        #endif
        currentItem = item
        hole = LoomView(document: document, frame: CGRect(origin: .zero, size: size), trust: .app, rendersInitially: false)
        super.init(hole)
        hole.passesThroughUnpainted = true
        hole.onEmit = { [weak self] _, arguments in
            guard case let .list(names)? = arguments.first else { return }
            self?.show(Set(names.compactMap { ["blackHole": .blackHole, "bang": .bang][$0.asString ?? ""] }))
        }
    }

    deinit {
        clock.dispose()
        if let id { parts.forEach { ChatLoomDrawnActivityMotion.remove($0, id) } }
    }

    override func updateSlot(_ slot: any LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        guard let item = currentItem() as? ChatCompactActivityItem else { return }
        let size = slot.frame.size
        guard shown != ObjectIdentifier(item) || shownSize != size else { return }
        (shown, shownSize) = (ObjectIdentifier(item), size)
        if id != item.message.id { hole.handle("remove") }
        self.item = item
        id = item.message.id
        let now = Int32(Date().timeIntervalSince1970), metrics = ChatLoomDrawnActivityHeader(item, now: now), colors = item.presentation.colors
        if hole.frame.size != size { hole.setFrameSize(size) }
        hole.theme = LoomTheme(colors: ["text": colors.text.cgColor, "secondary": colors.grayText.cgColor], isDark: colors.isDark)
        hole.handle("activity", [.record([
            "compaction": .bool(item.activity.compaction != nil), "running": .bool(item.activity.state == .running),
            "done": .bool(item.activity.state == .done), "visible": .bool(hole.window != nil),
            "headline": .string(item.activity.headline), "subtitle": .string(item.subtitle(now: now)),
            "bleed": .double(ChatActivityMetrics.blackHoleBleed), "icon": .double(ChatActivityMetrics.iconSize),
            "inset": .double(ChatActivityMetrics.textInset), "header": .double(metrics.header),
            "headlineHeight": .double(metrics.headline.height), "subtitleHeight": .double(metrics.subtitleSize.height),
            "width": .double(item.contentSize.width), "buttons": .double(item.buttonsWidth)
        ])])
        clock.set(item.activity.state != .running ? nil : ChatLoomDrawnActivityClock.ticks().start(next: { [weak self] now in
            guard let self, let item = self.item else { return }
            self.hole.handle("subtitle", [.string(item.subtitle(now: now))])
        }))
    }

    private func show(_ next: Set<ChatLoomDrawnActivityMotion.Part>) {
        guard let id else { return }
        let removed = parts.subtracting(next)
        next.subtracting(parts).forEach { ChatLoomDrawnActivityMotion.add($0, id) }
        if !parts.contains(.blackHole), next.contains(.blackHole), ChatLoomDrawnActivityMotion.consumeFade(.blackHole, id) { hole.handle("fadeIn") }
        parts = next
        if !removed.isEmpty, let item { ChatLoomDrawnActivityMotion.concealAfterBang(item) }
        removed.forEach { ChatLoomDrawnActivityMotion.remove($0, id) }
    }
}
