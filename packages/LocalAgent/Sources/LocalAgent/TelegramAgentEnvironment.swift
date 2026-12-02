import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore
import HiddenChats
import TelegramContext

final class TelegramAgentEnvironment: LocalAgentEnvironment {
    static let serviceUserId: Int64 = 777000
    static let savedMessagesTitle = L.telegramAgent.environmentSavedMessages

    let context: any AccountContextProtocol
    let searchCursors = LocalAgentSearchCursorCache<LocalAgentSearchCursor<Message, MessageId, SearchMessagesState>>(lifetime: LocalAgentActionDispatcher.searchCursorLifetime)

    init(context: any AccountContextProtocol) {
        self.context = context
    }

    func wait<T>(_ signal: Signal<T, NoError>, timeout: TimeInterval = 10) -> T? {
        guard LocalAgentOperationAccess.isAllowed else {
            return nil
        }
        let semaphore = DispatchSemaphore(value: 0)
        var value: T?
        let disposable = (signal |> take(1)).start(next: { next in
            value = next
            semaphore.signal()
        })
        let finished = waitForAgentOperation(semaphore, timeout: timeout)
        disposable.dispose()
        return finished && LocalAgentOperationAccess.isAllowed ? value : nil
    }

    static func settled<T>(_ signal: Signal<T, NoError>, patience: () -> TimeInterval, timeout: TimeInterval, usable: @escaping (T) -> Bool, complete: (T) -> Bool, ranOut: (() -> Void)? = nil, unsettled: (() -> Void)? = nil) -> T? {
        guard LocalAgentOperationAccess.isAllowed else {
            return nil
        }
        let lock = NSLock()
        var latest: T?
        var arrived = 0
        let changed = DispatchSemaphore(value: 0)
        let disposable = signal.start(next: { value in
            guard usable(value) else {
                return
            }
            lock.lock()
            latest = value
            arrived += 1
            lock.unlock()
            changed.signal()
        })
        defer {
            disposable.dispose()
        }
        let began = Date()
        var patient: (asked: TimeInterval, since: Date)?
        var waited = false
        while true {
            guard LocalAgentOperationAccess.isAllowed else {
                return nil
            }
            lock.lock()
            let value = latest
            let seen = arrived
            lock.unlock()
            if let value {
                let completed = complete(value)
                guard LocalAgentOperationAccess.isAllowed else {
                    return nil
                }
                if completed {
                    lock.lock()
                    let current = arrived
                    lock.unlock()
                    if current == seen {
                        return value
                    }
                    if Date().timeIntervalSince(began) >= timeout {
                        unsettled?()
                        return value
                    }
                    continue
                }
                if patient == nil {
                    patient = (patience(), Date())
                }
            }
            let overall = timeout - Date().timeIntervalSince(began)
            let patienceLeft = patient.map { $0.asked - Date().timeIntervalSince($0.since) }
            let left = min(overall, patienceLeft ?? overall)
            guard left > 0 else {
                if waited, let patienceLeft, patienceLeft <= 0 {
                    ranOut?()
                }
                return value
            }
            waited = waited || value != nil
            let deadline = DispatchTime.now() + left
            while LocalAgentOperationAccess.isAllowed {
                if changed.wait(timeout: min(deadline, .now() + 0.1)) == .success || DispatchTime.now() >= deadline {
                    break
                }
            }
        }
    }

    static func historyIsWhole(found: Int, limit: Int, holes: IndexSet?, below: Int32?) -> Bool {
        guard found < limit else {
            return true
        }
        guard let holes else {
            return false
        }
        guard let below else {
            return holes.isEmpty
        }
        return below <= 1 || holes.integerLessThan(Int(below)) == nil
    }

    static func historyIsWhole(found: Int, limit: Int, holes: IndexSet?, above: Int32?) -> Bool {
        guard found < limit else {
            return true
        }
        guard let holes else {
            return false
        }
        guard let above else {
            return holes.isEmpty
        }
        return holes.integerGreaterThan(Int(above)) == nil
    }

    static func surroundingsAreWhole(of id: Int32, in stored: [Int32], count: Int, holes: IndexSet?) -> Bool {
        guard let holes else {
            return false
        }
        guard let at = stored.firstIndex(of: id) else {
            return !holes.contains(Int(id))
        }
        return historyIsWhole(found: at, limit: count, holes: holes, below: stored.first ?? id) && historyIsWhole(found: stored.count - 1 - at, limit: count, holes: holes, above: stored.last ?? id)
    }

    static func continuesElsewhere(peers: [PeerId], upgraded: Bool, in peerId: PeerId) -> Bool {
        return upgraded || peers.contains { $0 != peerId }
    }

    static func number(of id: MessageId, in peerId: PeerId) -> Int32? {
        return id.peerId == peerId && id.namespace == Namespaces.Message.Cloud ? id.id : nil
    }

    static func dayEdge(_ id: MessageId, sentAt: Int32?, after timestamp: Int32, in peerId: PeerId) -> LocalAgentDayEdge {
        if let sentAt, sentAt <= timestamp {
            return .unknown
        }
        guard id.peerId == peerId else {
            return sentAt == nil ? .unknown : .elsewhere
        }
        return number(of: id, in: peerId).map { .message($0) } ?? .unknown
    }

    static func isEarlier(_ index: MessageIndex, than edge: MessageIndex?, in peerId: PeerId) -> Bool {
        return index.id.peerId == peerId && isEarlier(index, than: edge)
    }

    static func isLater(_ index: MessageIndex, than edge: MessageIndex?, in peerId: PeerId) -> Bool {
        return index.id.peerId == peerId && isLater(index, than: edge)
    }

    static func isEarlier(_ index: MessageIndex, than edge: MessageIndex?) -> Bool {
        guard let edge else {
            return true
        }
        if index.id.namespace == Namespaces.Message.Cloud {
            return index.id.id < edge.id.id
        }
        return index < edge
    }

    static func isLater(_ index: MessageIndex, than edge: MessageIndex?) -> Bool {
        guard let edge else {
            return true
        }
        if index.id.namespace == Namespaces.Message.Cloud {
            return index.id.id > edge.id.id
        }
        return index > edge
    }

    static let historyPatience: TimeInterval = 5
    static let restingPatience: TimeInterval = 1

    static let readPatience = LocalAgentReadPatience()

    static func patienceKey(account: Int64, _ peerId: PeerId, topic: Int64?) -> String {
        return "\(account):\(peerId.toInt64()):\(topic ?? 0)"
    }

    static func patience(online: Bool, rested: Bool) -> TimeInterval {
        guard online else {
            return 0
        }
        return rested ? historyPatience : restingPatience
    }

    func patienceKey(_ peerId: PeerId, topic: Int64?) -> String {
        return TelegramAgentEnvironment.patienceKey(account: context.account.peerId.toInt64(), peerId, topic: topic)
    }

    func holePatience(_ key: String) -> TimeInterval {
        let rested = TelegramAgentEnvironment.readPatience.allows(key)
        guard let state = wait(context.account.networkState |> take(1), timeout: 1) else {
            return 0
        }
        switch state {
        case .online, .updating:
            return TelegramAgentEnvironment.patience(online: true, rested: rested)
        case .waitingForNetwork, .connecting:
            return TelegramAgentEnvironment.patience(online: false, rested: rested)
        }
    }

    func holes(in peerId: PeerId, topic: Int64?) -> IndexSet? {
        return wait(context.account.postbox.transaction { transaction -> IndexSet in
            if let topic {
                return transaction.getThreadIndexHoles(peerId: peerId, threadId: topic, namespace: Namespaces.Message.Cloud)
            }
            return transaction.getHoles(peerId: peerId, namespace: Namespaces.Message.Cloud)
        })
    }

    func finish<T, E>(_ signal: Signal<T, E>, timeout: TimeInterval = 15) -> E?? {
        guard LocalAgentOperationAccess.isAllowed else {
            return nil
        }
        let semaphore = DispatchSemaphore(value: 0)
        var failure: E?
        let disposable = signal.start(error: { error in
            failure = error
            semaphore.signal()
        }, completed: {
            semaphore.signal()
        })
        let finished = waitForAgentOperation(semaphore, timeout: timeout)
        disposable.dispose()
        return finished && LocalAgentOperationAccess.isAllowed ? .some(failure) : nil
    }

    func peerId(_ chat: LocalAgentChat) -> PeerId? {
        return Int64(chat.id).flatMap(TelegramAgentEnvironment.peerId)
    }

    static func peerId(_ value: Int64) -> PeerId? {
        guard value >= 0, value >> 35 < 1 << 24, (value >> 32) & 0x7 <= 3 else {
            return nil
        }
        return PeerId(value)
    }

    func postingProblem(_ chat: LocalAgentChat) -> String? {
        guard let peerId = peerId(chat), let peer = wait(context.account.postbox.transaction { $0.getPeer(peerId) }).flatMap({ $0 }) else {
            return nil
        }
        guard !canSendMessagesToPeer(EnginePeer(peer)) else {
            let cached = wait(context.account.postbox.transaction { $0.getPeerCachedData(peerId: peerId) }).flatMap { $0 }
            let stars = (cached as? CachedUserData)?.sendPaidMessageStars?.value ?? (cached as? CachedChannelData)?.sendPaidMessageStars?.value ?? 0
            guard stars > 0 else {
                return nil
            }
            return L.telegramAgent.environmentPaidMessages(chat.title, Int(stars))
        }
        return L.telegramAgent.environmentCannotPost(chat.title)
    }

    func messageId(_ id: Int32, in peerId: PeerId) -> MessageId {
        return MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id)
    }

    static func describe(_ message: Message) -> String {
        var parts: [String] = []
        for media in message.media {
            if media is TelegramMediaImage {
                parts.append(L.telegramAgent.environmentMediaPhoto)
            } else if let invoice = media as? TelegramMediaInvoice {
                parts.append(L.telegramAgent.environmentMediaInvoice(invoice.title))
            } else if let file = media as? TelegramMediaFile {
                if file.isVoice {
                    parts.append(L.telegramAgent.environmentMediaVoice)
                } else if file.isInstantVideo {
                    parts.append(L.telegramAgent.environmentMediaVideoMessage)
                } else if file.isSticker || file.isAnimatedSticker {
                    parts.append(L.telegramAgent.environmentMediaSticker)
                } else if file.isVideo {
                    parts.append(L.telegramAgent.environmentMediaVideo)
                } else if file.isMusic {
                    parts.append(L.telegramAgent.environmentMediaAudio(file.fileName.map { ": \($0)" } ?? ""))
                } else {
                    parts.append(L.telegramAgent.environmentMediaFile(file.fileName.map { ": \($0)" } ?? ""))
                }
            } else if let poll = media as? TelegramMediaPoll {
                parts.append((poll.isClosed ? L.telegramAgent.environmentMediaClosedPoll(poll.text) : L.telegramAgent.environmentMediaPoll(poll.text)))
            } else if let todo = media as? TelegramMediaTodo {
                let done = Set(todo.completions.map(\.id))
                parts.append(L.telegramAgent.environmentMediaChecklist(todo.text, todo.items.enumerated().map { "\($0.offset). \(done.contains($0.element.id) ? "☑" : "☐") \($0.element.text)" }.joined(separator: "; ")))
            } else if let map = media as? TelegramMediaMap {
                parts.append(map.venue.map { L.telegramAgent.environmentMediaNamedLocation($0.title) } ?? L.telegramAgent.environmentMediaLocation)
            } else if let dice = media as? TelegramMediaDice {
                parts.append(dice.value.map { L.telegramAgent.environmentMediaDiceRolled(dice.emoji, Int($0)) } ?? L.telegramAgent.environmentMediaDiceRolling(dice.emoji))
            } else if media is TelegramMediaContact {
                parts.append(L.telegramAgent.environmentMediaContact)
            } else if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
                parts.append(L.telegramAgent.environmentMediaLink(content.title ?? content.url))
            } else if media is TelegramMediaAction {
                parts.append(L.telegramAgent.environmentMediaService)
            } else {
                parts.append(L.telegramAgent.environmentMediaMedia)
            }
        }
        if !message.text.isEmpty {
            parts.append(message.text)
        } else if let rich = message.attributes.first(where: { $0 is RichTextMessageAttribute }) as? RichTextMessageAttribute {
            let text = AgentRichText.text(rich.fullInstantPage ?? rich.instantPage)
            if !text.isEmpty {
                parts.append(text)
            }
        }
        return parts.joined(separator: " ")
    }

    func isOutgoing(_ message: Message) -> Bool {
        if message.id.peerId == context.peerId {
            return !message.effectivelyIncoming(context.peerId)
        }
        return !message.flags.contains(.Incoming)
    }

    func localMessage(_ message: Message, chatTitle: String) -> LocalAgentMessage {
        let outgoing = isOutgoing(message)
        return LocalAgentMessage(id: message.id.id, date: message.timestamp, from: outgoing ? "me" : (message.author?.debugDisplayTitle ?? chatTitle), outgoing: outgoing, text: TelegramAgentEnvironment.describe(message), details: TelegramAgentEnvironment.details(message))
    }

    func chat(from peer: Peer, unread: Int32?) -> LocalAgentChat {
        let kind: LocalAgentChat.Kind
        if peer.id == context.peerId {
            kind = .saved
        } else if peer is TelegramSecretChat {
            kind = .secret
        } else if peer.id.namespace == Namespaces.Peer.CloudUser && peer.id.id._internalGetInt64Value() == TelegramAgentEnvironment.serviceUserId {
            kind = .service
        } else if let user = peer as? TelegramUser {
            kind = user.botInfo != nil ? .bot : .user
        } else if let channel = peer as? TelegramChannel, case .broadcast = channel.info {
            kind = .channel
        } else {
            kind = .group
        }
        let title = kind == .saved ? TelegramAgentEnvironment.savedMessagesTitle : peer.debugDisplayTitle
        return LocalAgentChat(id: String(peer.id.toInt64()), title: title, kind: kind, username: peer.addressName, unread: unread)
    }

    func chat(from peer: Peer) -> LocalAgentChat {
        return chat(from: peer, unread: unreadCounts([peer.id])[peer.id] ?? 0)
    }

    func chats(from peers: [Peer]) -> [LocalAgentChat] {
        let peers = peers.filter { agentCanSee($0.id) }
        let unread = unreadCounts(peers.map { $0.id })
        return peers.map { chat(from: $0, unread: unread[$0.id] ?? 0) }
    }

    func unreadCounts(_ peerIds: [PeerId]) -> [PeerId: Int32] {
        let items = Set(peerIds).map { TelegramEngine.EngineData.Item.Messages.PeerUnreadCount(id: $0) }
        guard !items.isEmpty, let counts = wait(context.engine.data.get(EngineDataMap(items))) else {
            return [:]
        }
        return counts.mapValues { Int32(clamping: $0) }
    }

    static let savedAliases: Set<String> = ["me", "self", "saved", "saved messages", "@me"]

    func agentCanSee(_ peerId: PeerId) -> Bool {
        return !HiddenChatsContext.context(for: context.account).current.hiddenPeerIds.contains(peerId)
    }

    private func visibleChat(_ chat: LocalAgentChat?) -> LocalAgentChat? {
        guard let chat = chat, let peerId = peerId(chat) else {
            return chat
        }
        return agentCanSee(peerId) ? chat : nil
    }

    func resolveChat(_ reference: String) -> LocalAgentChat? {
        return visibleChat(resolveAnyChat(reference))
    }

    private func resolveAnyChat(_ reference: String) -> LocalAgentChat? {
        if TelegramAgentEnvironment.savedAliases.contains(reference.lowercased()) {
            return wait(context.account.postbox.transaction { $0.getPeer(self.context.peerId) }).flatMap { $0 }.map { chat(from: $0) }
        }
        if reference.hasPrefix("+"), reference.dropFirst().allSatisfy({ $0.isNumber || $0 == " " || $0 == "-" }) {
            let phone = reference.filter { $0.isNumber }
            return wait(context.engine.peers.resolvePeerByPhone(phone: phone), timeout: 15).flatMap { $0 }.map { chat(from: $0._asPeer()) }
        }
        if let value = Int64(reference) {
            guard let peerId = TelegramAgentEnvironment.peerId(value) else {
                return nil
            }
            let postbox = context.account.postbox
            let peer = wait(postbox.transaction { transaction -> Peer? in
                return transaction.getPeer(peerId)
            })
            return peer.flatMap { $0 }.map { chat(from: $0) }
        }
        let isUsername = reference.hasPrefix("@")
        let titleMatch: () -> LocalAgentChat? = {
            return AgentChatTitleMatch.best(reference, among: self.recentChats(limit: 400) + self.archivedChats(limit: 100))
        }
        if !isUsername, let match = titleMatch() {
            return match
        }
        let name = isUsername ? String(reference.dropFirst()) : reference
        guard !name.isEmpty, name.count >= 4, name.allSatisfy({ ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "_" }), !TelegramAgentEnvironment.recentlyUnresolved(name) else {
            return isUsername ? titleMatch() : nil
        }
        if let found = resolveUsername(name) {
            return found
        }
        return isUsername ? titleMatch() : nil
    }

    func resolveUsername(_ name: String) -> LocalAgentChat? {
        return visibleChat(resolveAnyUsername(name))
    }

    private func resolveAnyUsername(_ name: String) -> LocalAgentChat? {
        guard !name.isEmpty, !TelegramAgentEnvironment.recentlyUnresolved(name) else {
            return nil
        }
        let resolved = wait(context.engine.peers.resolvePeerByName(name: name, referrer: nil) |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
            switch result {
            case .progress:
                return .complete()
            case let .result(peer):
                return .single(peer)
            }
        }, timeout: 15)
        if let peer = resolved.flatMap({ $0 }) {
            return chat(from: peer._asPeer())
        }
        TelegramAgentEnvironment.noteUnresolved(name)
        return nil
    }

    private static let unresolvedLock = NSLock()
    private static var unresolved: [String: Date] = [:]
    static let unresolvedRetry: TimeInterval = 600

    static func recentlyUnresolved(_ name: String, now: Date = Date()) -> Bool {
        unresolvedLock.lock()
        defer { unresolvedLock.unlock() }
        guard let date = unresolved[name.lowercased()] else {
            return false
        }
        return now.timeIntervalSince(date) < unresolvedRetry
    }

    static func noteUnresolved(_ name: String, now: Date = Date()) {
        unresolvedLock.lock()
        unresolved = unresolved.filter { now.timeIntervalSince($0.value) < unresolvedRetry }
        unresolved[name.lowercased()] = now
        unresolvedLock.unlock()
    }

    func recentChats(limit: Int) -> [LocalAgentChat] {
        return chats(group: .root, limit: limit)
    }

    func archivedChats(limit: Int) -> [LocalAgentChat] {
        return chats(group: .archive, limit: limit)
    }

    private func chats(group: EngineChatList.Group, limit: Int) -> [LocalAgentChat] {
        guard let list = wait(context.engine.messages.chatList(group: group, count: limit)) else {
            return []
        }
        return list.items.sorted(by: { $0.index > $1.index }).compactMap { item in
            guard let peer = item.renderedPeer.peer?._asPeer(), agentCanSee(peer.id) else {
                return nil
            }
            var chat = chat(from: peer, unread: item.readCounters?.count ?? 0)
            if let last = item.messages.max(by: { $0.index < $1.index }) {
                chat.lastOutgoing = isOutgoing(last._asMessage())
                chat.lastDate = last.timestamp
            }
            return chat
        }
    }

    func messages(in chat: LocalAgentChat, limit: Int) -> [LocalAgentMessage] {
        return messages(in: chat, limit: limit, before: nil)
    }

    func messages(in chat: LocalAgentChat, limit: Int, before: Int32?) -> [LocalAgentMessage] {
        return (try? history(in: chat, limit: limit, before: before).get()) ?? []
    }

    static let historyNotLoaded = L.telegramAgent.environmentHistoryNotLoaded
    static let olderNotLoaded = L.telegramAgent.environmentOlderNotLoaded
    static let newerNotLoaded = L.telegramAgent.environmentNewerNotLoaded
    static let earlierInOldGroup = L.telegramAgent.environmentEarlierInOldGroup
    static let olderNotLoadedChats = L.telegramAgent.environmentOlderNotLoadedChats

    func index(of id: Int32, in chat: LocalAgentChat, peerId: PeerId) -> MessageIndex? {
        let messageId = messageId(id, in: peerId)
        if let index = wait(context.account.postbox.transaction { $0.getMessage(messageId)?.index }).flatMap({ $0 }) {
            return index
        }
        return loadMessage(id, in: chat)?.index
    }

    func history(in chat: LocalAgentChat, limit: Int, before: Int32?, topic: Int64? = nil) -> Result<[LocalAgentMessage], LocalAgentActionError> {
        return page(in: chat, limit: limit, before: before, topic: topic).map(\.messages)
    }

    func page(in chat: LocalAgentChat, limit: Int, before: Int32?, topic: Int64?) -> Result<LocalAgentHistoryPage, LocalAgentActionError> {
        guard let peerId = peerId(chat), agentCanSee(peerId) else {
            return .failure(.chatNotFound(chat.id))
        }
        var anchor: MessageHistoryAnchorIndex = .upperBound
        var edge: MessageIndex?
        if let before {
            guard let index = index(of: before, in: chat, peerId: peerId) else {
                return .failure(.failed(L.telegramAgent.environmentMessageNotFound(Int(before))))
            }
            anchor = .message(index)
            edge = index
        }
        let signal = context.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: topic), index: anchor, anchorIndex: anchor, count: max(10, before == nil ? limit : limit * 2 + 2), ignoreRelatedChats: true, fixedCombinedReadStates: nil)
        func earlier(_ view: MessageHistoryView) -> [MessageHistoryEntry] {
            return view.entries.filter { TelegramAgentEnvironment.isEarlier($0.message.index, than: edge, in: peerId) }
        }
        let key = patienceKey(peerId, topic: topic)
        var whole = false
        let loaded = TelegramAgentEnvironment.settled(signal, patience: { self.holePatience(key) }, timeout: 15, usable: { view, _, _ in
            !view.isLoading
        }, complete: { view, _, _ in
            let found = earlier(view)
            if found.count >= limit {
                whole = true
            } else {
                let lowest = found.first { $0.message.id.namespace == Namespaces.Message.Cloud }?.message.id.id
                whole = TelegramAgentEnvironment.historyIsWhole(found: found.count, limit: limit, holes: self.holes(in: peerId, topic: topic), below: lowest ?? before)
            }
            return whole
        }, ranOut: {
            TelegramAgentEnvironment.readPatience.ranOut(key)
        }, unsettled: {
            whole = false
        })
        guard let (view, _, _) = loaded else {
            return .failure(.failed(TelegramAgentEnvironment.historyNotLoaded))
        }
        let found = earlier(view)
        let elsewhere = topic == nil && whole && found.count < limit && earlierHistoryElsewhere(peerId, view: view)
        return .success(LocalAgentHistoryPage(messages: found.suffix(limit).map { localMessage($0.message, chatTitle: chat.title) }, olderNotLoaded: !whole, olderElsewhere: elsewhere))
    }

    func earlierHistoryElsewhere(_ peerId: PeerId, view: MessageHistoryView) -> Bool {
        guard peerId.namespace == Namespaces.Peer.CloudChannel else {
            return false
        }
        let upgraded = view.entries.contains { entry in
            entry.message.media.contains { media in
                if let action = media as? TelegramMediaAction, case .channelMigratedFromGroup = action.action {
                    return true
                }
                return false
            }
        }
        if TelegramAgentEnvironment.continuesElsewhere(peers: view.entries.map { $0.message.id.peerId }, upgraded: upgraded, in: peerId) {
            return true
        }
        return wait(context.account.postbox.transaction { ($0.getPeerCachedData(peerId: peerId) as? CachedChannelData)?.migrationReference != nil }) ?? false
    }

    func searchMessages(_ query: String, in chat: LocalAgentChat?, limit: Int) -> [(chat: LocalAgentChat, message: LocalAgentMessage)] {
        return searchMessages(query, in: chat, filter: LocalAgentSearchFilter(), limit: limit)
    }

    func searchMessages(_ query: String, in chat: LocalAgentChat?, filter: LocalAgentSearchFilter, limit: Int) -> [(chat: LocalAgentChat, message: LocalAgentMessage)] {
        return (try? foundMessages(query, in: chat, filter: filter, limit: limit).get()) ?? []
    }

    static let searchNotAnswered = L.telegramAgent.environmentSearchNotAnswered

    func foundMessages(_ query: String, in chat: LocalAgentChat?, filter: LocalAgentSearchFilter, limit: Int) -> Result<[(chat: LocalAgentChat, message: LocalAgentMessage)], LocalAgentActionError> {
        if filter.tag == nil, let problem = emptySearchProblem(query, in: chat, filter: filter) {
            return .failure(problem)
        }
        guard let location = searchLocation(in: chat, filter: filter, query: query) else {
            return .failure(.chatNotFound(chat?.title ?? filter.from?.title ?? ""))
        }
        guard let found = search(location, query: query, limit: limit) else {
            return .failure(.failed(TelegramAgentEnvironment.searchNotAnswered))
        }
        return .success(found)
    }

    func foundMessages(_ query: String, in chat: LocalAgentChat?, filter: LocalAgentSearchFilter, offset: Int, limit: Int, timeout: TimeInterval, visible: @escaping (LocalAgentChat) -> Bool) -> Result<LocalAgentSearchPage, LocalAgentActionError> {
        if filter.tag == nil, let problem = emptySearchProblem(query, in: chat, filter: filter) {
            return .failure(problem)
        }
        guard let location = searchLocation(in: chat, filter: filter, query: query) else {
            return .failure(.chatNotFound(chat?.title ?? filter.from?.title ?? ""))
        }
        let key = LocalAgentActionDispatcher.searchCursorKey(query, in: chat, filter: filter)
        let cursor = (offset > 0 ? searchCursors.take(key) : nil) ?? LocalAgentSearchCursor<Message, MessageId, SearchMessagesState>(key: { $0.id })
        let wanted = offset + limit + 1
        let keep: (Message) -> Bool = { message in
            guard self.agentCanSee(message.id.peerId), let peer = message.peers[message.id.peerId] else {
                return false
            }
            return visible(self.chat(from: peer, unread: nil))
        }
        let messages = context.engine.messages
        let stop = cursor.advance(wanted: wanted, deadline: Date().addingTimeInterval(max(1, timeout)), scanLimit: wanted + LocalAgentActionDispatcher.searchScanSlack, keep: keep) { state, size, seconds in
            guard let (result, next) = self.wait(messages.searchMessages(location: location, query: query, state: state, limit: Int32(size)), timeout: seconds) else {
                return nil
            }
            return LocalAgentSearchBatch(items: result.messages, completed: result.completed, next: next)
        }
        if !cursor.fetched {
            return .failure(.failed(TelegramAgentEnvironment.searchNotAnswered))
        }
        searchCursors.put(cursor, for: key)
        let kept = cursor.items.filter(keep)
        let page = Array(kept.dropFirst(offset).prefix(limit))
        let unread = unreadCounts(page.map { $0.id.peerId })
        let results: [(chat: LocalAgentChat, message: LocalAgentMessage)] = page.compactMap { message in
            guard let peer = message.peers[message.id.peerId] else {
                return nil
            }
            let found = self.chat(from: peer, unread: unread[peer.id] ?? 0)
            return (found, localMessage(message, chatTitle: found.title))
        }
        let more = kept.count > offset + limit
        return .success(LocalAgentSearchPage(results: results, more: more, stopped: more ? nil : stop))
    }

    static func tags(_ type: LocalAgentMessageType) -> MessageTags {
        switch type {
        case .photo: return .photo
        case .video: return .video
        case .file: return .file
        case .link: return .webPage
        case .voice: return .voiceOrInstantVideo
        case .music: return .music
        case .gif: return .gif
        case .poll: return .polls
        case .pinned: return .pinned
        }
    }

    static func lastSeen(_ presence: EnginePeer.Presence?, now: Int32 = Int32(Date().timeIntervalSince1970)) -> String? {
        guard let presence else {
            return nil
        }
        switch presence.status {
        case let .present(until):
            return until >= now ? "online" : ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(until)))
        case .recently:
            return "recently"
        case .lastWeek:
            return "within a week"
        case .lastMonth:
            return "within a month"
        case .longTimeAgo:
            return "a long time ago"
        }
    }

    func folders() -> [LocalAgentFolder]? {
        return wait(context.engine.peers.currentChatListFilters()).map { $0.compactMap(TelegramAgentEnvironment.folder) }
    }

    static func folder(_ filter: ChatListFilter) -> LocalAgentFolder? {
        guard case let .filter(id, title, emoticon, data) = filter else {
            return nil
        }
        let categories: [(ChatListFilterPeerCategories, String)] = [(.contacts, "contacts"), (.nonContacts, "non_contacts"), (.groups, "groups"), (.channels, "channels"), (.bots, "bots")]
        var includes = categories.filter { data.categories.contains($0.0) }.map { $0.1 }
        if data.excludeMuted {
            includes.append("except muted")
        }
        if data.excludeRead {
            includes.append("only unread")
        }
        if data.excludeArchived {
            includes.append("except archived")
        }
        let color = data.color.flatMap { Int($0.rawValue) }.flatMap { LocalAgentFolderRules.colors.indices.contains($0) ? LocalAgentFolderRules.colors[$0] : nil }
        return LocalAgentFolder(id: id, title: title.text, emoji: emoticon, includes: includes, chats: data.includePeers.peers.count, color: color)
    }

    func chats(inFolder id: Int32, limit: Int) -> [LocalAgentChat]? {
        guard let hooks = LocalAgentHooks.shared, let filters = wait(context.engine.peers.currentChatListFilters()), let filter = filters.first(where: { $0.id == id }), let predicate = hooks.folderPredicate(filter) else {
            return nil
        }
        let signal = context.account.viewTracker.tailChatListView(groupId: .root, filterPredicate: predicate, count: limit)
        guard let (view, _) = wait(signal, timeout: 15) else {
            return nil
        }
        return view.entries.reversed().compactMap { entry in
            guard case let .MessageEntry(data) = entry, let peer = data.renderedPeer.peer, agentCanSee(peer.id) else {
                return nil
            }
            return chat(from: peer, unread: data.readState?.state.count ?? 0)
        }
    }

    private func updateFolders(_ id: Int32, _ change: @escaping (ChatListFilter) -> ChatListFilter?) -> LocalAgentFolder? {
        var updated: ChatListFilter?
        let signal = context.engine.peers.updateChatListFiltersInteractively { filters in
            return filters.compactMap { filter in
                guard filter.id == id else {
                    return filter
                }
                updated = change(filter)
                return updated
            }
        }
        guard wait(signal) != nil else {
            return nil
        }
        return updated.flatMap(TelegramAgentEnvironment.folder)
    }

    private func folderLimits() -> (folders: Int, chats: Int) {
        let isPremium = wait(context.account.postbox.transaction { ($0.getPeer(self.context.peerId) as? TelegramUser)?.isPremium ?? false }) ?? false
        guard let limits = wait(context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: isPremium))) else {
            return (10, 100)
        }
        return (Int(limits.maxFoldersCount), Int(limits.maxFolderChatsCount))
    }

    func createFolder(title: String, emoji: String?, chats: [LocalAgentChat]) -> Result<LocalAgentFolder, LocalAgentActionError> {
        guard let filters = wait(context.engine.peers.currentChatListFilters()) else {
            return .failure(.failed(L.telegramAgent.environmentFoldersNotLoaded))
        }
        let limits = folderLimits()
        if filters.filter({ if case .filter = $0 { return true } else { return false } }).count >= limits.folders {
            return .failure(.failed(L.telegramAgent.environmentFolderLimit(Int(limits.folders))))
        }
        if chats.count > limits.chats {
            return .failure(.failed(L.telegramAgent.environmentFolderChatLimit(Int(limits.chats))))
        }
        var include = ChatListFilterIncludePeers()
        include.setPeers(chats.compactMap { peerId($0) })
        let id = context.engine.peers.generateNewChatListFilterId(filters: filters)
        let data = ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: include, excludePeers: [], color: nil)
        let filter = ChatListFilter.filter(id: id, title: ChatFolderTitle(text: title, entities: [], enableAnimations: true), emoticon: emoji, data: data)
        guard wait(context.engine.peers.updateChatListFiltersInteractively { $0 + [filter] }) != nil, let folder = TelegramAgentEnvironment.folder(filter) else {
            return .failure(.failed("could not create the folder"))
        }
        return .success(folder)
    }

    func setFolderRules(_ id: Int32, rules: LocalAgentFolderRules) -> Result<LocalAgentFolder, LocalAgentActionError> {
        let names: [(String, ChatListFilterPeerCategories)] = [("contacts", .contacts), ("non_contacts", .nonContacts), ("groups", .groups), ("channels", .channels), ("bots", .bots)]
        let folder = updateFolders(id) { filter in
            guard case let .filter(id, title, emoticon, current) = filter else {
                return filter
            }
            var data = current
            if let types = rules.types {
                data.categories = ChatListFilterPeerCategories(names.filter { types.contains($0.0) }.map(\.1))
            }
            data.excludeMuted = rules.excludeMuted ?? data.excludeMuted
            data.excludeRead = rules.excludeRead ?? data.excludeRead
            data.excludeArchived = rules.excludeArchived ?? data.excludeArchived
            if let color = rules.color {
                data.color = LocalAgentFolderRules.colors.firstIndex(of: color).map { PeerNameColor(rawValue: Int32($0)) }
            }
            let emoji = rules.emoji.map { $0.isEmpty ? nil : $0 } ?? emoticon
            return .filter(id: id, title: title, emoticon: emoji, data: data)
        }
        return folder.map { .success($0) } ?? .failure(.failed("could not change the folder"))
    }

    func editFolder(_ id: Int32, title: String?, add: [LocalAgentChat], remove: [LocalAgentChat]) -> Result<LocalAgentFolder, LocalAgentActionError> {
        let addIds = add.compactMap { peerId($0) }
        let removeIds = Set(remove.compactMap { peerId($0) })
        let maxChats = folderLimits().chats
        var tooMany = false
        let folder = updateFolders(id) { filter in
            guard case let .filter(id, currentTitle, emoticon, current) = filter else {
                return filter
            }
            var data = current
            for peer in addIds {
                _ = data.addIncludePeer(peerId: peer)
            }
            var peers = data.includePeers
            peers.setPeers(peers.peers.filter { !removeIds.contains($0) })
            for peer in removeIds {
                peers.removePinnedPeer(peer)
            }
            data.includePeers = peers
            if data.includePeers.peers.count > maxChats {
                tooMany = true
                return filter
            }
            return .filter(id: id, title: title.map { ChatFolderTitle(text: $0, entities: [], enableAnimations: true) } ?? currentTitle, emoticon: emoticon, data: data)
        }
        if tooMany {
            return .failure(.failed(L.telegramAgent.environmentFolderChatLimit(Int(maxChats))))
        }
        return folder.map { .success($0) } ?? .failure(.failed("could not change the folder"))
    }

    func deleteFolder(_ id: Int32) -> Bool {
        var found = false
        let signal = context.engine.peers.updateChatListFiltersInteractively { filters in
            found = filters.contains { $0.id == id }
            return filters.filter { $0.id != id }
        }
        return wait(signal) != nil && found
    }

    func searchPublic(_ query: String, limit: Int) -> [(chat: LocalAgentChat, subscribers: Int32?)]? {
        guard let (mine, global) = wait(context.engine.contacts.searchRemotePeers(query: query), timeout: 20) else {
            return nil
        }
        var seen = Set<String>()
        let unread = unreadCounts((global + mine).map { $0.peer.id })
        return (global + mine).compactMap { found -> (chat: LocalAgentChat, subscribers: Int32?)? in
            let chat = self.chat(from: found.peer._asPeer(), unread: unread[found.peer.id] ?? 0)
            guard seen.insert(chat.id).inserted else {
                return nil
            }
            return (chat, found.subscribers)
        }.prefix(limit).map { $0 }
    }

    func contacts(limit: Int) -> [LocalAgentPerson]? {
        guard let list = wait(context.engine.data.get(TelegramEngine.EngineData.Item.Contacts.List(includePresences: true))) else {
            return nil
        }
        return list.peers.prefix(limit).map { peer in
            LocalAgentPerson(chat: chat(from: peer._asPeer(), unread: nil), lastSeen: TelegramAgentEnvironment.lastSeen(list.presences[peer.id]))
        }.sorted { ($0.lastSeen == "online" ? 0 : 1, $0.chat.title) < ($1.lastSeen == "online" ? 0 : 1, $1.chat.title) }
    }

    func members(of chat: LocalAgentChat, query: String?, adminsOnly: Bool, limit: Int) -> [LocalAgentPerson]? {
        guard let peerId = peerId(chat) else {
            return nil
        }
        if peerId.namespace == Namespaces.Peer.CloudChannel {
            let filter: ChannelMembersCategoryFilter = query.map { .search($0) } ?? .all
            let category: ChannelMembersCategory = adminsOnly ? .admins : .recent(filter)
            let hiddenCount = HiddenChatsContext.context(for: context.account).current.hiddenPeerIds.count
            let asked = Int32(min(LocalAgentActionDispatcher.memberListCap, max(1, limit) + min(hiddenCount, LocalAgentActionDispatcher.memberListCap)))
            guard let found = wait(context.engine.peers.channelMembers(peerId: peerId, category: category, offset: 0, limit: asked), timeout: 20), var participants = found else {
                return nil
            }
            participants = participants.filter { agentCanSee($0.peer.id) }
            if !adminsOnly, let bots = wait(context.engine.peers.channelMembers(peerId: peerId, category: .bots(filter), offset: 0, limit: 50), timeout: 20).flatMap({ $0 }) {
                let known = Set(participants.map { $0.peer.id })
                participants += bots.filter { !known.contains($0.peer.id) && agentCanSee($0.peer.id) }
            }
            return participants.map { item in
                let role: String?
                switch item.participant {
                case .creator:
                    role = "owner"
                case let .member(_, _, adminInfo, _, rank, _):
                    role = rank ?? (adminInfo != nil ? "admin" : nil)
                }
                return LocalAgentPerson(chat: self.chat(from: item.peer._asPeer(), unread: nil), lastSeen: TelegramAgentEnvironment.lastSeen(item.presences[item.peer.id].map(EnginePeer.Presence.init)), role: role)
            }
        }
        let members = wait(context.account.postbox.transaction { transaction -> [(Peer, String?, PeerPresence?)] in
            guard let data = transaction.getPeerCachedData(peerId: peerId) as? CachedGroupData, let participants = data.participants else {
                return []
            }
            return participants.participants.compactMap { participant in
                guard self.agentCanSee(participant.peerId), let peer = transaction.getPeer(participant.peerId) else {
                    return nil
                }
                let role: String?
                switch participant {
                case .creator:
                    role = "owner"
                case .admin:
                    role = "admin"
                case .member:
                    role = nil
                }
                return (peer, role, transaction.getPeerPresence(peerId: peer.id))
            }
        }) ?? []
        return members.compactMap { peer, role, presence in
            if adminsOnly && role == nil {
                return nil
            }
            let person = LocalAgentPerson(chat: self.chat(from: peer, unread: nil), lastSeen: TelegramAgentEnvironment.lastSeen(presence.map(EnginePeer.Presence.init)), role: role)
            if let query, !person.chat.title.localizedCaseInsensitiveContains(query) && !(person.chat.username?.localizedCaseInsensitiveContains(query) ?? false) {
                return nil
            }
            return person
        }
    }

    func join(_ chat: LocalAgentChat) -> String? {
        guard let peerId = peerId(chat), peerId.namespace == Namespaces.Peer.CloudChannel else {
            return "only public groups and channels can be joined this way"
        }
        switch finish(context.engine.peers.joinChannel(peerId: peerId, hash: nil), timeout: 20) {
        case .some(.none):
            return nil
        case let .some(.some(error)):
            switch error {
            case .tooMuchJoined:
                return L.telegramAgent.environmentTooManyChats
            case .inviteRequestSent:
                return nil
            default:
                return L.telegramAgent.environmentJoinRefused
            }
        case .none:
            return "joining timed out"
        }
    }

    func leave(_ chat: LocalAgentChat) -> Bool {
        guard let peerId = peerId(chat) else {
            return false
        }
        return wait(context.engine.peers.removePeerChat(peerId: peerId, reportChatSpam: false), timeout: 20) != nil
    }

    func pinChat(_ chat: LocalAgentChat, pinned: Bool) -> String? {
        guard let peerId = peerId(chat) else {
            return "unknown chat"
        }
        let isPinned = wait(context.account.postbox.transaction { $0.getPinnedItemIds(groupId: .root).contains(.peer(peerId)) }) ?? false
        if isPinned == pinned {
            return nil
        }
        switch wait(context.engine.peers.toggleItemPinned(location: .group(.root), itemId: .peer(peerId))) {
        case .done:
            return nil
        case let .limitExceeded(_, limit):
            return L.telegramAgent.environmentPinnedChatLimit(Int(limit))
        case .none:
            return "pinning timed out"
        }
    }

    func searchPosts(_ query: String, limit: Int) -> (posts: [LocalAgentPost], remaining: Int32?)? {
        let location: SearchMessagesLocation = .general(scope: .globalPosts(allowPaidStars: nil), groupId: nil, tags: nil, minDate: nil, maxDate: nil, folderId: nil, communityId: nil)
        guard let posts = search(location, query: query, limit: limit) else {
            return nil
        }
        let state = wait(context.engine.data.get(TelegramEngine.EngineData.Item.Messages.GlobalPostSearchState())).flatMap { $0 }
        return (posts, state?.remainingFreeSearches)
    }

    private func search(_ location: SearchMessagesLocation, query: String, limit: Int) -> [LocalAgentPost]? {
        let signal = context.engine.messages.searchMessages(location: location, query: query, state: nil, limit: Int32(limit))
        guard let (result, _) = wait(signal, timeout: 20) else {
            return nil
        }
        let unread = unreadCounts(result.messages.prefix(limit).map { $0.id.peerId })
        return result.messages.filter { agentCanSee($0.id.peerId) }.prefix(limit).compactMap { message in
            guard let peer = message.peers[message.id.peerId] else {
                return nil
            }
            let found = self.chat(from: peer, unread: unread[peer.id] ?? 0)
            return (found, localMessage(message, chatTitle: found.title))
        }
    }

    func news(_ feed: LocalAgentNewsFeed, limit: Int, unreadOnly: Bool) -> [LocalAgentPost]? {
        switch feed {
        case .added:
            guard newsServerAvailable else {
                return nil
            }
            let context = self.context.engine.feed.addedFeedContext(filterId: 0, requestsHeld: false)
            guard var state = wait(context.state |> filter { !$0.isLoadingInitial && (!$0.entries.isEmpty || $0.hasError) }, timeout: 20) ?? wait(context.state) else {
                return nil
            }
            if state.hasError && state.entries.isEmpty {
                return nil
            }
            if state.hasNewer {
                let semaphore = DispatchSemaphore(value: 0)
                context.jumpToNewest { _ in
                    semaphore.signal()
                }
                _ = semaphore.wait(timeout: .now() + 15)
                state = wait(context.state) ?? state
            }
            var entries = state.entries
            if unreadOnly, let read = state.readMaxPosition {
                entries = entries.filter { $0.position > read }
            }
            return posts(Array(entries.prefix(limit)))
        case .forYou:
            guard newsServerAvailable else {
                return nil
            }
            let context = self.context.engine.feed.forYouFeedContext(requestsHeld: false)
            let loaded = context.state |> filter { state in
                state.didLoadSnapshot && !state.isLoadingMore && (state.hasError || state.isExhausted || state.items.contains { if case .post = $0 { return true } else { return false } })
            }
            guard let state = wait(loaded, timeout: 25) ?? wait(context.state) else {
                return nil
            }
            let entries: [EngineFeedEntry] = state.items.compactMap { item in
                if case let .post(entry) = item {
                    return entry
                }
                return nil
            }
            if entries.isEmpty && state.hasError {
                return nil
            }
            return posts(Array(entries.prefix(limit)))
        }
    }

    func searchNews(_ query: String, limit: Int) -> [LocalAgentPost]? {
        guard newsServerAvailable, let found = wait(context.engine.feed.searchForYouPosts(query: query, limit: Int32(limit)), timeout: 20), let entries = found else {
            return nil
        }
        return posts(Array(entries.prefix(limit)))
    }

    private func posts(_ entries: [EngineFeedEntry]) -> [LocalAgentPost] {
        let resolved = wait(context.account.postbox.transaction { transaction -> [(Peer, [Message])] in
            return entries.compactMap { entry in
                guard let peer = transaction.getPeer(entry.peerId) else {
                    return nil
                }
                let messages = entry.messageIds.compactMap { transaction.getMessage($0) }
                return messages.isEmpty ? nil : (peer, messages)
            }
        }) ?? []
        let unread = unreadCounts(resolved.map { $0.0.id })
        return resolved.compactMap { peer, messages in
            if messages.contains(where: { $0.media.contains { $0 is TelegramMediaAction } }) {
                return nil
            }
            let chat = self.chat(from: peer, unread: unread[peer.id] ?? 0)
            let text = messages.map { TelegramAgentEnvironment.describe($0) }.filter { !$0.isEmpty }.joined(separator: " ")
            let first = messages[0]
            return (chat, LocalAgentMessage(id: first.id.id, date: first.timestamp, from: chat.title, outgoing: false, text: String(text.prefix(2000))))
        }
    }

    func chatInfo(_ chat: LocalAgentChat) -> [String: Any] {
        var object = chat.json
        guard let peerId = peerId(chat) else {
            return object
        }
        let data = context.engine.data.get(
            TelegramEngine.EngineData.Item.Peer.AboutText(id: peerId),
            TelegramEngine.EngineData.Item.Peer.ParticipantCount(id: peerId),
            TelegramEngine.EngineData.Item.Peer.IsContact(id: peerId),
            TelegramEngine.EngineData.Item.Peer.Presence(id: peerId),
            TelegramEngine.EngineData.Item.Peer.NotificationSettings(id: peerId)
        )
        if let (about, members, isContact, presence, notifications) = wait(data) {
            if chat.kind == .user, let lastSeen = TelegramAgentEnvironment.lastSeen(presence) {
                object["last_seen"] = lastSeen
            }
            if case let .muted(until) = notifications.muteState, until > Int32(Date().timeIntervalSince1970) {
                object["muted"] = true
            }
            if let text = about.knownValue.flatMap({ $0 }), !text.isEmpty {
                object["about"] = text
            }
            if let members {
                object["members"] = members
            }
            if chat.kind == .user || chat.kind == .bot {
                object["is_contact"] = isContact
            }
            if chat.kind == .group || chat.kind == .channel {
                let status = wait(context.account.postbox.transaction { transaction -> (Bool, Bool, Bool) in
                    switch transaction.getPeer(peerId) {
                    case let channel as TelegramChannel:
                        return (channel.participationStatus == .member, channel.flags.contains(.isCreator), channel.flags.contains(.isForum))
                    case let group as TelegramGroup:
                        if case .creator = group.role {
                            return (group.membership == .Member, true, false)
                        }
                        return (group.membership == .Member, false, false)
                    default:
                        return (false, false, false)
                    }
                })
                if let (member, owner, forum) = status {
                    object["is_member"] = member
                    object["is_owner"] = owner
                    object["forum"] = forum
                }
            }
        }
        return object
    }

    func unreadCount() -> (messages: Int32, chats: Int32) {
        guard let counters = wait(context.engine.data.get(TelegramEngine.EngineData.Item.Messages.TotalReadCounters())) else {
            return (0, 0)
        }
        return (counters.count(for: .filtered, in: .messages, with: .all), counters.count(for: .filtered, in: .chats, with: .all))
    }

    func openChat(_ chat: LocalAgentChat) -> Bool {
        return present(chat, text: nil)
    }

    func draft(_ text: String, in chat: LocalAgentChat) -> Bool {
        return present(chat, text: text)
    }

    private func present(_ chat: LocalAgentChat, text: String?) -> Bool {
        guard AppActions.isRegistered(.localAgentOpenChat), let peerId = peerId(chat) else {
            return false
        }
        let context = self.context
        self.onMainAsync {
            AppActions.perform(.localAgentOpenChat, context, (peerId, text))
        }
        return true
    }

    func send(_ text: String, to chat: LocalAgentChat) -> Bool {
        return send(text, to: chat, options: LocalAgentSendOptions())
    }

    private func availableEffects() -> [AvailableMessageEffects.MessageEffect]? {
        return wait(context.engine.stickers.availableMessageEffects() |> take(1), timeout: 15).flatMap { $0?.messageEffects }
    }

    func messageEffects() -> [String]? {
        return availableEffects().map { effects in
            effects.filter { !$0.isPremium || self.context.isPremium }.map(\.emoticon)
        }
    }

    func send(_ text: String, to chat: LocalAgentChat, options: LocalAgentSendOptions) -> Bool {
        guard let peerId = peerId(chat) else {
            return false
        }
        guard let parsed = importMarkdown(text) else { return false }
        var quote: EngineMessageReplyQuote?
        if let text = options.quote, let replyTo = options.replyTo {
            guard let original = wait(context.account.postbox.transaction { $0.getMessage(self.messageId(replyTo, in: peerId))?.text }).flatMap({ $0 }), let range = original.range(of: text) ?? original.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) else {
                return false
            }
            quote = EngineMessageReplyQuote(text: String(original[range]), offset: original.utf16.distance(from: original.startIndex, to: range.lowerBound), entities: [], media: nil)
        }
        let replyTo = (options.replyTo ?? options.topic.flatMap { $0 > 1 ? Int32(clamping: $0) : nil }).map { EngineMessageReplySubject(messageId: messageId($0, in: peerId), quote: quote, innerSubject: nil) }
        if options.effect != nil || options.noLinkPreview {
            var attributes: [MessageAttribute] = []
            if let effect = options.effect {
                guard let id = availableEffects()?.first(where: { LocalAgentActionDispatcher.sameEmoji($0.emoticon, effect) })?.id else {
                    return false
                }
                attributes.append(EffectMessageAttribute(id: id))
            }
            if options.noLinkPreview {
                attributes.append(OutgoingContentInfoMessageAttribute(flags: [.disableLinkPreviews]))
            }
            if !parsed.entities.isEmpty {
                attributes.append(TextEntitiesMessageAttribute(entities: parsed.entities))
            }
            if options.silent {
                attributes.append(NotificationInfoMessageAttribute(flags: .muted))
            }
            if let scheduleAt = options.scheduleAt {
                attributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: scheduleAt, repeatPeriod: nil))
            }
            let message: EnqueueMessage = .message(text: parsed.text, attributes: attributes, inlineStickers: [:], mediaReference: nil, threadId: options.topic, replyToMessageId: replyTo, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
            return !(wait(enqueueMessages(account: context.account, peerId: peerId, messages: [message])) ?? []).compactMap { $0 }.isEmpty
        }
        let ids = wait(context.engine.messages.enqueueOutgoingMessage(to: peerId, replyTo: replyTo, threadId: options.topic, content: .text(parsed.text, parsed.entities), silentPosting: options.silent, scheduleTime: options.scheduleAt))
        return !(ids ?? []).isEmpty
    }

    func edit(_ id: Int32, in chat: LocalAgentChat, text: String) -> String? {
        guard let peerId = peerId(chat) else {
            return "unknown chat"
        }
        guard let parsed = importMarkdown(text) else { return "could not format the message" }
        let signal = context.engine.messages.requestEditMessage(messageId: messageId(id, in: peerId), text: parsed.text, media: .keep, entities: TextEntitiesMessageAttribute(entities: parsed.entities), richText: nil, inlineStickers: [:])
        switch finish(signal, timeout: 20) {
        case .some(.none):
            return nil
        case .some(.some):
            return L.telegramAgent.environmentEditRefused
        case .none:
            return "the edit timed out"
        }
    }

    func delete(_ ids: [Int32], in chat: LocalAgentChat, forEveryone: Bool) -> Bool {
        guard let peerId = peerId(chat) else {
            return false
        }
        return finish(context.engine.messages.deleteMessagesInteractively(messageIds: ids.map { messageId($0, in: peerId) }, type: forEveryone ? .forEveryone : .forLocalPeer)) != nil
    }

    func forward(_ ids: [Int32], from source: LocalAgentChat, to target: LocalAgentChat) -> Bool {
        return forward(ids, from: source, to: target, hideNames: false, hideCaptions: false, silent: false)
    }

    func forward(_ ids: [Int32], from source: LocalAgentChat, to target: LocalAgentChat, hideNames: Bool, hideCaptions: Bool, silent: Bool) -> Bool {
        guard let sourceId = peerId(source), let targetId = peerId(target) else {
            return false
        }
        var attributes: [MessageAttribute] = []
        if hideNames || hideCaptions {
            attributes.append(ForwardOptionsMessageAttribute(hideNames: hideNames, hideCaptions: hideCaptions))
        }
        if silent {
            attributes.append(NotificationInfoMessageAttribute(flags: .muted))
        }
        let messages: [EnqueueMessage] = ids.map { .forward(source: messageId($0, in: sourceId), threadId: nil, grouping: .auto, attributes: attributes, correlationId: nil) }
        let result = wait(enqueueMessages(account: context.account, peerId: targetId, messages: messages))
        return !(result ?? []).compactMap { $0 }.isEmpty
    }

    func react(_ id: Int32, in chat: LocalAgentChat, emoji: String?) -> Bool {
        guard let peerId = peerId(chat) else {
            return false
        }
        context.engine.messages.setMessageReactions(ids: [messageId(id, in: peerId)], reactions: emoji.map { [.builtin($0)] } ?? [])
        return true
    }

    func pin(_ id: Int32, in chat: LocalAgentChat, unpin: Bool, silent: Bool) -> String? {
        guard let peerId = peerId(chat) else {
            return "unknown chat"
        }
        let target = messageId(id, in: peerId)
        switch finish(context.engine.messages.requestUpdatePinnedMessage(peerId: peerId, update: unpin ? .clear(id: target) : .pin(id: target, silent: silent, forThisPeerOnlyIfPossible: false))) {
        case .some(.none):
            return nil
        case .some(.some):
            return L.telegramAgent.environmentPinRefused
        case .none:
            return "pinning timed out"
        }
    }

    func markRead(_ chat: LocalAgentChat) -> Bool {
        guard let peerId = peerId(chat) else {
            return false
        }
        let signal = context.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: 10, fixedCombinedReadStates: nil)
            |> filter { view, _, _ in !view.isLoading }
        guard let (view, _, _) = wait(signal, timeout: 15), let last = view.entries.last else {
            return false
        }
        guard finish(context.engine.messages.applyMaxReadIndexInteractively(index: last.message.index)) != nil else {
            return false
        }
        _ = finish(clearPeerUnseenPersonalMessagesInteractively(account: context.account, peerId: peerId, threadId: nil))
        _ = finish(clearPeerUnseenReactionsAndPollVotesInteractively(account: context.account, peerId: peerId, threadId: nil))
        return true
    }

    func mute(_ chat: LocalAgentChat, minutes: Int?) -> Bool {
        guard let peerId = peerId(chat) else {
            return false
        }
        let interval: Int32
        if let minutes {
            interval = minutes <= 0 ? 0 : (minutes > 366 * 1440 ? Int32.max : Int32(minutes * 60))
        } else {
            interval = Int32.max
        }
        return finish(context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: nil, muteInterval: interval)) != nil
    }

    func archive(_ chat: LocalAgentChat, archived: Bool) -> Bool {
        guard let peerId = peerId(chat) else {
            return false
        }
        return finish(context.engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: archived ? .archive : .root)) != nil
    }

    func confirm(_ confirmation: LocalAgentConfirmation) -> LocalAgentPendingConfirmation.Outcome {
        guard AppActions.isRegistered(.localAgentConfirm) else {
            return .declined
        }
        let semaphore = DispatchSemaphore(value: 0)
        var outcome = LocalAgentPendingConfirmation.Outcome.declined
        let context = self.context
        self.onMainAsync {
            AppActions.perform(.localAgentConfirm, context, (confirmation, { result in
                outcome = result
                semaphore.signal()
            }))
        }
        guard waitForAgentOperation(semaphore, timeout: 170) else {
            return LocalAgentOperationAccess.isAllowed ? .expired : .declined
        }
        return outcome
    }

    func handOff(_ confirmation: LocalAgentConfirmation) -> Bool {
        guard AppActions.isRegistered(.localAgentConfirm), confirmation.handsOff else {
            return false
        }
        let semaphore = DispatchSemaphore(value: 0)
        var taken = false
        let context = self.context
        self.onMainAsync {
            AppActions.perform(.localAgentConfirm, context, (confirmation, { result in
                taken = result == .approved
                semaphore.signal()
            }))
        }
        return waitForAgentOperation(semaphore, timeout: 5) && taken
    }
}

extension LocalAgentFolder {
    public init?(_ filter: ChatListFilter) {
        guard let folder = TelegramAgentEnvironment.folder(filter) else {
            return nil
        }
        self = folder
    }
}
