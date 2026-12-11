import Cocoa
import HostedRows
import TGUIKit
import LoomUI
import InputDataUI
import ChatHistoryModel
import TelegramContext
import TelegramTheme

public final class ChatEventLogHistory {
    public let view: NSView
    public var nearTop: (() -> Void)?
    private let host: ChatLoomHistoryListHost
    private let interaction: ChatInteraction
    private var current: [(id: AnyHashable, row: LoomChatRows.Row, item: HostedRowItem)] = []
    private var presentation: TelegramPresentationTheme?
    private let compact: Bool
    private let selection: ChatSelectText
    private weak var handledWindow: Window?
    private var awaitsSize: Bool
    private var pending: (rows: [LoomChatRows.Row], invalidate: Bool)?
    private var scrollsOnNextUpdate = false

    public static func isEnabled(for interaction: ChatInteraction) -> Bool {
        ChatLoomHistoryListHost.isEnabled(for: interaction)
    }

    public init?(context: any AccountContextProtocol, interaction: ChatInteraction, environment: LoomUIEnvironment? = nil, frame: NSRect? = nil, insets: NSEdgeInsets = NSEdgeInsets(), compact: Bool = true) {
        let model = ChatLoomHistoryModel()
        if let frame { model.container.frame = frame }
        guard let host = ChatLoomHistoryListHost(model: model, context: context, environment: environment, bubbleShape: .direct,
                                                 drawnOptions: .init(showsHostedBackdrops: true)) else { return nil }
        self.host = host
        self.interaction = interaction
        self.compact = compact
        self.view = model.container
        self.selection = ChatSelectText(source: host)
        self.awaitsSize = frame == nil
        model.container.layer?.masksToBounds = true
        model.contentInsets = insets
        model.container.onFrameSize = { [weak self] size in
            self?.sizeChanged(size)
        }
        model.container.onWindowChange = { [weak self] window in
            self?.windowChanged(window)
        }
        interaction.getGradientOffsetRect = { [weak model] in
            guard let model else { return .zero }
            let clip = model.clipBounds
            return CGRect(origin: NSPoint(x: clip.minX, y: clip.maxY), size: model.container.frame.size)
        }
        model.onScroll = { [weak self] in
            guard let self, let scroll = self.host.list.scrollElement, scroll.scrollOffset.y < 40 else { return }
            self.nearTop?()
        }
    }

    deinit {
        if let handledWindow {
            selection.removeHandlers(for: handledWindow)
        }
    }

    private func sizeChanged(_ size: NSSize) {
        guard awaitsSize, size.width > 1, size.height > 1 else { return }
        DispatchQueue.main.async { [weak self] in
            self?.applyPending()
        }
    }

    private func applyPending() {
        guard awaitsSize else { return }
        awaitsSize = false
        guard let pending else { return }
        self.pending = nil
        update(pending.rows, invalidate: pending.invalidate)
    }

    private func windowChanged(_ window: NSWindow?) {
        if let handledWindow, handledWindow !== window {
            selection.removeHandlers(for: handledWindow)
            self.handledWindow = nil
        }
        if handledWindow == nil, let window = window as? Window {
            selection.initializeHandlers(for: window, chatInteraction: interaction)
            handledWindow = window
        }
    }

    public static func makeItem(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, compact: Bool) -> HostedRowItem {
        let item = (compact ? compactItem(size, entry: entry, interaction: interaction, presentation: presentation) : nil)
            ?? ChatLoomHistoryItems.item(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: nil)
        _ = item.makeSize(size.width)
        item.premeasuredWidth = size.width
        return item
    }

    static func compactItem(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> HostedRowItem? {
        if let item = ChatCompactGroupedAudioItem.make(size, entry: entry, interaction: interaction, presentation: presentation) { return item }
        if let item = ChatCompactMediaAudioItem.make(size, entry: entry, interaction: interaction, presentation: presentation) { return item }
        if let item = ChatCompactStickerItem.make(size, entry: entry, interaction: interaction, presentation: presentation) { return item }
        if let item = ChatCompactLocationItem.make(size, entry: entry, interaction: interaction, presentation: presentation) { return item }
        if let item = ChatCompactMediaItem.make(size, entry: entry, interaction: interaction, presentation: presentation) { return item }
        if let item = ChatCompactAttachmentItem.make(size, entry: entry, interaction: interaction, presentation: presentation) { return item }
        if let item = ChatCompactTextItem(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: nil) { return item }
        return ChatCompactCardItem.make(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: nil)
    }

    private func makeItem(_ row: LoomChatRows.Row, size: NSSize) -> HostedRowItem {
        switch row {
        case let .message(entry, _, _):
            return ChatEventLogHistory.makeItem(size, entry: entry, interaction: interaction, presentation: entry.additionalData.chatTheme ?? theme, compact: compact)
        case let .item(_, _, make):
            let item = make(size)
            _ = item.makeSize(size.width)
            return item
        }
    }

    public func update(_ rows: [LoomChatRows.Row], invalidate: Bool = false) {
        if awaitsSize {
            pending = (rows, invalidate || pending?.invalidate == true)
            return
        }
        if presentation !== theme {
            presentation = theme
            host.list.updateTheme(theme)
        }
        let size = NSMakeSize(max(1, view.frame.width), view.frame.height)
        let list = Array(rows.reversed())
        var target: [AnyHashable: Int] = [:]
        for (index, row) in list.enumerated() { target[row.stableId] = index }
        var kept: [AnyHashable: HostedRowItem] = [:]
        var deleted: [Int] = []
        var last = -1
        for (index, old) in current.enumerated() {
            if !invalidate, let position = target[old.id], position > last, old.row.matches(list[position]) {
                kept[old.id] = old.item
                last = position
            } else {
                deleted.append(index)
            }
        }
        var inserted: [(Int, HostedRowItem)] = []
        var next: [(id: AnyHashable, row: LoomChatRows.Row, item: HostedRowItem)] = []
        for (index, row) in list.enumerated() {
            let id = row.stableId
            if let item = kept[id] {
                next.append((id, row, item))
            } else {
                let item = makeItem(row, size: size)
                inserted.append((index, item))
                next.append((id, row, item))
            }
        }
        let first = current.isEmpty
        let scrollsDown = first || scrollsOnNextUpdate
        scrollsOnNextUpdate = false
        current = next
        guard !deleted.isEmpty || !inserted.isEmpty else {
            if scrollsDown && !first { scrollToLatest() }
            return
        }
        host.model.merge(with: ChatHistoryTransition(deleted: deleted, inserted: inserted, updated: [], animated: !first, state: scrollsDown ? .down(false) : .none(nil)))
    }

    public func scrollToLatestOnNextUpdate() {
        scrollsOnNextUpdate = true
    }

    private func scrollToLatest() {
        host.model.scroll(to: .down(false))
    }

    public var isReady: Bool {
        let states = current.filter { Self.isCompact($0.item) }.map { host.list.isDrawn($0.item) }
        return !states.contains(false) && (states.isEmpty || states.contains(true))
    }

    static func isCompact(_ item: HostedRowItem) -> Bool {
        item is ChatHistoryMessageRow || item is ChatCompactEventLogServiceItem
    }

    public var items: [HostedRowItem] {
        current.map(\.item)
    }

    public var compactCount: Int {
        current.filter { Self.isCompact($0.item) }.count
    }
}
