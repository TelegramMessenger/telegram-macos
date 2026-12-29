import XCTest
@testable import ChatHistoryModel
@testable import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils

final class ChatHistoryProjectionTests: ChatUITestCase {
    private let accountId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(100))
    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(201))

    override func setUp() {
        super.setUp()
        saveEffects()
    }

    private func makeUser(_ id: EnginePeer.Id, name: String = "Alice", botFlags: BotUserInfoFlags = []) -> TelegramUser {
        TelegramUser(id: id, accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: botFlags.isEmpty ? nil : BotUserInfo(flags: botFlags, inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func makeChannel(_ id: EnginePeer.Id, broadcast: Bool = true, participation: TelegramChannelParticipationStatus = .member, creationDate: Int32 = 1005, restriction: PeerAccessRestrictionInfo? = nil) -> TelegramChannel {
        TelegramChannel(id: id, accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: creationDate, version: 0, participationStatus: participation, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: [], restrictionInfo: restriction, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func makeEntry(_ id: Int32, peerId: EnginePeer.Id? = nil, timestamp: Int32 = 1000, flags: EngineMessage.Flags = [.Incoming], author: EngineRawPeer? = nil, text: String = "Message", attributes: [EngineMessage.Attribute] = [], media: [EngineRawMedia] = [], forwardInfo: EngineMessage.ForwardInfo? = nil, threadId: Int64? = nil, groupInfo: EngineMessage.GroupInfo? = nil, peers: [EnginePeer.Id: EngineRawPeer] = [:], associatedMessages: [EngineMessage.Id: EngineRawMessage] = [:], isRead: Bool = true) -> EngineRawMessageHistoryEntry {
        let pid = peerId ?? self.peerId
        var allPeers = peers
        if let author { allPeers[author.id] = author }
        let msg = EngineRawMessage(stableId: UInt32(id), stableVersion: 0, id: EngineMessage.Id(peerId: pid, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: groupInfo.map { Int64($0.stableId) }, groupInfo: groupInfo, threadId: threadId, timestamp: timestamp, flags: flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: forwardInfo, author: author, text: text, attributes: attributes, media: media, peers: EngineSimpleDictionary(allPeers), associatedMessages: EngineSimpleDictionary(associatedMessages), associatedMessageIds: Array(associatedMessages.keys), associatedMedia: [:], associatedThreadInfo: threadId == nil ? nil : .init(title: "Thread", icon: nil, iconColor: 0, isClosed: false), associatedStories: [:])
        return EngineRawMessageHistoryEntry(message: msg, isRead: isRead, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
    }

    private func wrap(_ message: EngineRawMessage, isRead: Bool = true) -> EngineRawMessageHistoryEntry {
        EngineRawMessageHistoryEntry(message: message, isRead: isRead, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
    }

    private func history(_ timestamps: [Int32], album: Range<Int>? = nil, topics: [Int64]? = nil, peer: EnginePeer.Id? = nil) -> [EngineRawMessageHistoryEntry] {
        timestamps.enumerated().map { index, ts in
            let grouped = album?.contains(index) == true
            let media: [EngineRawMedia] = grouped ? [TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: Int64(index + 1)), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])] : []
            return makeEntry(Int32(index + 1), peerId: peer, timestamp: ts, media: media, threadId: topics?[index], groupInfo: grouped ? EngineMessage.GroupInfo(stableId: 1) : nil, isRead: index == 0)
        }
    }

    private func readFlags(_ entries: [ChatHistoryEntry]) -> [Bool] {
        entries.compactMap { if case let .MessageEntry(_, _, read, _, _, _, _) = $0 { return read }; return nil }
    }

    func testTimestampBoundsClockCorrectionsSponsoredAndServiceNotices() throws {
        let bounds = history([Int32.min, Int32.min + 1, 0, Int32.max])
        XCTAssertTrue(shouldMergeBubbles(upper: bounds[0].message, lower: bounds[1].message, accountPeerId: accountId))
        XCTAssertFalse(shouldMergeBubbles(upper: bounds[0].message, lower: bounds[2].message, accountPeerId: accountId))
        XCTAssertFalse(shouldMergeBubbles(upper: bounds[3].message, lower: bounds[0].message, accountPeerId: accountId))

        let minDate = messageEntries(history([.min]), dayGrouping: true)
        XCTAssertEqual(minDate.map(\.index.timestamp), [.min, .min])
        guard case .DateEntry = minDate.first else { return XCTFail() }
        XCTAssertEqual(minDate.last?.message?.timestamp, .min)

        let page = history([1000, 1010, 1020])
        let dynamic = history([0, 0, 0, 1010])[3].message
        for diff: TimeInterval in [-120, 0, 120] {
            let rows = messageEntries(page, includeBottom: true, timeDifference: diff, adMessage: dynamic, dynamicAdMessages: [dynamic])
            XCTAssertEqual(rows.prefix(4).compactMap { $0.message?.id.id }, [1, 2, 4, 3])
            let inserted = try XCTUnwrap(rows.first { $0.message === dynamic })
            XCTAssertEqual(inserted.index.timestamp, 1010 - Int32(diff))
            XCTAssertEqual(inserted.message?.timestamp, 1010)
            guard rows.count == 7, case .empty = rows[4], case .MessageEntry = rows[5], case .bottom = rows[6] else { return XCTFail() }
        }

        let pending = PendingProcessingMessageAttribute(approximateCompletionTime: 1100)
        let suggested = SuggestedPostMessageAttribute(amount: nil, timestamp: nil, state: .accepted)
        let outcome = TelegramMediaDice.GameOutcome(seed: Data([1]), tonAmount: 1_000_000_000)
        let base = history([1000, 1010, 1020, 1030, 1040])
        let video = base[0].message.withUpdatedAttributes([pending])
        let dice = base[1].message.withUpdatedMedia([TelegramMediaDice(emoji: "🎲", value: 6, gameOutcome: outcome)])
        let twoRows = messageEntries([wrap(video), wrap(dice)])
        XCTAssertEqual(Set(twoRows.map(\.stableId)).count, 4)
        XCTAssertEqual(twoRows.map(\.stableId), (messageEntries([wrap(video)]) + messageEntries([wrap(dice)])).map(\.stableId))
        let suggestedVideo = video.withUpdatedAttributes([pending, suggested])
        let combined = messageEntries([wrap(suggestedVideo), wrap(dice)])
        XCTAssertEqual(Set(combined.map(\.stableId)).count, 5)
        XCTAssertEqual(combined.dropFirst().map(\.stableId), twoRows.map(\.stableId))
        let high = messageEntries([wrap(suggestedVideo.withUpdatedStableId(.max)), wrap(dice.withUpdatedStableId(.max - 1))])
        XCTAssertEqual(Set(high.map(\.stableId)).count, 5)
        XCTAssertEqual(high.filter { !$0.isFakeMessage }.compactMap { $0.message?.stableId }, [UInt32.max, UInt32.max - 1])

        for ts: Int32 in [.min + 1, .min, .max] {
            let msg = history([ts])[0].message.withUpdatedAttributes([suggested])
            let rows = messageEntries([wrap(msg)], timeDifference: ts == .max ? -1 : 1)
            let bound: Int32 = ts == .max ? .max : .min
            XCTAssertEqual(rows.map(\.isFakeMessage), [true, false])
            XCTAssertEqual(rows.map(\.index.timestamp), [bound, bound])
            XCTAssertEqual(rows.compactMap { $0.message?.timestamp }, [Int32(clamping: Int64(ts) - 1), ts])
        }

        let servicePage = [
            base[0],
            wrap(base[1].message.withUpdatedAttributes([pending])),
            wrap(base[2].message.withUpdatedMedia([TelegramMediaDice(emoji: "🎲", value: 6, gameOutcome: outcome)])),
            wrap(base[3].message.withUpdatedAttributes([suggested])),
            base[4]
        ]
        for correction: Int32 in [-60, 0, 60] {
            let rows = messageEntries(servicePage, timeDifference: TimeInterval(correction), accountPeerId: accountId)
            XCTAssertEqual(rows.compactMap { $0.message?.id.id }, [1, 2, 2, 3, 3, 4, 4, 5])
            XCTAssertEqual(rows.map(\.isFakeMessage), [false, true, false, false, true, true, false, false])
            XCTAssertEqual(rows.map(\.index.timestamp), [1000, 1010, 1010, 1020, 1020, 1029, 1030, 1040].map { $0 - correction })
            XCTAssertEqual(rows.compactMap { $0.message?.timestamp }, [1000, 1010, 1010, 1020, 1020, 1029, 1030, 1040])
        }
    }

    func testChannelJoinTopicsPendingEditsSearchAndUnreadDivider() throws {
        let channelId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(202))
        let channel = makeChannel(channelId, creationDate: 1005)
        for album: Range<Int>? in [nil, 1 ..< 3] {
            let page = history([1000, 1010, 1020], album: album, peer: channelId)
            for correction: Int32 in [-30, 0, 30] {
                let rows = messageEntries(page, location: .peer(channelId), timeDifference: TimeInterval(correction), groupingPhotos: true, peer: channel, includeJoin: true, accountPeerId: accountId)
                XCTAssertEqual(rows.flatMap(\.messages).map(\.timestamp), [1000, 1005, 1010, 1020])
                XCTAssertEqual(rows.map(\.index.timestamp), (album == nil ? [1000, 1005, 1010, 1020] : [1000, 1005, 1020]).map { $0 - correction })
            }
            XCTAssertEqual(messageEntries([page[0]], location: .peer(channelId), groupingPhotos: true, peer: channel, includeJoin: true, laterId: page[1].message.index, accountPeerId: accountId).flatMap(\.messages).map(\.timestamp), [1000])
            XCTAssertEqual(messageEntries([page[0]], location: .peer(channelId), groupingPhotos: true, peer: channel, includeJoin: true, accountPeerId: accountId).flatMap(\.messages).map(\.timestamp), [1000, 1005])
            XCTAssertEqual(messageEntries(Array(page.dropFirst()), location: .peer(channelId), groupingPhotos: true, peer: channel, includeJoin: true, accountPeerId: accountId).flatMap(\.messages).map(\.timestamp), [1010, 1020])
        }

        let times: [Int32] = [1000, 1010, 1020, 1030]
        for album in [0 ..< 1, 0 ..< 2, 0 ..< 3] {
            let input = history(times, album: album, topics: times.indices.map { album.contains($0) ? 11 : 22 })
            let rows = messageEntries(input, groupingPhotos: true, monoforumState: .sidebar, accountPeerId: accountId)
            XCTAssertEqual(rows.flatMap(\.messages).map(\.id), input.map { $0.message.id })
            XCTAssertEqual(rows.compactMap { (entry) -> Int64? in if case let .topicSeparator(_, .topic(id, _), _, _) = entry { return id }; return nil }, [22])
            XCTAssertEqual(rows.dropFirst().first?.stableId, .topicSeparator(input[album.upperBound].message.index))
            XCTAssertEqual(messageEntries(input, groupingPhotos: true, accountPeerId: accountId).count, 1 + times.count - album.count)
        }
        let topicInput = history([1000, 1010, 1020], topics: [11, 22, 22])
        for correction: Int32 in [-30, 0, 30] {
            let rows = messageEntries(topicInput, timeDifference: TimeInterval(correction), monoforumState: .sidebar, accountPeerId: accountId)
            XCTAssertEqual(rows.dropFirst().first?.stableId, .topicSeparator(topicInput[1].message.index.withUpdatedTimestamp(1010 - correction)))
            XCTAssertEqual(rows.map(\.index.timestamp), [1000, 1010, 1010, 1020].map { $0 - correction })
        }

        let photo = history([1000], album: 0 ..< 1)[0].message
        let edited = EditedMessageAttribute(date: 1001, isHidden: false)
        let prevEnt = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 7, type: .Italic)])
        let newEnt = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 6, type: .Bold)])
        for above in [false, true] {
            let original = photo.withUpdatedAttributes(above ? [edited, InvertMediaMessageAttribute()] : [edited])
            let input = wrap(original)
            for requested in [false, true] {
                for media: RequestEditMessageMedia in [.keep, .update(.standalone(media: photo.media[0]))] {
                    let update = ChatUpdatingMessageMedia(text: "Caption", entities: newEnt, disableUrlPreview: false, media: media, invertMediaAttribute: requested ? InvertMediaMessageAttribute() : nil, richText: nil, progress: 0.5)
                    let projected = try XCTUnwrap(messageEntries([input], updatingMedia: [photo.id: update], accountPeerId: accountId).first?.message)
                    XCTAssertEqual(projected.attributes.filter { $0 is InvertMediaMessageAttribute }.count, requested ? 1 : 0)
                    XCTAssertEqual(projected.attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.map(\.entities), [newEnt.entities])
                    XCTAssertTrue(projected.attributes.first as? EditedMessageAttribute === edited)
                    XCTAssertEqual(projected.text, "Caption")
                }
            }
            XCTAssertTrue(messageEntries([input]).first?.message === original)
        }
        let withPrev = wrap(photo.withUpdatedAttributes([edited, prevEnt]))
        let entUpdate = ChatUpdatingMessageMedia(text: "Edited", entities: newEnt, disableUrlPreview: false, media: .update(.standalone(media: photo.media[0])), invertMediaAttribute: nil, richText: nil, progress: 0.5)
        XCTAssertEqual(messageEntries([withPrev], updatingMedia: [photo.id: entUpdate], accountPeerId: accountId).first?.message?.attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.map(\.entities), [newEnt.entities])

        let searchInput = history(Array(1000 ..< 1020)).enumerated().map { idx, entry in idx == 2 ? wrap(entry.message.withUpdatedText("")) : entry }
        let hits = stride(from: 0, to: searchInput.count, by: 2).map { searchInput[$0].message.withUpdatedText("Earlier") }
        let otherPeer = searchInput[1].message.withUpdatedId(id: EngineMessage.Id(peerId: accountId, namespace: Namespaces.Message.Cloud, id: 2))
        let local = searchInput[3].message.withUpdatedId(id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Local, id: 4))
        for results in [[], [hits[0]], hits, [otherPeer, hits[0], local] + hits.reversed()] {
            let rows = messageEntries(searchInput, searchState: SearchMessagesResultState("term", results))
            for (entry, row) in zip(searchInput, rows) {
                let found = !entry.message.text.isEmpty && results.contains { $0.id == entry.message.id }
                XCTAssertEqual(row.additionalData.highlightFoundText, found ? HighlightFoundText(query: "term", isMessage: true) : nil)
            }
        }

        let unreadInput = history([1000, 1020])
        let expectedUnread = [unreadInput[0].message.chatStableId, .unread, unreadInput[1].message.chatStableId]
        XCTAssertEqual(messageEntries(unreadInput, maxReadIndex: unreadInput[0].message.index, includeBottom: true, laterId: unreadInput[1].message.index.peerLocalSuccessor()).map(\.stableId), expectedUnread)
        XCTAssertEqual(messageEntries(unreadInput, maxReadIndex: unreadInput[0].message.index, includeBottom: true).map(\.stableId), expectedUnread + [.bottom])
        XCTAssertEqual(messageEntries(unreadInput, maxReadIndex: unreadInput[1].message.index, includeBottom: true).map(\.stableId), unreadInput.map { $0.message.chatStableId } + [.bottom])
    }

    func testDayGroupingHiddenServiceFilteringReadReceiptsAndAlbums() {
        let midnight = Int32(chatDateId(for: 1_700_000_000))
        let full = ChatItemType.Full(rank: nil, rankType: .none, header: .normal)
        let upper = ChatItemType.Short(rank: nil, rankType: .none, header: .normal)
        let lower = ChatItemType.Full(rank: nil, rankType: .none, header: .short)
        for adj: Int32 in [-30, 0, 30] {
            let split = messageEntries(history([midnight - 10 + adj, midnight + 10 + adj]), dayGrouping: true, renderType: .bubble, timeDifference: TimeInterval(adj), accountPeerId: accountId)
            XCTAssertEqual(split.compactMap(\.itemType), [full, full])
            let joined = messageEntries(history([midnight - 10, midnight + 10]), dayGrouping: true, renderType: .bubble, timeDifference: TimeInterval(adj), accountPeerId: accountId)
            XCTAssertEqual(joined.compactMap(\.itemType), adj == 0 ? [full, full] : [upper, lower])
            let start = midnight + adj
            let input = history([start - 10, start, start, start + 1])
            for render: ChatItemRenderType in [.bubble, .list] {
                let page = messageEntries(Array(input.dropFirst()), dayGrouping: true, renderType: render, timeDifference: TimeInterval(adj), accountPeerId: accountId)
                let expanded = messageEntries(input, dayGrouping: true, renderType: render, timeDifference: TimeInterval(adj), accountPeerId: accountId)
                XCTAssertEqual(expanded.dropFirst(2).map(\.stableId), page.map(\.stableId))
                XCTAssertEqual(page.first?.index.timestamp, midnight)
            }
        }

        let migrationInput = history([midnight - 60, midnight + 60])
        let oldId = EngineMessage.Id(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(103)), namespace: Namespaces.Message.Cloud, id: 1)
        XCTAssertEqual(messageEntries([wrap(migrationInput[0].message.withUpdatedId(id: oldId)), migrationInput[1]], dayGrouping: true).dropFirst(2).map(\.stableId), messageEntries([migrationInput[1]], dayGrouping: true).map(\.stableId))

        let topicAction = TelegramMediaAction(action: .topicCreated(title: "Topic", iconColor: 0, iconFileId: nil))
        let readMixed = history([1000, 1010, 1020, 1030, 1040, 1050]).enumerated().map { idx, entry in
            var m = entry.message.withUpdatedFlags(idx == 2 || idx == 4 ? [.Incoming] : [])
            if idx == 4 { m = m.withUpdatedMedia([topicAction]) }
            return wrap(m, isRead: idx == 5)
        }
        XCTAssertEqual(readFlags(messageEntries([])), [])
        XCTAssertEqual(readFlags(messageEntries(readMixed)), [true, true, false, true, false, true])
        let filtered = messageEntries(readMixed, topicCreatorId: accountId)
        XCTAssertEqual(filtered.compactMap { $0.message?.id.id }, [1, 2, 3, 4, 6])
        XCTAssertEqual(readFlags(filtered), [true, true, false, false, true])
        XCTAssertEqual(readFlags(messageEntries(readMixed, customThreadOutgoingReadState: readMixed[0].message.id, topicCreatorId: accountId)), [true, false, false, false, false])

        let fixedInput = history([1000, 1010, 1020])
        let hiddenTopic = fixedInput[0].message.withUpdatedMedia([topicAction])
        XCTAssertEqual(messageEntries([fixedInput[2]], topFixedMessages: [hiddenTopic, fixedInput[1].message], topicCreatorId: accountId).map(\.index), messageEntries([fixedInput[2]], topFixedMessages: [fixedInput[1].message], topicCreatorId: accountId).map(\.index))
        XCTAssertEqual(messageEntries([fixedInput[2]], topFixedMessages: [hiddenTopic], topicCreatorId: accountId).map(\.stableId), messageEntries([fixedInput[2]], topicCreatorId: accountId).map(\.stableId))

        let clear = TelegramMediaAction(action: .historyCleared)
        let actions: [TelegramMediaAction?] = [clear, nil, TelegramMediaAction(action: .channelMigratedFromGroup(title: "Old", groupId: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(101)))), TelegramMediaAction(action: .groupMigratedToChannel(channelId: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(102)))), nil, clear]
        let hiddenMixed = zip(history([1000, 1010, 1020, 1030, 1040, 1050], topics: [1, 1, 2, 3, 3, 4]), actions).map { entry, act in
            wrap(act.map { entry.message.withUpdatedMedia([$0]) } ?? entry.message.withUpdatedFlags([]), isRead: false)
        }
        for render: ChatItemRenderType in [.bubble, .list] {
            for showTopics in [false, true] {
                let rows = messageEntries(hiddenMixed, dayGrouping: true, renderType: render, monoforumState: showTopics ? .sidebar : nil, accountPeerId: accountId)
                let visible = messageEntries([hiddenMixed[1], hiddenMixed[4]], dayGrouping: true, renderType: render, monoforumState: showTopics ? .sidebar : nil, accountPeerId: accountId)
                XCTAssertEqual(rows.map(\.stableId), visible.map(\.stableId))
                XCTAssertEqual(rows.compactMap(\.itemType), visible.compactMap(\.itemType))
                XCTAssertEqual(readFlags(rows), [false, false])
            }
        }

        let d1: Int32 = 1_700_000_000
        let dayMixed = history([d1, d1 + 1, d1 + 86_400, d1 + 172_800, d1 + 259_200]).enumerated().map { idx, entry in
            idx.isMultiple(of: 2) ? wrap(entry.message.withUpdatedMedia([clear])) : entry
        }
        for render: ChatItemRenderType in [.bubble, .list] {
            let visible = messageEntries(dayMixed, dayGrouping: true, renderType: render, accountPeerId: accountId)
            XCTAssertEqual(visible.compactMap { if case let .DateEntry(i, _, _, _) = $0 { return i.timestamp }; return nil }, [d1, d1 + 172_800].map { Int32(chatDateId(for: $0)) })
            XCTAssertTrue(messageEntries([dayMixed[0], dayMixed[2]], dayGrouping: true, renderType: render).isEmpty)
        }

        let albumDay = history([d1, d1 + 1, d1 + 86_400], album: 0 ..< 2)
        let albumRows = messageEntries(albumDay, dayGrouping: true, renderType: .bubble, groupingPhotos: true, mediaRevealed: [albumDay[1].message.id], accountPeerId: accountId)
        guard albumRows.count == 4, case let .groupedPhotos(photos, _) = albumRows[1], case let .DateEntry(idx, _, _, data) = albumRows[2] else { return XCTFail() }
        XCTAssertEqual(photos.count, 2)
        XCTAssertEqual(idx.timestamp, Int32(chatDateId(for: albumDay[2].message.timestamp)))
        XCTAssertEqual(data.additionData.isRevealed, true)

        let alice = makeUser(peerId)
        let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let g1 = EngineMessage.GroupInfo(stableId: 10), g2 = EngineMessage.GroupInfo(stableId: 20)
        let day1: Int32 = 1_700_006_400, day2 = day1 + 90_000
        let raw = [
            makeEntry(1, timestamp: day1, author: alice),
            makeEntry(2, timestamp: day1 + 10, author: alice, text: "", media: [photo], groupInfo: g1),
            makeEntry(3, timestamp: day1 + 11, author: alice, text: "", media: [photo], groupInfo: g1),
            makeEntry(4, timestamp: day1 + 12, author: alice, text: "", media: [photo], groupInfo: g1),
            makeEntry(5, timestamp: day1 + 20, author: alice),
            makeEntry(6, timestamp: day2, author: alice, text: "", media: [photo], groupInfo: g2),
            makeEntry(7, timestamp: day2 + 1, author: alice, text: "", media: [photo], groupInfo: g2),
            makeEntry(8, timestamp: day2 + 900, author: alice)
        ]
        let merged = messageEntries(raw, dayGrouping: true, renderType: .bubble, groupingPhotos: true, accountPeerId: accountId)
        for i in 1 ..< merged.count { XCTAssertFalse(merged[i] < merged[i - 1]) }
        let groups = merged.compactMap { if case let .groupedPhotos(items, _) = $0 { return items }; return nil }
        XCTAssertEqual(groups.map(\.count), [3, 2])
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: 2), partialReference: nil, resource: LocalFileMediaResource(fileId: 2), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/png", size: 1, attributes: [], alternativeRepresentations: [])
        for media in [[photo, file, photo], [file, file, photo], [file, file, file]] as [[EngineRawMedia]] {
            let rows = messageEntries(zip(raw[1 ... 3], media).map { wrap($0.message.withUpdatedMedia([$1])) }, groupingPhotos: true, accountPeerId: accountId)
            XCTAssertEqual(rows.map(\.messages.count), media.last is TelegramMediaFile ? [3] : [1, 1, 1])
        }
        XCTAssertTrue(groups[0].allSatisfy { if case .MessageEntry(_, _, _, _, .Short(_, _, .short), _, _) = $0 { return true }; return false })
        XCTAssertTrue(groups[1].allSatisfy { if case .MessageEntry(_, _, _, _, .Full(_, _, .normal), _, _) = $0 { return true }; return false })

        let fwd = EngineMessage.ForwardInfo(author: alice, source: nil, sourceMessageId: nil, date: 1000, authorSignature: nil, psaType: nil, flags: [])
        let extreme = [makeEntry(1, timestamp: -1_000_000_000, author: alice, forwardInfo: fwd), makeEntry(2, timestamp: 1_700_000_000, author: alice, forwardInfo: fwd)]
        XCTAssertEqual(messageEntries(extreme, dayGrouping: true, renderType: .list, accountPeerId: accountId).filter { $0.message != nil }.count, 2)
        XCTAssertEqual(messageEntries(extreme, dayGrouping: true, renderType: .bubble, accountPeerId: accountId).filter { $0.message != nil }.count, 2)
    }

    func testRestrictionsRanksPaidDiceForwardsAdditionalDataAndSyntheticHeaders() throws {
        let chId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(301))
        let channel = makeChannel(chId)
        let page = history([1000, 1020], peer: chId)
        XCTAssertEqual(messageEntries(page, isNotAccessible: false, peer: channel).count, 2)
        let restricted = makeChannel(chId, restriction: PeerAccessRestrictionInfo(rules: [RestrictionRule(platform: "all", reason: "terms", text: "Blocked")]))
        XCTAssertEqual(messageEntries(page, includeBottom: true, topFixedMessages: [page[0].message], peer: restricted).isEmpty, restricted.restrictionText(nil) != nil)
        #if APP_STORE || STABLE || BETA
        let rules = [("android", "terms"), ("all", "sensitive"), ("all", "copyright"), ("ios", "terms")].map { RestrictionRule(platform: $0, reason: $1, text: "\($0) \($1)") }
        let closed = makeChannel(chId, restriction: PeerAccessRestrictionInfo(rules: rules))
        XCTAssertEqual([[], ["copyright"], ["copyright", "terms"]].map { closed.restrictionText(ContentSettings(ignoreContentRestrictionReasons: $0, addContentRestrictionReasons: [])) }, ["all copyright", "ios terms", nil])
        #endif
        let joinByRequest = messageEntries(page, location: .peer(chId), invitedOn: 1010, peer: channel, includeJoin: true)
        XCTAssertEqual(joinByRequest.count, 3)
        guard case .joinedByRequest = (joinByRequest[1].message?.media.first as? TelegramMediaAction)?.action else { return XCTFail() }

        XCTAssertEqual(messageEntries([makeEntry(1, timestamp: 1000, threadId: 5), makeEntry(2, timestamp: 1010, threadId: EngineMessage.newTopicThreadId)]).compactMap { $0.message?.id.id }, [2])
        let replyId = EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1)
        let replyAttr = ReplyMessageAttribute(messageId: replyId, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
        let todoAction = TelegramMediaAction(action: .todoAppendTasks([]))
        let orphanTodo = makeEntry(2, timestamp: 1010, attributes: [replyAttr], media: [todoAction])
        let linkedTodo = makeEntry(3, timestamp: 1020, attributes: [replyAttr], media: [todoAction], associatedMessages: [replyId: page[0].message])
        XCTAssertEqual(messageEntries([orphanTodo, linkedTodo]).compactMap { $0.message?.id.id }, [3])
        XCTAssertEqual(messageEntries([orphanTodo, linkedTodo], topicCreatorId: accountId).compactMap { $0.message?.id.id }, [2, 3])

        let alice = makeUser(peerId, name: "Alice"), me = makeUser(accountId, name: "Me")
        let peers: [EnginePeer.Id: EngineRawPeer] = [peerId: alice, accountId: me]
        let rankCases: [(CachedChannelAdminRank?, EnginePeer.Id?, String?, String?, AdminBadgeType)] = [
            (.admin("Mod"), nil, nil, "Mod", .admin), (.admin(nil), nil, nil, nil, .admin),
            (.owner("Boss"), nil, nil, "Boss", .owner), (.member("VIP"), nil, nil, "VIP", .none),
            (nil, peerId, nil, nil, .admin), (nil, nil, "Helper", "Helper", .none), (nil, nil, "", nil, .none)
        ]
        for (rawRank, creator, pRank, expectedText, expectedType) in rankCases {
            let attrs: [EngineMessage.Attribute] = pRank.map { [ParticipantRankMessageAttribute(rank: $0)] } ?? []
            let rows = messageEntries([makeEntry(1, author: alice, attributes: attrs, peers: peers)], ranks: rawRank.map { CachedChannelAdminRanks(ranks: [peerId: $0]) }, topicCreatorId: creator)
            guard case let .Full(rank, rankType, _) = rows.first?.itemType else { return XCTFail() }
            XCTAssertEqual(rankType, expectedType)
            if let expectedText { XCTAssertEqual(rank, expectedText) }
        }

        let paid = PaidStarsMessageAttribute(stars: StarsAmount(value: 5, nanos: 0), postponeSending: false)
        let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let g = EngineMessage.GroupInfo(stableId: 7)
        XCTAssertEqual(messageEntries([makeEntry(1, author: alice, attributes: [paid], peers: peers)]).filter(\.isFakeMessage).count, 1)
        XCTAssertEqual(messageEntries([makeEntry(1, flags: [], author: me, attributes: [paid], peers: peers)]).filter(\.isFakeMessage).count, 1)
        XCTAssertEqual(messageEntries([makeEntry(1, author: alice, attributes: [paid], media: [photo], groupInfo: g, peers: peers), makeEntry(2, timestamp: 1001, author: alice, attributes: [paid], media: [photo], groupInfo: g, peers: peers)], groupingPhotos: true).filter(\.isFakeMessage).count, 1)
        XCTAssertEqual(messageEntries([makeEntry(1, peerId: chId, author: alice, attributes: [paid], peers: [chId: channel, peerId: alice])]).filter(\.isFakeMessage).count, 0)

        let zeroDice = TelegramMediaDice(emoji: "🎲", value: 1, gameOutcome: .init(seed: Data([1]), tonAmount: 0))
        let winDice = TelegramMediaDice(emoji: "🎲", value: 6, gameOutcome: .init(seed: Data([1]), tonAmount: 2_500_000_000))
        XCTAssertEqual(messageEntries([makeEntry(1, author: alice, media: [zeroDice], peers: peers)], accountPeerId: accountId).filter(\.isFakeMessage).count, 0)
        XCTAssertEqual(messageEntries([makeEntry(1, author: alice, media: [winDice], peers: peers)], accountPeerId: accountId).filter(\.isFakeMessage).count, 1)
        XCTAssertEqual(messageEntries([makeEntry(1, author: me, media: [winDice], peers: peers)], accountPeerId: accountId).filter(\.isFakeMessage).count, 1)

        let callAction = TelegramMediaAction(action: .phoneCall(callId: 1, discardReason: nil, duration: 10, isVideo: false))
        let createdAction = TelegramMediaAction(action: .groupCreated(title: "G"))
        guard case .Short = messageEntries([makeEntry(1, author: alice, media: [callAction], peers: peers), makeEntry(2, timestamp: 1010, author: alice, peers: peers)], renderType: .list, accountPeerId: accountId)[1].itemType else { return XCTFail() }
        guard case .Full = messageEntries([makeEntry(1, author: alice, media: [createdAction], peers: peers), makeEntry(2, timestamp: 1010, author: alice, peers: peers)], renderType: .list, accountPeerId: accountId)[1].itemType else { return XCTFail() }

        let fwd = EngineMessage.ForwardInfo(author: alice, source: nil, sourceMessageId: nil, date: 900, authorSignature: nil, psaType: nil, flags: [])
        let imported = EngineMessage.ForwardInfo(author: alice, source: nil, sourceMessageId: nil, date: 900, authorSignature: nil, psaType: nil, flags: [.isImported])
        let fwdChain = [makeEntry(1, timestamp: 1000, author: alice, forwardInfo: fwd, peers: peers), makeEntry(2, timestamp: 1010, author: alice, forwardInfo: fwd, peers: peers), makeEntry(3, timestamp: 1020, author: alice, forwardInfo: fwd, peers: peers), makeEntry(4, timestamp: 1030, author: alice, peers: peers), makeEntry(5, timestamp: 1040, author: alice, forwardInfo: imported, peers: peers)]
        let listFwd = messageEntries(fwdChain, renderType: .list, accountPeerId: accountId)
        XCTAssertEqual(listFwd.map { (entry) -> ForwardItemType? in if case let .MessageEntry(_, _, _, _, _, f, _) = entry { return f }; return nil }, [.FullHeader, .Inside, .Bottom, nil, nil])
        guard case .MessageEntry(_, _, _, _, _, .ShortHeader, _) = messageEntries([fwdChain[0]], renderType: .list, accountPeerId: accountId)[0] else { return XCTFail() }

        let threadAttr = ReplyThreadMessageAttribute(count: 3, latestUsers: [], commentsPeerId: nil, maxMessageId: 10, maxReadMessageId: 5)
        let gramAction = TelegramMediaAction(action: .gramTransfer(amount: 10, peerAddress: "addr", transactionId: "tx", comment: nil, commentEncrypted: false))
        let msgWithThread = makeEntry(1, author: alice, attributes: [threadAttr], media: [gramAction], peers: peers)
        let rate = WalletFiatRateProjection(unitsPerGram: 5.0, currencySymbol: "$")
        let withData = messageEntries([msgWithThread, makeEntry(2, timestamp: 1010, author: alice, peers: peers)], pollAnswersLoading: [msgWithThread.message.id: ChatPollStateData(identifiers: [Data([1])], isLoading: true)], threadLoading: msgWithThread.message.id, customChannelDiscussionReadState: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 9), factCheckRevealed: [msgWithThread.message.id], solutionRevealed: [msgWithThread.message.id], quoteRevealed: [QuoteMessageIndex(messageId: msgWithThread.message.id, index: 2)], detailsExpanded: [DetailsMessageIndex(messageId: msgWithThread.message.id, index: 3)], walletFiatRate: rate)
        let d0 = withData[0].additionalData
        XCTAssertTrue(d0.pollStateData.isLoading && d0.isThreadLoading && d0.factCheckRevealed && d0.solutionRevealed)
        XCTAssertEqual(d0.quoteRevealed, [2]); XCTAssertEqual(d0.detailsExpanded, [3])
        XCTAssertEqual(d0.walletFiatRate, rate); XCTAssertNil(withData[1].additionalData.walletFiatRate)
        XCTAssertEqual(try XCTUnwrap(withData[0].message?.attributes.first as? ReplyThreadMessageAttribute).maxReadMessageId, 9)

        let bot = makeUser(peerId, name: "Bot", botFlags: [.hasForum, .forumManagedByUser])
        let synRows = messageEntries([makeEntry(1, author: bot, peers: [peerId: bot])], location: .peer(peerId), addRepliesHeader: true, addWelcomeMessagesHeader: true, addTopThreadInset: 16, peer: bot, peerStatus: PeerStatusSettings(flags: [], phoneCountry: "US"))
        XCTAssertTrue(synRows.contains { if case .topThreadInset(16, _, _) = $0 { return true }; return false })
        XCTAssertTrue(synRows.contains { if case .repliesHeader = $0 { return true }; return false })
        XCTAssertTrue(synRows.contains { if case .userInfo = $0 { return true }; return false })
        XCTAssertTrue(synRows.contains { if case .newThread = $0 { return true }; return false })
        let idA = UInt32.max - 2000, idB = UInt32.max - 2001
        XCTAssertEqual(Set(synRows.compactMap { $0.message?.stableId }.filter { $0 == idA || $0 == idB }), [idA, idB])
    }
}
