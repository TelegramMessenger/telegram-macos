import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import FetchManager
import FoundationUtils
import TelegramContext
import TelegramUtils
import TelegramTheme
import TelegramMediaUtils
import MessageUtils
import HiddenChats
import GalleryUI
import ChatUI
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI

public enum DownloadsLoomLibrary {
    public struct Screen {
        public let libraries: LoomLibraries
        public let images: LoomMediaImages
    }

    struct Item: Equatable {
        let id: String
        let message: Message
        let file: TelegramMediaFile
        let active: Bool

        static func ==(lhs: Item, rhs: Item) -> Bool {
            lhs.id == rhs.id && lhs.active == rhs.active && lhs.message.id == rhs.message.id && lhs.message.stableVersion == rhs.message.stableVersion && lhs.file.isEqual(to: rhs.file)
        }
    }

    final class State {
        var items: [Item] = []
        var isReady = false
        var fileCaptionTop = 38 - TextSystem.singleLineHeight(for: .normal(12.5))
        var statuses: [String: MediaResourceStatus] = [:]
        var statusDisposables: [String: Disposable] = [:]
        var fetches: [String: Disposable] = [:]
        var interaction: InteractionContentViewProtocol?

        func item(_ id: String) -> Item? {
            items.first { $0.id == id }
        }

        deinit {
            statusDisposables.values.forEach { $0.dispose() }
            fetches.values.forEach { $0.dispose() }
        }
    }

    final class Permissions: MessagePermissionSource {
        let permissionContext: any AccountContextProtocol
        var permissionMode: ChatMode { .history }
        var permissionCachedData: CachedPeerData? { nil }
        init(context: any AccountContextProtocol) {
            self.permissionContext = context
        }
    }

    public static func make<Context: AccountContextProtocol>(context: Context, searchValue: Signal<String, NoError>) -> Screen {
        let images = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let libraries = LoomLibraries([LoomTelegramLibraries.downloads])
        let state = State()
        let permissions = Permissions(context: context)

        libraries.implementSource("downloads.items") { [weak images] _, _, update in
            let disposable = (items(context: context, searchValue: searchValue) |> deliverOnMainQueue).start(next: { list in
                state.items = list
                state.isReady = true
                var live = Set<String>()
                var thumbs: [String: LoomMediaImages.Item] = [:]
                for item in list {
                    live.insert(item.id)
                    if let thumb = LoomMediaImages.Item.messageThumbnail(account: context.account, message: item.message, fileName: item.file.fileName) {
                        thumbs[LoomMediaImages.key(item.message.id)] = thumb
                    }
                    guard state.statusDisposables[item.id] == nil else { continue }
                    let id = item.id
                    state.statusDisposables[id] = (chatMessageFileStatus(context: context, message: item.message, file: item.file) |> deliverOnMainQueue).start(next: { status in
                        state.statuses[id] = status
                        update(record(state, permissions: permissions))
                    })
                }
                for (id, disposable) in state.statusDisposables where !live.contains(id) {
                    disposable.dispose()
                    state.statusDisposables[id] = nil
                    state.statuses[id] = nil
                }
                images?.update(thumbs)
                update(record(state, permissions: permissions))
                _ = markAllRecentDownloadItemsAsSeen(postbox: context.account.postbox).start()
            })
            let fontDisposable = (appearanceSignal |> deliverOnMainQueue).start(next: { appearance in
                let top = 38 - TextSystem.singleLineHeight(for: appearance.presentation.fonts.normal(12.5))
                guard state.fileCaptionTop != top else { return }
                state.fileCaptionTop = top
                if state.isReady { update(record(state, permissions: permissions)) }
            })
            return {
                disposable.dispose()
                fontDisposable.dispose()
            }
        }
        libraries.implementAction("downloads.control") { args, call in
            guard let item = args.first.flatMap({ state.item($0.text) }) else { return }
            control(item, state: state, context: context, call: call)
        }
        libraries.implementAction("downloads.finder") { args, _ in
            guard let item = args.first.flatMap({ state.item($0.text) }) else { return }
            showInFinder(item.file, account: context.account)
        }
        libraries.implementAction("downloads.save") { args, _ in
            guard let item = args.first.flatMap({ state.item($0.text) }) else { return }
            saveAs(item.file, context: context, message: item.message)
        }
        libraries.implementAction("downloads.forward") { args, _ in
            guard let item = args.first.flatMap({ state.item($0.text) }) else { return }
            if let modal = AppActions.perform(.chatListMakeForwardMessagesModal, context, [item.message]) ?? nil {
                showModal(with: modal, for: context.window)
            }
        }
        libraries.implementAction("downloads.goto") { args, _ in
            guard let item = args.first.flatMap({ state.item($0.text) }) else { return }
            goto(item.message.id, context: context)
        }
        libraries.implementAction("downloads.delete") { args, _ in
            guard let item = args.first.flatMap({ state.item($0.text) }) else { return }
            let ids = [item.message.id]
            let signal = context.account.postbox.transaction { transaction -> [Message] in
                ids.compactMap { transaction.getMessage($0) }
            } |> mapToSignal { messages -> Signal<Float, NoError> in
                context.account.postbox.mediaBox.removeCachedResources(messages.compactMap { $0.file?.resource.id }, force: true, notify: true)
            }
            _ = signal.start()
        }
        libraries.implementAction("downloads.clearRecent") { _, _ in
            _ = clearRecentDownloadList(postbox: context.account.postbox).start()
        }
        return Screen(libraries: libraries, images: images)
    }

    static func items(context: any AccountContextProtocol, searchValue: Signal<String, NoError>) -> Signal<[Item], NoError> {
        let recent = recentDownloadItems(postbox: context.account.postbox) |> map { items in
            items.compactMap { value -> RenderedRecentDownloadItem? in
                let effectiveMedia = value.message.effectiveMedia
                guard var media: Media = effectiveMedia.first(where: { ($0 as? TelegramMediaFile)?.resource.id.stringRepresentation == value.resourceId }) ?? effectiveMedia.first else {
                    return nil
                }
                var resourceId = value.resourceId
                var size: Int64?
                if let file = media as? TelegramMediaFile {
                    size = file.size
                    if value.resourceId != file.resource.id.stringRepresentation {
                        for alternative in file.alternativeRepresentations where alternative.resource.id.stringRepresentation == value.resourceId {
                            media = alternative
                            resourceId = value.resourceId
                            size = value.size
                            break
                        }
                    }
                }
                return RenderedRecentDownloadItem(message: value.message.withUpdatedMedia([media]), timestamp: value.timestamp, isSeen: value.isSeen, resourceId: resourceId, size: size ?? 0)
            }
        }
        let active = (accountFetchManager(for: context) as! FetchManagerImpl).entriesSummary |> mapToSignal { entries -> Signal<[Message], NoError> in
            let messageEntries: [(id: MessageId, entry: FetchManagerEntrySummary)] = entries.compactMap { entry in
                if case let .messageId(id) = entry.id.locationKey {
                    return (id, entry)
                }
                return nil
            }
            if messageEntries.isEmpty {
                return .single([])
            }
            return context.account.postbox.transaction { transaction -> [Message] in
                messageEntries.compactMap { id, entry -> Message? in
                    guard let message = transaction.getMessage(id) else { return nil }
                    let effectiveMedia = message.effectiveMedia
                    guard var media: Media = effectiveMedia.first(where: { ($0 as? TelegramMediaFile)?.resource.id == entry.resourceReference.resource.id }) ?? effectiveMedia.first else {
                        return nil
                    }
                    if let file = media as? TelegramMediaFile, file.resource.id != entry.resourceReference.resource.id {
                        for alternative in file.alternativeRepresentations where alternative.resource.id == entry.resourceReference.resource.id {
                            media = alternative
                            break
                        }
                    }
                    return message.withUpdatedMedia([media])
                }
            }
        }
        return combineLatest(queue: .mainQueue(), searchValue, active, recent, HiddenChatsContext.context(for: context.account).visibility) |> map { search, active, recent, visibility -> [Item] in
            let query = search.lowercased()
            func matches(_ file: TelegramMediaFile) -> Bool {
                guard let name = file.fileName else { return true }
                return name.lowercased().hasPrefix(query)
            }
            var items: [Item] = []
            for message in active where visibility.isVisible(message) {
                if let file = message.file, matches(file) {
                    items.append(Item(id: "d" + LoomMediaImages.key(message.id), message: message, file: file, active: true))
                }
            }
            for value in recent where visibility.isVisible(value.message) {
                if let file = value.message.file, matches(file) {
                    items.append(Item(id: "r" + LoomMediaImages.key(value.message.id), message: value.message, file: file, active: false))
                }
            }
            return items
        } |> distinctUntilChanged
    }

    public static func value(context: any AccountContextProtocol, entries: [(message: Message, active: Bool, status: MediaResourceStatus?)]) -> Value {
        let state = State()
        for entry in entries {
            guard let file = entry.message.file else { continue }
            let item = Item(id: (entry.active ? "d" : "r") + LoomMediaImages.key(entry.message.id), message: entry.message, file: file, active: entry.active)
            state.items.append(item)
            state.statuses[item.id] = entry.status
        }
        return record(state, permissions: Permissions(context: context))
    }

    static func record(_ state: State, permissions: Permissions) -> Value {
        var active: [Value] = []
        var recent: [Value] = []
        for item in state.items {
            let value = record(item, status: state.statuses[item.id], permissions: permissions)
            if item.active {
                active.append(value)
            } else {
                recent.append(value)
            }
        }
        return .record([
            "ready": .bool(true),
            "active": .list(active),
            "recent": .list(recent),
            "fileCaptionTop": .double(Double(state.fileCaptionTop)),
        ])
    }

    static func record(_ item: Item, status: MediaResourceStatus?, permissions: Permissions) -> Value {
        let context = permissions.permissionContext
        let message = item.message
        let file = item.file
        let date = DateSelectorUtil.mediaFileDate.string(from: Date(timeIntervalSince1970: Double(TimeInterval(message.timestamp) - context.timeDifference)))
        let statusName: String
        var progress: Double = 0
        switch status {
        case .Local?: statusName = "local"
        case .Remote?: statusName = "remote"
        case .Paused?: statusName = "paused"
        case let .Fetching(_, value)?:
            statusName = "fetching"
            progress = Double(value)
        case nil: statusName = ""
        }
        let isCopyProtected = message.isCopyProtected() || message.peers[message.id.peerId]?.isCopyProtected(cachedData: nil) == true
        return .record([
            "id": .string(item.id),
            "name": .string(file.fileName ?? L.media.unknownFileName),
            "meta": .string("\(dataSizeString(file.size ?? 0, formatting: DataSizeStringFormatting.current)) • \(date)"),
            "thumb": .string(LoomMediaImages.name(LoomMediaImages.key(message.id))),
            "preview": .bool(firstImageRepresentation(file.previewRepresentations) != nil),
            "status": .string(statusName),
            "progress": .double(progress),
            "canSave": .bool(!isCopyProtected),
            "canForward": .bool(canForwardMessage(message, chatInteraction: permissions)),
            "label": .string(file.fileName ?? L.media.unknownFileName),
        ])
    }

    static func control(_ item: Item, state: State, context: any AccountContextProtocol, call: LoomCall) {
        let file = item.file
        switch state.statuses[item.id] {
        case .Fetching?:
            toggleInteractiveFetchPaused(context: context, file: file, isPaused: true)
        case .Remote?:
            state.fetches[item.id]?.dispose()
            state.fetches[item.id] = messageMediaFileInteractiveFetched(context: context, messageId: item.message.id, messageReference: .init(item.message), file: file, userInitiated: true).start()
        case .Paused?:
            if lockdownFileRule(file) != .allow {
                state.fetches[item.id]?.dispose()
                state.fetches[item.id] = messageMediaFileInteractiveFetched(context: context, messageId: item.message.id, messageReference: .init(item.message), file: file, userInitiated: true).start()
            } else {
                toggleInteractiveFetchPaused(context: context, file: file, isPaused: false)
            }
        case .Local?:
            open(item, state: state, context: context, call: call)
        case nil:
            break
        }
    }

    static func open(_ item: Item, state: State, context: any AccountContextProtocol, call: LoomCall) {
        let interaction = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }.map { screen in
            screen.interactionContent { stableId in
                guard let id = stableId.base as? ChatHistoryEntryId, case let .message(message) = id else { return nil }
                return state.items.first { $0.message.id == message.id }.map { "thumb_" + $0.id }
            }
        }
        state.interaction = interaction
        if item.file.isGraphicFile, lockdownFileRule(item.file) == .allow {
            showChatGallery(context: context, message: item.message, interaction, nil, type: .recentDownloaded, chatMode: nil, chatLocation: nil)
        } else {
            QuickLookPreview.current.show(context: context, with: item.file, stableId: item.message.chatStableId, interaction)
        }
    }

    static func goto<Context: AccountContextProtocol>(_ messageId: MessageId, context: Context) {
        let navigation = context.bindings.rootNavigation()
        let focusTarget = ChatFocusTarget(messageId: messageId, string: nil)
        if let current = navigation.controller as? ChatController<Context>, current.chatInteraction.peerId == messageId.peerId {
            current.chatInteraction.focusMessageId(nil, focusTarget, .center(id: AnyHashable(0), innerId: nil, animated: true, focus: .init(focus: true, action: nil), inset: 0))
        } else {
            ChatUIHooks.shared.navigateToChatWithFocus(navigation, context, .peer(messageId.peerId), focusTarget, nil)
        }
    }
}
