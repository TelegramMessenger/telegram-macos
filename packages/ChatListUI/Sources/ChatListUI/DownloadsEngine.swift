import TelegramMedia
import TelegramContext
import TelegramEngineBackend
import TelegramUtils
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    func recentDownloadSnapshot() -> Signal<[RenderedRecentDownloadItem], NoError> {
        recentDownloadItems(postbox: account.postbox)
    }

    func downloadMessages(_ ids: Set<EngineMessage.Id>) -> Signal<[EngineMessage.Id: EngineMessage], NoError> {
        guard !ids.isEmpty else { return .single([:]) }
        return data.subscribe(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Messages.Message.init(id:)))) |> map { $0.compactMapValues { $0 } }
    }

    func recentDownloadMessages() -> Signal<[EngineRawMessage], NoError> {
        recentDownloadSnapshot() |> map { $0.compactMap { $0.message.selectDownloadMedia(resourceId: EngineRawMediaResourceId($0.resourceId)) } }
    }

    func activeDownloadMessages(_ entries: [FetchManagerEntrySummary]) -> Signal<[EngineRawMessage], NoError> {
        let messageEntries: [(id: EngineMessage.Id, resourceId: EngineRawMediaResourceId)] = entries.compactMap { entry in
            guard case let .messageId(id) = entry.id.locationKey else { return nil }
            return (id, entry.resourceReference.resource.id)
        }
        guard !messageEntries.isEmpty else { return .single([]) }
        return data.get(EngineDataMap(messageEntries.map { TelegramEngine.EngineData.Item.Messages.Message(id: $0.id) })) |> map { messages in
            messageEntries.compactMap { (messages[$0.id] ?? nil)?._asMessage().selectDownloadMedia(resourceId: $0.resourceId) }
        }
    }

    func markRecentDownloadsSeen() -> Signal<Never, NoError> {
        markAllRecentDownloadItemsAsSeen(postbox: account.postbox)
    }

    func clearRecentDownloads() -> Signal<Never, NoError> {
        clearRecentDownloadList(postbox: account.postbox)
    }

    func removeDownloadedFile(_ file: TelegramMediaFile) -> Signal<Float, NoError> {
        resources.removeCachedResources(ids: [EngineMediaResource.Id(file.resource.id)], force: true, notify: true)
    }
}

private extension EngineRawMessage {
    func selectDownloadMedia(resourceId: EngineRawMediaResourceId) -> EngineRawMessage? {
        let files = effectiveMedia.compactMap { $0 as? TelegramMediaFile }
        let selected = (files + files.flatMap(\.alternativeRepresentations)).first { $0.resource.id == resourceId } ?? effectiveMedia.first
        return selected.map { withUpdatedMedia([$0]) }
    }
}

public final class DownloadResources: LoomBoundLibrary, LoomPageBackend, MessagePermissionSource {
    public let permissionContext: any AccountContextProtocol
    public let permissionMode: ChatMode = .history
    public let permissionCachedData: EngineCachedPeerData? = nil
    public let query: Signal<String, NoError>
    private let images: LoomMediaImages
    private var messages: [String: EngineRawMessage] = [:]
    private var fetches: [String: Disposable] = [:]
    private var interaction: InteractionContentViewProtocol?

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let query: Signal<String, NoError> = arguments.native("search") else { return nil }
        (permissionContext, self.query) = (context, query)
        images = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) { screen.images = images }

    public func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [weak self, weak screen] value in
            guard let screen, let args = value.asList, args.count == 2 else { return }
            self?.present(args[0].text, id: args[1].text, screen: screen)
        }
    }

    deinit {
        fetches.values.forEach { $0.dispose() }
    }

    public func observe(_ request: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard request.operation == .downloadItems else { return nil }
        let entries = combineLatest(queue: .mainQueue(), downloadEntries, backend.visibility) |> mapToSignal { [self] lists, visibility -> Signal<([Value], [Value]), NoError> in
            var messages: [String: EngineRawMessage] = [:], rows: [Signal<Value, NoError>] = []
            func append(_ message: EngineRawMessage, active: Bool) {
                guard visibility.isVisible(message.id.peerId), let file = message.file else { return }
                let key = LoomMediaImages.key(message.id), id = "\(active ? "d" : "r")\(key)_\(file.fileId.id)"
                messages[id] = message
                let fields: [String: Value] = [
                    "id": .string(id), "fileName": file.fileName.map(Value.string) ?? .null, "size": .int(Int(file.size ?? 0)),
                    "timestamp": .int(Int(message.timestamp) - Int(permissionContext.timeDifference)), "thumb": .string(LoomMediaImages.name(key)),
                    "previewCount": .int(file.previewRepresentations.count), "copyProtected": .bool(message.isCopyProtected()),
                    "canForward": .bool(canForwardMessage(message, chatInteraction: self)), "canResume": .bool(lockdownFileRule(file) == .allow)
                ]
                let statuses = Signal<EngineMediaResourceStatus?, NoError>.single(nil) |> then(chatMessageFileStatus(context: permissionContext, messageId: message.id, file: file) |> map(Optional.some))
                rows.append(statuses |> map { status -> Value in
                    let (name, progress): (String, Value) = switch status {
                    case .Local?: ("local", 0)
                    case .Remote?: ("remote", 0)
                    case .Paused?: ("paused", 0)
                    case let .Fetching(_, progress)?: ("fetching", .double(Double(progress)))
                    case nil: ("", 0)
                    }
                    return .record(fields.merging(["status": .string(name), "progress": progress]) { _, new in new })
                })
            }
            for message in lists.0 { append(message, active: true) }
            let active = rows.count
            for message in lists.1 { append(message, active: false) }
            bind(messages)
            return rows.isEmpty ? .single(([], [])) : combineLatest(rows) |> map { (Array($0.prefix(active)), Array($0.dropFirst(active))) }
        }
        return combineLatest(queue: .mainQueue(), entries, query).start(next: { list, query in
            emit(LoomAppDataUpdate(["ready": true, "active": .list(list.0), "recent": .list(list.1), "query": .string(query)]))
        }).dispose
    }

    public func perform(_ request: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        let context = permissionContext
        switch request.fields {
        case .clearDownloads:
            _ = context.engine.clearRecentDownloads().start()
        case .deleteDownload(let id):
            guard let message = messages[id], let file = message.file else { return true }
            messageMediaFileCancelInteractiveFetch(context: context, messageId: message.id, file: file)
            _ = context.engine.removeDownloadedFile(file).start()
        case .controlDownload(let id, let command):
            guard let message = messages[id], let file = message.file else { return true }
            switch command {
            case "pause", "resume":
                guard command == "pause" || lockdownFileRule(file) == .allow else { return true }
                toggleInteractiveFetchPaused(context: context, file: file, isPaused: command == "pause")
            case "start":
                fetches[id]?.dispose()
                fetches[id] = messageMediaFileInteractiveFetched(context: context, messageId: message.id, messageReference: .init(message), file: file, userInitiated: true).start()
            default: break
            }
        default:
            return false
        }
        return true
    }

    private var downloadEntries: Signal<([EngineRawMessage], [EngineRawMessage]), NoError> {
        let engine = permissionContext.engine
        guard let manager = accountFetchManager(for: permissionContext) as? FetchManagerImpl else { return .single(([], [])) }
        return combineLatest(manager.entriesSummary |> mapToSignal(engine.activeDownloadMessages), engine.recentDownloadMessages())
            |> mapToSignal { active, recent in
                engine.markingCopyProtected(active + recent) |> map { (Array($0.prefix(active.count)), Array($0.dropFirst(active.count))) }
            }
    }

    private func bind(_ messages: [String: EngineRawMessage]) {
        self.messages = messages
        var thumbs: [String: LoomMediaImages.Item] = [:]
        for message in messages.values {
            if let item = LoomMediaImages.Item.messageThumbnail(account: permissionContext.account, message: message, isCovered: permissionContext.coversMedia(of: message), fileName: message.file?.fileName) {
                thumbs[LoomMediaImages.key(message.id)] = item
            }
        }
        images.update(thumbs)
        _ = permissionContext.engine.markRecentDownloadsSeen().start()
    }

    func present(_ command: String, id: String, screen: LoomScreenController) {
        let context = permissionContext
        guard let message = messages[id], let file = message.file else { return }
        switch command {
        case "finder": showInFinder(file, account: context.account)
        case "save": saveAs(file, context: context, message: message)
        case "forward":
            LoomScreens.present("share.modal", context: context, native: ["forward": [message]])
        case "goto":
            if let peer = message.peers[message.id.peerId], peer.isForumOrMonoForum, let threadId = message.threadId {
                _ = (ForumUI.openTopic(threadId, peerId: message.id.peerId, context: context, messageId: message.id, animated: true, isMonoforum: peer.isMonoForum) |> take(1)).start()
                return
            }
            let target = ChatFocusTarget(messageId: message.id, string: nil)
            if AppActions.perform(.chatFocusMessage, context, (message.id.peerId, target, true, true)) != true {
                context.openChat(.peer(message.id.peerId), focus: target)
            }
        case "open":
            interaction = screen.interactionContent { [weak self] stableId in
                guard let key = stableId.base as? ChatHistoryEntryId, case let .message(entry) = key else { return nil }
                return self?.messages.first { $0.value.id == entry.id }.map { "thumb_" + $0.key }
            }
            if file.isGraphicFile, lockdownFileRule(file) == .allow {
                context.openGallery(.message(message, type: .recentDownloaded), from: interaction)
            } else {
                context.openGallery(.file(file, message), from: interaction)
            }
        default: break
        }
    }
}
