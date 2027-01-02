import PlatformServices; import Foundation
import Colors
import ChatCore
import LoomTelegramAPI
import LoomApp
import InputDataUI
import InputView
import LockdownMode
import ChatPermissions
import SwiftSignalKit
import TelegramCore
import LoomUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import InAppSettings
import ChatModeTypes
import FoundationUtils
import Strings

public enum InputContextEntry: Equatable {
    case switchPeer(EnginePeer.Id, ChatContextResultSwitchPeer)
    case webView(botId: EnginePeer.Id, text: String, url: String)
    case message(EngineRawMessage)
    case peer(EngineRawPeer)
    case contextResult(ChatContextResultCollection, ChatContextResult, Int64)
    case contextMediaResult(Int64, ChatContextResultCollection?, InputMediaContextRow)
    case command(ChatInputCommand)
    case sticker(InputMediaStickersRow)
    case emoji([String], [TelegramMediaFile], Bool)
    case hashtag(String)
    case shortcut(ShortcutMessageList.Item)
    case inlineRestricted(String)
    case setupQuickReplies
    case quickSearchHashtag(String, EnginePeer?)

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
        case .previous, nil: return nil
        }
    }

    static var allowsWidgets: Bool { LockdownMode.effectiveRule(for: .miniApps, scope: .extended) == .allow }

    var identity: String {
        var hasher = Hasher()
        let kind: String
        switch self {
        case let .peer(peer): return "peer.\(peer.id.toInt64())"
        case let .command(command): kind = "command"; hasher.combine(command.peer.id); hasher.combine(command.command.text)
        case let .sticker(row):
            kind = "sticker"; for result in row.results { hasher.combine(result.file.fileId) }
        case let .contextResult(collection, result, _):
            kind = "result"; hasher.combine(collection.botId); hasher.combine(collection.query); hasher.combine(result.id)
        case .switchPeer: return "-1"
        case .webView: return "-2"
        case .setupQuickReplies: return "-3"
        case .inlineRestricted: return "-1000"
        case let .contextMediaResult(index, _, _): return String(index)
        case let .message(message): return String(message.id.string.hashValue)
        case let .shortcut(shortcut): return String(shortcut.id.map(Int64.init) ?? Int64(shortcut.shortcut.hashValue))
        case let .hashtag(tag): return String(tag.hashValue)
        case let .emoji(clues, _, _): return String(clues.joined().hashValue)
        case let .quickSearchHashtag(_, peer): return String(peer?.id.toInt64() ?? -2000)
        }
        return "\(kind).\(hasher.finalize())"
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case let (.switchPeer(bot, a), .switchPeer(other, b)): return bot == other && a == b
        case let (.webView(bot, text, url), .webView(other, title, link)): return bot == other && text == title && url == link
        case (.setupQuickReplies, .setupQuickReplies): return true
        case let (.peer(a), .peer(b)): return a === b || EnginePeer(a) == EnginePeer(b)
        case let (.contextResult(_, a, _), .contextResult(_, b, _)): return a == b
        case let (.contextMediaResult(_, _, a), .contextMediaResult(_, _, b)): return a == b
        case let (.command(a), .command(b)): return a == b
        case let (.sticker(a), .sticker(b)): return a == b && a.maxCount == b.maxCount
        case let (.hashtag(a), .hashtag(b)), let (.inlineRestricted(a), .inlineRestricted(b)): return a == b
        case let (.shortcut(a), .shortcut(b)): return a == b
        case let (.emoji(a, files, first), .emoji(b, other, start)): return a == b && files == other && first == start
        case let (.message(a), .message(b)):
            return a === b || (a.timestamp == b.timestamp && a.text == b.text && a.flags == b.flags && a.author.map(EnginePeer.init) == b.author.map(EnginePeer.init) && isEqualMessages(a, b))
        case let (.quickSearchHashtag(a, peer), .quickSearchHashtag(b, other)): return a == b && peer == other
        default: return false
        }
    }
}

public enum InputContextPosition { case above, below }

public final class InputContextHelper {
    private let disposable = MetaDisposable(), loadMoreDisposable = MetaDisposable()
    private let highlightInsteadOfSelect: Bool
    private let context: any AccountContextProtocol
    private let chatInteraction: ChatInteraction
    private let loomRecords = InputContextLoomRecordCache()
    private var loomHost: InputContextLoomHost?
    private var attemptedLoom = false
    private var isPresented = false
    private weak var container: PlatformHost?
    private weak var relativeView: PlatformHost?
    private weak var handlerWindow: HandlerWindow?
    private var position: InputContextPosition = .above
    private var presentationViewport: (() -> NSRect)?, anchor: (() -> NSRect)?, mount: ((any LoomPageView, Bool) -> Void)?

    var isHostedByChatComposer: Bool { anchor != nil && !highlightInsteadOfSelect }

    public var getHeight: (() -> CGFloat)?
    public var fullWidthInset: CGFloat?
    public var didScroll: (() -> Void)?
    public var launchSendFlight: ((any LoomPageView, CGRect, LoomHostLayer?, EngineMedia.Id) -> Void)?

    public init(chatInteraction: ChatInteraction, highlightInsteadOfSelect: Bool = false) {
        self.chatInteraction = chatInteraction
        self.context = chatInteraction.context
        self.highlightInsteadOfSelect = highlightInsteadOfSelect
    }

    static func asksForNewLine(_ event: PlatformInputEvent) -> Bool { !event.modifiers.intersection([.shift, .option]).isEmpty }

    private func navKey(_ name: String) -> Bool { loomHost?.navKey(name) ?? false }

    private func installWindowHandlers() {
        viewWillRemove()
        let window: HandlerWindow = (container?.hostWindow as? HandlerWindow) ?? context.window
        handlerWindow = window

        let directions: [(KeyboardKey, String)] = [(.DownArrow, "down"), (.UpArrow, "up"), (.LeftArrow, "left"), (.RightArrow, "right")]
        for (key, direction) in directions {
            let vertical = key == .UpArrow || key == .DownArrow
            window.set(key, nil, with: self, priority: .modal) { [weak self] _ in
                guard let self, self.isPresented else { return vertical ? .rejected : .invokeNext }
                if self.navKey(direction) || vertical { return .invoked }
                return self.loomHost?.resultKind == "emoji" ? .rejected : .invokeNext
            }
            window.set(key, .command, with: self, priority: .modal) { _ in .invokeNext }
        }

        window.set(.Return, nil, with: self, priority: .modal) { [weak self] event in
            guard let self else { return .invokeNext }
            if self.isHostedByChatComposer, ChatSilentSendShortcut.matches(event) { return .rejected }
            if Self.asksForNewLine(event) { return .rejected }
            if self.context.isInGlobalSearch || !self.isPresented { return .rejected }
            return self.navKey("return") ? .invoked : .rejected
        }

        for (key, name, fallback) in [(KeyboardKey.Tab, "tab", highlightInsteadOfSelect ? KeyHandlerResult.rejected : .invokeNext), (.Escape, "escape", .rejected)] {
            window.set(key, nil, with: self, priority: .modal) { [weak self] _ in
                guard let self, self.isPresented else { return fallback }
                return self.navKey(name) ? .invoked : fallback
            }
        }
    }

    public func viewWillRemove() {
        handlerWindow?.removeAllHandlers(for: self)
        handlerWindow = nil
    }

    private func place(_ host: InputContextLoomHost, motion: Value) {
        guard let container, let relativeView else { return }
        host.place(in: presentationViewport?() ?? container.bounds, field: anchor?() ?? relativeView.rect(relativeView.bounds, toHost: container),
                   height: getHeight?(), inset: fullWidthInset, above: position == .above, motion: motion)
    }

    public func updateLayout(motion: Value) {
        guard isPresented, let host = loomHost, host.screen.platformView.superview === container else { return }
        place(host, motion: motion)
        host.screen.platformView.updateNow()
    }

    func popupEvent(_ name: String) {
        if name == "left", !isPresented, let host = loomHost { remove(host) }
        if name == "unanswered" { dismiss() }
    }

    private func remove(_ host: InputContextLoomHost) {
        if let mount { mount(host.screen.platformView, false) } else { host.screen.platformView.removeFromSuperview() }
        host.clear()
    }

    public func dismiss() {
        disposable.set(nil)
        loadMoreDisposable.set(nil)
        guard let host = loomHost, host.screen.platformView.superview != nil else { return }
        stopPresentation()
        remove(host)
    }

    private func stopPresentation() {
        isPresented = false
        prepareQueue.async { [loomRecords] in loomRecords.clear() }
        viewWillRemove()
    }

    public func context(with result: ChatPresentationInputQueryResult?, for view: PlatformHost, relativeView: PlatformHost, position: InputContextPosition = .above, selectIndex: Int? = nil, animated: Bool,
                        viewport: (() -> NSRect)? = nil, anchor: (() -> NSRect)? = nil, mount: ((any LoomPageView, Bool) -> Void)? = nil) {
        if result == nil, loomHost == nil { return }
        if case .previous? = result { disposable.set(nil); loomHost?.screen.handle("typed"); return }
        container = view
        self.relativeView = relativeView
        self.position = position
        (presentationViewport, self.anchor, self.mount) = (viewport, anchor, mount)

        let region = viewport?() ?? view.bounds
        let initialSize = NSSize(width: fullWidthInset.map { max(0, region.width - $0 * 2) } ?? (getHeight == nil && position == .above && LoomSkinHost.token("suggestionsLayout", screen: "chat.inputcontext") == 1 ? region.width : relativeView.bounds.width), height: region.height)
        let loomKind = InputContextEntry.kind(of: result)
        if loomKind != nil, !attemptedLoom {
            attemptedLoom = true
            loomHost = InputContextLoomHost(context: context, chatInteraction: chatInteraction, highlightOnly: highlightInsteadOfSelect,
                                            widgetHeights: loomRecords.widgetHeights, frame: NSRect(origin: .zero, size: initialSize))
            loomHost?.connect(to: self)
        }
        guard let host = loomHost else { return }
        var currentResult = result
        let context = context, chatInteraction = chatInteraction, loomRecords = loomRecords
        let entriesValue = Promise<[InputContextEntry]>()
        loadMoreDisposable.set(nil)
        let inlinePaging = Atomic<Bool>(value: false)
        let loadInlinePage: () -> Void = { [weak self] in
            guard let self, case let .contextRequestResult(peer, oldCollection?)? = currentResult, let nextOffset = oldCollection.nextPageOffset else { return }
            self.loadMoreDisposable.set((context.inlineResults(bot: oldCollection.botId, chat: self.chatInteraction.peerId, query: oldCollection.query, offset: nextOffset) |> delay(inlineNextPageDelay, queue: Queue.mainQueue())).start(next: { [weak self] collection in
                guard let self, let collection else { return }
                currentResult = .contextRequestResult(peer, oldCollection.withAdditionalCollection(collection))
                _ = inlinePaging.swap(true)
                entriesValue.set(self.entries(for: currentResult, initialSize: initialSize, chatInteraction: chatInteraction))
            }))
        }

        entriesValue.set(entries(for: result, initialSize: initialSize, chatInteraction: chatInteraction))
        let animatesInLiteMode = isHostedByChatComposer
        let reduceMotion = Platform.current.accessibility.reduceMotion
        let makeSignal = combineLatest(queue: prepareQueue, entriesValue.get(), appearanceSignal) |> map { entries, appearance -> InputContextLoomRows? in
            guard let loomKind else { loomRecords.clear(); return nil }
            return loomRecords.rows(entries, kind: loomKind, context: context, appearance: appearance, width: initialSize.width,
                                    animatesInLiteMode: animatesInLiteMode, reduceMotion: reduceMotion)
        } |> deliverOnMainQueue

        disposable.set(makeSignal.start(next: { [weak self, weak view, weak relativeView] rows in
            guard let self, relativeView != nil, let view else { return }
            let popup = host.screen.platformView
            self.place(host, motion: animated ? "popup" : .null)
            if let rows, !rows.entries.isEmpty {
                if popup.superview !== view {
                    if let mount { mount(popup, true) } else { view.attachSlot(popup, below: nil) }
                    guard popup.superview === view else { return }
                }
                host.update(rows, selectIndex: selectIndex, result: result, loadInlinePage: loomKind == "inline" ? loadInlinePage : nil, inlinePage: inlinePaging.swap(false))
                self.isPresented = true
                host.placed()
                self.installWindowHandlers()
            } else {
                self.stopPresentation()
                if animated, popup.superview != nil { host.leave() } else { self.remove(host) }
            }
        }))
    }

    public func entries(for result: ChatPresentationInputQueryResult?, initialSize: NSSize, chatInteraction: ChatInteraction) -> Signal<[InputContextEntry], NoError> {
        guard let result else { return .single([]) }
        return Signal { subscriber in
            var entries: [InputContextEntry] = []
            switch result {
            case let .mentions(peers):
                var seen: Set<EnginePeer.Id> = []
                for peer in peers where seen.insert(peer.id).inserted { entries.append(.peer(peer)) }
            case let .contextRequestResult(peer, results):
                let restriction = chatInteraction.presentation.peer.flatMap { permissionText(from: $0, for: .banSendInline, cachedData: chatInteraction.presentation.cachedData) }
                for row in inlineResultRows(results, bot: EnginePeer(peer), width: initialSize.width, restriction: restriction) {
                    switch row {
                    case let .restricted(text): entries.append(.inlineRestricted(text))
                    case let .switchPeer(bot, action): entries.append(.switchPeer(bot, action))
                    case let .webView(bot, webView): entries.append(.webView(botId: bot, text: webView.text, url: webView.url))
                    case let .result(collection, result): entries.append(.contextResult(collection, result, Int64(UInt32.random(in: .min ... .max)) | (Int64(entries.count) << 40)))
                    case let .media(collection, row, index): entries.append(.contextMediaResult(Int64(index), collection, row))
                    }
                }
            case let .commands(commands): entries = commands.map(InputContextEntry.command)
            case let .hashtags(query, hashtags, peer):
                if let peer = peer?._asPeer() as? TelegramChannel, peer.addressName != nil {
                    entries = [.quickSearchHashtag(query, nil), .quickSearchHashtag(query, .init(peer))]
                }
                entries += hashtags.map(InputContextEntry.hashtag)
            case let .shortcut(shortcuts, _):
                guard !shortcuts.isEmpty else { break }
                entries = [.setupQuickReplies] + shortcuts.map(InputContextEntry.shortcut)
            case let .stickers(stickers):
                if let peer = chatInteraction.presentation.peer, let text = permissionText(from: peer, for: .banSendStickers, cachedData: chatInteraction.presentation.cachedData) {
                    entries.append(.inlineRestricted(text)); break
                }
                for row in makeStickerEntries(stickers, initialSize: NSMakeSize(initialSize.width, 100), scale: System.backingScale) { entries.append(.sticker(row)) }
            case let .emoji(clues, animated, firstWord):
                if !clues.isEmpty || !animated.isEmpty {
                    entries.append(.emoji(clues, DeviceSettings.suggestSwapEmoji ? animated : [], firstWord))
                }
            case let .searchMessages(messages, suggestPeers, _):
                entries = suggestPeers.map(InputContextEntry.peer) + messages.0.map(InputContextEntry.message)
            case .previous: break
            }
            subscriber.putNext(entries)
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(prepareQueue)
    }

    deinit {
        disposable.dispose()
        loadMoreDisposable.dispose()
        viewWillRemove()
        loomHost?.screen.platformView.removeFromSuperview()
    }
}

struct InputContextLoomRows {
    var value: Value
    let kind: String
    var entries: [String: InputContextEntry]
    var peers: [EngineRawPeer]
    var widgetIds: Set<String> = []
    var frameRegistrations: [FrameSourceRegistration] = []
}

final class InputContextLoomWidgetHeights {
    private let heights = Atomic(value: [String: CGFloat]())
    static func key(_ collection: ChatContextResultCollection, _ result: ChatContextResult) -> String {
        "\(collection.botId.toInt64()):\(result.queryId):\(result.id)"
    }
    func height(_ key: String) -> CGFloat? { heights.with { $0[key] } }
    func set(_ height: CGFloat, for key: String) { _ = heights.modify { var next = $0; next[key] = height; return next } }
    func clear() { _ = heights.swap([:]) }
}

final class InputContextLoomRecordCache {
    struct Record {
        let value: Value
        let peer: EngineRawPeer?
        var widget = false
        var frameRegistrations: [FrameSourceRegistration] = []
    }

    private struct Presentation: Equatable {
        let appearance: Appearance
        let width: CGFloat
        let timeDifference: TimeInterval
        let day: Date?
        let timeZone: TimeZone?
        let allowsWidgets: Bool
        let animatesInLiteMode: Bool
        let reduceMotion: Bool
    }

    let widgetHeights = InputContextLoomWidgetHeights()
    private let cache = LoomSuggestionCache<InputContextEntry, Record>()
    private var presentation: Presentation?
    func clear() { cache.reset(); presentation = nil }

    func rows(_ entries: [InputContextEntry], kind: String, context: any AccountContextProtocol,
                     appearance: Appearance, width: CGFloat, animatesInLiteMode: Bool = false, reduceMotion: Bool = false) -> InputContextLoomRows {
        let calendar = kind == "searchMessages" ? Calendar.current : nil
        let current = Presentation(appearance: appearance, width: width, timeDifference: calendar == nil ? 0 : context.timeDifference,
                                   day: calendar?.startOfDay(for: Date()), timeZone: calendar?.timeZone,
                                   allowsWidgets: kind == "inline" && InputContextEntry.allowsWidgets,
                                   animatesInLiteMode: animatesInLiteMode, reduceMotion: reduceMotion)
        if current != presentation { clear(); presentation = current }
        return rows(entries, kind: kind, allowsWidgets: current.allowsWidgets) { entry, id, widgetHeight, revision in
            Self.buildRecord(entry, id: id, context: context,
                             width: width, timeDifference: current.timeDifference, allowsWidgets: current.allowsWidgets,
                             widgetHeight: widgetHeight, inlineRevision: revision,
                             animatesInLiteMode: animatesInLiteMode, reduceMotion: reduceMotion)
        }
    }

    func rows(_ entries: [InputContextEntry], kind: String,
                     allowsWidgets: Bool = false, build: (InputContextEntry, String, CGFloat?, Int64?) -> Record?) -> InputContextLoomRows {
        var rows = InputContextLoomRows(value: .null, kind: kind, entries: [:], peers: [])
        var values: [Value] = []
        cache.update(entries, identity: { $0.identity }, height: { entry in
            guard allowsWidgets, case let .contextResult(collection, result, _) = entry, case .widget = result.message else { return nil }
            return widgetHeights.height(InputContextLoomWidgetHeights.key(collection, result)).map { Double($0) }
        }, revision: { if case let .contextResult(_, _, version) = $0 { return version }; return nil },
        build: { build($0, $1, $2.map { CGFloat($0) }, $3) }, emit: { id, entry, record in
            values.append(record.value)
            rows.entries[id] = entry
            if record.widget { rows.widgetIds.insert(id) }
            if let peer = record.peer { rows.peers.append(peer) }
            if !record.frameRegistrations.isEmpty { rows.frameRegistrations.append(contentsOf: record.frameRegistrations) }
        })
        rows.value = .list(values)
        return rows
    }

    private static func buildRecord(_ entry: InputContextEntry, id: String,
                                    context: any AccountContextProtocol, width: CGFloat,
                                    timeDifference: TimeInterval, allowsWidgets: Bool, widgetHeight: CGFloat?, inlineRevision: Int64?,
                                    animatesInLiteMode: Bool, reduceMotion: Bool) -> Record? {
        var peer: EngineRawPeer?
        var frameRegistrations: [FrameSourceRegistration] = []
        let suggestion: LoomSuggestion
        var widget = false
        switch entry {
        case let .emoji(clues, animated, first):
            let still = context.isLite(.emoji) || reduceMotion
            suggestion = .emoji(clues, animated.map { file in
                let reg = EmojiFrames.register(file: file, context: context, textColor: theme.colors.text)
                if let reg { frameRegistrations.append(reg.registration) }
                return LoomSuggestion.emoji(media: reg?.source(.loop, still: still), tint: reg?.tint?.loomSRGBHex(uppercase: false),
                                            custom: file.customEmojiText, sticker: file.stickerText, premium: file.isPremiumEmoji)
            }, first)
        case .setupQuickReplies: suggestion = .replies
        case let .shortcut(item):
            let preview = chatListPreviewText(context: context, for: item.topMessage._asMessage())
            var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
            let spans = ChatTextSpans(preview: preview).displayRecords(emojis: &emojis)
            let frames = emojis.compactMapValues { emoji -> Value? in
                guard let frame = EmojiFrames.register(fileId: emoji.fileId, file: emoji.file, context: context, explicitColor: emoji.color) else { return nil }
                frameRegistrations.append(frame.registration)
                return ["key": .string(frame.key), "ink": frame.tint.map { .string(ChatTextSpans.loomColor($0)) } ?? .null]
            }
            let peer = context.myPeer
            let value = LoomSuggestion.shortcut(item.shortcut, preview.text, spans, Int(item.totalCount)).record(id, avatar: peer.map { LoomPeerAvatars.name($0.id) })
            guard case let .record(fields) = value else { return nil }
            return Record(value: .record(fields.merging(LoomRecord(["emojiFrames": .record(LoomRecord(frames)), "liteEmoji": .bool(context.isLite(.emoji))]))),
                          peer: peer, frameRegistrations: frameRegistrations)
        case let .sticker(row):
            guard !row.sizes.isEmpty else { return nil }
            let still = (context.isLite(.stickers) && !animatesInLiteMode) || reduceMotion
            let cells = zip(row.sizes, row.results).map { size, item -> Value in
                let reg = EmojiFrames.register(file: item.file, context: context)
                if let reg { frameRegistrations.append(reg.registration) }
                return LoomSuggestion.cell(revision: item.file.fileId.hashValue, width: size.width, height: size.height,
                                           text: item.file.stickerText, set: item.file.stickerReference != nil,
                                           media: reg?.source(.loop, still: still))
            }
            suggestion = .grid(cells, width, row.maxCount, System.backingScale)
        case let .contextMediaResult(_, _, row):
            let still = context.isLite(.stickers) || reduceMotion
            let cells = zip(row.sizes, row.entries).map { size, item -> Value in
                switch item {
                case .gif: return LoomSuggestion.cell(revision: item.hashValue, width: size.width, height: size.height, gif: true)
                case .photo: return LoomSuggestion.cell(revision: item.hashValue, width: size.width, height: size.height)
                case let .sticker(_, file):
                    let reg = EmojiFrames.register(file: file, context: context)
                    if let reg { frameRegistrations.append(reg.registration) }
                    return LoomSuggestion.cell(revision: item.hashValue, width: size.width, height: size.height,
                                               text: file.stickerText, animated: file.isAnimatedSticker,
                                               media: reg?.source(.loop, still: still))
                }
            }
            suggestion = .grid(cells, width, nil, System.backingScale)
        case let .inlineRestricted(text): suggestion = .restricted(text)
        case let .switchPeer(_, action): suggestion = .switchPeer(action.text)
        case let .webView(_, text, _): suggestion = .webView(text)
        case let .contextResult(_, result, _):
            let revision = String(inlineRevision ?? 0)
            if allowsWidgets, case let .widget(item, caption, _, _) = result.message {
                widget = true
                suggestion = .widget(result.title, caption, Int(item.width), Int(item.height), widgetHeight.map { Double($0) }, revision)
            } else {
                var fallback: String?, audio: InlineResultItem.Audio?
                let item = InlineResultItem(result)
                if case let .fallback(text) = item { fallback = text }
                if case let .audio(track) = item { audio = track }
                suggestion = .inline(result.title, result.description, fallback, audio != nil, audio?.file.map { _ in String(result.maybeId) }, revision)
            }
        case let .peer(person):
            peer = person
            suggestion = .peer(person.displayTitle, (person as? TelegramUser)?.addressName, person.isScam, person.isFake, person.isVerified || person.verificationIconFileId != nil)
        case let .command(command):
            peer = command.peer._asPeer()
            suggestion = .command(command.command.text, command.command.description)
        case let .hashtag(tag): suggestion = .hashtag(tag)
        case let .quickSearchHashtag(tag, channel):
            peer = channel?._asPeer()
            suggestion = .quickHashtag(tag, channel != nil, channel?.addressName)
        case let .message(message):
            guard let author = message.chatPeer(context.peerId) else { return nil }
            var color: Int?
            peer = author
            let main = coreMessageMainPeer(message)
            if let channel = main as? TelegramChannel, case .broadcast = channel.info { peer = channel }
            else if main is TelegramChannel || main is TelegramGroup, context.peerId != author.id { color = Int(author.id.id._internalGetInt64Value()) }
            let text = message.restrictedText(context.contentSettings) ?? pullText(from: message).string as String
            let detail = ChatListPreviewText(text.isEmpty ? serviceMessageText(message, context: context).0 : text).previewPrefix(lines: 1).text
            suggestion = .message(peer?.displayTitle ?? "", detail, color, Int(message.timestamp), timeDifference, LoomDateSettings.value)
        }
        return Record(value: suggestion.record(id, avatar: peer.map { LoomPeerAvatars.name($0.id) }), peer: peer,
                      widget: widget, frameRegistrations: frameRegistrations)
    }
}
