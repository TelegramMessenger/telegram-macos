#if DEBUG || SAMPLE_ACCOUNT
import Foundation
import InAppSettings
import SwiftSignalKit
import TelegramContext
@_spi(Testing) import TelegramCore

public enum OfflineAccountSeed {
    private static var started: String?
    private static let disposable = MetaDisposable()

    static let selfId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_770_001))
    static let friendId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_770_002))
    static let secondFriendId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_770_003))
    static let groupId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(7_770_100))

    public static func run(_ fixtures: String, account: UnauthorizedAccount, accounts: OpenAccounts, accountManager: AccountManager<TelegramAccountManagerTypes>, folder: String?, pixelSize: @escaping (String) -> PixelDimensions? = { _ in nil }) {
        guard started != fixtures else { return }
        started = fixtures
        let deadProxy = ProxyServerSettings(host: "127.0.0.1", port: 9, connection: .socks5(username: nil, password: nil))
        let proxy = updateProxySettingsInteractively(accountManager: accountManager) { _ in ProxySettings(enabled: true, servers: [deadProxy], activeServer: deadProxy, useForCalls: false) }
        let stress = StressChat.load(fixtures)
        let engine = TelegramEngineUnauthorized(account: account)
        let seed = Signal<Void, NoError>.single(()) |> map {
            OfflineAccountSeed.storeMedia(engine: engine, fixtures: fixtures, items: items + (stress.map { StressChat.extras + $0.photos } ?? faces))
        } |> runOn(Queue.concurrentDefaultQueue())
        let populate: Signal<Void, NoError> = engine.debugSeedOfflineAccount { transaction, firstHoles in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: account.testingEnvironment, masterDatacenterId: 2, peerId: selfId, state: nil, invalidatedChannels: []))
            populateStickers(transaction: transaction, samples: stress?.stickerSamples ?? [])
            if let stress {
                transaction.updatePeersInternal([user(selfId, "Orbit", "Lab")], update: { _, updated in updated })
                storeReactions(transaction: transaction)
                stress.populate(transaction)
            } else {
                OfflineAccountSeed.populate(transaction: transaction, fixtures: fixtures, folder: folder, pixelSize: pixelSize)
            }
            for (groupId, hole) in [(EnginePeerGroupId.root, firstHoles.topLevel), (Namespaces.PeerGroup.archive, firstHoles.groups)] {
                if let hole { transaction.replaceChatListHole(groupId: groupId, index: hole.index, hole: nil) }
            }
        } |> map { _ in }
        let switchAccount = accountManager.transaction { transaction -> Void in
            transaction.updateRecord(account.id) { _ in AccountRecord(id: account.id, attributes: [.environment(AccountEnvironmentAttribute(environment: account.testingEnvironment ? .test : .production)), .sortOrder(AccountSortOrderAttribute(order: 1))], temporarySessionId: nil) }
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
        let id: Int64, fixture: String
        var stickerMime: String { fixture.hasSuffix(".webm") ? "video/webm" : fixture.hasSuffix(".webp") ? "image/webp" : "application/x-tgsticker" }
    }

    static let voiceItem = Item(id: 9_101, fixture: "voice.ogg")
    static let documentItem = Item(id: 9_102, fixture: "readings.csv")
    static let waveform = Data((0 ..< 63).map { UInt8(truncatingIfNeeded: $0 * 37 + 11) })
    private static let faces = ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_PHONE"] == "1" ? StressChat.extras.filter { $0.fixture.hasPrefix("face") } : []
    static let items = ["photo.jpg", "photo.png", "video.mp4", "animation.mp4", "document.pdf", "audio.m4a", "sticker.tgs"].enumerated().map {
        Item(id: 9_001 + Int64($0.offset), fixture: $0.element)
    } + [Item(id: 9_104, fixture: "round.mp4")]

    static func resource(_ item: Item, bytes: Int? = nil) -> LocalFileMediaResource { LocalFileMediaResource(fileId: item.id, size: bytes.map(Int64.init)) }

    private static func storeMedia(engine: TelegramEngineUnauthorized, fixtures: String, items: [Item]) {
        for item in items {
            if let data = FileManager.default.contents(atPath: fixtures + "/" + item.fixture) {
                if item.id == 9_007, ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_STRESS"] != nil {
                    let effect = CloudDocumentSizeMediaResource(datacenterId: 2, documentId: 8_810_006, accessHash: 1, sizeSpec: "f", fileReference: nil)
                    engine.resources.storeResourceData(id: EngineMediaResource.Id(effect.id), data: data, synchronous: true)
                }
                engine.resources.storeResourceData(id: EngineMediaResource.Id(resource(item).id), data: data, synchronous: true)
            }
        }
    }

    static func user(_ id: EnginePeer.Id, _ firstName: String, _ lastName: String, storiesHidden: Bool? = nil) -> TelegramUser {
        return TelegramUser(id: id, accessHash: .personal(id.toInt64()), firstName: firstName, lastName: lastName, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: storiesHidden, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    static func file(_ item: Item, id: Int64? = nil, mimeType: String, size: Int,
                     effects: [TelegramMediaFile.VideoThumbnail] = [], attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        return TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id ?? item.id), partialReference: nil, resource: resource(item),
                                 previewRepresentations: [], videoThumbnails: effects, immediateThumbnailData: nil,
                                 mimeType: mimeType, size: Int64(size), attributes: attributes, alternativeRepresentations: [])
    }

    private static func populate(transaction: EngineTestTransaction, fixtures: String, folder: String?, pixelSize: (String) -> PixelDimensions?) {
        transaction.updatePeersInternal([user(selfId, "Media", "Lab"), user(friendId, "Alice", "Cooper")], update: { _, updated in updated })
        if ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_TABS"] == "1" {
            var config = AppConfiguration.defaultValue
            config.data = .dictionary(["wallet_available": .bool(true), "news_feed": .string("enabled")])
            transaction.updatePreferencesEntry(key: PreferencesKeys.appConfiguration) { _ in EnginePreferencesEntry(config) }
            let folders = [(2, "People", [ChatListFilterPeerCategories.contacts, .nonContacts]), (3, "Groups", .groups)].map { id, title, kind in
                ChatListFilter.filter(id: Int32(id), title: ChatFolderTitle(text: title, entities: [], enableAnimations: false), emoticon: nil, data: ChatListFilterData(
                    isShared: false, hasSharedLinks: false, categories: kind, excludeMuted: false, excludeRead: false, excludeArchived: true, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil))
            }
            transaction.updatePreferencesEntry(key: PreferencesKeys.chatListFilters) { _ in EnginePreferencesEntry(["filters": [.allChats] + folders]) }
            transaction.updatePreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatListSettings) { _ in EnginePreferencesEntry(ChatListFoldersSettings.defaultValue.with(\.sidebar, true).with(\.interacted, true)) }
        }
        transaction.updatePeerChatListInclusion(friendId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        if let folder {
            let downloads = folder + "/lab-downloads"
            try? FileManager.default.createDirectory(atPath: downloads, withIntermediateDirectories: true)
            transaction.updatePreferencesEntry(key: ApplicationSpecificPreferencesKeys.automaticMediaDownloadSettings) { _ in
                EnginePreferencesEntry(AutomaticMediaDownloadSettings.defaultSettings.with(\.downloadFolder, downloads)) }
        }

        let now = Int32(Date().timeIntervalSince1970)
        var messages: [EngineTestStoreMessage] = []
        func add(_ text: String, media: [EngineRawMedia], tags: EngineMessage.Tags, incoming: Bool, entities: [MessageTextEntity] = []) {
            let id = Int32(messages.count + 1)
            messages.append(EngineTestStoreMessage(id: EngineMessage.Id(peerId: friendId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: now - 3600 + id * 60, flags: incoming ? [.Incoming] : [], tags: tags, globalTags: [], localTags: [], forwardInfo: nil, authorId: incoming ? friendId : selfId, text: text, attributes: entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)], media: media))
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
                let image = picture(item, size: pixelSize(path) ?? PixelDimensions(width: 640, height: 360))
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
        if ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_SEARCH"] == "1", let entry = EngineCodableEntry(RecentPeerItem(rating: 0.0)) {
            transaction.addOrMoveToFirstPositionOrderedItemListItem(collectionId: Namespaces.OrderedItemList.RecentlySearchedPeerIds, item: EngineOrderedItemListEntry(id: RecentPeerItemId(friendId).rawValue, contents: entry), removeTailIfCountExceeds: 20)
        }
        if let unread = ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_UNREAD"].flatMap(Int32.init), unread > 0 {
            let last = Int32(messages.count)
            transaction.resetIncomingReadStates([friendId: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: max(0, last - unread), maxOutgoingReadId: last, maxKnownId: last, count: unread, markedUnread: false)]])
        }

        var saved: [EngineTestStoreMessage] = []
        for message in messages where !message.media.isEmpty && message.media.first is TelegramMediaImage || (message.media.first as? TelegramMediaFile)?.mimeType == "application/pdf" || (message.media.first as? TelegramMediaFile)?.mimeType == "video/mp4" {
            let id = Int32(saved.count + 1)
            saved.append(EngineTestStoreMessage(id: EngineMessage.Id(peerId: selfId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: message.timestamp, flags: [], tags: message.tags, globalTags: [], localTags: [], forwardInfo: nil, authorId: selfId, text: message.text, attributes: [], media: message.media))
        }
        if !saved.isEmpty {
            transaction.updatePeerChatListInclusion(selfId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            let _ = transaction.addMessages(saved, location: .UpperHistoryBlock)
            transaction.closeHistoryRange(peerId: selfId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
        }
        populateGroup(transaction: transaction, timestamp: now)
        populateChannel(transaction: transaction, timestamp: now)
        let environment = ProcessInfo.processInfo.environment
        if environment["TG_OFFLINE_SEED_MESSAGES"] == "1" { populateMessageGroup(transaction: transaction, timestamp: now) }
        if environment["TG_OFFLINE_SEED_STORIES"] == "1" { populateStoryChats(transaction: transaction, timestamp: now) }
        if let chats = environment["TG_OFFLINE_SEED_CHATS"].flatMap(Int.init) { populateLongList(chats, transaction: transaction, timestamp: faces.isEmpty ? now - 3600 : now, samples: faces.isEmpty ? [] : messages.flatMap(\.media)) }
    }

    private static func populateLongList(_ count: Int, transaction: EngineTestTransaction, timestamp: Int32, samples: [EngineRawMedia]) {
        let words = "The samples are ready and the rig works again, so come over when you have a minute and bring the notes from last week".split(separator: " ")
        var peers = (0 ..< count).map { user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_780_000 + Int64($0))), String(words[$0 % 23]).capitalized, "Number \($0)") }
        for i in peers.indices where !faces.isEmpty {
            var peer = peers[i].withUpdatedPhoto([representation(faces[i % faces.count], size: PixelDimensions(width: 160, height: 160))])
            if i % 3 == 0 { peer = peer.withUpdatedFlags([.isPremium]) }
            if i % 6 == 0 { peer = peer.withUpdatedEmojiStatus(PeerEmojiStatus(content: .emoji(fileId: 8_820_001), expirationDate: nil)) }
            if i % 4 == 1 { transaction.updatePeerPresencesInternal(presences: [peer.id: TelegramUserPresence(status: .present(until: timestamp + 7200), lastActivity: timestamp)], merge: { _, new in new }) }
            peers[i] = peer
        }
        func line(_ index: Int, from author: EnginePeer.Id, in chat: EnginePeer.Id, id: Int, date: Int) -> EngineTestStoreMessage {
            let spoiler = !faces.isEmpty && id == 1000
            let media: [EngineRawMedia] = spoiler ? [picture(items[0])] : samples.indices.contains(999 - id) ? [samples[999 - id]] : []
            return EngineTestStoreMessage(id: EngineMessage.Id(peerId: chat, namespace: Namespaces.Message.Cloud, id: Int32(id)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: timestamp - Int32(date), flags: author == selfId ? [] : [.Incoming], tags: spoiler ? [.photoOrVideo, .photo] : [], globalTags: [], localTags: [], forwardInfo: nil, authorId: author, text: media.isEmpty ? words.prefix(3 + index * 7 % 21).joined(separator: " ") : "", attributes: spoiler ? [MediaSpoilerMessageAttribute()] : [], media: media)
        }
        transaction.updatePeersInternal(peers, update: { _, updated in updated })
        peers.forEach { transaction.updatePeerChatListInclusion($0.id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil)) }
        defer { peers.forEach { transaction.closeHistoryRange(peerId: $0.id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max) } }
        _ = transaction.addMessages(peers.enumerated().map { line($0, from: $1.id, in: $1.id, id: 1, date: $0 * 60) }, location: .UpperHistoryBlock)
        guard let long = peers.first else { return }
        _ = transaction.addMessages((2 ... 1000).map { line($0, from: $0 % 3 == 0 ? selfId : long.id, in: long.id, id: $0, date: (1000 - $0) * 30) }, location: .UpperHistoryBlock)
    }

    private static let stickerPackId = 8_800_001 as Int64, emojiPackId = 8_800_002 as Int64

    static func stickerFile(_ id: Int64, _ emoji: String, pack: StickerPackReference, premium: Bool = false, item: Item = items[6]) -> TelegramMediaFile {
        let effects = premium ? [TelegramMediaFile.VideoThumbnail(dimensions: PixelDimensions(width: 512, height: 512), resource: CloudDocumentSizeMediaResource(datacenterId: 2, documentId: id, accessHash: 1, sizeSpec: "f", fileReference: nil))] : []
        return file(item, id: id, mimeType: item.stickerMime, size: 4_096, effects: effects,
                    attributes: [.Sticker(displayText: emoji, packReference: pack, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512)), .FileName(fileName: item.fixture)])
    }

    private static func customEmojiFile(_ id: Int64, _ alt: String, pack: StickerPackReference, item: Item) -> TelegramMediaFile {
        file(item, id: id, mimeType: item.stickerMime, size: 4_096,
                    attributes: [.CustomEmoji(isPremium: false, isSingleColor: false, alt: alt, packReference: pack), .ImageSize(size: PixelDimensions(width: 100, height: 100)), .FileName(fileName: item.fixture.replacingOccurrences(of: "sticker", with: "emoji"))])
    }

    private static func savedGif(_ id: Int64) -> TelegramMediaFile {
        return file(items[3], id: id, mimeType: "video/mp4", size: 4_096,
                    attributes: [.Animated, .Video(duration: 2, size: PixelDimensions(width: 400, height: 400), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil), .FileName(fileName: "animation.mp4")])
    }

    private static func populateStickers(transaction: EngineTestTransaction, samples: [Item]) {
        let stickers = EngineItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: stickerPackId), emoji = EngineItemCollectionId(namespace: Namespaces.ItemCollection.CloudEmojiPacks, id: emojiPackId)
        let stickerPack = StickerPackReference.id(id: stickerPackId, accessHash: 1), emojiPack = StickerPackReference.id(id: emojiPackId, accessHash: 1)
        let faces = ["😀", "🎂", "👍", "🔥", "🎉", "❤️"] + Array(repeating: "😀", count: max(0, min(samples.count, 120) - 6))
        func sample(_ index: Int) -> Item { samples.indices.contains(index) ? samples[index] : items[6] }
        let files = faces.enumerated().map { stickerFile(8_810_001 + Int64($0.offset), $0.element, pack: stickerPack, premium: $0.offset == faces.count - 1, item: sample($0.offset)) }
        let emojis = faces.prefix(4).enumerated().map { customEmojiFile(8_820_001 + Int64($0.offset), $0.element, pack: emojiPack, item: sample($0.offset)) }
        if !Self.faces.isEmpty || ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_STRESS"] != nil {
            for emoji in emojis {
                transaction.storeMediaIfNotPresent(media: TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: emoji.fileId.id), partialReference: nil,
                    resource: emoji.resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: emoji.mimeType, size: emoji.size,
                    attributes: emoji.attributes, alternativeRepresentations: []))
            }
        }
        transaction.replaceItemCollectionInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks, itemCollectionInfos: [(stickers, StickerPackCollectionInfo(id: stickers, flags: [], accessHash: 1, title: "Lab Stickers", shortName: "labstickers", thumbnail: nil, thumbnailFileId: files[0].fileId.id, immediateThumbnailData: nil, hash: 1, count: Int32(files.count)))])
        transaction.replaceItemCollectionItems(collectionId: stickers, items: files.enumerated().map { StickerPackItem(index: EngineItemCollectionItemIndex(index: Int32($0.offset), id: $0.element.fileId.id), file: $0.element, indexKeys: [EngineMemoryBuffer(data: Data(faces[$0.offset].utf8))]) })
        transaction.replaceItemCollectionInfos(namespace: Namespaces.ItemCollection.CloudEmojiPacks, itemCollectionInfos: [(emoji, StickerPackCollectionInfo(id: emoji, flags: [.isEmoji], accessHash: 1, title: "Lab Emoji", shortName: "labemoji", thumbnail: nil, thumbnailFileId: emojis[0].fileId.id, immediateThumbnailData: nil, hash: 1, count: Int32(emojis.count)))])
        transaction.replaceItemCollectionItems(collectionId: emoji, items: emojis.enumerated().map { StickerPackItem(index: EngineItemCollectionItemIndex(index: Int32($0.offset), id: $0.element.fileId.id), file: $0.element, indexKeys: [EngineMemoryBuffer(data: Data(faces[$0.offset].utf8))]) })
        func recent(_ file: TelegramMediaFile) -> EngineOrderedItemListEntry? { EngineCodableEntry(RecentMediaItem(file)).map { EngineOrderedItemListEntry(id: RecentMediaItemId(file.fileId).rawValue, contents: $0) } }
        transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudRecentStickers, items: files.prefix(3).reversed().compactMap(recent))
        transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudSavedStickers, items: files.prefix(2).enumerated().compactMap { index, file in
            EngineCodableEntry(SavedStickerItem(file: file, stringRepresentations: [faces[index]])).map { EngineOrderedItemListEntry(id: RecentMediaItemId(file.fileId).rawValue, contents: $0) } })
        transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudRecentGifs, items: [8_830_001, 8_830_002].map(savedGif).compactMap(recent))
    }

    static func group(_ id: EnginePeer.Id, title: String, about: String, created: Int32, transaction: EngineTestTransaction, timestamp: Int32) {
        let group = TelegramGroup(id: id, title: title, photo: [], participantCount: 3, role: .creator(rank: nil), membership: .Member, flags: [],
                                  defaultBannedRights: .init(flags: [], untilDate: .max), migrationReference: nil, creationDate: created, version: 0)
        transaction.updatePeersInternal([group], update: { _, updated in updated })
        transaction.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        let members: [GroupParticipant] = [.creator(id: selfId, rank: nil), .admin(id: friendId, invitedBy: selfId, invitedAt: timestamp - 7200, rank: nil),
                                           .member(id: secondFriendId, invitedBy: friendId, invitedAt: timestamp - 3600, rank: nil)]
        transaction.updatePeerCachedData(peerIds: [id]) { _, _ in CachedGroupData().withUpdatedAbout(about).withUpdatedParticipants(CachedGroupParticipants(participants: members, version: 0)) }
    }

    private static func populateGroup(transaction: EngineTestTransaction, timestamp: Int32) {
        transaction.updatePeersInternal([user(secondFriendId, "Bob", "Marley")], update: { _, updated in updated })
        group(groupId, title: "Lab Group", about: "Everybody who works in the lab", created: timestamp - 7200, transaction: transaction, timestamp: timestamp)
        transaction.replaceContactPeerIds([friendId, secondFriendId])
        transaction.updatePeerCachedData(peerIds: [friendId]) { _, _ in CachedUserData().withUpdatedAbout("Keeps the rig calibrated") }
        let voice = file(voiceItem, mimeType: "audio/ogg", size: 4_096,
                            attributes: [.Audio(isVoice: true, duration: 7, title: nil, performer: nil, waveform: waveform)])
        let document = file(documentItem, mimeType: "application/zip", size: 182_000,
                            attributes: [.FileName(fileName: "Lab Notes.zip")])
        let sticker = file(items[6], id: 9_103, mimeType: "application/x-tgsticker", size: 4_096,
                            attributes: [.Sticker(displayText: "🎂", packReference: nil, maskData: nil), .FileName(fileName: "sticker.tgs")])
        let round = file(items[7], mimeType: "video/mp4", size: 65_536,
                            attributes: [.Video(duration: 5, size: PixelDimensions(width: 384, height: 384), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        let contact = TelegramMediaContact(firstName: "Bob", lastName: "Marley", phoneNumber: "+1 555 0100", peerId: secondFriendId, vCardData: nil)
        let script: [(EnginePeer.Id, String, EngineRawMedia?, EngineMessage.Tags)] = [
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
        var messages: [EngineTestStoreMessage] = []
        for (index, line) in script.enumerated() {
            let id = Int32(index + 1)
            messages.append(EngineTestStoreMessage(id: EngineMessage.Id(peerId: groupId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                                         threadId: nil, timestamp: timestamp - 1800 + id * 30, flags: line.0 == selfId ? [] : [.Incoming], tags: line.3,
                                         globalTags: [], localTags: [], forwardInfo: nil, authorId: line.0, text: line.1, attributes: line.2 === sticker ? [reactions] : [],
                                         media: line.2.map { [$0] } ?? []))
        }
        let _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        transaction.closeHistoryRange(peerId: groupId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
    }

    static func channel(_ channelId: EnginePeer.Id, title: String, group: Bool, transaction: EngineTestTransaction, timestamp: Int32) {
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

    private static func populateChannel(transaction: EngineTestTransaction, timestamp: Int32) {
        let channelId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(7_770_200))
        channel(channelId, title: "Lab Channel", group: false, transaction: transaction, timestamp: timestamp)
        let posts: [(String, Int32)] = [("The rig is calibrated, results tomorrow", 0), ("Results are in: every sample passed", 1_234)]
        let messages = posts.enumerated().map { index, post -> EngineTestStoreMessage in
            let id = Int32(index + 1)
            let thread = ReplyThreadMessageAttribute(count: post.1, latestUsers: post.1 > 0 ? [friendId, secondFriendId] : [], commentsPeerId: nil,
                                                     maxMessageId: post.1 > 0 ? 40 : nil, maxReadMessageId: post.1 > 0 ? 20 : nil)
            return EngineTestStoreMessage(id: EngineMessage.Id(peerId: channelId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                                threadId: nil, timestamp: timestamp - 900 + id * 60, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                                authorId: channelId, text: post.0, attributes: [thread], media: [])
        }
        let _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        transaction.closeHistoryRange(peerId: channelId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
    }

    static func sampleStory(peerId: EnginePeer.Id, id: Int32, media: EngineRawMedia, text: String, timestamp: Int32, expiration: Int32) -> Stories.StoredItem {
        return .item(Stories.Item(id: id, timestamp: timestamp, expirationTimestamp: expiration, media: media, alternativeMediaList: [], mediaAreas: [], text: text, entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false,
                                  isPublic: false, isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: nil, paid: nil, myPaidReactionCount: 0, myPaidReactionPrivacy: nil, forwardInfo: nil, music: nil, authorId: peerId, folderIds: nil))
    }

    static func representation(_ item: Item, size: PixelDimensions = PixelDimensions(width: 640, height: 360), bytes: Int? = nil, video: Bool = false) -> TelegramMediaImageRepresentation {
        TelegramMediaImageRepresentation(dimensions: size, resource: resource(item, bytes: bytes), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: video, isPersonal: false)
    }

    static func picture(_ item: Item, id: Int64? = nil, size: PixelDimensions = PixelDimensions(width: 640, height: 360), bytes: Int? = nil, video: TelegramMediaFile? = nil) -> TelegramMediaImage {
        TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: id ?? item.id), representations: [representation(item, size: size, bytes: bytes)],
                           immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [], video: video)
    }

    private static func storyFilm(_ item: Item) -> TelegramMediaFile {
        return file(item, mimeType: "video/mp4", size: 311_487, attributes: [.Video(duration: 3, size: PixelDimensions(width: 640, height: 360), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil), .FileName(fileName: item.fixture)])
    }

    private static func populateStoryChats(transaction: EngineTestTransaction, timestamp: Int32) {
        let names = ["Anna", "Boris", "Clara", "Dmitri", "Elena", "Fyodor", "Galina", "Igor", "Julia", "Kirill", "Lydia", "Maya", "Nina", "Oleg", "Polina", "Roman", "Sofia", "Timur", "Vera", "Yuri"]
        let peers = names.enumerated().map { index, name in
            let id = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_770_100 + Int64(index)))
            return user(id, name, "", storiesHidden: index >= 16)
        }
        transaction.updatePeersInternal(peers, update: { _, updated in updated })
        let subscriptions = EngineCodableEntry(Stories.SubscriptionsState(opaqueState: "offline-lab", refreshId: 0, hasMore: false))
        transaction.replaceAllStorySubscriptions(key: .filtered, state: subscriptions, peerIds: peers.prefix(16).map(\.id))
        transaction.replaceAllStorySubscriptions(key: .hidden, state: subscriptions, peerIds: peers.suffix(4).map(\.id))

        var messages: [EngineTestStoreMessage] = []
        let expiration = timestamp + 86_400
        for (index, peer) in peers.enumerated() {
            let group = peer.storiesHidden == true ? Namespaces.PeerGroup.archive : EnginePeerGroupId.root
            let date = timestamp - Int32(index + 2) * 60
            let stories: [Stories.StoredItem]
            switch index {
            case 0: stories = [sampleStory(peerId: peer.id, id: 1, media: picture(items[0]), text: "A story from the lab", timestamp: date, expiration: expiration),
                               sampleStory(peerId: peer.id, id: 2, media: picture(items[1]), text: "The second story", timestamp: date + 30, expiration: expiration)]
            case 1: stories = [sampleStory(peerId: peer.id, id: 1, media: storyFilm(items[2]), text: "A film from the lab", timestamp: date, expiration: expiration)]
            default: stories = [.placeholder(Stories.Placeholder(id: 1, timestamp: date, expirationTimestamp: expiration, isCloseFriends: false, isLiveItem: false))]
            }
            let entries = stories.compactMap { story in EngineCodableEntry(story).map { EngineStoredStoryEntry(value: $0, id: story.id, expirationTimestamp: expiration, isCloseFriends: false, isLiveStream: false) } }
            if entries.count == stories.count, let state = EngineCodableEntry(Stories.PeerState(maxReadId: 0)) {
                transaction.setStoryItems(peerId: peer.id, items: entries)
                transaction.setPeerStoryState(peerId: peer.id, state: EngineStoredStoryPeerState(entry: state, maxSeenId: 0))
            }
            transaction.updatePeerChatListInclusion(peer.id, inclusion: .ifHasMessagesOrOneOf(groupId: group, pinningIndex: nil, minTimestamp: nil))
            messages.append(EngineTestStoreMessage(id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: date, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peer.id, text: "See you tomorrow", attributes: [], media: []))
            transaction.closeHistoryRange(peerId: peer.id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
        }
        _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
    }
}
#endif
