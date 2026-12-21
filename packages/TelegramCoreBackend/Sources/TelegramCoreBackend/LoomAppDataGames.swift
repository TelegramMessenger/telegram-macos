import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    public func game(messageId: MessageId, present: @escaping (TelegramMediaGame, Peer?) -> Void, recipients: @escaping (@escaping ([PeerId]) -> Void) -> Void) -> (key: String, close: () -> Void) {
        return register(\.gameSources, GameSource(engine: engine, id: messageId, prefix: hooks.context?.meUrlPrefix ?? "https://t.me/", present: present, recipients: recipients))
    }

    final class GameSource {
        private let engine: TelegramEngine, id: MessageId, prefix: String, present: (TelegramMediaGame, Peer?) -> Void
        private let recipients: (@escaping ([PeerId]) -> Void) -> Void
        private var threadId: Int64?, loaded: LoomAppDataUpdate?
        init(engine: TelegramEngine, id: MessageId, prefix: String, present: @escaping (TelegramMediaGame, Peer?) -> Void, recipients: @escaping (@escaping ([PeerId]) -> Void) -> Void) {
            (self.engine, self.id, self.prefix) = (engine, id, prefix)
            (self.present, self.recipients) = (present, recipients)
        }
        var updates: AppDataSignal {
            if let loaded { return .single(loaded) }
            let initial = LoomAppDataUpdate(["ready": false, "shareUser": "", "gameName": "", "linkPrefix": .string(prefix)])
            return .single(initial) |> then(engine.data.get(EngineItem.Messages.Message(id: id)) |> deliverOnMainQueue |> map { [self] value in
                guard let message = value?._asMessage(), let game = Self.gameMedia(in: message) else { return initial }
                let peer = Self.inlinePeer(for: message)
                let result = LoomAppDataUpdate([ "ready": true, "shareUser": .string(peer?.addressName ?? ""), "gameName": .string(game.name), "linkPrefix": .string(prefix)])
                (threadId, loaded) = (message.threadId, result)
                present(game, peer)
                return result
            })
        }
        func shareScore() {
            guard loaded != nil else { return }
            recipients { [engine, id, threadId] peerIds in
                _ = combineLatest(peerIds.map { engine.messages.forwardGameWithScore(messageId: id, to: $0, threadId: threadId, as: nil) }).startStandalone()
            }
        }
        private static func gameMedia(in message: Message) -> TelegramMediaGame? {
            if let media = message.media.first as? TelegramMediaInvoice, case let .full(extended) = media.extendedMedia { return extended as? TelegramMediaGame }
            if let media = message.media.first as? TelegramMediaStory, let story = message.associatedStories[media.storyId]?.get(Stories.StoredItem.self),
               case let .item(item) = story { return item.media as? TelegramMediaGame }
            return message.media.first as? TelegramMediaGame
        }
        private static func inlinePeer(for message: Message) -> Peer? {
            for case let attribute as InlineBotMessageAttribute in message.attributes { if let peerId = attribute.peerId { return message.peers[peerId] } }
            let chat = message.peers[message.id.peerId], peer = (chat as? TelegramSecretChat).map { message.peers[$0.regularPeerId] } ?? chat
            if let user = peer as? TelegramUser, user.botInfo != nil { return user }
            return nil
        }
    }
    public typealias LoginRequest = (String) -> (url: String, origin: String?, reply: (MessageActionUrlAuthResult) -> Void)?
    public func linkAuthorization(_ request: @escaping LoginRequest) -> (key: String, cancel: () -> Void, close: () -> Void) {
        let source = LinkAuthorization(engine: engine, request: request)
        let (key, close) = register(\.linkAuthorizations, source)
        return (key, { [weak source] in source?.cancel() }, close)
    }

    final class LinkAuthorization {
        private let engine: TelegramEngine, request: LoginRequest
        private let work = MetaDisposable()
        init(engine: TelegramEngine, request: @escaping LoginRequest) { (self.engine, self.request) = (engine, request) }
        func cancel() { work.set(nil) }
        func start(_ token: String) {
            guard let link = request(token) else { return }
            work.set((engine.messages.requestMessageActionUrlAuth(subject: .url(url: link.url, inAppOrigin: link.origin)) |> deliverOnMainQueue).start(next: link.reply))
        }
        deinit { work.dispose() }
    }
}
