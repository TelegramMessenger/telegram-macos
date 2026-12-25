import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

public final class LoomTelegramEngineWriteBackend: TelegramWriteBackend {
    let engine: TelegramEngine
    public init(engine: TelegramEngine) { self.engine = engine }
    private func cachedPeerValue<T>(_ id: TelegramReadPeerID, fallback: T, _ project: @escaping (Peer?) -> T) -> T {
        let semaphore = DispatchSemaphore(value: 0), result = Atomic(value: fallback)
        let disposable = engine.account.postbox.transaction { transaction in
            project(transaction.getPeer(peerID(id)))
        }.startStandalone(next: { value in
            _ = result.swap(value)
            semaphore.signal()
        })
        defer { disposable.dispose() }
        guard semaphore.wait(timeout: .now() + 0.05) == .success else { return fallback }
        return result.with { $0 }
    }
    public func resolvePeerTitle(_ peerId: TelegramReadPeerID) -> String? { cachedPeerValue(peerId, fallback: nil) { $0?.debugDisplayTitle } }
    public func canPinMessages(in peerId: TelegramReadPeerID) -> Bool {
        cachedPeerValue(peerId, fallback: false) { peer in
            if peer is TelegramUser { return true }
            if let group = peer as? TelegramGroup {
                switch group.role {
                case .creator: return true
                case let .admin(rights, _): return rights.rights.contains(.canPinMessages)
                case .member: return false
                }
            }
            if let channel = peer as? TelegramChannel { return channel.flags.contains(.isCreator) || channel.adminRights?.rights.contains(.canPinMessages) == true }
            return false
        }
    }
    public func supportsUndo(_ operation: TelegramWriteOperation) -> Bool {
        switch operation {
        case .sendText, .reply, .scheduleMessage, .createPoll: return true
        default: return operation.isGenerated && operation.isUndoable
        }
    }
    public func hasAdminRight(_ right: TelegramWriteAdminRight, in peerId: TelegramReadPeerID) -> Bool {
        let flag: TelegramChatAdminRightsFlags
        switch right {
        case .pinMessages: return canPinMessages(in: peerId)
        case .changeInfo: flag = .canChangeInfo
        case .manageTopics: flag = .canManageTopics
        }
        return cachedPeerValue(peerId, fallback: false) { peer in
            if let group = peer as? TelegramGroup {
                guard right == .changeInfo else { return false }
                switch group.role {
                case .creator: return true
                case let .admin(rights, _): return rights.rights.contains(flag)
                case .member: return false
                }
            }
            if let channel = peer as? TelegramChannel {
                if right == .manageTopics && !channel.flags.contains(.isForum) { return false }
                return channel.flags.contains(.isCreator) || channel.adminRights?.rights.contains(flag) == true
            }
            return false
        }
    }
    private static func ownMessageSummary(_ message: Message) -> String {
        if !message.text.isEmpty { return message.text }
        if let poll = message.media.first(where: { $0 is TelegramMediaPoll }) as? TelegramMediaPoll { return "Poll: " + poll.text }
        return "(media without text)"
    }
    public func ownMessageTexts(_ ids: [TelegramReadMessageID]) -> [String]? {
        let targets = ids.map(messageID), semaphore = DispatchSemaphore(value: 0), result = Atomic<[String]?>(value: nil)
        let disposable = engine.account.postbox.transaction { transaction -> [String]? in
            var texts: [String] = []
            for id in targets {
                guard let message = transaction.getMessage(id), !message.flags.contains(.Incoming) else { return nil }
                texts.append(Self.ownMessageSummary(message))
            }
            return texts
        }.startStandalone(next: { value in
            _ = result.swap(value)
            semaphore.signal()
        })
        defer { disposable.dispose() }
        guard semaphore.wait(timeout: .now() + 0.05) == .success else { return nil }
        return result.with { $0 }
    }

    enum GeneratedWriteFailure { case rejected }
    func perform<T, E>(_ operation: TelegramWriteOperation, arguments: TelegramReadArguments, previous: Value?, _ signal: Signal<T, E>,
                       completion: @escaping (Result<TelegramWriteExecutionResult, TelegramAPIError>) -> Void,
                       result: @escaping (T?) -> [String: Value] = { _ in [:] }, undoValue: @escaping (T?) -> Value = { _ in .null }) {
        let last = Atomic<T?>(value: nil)
        _ = signal.startStandalone(next: { value in _ = last.swap(value) }, error: { _ in
            completion(.failure(TelegramAPIError(.backendFailed, operation: operation.rawValue)))
        }, completed: {
            let value = last.with { $0 }, output = TelegramWriteUndoPayload.result(operation, arguments: arguments, extra: result(value))
            var undo: Value?
            if operation.isUndoable { undo = TelegramWriteUndoPayload.make(operation, arguments: arguments, previous: previous ?? undoValue(value)) }
            completion(.success(TelegramWriteExecutionResult(result: output, undoPayload: undo)))
        })
    }
    func capture(_ signal: Signal<Value, NoError>, then: @escaping (Value) -> Void) { _ = (signal |> take(1)).startStandalone(next: { value in then(value) }) }
    func revert<T, E>(_ operation: TelegramWriteOperation, _ signal: Signal<T, E>, completion: @escaping (Result<Value, TelegramAPIError>) -> Void) {
        _ = signal.startStandalone(error: { _ in
            completion(.failure(TelegramAPIError(.backendFailed, operation: TelegramWriteOperation.undo.rawValue)))
        }, completed: { completion(.success(.record(["reverted": .string(operation.rawValue)]))) })
    }
    func currentMessageText(_ id: MessageId) -> Signal<Value, NoError> {
        engine.account.postbox.transaction { transaction -> Value in transaction.getMessage(id).map { Value.string($0.text) } ?? .null }
    }
    func currentPeerTitle(_ peerId: PeerId) -> Signal<Value, NoError> {
        engine.account.postbox.transaction { transaction -> Value in
            let peer = transaction.getPeer(peerId)
            if let channel = peer as? TelegramChannel { return .string(channel.title) }
            if let group = peer as? TelegramGroup { return .string(group.title) }
            return .null
        }
    }
    func currentPeerDescription(_ peerId: PeerId) -> Signal<Value, NoError> {
        engine.account.postbox.transaction { transaction -> Value in
            let cached = transaction.getPeerCachedData(peerId: peerId)
            let about = (cached as? CachedChannelData)?.about ?? (cached as? CachedGroupData)?.about
            return about.map(Value.string) ?? .null
        }
    }
    func currentContactName(_ peerId: PeerId) -> Signal<Value, NoError> {
        engine.account.postbox.transaction { transaction -> Value in
            let user = transaction.getPeer(peerId) as? TelegramUser
            return [ "isContact": .bool(transaction.isPeerContact(peerId: peerId)), "firstName": .string(user?.firstName ?? ""), "lastName": .string(user?.lastName ?? "")]
        }
    }
    func restoreContact(_ peerId: PeerId, previous: Value) -> Signal<Never, NoError> {
        guard case let .record(fields) = previous, fields["isContact"] == .bool(true) else { return engine.contacts.deleteContactPeerInteractively(peerId: peerId) }
        let firstName = fields["firstName"]?.asString ?? "", lastName = fields["lastName"]?.asString ?? ""
        return engine.contacts.updateContactName(peerId: peerId, firstName: firstName, lastName: lastName) |> ignoreValues
        |> `catch` { _ -> Signal<Never, NoError> in .complete() }
    }
    func setChatPinned(_ peerId: PeerId, pinned: Bool) -> Signal<Bool, GeneratedWriteFailure> {
        let item: PinnedItemId = .peer(peerId)
        return engine.account.postbox.transaction { transaction -> PeerGroupId in transaction.getPeerChatListIndex(peerId)?.0 ?? .root }
        |> mapToSignal { [engine] group -> Signal<(TogglePeerChatPinnedLocation, Bool), NoError> in
            let location: TogglePeerChatPinnedLocation = .group(group)
            return engine.peers.getPinnedItemIds(location: location) |> map { (location, $0.contains(item)) }
        } |> castError(GeneratedWriteFailure.self) |> mapToSignal { [engine] state -> Signal<Bool, GeneratedWriteFailure> in
            let (location, wasPinned) = state
            if wasPinned == pinned { return .single(wasPinned) }
            return engine.peers.toggleItemPinned(location: location, itemId: item) |> castError(GeneratedWriteFailure.self)
            |> mapToSignal { result -> Signal<Bool, GeneratedWriteFailure> in
                switch result {
                case .done: return .single(wasPinned)
                case .limitExceeded: return .fail(.rejected)
                }
            }
        }
    }
    func setChatInFolder(_ folderId: Int32, peerId: PeerId, included: Bool) -> Signal<Bool, GeneratedWriteFailure> {
        let previous = Atomic<Bool?>(value: nil)
        return engine.peers.updateChatListFiltersInteractively { filters in
            filters.map { item in
                guard case let .filter(id, title, emoticon, data) = item, id == folderId else { return item }
                var updated = data
                let contains = updated.includePeers.peers.contains(peerId)
                _ = previous.swap(contains)
                if included && !contains { updated.includePeers.setPeers(updated.includePeers.peers + [peerId]) } else if !included && contains { updated.includePeers.setPeers(updated.includePeers.peers.filter { $0 != peerId }) }
                return .filter(id: id, title: title, emoticon: emoticon, data: updated)
            }
        } |> castError(GeneratedWriteFailure.self) |> mapToSignal { _ -> Signal<Bool, GeneratedWriteFailure> in
            guard let value = previous.with({ $0 }) else { return .fail(.rejected) }
            return .single(value)
        }
    }
    func removeCreatedTopic(_ peerId: PeerId, threadId: Value) -> Signal<Never, GeneratedWriteFailure> {
        guard let raw = threadId.asString, let id = Int64(raw) else { return .fail(.rejected) }
        return engine.peers.removeForumChannelThread(id: peerId, threadId: id) |> castError(GeneratedWriteFailure.self)
    }
    private static func unpaidReactionUpdate(_ reaction: MessageReaction.Reaction) -> UpdateMessageReaction? {
        switch reaction {
        case let .builtin(value): return .builtin(value)
        case let .custom(fileId): return .custom(fileId: fileId, file: nil)
        case .stars: return nil
        }
    }
    public func executeWrite(_ operation: TelegramWriteOperation,
        arguments: TelegramReadArguments, completion: @escaping (Result<TelegramWriteExecutionResult, TelegramAPIError>) -> Void) {
        func fail(_ code: TelegramAPIErrorCode) { completion(.failure(TelegramAPIError(code, operation: operation.rawValue))) }
        func finish(_ result: Value, undo: Value? = nil) { completion(.success(TelegramWriteExecutionResult(result: result, undoPayload: undo))) }
        func sent(_ ids: [MessageId?], to peer: TelegramReadPeerID, extra: LoomRecord = [:]) {
            let messages = ids.compactMap { $0 }.map { project($0) }
            let target: LoomRecord = ["peerId": .string(peer.string), "messageIds": .list(messages)]
            var result = target
            for (key, value) in extra { result[key] = value }
            finish(.record(result), undo: messages.isEmpty ? nil : .record(target))
        }
        switch operation {
        case .sendText, .reply, .scheduleMessage:
            let scheduled = operation == .scheduleMessage, reply = arguments.messageId(scheduled ? 3 : operation == .reply ? 1 : 2)
            let timestamp = scheduled ? arguments.int32(2) : nil
            guard let peer = arguments.peerId(0), let text = arguments.string(operation == .reply ? 2 : 1),
                  !scheduled || timestamp != nil, operation != .reply || reply != nil else { return fail(.invalidArguments) }
            let subject = reply.map { EngineMessageReplySubject(messageId: messageID($0), quote: nil, innerSubject: nil) }
            _ = engine.messages.enqueueOutgoingMessage(to: peerID(peer), replyTo: subject, threadId: arguments.int64(scheduled ? 4 : 3), storyId: nil,
                content: .text(text, []), silentPosting: arguments.bool(scheduled ? 5 : 4) ?? false, scheduleTime: timestamp
            ).startStandalone(next: { ids in
                var extra: LoomRecord = [:]
                if let timestamp { extra["scheduleAt"] = .int(Int(timestamp)) }
                if operation == .reply, let reply { extra["replyToMessageId"] = .string(reply.string) }
                sent(ids, to: peer, extra: extra)
            })
        case .forward: fail(.confirmationUnavailable)
        case .react:
            guard let id = arguments.messageId(0), let raw = arguments.string(1),
                  let reaction = parseReactionKey(raw), let reactionUpdate = Self.unpaidReactionUpdate(reaction) else { return fail(.invalidArguments) }
            let target = messageID(id), remove = arguments.bool(2) ?? false
            let update: Signal<Never, NoError>
            if remove {
                update = engine.account.postbox.transaction { transaction -> [UpdateMessageReaction] in
                    guard let message = transaction.getMessage(target),
                          let reactions = mergedMessageReactions(attributes: message.attributes, isTags: false) else { return [] }
                    return reactions.reactions.compactMap { item in
                        guard item.isSelected, item.value != reaction else { return nil }
                        return Self.unpaidReactionUpdate(item.value)
                    }
                } |> mapToSignal { [engine] selected in
                    updateMessageReactionsInteractively(account: engine.account, messageIds: [target], reactions: selected, isLarge: false, storeAsRecentlyUsed: false)
                }
            } else {
                update = updateMessageReactionsInteractively(account: engine.account, messageIds: [target],
                    reactions: [reactionUpdate], isLarge: false, storeAsRecentlyUsed: false, add: true)
            }
            _ = update.startStandalone(completed: { finish(["messageId": .string(id.string), "reaction": .string(raw), "removed": .bool(remove)]) })
        case .markRead:
            guard let peer = arguments.peerId(0) else { return fail(.invalidArguments) }
            if let maxMsg = arguments.messageId(1) {
                _ = engine.messages.applyMaxReadMessageIdInteractively(messageId: messageID(maxMsg)).startStandalone(next: { _ in finish(["peerId": .string(peer.string), "markedRead": .bool(true)]) })
            } else {
                _ = engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerID(peer)], setToValue: false).startStandalone(completed: { finish(["peerId": .string(peer.string), "markedRead": .bool(true)]) })
            }
        case .saveDraft:
            guard let peer = arguments.peerId(0), let text = arguments.string(1) else { return fail(.invalidArguments) }
            let target = peerID(peer), threadId = arguments.int64(3)
            let replySubject = arguments.messageId(2).map { EngineMessageReplySubject(messageId: messageID($0), quote: nil, innerSubject: nil) }
            let inputState: SynchronizeableChatInputState? = text.isEmpty ? nil : SynchronizeableChatInputState(
                replySubject: replySubject, text: text, entities: [], timestamp: Int32(Date().timeIntervalSince1970),
                textSelection: nil, messageEffectId: nil, suggestedPost: nil)
            let update = engine.peers.getOpaqueChatInterfaceState(peerId: target, threadId: threadId) |> mapToSignal { [engine] previous in
                engine.peers.setOpaqueChatInterfaceState(peerId: target, threadId: threadId, state: OpaqueChatInterfaceState(
                    opaqueData: previous?.opaqueData, historyScrollMessageIndex: previous?.historyScrollMessageIndex,
                    mediaDraftState: previous?.mediaDraftState, synchronizeableInputState: inputState))
            }
            _ = update.startStandalone(completed: { finish(["peerId": .string(peer.string), "text": .string(text)]) })
        case .pin, .unpin:
            guard let peer = arguments.peerId(0), let msg = arguments.messageId(1) else { return fail(.invalidArguments) }
            let update: PinnedMessageUpdate = operation == .pin
                ? .pin(id: messageID(msg), silent: arguments.bool(2) ?? false, forThisPeerOnlyIfPossible: !(arguments.bool(3) ?? true))
                : .clear(id: messageID(msg))
            _ = engine.messages.requestUpdatePinnedMessage(peerId: peerID(peer), update: update).startStandalone(error: { _ in
                fail(.backendFailed)
            }, completed: { finish(["peerId": .string(peer.string), "messageId": .string(msg.string), "isPinned": .bool(operation == .pin)]) })
        case .addToFolder:
            guard let folderId = arguments.int32(0), let peer = arguments.peerId(1) else { return fail(.invalidArguments) }
            let target = peerID(peer)
            _ = engine.peers.updateChatListFiltersInteractively { filters in
                filters.map { item in
                    guard case let .filter(id, title, emoticon, previousData) = item, id == folderId else { return item }
                    var data = previousData
                    if !data.includePeers.peers.contains(target) { data.includePeers.setPeers(data.includePeers.peers + [target]) }
                    return .filter(id: id, title: title, emoticon: emoticon, data: data)
                }
            }.startStandalone(next: { _ in finish(["folderId": .int(Int(folderId)), "peerId": .string(peer.string)]) })
        case .mute, .unmute:
            guard let peer = arguments.peerId(0) else { return fail(.invalidArguments) }
            let change: PeerMuteRules.Change = operation == .unmute ? .unmute : (arguments.int32(1).map { .seconds($0) } ?? .forever)
            _ = engine.peers.updatePeerMuteSetting(peerId: peerID(peer), threadId: nil, muteInterval: change.muteInterval).startStandalone(completed: { finish(["peerId": .string(peer.string), "isMuted": .bool(change.muteInterval != 0)]) })
        case .createPoll:
            guard let peer = arguments.peerId(0), let question = arguments.string(1), let options = arguments.strings(2) else { return fail(.invalidArguments) }
            let anonymous = arguments.bool(3) ?? true, multiple = arguments.bool(4) ?? false, quizIdx = arguments.integer(5)
            let pollOptions = options.enumerated().map { idx, text in
                TelegramMediaPollOption(text: text, entities: [], opaqueIdentifier: Data([UInt8(idx)]), date: nil, addedBy: nil)
            }
            let kind: TelegramMediaPollKind = quizIdx != nil ? .quiz(multipleAnswers: multiple) : .poll(multipleAnswers: multiple)
            let correctAnswers: [Data]? = quizIdx.map { [Data([UInt8($0)])] }
            let poll = TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.LocalPoll, id: Int64.random(in: 1...Int64.max)),
                publicity: anonymous ? .anonymous : .public, kind: kind, text: question, textEntities: [], options: pollOptions,
                correctAnswers: correctAnswers,
                results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
            let message = EnqueueMessage.message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: poll),
                threadId: arguments.int64(6), replyToMessageId: nil, replyToStoryId: nil,
                localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
            _ = enqueueMessages(account: engine.account, peerId: peerID(peer), messages: [message]).startStandalone(next: { ids in
                sent(ids, to: peer, extra: ["question": .string(question)])
            })
        case .undo: fail(.undoUnavailable)

        default: executeGeneratedWrite(operation, arguments: arguments, completion: completion)
        }
    }
    public func executeUndo(originalOperation: TelegramWriteOperation, undoPayload: Value, completion: @escaping (Result<Value, TelegramAPIError>) -> Void) {
        if originalOperation.isGenerated {
            guard let restored = TelegramWriteUndoPayload.restore(originalOperation, from: undoPayload) else {
                completion(.failure(TelegramAPIError(.undoUnavailable, operation: TelegramWriteOperation.undo.rawValue)))
                return
            }
            executeGeneratedUndo(originalOperation, arguments: restored.arguments, previous: restored.previous, completion: completion)
            return
        }
        guard supportsUndo(originalOperation), case let .record(payload) = undoPayload, case let .list(rawIds)? = payload["messageIds"] else {
            completion(.failure(TelegramAPIError(.undoUnavailable, operation: TelegramWriteOperation.undo.rawValue)))
            return
        }
        let ids = rawIds.compactMap { $0.asString.flatMap(TelegramReadMessageID.init).map(messageID) }
        guard !ids.isEmpty, ids.count == rawIds.count else {
            completion(.failure(TelegramAPIError(.undoUnavailable, operation: TelegramWriteOperation.undo.rawValue)))
            return
        }
        _ = engine.messages.deleteMessagesInteractively(messageIds: ids, type: .forEveryone).startStandalone(completed: {
            completion(.success(.record(["reverted": .string(originalOperation.rawValue)])))
        })
    }
}
