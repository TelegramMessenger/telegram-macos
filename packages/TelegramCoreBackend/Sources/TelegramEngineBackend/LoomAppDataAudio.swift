import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    public typealias MessagePages = (Signal<Void, NoError>, @escaping (SearchMessagesState?) -> Signal<(SearchMessagesResult, SearchMessagesState), NoError>) -> Signal<[Message]?, NoError>
    public typealias AudioPages = (Signal<Void, NoError>, @escaping (String) -> Signal<ChatContextResultCollection?, NoError>) -> Signal<[ChatContextResult], NoError>
    public func searchMedia(_ pages: MessagePages, location: SearchMessagesLocation, query: String, loadMore: Signal<Void, NoError>, pageDelay: Double) -> Signal<[Message]?, NoError> {
        pages(loadMore, { [engine] cursor in
            let request = engine.messages.searchMessages(location: location, query: query, state: cursor)
            return pageDelay > 0 ? request |> delay(pageDelay, queue: .concurrentDefaultQueue()) : request
        })
    }
    public func audioTracks(messages: @escaping MessagePages, results: @escaping AudioPages, bot: @escaping () -> String?, artwork: @escaping (TelegramMediaFile) -> String?) -> (key: String, message: (String) -> Message?, close: () -> Void) {
        let source = AudioSource(messages: messages, results: results, engine: engine, visibility: hooks.visibility, bot: bot, artwork: artwork)
        let (key, close) = register(\.audioSources, source)
        return (key, source.message, close)
    }

    final class AudioSource {
        private let engine: TelegramEngine, visibility: Signal<LoomTelegramReadVisibility, NoError>, bot: () -> String?
        private let artwork: (TelegramMediaFile) -> String?
        private let localMessages = LocalMessages(), browseMore = ValuePipe<String?>(), searchMore = ValuePipe<String?>()
        private let messages: MessagePages, results: AudioPages
        init(messages: @escaping MessagePages, results: @escaping AudioPages, engine: TelegramEngine, visibility: Signal<LoomTelegramReadVisibility, NoError>, bot: @escaping () -> String?, artwork: @escaping (TelegramMediaFile) -> String?) {
            (self.messages, self.results, self.engine, self.visibility) = (messages, results, engine, visibility)
            (self.bot, self.artwork) = (bot, artwork)
        }

        private enum Section: String { case saved, shared, search }
        private var sections: [Section: [String: Message]] = [:]
        private func records(_ messages: [Message], section: Section) -> [Value] {
            var tracks: [String: Message] = [:]
            let records: [Value] = messages.compactMap { message in
                guard let file = message.media.first as? TelegramMediaFile else { return nil }
                let id = "\(section.rawValue)_\(message.id.namespace)_\(message.id.id)_\(message.id.peerId.toInt64())"
                guard tracks[id] == nil else { return nil }
                tracks[id] = message
                let audio: (String?, String?)? = file.attributes.compactMap {
                    if case let .Audio(_, _, title, performer, _) = $0 { return (title, performer) }
                    return nil
                }.first
                let fields: LoomRecord = ["id": .string(id), "title": audio?.0.map(Value.string) ?? .null, "performer": audio?.1.map(Value.string) ?? .null,
                    "fileName": .optionalString(file.fileName), "size": file.size.map { Value.int(Int($0)) } ?? .null,
                    "duration": file.duration.map(Value.double) ?? .null, "resource": .string(file.resource.id.stringRepresentation),
                    "artworkResource": artwork(file).map(Value.string) ?? .null]
                return .record(fields)
            }
            sections[section] = tracks
            return records
        }
        func message(_ id: String) -> Message? { id.split(separator: "_", maxSplits: 1).first.flatMap { Section(rawValue: String($0)) }.flatMap { sections[$0]?[id] } }
        func loadMore(searching: Bool, section: String?) { (searching ? searchMore : browseMore).putNext(section) }
        private func pages(_ pipe: ValuePipe<String?>, _ section: String) -> Signal<Void, NoError> {
            pipe.signal() |> filter { $0 == nil || $0 == section } |> map { _ in () }
        }
        func browse() -> AppDataSignal {
            Signal { [self] subscriber in
                let savedMusic = ProfileSavedMusicContext(account: engine.account, peerId: engine.account.peerId)
                let shared = visibleMessages(query: "", loadMore: pages(browseMore, "shared"))
                let loadMore = pages(browseMore, "saved").start(next: { savedMusic.loadMore() })
                let work = (combineLatest(savedMusic.state, shared) |> deliverOnMainQueue).start(next: { [self] saved, shared in
                    let files = saved.files.map { localMessages.message($0, peerId: engine.account.peerId, tags: []) }
                    let visible = records(shared ?? [], section: .shared)
                    subscriber.putNext(LoomAppDataUpdate(["saved": .list(records(files, section: .saved)), "shared": shared == nil ? .null : .list(visible),
                        "savedCount": saved.count.map { .int(Int($0)) } ?? .null, "savedLoading": .bool(saved.dataState == .loading)]))
                })
                return ActionDisposable { work.dispose(); loadMore.dispose() }
            }
        }
        func search(_ query: String) -> AppDataSignal {
            sections[.search] = nil
            let initial: AppDataSignal = .single(LoomAppDataUpdate(["query": .string(query), "tracks": .null]))
            guard !query.isEmpty else { return initial }
            let local = visibleMessages(query: query, loadMore: pages(searchMore, "chats")), remote = botMusic(query: query, loadMore: pages(searchMore, "global"))
            return initial |> then(combineLatest(local, remote) |> deliverOnMainQueue |> mapToSignal { [self] local, remote -> AppDataSignal in
                guard var results = local else { return .complete() }
                var ids = Set(results.map(\.id)); let chatCount = ids.count
                for file in remote {
                    let message = localMessages.message(file, peerId: engine.account.peerId, tags: [.music])
                    if ids.insert(message.id).inserted { results.append(message) }
                }
                return .single(LoomAppDataUpdate(["query": .string(query), "chatCount": .int(chatCount), "tracks": .list(records(results, section: .search))]))
            })
        }
        private func visibleMessages(query: String, loadMore: Signal<Void, NoError>) -> Signal<[Message]?, NoError> {
            let messages = self.messages(loadMore, { [engine] state in
                engine.messages.searchMessages(location: .general(scope: .everywhere, groupId: nil, tags: [.music], minDate: nil, maxDate: nil, folderId: nil, communityId: nil), query: query, state: state)
            })
            return combineLatest(messages, visibility) |> map { messages, visibility in messages?.filter { $0.media.first is TelegramMediaFile && visibility.isVisible($0) } }
        }
        private func botMusic(query: String, loadMore: Signal<Void, NoError>) -> Signal<[TelegramMediaFile], NoError> {
            guard query.count >= 3, let bot = bot(), !bot.isEmpty else { return .single([]) }
            return engine.peers.resolvePeerByName(name: bot, referrer: nil) |> mapToSignal { [engine, results] result -> Signal<[ChatContextResult], NoError> in
                guard case let .result(peer) = result else { return .complete() }
                guard let peer else { return .single([]) }
                return results(loadMore, { offset in
                    engine.messages.requestChatContextResults(botId: peer.id, peerId: engine.account.peerId, query: query, offset: offset) |> map { $0?.results }
                    |> `catch` { _ -> Signal<ChatContextResultCollection?, NoError> in .single(nil) }
                })
            } |> map { results in
                results.compactMap {
                    if case let .internalReference(reference) = $0 { return reference.file }
                    return nil
                }
            }
        }
    }

    private final class LocalMessages {
        private var ids: [MediaId: Int32] = [:]
        func message(_ file: TelegramMediaFile, peerId: PeerId, tags: MessageTags) -> Message {
            let id = ids[file.fileId] ?? Int32(ids.count + 1)
            ids[file.fileId] = id
            let messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: id)
            return Message(stableId: UInt32(id), stableVersion: 0, id: messageId, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: tags, globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [file], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
    }
}
