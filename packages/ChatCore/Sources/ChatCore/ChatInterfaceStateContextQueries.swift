import InputDataUI
import Foundation
import FoundationUtils
import Strings

import SwiftSignalKit
import TelegramCore
import Postbox
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import HTMLBubbles
import HiddenChats

public struct ChatInputCommand: Equatable {
    public let peer: EnginePeer, command: BotCommand
    public init(peer: EnginePeer, command: BotCommand) { self.peer = peer; self.command = command }
}

public enum ChatPresentationInputQueryResult: ValueEquatable {
    case hashtags(String, [String], EnginePeer?)
    case mentions([Peer])
    case commands([ChatInputCommand])
    case shortcut([ShortcutMessageList.Item], String)
    case stickers([FoundStickerItem])
    case emoji([String], [TelegramMediaFile], Bool)
    case searchMessages(([Message], SearchMessagesState?, (SearchMessagesState?) -> Void), [Peer], String)
    case contextRequestResult(Peer, ChatContextResultCollection?)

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

private func recentEmojiSuggestions(emojis: [String], recentAnimated: [MediaId], animated: [TelegramMediaFile.Accessor]) -> (emojis: [String], animated: [TelegramMediaFile]) {
    guard !recentAnimated.isEmpty, !animated.isEmpty else { return (emojis, []) }
    var replacedEmoji: [String] = [], selected: [TelegramMediaFile] = []
    selected.reserveCapacity(recentAnimated.count)
    for id in recentAnimated {
        if let file = animated.first(where: { $0.fileId == id })?._parse() {
            selected.append(file)
            if let text = file.customEmojiText { replacedEmoji.append(text.fixed) }
        }
    }
    return (replacedEmoji.isEmpty ? emojis : emojis.filter { !replacedEmoji.contains($0.fixed) }, selected)
}

public typealias ChatContextQueryUpdate = (ChatPresentationInputQueryResult?) -> ChatPresentationInputQueryResult?
public typealias ChatContextQueryResult = (ChatPresentationInputQuery?, Signal<ChatContextQueryUpdate, NoError>)

private let emptyQueryResult: ChatContextQueryResult = (nil, .single({ _ in nil }))

private func matches(_ peer: Peer, query: String) -> Bool {
    return peer.indexName.matchesByTokens(query) || peer.addressName?.lowercased().hasPrefix(query) == true
}

private func emojiQueryResult(_ inputQuery: ChatPresentationInputQuery, query: String, firstWord: Bool, forSearch: Bool, context: any AccountContextProtocol) -> ChatContextQueryResult {
    if !query.isEmpty {
        let matches: Signal<([String], [TelegramMediaFile]), NoError> = AppActions.perform(.chatInterfaceInputSource, context).map { inputSource in
            inputSource.searchEmoji(postbox: context.account.postbox, engine: context.engine, sharedContext: context.sharedContext, query: query, completeMatch: query.length < 3, checkPrediction: firstWord) |> mapToSignal { results in
                context.engine.stickers.searchEmoji(category: .init(id: 0, title: "", identifiers: results, kind: .generic))
                |> map { (forSearch && !$0.isFinalResult ? [] : results, $0.items) }
            } |> deliverOnResourceQueue |> delay(firstWord ? 0.3 : 0, queue: .concurrentDefaultQueue())
        } ?? .single(([], []))
        let suggestions = matches |> map { matches -> ChatContextQueryUpdate in
            { _ in .emoji(matches.0, matches.1, firstWord) }
        }
        return (inputQuery, forSearch && firstWord ? .single({ _ in nil }) |> then(suggestions) : suggestions)
    }

    let animated = combineLatest(queue: resourcesQueue, context.account.postbox.itemCollectionsView(orderedItemListCollectionIds: [], namespaces: [Namespaces.ItemCollection.CloudEmojiPacks], aroundIndex: nil, count: 200) |> map {
        $0.entries.compactMap { $0.item as? StickerPackItem }.map { $0.file }
    }, context.account.viewTracker.featuredEmojiPacks()) |> map {
        Array($0 + $1.lazy.flatMap { pack in pack.topItems.lazy.map { $0.file } }.prefix(400))
    }
    if firstWord {
        return emptyQueryResult
    }
    return (inputQuery, combineLatest(recentUsedEmoji(postbox: context.account.postbox), animated) |> map { emojis, animated -> ChatContextQueryUpdate in
        let suggestions = recentEmojiSuggestions(emojis: emojis.emojies, recentAnimated: emojis.animated, animated: animated)
        return { _ in .emoji(suggestions.emojis, suggestions.animated, firstWord) }
    })
}

private func queryReset(_ currentQuery: ChatPresentationInputQuery?, replacing inputQuery: ChatPresentationInputQuery) -> Signal<ChatContextQueryUpdate, NoError> {
    switch (currentQuery, inputQuery) {
    case (nil, _), (.mention, .mention), (.hashtag, .hashtag), (.command, .command):
        return .complete()
    default:
        return .single({ _ in nil })
    }
}

private func recentMentionParticipants(context: any AccountContextProtocol, peerId: PeerId, chatLocation: ChatLocation, query: String, includeOwnAccountFirst: Bool) -> Signal<[Peer], NoError> {
    searchPeerMembers(context: context, peerId: peerId, chatLocation: chatLocation, query: query)
    |> take(1)
    |> mapToSignal { participants -> Signal<[Peer], NoError> in
        context.account.viewTracker.aroundMessageOfInterestHistoryViewForLocation(.peer(peerId: peerId, threadId: chatLocation.threadId), count: 100, tag: nil, orderStatistics: [], additionalData: [])
        |> take(1)
        |> map { view in
            let allows = hiddenChatsMessageFilter(context, peerId: peerId)
            let latestIds = view.0.entries.reversed().compactMap { entry -> PeerId? in
                guard !(entry.message.extendedMedia is TelegramMediaAction), allows(entry.message) else { return nil }
                return entry.message.author?.id
            }
            var sorted = participants.sorted { lhs, rhs in
                switch (latestIds.firstIndex(of: lhs.id), latestIds.firstIndex(of: rhs.id)) {
                case let (lhsIndex?, rhsIndex?): return lhsIndex < rhsIndex
                case (nil, _?): return false
                case (_?, nil): return true
                case (nil, nil): return lhs.displayTitle < rhs.displayTitle
                }
            }
            if includeOwnAccountFirst, let index = sorted.firstIndex(where: { $0.id == context.peerId }) {
                sorted.move(at: index, to: 0)
            }
            return sorted
        }
    }
}

private func makeInlineResult(_ inputQuery: ChatPresentationInputQuery, chatPresentationInterfaceState: ChatPresentationInterfaceState, currentQuery: ChatPresentationInputQuery?,  context: any AccountContextProtocol)  -> ChatContextQueryResult?  {
    switch inputQuery {
    case .none:
        return emptyQueryResult
    case let .hashtag(query):
        let hashtags: Signal<ChatContextQueryUpdate, NoError> = context.engine.messages.recentlyUsedHashtags() |> map { hashtags -> ChatContextQueryUpdate in
            let normalizedQuery = query.lowercased()
            let result = hashtags.filter { $0.lowercased().hasPrefix(normalizedQuery) }
            return { _ in return .hashtags(query, result, chatPresentationInterfaceState.peer.flatMap(EnginePeer.init)) }
        }
        
        return (inputQuery, queryReset(currentQuery, replacing: inputQuery) |> then(hashtags))
        
    case let .stickers(query):
        
        return (inputQuery, stickerSettings(postbox: context.account.postbox) |> take(1)
        |> mapToSignal { stickerSettings -> Signal<[FoundStickerItem], NoError> in
                let scope: SearchStickersScope
                switch stickerSettings.emojiStickerSuggestionMode {
                case .none:
                    scope = []
                case .all:
                    scope = [.installed, .remote]
                case .installed:
                    scope = [.installed]
                }
            return context.engine.stickers.searchStickers(query: nil, emoticon: [query], scope: scope) |> map { $0.items }
        }
        |> map { stickers -> ChatContextQueryUpdate in
            return { _ in
                return .stickers(stickers)
            }
        })
        
    case let .emoji(query, firstWord):
        return emojiQueryResult(inputQuery, query: query, firstWord: firstWord, forSearch: false, context: context)
    case let .mention(query: query, includeRecent: includeRecent):
        let normalizedQuery = query.lowercased()
        
        if let global = chatPresentationInterfaceState.peer {
            var inlineSignal: Signal<[(Peer, Double)], NoError> = .single([])
            if includeRecent {
                inlineSignal = combineLatest(context.engine.peers.recentlyUsedInlineBots() |> take(1), HiddenChatsContext.context(for: context.account).visibility |> take(1)) |> map { bots, visibility in
                    bots.filter { visibility.isVisible($0.0.id) }.map { ($0.0._asPeer(), $0.1) }
                }
            }
            
            var pairedSignal: Signal<Peer?, NoError> = .single(nil)
            if includeRecent, let signal = AppActions.perform(.chatAgentPairedInlineBot, context) {
                pairedSignal = signal |> take(1)
            }
            
            let location = chatPresentationInterfaceState.chatLocation
            
            let members = recentMentionParticipants(context: context, peerId: global.id, chatLocation: location, query: query, includeOwnAccountFirst: false)
            let participants = combineLatest(inlineSignal, pairedSignal, members)
                |> map { recent, paired, participants -> ChatContextQueryUpdate in
                    
                    let filteredRecent = recent.filter { $0.1 >= 0.14 && matches($0.0, query: normalizedQuery) }.map { $0.0 }
                    
                    let filteredParticipants = participants.filter ({ peer in
                        guard peer.id != context.peerId, !peer.rawDisplayTitle.isEmpty else {
                            return false
                        }
                        if global.isChannel, let peer = peer as? TelegramUser, peer.botInfo?.inlinePlaceholder == nil {
                            return false
                        }
                        return matches(peer, query: normalizedQuery) || (peer.addressName == nil && normalizedQuery.isEmpty)
                    })
                    
                    let mentions = PairedInlineBotMention.merge(paired: paired, recent: filteredRecent, participants: filteredParticipants, query: normalizedQuery, id: { $0.id }, username: { $0.addressName }, nameMatches: { $0.indexName.matchesByTokens(normalizedQuery) })
                    
                    return { _ in return .mentions(mentions) }
            }
            
            return (inputQuery, queryReset(currentQuery, replacing: inputQuery) |> then(participants))
        } else {
            return emptyQueryResult
        }
    case let .command(query):
        let normalizedQuery = query.lowercased()

        if let contents = chatPresentationInterfaceState.chatMode.customChatContents as? HTMLDemoChatContents {
            let bot = EnginePeer(contents.botPeer)
            let commands = contents.botCommands.filter { $0.text.hasPrefix(normalizedQuery) }.map { ChatInputCommand(peer: bot, command: $0) }
            return (inputQuery, .single({ _ in return .commands(commands) }))
        }

        if let contents = chatPresentationInterfaceState.chatMode.customChatContents, let inputCommands = contents.inputCommands, let bot = contents.avatarPeer {
            let peer = EnginePeer(bot)
            return (inputQuery, inputCommands |> map { list in
                let commands = list.filter { $0.text.hasPrefix(normalizedQuery) }.map { ChatInputCommand(peer: peer, command: $0) }
                return { _ in return .commands(commands) }
            })
        }

        if let peer = chatPresentationInterfaceState.peer {
            if peer.isUser, !peer.isBot {
                
                guard case .history = chatPresentationInterfaceState.chatMode, chatPresentationInterfaceState.accountPeer?.isPremium == true else {
                    return emptyQueryResult
                }
                let shortcuts = context.engine.accountData.shortcutMessageList(onlyRemote: true) |> map { list -> ChatContextQueryUpdate in
                    let found = list.items.filter { $0.shortcut.lowercased().hasPrefix(normalizedQuery) }
                    return { _ in return .shortcut(found, "/\(normalizedQuery)") }
                }
                return (inputQuery, shortcuts |> then(shortcuts))
            } else {
                let commands = context.engine.peers.peerCommands(id: peer.id)
                    |> map { commands -> ChatContextQueryUpdate in
                        let matching = commands.commands.filter { $0.command.text.hasPrefix(normalizedQuery) }.map { ChatInputCommand(peer: $0.peer, command: $0.command) }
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
        
        var delayRequest = true
        if case let .contextRequest(currentAddressName, currentContextQuery)? = currentQuery, currentAddressName == addressName {
            delayRequest = currentContextQuery.isEmpty == query.isEmpty
        } else if currentQuery != nil {
            delayRequest = false
        }
        let contextBot = context.engine.peers.resolvePeerByName(name: addressName, referrer: nil)
            |> mapToSignal { result -> Signal<Peer?, NoError> in
                switch result {
                case .progress:
                    return .never()
                case let .result(peer):
                    return .single(peer?._asPeer())
                }
                
            }
            |> mapToSignal { peer -> Signal<ChatContextQueryUpdate, NoError> in
                if let user = peer as? TelegramUser, let botInfo = user.botInfo, botInfo.inlinePlaceholder != nil {
                    let contextResults = ChatCoreHooks.inlineResults(context, user.id, chatPeer.id, query, "")
                        |> map { results -> ChatContextQueryUpdate in { _ in .contextRequestResult(user, results) } }
                    let botResult: Signal<ChatContextQueryUpdate, NoError> = .single({ previousResult in
                        if case let .contextRequestResult(previousUser, previousResults)? = previousResult, previousUser.id == user.id {
                            return .contextRequestResult(user, previousResults)
                        }
                        return .contextRequestResult(user, nil)
                    })
                    
                    return botResult |> then(delayRequest ? contextResults |> delay(0.4, queue: Queue.concurrentDefaultQueue()) : contextResults)
                } else {
                    let inputQuery = inputContextQueryForChatPresentationIntefaceState(chatPresentationInterfaceState, includeContext: false)
                    
                    return makeInlineResult(inputQuery, chatPresentationInterfaceState: chatPresentationInterfaceState, currentQuery: nil, context: context)?.1 ?? .single({ _ in nil })
                }
        }
        
        return (inputQuery, .single({ _ in nil }) |> then(contextBot))
    }
}

public enum ContextQueryForSearchMentionFilter {
    case plain(includeNameless: Bool, includeInlineBots: Bool)
    case filterSelf(includeNameless: Bool, includeInlineBots: Bool)
}


public func chatContextQueryForSearchMention(chatLocations: [ChatLocation], _ inputQuery: ChatPresentationInputQuery, currentQuery: ChatPresentationInputQuery?, context: any AccountContextProtocol, filter: ContextQueryForSearchMentionFilter = .plain(includeNameless: true, includeInlineBots: false), includeSelf: Bool = false)  ->ChatContextQueryResult?  {
    switch inputQuery {
    case let .mention(query: query, includeRecent: _):
        let normalizedQuery = query.lowercased()
        
        let participants = combineLatest(chatLocations.map { chatLocation in
            recentMentionParticipants(context: context, peerId: chatLocation.peerId, chatLocation: chatLocation, query: normalizedQuery, includeOwnAccountFirst: true)
        }) |> map { uniquePeers(from: $0.flatMap { $0 }) }

        let peers = combineLatest(chatLocations.map { context.engine.loadedChatPeer($0.peerId) })
        
        let selfPeer: Signal<[Peer], NoError> = includeSelf ? context.engine.loadedChatPeer(context.peerId) |> map { [$0] } : .single([])

        let includeNameless: Bool
        let includeInlineBots: Bool
        let filterSelf: Bool
        switch filter {
        case let .plain(nameless, inlineBots):
            (includeNameless, includeInlineBots, filterSelf) = (nameless, inlineBots, false)
        case let .filterSelf(nameless, inlineBots):
            (includeNameless, includeInlineBots, filterSelf) = (nameless, inlineBots, true)
        }

        let result = combineLatest(participants, peers, selfPeer) |> map { participants, peers, selfPeer -> ChatContextQueryUpdate in

            var participants = participants

            for peer in selfPeer where !participants.contains(where: { $0.id == peer.id }) {
                participants.insert(peer, at: 0)
            }

            participants.append(contentsOf: peers.filter { $0.isSupergroup })
            
            let filteredParticipants = participants.filter { peer in
                if !includeNameless, peer.addressName?.isEmpty != false { return false }
                if filterSelf, peer.id == context.peerId { return false }
                if !includeInlineBots, let peer = peer as? TelegramUser, peer.botInfo?.inlinePlaceholder != nil { return false }
                if peer.displayTitle == L.peer.deletedUser { return false }
                return matches(peer, query: normalizedQuery) || (peer.addressName == nil && normalizedQuery.isEmpty)
            }
            
            return { _ in return .mentions(filteredParticipants) }
        }
        
        return (inputQuery, queryReset(currentQuery, replacing: inputQuery) |> then(result))
    case let .emoji(query, firstWord):
        return emojiQueryResult(inputQuery, query: query, firstWord: firstWord, forSearch: true, context: context)
    default:
        return emptyQueryResult
    }
}


private let dataDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType([.link]).rawValue)

private func firstDetectedUrl(_ text: String) -> String? {
    let text = String(text.prefix(4096))
    guard let match = dataDetector?.firstMatch(in: text, options: [], range: NSRange(location: 0, length: text.utf16.count)) else {
        return nil
    }
    return (text as NSString).substring(with: match.range)
}

private func detectedPreviewUrl(_ chatPresentationInterfaceState: ChatPresentationInterfaceState, dataDetector: NSDataDetector) -> String? {
    var detectedUrl: String?

    var detectedRange: NSRange = NSMakeRange(NSNotFound, 0)
    let text = chatPresentationInterfaceState.effectiveInput.inputText.prefix(4096)
    
    let firstLink = chatPresentationInterfaceState.effectiveInput.textInputState().attributes.compactMap { attribute -> (range: Range<Int>, url: String)? in
        if case let .url(range, url) = attribute, range.lowerBound < 4096 { return (range, url) }
        return nil
    }.min { $0.range.lowerBound < $1.range.lowerBound }
    if let firstLink {
        detectedUrl = firstLink.url
        detectedRange = NSMakeRange(firstLink.range.lowerBound, firstLink.range.count)
    }
    
    if let match = dataDetector.firstMatch(in: text, options: [], range: NSRange(location: 0, length: text.utf16.count)), match.range.location < detectedRange.location {
        detectedUrl = (text as NSString).substring(with: match.range)
    }
    return detectedUrl
}

private func previewLink(_ url: String, context: any AccountContextProtocol) -> (url: String, canPrompt: Bool)? {
    guard ChatHistoryUIHooks.isInstalled else { return nil }
    let link = ChatHistoryLink.inApp(for: url as NSString, context: context, openInfo: { _, _, _, _ in }, hashtag: { _ in }, command: { _ in }, applyProxy: { _ in })
    switch link.chatHistoryInAppLink {
    case let .external(target, _): return (target, true)
    case let .followResolvedName(_, username, _, _, _, _, _) where !username.hasPrefix("_private_"): return (url, true)
    case let .botInvite(target), let .joinchat(target), let .wallpaper(target, _, _), let .preview(target): return (target, false)
    default: return nil
    }
}

public func urlPreviewMatchesInput(_ chatPresentationInterfaceState: ChatPresentationInterfaceState, context: any AccountContextProtocol) -> Bool {
    guard let urlPreview = chatPresentationInterfaceState.urlPreview else { return false }
    if chatPresentationInterfaceState.state == .editing, let editState = chatPresentationInterfaceState.interfaceState.editState, let media = editState.message.anyMedia as? TelegramMediaWebpage, firstDetectedUrl(chatPresentationInterfaceState.effectiveInput.inputText) == firstDetectedUrl(editState.message.text) {
        return urlPreview.1.webpageId == media.webpageId
    }
    guard let dataDetector, let detectedUrl = detectedPreviewUrl(chatPresentationInterfaceState, dataDetector: dataDetector) else { return false }
    return urlPreview.0 == (previewLink(detectedUrl, context: context)?.url ?? detectedUrl)
}

public func urlPreviewStateForChatInterfacePresentationState(_ chatPresentationInterfaceState: ChatPresentationInterfaceState, context: any AccountContextProtocol, currentQuery: String?, disableEditingPreview: ((String) -> Void)? = nil) -> Signal<(String?, Signal<(TelegramMediaWebpage?) -> TelegramMediaWebpage?, NoError>)?, NoError> {
    Signal { subscriber in
        func finishWithoutPreview() { subscriber.putNext((nil, .single({ _ in nil }))); subscriber.putCompletion() }
        let editState = chatPresentationInterfaceState.interfaceState.editState
        let editedMedia = chatPresentationInterfaceState.state == .editing ? editState?.message.anyMedia : nil
        if editedMedia is TelegramMediaFile || editedMedia is TelegramMediaImage || chatPresentationInterfaceState.peer?.webUrlRestricted == true { finishWithoutPreview(); return EmptyDisposable }
        if let media = editedMedia as? TelegramMediaWebpage, firstDetectedUrl(chatPresentationInterfaceState.effectiveInput.inputText) == firstDetectedUrl(editState?.message.text ?? "") {
            let url: String? = switch media.content { case let .Loaded(c): c.url; case let .Pending(_, u): u }
            subscriber.putNext((url, .single({ _ in media }))); subscriber.putCompletion(); return EmptyDisposable
        }
        guard let dataDetector else { finishWithoutPreview(); return EmptyDisposable }
        let detectedUrl = detectedPreviewUrl(chatPresentationInterfaceState, dataDetector: dataDetector)
        if let disableEditingPreview, let editState, editState.message.media.isEmpty, let detectedUrl { disableEditingPreview(detectedUrl); finishWithoutPreview(); return EmptyDisposable }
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

private func hiddenChatsMessageFilter(_ context: any AccountContextProtocol, peerId: PeerId) -> (Message) -> Bool {
    let hiddenChatsContext = HiddenChatsContext.context(for: context.account)
    guard hiddenChatsContext.current.opensWithoutHistory(peerId) else { return { _ in true } }
    return { hiddenChatsContext.isVisibleWithoutHistory($0, floor: .max) }
}
