#if DEBUG
import Cocoa
import Postbox
import TelegramCore
import SwiftSignalKit
import ApiCredentials
import InAppSettings

enum OfflineAccountSeed {
    private static var started = false
    private static let disposable = MetaDisposable()

    static let selfId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_001))
    static let friendId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_002))

    static func runIfRequested(account: UnauthorizedAccount, accountManager: AccountManager<TelegramAccountManagerTypes>) {
        guard !started, ApiEnvironment.isolatedTestProfile != nil, let fixtures = ProcessInfo.processInfo.environment["TG_OFFLINE_SEED"] else {
            return
        }
        started = true
        let deadProxy = ProxyServerSettings(host: "127.0.0.1", port: 9, connection: .socks5(username: nil, password: nil))
        let proxy = updateProxySettingsInteractively(accountManager: accountManager, { _ in
            return ProxySettings(enabled: true, servers: [deadProxy], activeServer: deadProxy, useForCalls: false)
        })
        let seed = Signal<Void, NoError> { subscriber in
            OfflineAccountSeed.storeMedia(account: account, fixtures: fixtures)
            subscriber.putNext(Void())
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(Queue.concurrentDefaultQueue())
        let populate = account.postbox.transaction { transaction -> Void in
            OfflineAccountSeed.populate(transaction: transaction, fixtures: fixtures)
        }
        let switchAccount = accountManager.transaction { transaction -> Void in
            transaction.updateRecord(account.id, { _ in
                return AccountRecord(id: account.id, attributes: [.environment(AccountEnvironmentAttribute(environment: .test)), .sortOrder(AccountSortOrderAttribute(order: 1))], temporarySessionId: nil)
            })
            transaction.setCurrentId(account.id)
            transaction.removeAuth()
        }
        disposable.set((proxy |> map { _ in } |> then(.complete() |> delay(1.5, queue: .mainQueue())) |> then(seed) |> then(populate) |> then(switchAccount)).start(completed: {
            NSLog("OfflineAccountSeed: switched to the offline account")
        }))
    }

    private struct Item {
        let id: Int64
        let fixture: String
    }

    private static let items: [Item] = [
        Item(id: 9_001, fixture: "photo.jpg"),
        Item(id: 9_002, fixture: "photo.png"),
        Item(id: 9_003, fixture: "video.mp4"),
        Item(id: 9_004, fixture: "animation.mp4"),
        Item(id: 9_005, fixture: "document.pdf"),
        Item(id: 9_006, fixture: "audio.m4a"),
        Item(id: 9_007, fixture: "sticker.tgs")
    ]

    private static func resource(_ item: Item) -> LocalFileMediaResource {
        return LocalFileMediaResource(fileId: item.id)
    }

    private static func storeMedia(account: UnauthorizedAccount, fixtures: String) {
        for item in items {
            if let data = FileManager.default.contents(atPath: fixtures + "/" + item.fixture) {
                account.postbox.mediaBox.storeResourceData(resource(item).id, data: data, synchronous: true)
            }
        }
    }

    private static func pixelSize(_ path: String) -> PixelDimensions {
        if let image = NSImage(contentsOfFile: path), let rep = image.representations.first {
            return PixelDimensions(width: Int32(rep.pixelsWide), height: Int32(rep.pixelsHigh))
        }
        return PixelDimensions(width: 640, height: 360)
    }

    private static func user(_ id: PeerId, _ firstName: String, _ lastName: String, storiesHidden: Bool? = nil) -> TelegramUser {
        return TelegramUser(id: id, accessHash: nil, firstName: firstName, lastName: lastName, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: storiesHidden, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private static func file(_ item: Item, mimeType: String, size: Int, attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: item.id), partialReference: nil, resource: resource(item), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: Int64(size), attributes: attributes, alternativeRepresentations: [])
    }

    private static func populate(transaction: Transaction, fixtures: String) {
        transaction.updatePeersInternal([user(selfId, "Media", "Lab"), user(friendId, "Alice", "Cooper")], update: { _, updated in
            return updated
        })
        transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: selfId, state: nil, invalidatedChannels: []))
        transaction.updatePeerChatListInclusion(friendId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        if let container = ApiEnvironment.containerURL?.path {
            let downloads = container + "/lab-downloads"
            try? FileManager.default.createDirectory(atPath: downloads, withIntermediateDirectories: true)
            transaction.updatePreferencesEntry(key: ApplicationSpecificPreferencesKeys.automaticMediaDownloadSettings, { _ in
                return PreferencesEntry(AutomaticMediaDownloadSettings.defaultSettings.withUpdatedDownloadFolder(downloads))
            })
        }

        let now = Int32(Date().timeIntervalSince1970)
        var messages: [StoreMessage] = []
        func add(_ text: String, media: [Media], tags: MessageTags, incoming: Bool) {
            let id = Int32(messages.count + 1)
            messages.append(StoreMessage(id: MessageId(peerId: friendId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: now - 3600 + id * 60, flags: incoming ? [.Incoming] : [], tags: tags, globalTags: [], localTags: [], forwardInfo: nil, authorId: incoming ? friendId : selfId, text: text, attributes: [], media: media))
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
                let image = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: item.id), representations: [TelegramMediaImageRepresentation(dimensions: pixelSize(path), resource: resource(item), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                add(item.fixture == "photo.jpg" ? "A photo" : "", media: [image], tags: [.photoOrVideo, .photo], incoming: incoming)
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
            default:
                break
            }
        }
        add("That's all", media: [], tags: [], incoming: false)
        let _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        transaction.removeHole(peerId: friendId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)

        var saved: [StoreMessage] = []
        for message in messages where !message.media.isEmpty && message.media.first is TelegramMediaImage || (message.media.first as? TelegramMediaFile)?.mimeType == "application/pdf" || (message.media.first as? TelegramMediaFile)?.mimeType == "video/mp4" {
            let id = Int32(saved.count + 1)
            saved.append(StoreMessage(id: MessageId(peerId: selfId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: message.timestamp, flags: [], tags: message.tags, globalTags: [], localTags: [], forwardInfo: nil, authorId: selfId, text: message.text, attributes: [], media: message.media))
        }
        if !saved.isEmpty {
            transaction.updatePeerChatListInclusion(selfId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            let _ = transaction.addMessages(saved, location: .UpperHistoryBlock)
            transaction.removeHole(peerId: selfId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
        }
        for hole in transaction.allChatListHoles(groupId: .root) {
            transaction.replaceChatListHole(groupId: .root, index: hole.index, hole: nil)
        }
        if ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_STORIES"] == "1" {
            populateStoryChats(transaction: transaction, timestamp: now)
        }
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
            let story = Stories.StoredItem.placeholder(Stories.Placeholder(id: 1, timestamp: date, expirationTimestamp: expiration, isCloseFriends: false, isLiveItem: false))
            if let value = CodableEntry(story), let state = CodableEntry(Stories.PeerState(maxReadId: 0)) {
                transaction.setStoryItems(peerId: peer.id, items: [StoryItemsTableEntry(value: value, id: story.id, expirationTimestamp: expiration, isCloseFriends: false, isLiveStream: false)])
                transaction.setPeerStoryState(peerId: peer.id, state: StoredStoryPeerState(entry: state, maxSeenId: 0))
            }
            transaction.updatePeerChatListInclusion(peer.id, inclusion: .ifHasMessagesOrOneOf(groupId: group, pinningIndex: nil, minTimestamp: nil))
            messages.append(StoreMessage(id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: date, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peer.id, text: "See you tomorrow", attributes: [], media: []))
            transaction.removeHole(peerId: peer.id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
        }
        _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        for hole in transaction.allChatListHoles(groupId: Namespaces.PeerGroup.archive) {
            transaction.replaceChatListHole(groupId: Namespaces.PeerGroup.archive, index: hole.index, hole: nil)
        }
    }
}
#endif
