#if DEBUG || SAMPLE_ACCOUNT
import Foundation
import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum OfflineAccountSeed {
    private static var started: String?
    private static let disposable = MetaDisposable()

    static let selfId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_001))
    static let friendId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_002))
    static let secondFriendId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_003))
    static let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7_770_100))

    public static func run(_ fixtures: String, account: UnauthorizedAccount, accounts: OpenAccounts, accountManager: AccountManager<TelegramAccountManagerTypes>, folder: String?, pixelSize: @escaping (String) -> PixelDimensions? = { _ in nil }) {
        guard started != fixtures else { return }
        started = fixtures
        let deadProxy = ProxyServerSettings(host: "127.0.0.1", port: 9, connection: .socks5(username: nil, password: nil))
        let proxy = updateProxySettingsInteractively(accountManager: accountManager, { _ in
            return ProxySettings(enabled: true, servers: [deadProxy], activeServer: deadProxy, useForCalls: false)
        })
        let stress = StressChat.load(fixtures)
        let seed = Signal<Void, NoError> { subscriber in
            OfflineAccountSeed.storeMedia(account: account, fixtures: fixtures, items: items + (stress == nil ? [] : StressChat.extras))
            subscriber.putNext(Void())
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(Queue.concurrentDefaultQueue())
        let firstHoles = account.postbox.seedConfiguration.initializeChatListWithHole
        let populate = account.postbox.transaction { transaction -> Void in
            if let stress {
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: account.testingEnvironment, masterDatacenterId: 2, peerId: selfId, state: nil, invalidatedChannels: []))
                transaction.updatePeersInternal([user(selfId, "Orbit", "Lab")], update: { _, updated in updated })
                populateStickers(transaction: transaction)
                storeReactions(transaction: transaction)
                stress.populate(transaction)
            } else {
                OfflineAccountSeed.populate(transaction: transaction, isTesting: account.testingEnvironment, fixtures: fixtures, folder: folder, pixelSize: pixelSize)
            }
            for (groupId, hole) in [(PeerGroupId.root, firstHoles.topLevel), (Namespaces.PeerGroup.archive, firstHoles.groups)] {
                if let hole { transaction.replaceChatListHole(groupId: groupId, index: hole.index, hole: nil) }
            }
        }
        let switchAccount = accountManager.transaction { transaction -> Void in
            transaction.updateRecord(account.id, { _ in
                return AccountRecord(id: account.id, attributes: [.environment(AccountEnvironmentAttribute(environment: account.testingEnvironment ? .test : .production)), .sortOrder(AccountSortOrderAttribute(order: 1))], temporarySessionId: nil)
            })
            transaction.setCurrentId(account.id)
            transaction.removeAuth()
        }
        disposable.set((proxy |> map { _ in } |> then(.complete() |> delay(1.5, queue: .mainQueue())) |> then(seed) |> then(populate) |> then(switchAccount)).start(completed: {
            NSLog("OfflineAccountSeed: switched to the offline account")
            stress?.start(accounts)
            if ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_ONLINE"] == "1" { disposable.set(stayOnline(accounts).start()) }
        }))
    }

    private static func stayOnline(_ accounts: OpenAccounts) -> Signal<Void, NoError> {
        accounts.states |> mapToSignal { state in
            guard let network = state.primary?.network else { return .complete() }
            return network.connectionStatus |> deliverOnMainQueue |> filter { $0 != .online(proxyAddress: nil) } |> map { _ in Queue.mainQueue().after(0.1) { network.mockConnectionStatus = .online(proxyAddress: nil) } }
        }
    }

    struct Item {
        let id: Int64
        let fixture: String
    }

    static let items: [Item] = [
        Item(id: 9_001, fixture: "photo.jpg"),
        Item(id: 9_002, fixture: "photo.png"),
        Item(id: 9_003, fixture: "video.mp4"),
        Item(id: 9_004, fixture: "animation.mp4"),
        Item(id: 9_005, fixture: "document.pdf"),
        Item(id: 9_006, fixture: "audio.m4a"),
        Item(id: 9_007, fixture: "sticker.tgs"),
        Item(id: 9_104, fixture: "round.mp4")
    ]

    static func resource(_ item: Item) -> LocalFileMediaResource { LocalFileMediaResource(fileId: item.id) }

    private static func storeMedia(account: UnauthorizedAccount, fixtures: String, items: [Item]) {
        for item in items {
            if let data = FileManager.default.contents(atPath: fixtures + "/" + item.fixture) {
                if item.id == 9_007, ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_STRESS"] != nil {
                    let effect = CloudDocumentSizeMediaResource(datacenterId: 2, documentId: 8_810_006, accessHash: 1, sizeSpec: "f", fileReference: nil)
                    account.postbox.mediaBox.storeResourceData(effect.id, data: data, synchronous: true)
                }
                account.postbox.mediaBox.storeResourceData(resource(item).id, data: data, synchronous: true)
            }
        }
    }

    static func user(_ id: PeerId, _ firstName: String, _ lastName: String, storiesHidden: Bool? = nil) -> TelegramUser {
        return TelegramUser(id: id, accessHash: .personal(id.toInt64()), firstName: firstName, lastName: lastName, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: storiesHidden, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    static func file(_ item: Item, mimeType: String, size: Int, attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: item.id), partialReference: nil, resource: resource(item), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: Int64(size), attributes: attributes, alternativeRepresentations: [])
    }

    private static func populate(transaction: Transaction, isTesting: Bool, fixtures: String, folder: String?, pixelSize: (String) -> PixelDimensions?) {
        transaction.updatePeersInternal([user(selfId, "Media", "Lab"), user(friendId, "Alice", "Cooper")], update: { _, updated in updated })
        if ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_TABS"] == "1" {
            var config = AppConfiguration.defaultValue
            config.data = .dictionary(["wallet_available": .bool(true), "news_feed": .string("enabled")])
            transaction.updatePreferencesEntry(key: PreferencesKeys.appConfiguration) { _ in PreferencesEntry(config) }
            let folders = [(2, "People", [ChatListFilterPeerCategories.contacts, .nonContacts]), (3, "Groups", .groups)].map { id, title, kind in
                ChatListFilter.filter(id: Int32(id), title: ChatFolderTitle(text: title, entities: [], enableAnimations: false), emoticon: nil, data: ChatListFilterData(
                    isShared: false, hasSharedLinks: false, categories: kind, excludeMuted: false, excludeRead: false, excludeArchived: true, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil))
            }
            transaction.updatePreferencesEntry(key: PreferencesKeys.chatListFilters) { _ in PreferencesEntry(["filters": [.allChats] + folders]) }
            transaction.updatePreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatListSettings) { _ in PreferencesEntry(ChatListFoldersSettings.defaultValue.with(\.sidebar, true).with(\.interacted, true)) }
        }
        transaction.setState(AuthorizedAccountState(isTestingEnvironment: isTesting, masterDatacenterId: 2, peerId: selfId, state: nil, invalidatedChannels: []))
        transaction.updatePeerChatListInclusion(friendId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        if let folder {
            let downloads = folder + "/lab-downloads"
            try? FileManager.default.createDirectory(atPath: downloads, withIntermediateDirectories: true)
            transaction.updatePreferencesEntry(key: ApplicationSpecificPreferencesKeys.automaticMediaDownloadSettings, { _ in
                return PreferencesEntry(AutomaticMediaDownloadSettings.defaultSettings.with(\.downloadFolder, downloads))
            })
        }

        let now = Int32(Date().timeIntervalSince1970)
        var messages: [StoreMessage] = []
        func add(_ text: String, media: [Media], tags: MessageTags, incoming: Bool, entities: [MessageTextEntity] = []) {
            let id = Int32(messages.count + 1)
            messages.append(StoreMessage(id: MessageId(peerId: friendId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: now - 3600 + id * 60, flags: incoming ? [.Incoming] : [], tags: tags, globalTags: [], localTags: [], forwardInfo: nil, authorId: incoming ? friendId : selfId, text: text, attributes: entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)], media: media))
        }
        func size(_ name: String) -> Int {
            return ((try? FileManager.default.attributesOfItem(atPath: fixtures + "/" + name))?[.size] as? NSNumber)?.intValue ?? 0
        }
        add("Here is everything from the trip", media: [], tags: [], incoming: true)
        for (index, item) in items.enumerated() {
            let path = fixtures + "/" + item.fixture
            let incoming = index % 2 == 0
            switch item.fixture {
            case "photo.jpg", "photo.png":
                let image = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: item.id), representations: [TelegramMediaImageRepresentation(dimensions: pixelSize(path) ?? PixelDimensions(width: 640, height: 360), resource: resource(item), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                add(item.fixture == "photo.jpg" ? "A photo" : "Second photo", media: [image], tags: [.photoOrVideo, .photo], incoming: incoming)
            case "video.mp4":
                add("A short clip", media: [file(item, mimeType: "video/mp4", size: size(item.fixture), attributes: [.Video(duration: 3, size: PixelDimensions(width: 640, height: 360), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil), .FileName(fileName: "clip.mp4")])], tags: [.photoOrVideo, .video], incoming: incoming)
            case "animation.mp4":
                add("", media: [file(item, mimeType: "video/mp4", size: size(item.fixture), attributes: [.Animated, .Video(duration: 2, size: PixelDimensions(width: 400, height: 400), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil), .FileName(fileName: "animation.mp4")])], tags: [.gif], incoming: incoming)
            case "document.pdf":
                add("The report", media: [file(item, mimeType: "application/pdf", size: size(item.fixture), attributes: [.FileName(fileName: "Quarterly Report.pdf")])], tags: [.file], incoming: incoming)
            case "audio.m4a":
                add("", media: [file(item, mimeType: "audio/mp4", size: size(item.fixture), attributes: [.Audio(isVoice: false, duration: 3, title: "Lab Tune", performer: "Media Lab", waveform: nil), .FileName(fileName: "Lab Tune.m4a")])], tags: [.music], incoming: incoming)
            case "sticker.tgs":
                add("", media: [file(item, mimeType: "application/x-tgsticker", size: size(item.fixture), attributes: [.Sticker(displayText: "😀", packReference: nil, maskData: nil), .FileName(fileName: "sticker.tgs")])], tags: [], incoming: incoming)
            default: break
            }
        }
        if ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_MAP"] == "1" {
            add("", media: [TelegramMediaMap(latitude: 37.7749, longitude: -122.4194, heading: nil, accuracyRadius: nil, venue: nil)], tags: [], incoming: true)
            add("", media: [TelegramMediaMap(latitude: 48.8584, longitude: 2.2945, heading: nil, accuracyRadius: nil, venue: MapVenue(title: "Eiffel Tower", address: "Champ de Mars, Paris", provider: nil, id: nil, type: nil))], tags: [], incoming: false)
        }
        add("the album is on example.org/trip with code 4815", media: [], tags: [], incoming: false,
            entities: [MessageTextEntity(range: 0 ..< 9, type: .TextUrl(url: "https://example.org/album")), MessageTextEntity(range: 16 ..< 32, type: .Url), MessageTextEntity(range: 43 ..< 47, type: .Code)])
        let _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        transaction.closeHistoryRange(peerId: friendId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
        if ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_SEARCH"] == "1", let entry = CodableEntry(RecentPeerItem(rating: 0.0)) {
            transaction.addOrMoveToFirstPositionOrderedItemListItem(collectionId: Namespaces.OrderedItemList.RecentlySearchedPeerIds, item: OrderedItemListEntry(id: RecentPeerItemId(friendId).rawValue, contents: entry), removeTailIfCountExceeds: 20)
        }
        if let unread = ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_UNREAD"].flatMap(Int32.init), unread > 0 {
            let last = Int32(messages.count)
            transaction.resetIncomingReadStates([friendId: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: max(0, last - unread), maxOutgoingReadId: last, maxKnownId: last, count: unread, markedUnread: false)]])
        }

        var saved: [StoreMessage] = []
        for message in messages where !message.media.isEmpty && message.media.first is TelegramMediaImage || (message.media.first as? TelegramMediaFile)?.mimeType == "application/pdf" || (message.media.first as? TelegramMediaFile)?.mimeType == "video/mp4" {
            let id = Int32(saved.count + 1)
            saved.append(StoreMessage(id: MessageId(peerId: selfId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: message.timestamp, flags: [], tags: message.tags, globalTags: [], localTags: [], forwardInfo: nil, authorId: selfId, text: message.text, attributes: [], media: message.media))
        }
        if !saved.isEmpty {
            transaction.updatePeerChatListInclusion(selfId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            let _ = transaction.addMessages(saved, location: .UpperHistoryBlock)
            transaction.closeHistoryRange(peerId: selfId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
        }
        populateGroup(transaction: transaction, timestamp: now)
        populateChannel(transaction: transaction, timestamp: now)
        populateStickers(transaction: transaction)
        if ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_MESSAGES"] == "1" {
            populateMessageGroup(transaction: transaction, timestamp: now)
        }
        if ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_STORIES"] == "1" {
            populateStoryChats(transaction: transaction, timestamp: now)
        }
        if let chats = ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_CHATS"].flatMap(Int.init) { populateLongList(chats, transaction: transaction, timestamp: now - 3600) }
    }

    private static func populateLongList(_ count: Int, transaction: Transaction, timestamp: Int32) {
        let words = "The samples are ready and the rig works again, so come over when you have a minute and bring the notes from last week".split(separator: " ")
        let peers = (0 ..< count).map { user(PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_780_000 + Int64($0))), String(words[$0 % 23]).capitalized, "Number \($0)") }
        func line(_ index: Int, from author: PeerId, in chat: PeerId, id: Int, date: Int) -> StoreMessage {
            StoreMessage(id: MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: Int32(id)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: timestamp - Int32(date), flags: author == selfId ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: author, text: words.prefix(3 + index * 7 % 21).joined(separator: " "), attributes: [], media: [])
        }
        transaction.updatePeersInternal(peers, update: { _, updated in updated })
        peers.forEach { transaction.updatePeerChatListInclusion($0.id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil)) }
        defer { peers.forEach { transaction.closeHistoryRange(peerId: $0.id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max) } }
        _ = transaction.addMessages(peers.enumerated().map { line($0, from: $1.id, in: $1.id, id: 1, date: $0 * 60) }, location: .UpperHistoryBlock)
        guard let long = peers.first else { return }
        _ = transaction.addMessages((2 ... 1000).map { line($0, from: $0 % 3 == 0 ? selfId : long.id, in: long.id, id: $0, date: (1000 - $0) * 30) }, location: .UpperHistoryBlock)
    }

    private static let stickerPackId = 8_800_001 as Int64, emojiPackId = 8_800_002 as Int64

    static func stickerFile(_ id: Int64, _ emoji: String, pack: StickerPackReference, premium: Bool = false) -> TelegramMediaFile {
        let effects = premium ? [TelegramMediaFile.VideoThumbnail(dimensions: PixelDimensions(width: 512, height: 512), resource: CloudDocumentSizeMediaResource(datacenterId: 2, documentId: id, accessHash: 1, sizeSpec: "f", fileReference: nil))] : []
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: 9_007), previewRepresentations: [], videoThumbnails: effects, immediateThumbnailData: nil,
                                 mimeType: "application/x-tgsticker", size: 4_096, attributes: [.Sticker(displayText: emoji, packReference: pack, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512)), .FileName(fileName: "sticker.tgs")], alternativeRepresentations: [])
    }

    private static func customEmojiFile(_ id: Int64, _ alt: String, pack: StickerPackReference) -> TelegramMediaFile {
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: 9_007), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                                 mimeType: "application/x-tgsticker", size: 4_096, attributes: [.CustomEmoji(isPremium: false, isSingleColor: false, alt: alt, packReference: pack), .ImageSize(size: PixelDimensions(width: 100, height: 100)), .FileName(fileName: "emoji.tgs")], alternativeRepresentations: [])
    }

    private static func savedGif(_ id: Int64) -> TelegramMediaFile {
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: 9_004), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 4_096,
                                 attributes: [.Animated, .Video(duration: 2, size: PixelDimensions(width: 400, height: 400), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil), .FileName(fileName: "animation.mp4")], alternativeRepresentations: [])
    }

    private static func populateStickers(transaction: Transaction) {
        let stickers = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: stickerPackId), emoji = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudEmojiPacks, id: emojiPackId)
        let stickerPack = StickerPackReference.id(id: stickerPackId, accessHash: 1), emojiPack = StickerPackReference.id(id: emojiPackId, accessHash: 1)
        let faces = ["😀", "🎂", "👍", "🔥", "🎉", "❤️"]
        let files = faces.enumerated().map { stickerFile(8_810_001 + Int64($0.offset), $0.element, pack: stickerPack, premium: $0.offset == faces.count - 1) }
        let emojis = faces.prefix(4).enumerated().map { customEmojiFile(8_820_001 + Int64($0.offset), $0.element, pack: emojiPack) }
        if ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_STRESS"] != nil {
            for emoji in emojis {
                transaction.storeMediaIfNotPresent(media: TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: emoji.fileId.id), partialReference: nil,
                    resource: emoji.resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: emoji.mimeType, size: emoji.size,
                    attributes: emoji.attributes, alternativeRepresentations: []))
            }
        }
        transaction.replaceItemCollectionInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks, itemCollectionInfos: [(stickers, StickerPackCollectionInfo(id: stickers, flags: [], accessHash: 1, title: "Lab Stickers", shortName: "labstickers", thumbnail: nil, thumbnailFileId: files[0].fileId.id, immediateThumbnailData: nil, hash: 1, count: Int32(files.count)))])
        transaction.replaceItemCollectionItems(collectionId: stickers, items: files.enumerated().map { StickerPackItem(index: ItemCollectionItemIndex(index: Int32($0.offset), id: $0.element.fileId.id), file: $0.element, indexKeys: [MemoryBuffer(data: Data(faces[$0.offset].utf8))]) })
        transaction.replaceItemCollectionInfos(namespace: Namespaces.ItemCollection.CloudEmojiPacks, itemCollectionInfos: [(emoji, StickerPackCollectionInfo(id: emoji, flags: [.isEmoji], accessHash: 1, title: "Lab Emoji", shortName: "labemoji", thumbnail: nil, thumbnailFileId: emojis[0].fileId.id, immediateThumbnailData: nil, hash: 1, count: Int32(emojis.count)))])
        transaction.replaceItemCollectionItems(collectionId: emoji, items: emojis.enumerated().map { StickerPackItem(index: ItemCollectionItemIndex(index: Int32($0.offset), id: $0.element.fileId.id), file: $0.element, indexKeys: [MemoryBuffer(data: Data(faces[$0.offset].utf8))]) })
        func recent(_ file: TelegramMediaFile) -> OrderedItemListEntry? { CodableEntry(RecentMediaItem(file)).map { OrderedItemListEntry(id: RecentMediaItemId(file.fileId).rawValue, contents: $0) } }
        transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudRecentStickers, items: files.prefix(3).reversed().compactMap(recent))
        transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudSavedStickers, items: files.prefix(2).enumerated().compactMap { index, file in
            CodableEntry(SavedStickerItem(file: file, stringRepresentations: [faces[index]])).map { OrderedItemListEntry(id: RecentMediaItemId(file.fileId).rawValue, contents: $0) } })
        transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudRecentGifs, items: [8_830_001, 8_830_002].map(savedGif).compactMap(recent))
    }

    static func storeMembers(of id: PeerId, about: String, transaction: Transaction, timestamp: Int32) {
        let members: [GroupParticipant] = [.creator(id: selfId, rank: nil), .admin(id: friendId, invitedBy: selfId, invitedAt: timestamp - 7200, rank: nil),
                                           .member(id: secondFriendId, invitedBy: friendId, invitedAt: timestamp - 3600, rank: nil)]
        transaction.updatePeerCachedData(peerIds: [id]) { _, _ in CachedGroupData().withUpdatedAbout(about).withUpdatedParticipants(CachedGroupParticipants(participants: members, version: 0)) }
    }

    private static func populateGroup(transaction: Transaction, timestamp: Int32) {
        let group = TelegramGroup(id: groupId, title: "Lab Group", photo: [], participantCount: 3, role: .creator(rank: nil), membership: .Member, flags: [],
                                  defaultBannedRights: .init(flags: [], untilDate: .max), migrationReference: nil, creationDate: timestamp - 7200, version: 0)
        transaction.updatePeersInternal([user(secondFriendId, "Bob", "Marley"), group], update: { _, updated in updated })
        transaction.replaceContactPeerIds([friendId, secondFriendId])
        transaction.updatePeerCachedData(peerIds: [friendId]) { _, _ in CachedUserData().withUpdatedAbout("Keeps the rig calibrated") }
        storeMembers(of: groupId, about: "Everybody who works in the lab", transaction: transaction, timestamp: timestamp)
        transaction.updatePeerChatListInclusion(groupId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        let waveform = Data((0 ..< 63).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 11) })
        let voice = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 9_101), partialReference: nil, resource: LocalFileMediaResource(fileId: 9_101),
                                      previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/ogg", size: 4_096,
                                      attributes: [.Audio(isVoice: true, duration: 7, title: nil, performer: nil, waveform: waveform)], alternativeRepresentations: [])
        let document = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 9_102), partialReference: nil, resource: LocalFileMediaResource(fileId: 9_102),
                                         previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/zip", size: 182_000,
                                         attributes: [.FileName(fileName: "Lab Notes.zip")], alternativeRepresentations: [])
        let sticker = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 9_103), partialReference: nil, resource: LocalFileMediaResource(fileId: 9_007),
                                        previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: 4_096,
                                        attributes: [.Sticker(displayText: "🎂", packReference: nil, maskData: nil), .FileName(fileName: "sticker.tgs")], alternativeRepresentations: [])
        let round = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 9_104), partialReference: nil, resource: LocalFileMediaResource(fileId: 9_104),
                                      previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 65_536,
                                      attributes: [.Video(duration: 5, size: PixelDimensions(width: 384, height: 384), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
        let contact = TelegramMediaContact(firstName: "Bob", lastName: "Marley", phoneNumber: "+1 555 0100", peerId: secondFriendId, vCardData: nil)
        let script: [(PeerId, String, Media?, MessageTags)] = [
            (friendId, "Morning! Who's in the lab today?", nil, []),
            (friendId, "I'll bring the samples", nil, []),
            (secondFriendId, "On my way, ten minutes", nil, []),
            (selfId, "Already here", nil, []),
            (selfId, "The new rig works, come and see", nil, []),
            (selfId, "", voice, [.voiceOrInstantVideo]),
            (friendId, "", document, [.file]),
            (secondFriendId, "Nice, see you soon", nil, []),
            (selfId, "", sticker, []),
            (selfId, "", round, [.voiceOrInstantVideo]),
            (selfId, "", contact, [])
        ]
        let reactions = ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [
            MessageReaction(value: .builtin("👍"), count: 3, chosenOrder: nil), MessageReaction(value: .builtin("🔥"), count: 1, chosenOrder: 0)
        ], recentPeers: [], topPeers: [])
        var messages: [StoreMessage] = []
        for (index, line) in script.enumerated() {
            let id = Int32(index + 1)
            messages.append(StoreMessage(id: MessageId(peerId: groupId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                                         threadId: nil, timestamp: timestamp - 1800 + id * 30, flags: line.0 == selfId ? [] : [.Incoming], tags: line.3,
                                         globalTags: [], localTags: [], forwardInfo: nil, authorId: line.0, text: line.1, attributes: line.2 === sticker ? [reactions] : [],
                                         media: line.2.map { [$0] } ?? []))
        }
        let _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        transaction.closeHistoryRange(peerId: groupId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
    }

    static func channel(_ channelId: PeerId, title: String, group: Bool, transaction: Transaction, timestamp: Int32) {
        let channel = TelegramChannel(id: channelId, accessHash: .personal(channelId.toInt64()), title: title, username: nil, photo: [], creationDate: timestamp - 7200, version: 0,
                                      participationStatus: .member, info: group ? .group(TelegramChannelGroupInfo(flags: [])) : .broadcast(TelegramChannelBroadcastInfo(flags: [.hasDiscussionGroup])), flags: group ? [.isForum] : [],
                                      restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
                                      backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                                      subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        transaction.updatePeersInternal([channel], update: { _, updated in updated })
        transaction.updatePeerCachedData(peerIds: [channelId]) { _, _ in
            CachedChannelData().withUpdatedAbout("Results from the lab").withUpdatedParticipantsSummary(.init(memberCount: 1_250, adminCount: nil, bannedCount: nil, kickedCount: nil))
        }
        transaction.updatePeerChatListInclusion(channelId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
    }

    private static func populateChannel(transaction: Transaction, timestamp: Int32) {
        let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_200))
        channel(channelId, title: "Lab Channel", group: false, transaction: transaction, timestamp: timestamp)
        let posts: [(String, Int32)] = [("The rig is calibrated, results tomorrow", 0), ("Results are in: every sample passed", 1_234)]
        let messages = posts.enumerated().map { index, post -> StoreMessage in
            let id = Int32(index + 1)
            let thread = ReplyThreadMessageAttribute(count: post.1, latestUsers: post.1 > 0 ? [friendId, secondFriendId] : [], commentsPeerId: nil,
                                                     maxMessageId: post.1 > 0 ? 40 : nil, maxReadMessageId: post.1 > 0 ? 20 : nil)
            return StoreMessage(id: MessageId(peerId: channelId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                                threadId: nil, timestamp: timestamp - 900 + id * 60, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                                authorId: channelId, text: post.0, attributes: [thread], media: [])
        }
        let _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        transaction.closeHistoryRange(peerId: channelId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
    }

    static func sampleStory(peerId: PeerId, id: Int32, media: Media, text: String, timestamp: Int32, expiration: Int32) -> Stories.StoredItem {
        return .item(Stories.Item(id: id, timestamp: timestamp, expirationTimestamp: expiration, media: media, alternativeMediaList: [], mediaAreas: [], text: text, entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false,
                                  isPublic: false, isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: nil, forwardInfo: nil, music: nil, authorId: peerId, folderIds: nil))
    }

    private static func storyPicture(_ item: Item) -> TelegramMediaImage {
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: item.id), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 640, height: 360), resource: resource(item), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private static func storyFilm(_ item: Item) -> TelegramMediaFile {
        return file(item, mimeType: "video/mp4", size: 311_487, attributes: [.Video(duration: 3, size: PixelDimensions(width: 640, height: 360), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil), .FileName(fileName: item.fixture)])
    }

    private static func populateStoryChats(transaction: Transaction, timestamp: Int32) {
        let names = ["Anna", "Boris", "Clara", "Dmitri", "Elena", "Fyodor", "Galina", "Igor", "Julia", "Kirill", "Lydia", "Maya", "Nina", "Oleg", "Polina", "Roman", "Sofia", "Timur", "Vera", "Yuri"]
        let peers = names.enumerated().map { index, name in
            let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_100 + Int64(index)))
            return user(id, name, "", storiesHidden: index >= 16)
        }
        transaction.updatePeersInternal(peers, update: { _, updated in updated })
        let subscriptions = CodableEntry(Stories.SubscriptionsState(opaqueState: "offline-lab", refreshId: 0, hasMore: false))
        transaction.replaceAllStorySubscriptions(key: .filtered, state: subscriptions, peerIds: peers.prefix(16).map(\.id))
        transaction.replaceAllStorySubscriptions(key: .hidden, state: subscriptions, peerIds: peers.suffix(4).map(\.id))

        var messages: [StoreMessage] = []
        let expiration = timestamp + 86_400
        for (index, peer) in peers.enumerated() {
            let group = peer.storiesHidden == true ? Namespaces.PeerGroup.archive : PeerGroupId.root
            let date = timestamp - Int32(index + 2) * 60
            let stories: [Stories.StoredItem]
            switch index {
            case 0: stories = [sampleStory(peerId: peer.id, id: 1, media: storyPicture(items[0]), text: "A story from the lab", timestamp: date, expiration: expiration),
                               sampleStory(peerId: peer.id, id: 2, media: storyPicture(items[1]), text: "The second story", timestamp: date + 30, expiration: expiration)]
            case 1: stories = [sampleStory(peerId: peer.id, id: 1, media: storyFilm(items[2]), text: "A film from the lab", timestamp: date, expiration: expiration)]
            default: stories = [.placeholder(Stories.Placeholder(id: 1, timestamp: date, expirationTimestamp: expiration, isCloseFriends: false, isLiveItem: false))]
            }
            let entries = stories.compactMap { story in CodableEntry(story).map { StoryItemsTableEntry(value: $0, id: story.id, expirationTimestamp: expiration, isCloseFriends: false, isLiveStream: false) } }
            if entries.count == stories.count, let state = CodableEntry(Stories.PeerState(maxReadId: 0)) {
                transaction.setStoryItems(peerId: peer.id, items: entries)
                transaction.setPeerStoryState(peerId: peer.id, state: StoredStoryPeerState(entry: state, maxSeenId: 0))
            }
            transaction.updatePeerChatListInclusion(peer.id, inclusion: .ifHasMessagesOrOneOf(groupId: group, pinningIndex: nil, minTimestamp: nil))
            messages.append(StoreMessage(id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: date, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peer.id, text: "See you tomorrow", attributes: [], media: []))
            transaction.closeHistoryRange(peerId: peer.id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
        }
        _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
    }
}
#endif
