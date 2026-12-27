import ChatCore
import FeatureNavigation
import TelegramMedia
import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMediaImages

final class SendAudioPicker: LoomBoundLibrary, LoomPageBackend {
    private enum Section: String { case saved, shared, search }

    private let context: any AccountContextProtocol
    private let chatInteraction: ChatInteraction
    private let browseMore = ValuePipe<String?>(), searchMore = ValuePipe<String?>()
    private var localIds: [MediaId: Int32] = [:]
    private var sections: [Section: [String: Message]] = [:]
    private var chosen = [String: TelegramMediaFile]()

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context,
              let chatInteraction: ChatInteraction = arguments.native("chatInteraction") else { return nil }
        (self.context, self.chatInteraction) = (context, chatInteraction)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let images = LoomImagePipeline(), prefix = "send-audio-artwork:"
        LoomMessageImages.register(images, prefix: prefix) { [weak self, context] name, scale in
            guard let id = name.dropFirst(prefix.count).split(separator: ":", maxSplits: 1).first,
                  let message = self?.message(String(id)),
                  let file = message.media.first as? TelegramMediaFile,
                  let resource = peerMediaMusicArtworkResource(file) else { return .single(nil) }
            let reference = peerMediaMusicArtworkReference(file, message: message, resource: resource)
            return .single(LoomMessageImages.file(account: context.account, reference: reference, scale: scale))
        }
        screen.images = images
        screen.state["source"] = .string("audio")
    }

    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("page") { self }
        screen.onPublish = { [weak self, weak screen] value in self?.pick(value, screen) }
    }

    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        switch read.fields {
        case .audioTracks: return browse(visibility: backend.hooks.visibility).start(next: emit).dispose
        case .searchAudio(_, let query): return search(query, visibility: backend.hooks.visibility).start(next: emit).dispose
        default: return nil
        }
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .loadAudio(_, searching, section) = action.fields else { return false }
        (searching ? searchMore : browseMore).putNext(section)
        return true
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool { false }

    func finish(_ result: Value) {
        guard case let .record(fields) = result else { return }
        if let paths = fields["paths"]?.asList {
            chatInteraction.showPreviewSender(paths.map { URL(fileURLWithPath: $0.text) }, true, nil)
        } else {
            let ids = fields["tracks"]?.asList?.compactMap(\.asString) ?? [fields["track"]?.asString].compactMap { $0 }
            let files = ids.compactMap(audio)
            guard !files.isEmpty, files.count == ids.count else { return }
            let caption = ChatTextInputState(inputText: fields["caption"]?.asString ?? "")
            chatInteraction.sendMedias(files, caption, files.count > 1, nil, fields["silent"]?.isTruthy == true, nil, false, nil, false)
        }
    }

    private func message(_ id: String) -> Message? {
        id.split(separator: "_", maxSplits: 1).first.flatMap { Section(rawValue: String($0)) }.flatMap { sections[$0]?[id] }
    }

    private func audio(_ id: String) -> TelegramMediaFile? { chosen[id] ?? (message(id)?.media.first as? TelegramMediaFile) }

    private func localMessage(_ file: TelegramMediaFile, tags: MessageTags) -> Message {
        let id = localIds[file.fileId] ?? Int32(localIds.count + 1)
        localIds[file.fileId] = id
        let messageId = MessageId(peerId: context.peerId, namespace: Namespaces.Message.Local, id: id)
        return Message(stableId: UInt32(id), stableVersion: 0, id: messageId, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: tags, globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [file], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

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
            let size: Value = file.size.map { .int(Int($0)) } ?? .null, duration: Value = file.duration.map(Value.double) ?? .null
            let record: LoomRecord = [
                "id": .string(id), "title": .optionalString(audio?.0), "performer": .optionalString(audio?.1), "fileName": .optionalString(file.fileName),
                "size": size, "duration": duration, "resource": .string(file.resource.id.stringRepresentation),
                "artworkResource": .optionalString(peerMediaMusicArtworkResource(file)?.id.stringRepresentation),
            ]
            return .record(record)
        }
        sections[section] = tracks
        return records
    }

    private func pages(_ pipe: ValuePipe<String?>, _ section: String) -> Signal<Void, NoError> {
        pipe.signal() |> filter { $0 == nil || $0 == section } |> map { _ in () }
    }

    private func browse(visibility: Signal<LoomTelegramReadVisibility, NoError>) -> Signal<LoomAppDataUpdate, NoError> {
        Signal { [self] subscriber in
            let savedMusic = ProfileSavedMusicContext(account: context.account, peerId: context.peerId)
            let shared = visibleMessages(query: "", loadMore: pages(browseMore, "shared"), visibility: visibility)
            let loadMore = pages(browseMore, "saved").start(next: { savedMusic.loadMore() })
            let work = (combineLatest(savedMusic.state, shared) |> deliverOnMainQueue).start(next: { [self] saved, shared in
                let files = saved.files.map { localMessage($0, tags: []) }
                let visible = records(shared ?? [], section: .shared)
                subscriber.putNext(LoomAppDataUpdate([
                    "saved": .list(records(files, section: .saved)), "shared": shared == nil ? .null : .list(visible),
                    "savedCount": saved.count.map { .int(Int($0)) } ?? .null, "savedLoading": .bool(saved.dataState == .loading),
                ]))
            })
            return ActionDisposable { work.dispose(); loadMore.dispose() }
        }
    }

    private func search(_ query: String, visibility: Signal<LoomTelegramReadVisibility, NoError>) -> Signal<LoomAppDataUpdate, NoError> {
        sections[.search] = nil
        let initial: Signal<LoomAppDataUpdate, NoError> = .single(LoomAppDataUpdate(["query": .string(query), "tracks": .null]))
        guard !query.isEmpty else { return initial }
        let local = visibleMessages(query: query, loadMore: pages(searchMore, "chats"), visibility: visibility)
        let remote = botMusic(query: query, loadMore: pages(searchMore, "global"))
        return initial |> then(combineLatest(local, remote) |> deliverOnMainQueue |> mapToSignal { [self] local, remote in
            guard var results = local else { return .complete() }
            var ids = Set(results.map(\.id))
            let chatCount = ids.count
            for file in remote {
                let message = localMessage(file, tags: [.music])
                if ids.insert(message.id).inserted { results.append(message) }
            }
            return .single(LoomAppDataUpdate(["query": .string(query), "chatCount": .int(chatCount), "tracks": .list(records(results, section: .search))]))
        })
    }

    private func visibleMessages(query: String, loadMore: Signal<Void, NoError>, visibility: Signal<LoomTelegramReadVisibility, NoError>) -> Signal<[Message]?, NoError> {
        let messages = peerMediaSearchMessages(loadMore: loadMore) { [engine = context.engine] state in
            engine.messages.searchMessages(location: .general(scope: .everywhere, groupId: nil, tags: [.music], minDate: nil, maxDate: nil, folderId: nil, communityId: nil), query: query, state: state)
        }
        return combineLatest(messages, visibility) |> map { messages, visibility in messages?.filter { $0.media.first is TelegramMediaFile && visibility.isVisible($0.id.peerId) } }
    }

    private func botMusic(query: String, loadMore: Signal<Void, NoError>) -> Signal<[TelegramMediaFile], NoError> {
        guard query.count >= 3, let bot = context.appConfiguration.data?["music_search_username"] as? String, !bot.isEmpty else { return .single([]) }
        return context.engine.peers.resolvePeerByName(name: bot, referrer: nil) |> mapToSignal { [engine = context.engine] result -> Signal<[ChatContextResult], NoError> in
            guard case let .result(peer) = result else { return .complete() }
            guard let peer else { return .single([]) }
            return sendAudioBotSearchResults(loadMore: loadMore) { offset in
                engine.messages.requestChatContextResults(botId: peer.id, peerId: engine.account.peerId, query: query, offset: offset) |> map { $0?.results }
                    |> `catch` { _ -> Signal<ChatContextResultCollection?, NoError> in .single(nil) }
            }
        } |> map { results in
            results.compactMap {
                if case let .internalReference(reference) = $0 { return reference.file }
                return nil
            }
        }
    }

    private func pick(_ value: Value, _ screen: LoomScreenController?) {
        if let ids = value.asList?.compactMap(\.asString) {
            chosen = ids.reduce(into: [:]) { $0[$1] = audio($1) }
        }
        guard let id = value.asString else { return }
        if id == "files" {
            FeatureFilePanelsHooks.filePanel(with: ["mp3", "m4a", "aac", "flac", "ogg", "wav", "opus"], for: context.hostWindow) { [weak screen] paths in
                if let paths, !paths.isEmpty { screen?.handle("filesSelected", [.list(paths.map(Value.string))]) }
            }
        } else if let file = audio(id) {
            if let player = APController.current(context), player.currentSong?.resource.id == file.resource.id { _ = player.playOrPause(); return }
            let (title, performer) = file.musicText
            let wrapper = APSingleWrapper(resource: file.resource, name: title, performer: performer, duration: file.duration, id: file.fileId, file: file)
            let player = APSingleResourceController(context: context, wrapper: wrapper, streamable: true)
            player.show()
            player.start()
        }
    }
}
