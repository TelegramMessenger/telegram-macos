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
import TelegramMediaImages
import MediaFetchPolicy
import MediaFileSaving
import MessageUtils
import HiddenChats
import ChatHistoryModel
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

        init(message: Message, file: TelegramMediaFile, active: Bool) {
            self.id = (active ? "d" : "r") + LoomMediaImages.key(message.id)
            self.message = message
            self.file = file
        }

        static func ==(lhs: Item, rhs: Item) -> Bool {
            lhs.id == rhs.id && lhs.message.id == rhs.message.id && lhs.message.stableVersion == rhs.message.stableVersion && lhs.file.isEqual(to: rhs.file)
        }
    }

    struct Items: Equatable {
        var active: [Item] = []
        var recent: [Item] = []

        func first(where predicate: (Item) -> Bool) -> Item? {
            active.first(where: predicate) ?? recent.first(where: predicate)
        }
    }

    final class State {
        var items = Items()
        var isReady = false
        var fileCaptionHeight = TextSystem.singleLineHeight(for: .normal(12.5))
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
                for items in [list.active, list.recent] {
                    for item in items {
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
                }
                for (id, disposable) in state.statusDisposables where !live.contains(id) {
                    disposable.dispose()
                    state.statusDisposables[id] = nil
                    state.statuses[id] = nil
                }
                images?.update(thumbs)
                update(record(state, permissions: permissions))
                _ = context.engine.markRecentDownloadsSeen().start()
            })
            let fontDisposable = (appearanceSignal |> deliverOnMainQueue).start(next: { appearance in
                let height = TextSystem.singleLineHeight(for: appearance.presentation.fonts.normal(12.5))
                guard state.fileCaptionHeight != height else { return }
                state.fileCaptionHeight = height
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
            _ = context.engine.removeDownloadedFile(messageId: item.message.id).start()
        }
        libraries.implementAction("downloads.clearRecent") { _, _ in
            _ = context.engine.clearRecentDownloads().start()
        }
        return Screen(libraries: libraries, images: images)
    }

    static func items(context: any AccountContextProtocol, searchValue: Signal<String, NoError>) -> Signal<Items, NoError> {
        let recent = context.engine.recentDownloadMessages()
        guard let fetchManager = accountFetchManager(for: context) as? FetchManagerImpl else {
            preconditionFailure("Downloads require FetchManagerImpl")
        }
        let active = fetchManager.entriesSummary |> mapToSignal(context.engine.activeDownloadMessages)
        return combineLatest(queue: .mainQueue(), searchValue, active, recent, HiddenChatsContext.context(for: context.account).visibility) |> map { search, active, recent, visibility in
            let query = search.lowercased()
            func item(_ message: Message, active: Bool) -> Item? {
                guard visibility.isVisible(message), let file = message.file else { return nil }
                if let name = file.fileName, !name.lowercased().hasPrefix(query) { return nil }
                return Item(message: message, file: file, active: active)
            }
            return Items(
                active: active.compactMap { item($0, active: true) },
                recent: recent.compactMap { item($0, active: false) }
            )
        } |> distinctUntilChanged
    }

    public static func value(context: any AccountContextProtocol, entries: [(message: Message, active: Bool, status: MediaResourceStatus?)]) -> Value {
        let state = State()
        for entry in entries {
            guard let file = entry.message.file else { continue }
            let item = Item(message: entry.message, file: file, active: entry.active)
            if entry.active {
                state.items.active.append(item)
            } else {
                state.items.recent.append(item)
            }
            state.statuses[item.id] = entry.status
        }
        return record(state, permissions: Permissions(context: context))
    }

    static func record(_ state: State, permissions: Permissions) -> Value {
        func row(_ item: Item) -> Value {
            record(item, status: state.statuses[item.id], permissions: permissions)
        }
        return .record([
            "ready": .bool(true),
            "active": .list(state.items.active.map(row)),
            "recent": .list(state.items.recent.map(row)),
            "fileCaptionHeight": .double(Double(state.fileCaptionHeight)),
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
            "fileName": file.fileName.map(Value.string) ?? .null,
            "sizeText": .string(dataSizeString(file.size ?? 0, formatting: DataSizeStringFormatting.current)),
            "date": .string(date),
            "thumb": .string(LoomMediaImages.name(LoomMediaImages.key(message.id))),
            "previewCount": .int(file.previewRepresentations.count),
            "status": .string(statusName),
            "progress": .double(progress),
            "copyProtected": .bool(isCopyProtected),
            "canForward": .bool(canForwardMessage(message, chatInteraction: permissions)),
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
            ChatListUIHooks.shared.showRecentDownloadedGallery(context, item.message, interaction)
        } else {
            ChatListUIHooks.shared.showQuickLookPreview(context, item.file, item.message.chatStableId, interaction)
        }
    }

    static func goto<Context: AccountContextProtocol>(_ messageId: MessageId, context: Context) {
        let navigation = context.bindings.rootNavigation()
        let focusTarget = ChatFocusTarget(messageId: messageId, string: nil)
        if AppActions.perform(.chatFocusMessage, context, (navigation.controller, messageId.peerId, focusTarget, false, true)) != true {
            AppActions.perform(.chatNavigateToChatWithFocus, context, (navigation, .peer(messageId.peerId), focusTarget, nil))
        }
    }
}
