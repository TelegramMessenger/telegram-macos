import LoomCore
import LoomTelegramAPI
import LoomTelegramEngineReads
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomTelegramEngineWriteBackend {
    func executeGeneratedWrite(_ operation: TelegramWriteOperation, arguments: TelegramReadArguments,
                               completion: @escaping (Result<TelegramWriteExecutionResult, TelegramAPIError>) -> Void) {
        switch operation {
        case .editMessage:
            guard let messageId = arguments.messageId(0).map(messageID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            guard let text = arguments.string(1) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            capture(currentMessageText(messageId)) { [self] previous in
                perform(operation, arguments: arguments, previous: previous, engine.messages.requestEditMessage(messageId: messageId, text: text, media: .keep, entities: nil, richText: nil, inlineStickers: [:]), completion: completion,
                        result: { value in [:] }, undoValue: { _ in .null })
            }
        case .deleteMessages:
            guard let messageIds = arguments.messageIds(1)?.map(messageID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: .forEveryone), completion: completion,
                    result: { value in [:] }, undoValue: { value in .null })
        case .closePoll:
            guard let messageId = arguments.messageId(0).map(messageID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, engine.messages.requestClosePoll(messageId: messageId), completion: completion,
                    result: { value in [:] }, undoValue: { value in .null })
        case .unpinAllMessages:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            let threadId = arguments.int64(1)
            perform(operation, arguments: arguments, previous: nil, engine.messages.requestUnpinAllMessages(peerId: peerId, threadId: threadId), completion: completion,
                    result: { value in [:] }, undoValue: { value in .null })
        case .markTopicRead:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            guard let threadId = arguments.int64(1) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, engine.messages.markForumThreadAsRead(peerId: peerId, threadId: threadId), completion: completion,
                    result: { value in [:] }, undoValue: { value in .null })
        case .archiveChat:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: .archive), completion: completion,
                    result: { value in [:] }, undoValue: { value in .null })
        case .unarchiveChat:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: .root), completion: completion,
                    result: { value in [:] }, undoValue: { value in .null })
        case .pinChat:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, setChatPinned(peerId, pinned: true), completion: completion,
                    result: { value in [:] }, undoValue: { value in value.map(Value.bool) ?? .null })
        case .unpinChat:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, setChatPinned(peerId, pinned: false), completion: completion,
                    result: { value in [:] }, undoValue: { value in value.map(Value.bool) ?? .null })
        case .markChatUnread:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerId], setToValue: true), completion: completion,
                    result: { value in [:] }, undoValue: { value in .null })
        case .removeFromFolder:
            guard let folderId = arguments.int32(0) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            guard let peerId = arguments.peerId(1).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, setChatInFolder(folderId, peerId: peerId, included: false), completion: completion,
                    result: { value in [:] }, undoValue: { value in value.map(Value.bool) ?? .null })
        case .setChatTitle:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            guard let title = arguments.string(1) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            capture(currentPeerTitle(peerId)) { [self] previous in
                perform(operation, arguments: arguments, previous: previous, engine.peers.updatePeerTitle(peerId: peerId, title: title), completion: completion,
                        result: { value in [:] }, undoValue: { _ in .null })
            }
        case .setChatDescription:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            guard let description = arguments.string(1) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            capture(currentPeerDescription(peerId)) { [self] previous in
                perform(operation, arguments: arguments, previous: previous, engine.peers.updatePeerDescription(peerId: peerId, description: description.isEmpty ? nil : description), completion: completion,
                        result: { value in [:] }, undoValue: { _ in .null })
            }
        case .createTopic:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            guard let title = arguments.string(1) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, engine.peers.createForumChannelTopic(id: peerId, title: title, iconColor: 0x6FB9F0, iconFileId: nil), completion: completion,
                    result: { value in ["threadId": value.map { Value.string(String($0)) } ?? .null] }, undoValue: { value in value.map { Value.string(String($0)) } ?? .null })
        case .closeTopic:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            guard let threadId = arguments.int64(1) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, engine.peers.setForumChannelTopicClosed(id: peerId, threadId: threadId, isClosed: true), completion: completion,
                    result: { value in [:] }, undoValue: { value in .null })
        case .reopenTopic:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            guard let threadId = arguments.int64(1) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, engine.peers.setForumChannelTopicClosed(id: peerId, threadId: threadId, isClosed: false), completion: completion,
                    result: { value in [:] }, undoValue: { value in .null })
        case .addContact:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            guard let firstName = arguments.string(1) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            let lastName = arguments.string(2) ?? ""
            capture(currentContactName(peerId)) { [self] previous in
                perform(operation, arguments: arguments, previous: previous, engine.contacts.addContactInteractively(peerId: peerId, firstName: firstName, lastName: lastName, phoneNumber: "", noteText: "", noteEntities: [], addToPrivacyExceptions: false), completion: completion,
                        result: { value in [:] }, undoValue: { _ in .null })
            }
        default:
            completion(.failure(TelegramAPIError(.featureUnavailable, operation: operation.rawValue)))
        }
    }

    func executeGeneratedUndo(_ operation: TelegramWriteOperation, arguments: TelegramReadArguments, previous: Value,
                              completion: @escaping (Result<Value, TelegramAPIError>) -> Void) {
        switch operation {
        case .editMessage:
            guard let messageId = arguments.messageId(0).map(messageID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, engine.messages.requestEditMessage(messageId: messageId, text: previous.asString ?? "", media: .keep, entities: nil, richText: nil, inlineStickers: [:]), completion: completion)
        case .archiveChat:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: .root), completion: completion)
        case .unarchiveChat:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: .archive), completion: completion)
        case .pinChat:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, setChatPinned(peerId, pinned: previous == .bool(true)), completion: completion)
        case .unpinChat:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, setChatPinned(peerId, pinned: previous != .bool(false)), completion: completion)
        case .markChatUnread:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerId], setToValue: false), completion: completion)
        case .removeFromFolder:
            guard let folderId = arguments.int32(0) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            guard let peerId = arguments.peerId(1).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, setChatInFolder(folderId, peerId: peerId, included: previous == .bool(true)), completion: completion)
        case .setChatTitle:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            guard let title = arguments.string(1) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, engine.peers.updatePeerTitle(peerId: peerId, title: previous.asString ?? title), completion: completion)
        case .setChatDescription:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, engine.peers.updatePeerDescription(peerId: peerId, description: previous.asString), completion: completion)
        case .createTopic:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, removeCreatedTopic(peerId, threadId: previous), completion: completion)
        case .closeTopic:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            guard let threadId = arguments.int64(1) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, engine.peers.setForumChannelTopicClosed(id: peerId, threadId: threadId, isClosed: false), completion: completion)
        case .reopenTopic:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            guard let threadId = arguments.int64(1) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, engine.peers.setForumChannelTopicClosed(id: peerId, threadId: threadId, isClosed: true), completion: completion)
        case .addContact:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, restoreContact(peerId, previous: previous), completion: completion)
        default:
            completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
        }
    }
}
