import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    func updateChecklist(_ id: MessageId, append: Bool, draft: LoomRecord) {
        guard let title = draft["title"]?.asString, let tasks = draft["tasks"]?.asList else { return }
        let entities = hooks.textEntities
        _ = (engine.data.get(EngineItem.Messages.Message(id: id)) |> deliverOnMainQueue).startStandalone(next: { [engine] result in
            guard let message = result?._asMessage(), let original = message.media.compactMap({ $0 as? TelegramMediaTodo }).first else { return }
            var used = Set(original.items.map(\.id)), next = max(0, used.max() ?? 0)
            let items = tasks.compactMap { task -> TelegramMediaTodo.Item? in
                guard case let .record(item) = task, let text = item["text"]?.asString else { return nil }
                let taskId: Int32
                if !append, let existing = item["taskId"]?.asInt.flatMap(Int32.init(exactly:)), used.contains(existing) { taskId = existing } else {
                    repeat { next = next == .max ? 1 : next + 1 } while used.contains(next)
                    taskId = next
                    used.insert(next)
                }
                return TelegramMediaTodo.Item(text: text, entities: entities(text, item["entities"] ?? []), id: taskId)
            }
            guard items.count == tasks.count else { return }
            if append { _ = engine.messages.appendTodoMessageItems(messageId: id, items: items).startStandalone() } else {
                var flags: TelegramMediaTodo.Flags = []
                if draft["othersCanComplete"]?.isTruthy == true { flags.insert(.othersCanComplete) }
                if draft["othersCanAdd"]?.isTruthy == true { flags.insert(.othersCanAppend) }
                let media = TelegramMediaTodo(flags: flags, text: title, textEntities: entities(title, draft["titleEntities"] ?? []), items: items, completions: [])
                engine.account.pendingUpdateMessageManager.add(messageId: id, text: "", media: .update(.message(message: MessageReference(message), media: media)), entities: nil, richText: nil, inlineStickers: [:])
            }
        })
    }

    final class PollVoterPages {
        let results: PollResultsContext, poll: TelegramMediaPoll
        var options: [Data: PollResultsOptionState] = [:], canCopy = false
        init(results: PollResultsContext, poll: TelegramMediaPoll) { (self.results, self.poll) = (results, poll) }
        func load(_ option: String) {
            guard let id = Data(base64Encoded: option), let state = options[id], state.canLoadMore, !state.isLoadingMore else { return }
            results.loadMore(optionOpaqueIdentifier: id)
        }
        func copy(_ field: String, using copyText: (String, [MessageTextEntity]) -> Void) {
            guard canCopy else { return }
            if field == "question" { copyText(poll.text, poll.textEntities) } else if let id = Data(base64Encoded: field), let item = poll.options.first(where: { $0.opaqueIdentifier == id }) {
                copyText(item.text, item.entities)
            }
        }
        func update(question: Value) -> LoomAppDataUpdate {
            var peers: [Peer] = [], pages: [String: Value] = [:]
            for vote in poll.results.voters ?? [] where (vote.count ?? 0) > 0 {
                guard let option = options[vote.opaqueIdentifier] else { continue }
                let voters = option.peers.compactMap { voter -> Value? in
                    guard let raw = voter.peer.peer else { return nil }
                    peers.append(raw)
                    let peer = EnginePeer(raw)
                    return ["id": .peerKey(peer.id), "name": .string(LoomTelegramReadHooks.current.peerDisplayTitle(raw)),
                        "date": .integer(voter.date), "scam": .bool(peer.isScam), "fake": .bool(peer.isFake),
                        "verified": .bool(peer.isVerified), "premium": .bool(peer.isPremium),
                        "emojiStatus": .bool(peer.emojiStatus != nil), "leftVerified": .bool(peer.verificationIconFileId != nil)]
                }
                pages[vote.opaqueIdentifier.base64EncodedString()] = ["count": option.count.map(Value.int) ?? .null, "loaded": .bool(option.hasLoadedOnce),
                    "loading": .bool(option.isLoadingMore), "canLoadMore": .bool(option.canLoadMore), "voters": .list(voters)]
            }
            return LoomAppDataUpdate(["question": question, "canCopy": .bool(canCopy), "pages": .record(pages), "now": .int(Int(Date().timeIntervalSince1970))], native: peers)
        }
    }
    func pollVoters(_ id: MessageId) -> AppDataSignal {
        engine.data.get(EngineItem.Messages.Message(id: id)) |> deliverOnMainQueue |> mapToSignal { [weak self] message -> AppDataSignal in
            guard let self, let message = message?._asMessage(),
                  let poll = message.media.lazy.compactMap({ $0 as? TelegramMediaPoll }).first else { return .single(.emptyUpdate) }
            let quiz: Bool
            if case .quiz = poll.kind { quiz = true } else { quiz = false }
            let ballot: [Value] = poll.options.map { option in
                let votes = poll.results.voters?.first { $0.opaqueIdentifier == option.opaqueIdentifier }?.count
                return ["id": .string(option.opaqueIdentifier.base64EncodedString()), "text": .string(option.text),
                        "entities": self.hooks.entityRecords(option.entities, [:]), "votes": .optionalInt(votes)]
            }
            let question: Value = ["text": .string(poll.text), "entities": self.hooks.entityRecords(poll.textEntities, [:]),
                "options": .list(ballot), "quiz": .bool(quiz), "total": .optionalInt(poll.results.totalVoters)]
            let pages = PollVoterPages(results: self.engine.messages.pollResults(messageId: id, poll: poll), poll: poll), protected = self.hooks.isCopyProtected
            let permission = self.engine.data.subscribe(EngineItem.Peer.RenderedPeer(id: id.peerId), EngineItem.Peer.CachedData(id: id.peerId)) |> map { rendered, data in
                let peer = rendered?.peer?._asPeer() ?? message.peers[id.peerId]
                return !message.flags.contains(.CopyProtected) && peer.map { !protected($0, data) } == true
            }
            self.voterPages[id] = pages
            let options: Signal<[Data: PollResultsOptionState], NoError> = .single([:]) |> then(pages.results.state |> map(\.options))
            return combineLatest(options, permission) |> deliverOnMainQueue |> map { states, allowed in
                (pages.options, pages.canCopy) = (states, allowed)
                return pages.update(question: question)
            } |> afterDisposed { [weak self] in Queue.mainQueue().justDispatch { if self?.voterPages[id] === pages { self?.voterPages.removeValue(forKey: id) } } }
        }
    }
    public func pollComposer(peerId: PeerId, preset: Value, attachments: AppValueSignal, prepared: @escaping (String) -> Media?,
        start: @escaping (String, Disposable) -> Void, progress: @escaping (String, Float) -> Void,
        uploaded: @escaping (String, Media?) -> Void, remove: @escaping (String) -> Void,
        rewrite: @escaping (Value, @escaping (Value) -> Void) -> Void, cancelRewrite: @escaping () -> Void,
        send: @escaping (Value) -> Void, addOption: @escaping (Value) -> Void) -> (key: String, close: () -> Void) {
        return register(\.pollComposers, PollComposer(preset: preset, attachments: attachments) { [engine] request, call in
            switch request.fields {
            case .rewritePoll(_, let event, let draft): rewrite(.record(draft)) { call.send(event, [$0]) }
            case .cancelPollRewrite: cancelRewrite()
            case .sendPoll(_, let event, let draft): send(.record(draft))
                call.send(event, [])
            case .addPollOption(_, let option): addOption(.record(option))
            case .removePollMedia(_, let slot): remove(slot)
            case .uploadPollMedia(_, let slot):
                guard let media = prepared(slot), let upload = engine.uploadPollMedia(media, peerId: peerId) else {
                    uploaded(slot, nil)
                    return
                }
                start(slot, (upload |> deliverOnMainQueue).start(next: { event in
                    switch event {
                    case let .progress(value): progress(slot, value)
                    case let .result(.media(reference)): uploaded(slot, reference.media)
                    }
                }, error: { _ in uploaded(slot, nil) }))
            default: break
            }
        })
    }

    struct PollComposer { let preset: Value, attachments: AppValueSignal, perform: (LoomActionRequest, LoomCall) -> Void }
}

private extension TelegramEngine {
    func uploadPollMedia(_ media: Media, peerId: PeerId) -> Signal<StandaloneUploadMediaEvent, StandaloneUploadMediaError>? {
        func thumbnail(_ representations: [TelegramMediaImageRepresentation]) -> Data? {
            guard let small = representations.first else { return nil }
            return MediaBoxContent.read(path: resources.resourceStoragePath(resource: EngineMediaResource(small.resource)))
        }
        if let image = media as? TelegramMediaImage, let rep = largestImageRepresentation(image.representations),
           let resource = rep.resource as? LocalFileReferenceMediaResource, let data = try? Data(contentsOf: URL(fileURLWithPath: resource.localFilePath)) {
            return standaloneUploadedImage(postbox: account.postbox, network: account.network, peerId: peerId, text: "",
                                           source: .data(data), thumbnailData: thumbnail(image.representations), dimensions: rep.dimensions)
        }
        guard let file = media as? TelegramMediaFile else { return nil }
        return standaloneUploadedFile(postbox: account.postbox, network: account.network, peerId: peerId, text: "", source: .resource(.standalone(resource: file.resource)),
                                      thumbnailData: thumbnail(file.previewRepresentations) ?? file.immediateThumbnailData,
                                      mimeType: file.mimeType, attributes: file.attributes, hintFileIsLarge: (file.size ?? 0) > 10 * 1024 * 1024)
    }
}
