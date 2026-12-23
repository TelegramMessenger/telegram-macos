import Foundation
import Postbox
import TelegramCore

enum ClientSampleChannels {
    private enum Item {
        case photo(Int), video, file(String, Int64), link(String, String, String), track(String, String, Int), voice(Int), text(String)
    }

    static let files: [(id: Int64, file: String)] = [(8910, "photo.png"), (8911, "photo.jpg"), (8912, "video.jpg"), (8913, "video.mp4"), (8914, "music.mp3"), (8915, "voice.ogg")]
    private static let shapes = [PixelDimensions(width: 1920, height: 1200), PixelDimensions(width: 512, height: 512), PixelDimensions(width: 320, height: 180)]

    static let club = channel(9, "Kite Club", info: .group(TelegramChannelGroupInfo(flags: [])), flags: [], rights: [.canChangeInfo, .canDeleteMessages, .canBanUsers, .canInviteUsers, .canPinMessages, .canAddAdmins])
    static let diary = channel(10, "Cloud Diary", username: "cloud_diary_sample", info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [.isCreator], rights: .internal_broadcastSpecific)
    static let flyers = (1 ... 150).map { (index: Int) in ClientSample.user(Int64(1000 + index), "Kite Flyer \(index)", online: index % 9 == 4).peer }

    static func rosters(_ own: PeerId) -> [PeerId: [ChannelParticipant]] {
        func member(_ index: Int, by promoter: PeerId? = nil, rank: String? = nil) -> ChannelParticipant {
            let admin = promoter.map { ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: [.canDeleteMessages, .canInviteUsers]), promotedBy: $0, canBeEditedByAccountPeer: $0 == own) }
            return .member(id: flyers[index].id, invitedAt: Int32(1_700_000_000 - index), adminInfo: admin, banInfo: nil, rank: rank, subscriptionUntilDate: nil)
        }
        let joined = ChannelParticipant.member(id: own, invitedAt: 1_690_000_000, adminInfo: ChannelParticipantAdminInfo(rights: club.adminRights ?? TelegramChatAdminRights(rights: []), promotedBy: flyers[0].id, canBeEditedByAccountPeer: false), banInfo: nil, rank: nil, subscriptionUntilDate: nil)
        return [club.id: [member(1, by: flyers[0].id, rank: "Wind Scout"), member(2, by: own), joined, .creator(id: flyers[0].id, adminInfo: nil, rank: nil)] + (3 ..< flyers.count).map { member($0) },
                diary.id: [.creator(id: own, adminInfo: nil, rank: nil), member(3, by: own)] + (4 ..< flyers.count).map { member($0) }]
    }

    static func invitation(_ name: String) -> ExportedInvitation {
        .link(link: "https://t.me/+sample-" + name, title: nil, isPermanent: true, requestApproval: false, isRevoked: false, adminId: flyers[0].id, date: 1_700_000_000, startDate: nil, expireDate: nil, usageLimit: nil, count: nil, requestedCount: nil, pricing: nil)
    }

    static let photo = image(files[1].id, shapes[1])
    static let chat = TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(11)), title: "Design Chat", photo: [], participantCount: 11, role: .member, membership: .Member, flags: [],
                                    defaultBannedRights: nil, migrationReference: nil, creationDate: 1_700_000_000, version: 1)

    static func enter(_ transaction: Transaction) -> PeerId {
        transaction.updatePeersInternal([chat]) { $1 }
        history(chat.id, [(40, ClientSample.people[1].peer.id, .text("The new grid is in the shared folder")), (12, ClientSample.people[0].peer.id, .text("Thanks, I'll try it on the settings page"))], now: Int32(Date().timeIntervalSince1970), transaction)
        return chat.id
    }

    static func renamed(_ peer: Peer, _ title: String) -> Peer? {
        if let group = peer as? TelegramGroup {
            return TelegramGroup(id: group.id, title: title, photo: group.photo, participantCount: group.participantCount, role: group.role, membership: group.membership, flags: group.flags, defaultBannedRights: group.defaultBannedRights,
                                 migrationReference: group.migrationReference, creationDate: group.creationDate, version: group.version + 1)
        }
        guard let old = peer as? TelegramChannel else { return nil }
        return channel(old.id.id._internalGetInt64Value(), title, username: old.addressName, info: old.info, flags: old.flags, rights: old.adminRights?.rights ?? [])
    }

    private static func channel(_ id: Int64, _ title: String, username: String? = nil, info: TelegramChannelInfo, flags: TelegramChannelFlags, rights: TelegramChatAdminRightsFlags) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)), accessHash: .personal(id), title: title, username: username, photo: [], creationDate: 0, version: 0,
                        participationStatus: .member, info: info, flags: flags, restrictionInfo: nil, adminRights: TelegramChatAdminRights(rights: rights), bannedRights: nil, defaultBannedRights: nil, usernames: [],
                        storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
                        verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private static func image(_ id: Int64, _ size: PixelDimensions) -> TelegramMediaImageRepresentation {
        TelegramMediaImageRepresentation(dimensions: size, resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil)
    }

    private static func media(_ item: Item, _ id: Int64) -> [Media] {
        func file(_ type: String, _ resource: Int64, size: Int64? = nil, preview: TelegramMediaImageRepresentation? = nil, _ attributes: [TelegramMediaFileAttribute]) -> [Media] {
            [TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: resource), previewRepresentations: preview.map { [$0] } ?? [], videoThumbnails: [],
                               immediateThumbnailData: nil, mimeType: type, size: size, attributes: attributes, alternativeRepresentations: [])]
        }
        switch item {
        case .text: return []
        case let .photo(index):
            return [TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [image(files[index].id, shapes[index])], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])]
        case .video:
            return file("video/mp4", files[3].id, preview: image(files[2].id, shapes[2]), [.Video(duration: 4, size: shapes[2], flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        case let .file(name, size): return file("application/octet-stream", id, size: size, [.FileName(fileName: name)])
        case let .track(title, performer, seconds):
            return file("audio/mpeg", files[4].id, [.FileName(fileName: title + ".mp3"), .Audio(isVoice: false, duration: seconds, title: title, performer: performer, waveform: nil)])
        case let .voice(seconds): return file("audio/ogg", files[5].id, [.Audio(isVoice: true, duration: seconds, title: nil, performer: nil, waveform: nil)])
        case let .link(url, title, text):
            guard !title.isEmpty else { return [] }
            return [TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: id), content: .Loaded(TelegramMediaWebpageLoadedContent(
                url: url, displayUrl: url, hash: 0, type: "article", websiteName: nil, title: title, text: text, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil,
                imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: nil)))]
        }
    }

    static func tags(_ media: [Media], _ attributes: [MessageAttribute] = []) -> MessageTags {
        tagsForStoreMessage(incoming: true, attributes: attributes, media: media, textEntities: attributes.lazy.compactMap { ($0 as? TextEntitiesMessageAttribute)?.entities }.first, isPinned: false).0
    }

    private static func history(_ peer: PeerId, _ posts: [(minutes: Int, author: PeerId, item: Item)], now: Int32, _ transaction: Transaction) {
        var stored: [StoreMessage] = []
        for (index, post) in posts.sorted(by: { $0.minutes > $1.minutes }).enumerated() {
            let id = Int32(index + 1), media = media(post.item, peer.id._internalGetInt64Value() * 10_000 + Int64(id))
            var text = "", attributes: [MessageAttribute] = []
            if case let .text(value) = post.item { text = value }
            if case let .link(url, title, body) = post.item {
                text = title.isEmpty ? body + " " + url : url
                let range = (text as NSString).range(of: url)
                attributes = [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: range.location ..< range.location + range.length, type: .Url)])]
            }
            stored.append(StoreMessage(id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: now - Int32(post.minutes) * 60,
                                       flags: [.Incoming], tags: tags(media, attributes), globalTags: [], localTags: [], forwardInfo: nil, authorId: post.author, text: text, attributes: attributes, media: media))
        }
        ClientSample.keep(stored, in: peer, last: Int32(stored.count), transaction)
    }

    static func fill(_ transaction: Transaction, now: Int32) {
        transaction.updatePeersInternal([club, diary] + flyers) { $1 }
        transaction.updatePeerPresencesInternal(presences: Dictionary(uniqueKeysWithValues: flyers.enumerated().map { index, flyer in
            let status: UserPresenceStatus = index % 9 == 3 ? .present(until: now + 86_400) : index % 4 == 0 ? .lastWeek(isHidden: false) : index % 5 == 0 ? .lastMonth(isHidden: false) : .recently(isHidden: false)
            return (flyer.id, TelegramUserPresence(status: status, lastActivity: now))
        }), merge: { $1 })
        transaction.updatePeerCachedData(peerIds: [club.id, diary.id]) { id, _ -> CachedPeerData? in
            let count = Int32(flyers.count + 1), data = CachedChannelData().withUpdatedParticipantsSummary(CachedChannelParticipantsSummary(memberCount: count, adminCount: 5, bannedCount: 0, kickedCount: 0))
            guard id == club.id else { return data.withUpdatedAbout("One sky a day, no forecasts.").withUpdatedExportedInvitation(invitation("cloud-diary")) }
            return data.withUpdatedAbout("Open field on Saturdays, string and tape provided.").withUpdatedExportedInvitation(invitation("kite-club"))
        }
        transaction.updatePeerCachedData(peerIds: [PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))]) { _, _ in
            CachedUserData().withUpdatedAbout("Made up for screenshots and tests").withUpdatedBirthday(TelegramBirthday(day: 2, month: 3, year: nil))
        }
        let names = ["frame-plan", "wind-table", "field-map", "string-order"], types = ["pdf", "zip", "csv", "docx"]
        var posts: [(minutes: Int, author: PeerId, item: Item)] = (0 ..< 150).map { (index: Int) -> (minutes: Int, author: PeerId, item: Item) in (20_000 + index * 4000, flyers[index % 12].id, index % 7 == 3 ? .video : .photo(index % 3 == 1 ? 1 : 0)) }
        posts += (0 ..< 70).map { (index: Int) -> (minutes: Int, author: PeerId, item: Item) in (21_000 + index * 9000, flyers[index % 5].id, .file("\(names[index % 4])-\(70 - index).\(types[index % 4])", Int64(18_000 + index * 730_000))) }
        posts += [(20_500, flyers[2].id, .link("https://example.org/knots", "Three knots that hold", "How to tie the bridle so it does not slip when the wind picks up.")), (26_000, flyers[3].id, .link("https://example.org/field", "", "The field is open again:")),
                  (60_000, flyers[0].id, .link("https://example.com/tails", "Longer tails, calmer kites", "Measured on the same day with the same frame.")), (22_000, flyers[4].id, .track("Morning Tone", "Alex Sample", 184)),
                  (90_000, flyers[1].id, .track("Field Recording", "Kite Flyer 2", 65)), (23_000, flyers[5].id, .voice(7)), (25_000, flyers[6].id, .voice(21)), (15_000, flyers[0].id, .text("Saturday, ten o'clock, bring gloves"))]
        history(club.id, posts, now: now, transaction)
        history(diary.id, (0 ..< 24).map { (16_000 + $0 * 2900, diary.id, .photo($0 % 2)) } + [
            (17_000, diary.id, .file("clouds-by-shape.pdf", 2_400_000)), (31_000, diary.id, .link("https://example.org/cumulus", "Why cumulus has a flat base", "Warm air rises until the water in it can be seen.")),
            (32_000, diary.id, .voice(12)), (15_900, diary.id, .text("Mostly stratus today")),
        ], now: now, transaction)
    }
}
