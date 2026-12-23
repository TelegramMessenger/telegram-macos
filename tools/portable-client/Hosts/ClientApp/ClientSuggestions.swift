import CLoomHost
import Foundation
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore

struct ChatPresentationInterfaceState {
    enum State { case normal, editing }
    struct BotMenu { let revealed: Bool }

    let effectiveInput: ChatTextInputState
    let state: State
    let botMenu: BotMenu? = nil
}

enum ChatPresentationInputQuery: Equatable {
    case none, hashtag(String), mention(query: String, includeRecent: Bool), command(String), contextRequest(addressName: String, query: String), emoji(String, firstWord: Bool), stickers(String)
}

final class ClientSuggestions: LoomSuggestionTarget {
    enum Entry: Equatable {
        case peer(EnginePeer)
        case command(EnginePeer, BotCommand)
        case hashtag(String)
        case emoji([String], [TelegramMediaFile], Bool)
        case stickers([TelegramMediaFile], Int)
        case result(ChatContextResult)
        case tiles(ClientInlineResults.Tiles)
        case start(ChatContextResultSwitchPeer)
        case restricted(String)

        var peer: Peer? {
            switch self {
            case let .peer(peer), let .command(peer, _): return peer._asPeer()
            default: return nil
            }
        }

        var identity: String {
            switch self {
            case let .peer(peer): return "peer.\(peer.id.toInt64())"
            case let .command(peer, command): return "command.\(peer.id.toInt64()).\(command.text)"
            case let .hashtag(tag): return "hashtag.\(tag)"
            case .emoji: return "emoji"
            case let .stickers(files, _): return "stickers.\(files.first?.fileId.id ?? 0)"
            case let .result(result): return "result.\(result.id.hashValue)"
            case let .tiles(tiles): return "tiles.\(tiles.results.first?.id.hashValue ?? 0)"
            case .start: return "start"
            case .restricted: return "restricted"
            }
        }
    }

    struct Actions {
        let authors: () -> [PeerId]
        let replace: (Updated_ChatTextInputState) -> Void
        let command: (String) -> Void
        let sticker: (_ file: TelegramMediaFile, _ silent: Bool) -> Void
        let result: (_ result: ChatContextResult, _ bot: PeerId) -> Void
        let start: (_ bot: PeerId, _ parameter: String) -> Void
    }

    private struct Shown {
        let kind: String
        let entries: [Entry]
        var isContinued = false
    }

    static let name = "suggestions"
    private static let inset: CGFloat = 12, gap: CGFloat = 10, shadow: CGFloat = 20, tile: CGFloat = 80
    private static let media = "inputContextMedia:", clue = "inputContextClue:"

    unowned let app: ClientApp
    private let account: Account
    let engine: TelegramEngine
    private let media: ClientMedia
    private let avatars: ClientAvatars
    private let suggests: Signal<Bool, NoError>
    private let actions: Actions
    private let records = LoomSuggestionCache<Entry, Value>()
    private let searching = MetaDisposable()
    private let paging = MetaDisposable()
    private var inline: ClientInlineResults?
    private var isPaging = false
    private var query = ChatPresentationInputQuery.none
    private var input = ChatTextInputState()
    private var place: PeerAndThreadId?
    private var rows: [String: Entry] = [:]
    private var area = CGSize.zero
    private var shown: Shown?
    private(set) var isShown = false
    private(set) var screen: Screen!

    init(_ app: ClientApp, account: Account, engine: TelegramEngine, media: ClientMedia, avatars: ClientAvatars, preferences: ClientPreferences, actions: Actions) throws {
        (self.app, self.account, self.engine, self.media, self.avatars, self.actions, suggests) = (app, account, engine, media, avatars, actions, preferences.suggestsEmoji)
        let backend = ClientSuggestionBackend(engine, preferences)
        screen = try app.screen("chat.inputcontext", background: "#00000000", backend: { _ in backend }, libraries: { [weak self, weak app] libraries in
            self?.bindSuggestions(libraries)
            self?.bind(libraries)
            libraries.implementAsync("ui.menu") { arguments, call in
                let choices = (arguments.first?.asList ?? []).filter { $0.fields?["id"]?.asString == "silent" }
                app?.choose(choices) { call.reply($0) }
            }
        })
        screen.resized = { [weak self] size in
            guard let self, isShown, let shown, abs(size.width + Self.inset * 2 - area.width) > 0.5 else { return }
            area.width = size.width + Self.inset * 2
            DispatchQueue.main.async { [weak self] in
                guard let self, isShown else { return }
                present(shown.kind == "inline" && inline != nil ? Shown(kind: shown.kind, entries: listed()) : shown)
            }
        }
        screen.settled = { [weak self] in
            self?.loadMore()
            return false
        }
        screen.draw { [weak self] in self?.draw($0, $1, $2) ?? false }
    }

    deinit {
        searching.dispose()
        paging.dispose()
    }

    private func bind(_ libraries: LoomLibraries) {
        libraries.implementAction("ui.commitMedia") { [weak self] arguments, _ in
            guard let self, arguments.count == 5, !arguments[4].isTruthy, let (entry, cell) = entry(arguments[1].text), let cell else { return }
            switch entry {
            case let .stickers(files, _): if files.indices.contains(cell) { actions.sticker(files[cell], arguments[3].isTruthy) }
            case let .tiles(tiles): if let inline, tiles.results.indices.contains(cell) { actions.result(tiles.results[cell], inline.bot) }
            default: break
            }
        }
        libraries.implementAction("ui.scrollTop") { [weak self] _, _ in self?.scroll { _, _ in 0 } }
        libraries.implementAction("ui.reveal") { [weak self] arguments, _ in self?.reveal(arguments.first?.text ?? "") }
        libraries.implementAction("ui.revealMinimal") { [weak self] arguments, _ in self?.reveal(arguments.first?.text ?? "") }
    }

    func show(_ composed: Updated_ChatTextInputState, in place: PeerAndThreadId?, isEditing: Bool, area: CGSize) {
        let input = composed.textInputState(), state = ChatPresentationInterfaceState(effectiveInput: input, state: isEditing ? .editing : .normal)
        let query = place == nil ? .none : inputContextQueryForChatPresentationIntefaceState(state, includeContext: !isEditing)
        self.area = area
        defer { self.input = input }
        guard query != self.query || place != self.place else { return }
        let isContinued = place == self.place && Self.kind(query) == Self.kind(self.query)
        (self.query, self.place) = (query, place)
        paging.set(nil)
        isPaging = false
        guard let place, let found = entries(query, place, composed) else {
            searching.set(nil)
            return hide()
        }
        if !isContinued { hide() }
        searching.set((found |> deliverOnMainQueue).start(next: { [weak self] in self?.present($0) }))
    }

    func key(_ name: String) -> Bool {
        let names = ["up": "up", "down": "down", "left": "left", "right": "right", "enter": "return", "tab": "tab", "escape": "escape"]
        guard isShown, let key = names[name] else { return false }
        if name == "escape" {
            _ = screen.send("navKey", ["escape", .string(input.inputText)])
            searching.set(nil)
            hide()
            return true
        }
        let isSelected = !screen.value("selected").text.isEmpty, kind = screen.value("kind").text
        guard name == "up" || name == "down" || isSelected && (kind == "emoji" || kind == "stickers" || name == "enter" || name == "tab") else { return false }
        if kind == "emoji", name != "up", name != "down", (screen.value("cell").asInt ?? -1) < 0 { return false }
        return screen.send("navKey", [.string(key), ""])
    }

    private static func kind(_ query: ChatPresentationInputQuery) -> String {
        switch query {
        case .none: return ""
        case .contextRequest: return "inline"
        case .hashtag: return "hashtags"
        case .mention: return "mentions"
        case .command: return "commands"
        case .emoji: return "emoji"
        case .stickers: return "stickers"
        }
    }

    static func matches(_ peer: Peer, _ query: String) -> Bool { query.isEmpty || peer.indexName.matchesByTokens(query) || peer.addressName?.lowercased().hasPrefix(query) == true }

    static func ordered(_ peers: [Peer], by authors: [PeerId]) -> [Peer] {
        let places = Dictionary(authors.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<PeerId>()
        return peers.filter { seen.insert($0.id).inserted }.sorted {
            let left = places[$0.id] ?? .max, right = places[$1.id] ?? .max
            return left == right ? $0.debugDisplayTitle < $1.debugDisplayTitle : left < right
        }
    }

    private func entries(_ query: ChatPresentationInputQuery, _ place: PeerAndThreadId, _ composed: Updated_ChatTextInputState) -> Signal<Shown, NoError>? {
        let kind = Self.kind(query), account = account, engine = engine
        switch query {
        case .none: return nil
        case let .contextRequest(name, text): return search(name, text, place, composed)
        case let .hashtag(text):
            let wanted = text.lowercased()
            return engine.messages.recentlyUsedHashtags() |> map { tags in Shown(kind: kind, entries: tags.filter { $0.lowercased().hasPrefix(wanted) }.map(Entry.hashtag)) }
        case let .mention(text, _):
            guard place.peerId.namespace != Namespaces.Peer.CloudUser, place.peerId.namespace != Namespaces.Peer.SecretChat else { return nil }
            let wanted = text.lowercased(), authors = actions.authors()
            return engine.peers.searchGroupMembers(peerId: place.peerId, query: text) |> map { members in
                let found = members.map { $0._asPeer() }.filter { $0.id != account.peerId && !$0.debugDisplayTitle.isEmpty && Self.matches($0, wanted) }
                return Shown(kind: kind, entries: Self.ordered(found, by: authors).map { .peer(EnginePeer($0)) })
            }
        case let .command(text):
            let wanted = text.lowercased()
            return engine.peers.peerCommands(id: place.peerId) |> map { list -> Shown in
                Shown(kind: kind, entries: list.commands.filter { $0.command.text.hasPrefix(wanted) }.map { .command($0.peer, $0.command) })
            }
        case let .stickers(emoji):
            let columns = max(1, Int((area.width - Self.inset * 2) / Self.tile)), postbox = account.postbox, sample = app.sample
            return stickerSettings(postbox: postbox) |> take(1) |> mapToSignal { settings -> Signal<Shown, NoError> in
                let scope: SearchStickersScope = settings.emojiStickerSuggestionMode == .none ? [] : settings.emojiStickerSuggestionMode == .all && !sample ? [.installed, .remote] : [.installed]
                return engine.stickers.searchStickers(query: nil, emoticon: [emoji], scope: scope) |> map { found in
                    let files = found.items.map(\.file)
                    return Shown(kind: kind, entries: stride(from: 0, to: files.count, by: columns).map { .stickers(Array(files[$0 ..< min($0 + columns, files.count)]), columns) })
                }
            }
        case let .emoji(text, isFirst): return emoji(text, isFirst, kind)
        }
    }

    private func search(_ name: String, _ text: String, _ place: PeerAndThreadId, _ composed: Updated_ChatTextInputState) -> Signal<Shown, NoError>? {
        guard place.peerId.namespace != Namespaces.Peer.SecretChat else { return nil }
        let state = ChatPresentationInterfaceState(effectiveInput: composed.textInputState(), state: .normal)
        let plain = entries(inputContextQueryForChatPresentationIntefaceState(state, includeContext: false), place, composed) ?? .single(Shown(kind: "", entries: []))
        let peer = engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: place.peerId)), strings = app.strings
        return combineLatest(bot(name), peer) |> deliverOnMainQueue |> mapToSignal { [weak self] bot, peer -> Signal<Shown, NoError> in
            guard let self, let bot else { return plain }
            if let ban = Self.banned(peer?._asPeer()) { return .single(Shown(kind: "inline", entries: [.restricted(strings.localized("Channel.Persmission.Denied.SendInline." + (ban.isPersonal ? "Forever" : "DefaultRestrictedText")))])) }
            let found = page(bot.id, place.peerId, text, "") |> deliverOnMainQueue |> map { [weak self] page -> Shown in
                self?.inline = page.map(ClientInlineResults.init)
                return Shown(kind: "inline", entries: self?.listed() ?? [])
            }
            return found |> delay(app.sample ? 0 : 0.4, queue: .mainQueue())
        }
    }

    private func listed() -> [Entry] {
        guard let inline else { return [] }
        let first = inline.switchPeer.map { [Entry.start($0)] } ?? []
        return first + (inline.isGrid ? ClientInlineResults.tiles(inline.results, width: area.width - Self.inset * 2).map(Entry.tiles) : inline.results.map(Entry.result))
    }

    private func loadMore() {
        guard isShown, !isPaging, let place, let inline, let next = inline.next, case let .contextRequest(_, text) = query, let scroller = screen.scroller,
              scroller.scrollOffset.y > 0, scroller.scrollOffset.y > scroller.maxScrollOffset - scroller.frame.height / 2 else { return }
        isPaging = true
        paging.set((page(inline.bot, place.peerId, text, next) |> deliverOnMainQueue).start(next: { [weak self] page in
            guard let self, isShown, let page else { return }
            self.inline?.append(page)
            isPaging = false
            present(Shown(kind: "inline", entries: listed(), isContinued: true))
        }))
    }

    private func emoji(_ text: String, _ isFirst: Bool, _ kind: String) -> Signal<Shown, NoError>? {
        guard !text.isEmpty else {
            guard !isFirst else { return nil }
            return recentUsedEmoji(postbox: account.postbox) |> map { Shown(kind: kind, entries: $0.emojies.isEmpty ? [] : [.emoji($0.emojies, [], false)]) }
        }
        let engine = engine, isComplete = text.utf16.count < 3, sample = app.sample
        let words = suggests |> take(1) |> mapToSignal { isOn -> Signal<[String], NoError> in
            guard isOn || !isFirst else { return .single([]) }
            if sample { return .single(ClientSample.emoji(text)) }
            return engine.stickers.searchEmojiKeywords(inputLanguageCode: Platform.current.input.keyboardLocale, query: text, completeMatch: isComplete) |> map { $0.flatMap(\.emoticons) }
        }
        let found = words |> mapToSignal { emoji -> Signal<Shown, NoError> in
            var seen = Set<String>()
            let emoji = emoji.filter { seen.insert($0).inserted }
            guard !emoji.isEmpty else { return .single(Shown(kind: kind, entries: [])) }
            let plain = Shown(kind: kind, entries: [.emoji(emoji, [], isFirst)])
            guard !sample else { return .single(plain) }
            return .single(plain) |> then(engine.stickers.searchEmoji(category: EmojiSearchCategories.Group(id: 0, title: "", identifiers: emoji, kind: .generic)) |> map { Shown(kind: kind, entries: [.emoji(emoji, $0.items, isFirst)]) })
        }
        return isFirst ? found |> delay(0.3, queue: .concurrentDefaultQueue()) : found
    }

    private func present(_ shown: Shown) {
        guard !shown.entries.isEmpty else { return hide() }
        self.shown = shown
        rows = [:]
        var values: [Value] = []
        records.update(shown.entries, identity: \.identity, height: { _ in nil }, revision: { _ in nil }, build: { [avatars] entry, id, _, _ in
            Self.suggestion(entry, width: Double(self.area.width - Self.inset * 2)).record(id, avatar: entry.peer.map(avatars.name))
        }, emit: { id, entry, value in
            rows[id] = entry
            values.append(value)
        })
        isShown = true
        let limit = max(40, min(floor((app.window?.size.height ?? 640) / 2), area.height - Self.gap)), width = Double(area.width - Self.inset * 2)
        func place(_ box: CGFloat) {
            let box = Double(box + Self.shadow)
            _ = screen.send("place", [[0, 0, .double(width), .double(box)], [0, .double(box + Double(Self.gap)), .double(width), 32], .double(Double(limit)), 0, true, .double(0.2), "easeOut"])
        }
        screen.show(["width": .double(width)])
        place(limit)
        _ = screen.send("update", [.list(values), .string(shown.kind), -1, .bool(!shown.isContinued), .string(input.inputText)])
        let rows = screen.value("rows").asList?.reduce(0) { $0 + ($1.fields?["height"]?.asDouble ?? 0) } ?? 0
        let height = min(CGFloat(rows), shown.kind == "emoji" ? min(limit, 120) : limit)
        place(height)
        _ = screen.send("placed")
        app.show([Self.name: .double(Double(height + Self.shadow))])
    }

    private static func suggestion(_ entry: Entry, width: Double) -> LoomSuggestion {
        switch entry {
        case let .peer(peer):
            let peer = peer._asPeer()
            return .peer(peer.debugDisplayTitle, (peer as? TelegramUser)?.addressName, peer.isScam, peer.isFake, peer.isVerified)
        case let .command(_, command): return .command(command.text, command.description)
        case let .hashtag(tag): return .hashtag(tag)
        case let .emoji(emoji, files, isFirst):
            return .emoji(emoji, files.map { LoomSuggestion.emoji(file: name($0), custom: $0.emojiText, sticker: $0.emojiText, premium: $0.isPremiumEmoji) }, isFirst)
        case let .stickers(files, columns):
            let side = floor(width / Double(columns))
            return .grid(files.map { LoomSuggestion.cell(revision: Int(truncatingIfNeeded: $0.fileId.id), width: side, height: side, text: $0.emojiText) }, width, columns, Screen.scale)
        case let .result(result): return .inline(result.title, result.description, ClientInlineResults.fallback(result), false, nil, String(result.id.hashValue))
        case let .tiles(tiles):
            return .grid(zip(tiles.results, tiles.widths).map { result, side in
                let file = ClientInlineResults.media(result) as? TelegramMediaFile, isSticker = file?.isSticker == true || file?.isAnimatedSticker == true
                return LoomSuggestion.cell(revision: result.id.hashValue, width: Double(side), height: Double(ClientInlineResults.rowHeight), gif: file != nil && !isSticker, text: isSticker ? file?.emojiText : nil, animated: isSticker ? file?.isAnimatedSticker : nil)
            }, width, nil, Screen.scale)
        case let .start(link): return .switchPeer(link.text)
        case let .restricted(text): return .restricted(text)
        }
    }

    private static func name(_ file: TelegramMediaFile) -> String { "\(file.fileId.namespace)_\(file.fileId.id)" }

    private func hide() {
        guard isShown else { return }
        (isShown, shown) = (false, nil)
        paging.set(nil)
        rows = [:]
        records.reset()
        _ = screen.send("clear")
        app.show([Self.name: 0])
    }

    private func scroll(_ target: (Element, Element) -> CGFloat?) {
        guard let scroller = screen.scroller else { return }
        var list: Element?
        scroller.forEachDescendant { if list == nil, $0.isLazy { list = $0 } }
        guard let list, let y = target(scroller, list) else { return }
        scroller.scrollOffset.y = min(max(0, y), scroller.maxScrollOffset)
        loom_host_redraw()
    }

    private func reveal(_ id: String) {
        scroll { scroller, list in
            let keys = screen.runtime.rowKeys(list), tops = list.rowOffsets
            guard let index = keys.firstIndex(where: { $0.text == id }), tops.indices.contains(index) else { return nil }
            let top = tops[index], bottom = index + 1 < tops.count ? tops[index + 1] : list.frame.height
            return top < scroller.scrollOffset.y ? top : max(scroller.scrollOffset.y, bottom - scroller.frame.height)
        }
    }

    private func entry(_ key: String) -> (Entry, Int?)? {
        if let entry = rows[key] { return (entry, nil) }
        guard let colon = key.lastIndex(of: ":"), let entry = rows[String(key[..<colon])] else { return nil }
        return (entry, Int(key[key.index(after: colon)...]))
    }

    private func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect) -> Bool {
        if avatars.draw(name, canvas, rect, on: screen) { return true }
        guard let prefix = [Self.media, Self.clue].first(where: name.hasPrefix) else { return false }
        guard let (entry, cell) = entry(String(name.dropFirst(prefix.count).prefix { $0 != "@" })) else { return true }
        if case let .result(result) = entry { return ClientInlineResults.thumbnail(result).map { media.tile($0, canvas, rect) } == true || shade(canvas, rect) }
        guard let cell else { return true }
        if case let .tiles(tiles) = entry { return tiles.results.indices.contains(cell) && ClientInlineResults.media(tiles.results[cell]).map { media.tile($0, canvas, rect) } == true || shade(canvas, rect) }
        let file: TelegramMediaFile?
        switch entry {
        case let .stickers(files, _): file = files.indices.contains(cell) ? files[cell] : nil
        case let .emoji(_, files, _): file = files.indices.contains(cell) ? files[cell] : nil
        default: file = nil
        }
        guard let file else { return true }
        return media.draw(media.sticker(file), canvas, rect, on: screen)
    }

    private func shade(_ canvas: Canvas, _ rect: CGRect) -> Bool {
        canvas.fill(rect, screen.ink("surface"))
        return true
    }

    func viewStickerSet(_ id: String) {}

    func choose(_ id: String, completing: Bool, replacement: String) -> Bool {
        guard let (entry, cell) = entry(id) else { return false }
        switch entry {
        case let .peer(peer): if let input = ClientMention.insert(peer._asPeer(), in: input) { actions.replace(input) }
        case let .command(peer, command):
            if completing {
                actions.replace(Updated_ChatTextInputState(string: replacement, selectionRange: replacement.utf16.count ..< replacement.utf16.count))
            } else {
                let isPrivate = place?.peerId.namespace == Namespaces.Peer.CloudUser
                actions.command("/" + command.text + (isPrivate ? "" : peer.addressName.map { "@" + $0 } ?? ""))
            }
        case .hashtag: replace(with: Updated_ChatTextInputState(string: replacement), sign: true)
        case let .emoji(emoji, files, _):
            guard let cell else { return false }
            if files.indices.contains(cell) {
                let file = files[cell], text = file.emojiText ?? "🙂"
                replace(with: Updated_ChatTextInputState(string: text, attributes: [.animated(0 ..< text.utf16.count, "\(file.fileId.id)", file.fileId.id, file, nil)]), sign: isColon)
            } else if emoji.indices.contains(cell - files.count) {
                let text = emoji[cell - files.count]
                replace(with: Updated_ChatTextInputState(string: text), sign: isColon)
                let _ = saveUsedEmoji([text], postbox: account.postbox).startStandalone()
            }
        case let .stickers(files, _): if let cell, files.indices.contains(cell) { actions.sticker(files[cell], false) }
        case let .result(result): if !completing, let inline { actions.result(result, inline.bot) }
        case let .start(link): if let inline { actions.start(inline.bot, link.startParam) }
        case .tiles, .restricted: break
        }
        return false
    }

    private var isColon: Bool {
        guard let (range, _, _) = textInputStateContextQueryRangeAndType(input, includeContext: false), range.lowerBound > input.inputText.startIndex else { return false }
        return input.inputText[input.inputText.index(before: range.lowerBound)] == ":"
    }

    private func replace(with text: Updated_ChatTextInputState, sign: Bool) {
        guard let (range, _, _) = textInputStateContextQueryRangeAndType(input, includeContext: false) else { return }
        let start = input.inputText.utf16.distance(from: input.inputText.startIndex, to: range.lowerBound) - (sign ? 1 : 0)
        guard start >= 0, start <= input.selectionRange.upperBound else { return }
        actions.replace(input.textInputState().inserting(text, replacing: start ..< input.selectionRange.upperBound))
    }
}

extension TelegramMediaFile {
    var emojiText: String? {
        attributes.lazy.compactMap {
            switch $0 {
            case let .Sticker(text, _, _), let .CustomEmoji(_, _, text, _): return text.isEmpty ? nil : text
            default: return nil
            }
        }.first
    }
}

enum ClientMention {
    static func insert(_ peer: Peer, in input: ChatTextInputState) -> Updated_ChatTextInputState? {
        guard let (range, types, _) = textInputStateContextQueryRangeAndType(input, includeContext: false), types.contains(.mention) else { return nil }
        let address = peer.addressName, name = address ?? (peer as? TelegramUser)?.firstName ?? peer.debugDisplayTitle
        let start = input.inputText.utf16.distance(from: input.inputText.startIndex, to: range.lowerBound) - (address == nil ? 1 : 0)
        guard start >= 0, start <= input.selectionRange.upperBound else { return nil }
        let marks: [ChatTextInputAttribute] = address == nil ? [.uid(0 ..< name.utf16.count, peer.id.id._internalGetInt64Value())] : []
        return input.textInputState().inserting(Updated_ChatTextInputState(string: name + " ", attributes: marks), replacing: start ..< input.selectionRange.upperBound)
    }
}

private final class ClientSuggestionBackend: LoomAppDataBackend {
    let hub = LoomAppDataHub()
    private let engine: TelegramEngine
    private let preferences: ClientPreferences

    init(_ engine: TelegramEngine, _ preferences: ClientPreferences) { (self.engine, self.preferences) = (engine, preferences) }

    func observePremium(_ update: @escaping (Bool) -> Void) -> () -> Void {
        let disposable = (engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: engine.account.peerId)) |> deliverOnMainQueue).start(next: { update($0?.isPremium == true) })
        return { disposable.dispose() }
    }

    func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void { {} }

    func present(_ native: Any, for call: LoomCall) {}

    func setting(_ key: String) -> LoomAppSetting? { preferences.setting(key) }

    func perform(_ request: LoomActionRequest, _ call: LoomCall) {}
}
