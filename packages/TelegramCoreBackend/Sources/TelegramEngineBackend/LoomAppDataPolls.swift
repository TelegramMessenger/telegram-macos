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

    func pollVoters(_ id: MessageId) -> AppDataSignal {
        PollVoterPages.observe(id, engine: engine, title: { LoomTelegramReadHooks.current.peerDisplayTitle($0) }, entities: { [hooks] in hooks.entityRecords($0, [:]) }, isCopyProtected: hooks.isCopyProtected,
            opened: { [weak self] in self?.voterPages[id] = $0 }, closed: { [weak self] pages in if self?.voterPages[id] === pages { self?.voterPages.removeValue(forKey: id) } })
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
