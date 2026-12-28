#if DEBUG || SAMPLE_ACCOUNT
import Foundation
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

extension OfflineAccountSeed {
    public static func stressPlaying(_ id: MessageId) -> Bool {
        guard let chat = StressChat.current else { return false }
        return chat.peers.contains(id.peerId)
    }

    public static func startStressVoice(_ id: MessageId) -> Bool {
        guard let chat = StressChat.current, chat.peers.contains(id.peerId) else { return false }
        return !chat.voiceStarted.swap(true)
    }

    public static func stressActivities(_ peerId: PeerId) -> Signal<[(PeerId, PeerInputActivity)], NoError>? {
        guard let chat = StressChat.current, peerId == chat.peers[0], chat.rate > 0 else { return nil }
        return chat.clock.get() |> map { $0 / chat.rate } |> distinctUntilChanged |> map { step in
            let actions: [PeerInputActivity] = [.typingText, .recordingVoice, .uploadingPhoto(progress: 45), .recordingInstantVideo, .uploadingVideo(progress: 60)]
            return [(chat.authors[step % chat.authors.count], actions[step % actions.count])]
        }
    }

    public static func stressPhotoBytes(_ id: MessageId) -> Int? {
        guard let chat = StressChat.current, chat.peers.contains(id.peerId), id.id > 0 else { return nil }
        return chat.plan.sizes[items[Int(id.id % 2)].fixture]
    }

    public static func stressCancel(_ id: MessageId, cancelled: Bool) -> Bool {
        guard let chat = StressChat.current, chat.peers.contains(id.peerId), id.id > 0 else { return false }
        if cancelled { chat.cancelled.insert(id) } else { chat.cancelled.remove(id) }
        chat.cancellations.set(chat.cancelled)
        return true
    }

    public static func stressTransfer(_ id: MessageId) -> Signal<MediaResourceStatus, NoError>? {
        guard let chat = StressChat.current, chat.peers.contains(id.peerId), id.id > 0 else { return nil }
        let number = Int(id.id)
        let row = chat.plan.rows[(number - 1) % chat.plan.rows.count]
        let playingVoice = row.kind == "voice" && number == chat.plan.rows.lastIndex(where: { $0.kind == "voice" }).map({ $0 + 1 })
        guard StressChat.transfers.contains(row.kind) else { return nil }
        return combineLatest(chat.clock.get(), chat.cancellations.get()) |> map { tick, cancelled -> MediaResourceStatus in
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
        var cancelled = Set<MessageId>()
        let cancellations = ValuePromise<Set<MessageId>>([])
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
        }

        struct Plan: Decodable {
            let rows: [Row]
            let sizes: [String: Int]
        }

        static let extras = [Item(id: 9_101, fixture: "voice.ogg"), Item(id: 9_102, fixture: "readings.csv"),
                             Item(id: 9_105, fixture: "sticker.webm"), Item(id: 9_106, fixture: "sticker.webp")] +
            (0 ..< 12).map { Item(id: 9_200 + Int64($0), fixture: "face\($0).jpg") }
        static let ticker = MetaDisposable()
        let peers = [7_770_400, 7_770_401].map { PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value($0)) }
        let authors = (0 ..< 12).map { PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(Int64($0) + 7_771_000)) }
        let epoch = Int32(Date().timeIntervalSince1970)
        let plan: Plan
        let rate: Int
        let count: Int

        init(_ plan: Plan, count: Int, rate: Int) {
            self.plan = plan
            self.count = count
            self.rate = rate
        }

        static func load(_ folder: String) -> StressChat? {
            let env = ProcessInfo.processInfo.environment
            guard let requested = env["TG_OFFLINE_SEED_STRESS"] else { return nil }
            guard let bytes = FileManager.default.contents(atPath: folder + "/stress.json"),
                  let plan = try? JSONDecoder().decode(Plan.self, from: bytes), !plan.rows.isEmpty,
                  plan.rows.allSatisfy({ (0 ..< 12).contains($0.author) && (1 ... 20).contains($0.reactions) }) else {
                NSLog("OfflineAccountSeed: missing or invalid stress.json, run tools/stress-chat/stress-chat open")
                return nil
            }
            return StressChat(plan, count: min(10000, max(1, Int(requested) ?? 300)),
                              rate: min(100, max(0, Int(env["TG_OFFLINE_SEED_STRESS_RATE"] ?? "") ?? 10)))
        }

        func populate(_ transaction: Transaction) {
            for i in authors.indices { avatar(i, video: i.isMultiple(of: 2), transaction: transaction) }
            for peer in peers {
                let group = peer == peers[0]
                channel(peer, title: group ? "Stress Lab" : "Stress Channel", group: group, transaction: transaction, timestamp: epoch)
                let pinned = plan.rows.prefix(count).lastIndex(where: { $0.pinned == true }).map { MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: Int32($0 + 1)) }
                transaction.updatePeerCachedData(peerIds: [peer]) { _, previous in
                    (previous as? CachedChannelData ?? CachedChannelData()).withUpdatedPinnedMessageId(pinned)
                        .withUpdatedLinkedDiscussionPeerId(.known(group ? peers[1] : peers[0])).withUpdatedViewForumAsMessages(.known(true))
                }
                let messages = (1 ... count).map { message(peer, number: $0, tick: 0) }
                _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
                for tag in [nil, .pinned, .photoOrVideo, .photo, .video, .polls, .webPage, .file, .voiceOrInstantVideo] as [MessageTags?] {
                    transaction.closeHistoryRange(peerId: peer, threadId: nil, namespace: Namespaces.Message.Cloud, space: tag.map { .tag($0) } ?? .everywhere, range: 1 ... Int32.max)
                }
                let last = Int32(count), unread = min(3, last)
                transaction.resetIncomingReadStates([peer: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: last - unread, maxOutgoingReadId: last, maxKnownId: last, count: unread, markedUnread: false)]])
            }
            topicsAndStories(transaction)
            NSLog("StressChat: seeded \(count) messages per history, rate \(rate)")
        }

        func avatar(_ i: Int, video: Bool, transaction: Transaction) {
            let id = authors[i], item = Self.extras[4 + i]
            let face = representation(item, 160, 160, video)
            let profile = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: item.id), representations: [face],
                videoRepresentations: video ? [.init(dimensions: PixelDimensions(width: 384, height: 384), resource: resource(items[7]), startTimestamp: 0)] : [],
                immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let person = user(id, "Station", String(i + 1)).withUpdatedPhoto([face])
            let status = PeerEmojiStatus(content: .emoji(fileId: 8_820_001), expirationDate: nil)
            transaction.updatePeersInternal([person.withUpdatedEmojiStatus(i % 3 == 0 ? status : nil)], update: { _, updated in updated })
            transaction.updatePeerCachedData(peerIds: [id]) { _, _ in CachedUserData().withUpdatedPhoto(.known(profile)) }
        }

        func representation(_ item: Item, _ width: Int32, _ height: Int32, _ video: Bool = false) -> TelegramMediaImageRepresentation {
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: width, height: height), resource: resource(item), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: video, isPersonal: false)
        }

        func photo(_ id: Int64) -> TelegramMediaImage {
            TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id),
                representations: [representation(items[Int(id % 2)], 640, 360)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        }

        func attachment(_ item: Item, _ mime: String, _ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
            file(item, mimeType: mime, size: plan.sizes[item.fixture] ?? 0, attributes: attributes + [.FileName(fileName: item.fixture)])
        }

        func poll(_ row: Row, id: Int64, tick: Int) -> TelegramMediaPoll {
            let quiz = row.style == "quiz"
            let options = (quiz ? ["One", "Two", "Three"] : ["Aurora", "Nebula", "Moon"]).enumerated().map {
                TelegramMediaPollOption(text: $1, entities: [], opaqueIdentifier: Data([UInt8($0)]), date: nil, addedBy: nil)
            }
            let votes = options.indices.map { i in
                TelegramMediaPollOptionVoters(selected: row.style == "voted" && i == 1, opaqueIdentifier: options[i].opaqueIdentifier,
                    count: Int32(24 + i * 5 + tick / (i + 1)), isCorrect: quiz && i == 1, recentVoters: [authors[i]])
            }
            let results = TelegramMediaPollResults(voters: votes, totalVoters: votes.reduce(0) { $0 + ($1.count ?? 0) }, recentVoters: Array(authors.prefix(3)), solution: nil, hasUnseenVotes: nil, canViewStats: false)
            return TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: id), publicity: .public,
                kind: quiz ? .quiz(multipleAnswers: false) : .poll(multipleAnswers: false), text: row.text ?? "", textEntities: [], options: options,
                correctAnswers: quiz ? [Data([1])] : nil, results: results, isClosed: false, deadlineTimeout: nil, deadlineDate: epoch + 600, pollHash: Int64(tick),
                attachedMedia: row.style == "voted" ? photo(id) : nil)
        }

        func page(_ title: String) -> InstantPage {
            let table = [["Station", "Period", "Samples"], ["North", "12 s", "72"], ["South", "16 s", "96"]].enumerated().map { i, cells in
                InstantPageTableRow(cells: cells.map { InstantPageTableCell(text: .plain($0), header: i == 0, alignment: .center, verticalAlignment: .middle, colspan: 1, rowspan: 1) })
            }
            let quote = InstantPageBlock.blockQuote(blocks: [.paragraph(.plain("The signal repeats every twelve seconds."))], caption: .plain("Station 2"), collapsed: true)
            return InstantPage(blocks: [.title(.plain(title)), .formula(latex: "T = 2\\pi\\sqrt{a^3/GM}"),
                .table(title: .plain("Observation log"), rows: table, bordered: true, striped: true, compact: false),
                .blockQuote(blocks: [quote, .paragraph(.plain("Check the clock offset before merging the readings."))], caption: .plain("Station 1"), collapsed: false)],
                media: [:], isComplete: true, rtl: false, url: "https://example.org/orbit", views: 331)
        }

        func gift(_ id: Int64, unique: Bool) -> TelegramMediaAction {
            let file = attachment(items[6], "application/x-tgsticker", [.Sticker(displayText: "🪐", packReference: nil, maskData: nil)])
            if unique {
                let model = StarGift.UniqueGift.Attribute.model(name: "Orbit", file: file, rarity: .rare, crafted: false)
                let gift = StarGift.UniqueGift(id: id, giftId: 42, title: "Blue Planet", number: 71, slug: "BluePlanet-71", owner: .peerId(authors[1]),
                    attributes: [model, .pattern(name: "Moon", file: file, rarity: .rare), .backdrop(name: "Night", id: 3, innerColor: 0x5588bb, outerColor: 0x334488, patternColor: 0x7777bb, textColor: 0xffffff, rarity: .rare)],
                    availability: .init(issued: 100, total: 1000), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil, valueAmount: nil,
                    valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
                return TelegramMediaAction(action: .starGiftUnique(gift: .unique(gift), isUpgrade: false, isTransferred: false, savedToProfile: true, canExportDate: nil,
                    transferStars: nil, isRefunded: false, isPrepaidUpgrade: false, peerId: authors[1], senderId: authors[0], savedId: nil, resaleAmount: nil,
                    canTransferDate: nil, canResaleDate: nil, dropOriginalDetailsStars: nil, assigned: false, fromOffer: false, canCraftAt: nil, isCrafted: false, text: nil, entities: nil, nameHidden: false))
            }
            let gift = StarGift.Gift(id: id, title: "Blue Planet", file: file, price: 500, convertStars: 420, availability: nil, soldOut: nil, flags: [], upgradeStars: nil,
                releasedBy: nil, perUserLimit: nil, lockedUntilDate: nil, auctionSlug: nil, auctionGiftsPerRound: nil, auctionStartDate: nil, upgradeVariantsCount: nil, background: nil)
            return TelegramMediaAction(action: .starGift(gift: .generic(gift), convertStars: 420, text: "New orbit!", entities: nil, nameHidden: false, savedToProfile: true, converted: false, upgraded: false,
                canUpgrade: false, upgradeStars: nil, isRefunded: false, isPrepaidUpgrade: false, upgradeMessageId: nil, peerId: authors[1], senderId: authors[0], savedId: nil, prepaidUpgradeHash: nil,
                giftMessageId: nil, upgradeSeparate: false, isAuctionAcquired: false, toPeerId: nil, number: nil))
        }

        func markup(_ row: Row, text: String) -> [MessageAttribute] {
            var attributes: [MessageAttribute] = []
            if row.kind == "rich" || row.hard == true && !text.isEmpty {
                attributes.append(RichTextMessageAttribute(instantPage: page(text), fullInstantPage: nil))
            }
            if row.kind == "translated" {
                attributes.append(TranslationMessageAttribute(text: "A new message from the observatory.", entities: [], toLang: "en"))
            }
            guard !text.isEmpty else { return attributes }
            let parts: [(String, MessageTextEntityType)] = [
                ("bold", .Bold), ("italic", .Italic), ("secret", .Spoiler), ("fixed", .Code), ("crossed", .Strikethrough), ("underline", .Underline),
                ("https://example.org/orbit", .Url), ("@lab_bot", .Mention), ("#orbit", .Hashtag), ("lab@example.org", .Email), ("+1 555 0100", .PhoneNumber),
                ("logbook", .TextUrl(url: "https://example.org/log")), ("Station 1", .TextMention(peerId: authors[0])), ("/start", .BotCommand),
                ("next orbit", .FormattedDate(format: .relative, date: epoch + 3600)), ("0000 0000 0000 0000", .BankCard), ("test-address", .TonAddress),
                ("🪐", .CustomEmoji(stickerPack: nil, fileId: 8_820_001))
            ]
            let source = text as NSString
            var entities: [MessageTextEntity] = []
            for (part, type) in parts {
                var offset = 0
                while offset < source.length {
                    let range = source.range(of: part, options: [], range: NSRange(location: offset, length: source.length - offset))
                    guard range.location != NSNotFound else { break }
                    offset = NSMaxRange(range)
                    entities.append(MessageTextEntity(range: range.location ..< offset, type: type))
                }
            }
            if row.kind == "code" || row.kind == "quote" {
                entities.append(MessageTextEntity(range: 0 ..< source.length, type: row.kind == "code" ? .Pre(language: "swift") : .BlockQuote(isCollapsed: true)))
            }
            if !entities.isEmpty { attributes.append(TextEntitiesMessageAttribute(entities: entities.sorted { $0.range.lowerBound < $1.range.lowerBound })) }
            return attributes
        }

        func topicsAndStories(_ transaction: Transaction) {
            for (i, title) in ["Orbit", "Guidance", "Telemetry"].enumerated() {
                let data = MessageHistoryThreadData(creationDate: epoch, isOwnedByMe: false, author: authors[i], info: .init(title: title, icon: nil, iconColor: 0x6fb9f0),
                    incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: Int32(count), maxOutgoingReadId: 0,
                    isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
                if let entry = CodableEntry(data) {
                    transaction.setMessageHistoryThreadInfo(peerId: peers[0], threadId: Int64(i + 1), info: StoredMessageHistoryThreadInfo(data: entry,
                        summary: .init(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)))
                }
            }
            let expires = epoch + 86400
            for id in authors.prefix(6) {
                let story = sampleStory(peerId: id, id: 1, media: photo(id.id._internalGetInt64Value()), text: "Observatory", timestamp: epoch, expiration: expires)
                if let value = CodableEntry(story), let state = CodableEntry(Stories.PeerState(maxReadId: 0)) {
                    transaction.setStory(id: StoryId(peerId: id, id: 1), value: value)
                    transaction.setStoryItems(peerId: id, items: [.init(value: value, id: 1, expirationTimestamp: expires, isCloseFriends: false, isLiveStream: false)])
                    transaction.setPeerStoryState(peerId: id, state: StoredStoryPeerState(entry: state, maxSeenId: 0))
                }
            }
        }

        func media(_ row: Row, id: Int64, tick: Int, date: Int32) -> (Media?, MessageTags) {
            switch row.kind {
            case "selfdestruct", "photos" where row.video != true, "albums" where row.video != true:
                return (photo(id), [.photoOrVideo, .photo])
            case "albums", "videos", "gifs", "round":
                let round = row.kind == "round", gif = row.kind == "gifs"
                let size = round ? 384 : 400
                let dimensions = round || gif ? PixelDimensions(width: Int32(size), height: Int32(size)) : PixelDimensions(width: 640, height: 360)
                let video = TelegramMediaFileAttribute.Video(duration: 6, size: dimensions, flags: round ? [.instantRoundVideo] : [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil)
                let file = attachment(items[round ? 7 : gif ? 3 : 2], "video/mp4", gif ? [.Animated, video] : [video])
                return (file.withUpdatedPreviewRepresentations([representation(items[0], 640, 360)]), round ? [.voiceOrInstantVideo, .roundVideo] : gif ? [.gif] : [.photoOrVideo, .video])
            case "voice", "music":
                let voice = row.kind == "voice"
                let waveform = Data((0 ..< 63).map { UInt8(truncatingIfNeeded: $0 * 37 + 11) })
                let audio = TelegramMediaFileAttribute.Audio(isVoice: voice, duration: 12, title: voice ? nil : "Test tone", performer: voice ? nil : "Lab", waveform: voice ? waveform : nil)
                return (attachment(voice ? Self.extras[0] : items[5], voice ? "audio/ogg" : "audio/mp4", [audio]), voice ? [.voiceOrInstantVideo, .voice] : [.music])
            case "stickers":
                if row.style == "premium" { return (stickerFile(8_810_006, "❤️", pack: .id(id: 8_800_001, accessHash: 1), premium: true), []) }
                let video = row.style == "video", still = row.style == "static"
                let item = video ? Self.extras[2] : still ? Self.extras[3] : items[6]
                return (attachment(item, video ? "video/webm" : still ? "image/webp" : "application/x-tgsticker",
                    [.Sticker(displayText: "🪐", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))]), [])
            case "documents": return (attachment(Self.extras[1], "text/csv", []), [.file])
            case "stories": return (TelegramMediaStory(storyId: StoryId(peerId: authors[row.author % 6], id: 1), isMention: false), [])
            case "gifts": return (gift(id, unique: row.style == "unique"), [])
            case "calls": return (TelegramMediaAction(action: .phoneCall(callId: id, discardReason: nil, duration: 105, isVideo: true)), [])
            case "live": return (TelegramMediaLiveStream(call: GroupCallReference(id: id, accessHash: 1), kind: .rtmp), [])
            case "expired": return (TelegramMediaExpiredContent(data: .image), [])
            case "giveaways":
                return (TelegramMediaGiveaway(flags: [], channelPeerIds: [peers[1]], countries: [], quantity: 10, prize: .stars(amount: 5000), untilDate: epoch + 900, prizeDescription: "Planet badges"), [])
            case "invoices":
                return (TelegramMediaInvoice(title: "Observatory pass", description: "One night at the telescope", photo: nil, receiptMessageId: nil, currency: "XTR", totalAmount: 250,
                    startParam: "lab", extendedMedia: .full(media: photo(id)), subscriptionPeriod: nil, flags: [], version: 1), [])
            case "games": return (TelegramMediaGame(gameId: id, accessHash: 1, name: "orbit", title: "Orbit", description: "Keep the satellite in orbit", image: photo(id), file: nil), [])
            case "links", "articles":
                let content = TelegramMediaWebpageLoadedContent(url: "https://example.org/orbit", displayUrl: "example.org/orbit", hash: 0, type: "article", websiteName: "Lab",
                    title: "Measuring an orbit", text: "A guide to the observation log.", embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: row.style != "small",
                    imageIsVideoCover: false, image: photo(id), file: nil, story: nil, attributes: [], instantPage: row.kind == "articles" ? page("Measuring an orbit") : nil)
                return (TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: id), content: .Loaded(content)), [.webPage])
            case "paid":
                let previews = [0, 6].map { seconds in
                    TelegramExtendedMedia.preview(dimensions: PixelDimensions(width: 640, height: 360), immediateThumbnailData: nil, videoDuration: seconds == 0 ? nil : Int32(seconds))
                }
                return (TelegramMediaPaidContent(amount: 150, extendedMedia: previews), [])
            case "purchased": return (TelegramMediaPaidContent(amount: 150, extendedMedia: [.full(media: photo(id)), .full(media: photo(id + 100001))]), [])
            case "dice": return (TelegramMediaDice(emoji: "🎲", value: 5), [])
            case "contacts": return (TelegramMediaContact(firstName: "Station", lastName: "1", phoneNumber: "+1 555 0100", peerId: authors[0], vCardData: nil), [])
            case "service": return (TelegramMediaAction(action: .pinnedMessageUpdated), [])
            case "locations":
                let live = row.style == "live"
                return (TelegramMediaMap(latitude: 40.8, longitude: 12.0 + Double(tick % 1000) / 10000, heading: nil, accuracyRadius: nil, venue: nil,
                                         liveBroadcastingTimeout: live ? epoch + 600 - date : nil), live ? [.liveLocation] : [])
            case "polls": return (poll(row, id: id, tick: tick), [.polls])
            case "todo":
                let list = ["Focus the lens", "Check exposure", "Record a test"].enumerated().map { TelegramMediaTodo.Item(text: $1, entities: [], id: Int32($0 + 1)) }
                return (TelegramMediaTodo(flags: [.othersCanComplete], text: row.text ?? "", textEntities: [], items: list, completions: [.init(id: 1, date: date, completedBy: authors[1])]), [])
            default: return (nil, [])
            }
        }

        func reactions(_ row: Row, tick: Int) -> ReactionsMessageAttribute {
            let icons = ["👍", "🔥", "❤", "🎉", "🤔", "😁", "👎", "👏", "🤯", "😱", "🥰", "🤩", "🤗", "👌", "🕊", "😍", "🐳", "⚡"]
            let values: [MessageReaction.Reaction] = [.stars, .custom(8_820_001)] + icons.map { .builtin($0) }
            let reactions = values.prefix(row.reactions).enumerated().map { i, value in
                MessageReaction(value: value, count: Int32(10001 + i * 391 - abs(37 - (tick + i) % 75) as Int), chosenOrder: i == 2 ? 0 : nil)
            }
            let recent = authors.prefix(3).map { ReactionsMessageAttribute.RecentPeer(value: reactions.last!.value, isLarge: false, isUnseen: false, isMy: false, peerId: $0, timestamp: epoch) }
            let top = authors.prefix(3).map { ReactionsMessageAttribute.TopPeer(peerId: $0, count: 3000 + Int32(tick % 75), isTop: true, isMy: false, isAnonymous: false) }
            return ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: reactions, recentPeers: recent, topPeers: top)
        }

        func message(_ peer: PeerId, number: Int, tick: Int) -> StoreMessage {
            let row = plan.rows[(number - 1) % plan.rows.count]
            let broadcast = peer == peers[1], author = authors[row.author]
            let id = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: Int32(number))
            let date = epoch - Int32(max(0, count - number) * 15 + max(0, count - number) / 100 * 86400 as Int) + Int32(max(0, number - count) * 3)
            let mediaId = Int64(number) + (broadcast ? 2000000 : 1000000)
            let (content, tags) = media(row, id: mediaId, tick: tick, date: date)
            var attrs: [MessageAttribute] = [reactions(row, tick: tick), ViewCountMessageAttribute(count: 10000 + tick + number), ForwardCountMessageAttribute(count: 200 + tick / 2)]
            if broadcast || row.hard == true {
                attrs.append(AuthorSignatureMessageAttribute(signature: "Station \(row.author + 1)"))
                attrs.append(ReplyThreadMessageAttribute(count: 437, latestUsers: Array(authors.prefix(3)), commentsPeerId: peers[0], maxMessageId: 67, maxReadMessageId: 41))
            } else {
                attrs.append(BoostCountMessageAttribute(count: 5))
                attrs.append(ParticipantRankMessageAttribute(rank: "Crew"))
            }
            if row.spoiler == true { attrs.append(MediaSpoilerMessageAttribute()) }
            if row.above == true { attrs.append(InvertMediaMessageAttribute()) }
            if number % 5 == 0 { attrs.append(EditedMessageAttribute(date: epoch, isHidden: false)) }
            if number > 1 && (number % 7 == 0 || row.kind == "service") || row.hard == true && count > 1 {
                let reply = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: Int32(number == 1 ? 2 : number - 1))
                attrs.append(ReplyMessageAttribute(messageId: reply, threadMessageId: nil, quote: EngineMessageReplyQuote(text: "Previous observation", offset: nil, entities: [], media: nil), isQuote: true, innerSubject: nil))
            }
            if number % 11 == 0 || row.hard == true {
                let buttons = (1 ... 4).map { i in
                    ReplyMarkupRow(buttons: (1 ... 3).map { j in ReplyMarkupButton(title: "Scan \(i).\(j)", titleWhenForwarded: nil, action: .url("https://example.org"), style: nil) })
                }
                attrs.append(InlineBotMessageAttribute(peerId: nil, title: "lab_bot"))
                attrs.append(ReplyMarkupMessageAttribute(rows: buttons, flags: [.inline], placeholder: nil))
            }
            var text = ["polls", "todo"].contains(row.kind) ? "" : row.text ?? ""
            if row.kind == "stream" { text = String(text.prefix(8 + tick % max(1, text.count))) }
            if row.kind == "edits" { text += " · revision \(tick)" }
            attrs += markup(row, text: text)
            if row.style == "selfDestruct" { attrs.append(AutoremoveTimeoutMessageAttribute(timeout: 60, countdownBeginTime: epoch)) }
            if row.style == "autoDelete" { attrs.append(AutoremoveTimeoutMessageAttribute(timeout: 1800, countdownBeginTime: epoch)) }
            let forward = number % 17 == 0 ? StoreMessageForwardInfo(authorId: author, sourceId: nil, sourceMessageId: nil, date: date - 30, authorSignature: nil, psaType: nil, flags: []) : nil
            let upload = !broadcast && Self.transfers.contains(row.kind) && (row.album.map { $0.isMultiple(of: 2) } ?? number.isMultiple(of: 2))
            let phase = phase(number, tick: tick)
            let topic = !broadcast && ["text", "emoji", "quote", "stream", "edits"].contains(row.kind)
            let flags: StoreMessageFlags = upload ? (row.hard == true || phase < 68 ? [.Sending] : phase < 72 ? [.Failed] : []) : [.Incoming]
            return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: row.album.map { $0 + Int64((number - 1) / plan.rows.count * 10000) },
                threadId: topic ? Int64(1 + row.author % 3) : nil, timestamp: date, flags: flags, tags: row.pinned == true ? tags.union(.pinned) : tags, globalTags: [], localTags: [],
                forwardInfo: forward, authorId: broadcast ? peer : upload ? selfId : author, text: text, attributes: attrs, media: content.map { [$0] } ?? [])
        }

        func start(_ accounts: OpenAccounts) {
            _ = Self.active.swap(self)
            guard rate > 0 else { return }
            Self.ticker.set((accounts.states |> mapToSignal { [self] state -> Signal<Void, NoError> in
                guard let account = state.primary, account.peerId == selfId else { return .complete() }
                return Signal { [self] _ in
                    var tick = 0
                    let pending = Atomic(value: false)
                    let timer = SwiftSignalKit.Timer(timeout: 1.0 / Double(rate), repeat: true, completion: { [self] in
                        guard !pending.swap(true) else { return }
                        tick += 1
                        let step = tick
                        _ = account.postbox.transaction { [self] transaction in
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

        func update(_ transaction: Transaction, step: Int) {
            let interval = rate * 3, inserted = step / interval
            let last = count + inserted
            for peer in peers {
                if step % interval == 0 {
                    _ = transaction.addMessages([message(peer, number: last, tick: step)], location: .UpperHistoryBlock)
                    if inserted % 5 == 0 {
                        transaction.deleteMessages([MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: Int32(last - 3))], forEachMedia: nil)
                    }
                }
                var numbers = Set((0 ..< min(5, count)).map { 1 + (step * 7919 + 41 * $0) % count })
                numbers.insert(last)
                let start = max(1, last - 10)
                for number in start ... last where ["stream", "edits", "locations", "polls"].contains(plan.rows[(number - 1) % plan.rows.count].kind) {
                    numbers.insert(number)
                }
                for n in numbers.sorted() {
                    transaction.updateMessage(MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: Int32(n))) { _ in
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
