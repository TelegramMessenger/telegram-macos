#if DEBUG || SAMPLE_ACCOUNT
import Foundation
import SwiftSignalKit
import TelegramContext
@_spi(Testing) import TelegramCore

extension OfflineAccountSeed {
    public static func stressPlaying(_ id: EngineMessage.Id) -> Bool {
        StressChat.current?.peers.contains(id.peerId) == true
    }

    public static func startStressVoice(_ id: EngineMessage.Id) -> Bool {
        guard let chat = StressChat.current, chat.peers.contains(id.peerId) else { return false }
        return !chat.voiceStarted.swap(true)
    }

    public static func stressActivities(_ peerId: EnginePeer.Id) -> Signal<[(EnginePeer.Id, PeerInputActivity)], NoError>? {
        guard let chat = StressChat.current, peerId == chat.peers[0], chat.rate > 0 else { return nil }
        return chat.clock.get() |> map { $0 / chat.rate } |> distinctUntilChanged |> map { step in
            let actions: [PeerInputActivity] = [.typingText, .recordingVoice, .uploadingPhoto(progress: 45), .recordingInstantVideo, .uploadingVideo(progress: 60)]
            return [(chat.authors[step % chat.authors.count], actions[step % actions.count])]
        }
    }

    public static func stressCancel(_ id: EngineMessage.Id, cancelled: Bool) -> Bool {
        guard let chat = StressChat.current, chat.peers.contains(id.peerId), id.id > 0 else { return false }
        if cancelled { chat.cancelled.insert(id) } else { chat.cancelled.remove(id) }
        chat.cancellations.set(chat.cancelled)
        return true
    }

    public static func stressTransfer(_ id: EngineMessage.Id) -> Signal<EngineMediaResourceStatus, NoError>? {
        guard let chat = StressChat.current, chat.peers.contains(id.peerId), id.id > 0 else { return nil }
        let number = Int(id.id)
        let row = chat.plan.rows[(number - 1) % chat.plan.rows.count]
        let playingVoice = row.kind == "voice" && number == chat.plan.rows.lastIndex(where: { $0.kind == "voice" }).map({ $0 + 1 })
        guard StressChat.transfers.contains(row.kind) else { return nil }
        return combineLatest(chat.clock.get(), chat.cancellations.get()) |> map { tick, cancelled -> EngineMediaResourceStatus in
            if cancelled.contains(id) { return .Remote(progress: 0) }
            if playingVoice { return .Local }
            let phase = chat.phase(number, tick: tick)
            if row.hard == true { return .Fetching(isActive: true, progress: Float(phase + 1) / 101) }
            switch phase {
            case 0 ..< 60: return .Fetching(isActive: true, progress: Float(phase + 1) / 80)
            case 60 ..< 68: return .Paused(progress: 0.75)
            case 68 ..< 72: return .Remote(progress: 0)
            default: return .Local
            }
        } |> distinctUntilChanged
    }

    final class StressChat {
        static let active = Atomic<StressChat?>(value: nil)
        static var current: StressChat? { active.with { $0 } }
        var cancelled = Set<EngineMessage.Id>()
        let cancellations = ValuePromise<Set<EngineMessage.Id>>([])
        static let transfers: Set<String> = ["albums", "photos", "videos", "round", "documents", "voice", "music", "gifs"]
        let clock = ValuePromise<Int>(0)
        let voiceStarted = Atomic(value: false)

        func phase(_ number: Int, tick: Int) -> Int {
            (number * 37 + tick * (number % 7 + 2) / 3) % 100
        }

        struct Row: Decodable {
            let kind: String
            let author: Int
            let reactions: Int
            let style: String?
            let text: String?
            let album: Int64?
            let video: Bool?
            let above: Bool?
            let spoiler: Bool?
            let pinned: Bool?
            let hard: Bool?
            let entities: [MessageTextEntity]?
        }

        struct Content: Decodable {
            let text: [String: String]
            let topics: [String]
            let quiz: [String]
            let poll: [String]
            let todo: [String]
            let table: [[String]]
            let icons: [String]
            let deadlines: [String: Int32]
        }

        struct Plan: Decodable {
            let content: Content
            let rows: [Row]
            let sizes: [String: Int]
            let stickerSet: [String]?
            let photoPool: Int?
        }

        func label(_ key: String) -> String {
            plan.content.text[key] ?? key
        }

        func lifetime(_ row: Row) -> Int32? {
            let deadlines = plan.content.deadlines
            return row.style.flatMap { deadlines[row.kind + "." + $0] } ?? deadlines[row.kind]
        }

        static let video = Item(id: 9_105, fixture: "sticker.webm"), still = Item(id: 9_106, fixture: "sticker.webp"), live = Item(id: 9_107, fixture: "live.webm")
        static let extras = [voiceItem, documentItem, video, still] + (0 ..< 12).map { Item(id: 9_200 + Int64($0), fixture: "face\($0).jpg") } + [live]
        var stickerSamples: [Item] { (plan.stickerSet ?? []).map { name in [Self.video, Self.still, Self.live].first { $0.fixture == name } ?? items[6] } }
        static let ticker = MetaDisposable()
        let peers = [7_770_400, 7_770_401].map { EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value($0)) }
        let authors = (0 ..< 12).map { EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(Int64($0) + 7_771_000)) }
        let epoch = Int32(Date().timeIntervalSince1970)
        let plan: Plan
        let photos: [Item]
        let rate, count: Int

        init(_ plan: Plan, count: Int, rate: Int) {
            photos = (0 ..< (plan.photoPool ?? 0)).map { Item(id: 91_000 + Int64($0), fixture: "photo-pool-v1/\($0).jpg") }
            self.plan = plan
            self.count = count
            self.rate = rate
        }

        static func load(_ folder: String) -> StressChat? {
            let env = ProcessInfo.processInfo.environment
            guard let requested = env["TG_OFFLINE_SEED_STRESS"] else { return nil }
            guard let bytes = FileManager.default.contents(atPath: folder + "/stress.json"),
                  let plan = try? JSONDecoder().decode(Plan.self, from: bytes), !plan.rows.isEmpty,
                  (0 ... 512).contains(plan.photoPool ?? 0),
                  (1 ... 12).contains(plan.content.topics.count),
                  [plan.content.poll, plan.content.quiz].allSatisfy({ (2 ... 12).contains($0.count) }),
                  plan.rows.allSatisfy({ (0 ..< 12).contains($0.author) && (1 ... 20).contains($0.reactions) }) else {
                NSLog("OfflineAccountSeed: missing or invalid stress.json, run tools/stress-chat/stress-chat open")
                return nil
            }
            return StressChat(plan, count: min(10000, max(1, Int(requested) ?? 300)),
                              rate: min(100, max(0, Int(env["TG_OFFLINE_SEED_STRESS_RATE"] ?? "") ?? 10)))
        }

        func populate(_ transaction: EngineTestTransaction) {
            for i in authors.indices { avatar(i, video: i.isMultiple(of: 2), transaction: transaction) }
            for peer in peers {
                let group = peer == peers[0]
                channel(peer, title: group ? label("group") : label("channel"), group: group, transaction: transaction, timestamp: epoch)
                let pinned = plan.rows.prefix(count).lastIndex(where: { $0.pinned == true }).map { EngineMessage.Id(peerId: peer, namespace: Namespaces.Message.Cloud, id: Int32($0 + 1)) }
                transaction.updatePeerCachedData(peerIds: [peer]) { _, previous in
                    (previous as? CachedChannelData ?? CachedChannelData()).withUpdatedPinnedMessageId(pinned)
                        .withUpdatedLinkedDiscussionPeerId(.known(group ? peers[1] : peers[0])).withUpdatedViewForumAsMessages(.known(true))
                }
                let messages = (1 ... count).map { message(peer, number: $0, tick: 0) }
                _ = transaction.addMessages(messages, location: .InOrder)
                for tag in [nil, .pinned, .photoOrVideo, .photo, .video, .polls, .webPage, .file, .voiceOrInstantVideo] as [EngineMessage.Tags?] {
                    transaction.closeHistoryRange(peerId: peer, threadId: nil, namespace: Namespaces.Message.Cloud, space: tag.map { .tag($0) } ?? .everywhere, range: 1 ... Int32.max)
                }
                let last = Int32(count), unread = min(3, last)
                transaction.resetIncomingReadStates([peer: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: last - unread, maxOutgoingReadId: last, maxKnownId: last, count: unread, markedUnread: false)]])
            }
            topicsAndStories(transaction)
            NSLog("StressChat: seeded \(count) messages per history, rate \(rate)")
        }

        func avatar(_ i: Int, video: Bool, transaction: EngineTestTransaction) {
            let id = authors[i], item = Self.extras[4 + i]
            let face = representation(item, size: PixelDimensions(width: 160, height: 160), video: video)
            let profile = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: item.id), representations: [face],
                videoRepresentations: video ? [.init(dimensions: PixelDimensions(width: 384, height: 384), resource: resource(items[7]), startTimestamp: 0)] : [],
                immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let person = user(id, label("author"), String(i + 1)).withUpdatedPhoto([face])
            let status = PeerEmojiStatus(content: .emoji(fileId: 8_820_001), expirationDate: nil)
            transaction.updatePeersInternal([person.withUpdatedEmojiStatus(i % 3 == 0 ? status : nil)], update: { _, updated in updated })
            transaction.updatePeerCachedData(peerIds: [id]) { _, _ in CachedUserData().withUpdatedPhoto(.known(profile)) }
        }

        func photo(_ id: Int64, live: Bool = false) -> TelegramMediaImage {
            let item = photos.isEmpty ? items[Int(id % 2)] : photos[Int(id % 1_000_000) % photos.count]
            return picture(item, id: id, bytes: plan.sizes[item.fixture], video: live ? attachment(items[2], "video/mp4", [.Video(duration: 6, size: PixelDimensions(width: 640, height: 360),
                flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil)]) : nil)
        }

        func attachment(_ item: Item, _ mime: String, _ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
            file(item, mimeType: mime, size: plan.sizes[item.fixture] ?? 0, attributes: attributes + [.FileName(fileName: item.fixture)])
        }

        func poll(_ row: Row, id: Int64, tick: Int) -> TelegramMediaPoll {
            let quiz = row.style == "quiz"
            let options = (quiz ? plan.content.quiz : plan.content.poll).enumerated().map {
                TelegramMediaPollOption(text: $1, entities: [], opaqueIdentifier: Data([UInt8($0)]), date: nil, addedBy: nil)
            }
            let votes = options.indices.map { i in
                TelegramMediaPollOptionVoters(selected: row.style == "voted" && i == 1, opaqueIdentifier: options[i].opaqueIdentifier,
                    count: Int32(24 + i * 5 + tick / (i + 1)), isCorrect: quiz && i == 1, recentVoters: [authors[i]])
            }
            let results = TelegramMediaPollResults(voters: votes, totalVoters: votes.reduce(0) { $0 + ($1.count ?? 0) }, recentVoters: Array(authors.prefix(3)), solution: nil, hasUnseenVotes: nil, canViewStats: false)
            return TelegramMediaPoll(pollId: EngineMedia.Id(namespace: Namespaces.Media.CloudPoll, id: id), publicity: .public,
                kind: quiz ? .quiz(multipleAnswers: false) : .poll(multipleAnswers: false), text: row.text ?? "", textEntities: [], options: options,
                correctAnswers: quiz ? [Data([1])] : nil, results: results, isClosed: false, deadlineTimeout: nil, deadlineDate: lifetime(row).map { epoch + $0 }, pollHash: Int64(tick),
                attachedMedia: row.style == "voted" ? photo(id) : nil)
        }

        func page(_ title: String) -> InstantPage {
            let table = plan.content.table.enumerated().map { i, cells in
                InstantPageTableRow(cells: cells.map { InstantPageTableCell(text: .plain($0), header: i == 0, alignment: .center, verticalAlignment: .middle, colspan: 1, rowspan: 1) })
            }
            let quote = InstantPageBlock.blockQuote(blocks: [.paragraph(.plain(label("innerQuote")))], caption: .plain(label("innerSource")), collapsed: true)
            return InstantPage(blocks: [.title(.plain(title)), .formula(latex: label("formula")),
                .table(title: .plain(label("table")), rows: table, bordered: true, striped: true, compact: false),
                .blockQuote(blocks: [quote, .paragraph(.plain(label("outerQuote")))], caption: .plain(label("outerSource")), collapsed: false)],
                media: [:], isComplete: true, rtl: false, url: label("url"), views: 331)
        }

        func gift(_ id: Int64, unique: Bool) -> TelegramMediaAction {
            let sample = stickerSamples.first ?? items[6]
            let file = attachment(sample, sample.stickerMime, [.Sticker(displayText: label("sticker"), packReference: nil, maskData: nil)])
            if unique {
                let model = StarGift.UniqueGift.Attribute.model(name: label("model"), file: file, rarity: .rare, crafted: false)
                let gift = StarGift.UniqueGift(id: id, giftId: 42, title: label("gift"), number: 71, slug: label("slug"), owner: .peerId(authors[1]),
                    attributes: [model, .pattern(name: label("pattern"), file: file, rarity: .rare), .backdrop(name: label("backdrop"), id: 3, innerColor: 0x5588bb, outerColor: 0x334488, patternColor: 0x7777bb, textColor: 0xffffff, rarity: .rare)],
                    availability: .init(issued: 100, total: 1000), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil, valueAmount: nil,
                    valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
                return TelegramMediaAction(action: .starGiftUnique(gift: .unique(gift), isUpgrade: false, isTransferred: false, savedToProfile: true, canExportDate: nil,
                    transferStars: nil, isRefunded: false, isPrepaidUpgrade: false, peerId: authors[1], senderId: authors[0], savedId: nil, resaleAmount: nil,
                    canTransferDate: nil, canResaleDate: nil, dropOriginalDetailsStars: nil, assigned: false, fromOffer: false, canCraftAt: nil, isCrafted: false, text: nil, entities: nil, nameHidden: false))
            }
            let gift = StarGift.Gift(id: id, title: label("gift"), file: file, price: 500, convertStars: 420, availability: nil, soldOut: nil, flags: [], upgradeStars: nil,
                releasedBy: nil, perUserLimit: nil, lockedUntilDate: nil, auctionSlug: nil, auctionGiftsPerRound: nil, auctionStartDate: nil, upgradeVariantsCount: nil, background: nil)
            return TelegramMediaAction(action: .starGift(gift: .generic(gift), convertStars: 420, text: label("greeting"), entities: nil, nameHidden: false, savedToProfile: true, converted: false, upgraded: false,
                canUpgrade: false, upgradeStars: nil, isRefunded: false, isPrepaidUpgrade: false, upgradeMessageId: nil, peerId: authors[1], senderId: authors[0], savedId: nil, prepaidUpgradeHash: nil,
                giftMessageId: nil, upgradeSeparate: false, isAuctionAcquired: false, toPeerId: nil, number: nil))
        }

        func topicsAndStories(_ transaction: EngineTestTransaction) {
            for (i, title) in plan.content.topics.enumerated() {
                let data = MessageHistoryThreadData(creationDate: epoch, isOwnedByMe: false, author: authors[i], info: .init(title: title, icon: nil, iconColor: 0x6fb9f0),
                    incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: Int32(count), maxOutgoingReadId: 0,
                    isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
                if let entry = EngineCodableEntry(data) {
                    transaction.setMessageHistoryThreadInfo(peerId: peers[0], threadId: Int64(i + 1), info: EngineStoredMessageHistoryThreadInfo(data: entry,
                        summary: .init(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)))
                }
            }
            let expires = epoch + 86400
            for id in authors.prefix(6) {
                let story = sampleStory(peerId: id, id: 1, media: photo(id.id._internalGetInt64Value()), text: label("story"), timestamp: epoch, expiration: expires)
                if let value = EngineCodableEntry(story), let state = EngineCodableEntry(Stories.PeerState(maxReadId: 0)) {
                    transaction.setStory(id: EngineStoryId(peerId: id, id: 1), value: value)
                    transaction.setStoryItems(peerId: id, items: [.init(value: value, id: 1, expirationTimestamp: expires, isCloseFriends: false, isLiveStream: false)])
                    transaction.setPeerStoryState(peerId: id, state: EngineStoredStoryPeerState(entry: state, maxSeenId: 0))
                }
            }
        }

        func media(_ row: Row, id: Int64, tick: Int, date: Int32) -> (EngineRawMedia?, EngineMessage.Tags) {
            switch row.kind {
            case "selfdestruct", "photos" where row.video != true, "albums" where row.video != true:
                return (photo(id, live: row.style == "live"), [.photoOrVideo, .photo])
            case "albums", "videos", "gifs", "round":
                let round = row.kind == "round", gif = row.kind == "gifs"
                let size = round ? 384 : 400
                let dimensions = round || gif ? PixelDimensions(width: Int32(size), height: Int32(size)) : PixelDimensions(width: 640, height: 360)
                let video = TelegramMediaFileAttribute.Video(duration: 6, size: dimensions, flags: round ? [.instantRoundVideo] : [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil)
                let file = attachment(items[round ? 7 : gif ? 3 : 2], "video/mp4", gif ? [.Animated, video] : [video])
                return (file.withUpdatedPreviewRepresentations([representation(items[0])]), round ? [.voiceOrInstantVideo, .roundVideo] : gif ? [.gif] : [.photoOrVideo, .video])
            case "voice", "music":
                let voice = row.kind == "voice"
                let audio = TelegramMediaFileAttribute.Audio(isVoice: voice, duration: 12, title: voice ? nil : label("music"), performer: voice ? nil : label("performer"), waveform: voice ? waveform : nil)
                return (attachment(voice ? voiceItem : items[5], voice ? "audio/ogg" : "audio/mp4", [audio]), voice ? [.voiceOrInstantVideo, .voice] : [.music])
            case "stickers":
                if row.style == "premium" { return (stickerFile(8_810_006, label("premiumSticker"), pack: .id(id: 8_800_001, accessHash: 1), premium: true), []) }
                let item = row.style == "video" ? Self.video : row.style == "static" ? Self.still : items[6]
                return (attachment(item, item.stickerMime,
                    [.Sticker(displayText: label("sticker"), packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))]), [])
            case "documents": return (attachment(documentItem, "text/csv", []), [.file])
            case "stories": return (TelegramMediaStory(storyId: EngineStoryId(peerId: authors[row.author % 6], id: 1), isMention: false), [])
            case "gifts": return (gift(id, unique: row.style == "unique"), [])
            case "calls": return (TelegramMediaAction(action: .phoneCall(callId: id, discardReason: nil, duration: 105, isVideo: true)), [])
            case "live" where row.style == "scheduled":
                return (TelegramMediaAction(action: .groupPhoneCall(callId: id, accessHash: 1, scheduleDate: lifetime(row).map { epoch + $0 }, duration: nil)), [])
            case "live": return (TelegramMediaLiveStream(call: GroupCallReference(id: id, accessHash: 1), kind: .rtmp), [])
            case "unsupported": return (TelegramMediaUnsupported(), [])
            case "results":
                let launch = EngineMessage.Id(peerId: peers[1], namespace: Namespaces.Message.Cloud, id: Int32(1 + (plan.rows.firstIndex { $0.kind == "giveaways" } ?? 0)))
                return (TelegramMediaGiveawayResults(flags: [], launchMessageId: launch, additionalChannelsCount: 0,
                    winnersPeerIds: Array(authors.prefix(5)), winnersCount: 5, unclaimedCount: 0, prize: .stars(amount: 5000),
                    untilDate: epoch - 300, prizeDescription: label("prize")), [])
            case "expired": return (TelegramMediaExpiredContent(data: .image), [])
            case "giveaways":
                return (TelegramMediaGiveaway(flags: [], channelPeerIds: [peers[1]], countries: [], quantity: 10, prize: .stars(amount: 5000), untilDate: epoch + (lifetime(row) ?? 0), prizeDescription: label("prize")), [])
            case "invoices":
                return (TelegramMediaInvoice(title: label("invoice"), description: label("description"), photo: nil, receiptMessageId: nil, currency: "XTR", totalAmount: 250,
                    startParam: "lab", extendedMedia: .full(media: photo(id)), subscriptionPeriod: nil, flags: [], version: 1), [])
            case "games": return (TelegramMediaGame(gameId: id, accessHash: 1, name: "orbit", title: label("game"), description: label("gameDescription"), image: photo(id), file: nil), [])
            case "links", "articles":
                let content = TelegramMediaWebpageLoadedContent(url: label("url"), displayUrl: label("displayURL"), hash: 0, type: "article", websiteName: label("site"),
                    title: label("article"), text: label("summary"), embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: row.style != "small",
                    imageIsVideoCover: false, image: photo(id), file: nil, story: nil, attributes: [], instantPage: row.kind == "articles" ? page(label("article")) : nil)
                return (TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: Namespaces.Media.CloudWebpage, id: id), content: .Loaded(content)), [.webPage])
            case "paid":
                let previews = [0, 6].map { seconds in
                    TelegramExtendedMedia.preview(dimensions: PixelDimensions(width: 640, height: 360), immediateThumbnailData: nil, videoDuration: seconds == 0 ? nil : Int32(seconds))
                }
                return (TelegramMediaPaidContent(amount: 150, extendedMedia: previews), [])
            case "purchased": return (TelegramMediaPaidContent(amount: 150, extendedMedia: [.full(media: photo(id)), .full(media: photo(id + 100001))]), [])
            case "dice": return (TelegramMediaDice(emoji: label("dice"), value: 5), [])
            case "contacts": return (TelegramMediaContact(firstName: label("author"), lastName: "1", phoneNumber: label("phone"), peerId: authors[0], vCardData: nil), [])
            case "service": return (TelegramMediaAction(action: .pinnedMessageUpdated), [])
            case "locations":
                let live = row.style == "live"
                return (TelegramMediaMap(latitude: 40.8, longitude: 12.0 + Double(tick % 1000) / 10000, heading: nil, accuracyRadius: nil, venue: nil,
                                         liveBroadcastingTimeout: live ? (lifetime(row) ?? 0) + epoch - date : nil), live ? [.liveLocation] : [])
            case "polls": return (poll(row, id: id, tick: tick), [.polls])
            case "todo":
                let list = plan.content.todo.enumerated().map { TelegramMediaTodo.Item(text: $1, entities: [], id: Int32($0 + 1)) }
                return (TelegramMediaTodo(flags: [.othersCanComplete], text: row.text ?? "", textEntities: [], items: list, completions: [.init(id: 1, date: date, completedBy: authors[1])]), [])
            default: return (nil, [])
            }
        }

        func reactions(_ row: Row, tick: Int) -> ReactionsMessageAttribute {
            let values: [MessageReaction.Reaction] = [.stars, .custom(8_820_001)] + plan.content.icons.map { .builtin($0) }
            let reactions = values.prefix(row.reactions).enumerated().map { i, value in
                MessageReaction(value: value, count: Int32(10001 + i * 391 - abs(37 - (tick + i) % 75) as Int), chosenOrder: i == 2 ? 0 : nil)
            }
            let recent = authors.prefix(3).map { ReactionsMessageAttribute.RecentPeer(value: reactions.last!.value, isLarge: false, isUnseen: false, isMy: false, peerId: $0, timestamp: epoch) }
            let top = authors.prefix(3).map { ReactionsMessageAttribute.TopPeer(peerId: $0, count: 3000 + Int32(tick % 75), isTop: true, isMy: false, isAnonymous: false) }
            return ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: reactions, recentPeers: recent, topPeers: top)
        }

        func message(_ peer: EnginePeer.Id, number: Int, tick: Int) -> EngineTestStoreMessage {
            let row = plan.rows[(number - 1) % plan.rows.count]
            let broadcast = peer == peers[1], author = authors[row.author]
            let id = EngineMessage.Id(peerId: peer, namespace: Namespaces.Message.Cloud, id: Int32(number))
            let date = epoch - Int32(max(0, count - number) * 15 + max(0, count - number) / 100 * 86400 as Int) + Int32(max(0, number - count) * 3)
            let mediaId = Int64(number) + (broadcast ? 2000000 : 1000000)
            let (content, tags) = media(row, id: mediaId, tick: tick, date: date)
            var attrs: [EngineMessage.Attribute] = [reactions(row, tick: tick), ViewCountMessageAttribute(count: 10000 + tick + number), ForwardCountMessageAttribute(count: 200 + tick / 2)]
            if broadcast || row.hard == true {
                attrs.append(AuthorSignatureMessageAttribute(signature: label("author") + " " + String(row.author + 1)))
                attrs.append(ReplyThreadMessageAttribute(count: 437, latestUsers: Array(authors.prefix(3)), commentsPeerId: peers[0], maxMessageId: 67, maxReadMessageId: 41))
            } else {
                attrs.append(BoostCountMessageAttribute(count: 5))
                attrs.append(ParticipantRankMessageAttribute(rank: label("rank")))
            }
            if row.spoiler == true { attrs.append(MediaSpoilerMessageAttribute()) }
            if row.above == true { attrs.append(InvertMediaMessageAttribute()) }
            if number % 5 == 0 { attrs.append(EditedMessageAttribute(date: epoch, isHidden: false)) }
            if number > 1 && (number % 7 == 0 || row.kind == "service") || row.hard == true && count > 1 {
                let reply = EngineMessage.Id(peerId: peer, namespace: Namespaces.Message.Cloud, id: Int32(number == 1 ? 2 : number - 1))
                attrs.append(ReplyMessageAttribute(messageId: reply, threadMessageId: nil, quote: EngineMessageReplyQuote(text: label("quote"), offset: nil, entities: [], media: nil), isQuote: true, innerSubject: nil))
            }
            var buttons: [ReplyMarkupRow] = []
            if let secondsToLive = lifetime(row) {
                if row.style == "selfDestruct" || row.style == "autoDelete" {
                    attrs.append(AutoremoveTimeoutMessageAttribute(timeout: secondsToLive, countdownBeginTime: epoch))
                }
                let seconds = max(0, Int(secondsToLive) - tick / max(rate, 1))
                let prefix = row.style == "scheduled" ? label("starts") : label("ends")
                let title = prefix + String(format: " %02d:%02d", seconds / 60, seconds % 60)
                buttons.append(ReplyMarkupRow(buttons: [ReplyMarkupButton(title: title, titleWhenForwarded: nil, action: .copyText(payload: title), style: nil)]))
            }
            if number % 11 == 0 || row.hard == true {
                buttons += (1 ... 4).map { i in
                    ReplyMarkupRow(buttons: (1 ... 3).map { j in ReplyMarkupButton(title: label("button") + " \(i).\(j)", titleWhenForwarded: nil, action: .url(label("buttonURL")), style: nil) })
                }
            }
            if !buttons.isEmpty {
                attrs.append(InlineBotMessageAttribute(peerId: nil, title: label("bot")))
                attrs.append(ReplyMarkupMessageAttribute(rows: buttons, flags: [.inline], placeholder: nil))
            }
            var text = ["polls", "todo"].contains(row.kind) ? "" : row.text ?? ""
            if row.kind == "stream" { text = String(text.prefix(8 + tick % max(1, text.count))) }
            if row.kind == "edits" { text += label("revision") + String(tick) }
            if row.kind == "rich" || row.hard == true && !text.isEmpty {
                attrs.append(RichTextMessageAttribute(instantPage: page(text), fullInstantPage: nil))
            }
            if row.kind == "translated" {
                attrs.append(TranslationMessageAttribute(text: label("translation"), entities: [], toLang: "en"))
            }
            if let entities = row.entities {
                let length = text.utf16.count
                attrs.append(TextEntitiesMessageAttribute(entities: entities.compactMap { entity in
                    guard entity.range.lowerBound >= 0, entity.range.upperBound <= length else { return nil }
                    guard case let .FormattedDate(format, offset) = entity.type else { return entity }
                    return MessageTextEntity(range: entity.range, type: .FormattedDate(format: format, date: epoch &+ offset))
                }))
            }
            let forward = number % 17 == 0 ? EngineLocalMessageForwardInfo(authorId: author, sourceId: nil, sourceMessageId: nil, date: date - 30, authorSignature: nil, psaType: nil, flags: []) : nil
            let upload = !broadcast && Self.transfers.contains(row.kind) && (row.album.map { $0.isMultiple(of: 2) } ?? number.isMultiple(of: 2))
            let phase = phase(number, tick: tick)
            let topic = !broadcast && ["text", "emoji", "quote", "stream", "edits"].contains(row.kind)
            let flags: EngineTestStoreMessageFlags = upload ? (row.hard == true || phase < 68 ? [.Sending] : phase < 72 ? [.Failed] : []) : [.Incoming]
            return EngineTestStoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: row.album.map { $0 + Int64((number - 1) / plan.rows.count * 10000) },
                threadId: topic ? Int64(1 + row.author % plan.content.topics.count) : nil, timestamp: date, flags: flags, tags: row.pinned == true ? tags.union(.pinned) : tags, globalTags: [], localTags: [],
                forwardInfo: forward, authorId: broadcast ? peer : upload ? selfId : author, text: text, attributes: attrs, media: content.map { [$0] } ?? [])
        }

        func start(_ accounts: OpenAccounts) {
            _ = Self.active.swap(self)
            guard rate > 0 else { return }
            Self.ticker.set((accounts.states |> mapToSignal { [self] state -> Signal<Void, NoError> in
                guard let account = state.primary, account.peerId == selfId else { return .complete() }
                let engine = TelegramEngine(account: account)
                return Signal { [self] _ in
                    let gate = ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_STRESS_GATE"]
                    var tick = 0
                    let pending = Atomic(value: false)
                    let timer = SwiftSignalKit.Timer(timeout: 1.0 / Double(rate), repeat: true, completion: { [self] in
                        if let gate, !FileManager.default.fileExists(atPath: gate) { return }
                        guard !pending.swap(true) else { return }
                        tick += 1
                        let step = tick
                        _ = engine.messages.debugApplySampleUpdates { [self] transaction in
                            update(transaction, step: step)
                        }.start(completed: { [self] in
                            clock.set(step)
                            _ = pending.swap(false)
                        })
                    }, queue: Queue(name: "stress.chat"))
                    timer.start()
                    return ActionDisposable { timer.invalidate() }
                }
            }).start())
        }

        func update(_ transaction: EngineTestTransaction, step: Int) {
            let interval = rate * 3, inserted = step / interval
            let last = count + inserted
            for peer in peers {
                if step % interval == 0 {
                    _ = transaction.addMessages([message(peer, number: last, tick: step)], location: .InOrder)
                    if inserted % 5 == 0 {
                        transaction.deleteMessages([EngineMessage.Id(peerId: peer, namespace: Namespaces.Message.Cloud, id: Int32(last - 3))], forEachMedia: nil)
                    }
                }
                var numbers = Set((0 ..< min(5, count)).map { 1 + (step * 7919 + 41 * $0) % count })
                numbers.insert(last)
                for n in stride(from: 1 + step % rate, through: last, by: rate) {
                    if lifetime(plan.rows[(n - 1) % plan.rows.count]) != nil { numbers.insert(n) }
                }
                let start = max(1, last - 10)
                for number in start ... last where ["stream", "edits", "locations", "polls"].contains(plan.rows[(number - 1) % plan.rows.count].kind) {
                    numbers.insert(number)
                }
                for n in numbers.sorted() {
                    transaction.updateMessage(EngineMessage.Id(peerId: peer, namespace: Namespaces.Message.Cloud, id: Int32(n))) { _ in
                        .update(message(peer, number: n, tick: step))
                    }
                }
            }
            if step % rate == 0 {
                let index = step / rate % authors.count
                let presence = TelegramUserPresence(status: .present(until: epoch + Int32(step / rate) + 8), lastActivity: epoch)
                transaction.updatePeerPresencesInternal(presences: [authors[index]: presence], merge: { _, updated in updated })
                if index == 1 { avatar(index, video: true, transaction: transaction) }
            }
        }
    }
}
#endif
