import ClientSession
import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

enum ClientSample {
    static let accounts = [
        user(1, "Alex Sample", phone: "15550100123", username: "alexsample"),
        user(9, "Sam Sample", phone: "15550100124", username: "samsample"),
        user(10, "Lee Sample", phone: "15550100125", username: "leesample"),
    ]
    static let people = [user(2, "Mira Lindqvist", phone: "15550100145", username: "mira", online: true, photo: portrait), user(3, "Tomas Berg"), user(4, "Ada Park"), user(5, "Noor Haddad", online: true), user(6, "Oskar Holm")]
    static let bot = user(8, "Kite Helper", username: "kite_helper_bot", isBot: true).peer
    private static let talks: [(peer: Int, unread: Int32, lines: [(author: Int, minutes: Int32, text: String)])] = [
        (0, 0, [(0, 190, "Morning! Did the Windows build come up?"), (-1, 186, "Yes. This list and this chat are the same documents the Mac app shows."), (-1, 185, "The text comes from the real message database."),
                (0, 60, "Show me a longer message then, so I can see how the lines break and where the time goes when there is no room beside the last line."), (-1, 58, "Like this one 🙂"), (0, 12, "Looks right to me")]),
        (100, 3, [(1, 180, "Rounded corners are final now"), (1, 179, "Same radius on every card"), (2, 150, "Nice, that was the last open question"), (-1, 120, "I'll update the notes this evening"),
                  (3, 25, "Can we look at the empty states next?"), (4, 22, "I have three sketches ready"), (4, 21, "Sending them after lunch")]),
        (1, 1, [(1, 1500, "The report is ready"), (-1, 1480, "Thank you, reading it now"), (1, 90, "Page four has the numbers you asked about"), (-1, 80, "👍")]),
        (2, 0, [(2, 2900, "See you at seven"), (-1, 2890, "I'll bring the camera")]),
        (3, 0, [(-1, 4300, "Is the lake path open again?"), (3, 4200, "Since Saturday, yes"), (-2, 4100, "This one could not be sent")]),
        (4, 0, [(4, 11000, "Sunday, 8 am, the old bridge")]),
    ]

    private static let attachments: [(talk: Int, author: Int, minutes: Int32, file: String, width: Int32, height: Int32, text: String)] = [
        (0, -1, 10, "photo.png", 1920, 1200, "The same build on Linux"), (0, 0, 8, "photo.jpg", 512, 512, ""), (0, 0, 6, "sticker.webp", 64, 48, ""), (0, 0, 5, "sticker.tgs", 512, 512, ""), (0, 0, 5, "sticker.webm", 101, 75, ""), (0, -1, 4, "video.mp4", 320, 180, "And a video"),
        (1, 1, 70, "blurred.png", 1920, 1200, "Still loading"), (1, 1, 60, "animation.mp4", 320, 180, ""), (1, -1, 50, "animation.gif", 64, 48, "An old one"),
        (2, 2, 2800, "voice.ogg", 0, 0, ""), (2, -1, 2790, "voice.ogg", 0, 0, ""), (2, 2, 2700, "music.mp3", 0, 0, ""), (2, 2, 2600, "round.mp4", 320, 320, ""), (2, -1, 2500, "video.mp4", 320, 180, ""),
        (3, 3, 4000, "notes.txt", 0, 0, ""), (3, 3, 3900, "panorama, the lake path from the north side.png", 0, 0, "The full size picture"), (3, 3, 3800, "survey.zip", 0, 0, ""), (3, -1, 3700, "notes.txt", 0, 0, ""),
    ]
    private static let calls: [(talk: Int, author: Int, minutes: Int32, action: TelegramMediaActionType)] = [
        (0, -1, 200, .phoneCall(callId: 1, discardReason: .hangup, duration: 312, isVideo: false)), (1, 1, 1600, .phoneCall(callId: 2, discardReason: .missed, duration: nil, isVideo: false)),
        (1, 1, 1600, .phoneCall(callId: 3, discardReason: .missed, duration: nil, isVideo: false)), (2, 2, 2950, .phoneCall(callId: 4, discardReason: .hangup, duration: 45, isVideo: true)),
        (3, -1, 4350, .phoneCall(callId: 5, discardReason: .missed, duration: nil, isVideo: false)), (4, 4, 12000, .conferenceCall(.init(callId: 6, duration: 600, flags: [], otherParticipants: []))),
    ]
    static let emoji: Int64 = 8902
    private static let portrait: Int64 = 8900, thumbsUp: Int64 = 8901
    private static let extras: [(id: Int64, file: String)] = [(portrait, "photo.jpg"), (thumbsUp, "thumbsup.tgs"), (emoji, "diamond.tgs"), (emoji + 1, "sticker.tgs"), (emoji + 2, "emoji.webm")]
    private static let tiny = Data(base64Encoded: "ARkozrexmuIy8ezbnHLYp76dPGpZtmB1w2a0NGkRbRgzAfOTz+FWbplaJynIwOcUCuc+YwO5ppVfXNTytkMCoH0FDEzqFCRxbfwzTYFY47Zop7xbFzvRvYGikMu6fqKWkJRo2Yk5yDU0mrQS7g0DYIx1FZFFAF/7TZEcwzf99Cq00waQmIFU7A8moaKAFJJopKKAPw==")

    private static func file(_ id: Int64, _ type: String, space: Int32 = Namespaces.Media.LocalFile, resource: Int64? = nil, preview: TelegramMediaImageRepresentation? = nil, _ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: space, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: resource ?? id), previewRepresentations: preview.map { [$0] } ?? [], videoThumbnails: [], immediateThumbnailData: nil,
                          mimeType: type, size: nil, attributes: attributes, alternativeRepresentations: [])
    }

    private static let remote: Set = ["blurred", "panorama", "survey"]
    private static var samples = URL(fileURLWithPath: ".")

    private static func sample(_ file: String) -> Data? { try? Data(contentsOf: samples.appendingPathComponent(file.hasPrefix("panorama") ? "photo.png" : file)) }

    private static func document(_ id: Int64, _ name: String, _ type: String) -> TelegramMediaFile {
        let size = Int64(sample(name)?.count ?? 48_300_000)
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id, size: size), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                                 mimeType: type, size: size, attributes: [.FileName(fileName: name)], alternativeRepresentations: [])
    }

    static func serve(_ account: Account) {
        account.postbox.mediaBox.fetchResource = { resource, _, _ in
            let index = Int((resource as? LocalFileMediaResource)?.fileId ?? 0) - 9000
            guard attachments.indices.contains(index), !attachments[index].file.hasPrefix("blurred") else { return .never() }
            guard let data = sample(attachments[index].file) else { return .fail(.generic) |> delay(1, queue: .mainQueue()) }
            return Signal { subscriber in
                var offset = 0
                let timer = SwiftSignalKit.Timer(timeout: 0.05, repeat: true, completion: {
                    let part = Data(data[offset ..< min(data.count, offset + data.count / 60 + 1)]), complete = offset + part.count == data.count
                    subscriber.putNext(.dataPart(resourceOffset: Int64(offset), data: part, range: 0 ..< Int64(part.count), complete: complete))
                    offset += part.count
                    if complete { subscriber.putCompletion() }
                }, queue: .mainQueue())
                timer.start()
                return ActionDisposable { timer.invalidate() }
            }
        }
    }

    private static func image(_ id: Int64, _ size: PixelDimensions) -> TelegramMediaImageRepresentation {
        TelegramMediaImageRepresentation(dimensions: size, resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil)
    }

    private static func attachment(_ index: Int) -> Media {
        let item = attachments[index], id = Int64(9000 + index), size = PixelDimensions(width: item.width, height: item.height), kind = item.file.split { ".,".contains($0) }.map(String.init)
        func video(_ flags: TelegramMediaVideoFlags = []) -> TelegramMediaFileAttribute { .Video(duration: 4, size: size, flags: flags, preloadSize: nil, coverTime: nil, videoCodec: nil) }
        switch kind[0] {
        case "video": return file(id, "video/mp4", preview: image(id + 100, size), [video()])
        case "round": return file(id, "video/mp4", [video(.instantRoundVideo)])
        case "animation": return file(id, kind[1] == "gif" ? "image/gif" : "video/mp4", kind[1] == "gif" ? [.Animated, .ImageSize(size: size)] : [.Animated, video()])
        case "sticker": return file(id, ["tgs": "application/x-tgsticker", "webm": "video/webm"][kind[1]] ?? "image/webp", [.FileName(fileName: item.file), .Sticker(displayText: "", packReference: nil, maskData: nil), .ImageSize(size: size)])
        case "voice": return file(id, "audio/ogg", [.Audio(isVoice: true, duration: 2, title: nil, performer: nil, waveform: Data((0 ..< 63).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ $0 &* $0) }))])
        case "music": return file(id, "audio/mpeg", [.FileName(fileName: item.file), .Audio(isVoice: false, duration: 1, title: "Morning Tone", performer: "Alex Sample", waveform: nil)])
        case "notes": return document(id, item.file, "text/plain")
        case "panorama": return document(id, item.file, "image/png")
        case "survey": return document(id, item.file, "application/zip")
        default:
            return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [image(id, size)], immediateThumbnailData: tiny, reference: nil, partialReference: nil, flags: [])
        }
    }

    private static func animate(_ transaction: Transaction) {
        func sticker(_ id: Int64, _ space: Int32, _ attribute: TelegramMediaFileAttribute, type: String = "application/x-tgsticker") -> TelegramMediaFile {
            file(id, type, space: space, [.FileName(fileName: "sticker.tgs"), attribute, .ImageSize(size: PixelDimensions(width: 512, height: 512))])
        }
        for (id, type) in [(emoji, "application/x-tgsticker"), (emoji + 1, "application/x-tgsticker"), (emoji + 2, "video/webm")] {
            transaction.storeMediaIfNotPresent(media: sticker(id, Namespaces.Media.CloudFile, .CustomEmoji(isPremium: false, isSingleColor: false, alt: "💎", packReference: nil), type: type))
        }
        let pack = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudAnimatedEmoji, id: 0)
        let info = StickerPackCollectionInfo(id: pack, flags: [], accessHash: 0, title: "Emoji", shortName: "emoji", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 1, count: 1)
        let item = StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: thumbsUp), file: sticker(thumbsUp, Namespaces.Media.CloudFile, .Sticker(displayText: "👍", packReference: nil, maskData: nil)), indexKeys: [MemoryBuffer(data: Data("👍".utf8))])
        transaction.replaceItemCollections(namespace: pack.namespace, itemCollections: [(pack, info, [item])])
        let stickers = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 21)
        let files = [("👍", thumbsUp), ("🦆", emoji + 1), ("👍", emoji), ("👍", emoji + 1), ("👍", thumbsUp), ("👍", emoji), ("👍", thumbsUp), ("👍", emoji + 1)].enumerated().map { index, look in
            StickerPackItem(index: ItemCollectionItemIndex(index: Int32(index), id: Int64(21_000 + index)), file: file(Int64(21_000 + index), "application/x-tgsticker", space: Namespaces.Media.CloudFile, resource: look.1, [.FileName(fileName: "sticker.tgs"),
                .Sticker(displayText: look.0, packReference: .id(id: 21, accessHash: 0), maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))]), indexKeys: [MemoryBuffer(data: Data(look.0.utf8))])
        }
        let summary = StickerPackCollectionInfo(id: stickers, flags: [], accessHash: 0, title: "Good Job", shortName: "goodjob", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 1, count: Int32(files.count))
        transaction.replaceItemCollections(namespace: stickers.namespace, itemCollections: [(stickers, summary, files)])
        transaction.updatePeersInternal([finder]) { $1 }
    }

    private static let finder = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(14)), accessHash: .personal(14), firstName: "Finder", lastName: nil, username: "find", phone: nil, photo: [],
                                             botInfo: BotUserInfo(flags: [], inlinePlaceholder: "Search"), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                                             profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)

    static func inlineBot(_ name: String) -> TelegramUser? { name.lowercased() == finder.addressName ? finder : nil }

    static func inline(_ bot: PeerId, _ peer: PeerId, _ query: String, _ offset: String) -> ChatContextResultCollection {
        let start = Int(offset) ?? 0, isGrid = !query.hasPrefix("article"), looks = attachments.indices.filter { attachments[$0].file.hasPrefix("animation") || attachments[$0].file == "photo.png" || attachments[$0].file == "photo.jpg" }
        let results = (start ..< start + 20).map { index -> ChatContextResult in
            let media = attachment(looks[index % looks.count]), file = media as? TelegramMediaFile
            let copy = file.map { TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: Int64(9400 + index)), partialReference: nil, resource: $0.resource, previewRepresentations: $0.previewRepresentations, videoThumbnails: [], immediateThumbnailData: nil,
                                                    mimeType: $0.mimeType, size: $0.size, attributes: $0.attributes, alternativeRepresentations: []) }
            let message: ChatContextResultMessage = isGrid ? .auto(caption: "", entities: nil, replyMarkup: nil) : .text(text: "Article \(index + 1)", entities: nil, richText: nil, disableUrlPreview: true, previewParameters: nil, replyMarkup: nil)
            return .internalReference(ChatContextResult.InternalReference(queryId: 1, id: "\(index)", type: isGrid ? file == nil ? "photo" : "gif" : "article", title: isGrid ? nil : "Article \(index + 1)", description: isGrid ? nil : "What the lake looks like in spring",
                                                                          image: index % 3 == 2 && !isGrid ? nil : media as? TelegramMediaImage, file: isGrid ? copy : nil, message: message))
        }
        return ChatContextResultCollection(botId: bot, peerId: peer, query: query, geoPoint: nil, queryId: 1, nextOffset: start < 40 ? "\(start + 20)" : nil, presentation: isGrid ? .media : .list,
                                           switchPeer: query.isEmpty ? try? JSONDecoder().decode(ChatContextResultSwitchPeer.self, from: Data(#"{"text":"Choose what to search","startParam":"settings"}"#.utf8)) : nil, webView: nil, results: results, cacheTimeout: 0)
    }

    static func user(_ id: Int64, _ name: String, phone: String? = nil, username: String? = nil, online: Bool = false, photo: Int64? = nil, isBot: Bool = false) -> (peer: TelegramUser, online: Bool) {
        let parts = name.split(separator: " ", maxSplits: 1).map(String.init)
        return (TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)), accessHash: .personal(id), firstName: parts[0], lastName: parts[1], username: username,
                             phone: phone, photo: photo.map { [image($0, PixelDimensions(width: 160, height: 160))] } ?? [], botInfo: isBot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                             profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil), online)
    }

    private static let seen: [Int64: Int32] = [4: 300, 6: 86_400]
    static let blocked = [people[4].peer.id]

    static func importContact(_ phone: String, _ postbox: Postbox) -> Signal<PeerId?, NoError> {
        let digits = phone.filter(\.isNumber)
        return postbox.transaction { transaction in
            guard let person = (accounts + people).first(where: { $0.peer.phone == digits })?.peer else { return nil }
            transaction.updatePeersInternal([person]) { $1 }
            transaction.replaceContactPeerIds(transaction.getContactPeerIds().union([person.id]))
            return person.id
        } |> delay(0.3, queue: .mainQueue())
    }

    private static let devices: [(id: String, model: String, app: String, apiId: Int32, version: String, platform: String, system: String, place: String, minutes: Int32)] = [
        ("0", "Portable client", "Telegram Portable", 1, "12.0", "Desktop", "", "Oslo", 0), ("21", "Pixel 9", "Telegram Android", 6, "12.4", "Android", "SDK 36", "Oslo", 42),
        ("22", "MacBook Air", "Telegram for macOS", 2834, "12.4", "macOS", "15.2", "Bergen", 1900),
    ]

    struct WebSession: Equatable {
        let id: String
        let bot: TelegramUser
        let domain: String
        let browser: String
        let platform: String
        let ip: String
        let region: String
        let dateActive: Int32
    }

    static let webSessions: [WebSession] = {
        let now = Int32(Date().timeIntervalSince1970)
        return [
            WebSession(id: "401", bot: user(401, "Telegram Translations").peer, domain: "translations.telegram.org", browser: "Firefox", platform: "Linux", ip: "192.0.2.41", region: "Oslo, Norway", dateActive: now - 1800),
            WebSession(id: "402", bot: user(402, "Fragment Bot").peer, domain: "fragment.com", browser: "Chrome", platform: "Windows", ip: "192.0.2.42", region: "Bergen, Norway", dateActive: now - 86_400),
        ]
    }()

    static let sessions: Value = {
        let now = Int32(Date().timeIntervalSince1970)
        return LoomAppData.sessionList(loading: false, sessions: devices.map {
            LoomAppData.sessionRow(id: $0.id, current: $0.id == "0", deviceModel: $0.model, appName: $0.app, apiId: $0.apiId, appVersion: $0.version, platform: $0.platform, systemVersion: $0.system, ip: "192.0.2.\($0.minutes % 200 + 1)",
                                   country: "Norway", activityDate: now - $0.minutes * 60, passwordPending: false, simBindPrimary: false)
        }, deviceModel: nil, ttlDays: 180, monochrome: false, customName: nil, limit: 32)
    }()

    static func session(_ id: String) -> Value {
        guard let device = devices.first(where: { $0.id == id }) else { return .null }
        let now = Int32(Date().timeIntervalSince1970)
        return LoomAppData.sessionDetails(device: device.model, renamedDevice: nil, customName: nil, limit: 32, monochrome: false, app: device.app, apiId: device.apiId, version: device.version, platform: device.platform,
                                          system: device.system, official: true, ip: "192.0.2.\(device.minutes % 200 + 1)", country: "Norway", region: device.place, secret: true, calls: true, activityDate: now - device.minutes * 60,
                                          creationDate: now - 8_000_000, languageCode: ClientLanguage.system.identifier, simBindPrimary: false)
    }

    static let privacy: AccountPrivacySettings = {
        let everybody = SelectivePrivacySettings.enableEveryone(disableFor: [:])
        let contacts = SelectivePrivacySettings.enableContacts(enableFor: [:], disableFor: [:], enableForPremium: false, enableForBots: false)
        let nobody = SelectivePrivacySettings.disableEveryone(enableFor: [:], enableForCloseFriends: false, enableForPremium: false, enableForBots: false)
        func listed(_ indexes: Int...) -> [PeerId: SelectivePrivacyPeer] { Dictionary(uniqueKeysWithValues: indexes.map { (people[$0].peer.id, SelectivePrivacyPeer(peer: people[$0].peer, participantCount: nil)) }) }
        let seen = SelectivePrivacySettings.enableContacts(enableFor: listed(4), disableFor: listed(1, 2), enableForPremium: false, enableForBots: false)
        let invited = SelectivePrivacySettings.enableContacts(enableFor: listed(0), disableFor: [:], enableForPremium: true, enableForBots: false)
        return AccountPrivacySettings(presence: seen, groupInvitations: invited, voiceCalls: contacts, voiceCallsP2P: contacts, profilePhoto: everybody, forwards: everybody, phoneNumber: nobody, phoneDiscoveryEnabled: true,
                                      voiceMessages: everybody, bio: everybody, birthday: contacts, giftsAutoSave: contacts, noPaidMessages: everybody, savedMusic: everybody, globalSettings: .default, accountRemovalTimeout: 47_347_200,
                                      messageAutoremoveTimeout: nil)
    }()

    static func fill(_ transaction: Transaction, own: (peer: TelegramUser, online: Bool)) {
        let now = Int32(Date().timeIntervalSince1970)
        let group = TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7)), title: "Design Review", photo: [], participantCount: 6, role: .member,
                                  membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: now - 900_000, version: 1)
        transaction.updatePeersInternal([own.peer, group, news, bot] + people.map(\.peer)) { $1 }
        transaction.updateCurrentPeerNotificationSettings(exceptions.settings)
        let members = CachedGroupParticipants(participants: [.creator(id: people[0].peer.id, rank: nil), .admin(id: people[2].peer.id, invitedBy: people[0].peer.id, invitedAt: now, rank: nil)]
            + ([own] + [people[1], people[3], people[4]]).map { .member(id: $0.peer.id, invitedBy: people[0].peer.id, invitedAt: now, rank: nil) }, version: 1)
        transaction.updatePeerCachedData(peerIds: [group.id, people[0].peer.id]) { id, _ -> CachedPeerData? in
            if id == group.id { return CachedGroupData().withUpdatedAbout("Layouts, spacing and colours for every screen.").withUpdatedParticipants(members) }
            return CachedUserData().withUpdatedAbout("Type, grids and long walks").withUpdatedBirthday(TelegramBirthday(day: 14, month: 5, year: nil))
        }
        let presences = [own] + people
        transaction.updatePeerPresencesInternal(presences: Dictionary(uniqueKeysWithValues: presences.map { ($0.peer.id, TelegramUserPresence(status: $0.online ? .present(until: now + 86_400) : seen[$0.peer.id.id._internalGetInt64Value()].map { .present(until: now - $0) } ?? .recently(isHidden: false), lastActivity: $0.online ? now : now - 3_600)) }), merge: { $1 })
        transaction.replaceContactPeerIds(Set(people.map(\.peer.id)))
        for (name, id) in [("mira", people[0].peer.id), ("cloud_diary_sample", ClientSampleChannels.diary.id), ("kite_helper_bot", bot.id)] {
            let place = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.resolvedByNamePeers, key: CachedResolvedByNamePeer.key(name: name))
            if let entry = CodableEntry(CachedResolvedByNamePeer(peerId: id, timestamp: now)) { transaction.putItemCacheEntry(id: place, entry: entry) }
        }
        transaction.replaceChatListHole(groupId: .root, index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1), hole: nil)
        animate(transaction)
        var id: Int32 = 300
        for talk in talks {
            let peer = talk.peer == 100 ? group.id : people[talk.peer].peer.id
            var stored: [StoreMessage] = []
            for call in calls where call.talk == talk.peer {
                id += 1
                stored.append(self.call(MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id), from: call.author < 0 ? own.peer.id : peer, incoming: call.author >= 0, at: now - call.minutes * 60, call.action))
            }
            for line in talk.lines {
                id += 1
                let author = line.author < 0 ? own.peer.id : people[line.author].peer.id
                stored.append(StoreMessage(id: MessageId(peerId: peer, namespace: line.author == -2 ? Namespaces.Message.Local : Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                                           timestamp: now - line.minutes * 60, flags: line.author == -2 ? [.Failed] : line.author < 0 ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: author, text: line.text,
                                           attributes: [], media: []))
            }
            for index in attachments.indices where attachments[index].talk == talk.peer {
                id += 1
                let item = attachments[index], author = item.author < 0 ? own.peer.id : people[item.author].peer.id, media = [attachment(index)]
                stored.append(StoreMessage(id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                                           timestamp: now - item.minutes * 60, flags: item.author < 0 ? [] : [.Incoming], tags: ClientSampleChannels.tags(media), globalTags: [], localTags: [], forwardInfo: nil, authorId: author, text: item.text,
                                           attributes: [], media: media))
            }
            if talk.peer == 100 { stored += detailed(group: peer, now: now, before: stored.count, accountId: own.peer.id) }
            keep(stored, in: peer, last: id, unread: talk.unread, transaction)
        }
        keep([], in: bot.id, last: 0, transaction)
        plan(transaction, now: now, own: own.peer.id)
        ClientSampleChannels.fill(transaction, now: now)
        sort(transaction, now, own: own.peer.id)
        fillInteractive(transaction, own: own.peer, people: people.map(\.peer), now: now)
    }

    static func call(_ id: MessageId, from author: PeerId, incoming: Bool, at time: Int32, _ action: TelegramMediaActionType) -> StoreMessage {
        let media = [TelegramMediaAction(action: action)], tags = tagsForStoreMessage(incoming: incoming, attributes: [], media: media, textEntities: nil, isPinned: false)
        return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: time, flags: incoming ? [.Incoming] : [], tags: tags.0, globalTags: tags.1, localTags: [], forwardInfo: nil,
                            authorId: author, text: "", attributes: [], media: media)
    }

    static func keep(_ stored: [StoreMessage], in peer: PeerId, last id: Int32, unread: Int32 = 0, _ transaction: Transaction) {
        let _ = transaction.addMessages(stored, location: .UpperHistoryBlock)
        transaction.closeHistoryRange(peerId: peer, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max - 1)
        transaction.updatePeerChatListInclusion(peer, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        transaction.resetIncomingReadStates([peer: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: id - unread, maxOutgoingReadId: id, maxKnownId: id, count: unread, markedUnread: false)]])
    }

    private static func detailed(group: PeerId, now: Int32, before: Int, accountId: PeerId) -> [StoreMessage] {
        func message(_ id: Int32, _ author: Int, _ minutes: Int32, _ text: String, _ marks: [(String, MessageTextEntityType)] = [], reply: Int32? = nil, forward: Peer? = nil, action: TelegramMediaActionType? = nil, edited: Bool = false) -> StoreMessage {
            let entities = marks.compactMap { part, type -> MessageTextEntity? in
                let range = (text as NSString).range(of: part)
                return range.location == NSNotFound ? nil : MessageTextEntity(range: range.location ..< range.location + range.length, type: type)
            }
            var attributes: [MessageAttribute] = entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)]
            if let reply { attributes.append(ReplyMessageAttribute(messageId: MessageId(peerId: group, namespace: Namespaces.Message.Cloud, id: reply), threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)) }
            if edited { attributes.append(EditedMessageAttribute(date: now - minutes * 60 + 30, isHidden: false)) }
            let source = forward.map { StoreMessageForwardInfo(authorId: $0.id, sourceId: $0.id, sourceMessageId: nil, date: now - 90_000, authorSignature: nil, psaType: nil, flags: []) }
            let media: [Media] = action.map { [TelegramMediaAction(action: $0)] } ?? [], flags: StoreMessageFlags = author < 0 ? [] : [.Incoming]
            let writer: PeerId = author < 0 ? accountId : people[author].peer.id, place = MessageId(peerId: group, namespace: Namespaces.Message.Cloud, id: id)
            return StoreMessage(id: place, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: now - minutes * 60, flags: flags, tags: ClientSampleChannels.tags(media, attributes), globalTags: [], localTags: [],
                                forwardInfo: source, authorId: writer, text: text, attributes: attributes, media: media)
        }
        let topics = ["Spacing on the login page", "The badge colour", "Icons for the menu", "Contrast at night", "The empty search", "Wording of the error"]
        let older = (0 ..< 150).map { (index: Int) -> StoreMessage in
            let link = "https://telegram.org/faq#\(index + 1)"
            let ending: String = index % 3 == 0 ? ": fixed in the last build, please check once more" : index % 3 == 1 ? ", see " + link : ", note \(index + 1)"
            let author: Int = index % 4 == 3 ? -1 : index % 5
            return message(Int32(index + 1), author, Int32(30_000 - index * 190), topics[index % topics.count] + ending, [(link, .Url)])
        }
        let recent: [StoreMessage] = [
            message(201, 0, 296, "", action: .titleUpdated(title: "Design Review")),
            message(202, 0, 295, "Bold, italic, struck and mono all come from entities. The notes are here, or ask @mira about #spacing.",
                    [("Bold", .Bold), ("italic", .Italic), ("struck", .Strikethrough), ("mono", .Code), ("notes", .TextUrl(url: "https://telegram.org/faq")), ("@mira", .Mention), ("#spacing", .Hashtag)]),
            message(203, 3, 290, "Rounded corners are final now\nDoes that include the sheets?", [("Rounded corners are final now", .BlockQuote(isCollapsed: false))], reply: 202),
            message(204, -1, 285, "They do. Same line of code:\nlet radius = 14", [("let radius = 14", .Pre(language: "swift"))], reply: 203, edited: true),
            message(205, 2, 200, "New layouts are out for every size", forward: news),
            message(207, 1, 198, "Diamonds 💎, a duck 🦆 and a video 🎬 move inside the text", [("💎", .CustomEmoji(stickerPack: nil, fileId: emoji)), ("🦆", .CustomEmoji(stickerPack: nil, fileId: emoji + 1)), ("🎬", .CustomEmoji(stickerPack: nil, fileId: emoji + 2))]),
            message(206, 2, 199, "", reply: 205, action: .pinnedMessageUpdated),
        ]
        return older + recent
    }

    private static let news = channel(8, "Layout News", .broadcast(TelegramChannelBroadcastInfo(flags: [])), status: .left)

    static func channel(_ id: Int64, _ title: String, _ info: TelegramChannelInfo, status: TelegramChannelParticipationStatus = .member, flags: TelegramChannelFlags = []) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)), accessHash: .personal(id), title: title, username: nil, photo: [], creationDate: 0, version: 0,
                        participationStatus: status, info: info, flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [],
                        storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
                        verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    static func adopt(_ account: UnauthorizedAccount, _ session: ClientSession, samples: URL) -> Signal<Void, NoError> {
        self.samples = samples
        var files = extras
        for index in attachments.indices where !remote.contains(where: attachments[index].file.hasPrefix) {
            files.append((Int64(9000 + index), attachments[index].file))
            if attachments[index].file.hasPrefix("video") { files.append((Int64(9100 + index), "video.jpg")) }
        }
        files += ClientSampleChannels.files
        for (id, file) in files {
            if let data = sample(file) { account.postbox.mediaBox.storeResourceData(LocalFileMediaResource(fileId: id).id, data: data, synchronous: true) }
        }
        return session.activeAccounts |> take(1) |> mapToSignal { active in
            let ids = Set(active.accounts.map { $0.1.peerId })
            guard let own = accounts.first(where: { !ids.contains($0.peer.id) }) else { return .complete() }
            if active.accounts.isEmpty {
                let _ = updateProxySettingsInteractively(accountManager: session.manager) { _ in proxySettings }.start()
            }
            return session.adopt(account, as: own.peer.id) { fill($0, own: own) }
        }
    }
}
