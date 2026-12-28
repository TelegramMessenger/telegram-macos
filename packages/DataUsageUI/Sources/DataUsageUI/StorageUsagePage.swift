import ChatModeTypes
import Foundation
import HiddenChats
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import MessageTypes
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore; import TelegramRust
import TelegramMedia
import TelegramMediaImages
import TelegramTheme
import TelegramUtils

extension TelegramEngine {
    func keepingUnsentFiles<T>(_ work: Signal<T, NoError>) -> Signal<T, NoError> {
        let stories = account.postbox.transaction { ($0.getLocalStoryState()?.get(Stories.LocalState.self)?.items ?? []).flatMap { story -> [MediaResource] in
            let files = [story.media as? TelegramMediaFile, story.music].compactMap { $0 }, photo = story.media as? TelegramMediaImage
            return files.map(\.resource) + (files.flatMap(\.previewRepresentations) + (photo?.representations ?? [])).map(\.resource)
        } }
        return combineLatest(messages.unsentAndFailedMessageResources(), stories) |> mapToSignal { [index = account.postbox.mediaBox.storageBox] messages, stories in
            index.remove(ids: (messages.map { $0._asResource() } + stories).filter { !($0 is TelegramMultipartFetchableResource) }.map { Data($0.id.stringRepresentation.utf8) })
            return work
        }
    }
}

func storageStats<T>(changes: ValuePipe<Void>, collect: @escaping () -> Signal<T, NoError>) -> Signal<T, NoError> {
    Signal<Void, NoError>.single(()) |> then(changes.signal()) |> mapToSignal { _ in collect() }
}

func storageMessages(states: Signal<StorageUsageSnapshot, NoError>, load: @escaping (StorageUsageStats) -> Signal<[EngineMessage.Id: EngineMessage], NoError>) -> Signal<[EngineMessage.Id: EngineMessage], NoError> {
    states |> map(\.stats) |> distinctUntilChanged(isEqual: { $0 === $1 }) |> mapToSignal { $0.map(load) ?? .single([:]) }
}

final class StorageUsagePage: LoomAppDataHost, LoomBoundLibrary {
    private static let categories: [(StorageUsageStats.CategoryKey, String)] = [
        (.photos, "photos"), (.videos, "videos"), (.files, "files"), (.music, "music"),
        (.stickers, "stickers"), (.avatars, "avatars"), (.misc, "misc"), (.stories, "stories"),
    ]
    private static let peerCategories: [(CacheStorageSettings.PeerStorageCategory, String)] = [
        (.privateChats, "privateChats"), (.groups, "groups"), (.channels, "channels"), (.stories, "stories"),
    ]
    private static let statsChanges = ValuePipe<Void>()

    let context: any AccountContextProtocol
    private weak var parent: StorageUsagePage?
    private weak var outer: LoomScreenController?
    private var avatars: (any LoomPeerAvatarSource)?
    private var pages: [String: LoomScreenController] = [:], shownPages: [String: Int] = [:]
    private let current: Atomic<StorageUsageSnapshot>, states = Promise<StorageUsageSnapshot>()
    private let disposables = DisposableSet()

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        (self.context, parent) = (context, arguments.native("parent"))
        var initial = StorageUsageSnapshot()
        initial.peerId = arguments.native("peerId")
        initial.totalDeviceBytes = (try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())[.systemSize] as? UInt64) ?? 0
        current = Atomic(value: initial)
        states.set(.single(initial))
        let engine = context.engine, resources = engine.resources, data = engine.data
        let settings = context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.cacheStorageSettings]) |> map {
            $0.entries[SharedDataKeys.cacheStorageSettings]?.get(CacheStorageSettings.self) ?? .defaultSettings
        }
        let exceptions = data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.accountSpecificCacheStorageSettings)) |> mapToSignal { entry in
            let ids = (entry?.get(AccountSpecificCacheStorageSettings.self) ?? .defaultSettings).peerStorageTimeoutExceptions.map(\.key)
            return data.get(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init))) |> map { peers in ids.compactMap { peers[$0].flatMap { $0?._asPeer() } } }
        }
        let stats = storageStats(changes: Self.statsChanges) { engine.keepingUnsentFiles(resources.collectStorageUsageStats()) |> map(Optional.init) }
        let appearance = appearanceSignal |> map { ObjectIdentifier($0.presentation).hashValue }
        disposables.add(combineLatest(settings, exceptions, stats, appearance, HiddenChatsContext.context(for: context.account).visibility).start(next: { [weak self] settings, exceptions, stats, appearance, visibility in
            self?.update { s in
                (s.isVisible, s.cacheSettings, s.allStats, s.appearanceHash) = ({ visibility.isVisible($0) }, settings, stats, appearance)
                s.exceptions = exceptions.filter { visibility.isVisible($0.id) }
                if let stats {
                    s.selectedPeers.formIntersection(stats.peers.keys)
                    s.stats = s.peerId.map { s.peers[$0]?.stats } ?? stats.totalStats
                    s.msgSizes = s.stats.map(StorageUsageSnapshot.msgSizes) ?? [:]
                }
            }
        }))
        disposables.add(storageMessages(states: states.get()) { [current] stats in
            resources.renderStorageUsageStatsMessages(stats: stats, categories: stats.categories.map(\.key), existingMessages: current.with { $0 }.messages)
        }.start(next: { [weak self] messages in self?.update { $0.rawMessages = messages } }))
    }
    deinit { disposables.dispose() }

    func bind(_ screen: inout LoomScreenConfiguration) { screen.media = { [weak self] element, _ in self?.media(element) } }

    func attach(_ screen: LoomScreenController) {
        outer = screen
        screen.scrollElasticity = .none
        _ = screen.hostObject("storageUsage") { self }
        avatars = LoomPeerAvatars.make(account: context.account, fallback: screen.images)
        screen.images = avatars
    }

    private func media(_ element: any LoomMediaSlot) -> LoomNativeControl? {
        guard let outer, let tab = StorageUsageTabRoute.tab(from: element.image) else { return nil }
        if pages[tab] == nil {
            guard let page = LoomScreens.controller(tab == "peers" ? "storage.chats" : "storage.medialist", context: context, native: ["host": StorageUsageTab(self, tab), "tab": tab]) as? LoomScreenController else { return nil }
            page.isEmbeddedPage = true; page.scrollElasticity = .none
            page.pageExternalScroll = { [weak outer, weak page] event in
                guard let outer, let page else { return false }
                return StorageUsageSegmentsControl.handOff(event, page: page, outer: outer)
            }
            pages[tab] = page
        }
        guard let page = pages[tab] else { return nil }
        if !page.isLoaded() { page.loadViewIfNeeded(CGRect(origin: .zero, size: element.frame.size)) }
        return StorageUsageSegmentsControl(page: page, shown: { [weak self] shown in self?.setShown(tab, shown) })
    }

    private func setShown(_ tab: String, _ shown: Bool) {
        guard let page = pages[tab] else { return }
        let step = StorageUsageShownCounter.step(current: shownPages[tab] ?? 0, shown: shown)
        shownPages[tab] = step.next
        switch step.transition {
        case .appear: page.viewWillAppear(false); page.viewDidAppear(false)
        case .disappear: page.viewWillDisappear(false); page.viewDidDisappear(false)
        case .none: break
        }
    }

    private func update(_ body: (inout StorageUsageSnapshot) -> Void) {
        states.set(.single(current.modify { var copy = $0; body(&copy); return copy }))
    }

    private func clear<T>(_ work: Signal<T, NoError>) { _ = context.engine.keepingUnsentFiles(work).start(completed: refresh) }
    private func refresh() {
        DispatchQueue.main.async { [weak self] in
            Self.statsChanges.putNext(())
            guard let self else { return }
            let (peerId, cleared) = current.with { ($0.peerId, $0.cleared) }
            if let peerId, cleared { parent?.update { $0.clearPeer(peerId) } }
            _ = outer?.handle("refreshed", [.bool(cleared)])
        }
    }

    func observe(_: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        (states.get() |> map { [own = context.peerId] s -> (Value, Peer?) in
            let (stats, peer) = (s.stats, s.peer)
            let keep = Self.peerCategories.map { ($0.1, Value.int(Int(s.cacheSettings.categoryStorageTimeout[$0.0] ?? .max))) }
            return ([
                "ready": .bool(s.allStats != nil), "headerAppearance": .int(s.appearanceHash), "peer": .string(s.peerId.map { String($0.toInt64()) } ?? ""),
                "avatar": .string(peer.map { LoomPeerAvatars.savedLookName($0.id, accountPeerId: own) } ?? ""), "title": .string(peer?.chatTitle(for: own) ?? ""), "cleared": .bool(s.cleared), "hasStats": .bool(stats != nil),
                "total": .int(Int(stats.map(StorageUsageSnapshot.totalCount) ?? 0)), "allTotal": .int(Int(s.allStats.map { StorageUsageSnapshot.totalCount($0.totalStats) } ?? 0)),
                "device": .int(Int(clamping: s.totalDeviceBytes)),
                "categories": .list(Self.categories.compactMap { key, id in stats?.categories[key].map { ["id": .string(id), "bytes": .int(Int($0.size))] } }),
                "limit": .int(Int(s.cacheSettings.defaultCacheStorageLimitGigabytes)), "keep": .record(Dictionary(uniqueKeysWithValues: keep)),
                "exceptions": .list(s.exceptions.map { peer in
                    let channel = peer as? TelegramChannel, broadcast = channel.map { if case .broadcast = $0.info { true } else { false } } ?? false
                    return ["user": .bool(peer is TelegramUser), "group": .bool(peer is TelegramGroup || channel.map { !broadcast || $0.flags.contains(.isGigagroup) } == true), "channel": .bool(broadcast)]
                }),
                "tabs": .list(s.segments.map(Value.string)), "editing": .bool(s.editing), "selecting": .bool(s.editing && (!s.selectedPeers.isEmpty || !s.selectedMessages.isEmpty)),
                "selectedBytes": .int(s.selectedSize.map(Int.init) ?? -1), "hasMessages": .bool(!s.messages.isEmpty), "hasPeers": .bool(!s.peers.isEmpty),
            ], peer)
        } |> distinctUntilChanged(isEqual: { $0.0 == $1.0 }) |> deliverOnMainQueue).start(next: { [weak self] value, peer in
            if let peer { self?.avatars?.update([peer]) }
            update(value)
        }).dispose
    }

    func observeChats(_ avatars: (any LoomPeerAvatarSource)?, _ update: @escaping (Value) -> Void) -> () -> Void {
        (states.get() |> map { [own = context.peerId] s -> (Value, [Peer]) in
            let rows = s.peers.values.map { ($0.peer._asPeer(), $0.stats) }
            return (["ready": true, "editing": .bool(s.editing), "peers": .list(rows.map { peer, stats in
                ["id": .string(String(peer.id.toInt64())), "namespace": .int(Int(peer.id.namespace._internalGetInt32Value())), "peerId": .int(Int(peer.id.id._internalGetInt64Value())),
                 "title": .string(peer.displayTitle), "isSelf": .bool(peer.id == own), "avatar": .string(LoomPeerAvatars.savedLookName(peer.id, accountPeerId: own)),
                 "bytes": .int(Int(StorageUsageSnapshot.totalCount(stats))), "selected": .bool(s.selectedPeers.contains(peer.id))]
            })], rows.map(\.0))
        } |> distinctUntilChanged(isEqual: { $0.0 == $1.0 }) |> deliverOnMainQueue).start(next: { value, peers in
            avatars?.update(peers)
            update(value)
        }).dispose
    }

    func observeMedia(_ tag: String, _ update: @escaping ([StorageUsageTab.Item], Bool) -> Void) -> () -> Void {
        (states.get() |> map { [context] s in
            let sized: [(Message, Int64)] = s.cleared ? [] : s.messages.values.map { $0._asMessage() }.filter { StorageUsageSnapshot.collection(of: $0.media.first) == tag }.compactMap { message in s.msgSizes[message.id].map { (message, $0) } }
            var keys = [UInt64](); keys.reserveCapacity(sized.count * 3); var indices = [UInt32](repeating: 0, count: sized.count)
            for (message, bytes) in sized { let id = message.id; keys.append(UInt64(bitPattern: bytes)); keys.append(UInt64(UInt32(bitPattern: id.namespace)) << 32 | UInt64(UInt32(bitPattern: id.id))); keys.append(UInt64(id.peerId.namespace._internalGetInt32Value()) << 57 | UInt64(id.peerId.id._internalGetInt64Value() + (1 << 55))) }
            let ordered = !keys.isEmpty && telegram_storage_rows_order(0, keys, keys.count * 8, &indices, indices.count * 4) == TELEGRAM_RUST_DONE ? indices.map { sized[Int($0)] } : sized.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.id > $1.0.id }
            return (ordered.map { message, bytes in
                StorageUsageTab.Item(message, bytes: bytes, tag: tag, picked: s.selectedMessages.contains(message.id), context: context)
            }, s.editing)
        } |> deliverOnMainQueue).start(next: update).dispose
    }

    func perform(_ request: LoomActionRequest, call _: LoomCall) {
        let resources = context.engine.resources
        func peer(_ id: String, _ body: (PeerId) -> Void) { if let id = Int64(id) { body(PeerId(id)) } }
        switch request.fields {
        case .storageUsageSetEditing(let editing):
            update { s in
                guard s.editing != editing else { return }
                s.editing = editing
                if !editing { (s.selectedMessages, s.selectedPeers) = ([], []) }
            }
        case .storageUsageClearAll(let ids, let all):
            let chosen = Set(ids.map(\.text)), s = current.with { $0 }
            let categories = Self.categories.filter { chosen.contains($0.1) && s.stats?.categories[$0.0] != nil }.map(\.0)
            clear(resources.clearStorage(peerId: s.peerId, categories: categories, includeMessages: [], excludeMessages: []))
            if all { AppActions.perform(.dataUsageClearWidgetStorage, context, s.peerId) }
            update { (s: inout StorageUsageSnapshot) in (s.cleared, s.editing, s.selectedPeers, s.selectedMessages) = (all, false, [], []) }
        case .storageUsageClearSelected:
            let s = current.with { $0 }, (messages, excluded) = s.selectionToClear
            clear(resources.clearStorage(peerIds: s.selectedPeers, includeMessages: messages, excludeMessages: excluded))
            update { $0.clearSelection(removed: messages.map(\.id), kept: excluded.map(\.id)) }
        case .storageUsageScrollTop: outer?.pageScrollToTop(animated: true, completion: { _ in })
        case .storageUsageChatToggle(let id): peer(id) { id in update { $0.toggle(id) } }
        case .storageUsageChatOpen(let id): peer(id) { LoomScreens.open("storage.usage", context: context, native: ["peerId": $0, "parent": self], presentation: .push) }
        case .storageUsageChatClear(let id):
            peer(id) { id in
                clear(resources.clearStorage(peerIds: [id], includeMessages: [], excludeMessages: []))
                update { $0.clearPeer(id) }
            }
        case .storageUsageLimit, .storageUsageKeepMedia:
            _ = updateCacheStorageSettingsInteractively(accountManager: context.sharedContext.accountManager) { settings in
                var settings = settings
                if case let .storageUsageLimit(gigabytes) = request.fields { settings.defaultCacheStorageLimitGigabytes = Int32(gigabytes) }
                if case let .storageUsageKeepMedia(name, seconds) = request.fields, let category = Self.peerCategories.first(where: { $0.1 == name })?.0 { settings.categoryStorageTimeout[category] = Int32(seconds) }
                return settings
            }.startStandalone()
        default: break
        }
    }

    func isListed(_ id: MessageId) -> Bool { current.with { $0.lists(id) } }

    func select(_ id: MessageId, starts: Bool, selected: Bool?) {
        update { s in
            guard s.editing || starts, s.lists(id) else { return }
            s.editing = true
            if selected ?? !s.selectedMessages.contains(id) { s.selectedMessages.insert(id) } else { s.selectedMessages.remove(id) }
        }
    }

    func clear(_ message: Message) -> Int64 {
        let bytes = current.with { $0.allStats?.peers[message.id.peerId].flatMap { StorageUsageSnapshot.msgSizes($0.stats)[message.id] } ?? 0 }
        update { $0.clearMessage(message.id) }
        clear(context.engine.resources.clearStorage(messages: [EngineMessage(message)]))
        return bytes
    }
}

final class StorageUsageTab: LoomAppDataHost, LoomScreenLibrary {
    struct Item {
        let key: String, message: Message, art: String?, name: String?, value: Value
        init(_ message: Message, bytes: Int64, tag: String, picked: Bool, context: any AccountContextProtocol) {
            let file = message.media.first as? TelegramMediaFile, grid = tag == "media", item = MediaGridItem(message: message, context: context)
            let round = file?.isInstantVideo == true, video = file?.isVideo == true, voice = file?.isVoice == true, music = file?.isMusic == true
            let audio = !grid && (round || music || voice), spoiler = grid && item.isSpoiler
            let covered = item.fileMedia != nil || item.imageMedia.flatMap { largestImageRepresentation($0.media.representations) } != nil
            let kind = grid ? file?.isAnimated == true ? "gif" : video ? "video" : "photo" : file == nil ? "photo" : music ? "music" : voice ? "voice" : round ? "videoMessage" : video ? "video" : "file"
            (self.message, key) = (message, LoomMediaImages.key(message.id))
            art = audio || (spoiler && !covered) ? nil : spoiler ? key + ":spoiler" : key
            name = kind == "music" ? file.map(StorageUsageTab.musicTitle) : kind == "file" ? file?.fileName : nil
            value = ["id": .string(key), "kind": .string(kind), "name": name.map(Value.string) ?? .null,
                     "timestamp": .int(Int(message.timestamp)), "bytes": .int(Int(bytes)), "art": .string(art.map { "media:" + $0 } ?? ""), "audio": .bool(audio), "instantVideo": .bool(round),
                     "playable": .bool(video || round), "spoiler": .bool(spoiler), "sensitive": .bool(spoiler && item.isSensitive), "picked": .bool(picked)]
        }
    }

    private static func musicTitle(_ file: TelegramMediaFile) -> String {
        file.attributes.lazy.compactMap { if case let .Audio(_, _, title?, _, _) = $0, !title.isEmpty { title } else { nil } }.first ?? file.fileName ?? ""
    }

    private let context: any AccountContextProtocol, tag: String, images: LoomMediaImages
    private weak var page: StorageUsagePage?
    private var avatars: (any LoomPeerAvatarSource)?
    private var messages: [String: Message] = [:], thumbnails: Set<String> = []

    init(_ page: StorageUsagePage, _ tag: String) {
        (context, self.page, self.tag) = (page.context, page, tag)
        images = LoomMediaImages(fallback: (page.context as? LoomUIContextProviding)?.loomImages)
    }

    func bind(_ screen: inout LoomScreenConfiguration) { if tag != "peers" { (screen.layers, screen.images) = ({ [weak self] in self?.layer(for: $0) }, images) } }

    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("storageUsage") { self }
        guard tag == "peers" else { return }
        avatars = LoomPeerAvatars.make(account: context.account, fallback: screen.images)
        screen.images = avatars
    }

    private func layer(for element: any LoomMediaSlot) -> (any LoomHostedLayer)? {
        guard let message = StorageUsageTabRoute.videoKey(from: element.image).flatMap({ messages[$0] }),
              let file = message.anyMedia as? TelegramMediaFile, file.isInstantVideo else { return nil }
        return StorageUsageInstantVideo(account: context.account, message: message, file: file)
    }

    func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        if request.operation == .storageUsageChats { return page?.observeChats(avatars, update) ?? {} }
        return page?.observeMedia(tag) { [weak self] items, editing in
            self?.show(items)
            update(["ready": true, "editing": .bool(editing), "items": .list(items.map(\.value))])
        } ?? {}
    }

    private func show(_ items: [Item]) {
        let shown = Set(items.compactMap(\.art)), changed = items.compactMap { item in
            item.art.flatMap { art in thumbnails.contains(art) && messages[item.key] == item.message ? nil : (art, thumbnail(item)) }
        }
        messages = Dictionary(uniqueKeysWithValues: items.map { ($0.key, $0.message) })
        images.remove(Array(thumbnails.subtracting(shown)))
        images.update(Dictionary(uniqueKeysWithValues: changed.compactMap { art, image in image.map { (art, $0) } }))
        thumbnails = shown
    }

    private func thumbnail(_ item: Item) -> LoomMediaImages.Item? {
        let account = context.account, message = item.message
        guard tag == "media" else { return .messageThumbnail(account: account, message: message, isCovered: context.coversMedia(of: message), fileName: item.name ?? "", autoFetchFullSize: false) }
        let layout = MediaGridItem(message: message, context: context)
        let still = (layout.fileMedia?.media).map { layout.makeImageReference(TelegramMediaImage(imageId: $0.fileId, representations: $0.previewRepresentations, immediateThumbnailData: $0.immediateThumbnailData, reference: nil, partialReference: nil, flags: [])) }
        if layout.isSpoiler {
            guard let reference = layout.imageMedia ?? still else { return nil }
            return .init(media: reference.media, dimensions: nil, usesSharedCache: false, signal: { chatSecretPhoto(account: account, imageReference: reference, scale: $0, synchronousLoad: false) })
        }
        if let reference = layout.imageMedia, let dims = largestImageRepresentation(reference.media.representations)?.dimensions.size {
            return .init(media: reference.media, dimensions: dims, signal: { layout.isSecret ? chatSecretPhoto(account: account, imageReference: reference, scale: $0) : mediaGridMessagePhoto(account: account, imageReference: reference, scale: $0) })
        }
        guard let reference = layout.fileMedia, let still else { return nil }
        let file = reference.media, dims = file.previewRepresentations.last?.dimensions.size ?? file.imageSize
        if layout.isSecret { return .init(media: file, dimensions: dims, signal: { chatSecretMessageVideo(account: account, fileReference: reference, scale: $0) }) }
        if file.previewRepresentations.isEmpty { return .init(media: still.media, dimensions: dims, signal: { mediaGridMessagePhoto(account: account, imageReference: still, scale: $0) }) }
        return .init(media: file, dimensions: dims, signal: { chatMessageVideo(account: account, fileReference: reference, scale: $0) })
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        func message(_ key: String) -> Message? { messages[key].flatMap { page?.isListed($0.id) == true ? $0 : nil } }
        switch request.fields {
        case .storageMediaSelect(let key, let operation, let paint):
            guard let id = messages[key]?.id, operation != "paint" || (tag == "media" && paint != nil) else { return }
            page?.select(id, starts: operation == "select", selected: operation == "select" ? true : operation == "paint" ? paint : nil)
        case .storageMediaPreview(let key):
            guard let message = message(key) else { return }
            let file = message.anyMedia as? TelegramMediaFile
            let gallery = call.ownerScreen?.interactionContent { ($0.base as? ChatHistoryEntryId).flatMap { if case let .message(m) = $0 { return "art.\(LoomMediaImages.key(m.id))" }; return nil } }
            if tag == "media" || (tag == "files" && file?.isGraphicFile == true) { context.openGallery(.message(message), from: gallery) }
            else if tag == "files", let file { context.openGallery(.file(file, message), from: gallery) }
        case .storageMediaStartAudio(let key):
            guard tag == "music" || tag == "voice", let message = message(key), let file = message.media.first as? TelegramMediaFile else { return }
            let track = file.isVoice ? (L.storageUsage.mediaVoice, message.author?.displayTitle ?? "") : file.isInstantVideo ? (L.storageUsage.mediaVideoMessage, message.author?.displayTitle ?? "") : file.musicText
            APController.playOrToggle(message, in: context) {
                APSingleResourceController(context: context, wrapper: APSingleWrapper(resource: file.resource, name: track.0, performer: track.1, duration: file.duration, id: APEntryId.message(message)), streamable: true, volume: FastSettings.volumeRate)
            }?.start()
        case .storageMediaShowInChat(let key):
            guard let message = message(key), let peer = message.peers[message.id.peerId] else { return }
            if peerIsChannelForum(peer), let threadId = message.threadId { AppActions.perform(.chatOpenTopic, context, (message.id.peerId, threadId, nil)) }
            else { context.pushChat(message.id.peerId, focus: .init(messageId: message.id)) }
        case .storageMediaClear(let key):
            guard let message = message(key), let page else { return }
            call.send("cleared", [.int(Int(page.clear(message)))])
        default: page?.perform(request, call: call)
        }
    }
}
