import TelegramMedia
import TelegramMediaImages
import TelegramContext
import TelegramUtils
import ChatHistoryModel
import ChatModeTypes
import InputDataUI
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

    func downloadCachedData(_ peerIds: Set<PeerId>) -> Signal<[PeerId: CachedPeerData], NoError> {
        guard !peerIds.isEmpty else { return .single([:]) }
        return account.postbox.transaction { transaction in
            var result: [PeerId: CachedPeerData] = [:]
            for peerId in peerIds {
                if let data = transaction.getPeerCachedData(peerId: peerId) {
                    result[peerId] = data
                }
            }
            return result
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

private final class DownloadPermissionSource: MessagePermissionSource {
    let permissionContext: any AccountContextProtocol
    let permissionMode: ChatMode = .history
    let permissionCachedData: CachedPeerData?
    init(context: any AccountContextProtocol, cachedData: CachedPeerData?) {
        (permissionContext, permissionCachedData) = (context, cachedData)
    }
}

public final class DownloadResources: LoomBoundLibrary {
    public let permissionContext: any AccountContextProtocol
    public let query: Signal<String, NoError>
    private let images: LoomMediaImages
    private let cachedDataByPeer = Atomic<[PeerId: CachedPeerData]>(value: [:])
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

    public var entries: Signal<([Message], [Message]), NoError> {
        let engine = permissionContext.engine
        guard let manager = accountFetchManager(for: permissionContext) as? FetchManagerImpl else { return .single(([], [])) }
        return combineLatest(manager.entriesSummary |> mapToSignal(engine.activeDownloadMessages), engine.recentDownloadMessages())
            |> mapToSignal { [weak self] active, recent in
                let peerIds = Set((active + recent).map(\.id.peerId))
                return engine.downloadCachedData(peerIds) |> map { cachedData in
                    _ = self?.cachedDataByPeer.swap(cachedData)
                    return (active, recent)
                }
            }
    }

    public func bind(_ messages: [String: Message]) {
        self.messages = messages
        var thumbs: [String: LoomMediaImages.Item] = [:]
        for message in messages.values {
            if let item = LoomMediaImages.Item.messageThumbnail(account: permissionContext.account, message: message, fileName: message.file?.fileName) {
                thumbs[LoomMediaImages.key(message.id)] = item
            }
        }
        images.update(thumbs)
        _ = permissionContext.engine.markRecentDownloadsSeen().start()
    }

    static func protectionState(for message: Message, cachedData: CachedPeerData?, context: any AccountContextProtocol) -> (protected: Bool, canForward: Bool) {
        let source = DownloadPermissionSource(context: context, cachedData: cachedData)
        return (message.isCopyProtected(cachedData: cachedData), canForwardMessage(message, chatInteraction: source))
    }

    public func attributes(_ message: Message, _ file: TelegramMediaFile) -> (String, String, Bool, Bool, Bool) {
        let key = LoomMediaImages.key(message.id)
        let cachedData = cachedDataByPeer.with { $0[message.id.peerId] }
        let state = Self.protectionState(for: message, cachedData: cachedData, context: permissionContext)
        return (key, LoomMediaImages.name(key), state.protected, state.canForward, lockdownFileRule(file) == .allow)
    }

    public func status(_ message: Message, _ file: TelegramMediaFile) -> Signal<MediaResourceStatus, NoError> {
        chatMessageFileStatus(context: permissionContext, message: message, file: file)
    }

    public func perform(_ command: String, id: String) {
        let context = permissionContext
        if command == "clear" {
            _ = context.engine.clearRecentDownloads().start()
            return
        }
        guard let message = messages[id], let file = message.file else { return }
        switch command {
        case "delete":
            _ = context.engine.removeDownloadedFile(messageId: message.id).start()
        case "pause", "resume":
            guard command == "pause" || lockdownFileRule(file) == .allow else { return }
            toggleInteractiveFetchPaused(context: context, file: file, isPaused: command == "pause")
        case "start":
            fetches[id]?.dispose()
            fetches[id] = messageMediaFileInteractiveFetched(context: context, messageId: message.id, messageReference: .init(message), file: file, userInitiated: true).start()
        default: break
        }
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
