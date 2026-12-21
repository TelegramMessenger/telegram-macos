import ChatCore
import LoomTelegramAPI
import LoomCore
import InputDataUI
import InputView
import LockdownMode
import Cocoa
import ChatPermissions
import SwiftSignalKit
import LoomAppKit
import Postbox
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
    case switchPeer(PeerId, ChatContextResultSwitchPeer)
    case webView(botId: PeerId, text: String, url: String)
    case message(Message)
    case peer(Peer)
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
        case nil: return nil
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

public final class InputContextHelper: NSObject {
    private let disposable = MetaDisposable(), loadMoreDisposable = MetaDisposable()
    private let highlightInsteadOfSelect: Bool
    private let context: any AccountContextProtocol
    private let chatInteraction: any InputContextInteraction
    private let loomRecords = InputContextLoomRecordCache()
    private var loomHost: InputContextLoomHost?
    private var attemptedLoom = false
    private var isPresented = false
    private weak var container: NSView?
    private weak var relativeView: NSView?
    private weak var composerView: NSView?
    private weak var handlerWindow: Window?
    private var position: InputContextPosition = .above
    private var presentationViewport: (() -> NSRect)?

    var isHostedByChatComposer: Bool { composerView != nil }

    public var updatedSize: ((NSSize, Bool) -> Void)?
    public var getHeight: (() -> CGFloat)?
    public var fullWidthInset: CGFloat?
    public var didScroll: (() -> Void)?
    public var onDisappear: (() -> Void)?
    public var onSearchMessageSelected: ((Message) -> Void)?

    public init(chatInteraction: any InputContextInteraction, highlightInsteadOfSelect: Bool = false) {
        self.chatInteraction = chatInteraction
        self.context = chatInteraction.context
        self.highlightInsteadOfSelect = highlightInsteadOfSelect
        super.init()
    }

    public var accessoryView: NSView? {
        guard let view = loomHost?.view, view.superview != nil else { return nil }
        return view
    }

    private func navKey(_ name: String) -> Bool { loomHost?.navKey(name) ?? false }

    private func installWindowHandlers() {
        removeWindowHandlers()
        let window = (container?.window as? Window) ?? context.window
        handlerWindow = window

        let directions: [(KeyboardKey, String)] = [(.DownArrow, "down"), (.UpArrow, "up"), (.LeftArrow, "left"), (.RightArrow, "right")]
        for (key, direction) in directions {
            let vertical = key == .UpArrow || key == .DownArrow
            window.set(handler: { [weak self] _ in
                guard let self, self.isPresented else { return vertical ? .rejected : .invokeNext }
                if self.navKey(direction) || vertical { return .invoked }
                return self.loomHost?.resultKind == "emoji" ? .rejected : .invokeNext
            }, with: self, for: key, priority: .modal)
            window.set(handler: { _ in .invokeNext }, with: self, for: key, priority: .modal, modifierFlags: [.command])
        }

        window.set(handler: { [weak self] event -> KeyHandlerResult in
            guard let self else { return .invokeNext }
            if self.isHostedByChatComposer, ChatInputPanelHooks.shared.isSilentSendShortcut(event) { return .rejected }
            if self.context.isInGlobalSearch || !self.isPresented { return .rejected }
            return self.navKey("return") ? .invoked : .rejected
        }, with: self, for: .Return, priority: .modal)

        let commands: [(KeyboardKey, String, KeyHandlerResult)] = [(.Tab, "tab", .invokeNext), (.Escape, "escape", .rejected)]
        for (key, name, fallback) in commands {
            window.set(handler: { [weak self] _ in
                guard let self, self.isPresented else { return fallback }
                return self.navKey(name) ? .invoked : fallback
            }, with: self, for: key, priority: .modal)
        }
    }

    private func removeWindowHandlers() {
        handlerWindow?.removeAllHandlers(for: self)
        handlerWindow = nil
    }

    private func anchorFrame(for relativeView: NSView, in container: NSView) -> NSRect {
        var frame = relativeView.convert(relativeView.bounds, to: container)
        if let inset = fullWidthInset {
            let viewport = presentationViewport?() ?? container.bounds
            frame.origin.x = viewport.minX + inset
            frame.size.width = max(0, viewport.width - inset * 2)
        }
        return frame
    }

    private func layout(_ host: InputContextLoomHost, container: NSView, anchor: NSView, animated: Bool) {
        let relativeRect = anchorFrame(for: anchor, in: container)
        if host.view.frame.width != relativeRect.width {
            host.view.setFrameSize(NSSize(width: relativeRect.width, height: host.view.frame.height))
        }
        let viewport = presentationViewport?()
        let geometry = host.geometry(containerHeight: viewport?.height ?? container.frame.height, containerBottom: viewport?.maxY ?? container.bounds.maxY,
                                     anchor: relativeRect, anchorHeight: anchor.frame.height,
                                     explicitHeight: getHeight?(), fullWidth: fullWidthInset != nil, above: position == .above)
        let size = NSSize(width: relativeRect.width, height: geometry.height)
        host.view._change(size: size, animated: animated && geometry.resizeDuration > 0 && host.view.layer?.opacity != 0,
                          duration: geometry.resizeDuration)
        host.view._change(pos: NSPoint(x: relativeRect.minX, y: geometry.y), animated: animated,
                          duration: 0.4, timingFunction: .spring, forceAnimateIfHasAnimation: true)
        updatedSize?(size, animated)
    }

    public func updateLayout(animated: Bool) {
        guard isPresented, let host = loomHost, let container, let relativeView, host.view.superview === container else { return }
        layout(host, container: container, anchor: relativeView, animated: animated)
    }

    public func viewWillRemove() {
        if isPresented { onDisappear?() }
        removeWindowHandlers()
    }

    public func dismiss() {
        disposable.set(nil)
        loadMoreDisposable.set(nil)
        guard let host = loomHost, host.view.superview != nil else { return }
        stopPresentation()
        host.view.removeFromSuperview()
        host.clear()
    }

    private func stopPresentation() {
        let wasPresented = isPresented
        isPresented = false
        if wasPresented { onDisappear?() }
        removeWindowHandlers()
    }

    public func context(with result: ChatPresentationInputQueryResult?, for view: NSView, relativeView: NSView, position: InputContextPosition = .above, selectIndex: Int? = nil, animated: Bool,
                        viewport: (() -> NSRect)? = nil, mount: ((NSView) -> Void)? = nil, composerView: NSView? = nil) {
        if result == nil, loomHost == nil { return }
        container = view
        self.relativeView = relativeView
        self.composerView = composerView
        self.position = position
        presentationViewport = viewport

        let relativeRect = anchorFrame(for: relativeView, in: view)
        let initialSize = NSSize(width: relativeRect.width, height: viewport?().height ?? view.frame.height)
        let loomKind = InputContextEntry.kind(of: result)
        if loomKind != nil, !attemptedLoom {
            attemptedLoom = true
            loomHost = InputContextLoomHost(context: context, chatInteraction: chatInteraction, highlightOnly: highlightInsteadOfSelect,
                                            widgetHeights: loomRecords.widgetHeights, frame: NSRect(origin: .zero, size: initialSize)) { [weak self] in
                self?.onSearchMessageSelected?($0)
            }
            loomHost?.connect(to: self)
        }
        guard let host = loomHost else { return }
        var currentResult = result
        let context = context, chatInteraction = chatInteraction, loomRecords = loomRecords
        let entriesValue = Promise<[InputContextEntry]>()
        loadMoreDisposable.set(nil)
        let inlinePaging = Atomic<Bool>(value: false)
        let loadInlinePage: () -> Void = { [weak self] in
            guard let self, case let .contextRequestResult(peer, oldCollection?)? = currentResult, let nextOffset = oldCollection.nextOffset else { return }
            self.loadMoreDisposable.set((ChatCoreHooks.inlineResults(context, oldCollection.botId, self.chatInteraction.peerId, oldCollection.query, nextOffset) |> delay(0.5, queue: Queue.mainQueue())).start(next: { [weak self] collection in
                guard let self, let collection else { return }
                let newResult = ChatPresentationInputQueryResult.contextRequestResult(peer, oldCollection.withAdditionalCollection(collection))
                currentResult = newResult
                _ = inlinePaging.swap(true)
                entriesValue.set(self.entries(for: newResult, initialSize: initialSize, chatInteraction: chatInteraction))
            }))
        }

        entriesValue.set(entries(for: result, initialSize: initialSize, chatInteraction: chatInteraction))
        let makeSignal = combineLatest(queue: prepareQueue, entriesValue.get(), appearanceSignal) |> map { entries, appearance -> InputContextLoomRows? in
            guard let loomKind else { loomRecords.clear(); return nil }
            return loomRecords.rows(entries, kind: loomKind, context: context, appearance: appearance, width: initialSize.width)
        } |> deliverOnMainQueue

        disposable.set(makeSignal.start(next: { [weak self, weak view, weak relativeView] rows in
            guard let self, let relativeView, let view else { return }
            let popup = host.view
            let relativeRect = self.anchorFrame(for: relativeView, in: view)
            if let rows, !rows.entries.isEmpty {
                if !self.isPresented {
                    popup.setFrameOrigin(relativeRect.origin)
                    popup.layer?.opacity = 0
                }
                if popup.frame.width != relativeRect.width {
                    popup.setFrameSize(NSSize(width: relativeRect.width, height: popup.frame.height))
                }
                host.update(rows, selectIndex: selectIndex, result: result, loadInlinePage: loomKind == "inline" ? loadInlinePage : nil, inlinePage: inlinePaging.swap(false))
                if popup.superview !== view {
                    if let mount {
                        mount(popup)
                        guard popup.superview === view else { return }
                    } else if let composer = self.composerView {
                        view.addSubview(popup, positioned: .below, relativeTo: composer)
                    } else {
                        view.addSubview(popup)
                    }
                }
                self.isPresented = true
                self.layout(host, container: view, anchor: relativeView, animated: animated)
                host.placed()
                self.installWindowHandlers()
                popup._change(opacity: 1, animated: animated)
            } else {
                self.stopPresentation()
                guard popup.superview != nil else { host.clear(); return }
                if animated {
                    popup._change(pos: relativeRect.origin, animated: true, removeOnCompletion: false, duration: 0.4,
                                  timingFunction: .spring, forceAnimateIfHasAnimation: true, completion: { [weak self, weak host] _ in
                        guard self?.isPresented != true, let host else { return }
                        host.view.removeFromSuperview()
                        host.clear()
                    })
                    popup._change(opacity: 0, animated: true)
                } else {
                    popup.removeFromSuperview()
                    host.clear()
                }
            }
        }))
    }

    public func entries(for result: ChatPresentationInputQueryResult?, initialSize: NSSize, chatInteraction: any InputContextInteraction) -> Signal<[InputContextEntry], NoError> {
        guard let result else { return .single([]) }
        return Signal { subscriber in
            var entries: [InputContextEntry] = []
            switch result {
            case let .mentions(peers):
                var seen: Set<PeerId> = []
                for peer in peers where seen.insert(peer.id).inserted { entries.append(.peer(peer)) }
            case let .contextRequestResult(peer, results):
                if let peer = chatInteraction.presentation.peer, let text = permissionText(from: peer, for: .banSendInline) {
                    entries.append(.inlineRestricted(text)); break
                }
                guard let results else { break }
                if let switchPeer = results.switchPeer { entries.append(.switchPeer(results.botId, switchPeer)) }
                if let webView = results.webView { entries.append(.webView(botId: results.botId, text: webView.text, url: webView.url)) }
                let hasWidgets = results.results.contains { if case .widget = $0.message { return true }; return false }
                switch hasWidgets ? .list : results.presentation {
                case .list:
                    for result in results.results { entries.append(.contextResult(results, result, Int64(arc4random()) | (Int64(entries.count) << 40))) }
                case .media:
                    guard let reference = PeerReference(peer) else { break }
                    for (index, row) in makeMediaEnties(results.results, peer: reference, isSavedGifs: false, initialSize: NSMakeSize(initialSize.width, 100)).enumerated() where !row.results.isEmpty {
                        entries.append(.contextMediaResult(Int64(index), results, row))
                    }
                }
            case let .commands(commands): entries = commands.map(InputContextEntry.command)
            case let .hashtags(query, hashtags, peer):
                if let peer = peer?._asPeer() as? TelegramChannel, peer.addressName != nil {
                    entries.append(.quickSearchHashtag(query, nil))
                    entries.append(.quickSearchHashtag(query, .init(peer)))
                }
                entries += hashtags.map(InputContextEntry.hashtag)
            case let .shortcut(shortcuts, _):
                guard !shortcuts.isEmpty else { break }
                entries = [.setupQuickReplies] + shortcuts.map(InputContextEntry.shortcut)
            case let .stickers(stickers):
                if let peer = chatInteraction.presentation.peer, let text = permissionText(from: peer, for: .banSendStickers, cachedData: chatInteraction.presentation.cachedData) {
                    entries.append(.inlineRestricted(text)); break
                }
                for row in makeStickerEntries(stickers, initialSize: NSMakeSize(initialSize.width, 100)) { entries.append(.sticker(row)) }
            case let .emoji(clues, animated, firstWord):
                if !clues.isEmpty || !animated.isEmpty {
                    entries.append(.emoji(clues, FastSettings.suggestSwapEmoji ? animated : [], firstWord))
                }
            case let .searchMessages(messages, suggestPeers, _):
                for peer in suggestPeers { entries.append(.peer(peer)) }
                for message in messages.0 { entries.append(.message(message)) }
            }
            subscriber.putNext(entries)
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(prepareQueue)
    }

    deinit {
        disposable.dispose()
        loadMoreDisposable.dispose()
        removeWindowHandlers()
        loomHost?.view.removeFromSuperview()
    }
}

struct InputContextLoomRows {
    var value: Value
    let kind: String
    var entries: [String: InputContextEntry]
    var peers: [Peer]
    var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
    var widgetIds: Set<String> = []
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
        let peer: Peer?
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

    let widgetHeights = InputContextLoomWidgetHeights()
    private let cache = LoomSuggestionCache<InputContextEntry, Record>()
    private var presentation: Presentation?
    func clear() { cache.reset(); presentation = nil }

    func rows(_ entries: [InputContextEntry], kind: String, context: any AccountContextProtocol,
                     appearance: Appearance, width: CGFloat) -> InputContextLoomRows {
        let calendar = kind == "searchMessages" ? Calendar.current : nil
        let current = Presentation(appearance: appearance, width: width, timeDifference: calendar == nil ? 0 : context.timeDifference,
                                   day: calendar?.startOfDay(for: Date()), timeZone: calendar?.timeZone,
                                   allowsWidgets: kind == "inline" && InputContextEntry.allowsWidgets)
        if current != presentation { clear(); presentation = current }
        return rows(entries, kind: kind, allowsWidgets: current.allowsWidgets) { entry, id, widgetHeight, revision in
            Self.buildRecord(entry, id: id, context: context,
                             width: width, timeDifference: current.timeDifference, allowsWidgets: current.allowsWidgets,
                             widgetHeight: widgetHeight, inlineRevision: revision)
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
            if !record.emojis.isEmpty { rows.emojis.merge(record.emojis) { _, new in new } }
        })
        rows.value = .list(values)
        return rows
    }

    private static func buildRecord(_ entry: InputContextEntry, id: String,
                                    context: any AccountContextProtocol, width: CGFloat,
                                    timeDifference: TimeInterval, allowsWidgets: Bool, widgetHeight: CGFloat?, inlineRevision: Int64?) -> Record? {
        var peer: Peer?
        var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
        let suggestion: LoomSuggestion
        var widget = false
        switch entry {
        case let .emoji(clues, animated, first):
            suggestion = .emoji(clues, animated.map {
                LoomSuggestion.emoji(file: InputContextLoomMedia.clueFile($0), custom: $0.customEmojiText, sticker: $0.stickerText, premium: $0.isPremiumEmoji)
            }, first)
        case .setupQuickReplies: suggestion = .replies
        case let .shortcut(item):
            let preview = chatListPreviewText(account: context.account, for: item.topMessage._asMessage())
            peer = context.myPeer
            suggestion = .shortcut(item.shortcut, preview.text, ChatTextSpans(preview: preview).displayRecords(emojis: &emojis), Int(item.totalCount))
        case let .sticker(row):
            guard !row.sizes.isEmpty else { return nil }
            let cells = zip(row.sizes, row.results).map { size, item in
                LoomSuggestion.cell(revision: item.file.fileId.hashValue, width: size.width, height: size.height,
                                    text: item.file.stickerText, set: item.file.stickerReference != nil)
            }
            suggestion = .grid(cells, width, row.maxCount, System.backingScale)
        case let .contextMediaResult(_, _, row):
            let cells = zip(row.sizes, row.entries).map { size, item -> Value in
                switch item {
                case .gif: return LoomSuggestion.cell(revision: item.hashValue, width: size.width, height: size.height, gif: true)
                case .photo: return LoomSuggestion.cell(revision: item.hashValue, width: size.width, height: size.height)
                case let .sticker(_, file): return LoomSuggestion.cell(revision: item.hashValue, width: size.width, height: size.height, text: file.stickerText, animated: file.isAnimatedSticker)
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
                let item = InputContextLoomInlineItem(result)
                var fallback: String?, audio: String?
                if case let .fallback(text) = item { fallback = text }
                if item.isAudio, case .internalReference = result { audio = String(result.maybeId) }
                suggestion = .inline(result.title, result.description, fallback, item.isAudio, audio, revision)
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
            let text = pullText(from: message).string as String
            let detail = (text.isEmpty ? serviceMessageText(message, account: context.account).0 : text).previewPrefix(lines: 1)
            suggestion = .message(peer?.displayTitle ?? "", detail, color, Int(message.timestamp), timeDifference, LoomDateSettings.value)
        }
        return Record(value: suggestion.record(id, avatar: peer.map { LoomPeerAvatars.name($0.id) }), peer: peer, emojis: emojis, widget: widget)
    }
}
