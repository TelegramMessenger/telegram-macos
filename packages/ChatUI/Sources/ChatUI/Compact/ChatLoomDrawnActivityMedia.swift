import Colors
import Foundation; import PlatformServices; import TelegramTheme
import HostedRows
import InputDataUI
import LoomUI
import TelegramCore
import SwiftSignalKit

enum ChatLoomDrawnActivityMedia {
    static func control(token: String, item: @escaping () -> HostedRowItem?, size: CGSize) -> LoomNativeControl? {
        guard token == "activity.blackHole", item() is ChatCompactActivityItem else { return nil }
        return ChatLoomDrawnActivityBlackHole(item: item, size: size)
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
