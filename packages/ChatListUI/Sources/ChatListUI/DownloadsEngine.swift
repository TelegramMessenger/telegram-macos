import TelegramMedia
import TelegramMediaImages
import TelegramContext
import TelegramEngineBackend
import TelegramUtils
import ChatHistoryModel
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    func recentDownloadSnapshot() -> Signal<[RenderedRecentDownloadItem], NoError> {
        recentDownloadItems(postbox: account.postbox)
    }

    func downloadMessages(_ ids: Set<MessageId>) -> Signal<[MessageId: Message], NoError> {
        guard !ids.isEmpty else { return .single([:]) }
        let key: PostboxViewKey = .messages(ids)
        return account.postbox.combinedView(keys: [key]) |> map { ($0.views[key] as? MessagesView)?.messages ?? [:] }
    }

    func downloadResourceStatus(_ resource: MediaResource) -> Signal<MediaResourceStatus, NoError> {
        account.postbox.mediaBox.resourceStatus(resource)
    }

    func recentDownloadMessages() -> Signal<[Message], NoError> {
        recentDownloadSnapshot() |> map { items in
            items.compactMap { item in
                item.message.selectDownloadMedia(resourceId: MediaResourceId(item.resourceId))
            }
        }
    }

    func activeDownloadMessages(_ entries: [FetchManagerEntrySummary]) -> Signal<[Message], NoError> {
        let messageEntries: [(id: MessageId, resourceId: MediaResourceId)] = entries.compactMap { entry in
            guard case let .messageId(id) = entry.id.locationKey else { return nil }
            return (id, entry.resourceReference.resource.id)
        }
        guard !messageEntries.isEmpty else { return .single([]) }
        return account.postbox.transaction { transaction in
            messageEntries.compactMap { id, resourceId in
                transaction.getMessage(id)?.selectDownloadMedia(resourceId: resourceId)
            }
        }
    }

    func markRecentDownloadsSeen() -> Signal<Never, NoError> {
        markAllRecentDownloadItemsAsSeen(postbox: account.postbox)
    }

    func clearRecentDownloads() -> Signal<Never, NoError> {
        clearRecentDownloadList(postbox: account.postbox)
    }

    func removeDownloadedFile(messageId: MessageId) -> Signal<Float, NoError> {
        let postbox = account.postbox
        return postbox.transaction { $0.getMessage(messageId) }
        |> mapToSignal { message in
            let resources = message?.file.map { [$0.resource.id] } ?? []
            return postbox.mediaBox.removeCachedResources(resources, force: true, notify: true)
        }
    }
}

private extension Message {
    func selectDownloadMedia(resourceId: MediaResourceId) -> Message? {
        let media = effectiveMedia
        guard let selected = media.first(where: { ($0 as? TelegramMediaFile)?.resource.id == resourceId }) ?? media.first else {
            return nil
        }
        if let file = selected as? TelegramMediaFile, file.resource.id != resourceId,
           let alternative = file.alternativeRepresentations.first(where: { $0.resource.id == resourceId }) {
            return withUpdatedMedia([alternative])
        }
        return withUpdatedMedia([selected])
    }
}

public final class DownloadResources: LoomBoundLibrary, LoomPageBackend, MessagePermissionSource {
    public let permissionContext: any AccountContextProtocol
    public let permissionMode: ChatMode = .history
    public let permissionCachedData: CachedPeerData? = nil
    public let query: Signal<String, NoError>
    private let images: LoomMediaImages
    private var messages: [String: Message] = [:]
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
            var messages: [String: Message] = [:], rows: [Signal<Value, NoError>] = []
            func append(_ message: Message, active: Bool) {
                guard visibility.isVisible(message), let file = message.file else { return }
                let key = LoomMediaImages.key(message.id), id = (active ? "d" : "r") + key
                messages[id] = message
                let fields: [String: Value] = [
                    "id": .string(id), "fileName": file.fileName.map(Value.string) ?? .null, "size": .int(Int(file.size ?? 0)),
                    "timestamp": .int(Int(message.timestamp) - Int(permissionContext.timeDifference)), "thumb": .string(LoomMediaImages.name(key)),
                    "previewCount": .int(file.previewRepresentations.count), "copyProtected": .bool(message.isCopyProtected()),
                    "canForward": .bool(canForwardMessage(message, chatInteraction: self)), "canResume": .bool(lockdownFileRule(file) == .allow)
                ]
                let statuses = Signal<MediaResourceStatus?, NoError>.single(nil) |> then(chatMessageFileStatus(context: permissionContext, message: message, file: file) |> map(Optional.some))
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
            if let message = messages[id] { _ = context.engine.removeDownloadedFile(messageId: message.id).start() }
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

    private var downloadEntries: Signal<([Message], [Message]), NoError> {
        let engine = permissionContext.engine
        guard let manager = accountFetchManager(for: permissionContext) as? FetchManagerImpl else { return .single(([], [])) }
        return combineLatest(manager.entriesSummary |> mapToSignal(engine.activeDownloadMessages), engine.recentDownloadMessages())
            |> mapToSignal { active, recent in
                engine.markingCopyProtected(active + recent) |> map { (Array($0.prefix(active.count)), Array($0.dropFirst(active.count))) }
            }
    }

    private func bind(_ messages: [String: Message]) {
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
            let navigation = context.bindings.rootNavigation()
            let target = ChatFocusTarget(messageId: message.id, string: nil)
            if AppActions.perform(.chatFocusMessage, context, (message.id.peerId, target, false, true)) != true {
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
