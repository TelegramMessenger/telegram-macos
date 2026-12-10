import Cocoa
import DateUtils
import HTMLBubbles
import InAppSettings
import InlineMediaGrid
import LockdownMode
import TelegramMediaUtils
import InlineStickerLayer
import InputView
import InputDataUI
import LocalAnimations
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import MessageTextUtils
import MessageUtils
import Postbox
import ShortPeerRow
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import ChatHistoryModel

struct InputContextLoomRows {
    let value: Value
    let kind: String
    let entries: [String: InputContextEntry]
    let peers: [Peer]
    let emojis: [String: TextInputTextCustomEmojiAttribute]
    let widgetIds: Set<String>
    let paginationBoundary: CGFloat?

    init(value: Value, kind: String, entries: [String: InputContextEntry], peers: [Peer], heights: [CGFloat],
         emojis: [String: TextInputTextCustomEmojiAttribute] = [:], widgetIds: Set<String> = []) {
        self.value = value
        self.kind = kind
        self.entries = entries
        self.peers = peers
        self.emojis = emojis
        self.widgetIds = widgetIds
        paginationBoundary = heights.isEmpty ? nil : heights.dropLast(heights.count / 6 + 1).reduce(0, +)
    }
}

final class InputContextLoomWidgetHeights {
    private let heights = Atomic(value: [String: CGFloat]())

    static func key(_ collection: ChatContextResultCollection, _ result: ChatContextResult) -> String {
        String(collection.botId.toInt64()) + ":" + String(result.queryId) + ":" + result.id
    }

    func height(_ key: String) -> CGFloat? {
        heights.with { $0[key] }
    }

    func set(_ height: CGFloat, for key: String) {
        _ = heights.modify {
            var updated = $0
            updated[key] = height
            return updated
        }
    }

    func clear() {
        _ = heights.swap([:])
    }
}

final class InputContextLoomSession {
    private enum Placement {
        case updating(from: CGFloat)
        case clearing
    }

    weak var view: LoomView?
    var onScroll: (() -> Void)?
    var onWidgetHeight: ((String, CGFloat, CGFloat, CGFloat, CGFloat) -> Void)?
    private let cells = NSMapTable<NSString, NSView>.strongToWeakObjects()
    private let widgetHeights: InputContextLoomWidgetHeights
    private weak var chatInteraction: ChatInteraction?
    private weak var controller: InputContextViewController?
    private let onSearchMessageSelected: (Message) -> Void
    private var entries: [String: InputContextEntry] = [:]
    private var widgetIds: Set<String> = []
    private var loadMore: (() -> Void)?
    private var placement: Placement?
    private var paginationBoundary: CGFloat?
    private var lastOffset: CGFloat = 0
    private var lastPaginationRect: NSRect?
    private var lastLoadTime: TimeInterval?

    init(chatInteraction: ChatInteraction?, widgetHeights: InputContextLoomWidgetHeights = InputContextLoomWidgetHeights(),
         onSearchMessageSelected: @escaping (Message) -> Void) {
        self.chatInteraction = chatInteraction
        self.widgetHeights = widgetHeights
        self.onSearchMessageSelected = onSearchMessageSelected
    }

    func connect(to controller: InputContextViewController) {
        self.controller = controller
    }

    var stickerSuggestionsAnimateInLiteMode: Bool { controller?.isHostedByChatComposer == true }

    func prepare(_ rows: InputContextLoomRows, result: ChatPresentationInputQueryResult?, loadInlinePage: (() -> Void)? = nil, inlinePage: Bool = false) -> Bool {
        placement = .updating(from: view?.firstScroll()?.scrollOffset.y ?? lastOffset)
        let pendingTop = !inlinePage && !rows.entries.keys.contains { entries[$0] != nil }
        if pendingTop {
            lastPaginationRect = nil
            lastLoadTime = nil
        }
        entries = rows.entries
        widgetIds = rows.widgetIds
        paginationBoundary = rows.paginationBoundary
        if case let .searchMessages(messages, _, _) = result {
            let state = messages.1
            let request = messages.2
            loadMore = { request(state) }
        } else {
            loadMore = loadInlinePage
        }
        return pendingTop
    }

    func finishPlacement() {
        guard let placement else { return }
        lastOffset = view?.firstScroll()?.scrollOffset.y ?? lastOffset
        self.placement = nil
        if case let .updating(previousOffset) = placement, previousOffset != lastOffset {
            onScroll?()
        }
    }

    func clear() {
        placement = .clearing
        entries.removeAll()
        widgetIds.removeAll()
        widgetHeights.clear()
        cells.removeAllObjects()
        loadMore = nil
        paginationBoundary = nil
        lastPaginationRect = nil
        lastLoadTime = nil
    }

    func didScroll(y: CGFloat, height: CGFloat) {
        didScroll(y: y, allowsPagination: view?.isPlacingMinimalReveal != true) {
            guard let scroll = view?.firstScroll() else { return nil }
            return NSRect(origin: NSPoint(x: scroll.scrollOffset.x, y: y + height), size: scroll.contentSize)
        }
    }

    func didScroll(y: CGFloat, rect: NSRect, allowsPagination: Bool = true) {
        didScroll(y: y, allowsPagination: allowsPagination) { rect }
    }

    private func didScroll(y: CGFloat, allowsPagination: Bool, paginationRect: () -> NSRect?) {
        let previousOffset = lastOffset
        lastOffset = y
        guard placement == nil, previousOffset != y else { return }
        if allowsPagination, y > previousOffset, let paginationBoundary, let loadMore,
           let rect = paginationRect(), rect.minY > paginationBoundary, rect != lastPaginationRect {
            lastPaginationRect = rect
            let now = ProcessInfo.processInfo.systemUptime
            if lastLoadTime.map({ now - $0 >= 0.05 }) ?? true {
                lastLoadTime = now
                loadMore()
            }
        }
        onScroll?()
    }

    func revealFromKeyboard(_ id: String, edge: String, previous: String?) {
        view?.revealMinimalWhenReady(id: id, edge: edge, previous: previous)
    }

    private func showSlowModeTooltip(_ id: String, slowMode: SlowMode) -> Bool {
        guard let view, let row = view.element(id: id), let scroll = view.firstScroll() else { return false }
        let rect = view.rect(of: row)
        let viewport = view.rect(of: scroll).intersection(view.bounds)
        guard rect.intersects(viewport) else { return false }
        showSlowModeTimeoutTooltip(slowMode, for: view, rect: rect)
        return true
    }

    func entryAndCell(_ key: String) -> (String, InputContextEntry, Int?)? {
        let parts = key.split(separator: ":", maxSplits: 1)
        guard let id = parts.first.map(String.init), let entry = entries[id] else { return nil }
        return (id, entry, parts.count == 2 ? Int(parts[1]) : nil)
    }

    func track(_ view: NSView, key: String) {
        cells.setObject(view, forKey: key as NSString)
    }

    func cellView(_ key: String) -> NSView? {
        cells.object(forKey: key as NSString)
    }

    func widget(for id: String, result: ChatContextResult) -> TelegramMediaWidget? {
        guard widgetIds.contains(id), InputContextLoomLibrary.allowsWidgets,
              case let .widget(widget, _, _, _) = result.message else { return nil }
        return widget
    }

    func reportedWidgetHeight(_ collection: ChatContextResultCollection, _ result: ChatContextResult) -> CGFloat? {
        widgetHeights.height(InputContextLoomWidgetHeights.key(collection, result))
    }

    func widgetReported(_ key: String, expectedResult: ChatContextResult? = nil, height: CGFloat) {
        guard let (id, entry, _) = entryAndCell(key), case let .contextResult(collection, result, _) = entry,
              expectedResult.map({ $0 == result }) ?? true, let widget = self.widget(for: id, result: result) else { return }
        widgetHeights.set(height, for: InputContextLoomWidgetHeights.key(collection, result))
        guard let view else { return }
        let geometry = InputContextLoomRecordCache.widgetGeometry(title: result.title ?? "", widget: widget, width: view.bounds.width, reportedHeight: height, theme: theme)
        onWidgetHeight?(id, geometry.top + geometry.layout.displaySize.height + 9, geometry.layout.displaySize.width,
                        geometry.layout.displaySize.height, geometry.layout.contentSize.width)
        controller?.layout(false)
    }

    func preview(_ key: String) -> (QuickPreviewMedia, NSView?)? {
        guard let (_, entry, cell) = entryAndCell(key), let cell else { return nil }
        switch entry {
        case let .sticker(row, _) where row.results.indices.contains(cell):
            return InputContextLoomMedia.previewMedia(row.results[cell].file, anchor: cellView(key))
        case let .contextMediaResult(_, _, row, _) where row.entries.indices.contains(cell):
            switch row.entries[cell] {
            case let .gif(_, file):
                return (.file(file, GifPreviewModalView.self), cellView(key))
            case let .sticker(_, file):
                let reference = file.stickerReference.map { FileMediaReference.stickerPack(stickerPack: $0, media: file) } ?? FileMediaReference.standalone(media: file)
                if file.isAnimatedSticker || file.isWebm {
                    return (.file(reference, AnimatedStickerPreviewModalView.self), cellView(key))
                }
                return (.file(reference, StickerPreviewModalView.self), cellView(key))
            case .photo:
                return nil
            }
        default:
            return nil
        }
    }

    func peek() {
        guard let view, let window = view.window as? Window, let context = chatInteraction?.interactionContext else { return }
        startModalPreviewHandle(InputContextLoomPressPreview(view: view, session: self), window: window, context: context)
    }

    func mediaMenu(_ key: String, event: NSEvent?) {
        guard let view, let event, let chatInteraction, let (_, entry, cell) = entryAndCell(key), let cell,
              case let .sticker(row, _) = entry, row.results.indices.contains(cell) else { return }
        let file = row.results[cell].file
        let context = chatInteraction.interactionContext
        let peerId = chatInteraction.peerId
        let menu = ContextMenu()
        if let reference = file.stickerReference {
            menu.addItem(ContextMenuItem(L.context.viewStickerSet, handler: {
                if let preview = AppActions.perform(.chatInputMakeStickerPackPreview, context, (peerId, [.stickers(reference)])) ?? nil {
                    showModal(with: preview, for: context.window)
                }
            }, itemImage: MenuAnimation.menu_view_sticker_set.value))
        }
        menu.addItem(ContextMenuItem(L.chat.sendWithoutSound, handler: { [weak chatInteraction] in
            chatInteraction?.sendAppFile(file, true, nil, false, nil, nil, nil)
            chatInteraction?.clearInput()
        }, itemImage: MenuAnimation.menu_mute.value))
        menu.addItem(ContextMenuItem(L.chat.sendScheduledMessage, handler: { [weak chatInteraction] in
            chatInteraction?.sendAppFile(file, false, nil, true, nil, nil, nil)
            chatInteraction?.clearInput()
        }, itemImage: MenuAnimation.menu_schedule_message.value))
        AppMenu.show(menu: menu, event: event, for: view)
    }

    func animatedClue(_ key: String, file name: String) -> TelegramMediaFile? {
        guard let (_, entry, index) = entryAndCell(key), let index, index >= 0,
              case let .emoji(clues, animated, _, _, _) = entry, let context = chatInteraction?.interactionContext,
              case let .animated(file)? = InputContextLoomLibrary.clues(clues, animated, premium: context.isPremium).dropFirst(index).first,
              InputContextLoomMedia.clueFile(file) == name else { return nil }
        return file
    }

    private func insertClue(_ clue: InputContextClue, in interaction: ChatInteraction) {
        let input = interaction.presentation.effectiveInput
        guard let (range, _, _) = textInputStateContextQueryRangeAndType(input, includeContext: false) else { return }
        let text = input.inputText
        let distance = text.utf16.distance(from: range.lowerBound, to: range.upperBound)
        let colon = range.lowerBound > text.startIndex && text[text.index(before: range.lowerBound)] == ":" ? 1 : 0
        let replacement = input.selectionRange.lowerBound - distance - colon ..< input.selectionRange.upperBound
        switch clue {
        case let .emoji(value):
            _ = interaction.appendText(value, selectedRange: replacement)
        case let .animated(file):
            let value = (file.customEmojiText ?? file.stickerText ?? clown).fixed
            _ = interaction.appendText(.makeAnimated(file, text: value), selectedRange: replacement)
        }
    }

    private func disableEmojiPrediction(in context: any AccountContextProtocol) {
        guard let window = view?.window as? Window else { return }
        let manager = context.sharedContext.accountManager
        ChatHistoryModelHooks.shared.verifyAlert(window, L.generalSettings.emojiPredictionDisableText,
                                                 L.generalSettings.emojiPredictionDisable, {
            _ = updateBaseAppSettingsInteractively(accountManager: manager, { $0.withUpdatedPredictEmoji(false) }).start()
        })
    }

    func activate(_ id: String) -> Bool {
        guard let chatInteraction, let (rowID, entry, cell) = entryAndCell(id) else { return false }
        switch entry {
        case let .emoji(clues, animated, _, firstWord, _):
            let context = chatInteraction.interactionContext
            if id.hasSuffix(":disable"), firstWord {
                disableEmojiPrediction(in: context)
            } else if let cell, cell >= 0, !context.isInGlobalSearch,
                      let clue = InputContextLoomLibrary.clues(clues, animated, premium: context.isPremium).dropFirst(cell).first {
                insertClue(clue, in: chatInteraction)
            }
        case let .sticker(row, _):
            if let cell, row.results.indices.contains(cell) {
                chatInteraction.sendAppFile(row.results[cell].file, false, chatInteraction.presentation.effectiveInput.inputText, false, nil, nil, nil)
                chatInteraction.clearInput()
            }
        case let .contextResult(collection, result, _):
            if let slowMode = chatInteraction.presentation.slowMode, slowMode.hasLocked {
                return showSlowModeTooltip(rowID, slowMode: slowMode)
            }
            chatInteraction.sendInlineResult(collection, result)
        case let .switchPeer(peer, action):
            if id.hasSuffix(":open") {
                chatInteraction.switchInlinePeer(peer, .start(parameter: action.startParam, behavior: .automatic))
            }
        case let .webView(botId, _, url):
            if id.hasSuffix(":open") {
                chatInteraction.loadAndOpenInlineWebview(botId: botId, url: url)
            }
        case let .shortcut(shortcut, _, _):
            chatInteraction.sendMessageShortcut(shortcut)
            chatInteraction.clearInput()
        case .setupQuickReplies:
            if id.hasSuffix(":open") { chatInteraction.openEditReplies() }
        case let .peer(peer, _, _):
            chatInteraction.movePeerToInput(peer)
        case let .command(command, _, _):
            if let slowMode = chatInteraction.presentation.slowMode, slowMode.hasLocked {
                return showSlowModeTooltip(rowID, slowMode: slowMode)
            }
            chatInteraction.sendCommand(command)
        case let .hashtag(hashtag, _):
            append("#" + hashtag, to: chatInteraction)
        case let .quickSearchHashtag(hashtag, _, peer):
            append(InputContextLoomLibrary.quickHashtag(hashtag, peer: peer), to: chatInteraction)
            if peer != nil { FastSettings.hasHashtagChannelBadge = true }
        case let .message(_, message, _):
            onSearchMessageSelected(message)
            chatInteraction.focusMessageId(nil, .init(messageId: message.id, string: nil), .CenterEmpty)
        case .inlineRestricted, .contextMediaResult:
            break
        }
        return false
    }

    func clickMedia(_ key: String, source: NSView?) {
        guard let chatInteraction, let (_, entry, cell) = entryAndCell(key), let cell else { return }
        if let slowMode = chatInteraction.presentation.slowMode, slowMode.hasLocked {
            if let source {
                showSlowModeTimeoutTooltip(slowMode, for: source)
            } else {
                _ = showSlowModeTooltip(key, slowMode: slowMode)
            }
            return
        }
        switch entry {
        case let .sticker(row, _) where row.results.indices.contains(cell):
            let file = row.results[cell].file
            if let source, let flight = ChatMediaSendFlightSource(view: source, rect: source.bounds, sourceLayer: source.layer) {
                chatInteraction.mediaSendFlight?.launch(flight, mediaId: file.fileId)
            }
            chatInteraction.sendAppFile(file, false, nil, false, nil, nil, nil)
            chatInteraction.clearInput()
        case let .contextMediaResult(_, collection?, row, _) where row.results.indices.contains(cell):
            chatInteraction.sendInlineResult(collection, row.results[cell])
        default:
            break
        }
    }

    var interaction: ChatInteraction? { chatInteraction }

    var inputText: String {
        chatInteraction?.presentation.effectiveInput.inputText ?? ""
    }

    func isEscapeMarked(_ text: String) -> Bool {
        controller?.escapeTextMarked == text
    }

    func markEscape(_ text: String?) {
        controller?.escapeTextMarked = text
    }

    func complete(_ id: String) {
        guard let chatInteraction, let (_, entry, cell) = entryAndCell(id) else { return }
        switch entry {
        case let .emoji(clues, animated, _, _, _):
            let sources = InputContextLoomLibrary.clues(clues, animated, premium: chatInteraction.interactionContext.isPremium)
            let index = cell ?? 0
            if let clue = (sources.indices.contains(index) ? sources[index] : sources.first) {
                insertClue(clue, in: chatInteraction)
            }
        case let .peer(peer, _, _):
            chatInteraction.movePeerToInput(peer)
        case let .command(command, _, _):
            chatInteraction.updateInput(with: "/" + command.command.text + " ")
        case let .hashtag(hashtag, _):
            append("#" + hashtag, to: chatInteraction)
        default:
            break
        }
    }

    private func append(_ text: String, to interaction: ChatInteraction) {
        let input = interaction.presentation.effectiveInput
        guard let (range, _, _) = textInputStateContextQueryRangeAndType(input, includeContext: false) else { return }
        let distance = input.inputText.utf16.distance(from: range.lowerBound, to: range.upperBound)
        _ = interaction.appendText(text + " ", selectedRange: input.selectionRange.lowerBound - distance - 1 ..< input.selectionRange.upperBound)
    }
}

enum InputContextLoomLibrary {
    static func make(context: any AccountContextProtocol, chatInteraction: ChatInteraction, widgetHeights: InputContextLoomWidgetHeights,
                     onSearchMessageSelected: @escaping (Message) -> Void) -> (LoomLibraries, InputContextLoomSession, InputContextLoomImages) {
        let session = InputContextLoomSession(chatInteraction: chatInteraction, widgetHeights: widgetHeights, onSearchMessageSelected: onSearchMessageSelected)
        let images = InputContextLoomImages(context: context)
        let libraries = LoomLibraries([LoomTelegramLibraries.inputContext])
        libraries.implement("inputContext.inputText") { [weak session] _ in
            .string(session?.inputText ?? "")
        }
        libraries.implement("inputContext.escapeMarked") { [weak session] args in
            .bool(session?.isEscapeMarked(args[0].text) == true)
        }
        libraries.implementAction("inputContext.markEscape") { [weak session] args, _ in
            session?.markEscape(args[0].text)
        }
        libraries.implementAction("inputContext.clearEscape") { [weak session] _, _ in
            session?.markEscape(nil)
        }
        libraries.implementAction("inputContext.activate") { [weak session] args, call in
            if session?.activate(args[0].text) == true {
                (call.origin as? LoomView)?.runtime.handle("slowModeTooltipShown")
            }
        }
        libraries.implementAction("inputContext.complete") { [weak session] args, _ in
            session?.complete(args[0].text)
        }
        libraries.implementAction("inputContext.center") { args, call in
            _ = (call.origin as? LoomView)?.reveal(id: args[0].text, animated: false, flash: false)
        }
        libraries.implementAction("inputContext.scrollTop") { _, call in
            guard let view = call.origin as? LoomView else { return }
            LoomScreenController.owner(of: view)?.pageScrollToTop(animated: false) { _ in }
        }
        libraries.implementAction("inputContext.keyboardReveal") { [weak session] args, _ in
            session?.revealFromKeyboard(args[0].text, edge: args[1].text, previous: args.count > 2 ? args[2].text : nil)
        }
        libraries.implementAction("inputContext.clickMedia") { [weak session] args, _ in
            guard let session else { return }
            session.clickMedia(args[0].text, source: session.cellView(args[0].text))
        }
        libraries.implementAction("inputContext.mediaMenu") { [weak session] args, call in
            session?.mediaMenu(args[0].text, event: (call.origin as? LoomView)?.menuEvent ?? NSApp.currentEvent)
        }
        libraries.implementAction("inputContext.peek") { [weak session] _, _ in
            session?.peek()
        }
        return (libraries, session, images)
    }

    static func installRowHeightHint(in view: LoomView?) {
        view?.runtime.rowHeightHint = { _, value in
            guard case let .record(row) = value else { return nil }
            return row["height"]?.asDouble.map { CGFloat($0) }
        }
    }

    static func kind(of result: ChatPresentationInputQueryResult?) -> String? {
        switch result {
        case .mentions: return "mentions"
        case .commands: return "commands"
        case .hashtags: return "hashtags"
        case .searchMessages: return "searchMessages"
        case .emoji: return "emoji"
        case .shortcut: return "shortcut"
        case .stickers: return "stickers"
        case .contextRequestResult: return "inline"
        case nil: return nil
        }
    }

    static func clues(_ text: [String], _ animated: [TelegramMediaFile], premium: Bool) -> [InputContextClue] {
        let files = premium ? animated : animated.filter { !$0.isPremiumEmoji }
        return files.prefix(30).map { .animated($0) } + text.map { .emoji($0) }
    }

    static var allowsWidgets: Bool {
        LockdownMode.effectiveRule(for: .miniApps, scope: .extended) == .allow
    }

    static func quickHashtag(_ hashtag: String, peer: EnginePeer?) -> String {
        let address = peer?.addressName.map { "@" + $0 } ?? ""
        return "#" + hashtag + address
    }
}

final class InputContextLoomRecordCache {
    struct Record {
        let value: Value
        let peer: Peer?
        let height: CGFloat
        var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
        var widget = false
    }

    private struct Presentation: Equatable {
        let appearance: Appearance
        let width: CGFloat
        let timeDifference: TimeInterval
        let day: Date?
        let timeZone: TimeZone?
        let allowsWidgets: Bool
    }

    private struct CachedRecord {
        let entry: InputContextEntry
        let record: Record?
        let widgetHeight: CGFloat?
        let inlineRevision: Int64?
    }

    let widgetHeights = InputContextLoomWidgetHeights()
    private var records: [String: CachedRecord] = [:]
    private var presentation: Presentation?
    private var measuredBadgeSize: CGSize?
    private var badgeSize: CGSize?

    func clear() {
        records.removeAll()
        presentation = nil
        measuredBadgeSize = nil
        badgeSize = nil
    }

    func rows(_ entries: [InputContextEntry], kind: String, context: any AccountContextProtocol,
              appearance: Appearance, width: CGFloat) -> InputContextLoomRows {
        let calendar = kind == "searchMessages" ? Calendar.current : nil
        let current = Presentation(appearance: appearance, width: width, timeDifference: calendar == nil ? 0 : context.timeDifference,
                                   day: calendar?.startOfDay(for: Date()), timeZone: calendar?.timeZone,
                                   allowsWidgets: kind == "inline" && InputContextLoomLibrary.allowsWidgets)
        if current != presentation {
            clear()
            presentation = current
        }
        let showBadge = kind == "hashtags" && !FastSettings.hasHashtagChannelBadge && entries.contains {
            if case .quickSearchHashtag(_, _, .some) = $0 { return true }
            return false
        }
        if showBadge, measuredBadgeSize == nil {
            measuredBadgeSize = InputContextLoomImages.newBadge(inverted: false, presentation: appearance.presentation).backingSize
        }
        let badgeSize = showBadge ? measuredBadgeSize : nil
        return rows(entries, kind: kind, badgeSize: badgeSize, allowsWidgets: current.allowsWidgets) { entry, id, widgetHeight, revision in
            Self.buildRecord(entry, id: id, badgeSize: badgeSize, context: context, theme: appearance.presentation,
                             width: width, timeDifference: current.timeDifference, allowsWidgets: current.allowsWidgets,
                             widgetHeight: widgetHeight, inlineRevision: revision)
        }
    }

    func rows(_ entries: [InputContextEntry], kind: String, badgeSize: CGSize? = nil,
              allowsWidgets: Bool = false, build: (InputContextEntry, String, CGFloat?, Int64?) -> Record?) -> InputContextLoomRows {
        var current: [String: CachedRecord] = [:]
        var values: [Value] = []
        var byId: [String: InputContextEntry] = [:]
        var peers: [Peer] = []
        var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
        var heights: [CGFloat] = []
        var widgetIds: Set<String> = []
        current.reserveCapacity(entries.count)
        values.reserveCapacity(entries.count)
        byId.reserveCapacity(entries.count)
        heights.reserveCapacity(entries.count)
        var occurrences: [String: Int] = [:]
        for entry in entries {
            let key = Self.rowKey(entry)
            let occurrence = occurrences[key, default: 0]
            occurrences[key] = occurrence + 1
            let id = occurrence == 0 ? key : key + "." + String(occurrence)
            let widgetHeight: CGFloat?
            if allowsWidgets, case let .contextResult(collection, result, _) = entry, case .widget = result.message {
                widgetHeight = widgetHeights.height(InputContextLoomWidgetHeights.key(collection, result))
            } else {
                widgetHeight = nil
            }
            let cached = records[id].flatMap {
                Self.matches($0.entry, entry, sameBadge: self.badgeSize == badgeSize) ? $0 : nil
            }
            let revision: Int64?
            if case let .contextResult(_, _, stableId) = entry {
                revision = cached?.inlineRevision ?? stableId
            } else {
                revision = nil
            }
            let record: Record?
            if let cached, cached.widgetHeight == widgetHeight {
                record = cached.record
            } else {
                record = build(entry, id, widgetHeight, revision)
            }
            current[id] = CachedRecord(entry: entry, record: record, widgetHeight: widgetHeight, inlineRevision: revision)
            guard let record else { continue }
            values.append(record.value)
            byId[id] = entry
            if record.widget { widgetIds.insert(id) }
            if let peer = record.peer { peers.append(peer) }
            if !record.emojis.isEmpty { emojis.merge(record.emojis) { _, current in current } }
            heights.append(record.height)
        }
        records = current
        self.badgeSize = badgeSize
        return InputContextLoomRows(value: .list(values), kind: kind, entries: byId, peers: peers, heights: heights, emojis: emojis, widgetIds: widgetIds)
    }

    private static func rowKey(_ entry: InputContextEntry) -> String {
        var hasher = Hasher()
        let kind: String
        switch entry {
        case let .peer(peer, _, _):
            return "peer." + String(peer.id.toInt64())
        case let .command(command, _, _):
            kind = "command"
            hasher.combine(command.peer.id)
            hasher.combine(command.command.text)
        case let .sticker(row, _):
            kind = "sticker"
            for result in row.results { hasher.combine(result.file.fileId) }
        case let .contextResult(collection, result, _):
            kind = "result"
            hasher.combine(collection.botId)
            hasher.combine(collection.query)
            hasher.combine(result.id)
        default:
            return String(entry.stableId)
        }
        return kind + "." + String(hasher.finalize())
    }

    private static func matches(_ lhs: InputContextEntry, _ rhs: InputContextEntry, sameBadge: Bool) -> Bool {
        switch (lhs, rhs) {
        case let (.peer(a, _, _), .peer(b, _, _)):
            return a === b || EnginePeer(a) == EnginePeer(b)
        case let (.command(a, _, _), .command(b, _, _)):
            return a == b
        case let (.hashtag(a, _), .hashtag(b, _)):
            return a == b
        case let (.quickSearchHashtag(a, _, peerA), .quickSearchHashtag(b, _, peerB)):
            return sameBadge && a == b && peerA == peerB
        case let (.sticker(a, _), .sticker(b, _)):
            return a == b && a.maxCount == b.maxCount
        case (.emoji, .emoji), (.shortcut, .shortcut), (.setupQuickReplies, .setupQuickReplies),
             (.contextResult, .contextResult), (.contextMediaResult, .contextMediaResult),
             (.switchPeer, .switchPeer), (.webView, .webView), (.inlineRestricted, .inlineRestricted):
            return lhs == rhs
        case let (.message(_, a, _), .message(_, b, _)):
            if a === b { return true }
            return a.timestamp == b.timestamp && a.text == b.text && a.flags == b.flags
                && a.author.map { EnginePeer($0) } == b.author.map { EnginePeer($0) } && isEqualMessages(a, b)
        default:
            return false
        }
    }

    private static func buildRecord(_ entry: InputContextEntry, id: String, badgeSize: CGSize?,
                                    context: any AccountContextProtocol, theme: TelegramPresentationTheme, width: CGFloat,
                                    timeDifference: TimeInterval, allowsWidgets: Bool, widgetHeight: CGFloat?, inlineRevision: Int64?) -> Record? {
        var fields: [String: Value] = ["id": .string(id)]
        let height: CGFloat
        var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
        let rowPeer: Peer?
        let rowKind: String
        let title: String
        let detail: String
        let label: String
        let accessibilityValue: String

        switch entry {
        case let .emoji(clues, animated, selected, firstWord, _):
            let sources = InputContextLoomLibrary.clues(clues, animated, premium: context.isPremium)
            rowKind = "emoji"
            height = 40
            title = L.voiceOver.commonEmoji
            detail = ""
            label = title
            accessibilityValue = ""
            rowPeer = nil
            let disable = theme.icons.disableEmojiPrediction.backingSize
            fields["firstWord"] = .bool(firstWord)
            fields["initialCell"] = .int(firstWord ? (selected.flatMap { sources.firstIndex(of: $0) } ?? -1) : (sources.isEmpty ? -1 : 0))
            fields["disableLabel"] = .string(L.generalSettings.emojiPredictionDisable)
            fields["disableWidth"] = .double(Double(max(40, disable.width)))
            fields["disableImageWidth"] = .double(Double(disable.width))
            fields["disableImageHeight"] = .double(Double(disable.height))
            fields["cells"] = .list(sources.enumerated().map { index, source in
                let key = id + ":" + String(index)
                switch source {
                case let .emoji(text):
                    return .record(["id": .string(key), "label": .string(spoken(text)), "text": .string(text)])
                case let .animated(file):
                    return .record(["id": .string(key), "label": .string(file.customEmojiText ?? file.stickerText ?? title),
                                    "media": .string(InputContextLoomMedia.clueName(key, file: file))])
                }
            })
        case .setupQuickReplies:
            rowKind = "quickReplySettings"
            height = 40
            title = L.chat.inputContextEditQuickReply
            detail = ""
            label = spoken(title)
            accessibilityValue = ""
            rowPeer = nil
        case let .shortcut(shortcut, _, _):
            rowKind = "shortcut"
            height = 42
            title = "/" + shortcut.shortcut
            let preview = chatListText(account: context.account, for: shortcut.topMessage._asMessage())
            detail = preview.string
            label = title
            rowPeer = context.myPeer
            if let rowPeer { fields["avatar"] = .string(InputContextLoomImages.avatar(rowPeer.id, largeFont: false)) }
            let text = NSMutableAttributedString(attributedString: .initialize(string: title + " ", color: theme.colors.text, font: .normal(.text)))
            text.append(preview)
            let selectedText = NSMutableAttributedString(attributedString: text)
            selectedText.addAttribute(.foregroundColor, value: theme.colors.underSelectedColor, range: NSRange(location: 0, length: selectedText.length))
            fields["spans"] = ChatInputAccessoryLoomContent.spans(text, emojis: &emojis)
            fields["selectedSpans"] = ChatInputAccessoryLoomContent.spans(selectedText, emojis: &emojis)
            let badge = shortcut.totalCount > 1 ? L.business.quickReplyMore1(shortcut.totalCount - 1) : ""
            fields["shortcutBadge"] = .string(badge)
            if !badge.isEmpty {
                let size = (badge as NSString).size(withAttributes: [.font: NSFont.medium(.small)])
                fields["shortcutBadgeWidth"] = .double(Double(ceil(size.width) + 6))
                fields["shortcutBadgeHeight"] = .double(Double(ceil(size.height) + 4))
            }
            fields["shortcutSelection"] = .string(ChatInputAccessoryLoomContent.color(theme.colors.accentSelect))
            fields["badgeBackground"] = .string(ChatInputAccessoryLoomContent.color(theme.colors.grayText.withAlphaComponent(0.2)))
            fields["selectedBadgeBackground"] = .string(ChatInputAccessoryLoomContent.color(theme.colors.underSelectedColor))
            accessibilityValue = [spoken(detail), spoken(badge)].filter { !$0.isEmpty }.joined(separator: ", ")
        case let .sticker(row, _):
            guard let size = row.sizes.first else { return nil }
            rowKind = "stickerRow"
            height = size.height
            title = L.voiceOver.stickers
            label = title
            detail = ""
            accessibilityValue = ""
            rowPeer = nil
            let spacing = floorToScreenPixels(System.backingScale, (width - (size.width - 4) * CGFloat(row.maxCount)) / CGFloat(row.maxCount + 1))
            var left = spacing
            fields["cells"] = .list(row.results.enumerated().map { index, item in
                let size = row.sizes[index]
                let key = id + ":" + String(index)
                let x = left
                left += spacing + size.width - 4
                return .record([
                    "id": .string(key), "media": .string(InputContextLoomMedia.name(key, revision: item.file.fileId.hashValue)),
                    "label": .string(item.file.stickerText ?? L.voiceOver.commonSticker),
                    "x": .double(Double(x)),
                    "box": .double(Double(max(0, size.width - 4))),
                    "boxHeight": .double(Double(max(0, size.height - 4))),
                    "width": .double(Double(max(1, round(size.width - 8)))),
                    "height": .double(Double(max(1, round(size.height - 8))))
                ])
            })
        case let .contextMediaResult(_, _, row, _):
            rowKind = "mediaRow"
            height = min(120, row.sizes.map(\.height).min() ?? 120)
            title = L.voiceOver.chatMediaResults
            label = title
            detail = ""
            accessibilityValue = ""
            rowPeer = nil
            var cells: [Value] = []
            var widths: CGFloat = 0
            let mediaSizes = row.entries.enumerated().map { index, entry in
                let size = row.sizes[index]
                if case let .sticker(_, file) = entry, !file.isAnimatedSticker {
                    return size.aspectFitted(NSMakeSize(height, height - 8))
                }
                return size
            }
            let inset = mediaSizes.reduce(CGFloat.zero) { $0 + $1.width } < width
            for (index, entry) in row.entries.enumerated() {
                let size = mediaSizes[index]
                let key = id + ":" + String(index)
                let left = inset ? widths + 3 : row.sizes.prefix(index).reduce(CGFloat.zero) { $0 + $1.width }
                let mediaLabel: String
                switch entry {
                case .gif: mediaLabel = L.chat.listGIF
                case .photo: mediaLabel = L.voiceOver.commonPhoto
                case let .sticker(_, file):
                    mediaLabel = [L.voiceOver.commonSticker, file.stickerText].compactMap { $0 }.joined(separator: ", ")
                }
                cells.append(.record([
                    "id": .string(key), "media": .string(InputContextLoomMedia.name(key, revision: entry.hashValue)),
                    "label": .string(mediaLabel), "x": .double(Double(left)), "y": .int(inset ? 1 : 0),
                    "width": .double(Double(max(0, size.width - (inset ? 2 : 0)))),
                    "height": .double(Double(max(0, size.height - (inset ? 2 : 0))))
                ]))
                widths += size.width
            }
            fields["cells"] = .list(cells)
        case let .inlineRestricted(text):
            rowKind = "restricted"
            height = 40
            title = text
            detail = ""
            label = spoken(text)
            accessibilityValue = ""
            rowPeer = nil
            fields["textColor"] = .string(ChatInputAccessoryLoomContent.color(theme.colors.listGrayText))
            fields["background"] = .string(ChatInputAccessoryLoomContent.color(theme.colors.background))
        case let .switchPeer(_, action):
            rowKind = "switchPeer"
            height = 40
            title = action.text
            detail = ""
            label = spoken(title)
            accessibilityValue = ""
            rowPeer = nil
            fields["textColor"] = .string(ChatInputAccessoryLoomContent.color(theme.colors.text))
        case let .webView(_, text, _):
            rowKind = "webView"
            height = 40
            title = text
            detail = ""
            label = spoken(title)
            accessibilityValue = ""
            rowPeer = nil
            fields["textColor"] = .string(ChatInputAccessoryLoomContent.color(theme.colors.link))
            fields["background"] = .string(ChatInputAccessoryLoomContent.color(theme.colors.background))
        case let .contextResult(_, result, _):
            rowPeer = nil
            if allowsWidgets, case let .widget(widget, caption, _, _) = result.message {
                rowKind = "widget"
                title = result.title ?? ""
                detail = ""
                label = spoken(!title.isEmpty ? title : (!caption.isEmpty ? caption : L.contextList.rowItemWidget))
                accessibilityValue = ""
                let (top, layout) = widgetGeometry(title: title, widget: widget, width: width, reportedHeight: widgetHeight, theme: theme)
                fields["background"] = .string(ChatInputAccessoryLoomContent.color(theme.colors.elevatedBackground))
                fields["widgetTop"] = .double(Double(top))
                fields["widgetWidth"] = .double(Double(layout.displaySize.width))
                fields["widgetHeight"] = .double(Double(layout.displaySize.height))
                fields["widgetContentWidth"] = .double(Double(layout.contentSize.width))
                fields["media"] = .string(InputContextLoomMedia.widgetName(id, revision: Int(truncatingIfNeeded: inlineRevision ?? 0)))
                height = top + layout.displaySize.height + 9
            } else {
                rowKind = "inlineResult"
                height = 60
                title = result.title ?? "Untitled"
                detail = result.description ?? ""
                label = spoken([title, detail].filter { !$0.isEmpty }.joined(separator: "\n"))
                accessibilityValue = ""
                let media = InputContextLoomInlineItem(result)
                fields["audio"] = .bool(media.isAudio)
                fields["mediaSize"] = .int(media.isAudio ? 40 : 50)
                fields["media"] = .string(InputContextLoomMedia.name(id, revision: Int(truncatingIfNeeded: inlineRevision ?? 0)))
                fields["textInset"] = .int(media.isAudio ? 60 : 70)
                fields["background"] = .string(media.isAudio ? "clear" : ChatInputAccessoryLoomContent.color(theme.colors.elevatedBackground))
            }
        case let .peer(peer, _, _):
            rowKind = "peer"
            height = 42
            title = peer.displayTitle
            detail = (peer as? TelegramUser)?.addressName.map { "@" + $0 } ?? ""
            let trust: String?
            if peer.isScam {
                trust = L.voiceOver.commonScam
            } else if peer.isFake {
                trust = L.voiceOver.commonFake
            } else if peer.isVerified || peer.verificationIconFileId != nil {
                trust = L.voiceOver.commonVerified
            } else {
                trust = nil
            }
            label = trust.map { title + ", " + $0 } ?? title
            accessibilityValue = detail
            fields["titleInset"] = .int((peer.isScam ? 20 : 0) + (peer.isFake ? 20 : 0))
            fields["avatar"] = .string(InputContextLoomImages.avatar(peer.id, largeFont: false))
            rowPeer = peer
        case let .command(command, _, _):
            rowKind = "command"
            height = 40
            title = "/" + command.command.text
            detail = command.command.description
            label = spoken(title)
            accessibilityValue = spoken(detail)
            fields["avatar"] = .string(InputContextLoomImages.avatar(command.peer.id, largeFont: true))
            rowPeer = command.peer._asPeer()
        case let .hashtag(hashtag, _):
            rowPeer = nil
            rowKind = "hashtag"
            height = 40
            title = "#" + hashtag
            detail = ""
            label = title
            accessibilityValue = ""
        case let .quickSearchHashtag(hashtag, _, peer):
            rowKind = "quickHashtag"
            height = 44
            title = L.inputContext.hashtashHelpUse(InputContextLoomLibrary.quickHashtag(hashtag, peer: peer))
            detail = peer == nil ? L.inputContext.hashtashHelpBasic : L.inputContext.hashtashHelpChannel
            label = spoken(title)
            accessibilityValue = spoken(detail)
            fields["background"] = .string(ChatInputAccessoryLoomContent.color(theme.colors.elevatedBackground))
            let badge = peer != nil && badgeSize != nil
            fields["badge"] = .bool(badge)
            fields["invertBadge"] = .bool(!theme.colors.hasSubtleListSelection)
            fields["badgeWidth"] = .double(Double(badgeSize?.width ?? 0))
            fields["badgeHeight"] = .double(Double(badgeSize?.height ?? 0))
            if let peer {
                fields["avatar"] = .string(InputContextLoomImages.avatar(peer.id, largeFont: false))
                rowPeer = peer._asPeer()
            } else {
                rowPeer = nil
                fields["avatar"] = .string("inputContext:hash")
            }
        case let .message(_, message, _):
            guard var peer = message.chatPeer(context.peerId) else { return nil }
            rowKind = "message"
            height = 44
            let mainPeer = coreMessageMainPeer(message)
            var nameColor = theme.chat.linkColor(true, false)
            if let channel = mainPeer as? TelegramChannel, case .broadcast = channel.info {
                peer = channel
            } else if (mainPeer is TelegramChannel || mainPeer is TelegramGroup), context.peerId != peer.id {
                nameColor = ChatHistoryModelHooks.shared.peerNameColor(abs(Int(peer.id.id._internalGetInt64Value()) % 7))
            }
            title = peer.displayTitle
            let text = pullText(from: message).string as String
            let preview = NSAttributedString(string: text.isEmpty ? serviceMessageText(message, account: context.account).0 : text).previewPrefix(lines: 1)
            detail = preview.trimNewLinesToSpace.string
            let date = DateUtils.string(forMessageListDate: Int32(TimeInterval(message.timestamp) - timeDifference)) ?? ""
            let dateLayout = TextNode.layoutText(maybeNode: nil, NSAttributedString(string: date, font: .normal(.short)), nil, 1, .end, NSMakeSize(.greatestFiniteMagnitude, 20), nil, false, .left)
            label = spoken(title)
            accessibilityValue = [spoken(detail), spoken(date)].filter { !$0.isEmpty }.joined(separator: ", ")
            fields["selectedDetail"] = .string(preview.string)
            fields["date"] = .string(date)
            fields["dateWidth"] = .double(Double(dateLayout.0.size.width))
            fields["tooltip"] = .string(detail.prefixWithDots(300))
            fields["selectedTooltip"] = .string(preview.string.prefixWithDots(300))
            fields["nameColor"] = .string(ChatInputAccessoryLoomContent.color(nameColor))
            fields["avatar"] = .string(InputContextLoomImages.avatar(peer.id, largeFont: true))
            rowPeer = peer
        }

        fields["kind"] = .string(rowKind)
        let rowHeight = ceil(height)
        fields["height"] = .double(Double(rowHeight))
        fields["title"] = .string(title)
        fields["detail"] = .string(detail)
        fields["label"] = .string(label)
        fields["accessibilityValue"] = .string(accessibilityValue)
        return Record(value: .record(fields), peer: rowPeer, height: rowHeight, emojis: emojis, widget: rowKind == "widget")
    }

    static func widgetGeometry(title: String, widget: TelegramMediaWidget, width: CGFloat, reportedHeight: CGFloat?,
                               theme: TelegramPresentationTheme) -> (top: CGFloat, layout: HTMLWidgetPreviewLayout) {
        let top: CGFloat
        if title.isEmpty {
            top = 9
        } else {
            let titleLayout = TextViewLayout(.initialize(string: title, color: theme.colors.text, font: .medium(.text)), maximumNumberOfLines: 2, truncationType: .end)
            titleLayout.measure(width: max(1, width - 24))
            top = titleLayout.layoutSize.height + 15
        }
        return (top, HTMLWidgetPreviewLayout(width: widget.width, height: widget.height, availableWidth: width - 24, reportedHeight: reportedHeight))
    }

    private static func spoken(_ text: String) -> String {
        TGUIKitAccessibility.spokenText(NSAttributedString(string: text))
    }
}

final class InputContextLoomImages: LoomImageSource {
    private static let largePrefix = "inputContext:large:"
    private let small: LoomPeerAvatars
    private let large: LoomPeerAvatars
    private weak var context: (any AccountContextProtocol)?
    private var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]

    init(context: any AccountContextProtocol) {
        self.context = context
        small = LoomPeerAvatars(account: context.account)
        large = LoomPeerAvatars(account: context.account, fallback: nil, placeholderFont: { _ in .avatar(14) })
    }

    func update(_ peers: [Peer], kind: String, emojis: [String: TextInputTextCustomEmojiAttribute]) {
        small.replacePeers(kind == "commands" ? [] : peers)
        large.replacePeers(kind == "commands" || kind == "searchMessages" ? peers : [])
        self.emojis = emojis
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        guard let emoji = emojis[id], let context else { return nil }
        return ChatInputAccessoryEmoji(emoji: emoji, size: size, color: NSColor(cgColor: tint) ?? theme.colors.text, context: context)
    }

    static func avatar(_ id: PeerId, largeFont: Bool) -> String {
        (largeFont ? largePrefix : "") + LoomPeerAvatars.name(id)
    }

    static func newBadge(inverted: Bool, presentation: TelegramPresentationTheme = theme) -> CGImage {
        generateTextIcon_NewBadge(bgColor: inverted ? presentation.colors.underSelectedColor : presentation.colors.accent,
                                  textColor: inverted ? presentation.colors.accent : presentation.colors.underSelectedColor)
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("inputContext:") || small.handles(name)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(Self.largePrefix) {
            return large.loadImage(String(name.dropFirst(Self.largePrefix.count)), size: size, scale: scale, update: update)
        }
        switch name {
        case "inputContext:disablePrediction":
            update(theme.icons.disableEmojiPrediction, false)
        case "inputContext:hash":
            let text = TextNode.layoutText(.initialize(string: "#", color: theme.colors.underSelectedColor, font: .medium(.text)), nil, 1, .end,
                                           NSMakeSize(.greatestFiniteMagnitude, 20), nil, false, .center)
            let image = generateImage(size, scale: scale, rotatedContext: { size, context in
                context.clear(size.bounds)
                context.setFillColor(theme.colors.accent.cgColor)
                context.round(size, size.height / 2)
                context.fill(size.bounds)
                text.1.draw(size.bounds.focus(text.0.size), in: context, backingScaleFactor: scale, backgroundColor: .clear)
            })
            update(image, false)
        case "inputContext:new", "inputContext:newSelected":
            update(Self.newBadge(inverted: name == "inputContext:newSelected"), false)
        default:
            return small.loadImage(name, size: size, scale: scale, update: update)
        }
        return nil
    }
}

final class InputContextLoomAnimatedClue: LoomHostedLayer {
    let layer = CALayer()
    private let account: Account
    private let file: TelegramMediaFile
    private weak var view: NSView?
    private var sticker: InlineStickerItemLayer?
    private var size: CGSize = .zero
    private var playable = false

    init(account: Account, file: TelegramMediaFile) {
        self.account = account
        self.file = file
    }

    var playsMedia: Bool { true }

    func hosted(in view: NSView?) {
        self.view = view
        sticker?.superview = view
    }

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        sticker?.isPlayable = playable && !ChatHistoryModelHooks.shared.isLite(.emoji)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard self.size != size, size.width > 0, size.height > 0 else { return }
        self.size = size
        sticker?.removeFromSuperlayer()
        let sticker = InlineStickerItemLayer(account: account, file: file, size: size)
        sticker.superview = view
        sticker.frame = CGRect(origin: .zero, size: size)
        sticker.isPlayable = playable && !ChatHistoryModelHooks.shared.isLite(.emoji)
        layer.addSublayer(sticker)
        self.sticker = sticker
    }
}
