import InputDataUI
import Foundation
import FoundationUtils
import Strings
import ChatHistoryModel
import SwiftSignalKit
import TelegramCore
import InAppSettings
import TelegramEngineBackend
import TelegramLinks
import TelegramTheme
import TelegramContext
import TelegramMedia
import TelegramUtils
import TextDetection
import HiddenChats

public extension AccountContextProtocol {
    func inlineResults(bot: EnginePeer.Id, chat: EnginePeer.Id, query: String, offset: String = "") -> Signal<ChatContextResultCollection?, NoError> {
        engine.messages.requestChatContextResults(botId: bot, peerId: chat, query: query, offset: offset)
            |> map { $0?.results }
            |> `catch` { _ in .complete() }
    }
}

public struct ChatInputCommand: Equatable {
    public let peer: EnginePeer, command: BotCommand
    public init(peer: EnginePeer, command: BotCommand) { self.peer = peer; self.command = command }
}

public enum ChatPresentationInputQueryResult: ValueEquatable {
    case hashtags(String, [String], EnginePeer?)
    case mentions([EngineRawPeer])
    case commands([ChatInputCommand])
    case shortcut([ShortcutMessageList.Item], String)
    case stickers([FoundStickerItem])
    case emoji([String], [TelegramMediaFile], Bool)
    case searchMessages(([EngineRawMessage], SearchMessagesState?, (SearchMessagesState?) -> Void), [EngineRawPeer], String)
    case contextRequestResult(EngineRawPeer, ChatContextResultCollection?)
    indirect case previous(ChatPresentationInputQueryResult)

    public func isValueEqual(to rhs: ChatPresentationInputQueryResult) -> Bool {
        switch (self, rhs) {
        case let (.hashtags(q1, l1, p1), .hashtags(q2, l2, p2)): return q1 == q2 && l1 == l2 && p1 == p2
        case let (.shortcut(r1, q1), .shortcut(r2, q2)): return r1 == r2 && q1 == q2
        case let (.stickers(a), .stickers(b)): return a == b
        case let (.emoji(e1, a1, f1), .emoji(e2, a2, f2)): return e1 == e2 && f1 == f2 && a1 == a2
        case let (.searchMessages(m1, p1, s1), .searchMessages(m2, p2, s2)):
            return p1.count == p2.count && zip(p1, p2).allSatisfy { $0.isEqual($1) }
                && m1.0.count == m2.0.count && zip(m1.0, m2.0).allSatisfy(isEqualMessages)
                && s1 == s2 && m1.1 == m2.1
        case let (.mentions(a), .mentions(b)): return a.count == b.count && zip(a, b).allSatisfy { $0.isEqual($1) }
        case let (.commands(a), .commands(b)): return a == b
        case let (.contextRequestResult(p1, c1), .contextRequestResult(p2, c2)): return p1.isEqual(p2) && c1 == c2
        case let (.previous(a), .previous(b)): return a == b
        default: return false
        }
    }
}

extension WebpagePreviewResult {
    public var result: TelegramMediaWebpage? { if case let .result(webpage) = self { return webpage?.webpage }; return nil }
}

public func contextQueryResultStateForChatInterfacePresentationState(_ chatPresentationInterfaceState: ChatPresentationInterfaceState, context: any AccountContextProtocol, currentQuery: ChatPresentationInputQuery?) -> ChatContextQueryResult? {
    let inputQuery = chatPresentationInterfaceState.inputContext
    switch chatPresentationInterfaceState.state {
    case .normal, .editing:
        guard inputQuery != .none, chatPresentationInterfaceState.chatMode.customChatLink == nil else { return emptyQueryResult }
        if inputQuery == currentQuery, inputQuery == chatPresentationInterfaceState.effectiveInputContext { return nil }
        return makeInlineResult(inputQuery, chatPresentationInterfaceState: chatPresentationInterfaceState, currentQuery: currentQuery, context: context)
    default: return emptyQueryResult
    }
}

private func recentEmojiSuggestions(emojis: [String], recentAnimated: [EngineMedia.Id], animated: [TelegramMediaFile.Accessor]) -> (emojis: [String], animated: [TelegramMediaFile]) {
    guard !recentAnimated.isEmpty, !animated.isEmpty else { return (emojis, []) }
    let selected = recentAnimated.compactMap { id in animated.first(where: { $0.fileId == id })?._parse() }
    let replacedEmoji = selected.compactMap { $0.customEmojiText?.fixed }
    return (emojis.filter { !replacedEmoji.contains($0.fixed) }, selected)
}

public typealias ChatContextQueryUpdate = (ChatPresentationInputQueryResult?) -> ChatPresentationInputQueryResult?
public typealias ChatContextQueryResult = (ChatPresentationInputQuery?, Signal<ChatContextQueryUpdate, NoError>)

private let emptyQueryResult: ChatContextQueryResult = (nil, .single({ _ in nil }))

private func emojiQueryResult(_ inputQuery: ChatPresentationInputQuery, query: String, firstWord: Bool, forSearch: Bool, context: any AccountContextProtocol) -> ChatContextQueryResult {
    if !query.isEmpty {
        let matches: Signal<([String], [TelegramMediaFile]), NoError> =
            InputSources.shared.searchEmoji(engine: context.engine, sharedContext: context.sharedContext, query: query, completeMatch: query.length < 3, checkPrediction: firstWord) |> mapToSignal { results in
                context.engine.stickers.searchEmoji(category: .init(id: 0, title: "", identifiers: results, kind: .generic))
                |> map { (forSearch && !$0.isFinalResult ? [] : results, $0.items) }
            } |> deliverOnResourceQueue |> delay(firstWord ? 0.3 : 0, queue: .concurrentDefaultQueue())
        let suggestions = matches |> map { matches -> ChatContextQueryUpdate in
            { _ in .emoji(matches.0, matches.1, firstWord) }
        }
        return (inputQuery, forSearch && firstWord ? .single({ _ in nil }) |> then(suggestions) : suggestions)
    }

    guard !firstWord else { return emptyQueryResult }
    let animated = combineLatest(queue: resourcesQueue, context.engine.loomReadItemCollectionItems(namespace: Namespaces.ItemCollection.CloudEmojiPacks, count: 200) |> map {
        $0.compactMap { $0 as? StickerPackItem }.map { $0.file }
    }, context.account.viewTracker.featuredEmojiPacks()) |> map {
        Array($0 + $1.lazy.flatMap { pack in pack.topItems.lazy.map { $0.file } }.prefix(400))
    }
    return (inputQuery, combineLatest((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.recentEmoji)) |> map { $0?.get(RecentUsedEmoji.self) ?? .defaultSettings } |> deliverOn(.concurrentDefaultQueue())), animated) |> map { emojis, animated -> ChatContextQueryUpdate in
        let suggestions = recentEmojiSuggestions(emojis: emojis.emojies, recentAnimated: emojis.animated, animated: animated)
        return { _ in .emoji(suggestions.emojis, suggestions.animated, firstWord) }
    })
}

private func queryReset(_ currentQuery: ChatPresentationInputQuery?, replacing inputQuery: ChatPresentationInputQuery) -> Signal<ChatContextQueryUpdate, NoError> {
    switch (currentQuery, inputQuery) {
    case (nil, _), (.emoji(_, firstWord: true), .emoji(_, firstWord: true)): return .complete()
    case (.mention, .mention), (.hashtag, .hashtag), (.command, .command), (.emoji(_, firstWord: false), .emoji(_, firstWord: false)):
        return .single({ $0.map { if case .previous = $0 { $0 } else { .previous($0) } } })
    default: return .single({ _ in nil })
    }
}

private func recentMentionParticipants(context: any AccountContextProtocol, peerId: EnginePeer.Id, chatLocation: ChatLocation, query: String, includeOwnAccountFirst: Bool) -> Signal<[EngineRawPeer], NoError> {
    searchPeerMembers(context: context, peerId: peerId, chatLocation: chatLocation, query: query)
    |> take(1)
    |> mapToSignal { participants -> Signal<[EngineRawPeer], NoError> in
        context.account.viewTracker.aroundMessageOfInterestHistoryViewForLocation(.peer(peerId: peerId, threadId: chatLocation.threadId), count: 100, tag: nil, orderStatistics: [], additionalData: [])
        |> take(1)
        |> map { view in
            let allows = hiddenChatsMessageFilter(context, peerId: peerId)
            let latestIds = view.0.entries.reversed().compactMap { entry -> EnginePeer.Id? in
                guard !(entry.message.extendedMedia is TelegramMediaAction), allows(entry.message) else { return nil }
                return entry.message.author?.id
            }
            return ComposerSuggestions.ordered(participants, latestAuthors: latestIds, first: includeOwnAccountFirst ? context.peerId : nil, title: { $0.displayTitle })
        }
    }
}

private func makeInlineResult(_ inputQuery: ChatPresentationInputQuery, chatPresentationInterfaceState: ChatPresentationInterfaceState, currentQuery: ChatPresentationInputQuery?,  context: any AccountContextProtocol)  -> ChatContextQueryResult?  {
    switch inputQuery {
    case .none:
        return emptyQueryResult
    case let .hashtag(query):
        let hashtags: Signal<ChatContextQueryUpdate, NoError> = context.engine.messages.recentlyUsedHashtags() |> map { hashtags -> ChatContextQueryUpdate in
            let result = ComposerSuggestions.hashtags(hashtags, query: query)
            return { _ in return .hashtags(query, result, chatPresentationInterfaceState.peer.flatMap(EnginePeer.init)) }
        }
        
        return (inputQuery, queryReset(currentQuery, replacing: inputQuery) |> then(hashtags))
        
    case let .stickers(query):
        
        return (inputQuery, context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.stickerSettings)) |> map { $0?.get(StickerSettings.self) ?? .defaultSettings } |> take(1)
        |> mapToSignal { stickerSettings -> Signal<[FoundStickerItem], NoError> in
                let scope: SearchStickersScope = switch stickerSettings.emojiStickerSuggestionMode {
                case .none: []
                case .all: [.installed, .remote]
                case .installed: [.installed]
                }
            return context.engine.stickers.searchStickers(query: nil, emoticon: [query], scope: scope) |> map { $0.items }
        }
        |> map { stickers -> ChatContextQueryUpdate in { _ in .stickers(stickers) } })
        
    case let .emoji(query, firstWord):
        let (key, suggestions) = emojiQueryResult(inputQuery, query: query, firstWord: firstWord, forSearch: false, context: context)
        return (key, queryReset(currentQuery, replacing: inputQuery) |> then(suggestions))
    case let .mention(query: query, includeRecent: includeRecent):
        if let global = chatPresentationInterfaceState.peer {
            var inlineSignal: Signal<[(EngineRawPeer, Double)], NoError> = .single([])
            if includeRecent {
                inlineSignal = combineLatest(context.engine.peers.recentlyUsedInlineBots() |> take(1), HiddenChatsContext.context(for: context.account).visibility |> take(1)) |> map { bots, visibility in
                    bots.filter { visibility.isVisible($0.0.id) }.map { ($0.0._asPeer(), $0.1) }
                }
            }
            
            var pairedSignal: Signal<EngineRawPeer?, NoError> = .single(nil)
            if includeRecent, let signal = AppActions.perform(.chatAgentPairedInlineBot, context) {
                pairedSignal = signal |> take(1)
            }
            
            let location = chatPresentationInterfaceState.chatLocation
            
            let members = recentMentionParticipants(context: context, peerId: global.id, chatLocation: location, query: query, includeOwnAccountFirst: false)
            let participants = combineLatest(inlineSignal, pairedSignal, members)
                |> map { recent, paired, participants -> ChatContextQueryUpdate in
                    let mentions = ComposerSuggestions.mentions(members: participants, recentBots: recent, pairedBot: paired, query: query, account: context.peerId, isChannel: global.isChannel, title: { $0.rawDisplayTitle })
                    return { _ in return .mentions(mentions) }
            }
            
            return (inputQuery, queryReset(currentQuery, replacing: inputQuery) |> then(participants))
        } else {
            return emptyQueryResult
        }
    case let .command(query):
        let normalizedQuery = query.lowercased()

        if let menu = chatPresentationInterfaceState.chatMode.customChatContents?.menuCommands {
            let bot = EnginePeer(menu.bot)
            let commands = ComposerSuggestions.commands(menu.commands, query: query, text: { $0.text }).map { ChatInputCommand(peer: bot, command: $0) }
            return (inputQuery, .single({ _ in return .commands(commands) }))
        }

        if let contents = chatPresentationInterfaceState.chatMode.customChatContents, let inputCommands = contents.inputCommands, let bot = contents.avatarPeer {
            let peer = EnginePeer(bot)
            return (inputQuery, inputCommands |> map { list in
                let commands = ComposerSuggestions.commands(list, query: query, text: { $0.text }).map { ChatInputCommand(peer: peer, command: $0) }
                return { _ in return .commands(commands) }
            })
        }

        if let peer = chatPresentationInterfaceState.peer {
            if peer.isUser, !peer.isBot {
                
                guard case .history = chatPresentationInterfaceState.chatMode, chatPresentationInterfaceState.accountPeer?.isPremium == true else {
                    return emptyQueryResult
                }
                let shortcuts = context.engine.accountData.shortcutMessageList(onlyRemote: true) |> map { list -> ChatContextQueryUpdate in
                    let found = ComposerSuggestions.commands(list.items, query: query, text: { $0.shortcut.lowercased() })
                    return { _ in return .shortcut(found, "/\(normalizedQuery)") }
                }
                return (inputQuery, shortcuts |> then(shortcuts))
            } else {
                let commands = context.engine.peers.peerCommands(id: peer.id)
                    |> map { commands -> ChatContextQueryUpdate in
                        let matching = ComposerSuggestions.commands(commands.commands, query: query, text: { $0.command.text }).map { ChatInputCommand(peer: $0.peer, command: $0.command) }
                        return { _ in return .commands(matching) }
                }
                
                return (inputQuery, queryReset(currentQuery, replacing: inputQuery) |> then(commands))
            }
            
        } else {
            return emptyQueryResult
        }
    case let .contextRequest(addressName, query):
        guard let chatPeer = chatPresentationInterfaceState.peer else {
            return emptyQueryResult
        }
        
        var previous: (bot: String, query: String)?
        if case let .contextRequest(currentAddressName, currentContextQuery)? = currentQuery { previous = (currentAddressName, currentContextQuery) }
        let requestDelay = inlineRequestDelay(bot: addressName, query: query, after: previous, isFirst: currentQuery == nil)
        let contextBot = context.engine.peers.resolvePeerByName(name: addressName, referrer: nil)
            |> mapToSignal { result -> Signal<EngineRawPeer?, NoError> in
                switch result {
                case .progress:
                    return .never()
                case let .result(peer):
                    return .single(peer?._asPeer())
                }
                
            }
            |> mapToSignal { peer -> Signal<ChatContextQueryUpdate, NoError> in
                if let user = peer as? TelegramUser, let botInfo = user.botInfo, botInfo.inlinePlaceholder != nil {
                    let contextResults = context.inlineResults(bot: user.id, chat: chatPeer.id, query: query)
                        |> map { results -> ChatContextQueryUpdate in { _ in .contextRequestResult(user, results) } }
                    let botResult: Signal<ChatContextQueryUpdate, NoError> = .single({ previousResult in
                        if case let .contextRequestResult(previousUser, previousResults)? = previousResult, previousUser.id == user.id {
                            return .contextRequestResult(user, previousResults)
                        }
                        return .contextRequestResult(user, nil)
                    })
                    
                    return botResult |> then(requestDelay > 0 ? contextResults |> delay(requestDelay, queue: Queue.concurrentDefaultQueue()) : contextResults)
                } else {
                    let inputQuery = inputContextQueryForChatPresentationIntefaceState(chatPresentationInterfaceState, includeContext: false)
                    
                    return makeInlineResult(inputQuery, chatPresentationInterfaceState: chatPresentationInterfaceState, currentQuery: nil, context: context)?.1 ?? .single({ _ in nil })
                }
        }
        
        return (inputQuery, .single({ _ in nil }) |> then(contextBot))
    }
}

public func chatContextQueryForSearchMention(chatLocations: [ChatLocation], _ inputQuery: ChatPresentationInputQuery, currentQuery: ChatPresentationInputQuery?, context: any AccountContextProtocol, excludeSelf: Bool = false, includeSelf: Bool = false)  ->ChatContextQueryResult?  {
    switch inputQuery {
    case let .mention(query: query, includeRecent: _):
        let normalizedQuery = query.lowercased()
        
        let participants = combineLatest(chatLocations.map { chatLocation in
            recentMentionParticipants(context: context, peerId: chatLocation.peerId, chatLocation: chatLocation, query: normalizedQuery, includeOwnAccountFirst: true)
        }) |> map { uniquePeers(from: $0.flatMap { $0 }) }

        let peers = combineLatest(chatLocations.map { context.engine.loadedChatPeer($0.peerId) })
        
        let selfPeer: Signal<[EngineRawPeer], NoError> = includeSelf ? context.engine.loadedChatPeer(context.peerId) |> map { [$0] } : .single([])

        let result = combineLatest(participants, peers, selfPeer) |> map { participants, peers, selfPeer -> ChatContextQueryUpdate in
            let filteredParticipants = ComposerSuggestions.searchedMentions(members: participants, chats: peers.filter { $0.isSupergroup }, account: selfPeer.first, query: query,
                                                                            includesNameless: true, includesInlineBots: false, excluded: excludeSelf ? context.peerId : nil,
                                                                            isDeleted: { $0.displayTitle == L.peer.deletedUser })
            return { _ in return .mentions(filteredParticipants) }
        }
        
        return (inputQuery, queryReset(currentQuery, replacing: inputQuery) |> then(result))
    case let .emoji(query, firstWord):
        return emojiQueryResult(inputQuery, query: query, firstWord: firstWord, forSearch: true, context: context)
    default:
        return emptyQueryResult
    }
}


private func detectedPreviewUrl(_ input: ChatTextInputState) -> String? {
    let text = input.inputText.prefix(4096)
    let hidden = input.textInputState().attributes.compactMap { attribute -> (start: Int, url: String)? in
        if case let .url(range, url) = attribute, range.lowerBound < 4096 { return (range.lowerBound, url) }
        return nil
    }.min { $0.start < $1.start }
    guard let link = TextDetector.firstLink(in: text), link.lowerBound < hidden?.start ?? .max else { return hidden?.url }
    return (text as NSString).substring(with: NSRange(location: link.lowerBound, length: link.count))
}

private func previewLink(_ url: String, context: any AccountContextProtocol) -> (url: String, canPrompt: Bool)? {
    let link = inApp(for: url as NSString, context: context, openInfo: { _, _, _, _ in }, hashtag: { _ in }, command: { _ in }, applyProxy: { _ in })
    switch link {
    case let .external(target, _): return (target, true)
    case let .followResolvedName(_, username, _, _, _, _, _) where !username.hasPrefix("_private_"): return (url, true)
    case let .route(.botInvite(target, _), _, _), let .route(.joinchat(target, _), _, _), let .route(.wallpaper(target, _), _, _), let .route(.theme(target, _), _, _): return (target, false)
    default: return nil
    }
}

public func samePreviewURL(_ url: String, _ other: String?) -> Bool {
    guard let other else { return false }
    if url == other { return true }
    func webURL(_ text: String, like other: String) -> String {
        var address = text
        if TextDetector.webAddress(text) != text, let scheme = URLComponents(string: other)?.scheme,
           URLComponents(string: "https://" + text)?.user == nil {
            address = scheme + "://" + text
        }
        guard var parts = URLComponents(string: address), let scheme = parts.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = parts.host, !host.isEmpty else { return text }
        parts.scheme = scheme
        parts.host = host.lowercased()
        if parts.port == (scheme == "https" ? 443 : 80) { parts.port = nil }
        if isTelegramWebHost(host) {
            parts.host = "t.me"
        } else if host.lowercased().hasSuffix(".t.me"), parts.port == nil, parts.user == nil,
                  let address = parts.string, var target = URLComponents(string: parseInAppLink(address as NSString).link), target.host == "t.me" {
            target.scheme = scheme
            parts = target
        }
        if parts.host == "t.me" {
            var path = parts.percentEncodedPath
            if path.hasSuffix("/") { path.removeLast() }
            let name = path.dropFirst().prefix { $0 != "/" }
            if !name.isEmpty, name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) {
                path.replaceSubrange(name.startIndex ..< name.endIndex, with: name.lowercased())
            }
            parts.percentEncodedPath = path
        }
        if parts.percentEncodedPath.isEmpty { parts.path = "/" }
        return parts.string ?? text
    }
    return webURL(url, like: other) == webURL(other, like: url)
}

private func previewAddress(_ link: String, for page: String) -> String {
    page.contains("#") ? link : String(link.prefix { $0 != "#" })
}

public func matchesPreviewURL(_ url: String?, input: ChatTextInputState, context: any AccountContextProtocol) -> Bool {
    guard let url else { return false }
    func matches(_ link: String, detected: String? = nil) -> Bool {
        let address = previewAddress(link, for: url)
        if samePreviewURL(url, address) { return true }
        if let detected, samePreviewURL(url, detected) { return true }
        if detected?.lowercased().hasPrefix("mailto:") == true { return false }
        return !address.contains("://") && samePreviewURL(url, previewLink(address, context: context)?.url)
    }
    var labels: [Range<Int>] = []
    for case let .url(range, link) in input.textInputState().attributes where range.lowerBound < 4096 {
        if matches(link) { return true }
        labels.append(range)
    }
    let text = input.inputText.prefix(4096)
    return TextDetector.links(in: text).contains { link in
        guard !labels.contains(where: { $0.overlaps(link.range) }) else { return false }
        return matches((text as NSString).substring(with: NSRange(link.range)), detected: link.url)
    }
}

public func urlPreviewMatchesInput(_ chatPresentationInterfaceState: ChatPresentationInterfaceState, context: any AccountContextProtocol) -> Bool {
    guard let urlPreview = chatPresentationInterfaceState.urlPreview else { return false }
    if let edit = chatPresentationInterfaceState.interfaceState.editState { return matchesPreviewURL(urlPreview.0, input: edit.inputState, context: context) }
    return detectedPreviewUrl(chatPresentationInterfaceState.effectiveInput).map { samePreviewURL(urlPreview.0, previewLink($0, context: context)?.url ?? $0) } == true
}

private func allowsLinkPreview(_ state: ChatPresentationInterfaceState) -> Bool {
    let media = state.interfaceState.editState?.message.anyMedia
    return !(media is TelegramMediaImage || media is TelegramMediaFile || state.peer?.webUrlRestricted == true)
}

extension ChatPresentationInterfaceState {
    func startingLinkPreview(account: EnginePeer.Id) -> ChatPresentationInterfaceState {
        let reset = urlPreview == nil ? self : updatedUrlPreview(nil)
        guard let edit = interfaceState.editState, edit.message.media.isEmpty, edit.preview == nil, edit.disableUrlPreview == nil,
              let url = detectedPreviewUrl(edit.inputState), !RefusedEdits.shared.awaitsPreview(edit.message, account: account) else { return reset }
        let original = ChatEditState(message: edit.message).inputState
        guard edit.inputState.inputText == original.inputText, detectedPreviewUrl(original) == url else { return reset }
        return reset.updatedInterfaceState { $0.withUpdatedEffectiveComposeDisableUrlPreview(url) }
    }
}

public func previewForEdit(_ state: ChatPresentationInterfaceState, context: any AccountContextProtocol) -> (page: (String, TelegramMediaWebpage)?, hidden: Bool) {
    guard let edit = state.interfaceState.editState else { return (nil, false) }
    func matches(_ url: String?) -> Bool { matchesPreviewURL(url, input: edit.inputState, context: context) }
    guard allowsLinkPreview(state) else { return (nil, matches(edit.disableUrlPreview)) }
    if !edit.usesArticleEditor, let current = state.urlPreview, matches(current.0) {
        return current.0 == edit.disableUrlPreview ? (nil, true) : (current, false)
    }
    if let saved = edit.preview, matches(saved.0) { return (saved, false) }
    if matches(edit.disableUrlPreview) { return (nil, true) }
    guard let page = edit.message.anyMedia as? TelegramMediaWebpage, let url = page.content.url, matches(url) else { return (nil, false) }
    if let hidden = edit.disableUrlPreview, samePreviewURL(url, previewAddress(hidden, for: url)) { return (nil, true) }
    return ((url, page), false)
}

public func urlPreviewStateForChatInterfacePresentationState(_ chatPresentationInterfaceState: ChatPresentationInterfaceState, context: any AccountContextProtocol, currentQuery: String?, disableEditingPreview: ((String) -> Void)? = nil) -> Signal<(String?, Signal<(TelegramMediaWebpage?) -> TelegramMediaWebpage?, NoError>)?, NoError> {
    Signal { subscriber in
        func finishWithoutPreview() { subscriber.putNext((nil, .single({ _ in nil }))); subscriber.putCompletion() }
        let editState = chatPresentationInterfaceState.interfaceState.editState
        guard allowsLinkPreview(chatPresentationInterfaceState) else { finishWithoutPreview(); return EmptyDisposable }
        let preview = previewForEdit(chatPresentationInterfaceState, context: context)
        if preview.hidden { finishWithoutPreview(); return EmptyDisposable }
        if let (url, page) = preview.page {
            if url == currentQuery, chatPresentationInterfaceState.urlPreview?.1 == page { subscriber.putNext(nil) }
            else { subscriber.putNext((url, .single({ _ in page }))) }
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let detectedUrl = detectedPreviewUrl(chatPresentationInterfaceState.effectiveInput)
        if let detectedUrl, let editState, editState.message.media.isEmpty,
           disableEditingPreview != nil || samePreviewURL(detectedUrl, editState.disableUrlPreview) {
            disableEditingPreview?(detectedUrl)
            finishWithoutPreview()
            return EmptyDisposable
        }
        guard detectedUrl != currentQuery else { subscriber.putNext(nil); subscriber.putCompletion(); return EmptyDisposable }
        guard let detectedUrl else { finishWithoutPreview(); return EmptyDisposable }
        let link = previewLink(detectedUrl, context: context)
        func loadLinkPreview() {
            guard let url = link?.url else { return finishWithoutPreview() }
            subscriber.putNext((url, webpagePreview(account: context.account, urls: [url]) |> filter { $0 != .progress } |> map { value in { _ in value.result } }))
        }
        guard chatPresentationInterfaceState.chatLocation.peerId.namespace == Namespaces.Peer.SecretChat else { loadLinkPreview(); return EmptyDisposable }
        if let isAvailable = FastSettings.isSecretChatWebPreviewAvailable(for: context.account.id.int64) {
            if isAvailable { loadLinkPreview() } else { finishWithoutPreview() }
            return EmptyDisposable
        }
        if link?.canPrompt == true {
            LoomAppUI.ask(L.chat.secretChatPreviewText, title: L.chat.secretChatPreviewHeader, ok: L.chat.secretChatPreviewOK, cancel: L.chat.secretChatPreviewNO, for: context.window) { answer in
                FastSettings.setSecretChatWebPreviewAvailable(for: context.account.id.int64, value: answer.ok)
                if answer.ok { loadLinkPreview() } else { finishWithoutPreview() }
            }
        }
        return EmptyDisposable
    }
}

private func hiddenChatsMessageFilter(_ context: any AccountContextProtocol, peerId: EnginePeer.Id) -> (EngineRawMessage) -> Bool {
    let hiddenChatsContext = HiddenChatsContext.context(for: context.account)
    guard hiddenChatsContext.current.opensWithoutHistory(peerId) else { return { _ in true } }
    return { hiddenChatsContext.isVisibleWithoutHistory($0.id, timestamp: $0.timestamp, floor: .max) }
}
