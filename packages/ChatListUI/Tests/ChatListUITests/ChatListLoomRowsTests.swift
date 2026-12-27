import XCTest
import Foundation
import Postbox
import TelegramCore
import FoundationUtils; import Colors
import LoomCompiler
import LoomCore
import LoomTelegram
@_spi(LoomTools) @testable import LoomUI
import TelegramTheme
import ColorPalette
import TelegramUtils
import InlineStickerLayer
import InputDataUI
import ChatModeTypes
@testable import ChatListUI

final class ChatListLoomRowsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestTheme.scaledOnce
        installChatListActions()
    }

    func testPreviewFitsTheScaledChatWindow() {
        XCTAssertEqual(ChatListRowItem.previewFrame(in: CGSize(width: 625, height: 418)).size, CGSize(width: 400, height: 418))
        XCTAssertEqual(ChatListRowItem.previewFrame(in: CGSize(width: 900, height: 700)).size, CGSize(width: 400, height: 500))
    }

    func testActivityBatchKeepsTheResolvedTextPaletteAndAnimation() throws {
        let strings = macEnglishStrings()
        applyMacEnglishStrings(strings)
        let peers = ChatListLoomBench.sampleUsers(2)
        let group = PeerId(namespace: Namespaces.Peer.CloudGroup, id: peers[0].id.id)
        typealias Activity = PeerListState.InputActivities.Activity
        let samples: [(PeerId, [Activity])] = [
            (peers[0].id, [.init(peers[0], .typingText)]), (peers[0].id, [.init(peers[0], .playingGame)]),
            (peers[0].id, [.init(peers[0], .uploadingFile(progress: 10))]), (group, [.init(peers[0], .recordingVoice)]),
            (group, [.init(peers[1], .typingText), .init(peers[0], .recordingVoice)]),
            (group, [.init(peers[0], .seeingEmojiInteraction(emoticon: "😄"))]), (group, [])
        ]
        let cache = ChatListLoomRows.ActivityCache()
        for (peerId, activities) in samples + samples.reversed() {
            let result = ChatListLoomRows.activityRecord(activities, peerId: peerId, cache: cache)
            if activities.isEmpty { XCTAssertEqual(result.record, .null); XCTAssertEqual(result.key, ""); continue }
            let expected = ChatListLoomRows.activityRecord(activities, peerId: peerId)
            XCTAssertEqual(result.record, expected.record); XCTAssertEqual(result.key, expected.key)
            guard case let .record(fields) = result.record else { return XCTFail() }
            XCTAssertEqual(Set(fields.keys), ["kind", "text"])
            if activities.first?.activity == .typingText && activities.count == 1 {
                XCTAssertEqual(fields["text"], .string(try XCTUnwrap(strings["Peer.Activity.User.TypingText"])))
                XCTAssertEqual(fields["kind"], .int(1)); XCTAssertEqual(result.key, "1")
            }
        }
    }

    func testCoalescedRemovalCancelsOnlyEarlierWritesForThatRow() {
        let rows = ChatListLoomBench.entries(ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(3), base: 1_700_000_000))
        let first = ChatListRow(.zero, stableId: "a"), other = ChatListRow(.zero, stableId: "b")
        var pending = ChatListLoomRows.Delta(headOps: [], pinnedOps: [], restOps: [], removedKeys: [], upsertedEntries: [("a", rows[0]), ("b", rows[1])], upsertedLegacy: [("a", first), ("b", other)], removedLegacy: [], orderOps: [.insert(0, "a"), .insert(1, "b")], pinnedKeys: ["a"], preload: nil)
        pending.append(ChatListLoomRows.Delta(headOps: [], pinnedOps: [], restOps: [], removedKeys: ["a"], upsertedEntries: [], upsertedLegacy: [], removedLegacy: ["a"], orderOps: [.remove(0)], pinnedKeys: [], preload: nil))

        var entries: [String: AppearanceWrapperEntry<UIChatListEntry>] = [:], legacy: [String: ChatListRow] = [:], order: [String] = []
        ChatListLoomRows.apply(pending, entries: &entries, legacy: &legacy, order: &order)
        XCTAssertEqual(order, ["b"]); XCTAssertEqual(Set(entries.keys), Set(order)); XCTAssertTrue(legacy["b"] === other); XCTAssertEqual(pending.pinnedKeys, [])

        let replacement = ChatListRow(.zero, stableId: "a")
        pending.append(ChatListLoomRows.Delta(headOps: [], pinnedOps: [], restOps: [], removedKeys: [], upsertedEntries: [("a", rows[2])], upsertedLegacy: [("a", replacement)], removedLegacy: [], orderOps: [.insert(1, "a")], pinnedKeys: nil, preload: nil))
        entries.removeAll(); legacy.removeAll(); order.removeAll()
        ChatListLoomRows.apply(pending, entries: &entries, legacy: &legacy, order: &order)
        XCTAssertEqual(order, ["b", "a"]); XCTAssertTrue(entries["a"] === rows[2]); XCTAssertTrue(legacy["a"] === replacement)
    }

    func testTopicPreviewRecordAndPrefixContracts() {
        let shape = ChatListLoomRows.chatRecordShape
        let row = LoomRecord(shape: shape, values: shape.keys.map(Value.string))
        for image in [false, true] {
            for more in [false, true] {
                var preview = ChatListLoomRows.TopicPreview(chips: .string("main"), active: .string("selected"), block: image, selectedTruncation: !image, top: 3, width: 167)
                var expected = row
                expected["chips"] = .string("main"); expected["chipsActive"] = .string("selected"); expected["chipsBlock"] = .bool(image)
                expected["chipsSelectedTruncation"] = .bool(!image); expected["chipsTop"] = .double(3); expected["chipsWidth"] = .double(167)
                if image { preview.blockPlate = .record(["lines": .list([.list([.int(0), .int(120), .int(21)])])]); expected["chipsBlockPlate"] = preview.blockPlate }
                if more {
                    preview.more = (.string("more"), .string("more selected"), 120, 31, 9)
                    expected["chipsMore"] = .string("more"); expected["chipsMoreActive"] = .string("more selected")
                    expected["chipsMoreWidth"] = .double(120); expected["chipsMoreX"] = .double(31); expected["chipsMoreY"] = .double(9)
                }
                XCTAssertEqual(preview.applying(to: row), expected)
            }
        }
        let limit = ChatListPreviewText.previewCharactersPerLine * 2
        let icon = ChatListPreviewText(clown, style: .emoji(fileId: 40111, text: "🔥", file: nil))
        let marks = String(repeating: "\u{301}", count: 12)
        for sample in ["", "  A  ", "话题", "👨‍👩‍👧", "a\u{2028}b", "a\u{fffc}", "e" + marks, String(repeating: "a", count: limit + 1)] {
            for embedded in [false, true] {
                var text = ChatListPreviewText(sample)
                if embedded { text.append(icon) }
                let expected = text.previewPrefix(lines: 2)
                let actual = ChatListLoomRows.topicPreviewText(text)
                XCTAssertEqual(actual, expected)
                XCTAssertEqual(ChatListLoomRows.previewSpans(actual), ChatListLoomRows.previewSpans(expected))
            }
        }
    }

    func testTopicTitleLayoutCachesWidthsAndMatchesFirstLineFrame() {
        var cache = ChatListLoomRows.TopicTitleLayout()
        let font = FontSpec(size: LoomFont.normal(.text).pointSize, weight: "regular")
        for title in ["", "🤡 General", "Новости", "موضوع جديد", "A\tB", "e\u{301}", String(repeating: "長", count: 80)] {
            XCTAssertEqual(cache.width(title, font: font), LoomTextMetrics.containerSize(title, font: font).width)
            for width: CGFloat in [24, 120, 270] {
                let expected = ChatListLoomRows.topicTitleFrame(title, font: font, width: width)
                XCTAssertEqual(cache.frame(title, font: font, width: width), expected)
                let metrics = LoomSpans.parse([["text": .string(title + "\nAuthor: ")], ["text": "🇺🇦 السلام", "weight": "bold", "size": 18]])
                XCTAssertEqual(expected, LoomTextMetrics.lineFrames(metrics, font: .init(size: font.size), width: width, lineLimit: 2).first ?? .zero)
            }
        }
    }

    func testForumLetterIconsAndStickersCacheEvictionAndResolution() throws {
        let cache = ChatListLoomRows.TopicPreviewCache()
        for title in ["", "General", "👩🏽‍🔬 Science", "方言", "e\u{301}cole"] {
            for color: Int32 in [0, 0x6FB9F0, 0x123456] {
                let cached = cache.letterIcon(title: title, color: color)
                let icon = TopicIcon.letterFile(title: title, iconColor: color)
                let expected = TopicIcon.file(title: title, iconColor: color)
                XCTAssertEqual(cached.resourceId, expected.resource.id.stringRepresentation)
                XCTAssertEqual(icon.resourceId, expected.resource.id.stringRepresentation)
                XCTAssertEqual(icon.file.fileId.id, Int64(icon.resourceId.hashValue))
                XCTAssertEqual(icon.file.mimeType, "bundle/topic")
                let id = ChatListLoomRows.bundledTopicEmojiID(icon.file)
                XCTAssertEqual(id, "topic." + icon.resourceId)
                let sticker = try XCTUnwrap(ChatListLoomRows.RowImages.inlineSticker(for: id))
                XCTAssertEqual(sticker.file.fileId, expected.fileId)
                XCTAssertEqual(sticker.playPolicy, .framesCount(1))
            }
        }
        XCTAssertEqual(TopicIcon.file(title: "General", isGeneral: true).mimeType, "bundle/jpeg")

        let first = TopicIcon.letterFile(title: "Tools", iconColor: 0x6FB9F0)
        let other = TopicIcon.letterFile(title: "News", iconColor: 0x6FB9F0)
        let updated = TopicIcon.letterFile(title: "Travel", iconColor: 0x6FB9F0)
        let firstId = ChatListLoomRows.bundledTopicEmojiID(first.file)
        let otherId = ChatListLoomRows.bundledTopicEmojiID(other.file)
        XCTAssertEqual(firstId, ChatListLoomRows.bundledTopicEmojiID(updated.file))
        XCTAssertTrue(ChatListLoomRows.RowImages.inlineSticker(for: firstId)?.file === updated.file)
        XCTAssertTrue(ChatListLoomRows.RowImages.inlineSticker(for: otherId)?.file === other.file)

        var oldestId: String?
        var previous: (id: String, file: TelegramMediaFile)?
        for index in 0..<1040 {
            let icon = TopicIcon.letterFile(title: String(try XCTUnwrap(UnicodeScalar(0x4E00 + index))), iconColor: 0x6FB9F0)
            let id = ChatListLoomRows.bundledTopicEmojiID(icon.file)
            if let previous { XCTAssertTrue(ChatListLoomRows.RowImages.inlineSticker(for: previous.id)?.file === previous.file) } else { oldestId = id }
            previous = (id, icon.file)
        }
        XCTAssertNil(ChatListLoomRows.RowImages.inlineSticker(for: try XCTUnwrap(oldestId)))

        let gift = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 40102), partialReference: nil, resource: LocalFileMediaResource(fileId: 40102), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [], alternativeRepresentations: [])
        let stickers = LoomStickerFiles()
        let giftID = stickers.register(gift)
        guard case let .record(fields) = ChatListShell().decide("auctionNotice", [["sticker": .string(giftID)]], .int(0), .int(300)),
              let title = fields["title"] else { return XCTFail("no spans") }
        let giftRun = try XCTUnwrap(LoomSpans.parse(title).runs.first)
        XCTAssertEqual(giftRun.emoji, "sticker:40102"); XCTAssertEqual(giftRun.size, Double(CGFloat.text))
        XCTAssertEqual(ChatListLoomRows.RowImages.inlineSticker(for: giftID, stickers: stickers)?.playPolicy, .loop)
        XCTAssertNil(ChatListLoomRows.RowImages.inlineSticker(for: giftID, stickers: LoomStickerFiles()))
    }

    func testRowIdentityMonoforumAndPeerCollection() throws {
        let users = ChatListLoomBench.sampleUsers(36)
        for mix in ["forum", "topics", "ads"] {
            let items = ChatListLoomBench.sampleItems(users, base: 1_700_000_000, mix: mix)
            let rows = ChatListLoomBench.entries(items, mix: mix, leadingEntry: .space)
            XCTAssertEqual(rows[0].entry.stableId, .space)
            let cache = ChatListLoomRows.Cache()
            XCTAssertTrue(ChatListLoomRows.deferrable(rows, cache: cache, window: 5))
            for (index, item) in items.enumerated() {
                let expected: UIChatListEntryId = (mix == "forum" && index % 3 == 1) ? .forum(item.renderedPeer.peerId) : .chatId(item.id, item.renderedPeer.peerId, -1)
                XCTAssertEqual(rows[index + 1].entry.stableId, expected)
                let key = ChatListLoomRows.key(expected)
                cache.records[key] = (rows[index + 1], ChatListLoomRows.pendingRecord(key: key))
            }
            XCTAssertFalse(ChatListLoomRows.deferrable(rows, cache: cache, window: 5))
        }

        let monoItems = ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(60), base: 1_700_000_000, mix: "mono")
        let below = monoItems.dropFirst(ChatListLoomBody.windowRows(viewport: 900))
        let monoforums = below.filter { $0.renderedPeer.chatMainPeer?._asPeer().isMonoForum == true }
        XCTAssertGreaterThan(monoforums.count, 8)
        for item in monoforums {
            var peers: [Peer] = []
            ChatListLoomRows.appendRowPeers(item, to: &peers, includeAuthors: false)
            XCTAssertEqual(peers.count, 2)
            XCTAssertEqual(peers.last?.id, (peers.first as? TelegramChannel)?.linkedMonoforumId)
        }

        var expected: [Peer] = [], actual: [Peer] = []
        func push(_ peer: Peer?) { if let peer, expected.last !== peer { expected.append(peer) } }
        for mix in ["plain", "community", "peerChips", "mono", "topics", "noPeer"] {
            for item in ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(18), base: 1_700_000_000, mix: mix) {
                let peer = item.renderedPeer.chatMainPeer?._asPeer()
                push(peer)
                if peer?.isMonoForum == true { push(item.renderedPeer.chatOrMonoforumMainPeer?._asPeer()) }
                for topic in item.topForumTopicItems { push(topic.threadPeer?._asPeer()) }
                push(item.messages.first?._asMessage().author)
                ChatListLoomRows.appendRowPeers(item, to: &actual)
            }
        }
        XCTAssertEqual(actual.map(ObjectIdentifier.init), expected.map(ObjectIdentifier.init))

        let comm = try XCTUnwrap(ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(12), base: 1_700_000_000, mix: "community").first { $0.renderedPeer.chatMainPeer?._asPeer() is TelegramCommunity })
        let author = try XCTUnwrap(comm.messages.first?._asMessage().author)
        XCTAssertEqual(ChatListLoomRows.senderAvatar(author), ChatListLoomRows.avatarEmojiPrefix + String(author.id.toInt64()))
        XCTAssertEqual(ChatListLoomRows.senderAvatar(author, importedSignature: "Dan"), "avatar.signature.Dan")
        XCTAssertEqual(ChatListLoomRows.chatType(comm.renderedPeer.chatMainPeer!._asPeer()), "group")
    }

    func testPreviewMarksBadgesSpansAndServiceInk() throws {
        for flags in 0..<16 {
            XCTAssertEqual(ChatListLoomRows.previewMarkWidth(mentionOrGram: flags & 1 != 0, reaction: flags & 2 != 0, poll: flags & 4 != 0, assistantReply: flags & 8 != 0), CGFloat(flags.nonzeroBitCount) * 24)
        }
        for count: Int32 in [0, 1, 2, 19, Int32.max] {
            for marked in [false, true] {
                let counters = EnginePeerReadCounters(incomingReadId: 0, outgoingReadId: 0, count: count, markedUnread: marked)
                for mention in [false, true] {
                    for transfer in [false, true] {
                        var checks = 0
                        let badge = ChatListLoomRows.unreadBadge(counters, mention: mention, transfer: { checks += 1; return transfer && count > 0 }())
                        let expected = (count == 1 && transfer || count <= 1 && mention) ? "" : (count > 0 ? String(count) : (marked ? " " : ""))
                        XCTAssertEqual(badge, expected); XCTAssertEqual(checks, count == 1 && !mention ? 1 : 0)
                    }
                }
            }
        }
        XCTAssertEqual(ChatListLoomRows.unreadBadge(nil, mention: false, transfer: false), "")

        var text = ChatListPreviewText("A")
        text.append(ChatListPreviewText(ChatListPreviewText.clown, style: .emoji(fileId: 42, text: "🎉", file: nil)))
        text.append(ChatListPreviewText("日", style: .strike))
        for still in [false, true] {
            guard case let .spans(parsed) = ChatListLoomRows.previewSpans(text, still: still) else { return XCTFail() }
            XCTAssertEqual(parsed.string, "A🎉日"); XCTAssertEqual(parsed.rich.runs.count, 3)
            XCTAssertEqual(parsed.rich.runs[1].range, NSRange(location: 1, length: 2))
            XCTAssertEqual(parsed.rich.runs[1].emoji, still ? "42:still" : "42"); XCTAssertTrue(parsed.rich.runs[2].strike)
        }
        XCTAssertEqual(ChatListLoomRows.previewSpans(ChatListPreviewText(ChatListPreviewText.clown, style: .emoji(fileId: 42, text: "", file: nil))), .spans(.empty))

        let service = ChatListLoomRows.previewSpans(ChatListPreviewText("Photo", style: .service))
        let active = try XCTUnwrap(ChatListLoomRows.withoutServiceInk(service))
        guard case let .spans(activeParsed) = active else { return XCTFail() }
        XCTAssertTrue(activeParsed.rich.runs.allSatisfy { $0.color == nil })
        XCTAssertNil(ChatListLoomRows.withoutServiceInk(ChatListLoomRows.previewSpans(ChatListPreviewText("Draft", style: .draft))))
    }

    func testDirectPreviewDraftCaptionAndUnicodeSeparators() throws {
        let strings = macEnglishStrings(); applyMacEnglishStrings(strings)
        let message = try XCTUnwrap(ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(1), base: 1_700_000_000)[0].messages.first?._asMessage())
        let limit = ChatListPreviewText.previewCharactersPerLine * 2
        for sample in ChatListLoomBench.sampleTexts + ["早上好", "Привет", "👩🏽‍🔬", String(repeating: "a", count: limit)] {
            XCTAssertEqual(try XCTUnwrap(ChatListLoomRows.directPreview(message.withUpdatedText(sample))), ChatListLoomRows.previewSpans(ChatListLoomRows.previewText(ChatListPreviewText(sample))))
        }
        for sample in ["", " x", "x ", "x\ny", "x\u{2028}y", "\u{fffc}", "e\u{301}", "a\u{302e}\u{1715}", String(repeating: "x", count: limit + 1)] {
            XCTAssertNil(ChatListLoomRows.directPreview(message.withUpdatedText(sample)))
        }
        XCTAssertNil(ChatListLoomRows.directPreview(message.withUpdatedAttributes([TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0..<2, type: .Spoiler)])])))
        XCTAssertNil(ChatListLoomRows.directPreview(message.withUpdatedMedia([TelegramMediaUnsupported()])))
        for peerId in [servicePeerId, verifyCodePeerId] {
            XCTAssertNil(ChatListLoomRows.directPreview(message.withUpdatedId(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 123)).withUpdatedText("Login code: 12345")))
        }

        let draft = EngineChatList.Draft(text: " keep 🙂  4815", entities: [MessageTextEntity(range: 6 ..< 8, type: .CustomEmoji(stickerPack: nil, fileId: 99)), MessageTextEntity(range: 10 ..< 14, type: .Spoiler)])
        let draftRich = LoomSpans.parse(try XCTUnwrap(ChatListLoomRows.draftCaption(draft)))
        XCTAssertEqual(draftRich.runs.first?.color, .token("red"))
        XCTAssertTrue(draftRich.runs.contains { $0.emoji == "99" })
        XCTAssertFalse((draftRich.string + chatListPreviewText(accountPeerId: message.id.peerId, for: nil, draft: draft).text).contains("4815"))
        for sample in ["x\u{2028}y", "e\u{301}", String(repeating: "a", count: limit)] {
            XCTAssertNil(ChatListLoomRows.draftCaption(.init(text: sample, entities: [])))
        }
        for sample in ["更新", "Добрый день", "👨‍👩‍👧", "مرحبا", "a\u{2003}b"] {
            var t = ChatListPreviewText(ChatListPreviewText.clown, style: .emoji(fileId: 40107, text: "🎉", file: nil))
            t.append(ChatListPreviewText(sample, style: .service))
            XCTAssertEqual(ChatListLoomRows.previewText(t), t)
        }
        for sep in ["\u{00a0}", "\u{2003}", "\u{2028}", "\u{2029}", "\u{fffc}", "\r\n", "\u{3000}", "\u{200b}"] {
            for sample in [sep + "一", "二" + sep, "三" + sep + "四", "五" + sep + "\u{301}"] {
                XCTAssertEqual(ChatListLoomRows.previewText(ChatListPreviewText(sample, style: .service)).text, ChatListPreviewText(sample).previewPrefix(lines: 2).trimmed().text)
            }
        }
    }

    func testRowImagesDropdownCacheAndDateRefresh() throws {
        let day2x = ChatListLoomRows.communityDropdownImage(palette: dayClassicPalette, scale: 2)
        XCTAssertTrue(day2x === ChatListLoomRows.communityDropdownImage(palette: dayClassicPalette, scale: 2))
        let day1x = ChatListLoomRows.communityDropdownImage(palette: dayClassicPalette, scale: 1)
        XCTAssertFalse(day2x === day1x)
        XCTAssertTrue(day1x === ChatListLoomRows.communityDropdownImage(palette: dayClassicPalette, scale: 1))
        XCTAssertEqual(day2x.width, day1x.width * 2); XCTAssertEqual(day2x.height, day1x.height * 2)
        let night2x = ChatListLoomRows.communityDropdownImage(palette: nightAccentPalette, scale: 2)
        XCTAssertFalse(day2x === night2x)
        XCTAssertTrue(night2x === ChatListLoomRows.communityDropdownImage(palette: nightAccentPalette, scale: 2))

        let source = LoomBitmap.image([UInt8](repeating: 255, count: 256), width: 8, height: 8, bytesPerRow: 32, space: LoomRasterSpace.sRGB)
        let placed = try XCTUnwrap(ChatListLoomRows.RowImages.place(try XCTUnwrap(source), side: 4, canvas: CGSize(width: 11, height: 11), scale: 2))
        XCTAssertEqual([placed.width, placed.height], [22, 22])

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let dates = ChatListLoomRows.DateCache()
        for (month, day, hours) in [(3, 8, 23), (3, 9, 24), (11, 1, 25)] {
            let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day)))
            let midnight = start.addingTimeInterval(Double(hours * 3600))
            for now in [start, midnight.addingTimeInterval(-60)] {
                dates.prepare(now: now, dayStart: start.timeIntervalSince1970, calendar: calendar)
                XCTAssertEqual(dates.refreshAt, midnight.timeIntervalSince1970 + 1)
            }
        }
    }

    func testDateLabelsMatchTheMessageListDateAcrossMidnightLanguagesAndInvalidTimes() throws {
        let strings = macEnglishStrings(); applyMacEnglishStrings(strings)
        defer { applyMacEnglishStrings() }
        DateUtils.setDateLocalizationFunc { strings[$0] }
        func dates(_ now: Date) -> ChatListLoomRows.DateCache {
            let dates = ChatListLoomRows.DateCache()
            dates.prepare(now: now, dayStart: Calendar.current.startOfDay(for: now).timeIntervalSince1970)
            return dates
        }
        func width(_ label: String) -> CGFloat { LoomTextMetrics.hostSize(label, font: .init(size: 12), lineLimit: 1).width }

        let now = Date(), cached = dates(now)
        let midnight = Int32(Calendar.current.startOfDay(for: now).timeIntervalSince1970)
        let ages: [Int32] = [1, 60, 24 * 3600, 72 * 3600, 6 * 24 * 3600, 30 * 24 * 3600, 365 * 24 * 3600]
        let samples = ages.map { midnight - $0 }
            + [midnight, midnight + 59, midnight + 60, Int32(now.timeIntervalSince1970), 59, 1, 0, -1, -59, .min, .max]
        for timestamp in samples {
            let expected = DateUtils.string(forMessageListDate: timestamp)
            for label in [dates(now).label(timestamp), cached.label(timestamp), cached.label(timestamp)] {
                XCTAssertEqual(label, expected); XCTAssertEqual(width(label), width(expected))
            }
        }

        let tuesday = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 7, day: 14)))
        let week = dates(tuesday), start = Int32(tuesday.timeIntervalSince1970)
        XCTAssertEqual(week.label(start - 1), "Mon")
        XCTAssertEqual(week.label(start), week.label(start + 59)); XCTAssertEqual(week.labels.count, 2)
        XCTAssertNotEqual(week.label(start), week.label(start + 60))
        for minute in 0 ..< Int32(3_000) { _ = week.label(start - minute * 60) }
        XCTAssertLessThanOrEqual(week.labels.count, 1_440)
        applyMacEnglishStrings(strings.merging(["Weekday.ShortMonday": "Lunes"]) { $1 })
        week.prepare(now: tuesday, dayStart: tuesday.timeIntervalSince1970)
        XCTAssertEqual(week.labels.count, 0); XCTAssertEqual(week.label(start - 1), "Lunes")
        let tomorrow = tuesday.addingTimeInterval(36 * 3600)
        week.prepare(now: tomorrow, dayStart: Calendar.current.startOfDay(for: tomorrow).timeIntervalSince1970)
        XCTAssertEqual(week.label(start), "Tue")
    }

    func testSectionsMergeEqualityAndKeys() throws {
        let users = ChatListLoomBench.sampleUsers(45)
        let items = ChatListLoomBench.sampleItems(users, base: 1_700_000_000)
        let chats = ChatListLoomBench.entries(items)
        let space = AppearanceWrapperEntry(entry: UIChatListEntry.space, appearance: chats[0].appearance)
        for pins in [0, 3] {
            for gap in [0, 5, 29, 30, 31] {
                var rows = Array(chats.dropFirst(3 - pins))
                rows.insert(space, at: gap)
                let sections = try XCTUnwrap(ChatListLoomRows.deltaSections(rows))
                let included = Array(rows.dropFirst(sections.pinnedEnd).prefix(sections.preloadEnd - sections.pinnedEnd)).filter { ChatListLoomRows.isNative($0.entry) }
                XCTAssertEqual(included.count, 30 - pins)
                XCTAssertEqual(sections.preloadEnd, gap < 30 ? 31 : 30)
            }
        }
        let small = Array(chats.prefix(8)), ad = ChatListLoomBench.entries(Array(items.prefix(8)), mix: "ads")[0], hidden = ChatListLoomBench.entries(Array(items.prefix(8)), mix: "hidden")[7]
        for (entries, head, pins, isHidden) in [([space], 1, 0, false), ([space, ad, small[3]], 1, 0, false), ([space, ad, small[1], small[2], hidden], 2, 2, true), ([small[4], small[0], space, small[1], small[5]], 1, 1, false), ([small[0], small[1], small[4], small[2], hidden], 0, 2, true)] {
            let s = try XCTUnwrap(ChatListLoomRows.deltaSections(entries))
            XCTAssertEqual(s.headEnd, head); XCTAssertEqual(s.pinnedEnd, head + pins); XCTAssertEqual(s.hideContent, isHidden)
        }
        XCTAssertNil(ChatListLoomRows.deltaSections([small[0], small[5], AppearanceWrapperEntry(entry: .loading(.allChats), appearance: small[0].appearance)]))

        let u1 = ChatListLoomBench.sampleUsers(1)
        let original = ChatListLoomBench.sampleItems(u1, base: 1_700_000_000)[0], same = ChatListLoomBench.sampleItems(u1, base: 1_700_000_000)[0], newer = ChatListLoomBench.sampleItems(u1, base: 1_700_000_060)[0]
        func entry(_ item: EngineChatList.Item, _ mix: String = "", index: Int = 0) -> UIChatListEntry { ChatListLoomBench.sampleEntry(item, index: index, mix: mix) }
        XCTAssertEqual(entry(original), entry(same)); XCTAssertNotEqual(entry(original), entry(newer))
        for mix in ["shortChats", "ads", "tags", "hidden"] { XCTAssertNotEqual(entry(original), entry(original, mix)) }
        XCTAssertNotEqual(entry(original), entry(original, "marks", index: 4))
        XCTAssertNotEqual(entry(original, "hidden"), entry(original, "hiddenOpen", index: 4))

        let u14 = ChatListLoomBench.sampleUsers(14), i14 = ChatListLoomBench.sampleItems(u14, base: 1_700_000_000)
        let e14 = ChatListLoomBench.entries(i14), fresh = ChatListLoomBench.entries(i14), short = ChatListLoomBench.entries(i14, mix: "shortChats")
        let replaced = ChatListLoomBench.entries(ChatListLoomBench.sampleItems(u14, base: 1_700_000_000))
        for input in [e14, fresh, short, Array(e14.prefix(7) + short.suffix(7)), Array(fresh.dropLast() + replaced.suffix(1))] {
            let right = ([space] + input).dropFirst(4)
            let result = try XCTUnwrap(ChatListLoomRows.mergeReusedChats(e14.dropFirst(3), right, identity: { $0.entry.stableId }))
            let reference = try XCTUnwrap(LoomListMerge.mergeSorted(left: e14.dropFirst(3), right: right, id: { $0.entry.stableId }, isEqual: { $0 == $1 }, comesBefore: { $0.entry.index > $1.entry.index }))
            XCTAssertTrue(result.inserted.isEmpty && result.removed.isEmpty)
            XCTAssertEqual(result.updated.map(\.newIndex), reference.updated.map(\.newIndex))
        }
        var swapped = fresh; swapped.swapAt(10, 11)
        for other in [Array(e14.reversed()), swapped, replaced, ChatListLoomBench.entries(i14, mix: "ads"), Array(e14.dropLast()), [space]] {
            XCTAssertNil(ChatListLoomRows.mergeReusedChats(e14[...], other[...], identity: { $0.entry.stableId }))
        }

        let user = PeerId(17), channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(1_800_000_041))
        for (item, peer) in [(user, user), (channel, channel), (user, channel)] {
            let chat = UIChatListEntryId.chatId(.chatList(item), peer, 0), prefix = "cp\(item.toInt64()).\(peer.toInt64())."
            XCTAssertEqual(ChatListLoomRows.key(chat), prefix + "0"); XCTAssertEqual(ChatListLoomRows.selectionKey(chat, folderId: -7), prefix + "-7")
        }
        for thread in [Int64.min, 0, Int64.max] {
            let topic = UIChatListEntryId.chatId(.forum(thread), channel, 7), prefix = "ct\(thread).\(channel.toInt64())."
            XCTAssertEqual(ChatListLoomRows.key(topic), prefix + "7"); XCTAssertEqual(ChatListLoomRows.selectionKey(topic, folderId: 0), prefix + "0")
        }
        for id: UIChatListEntryId in [.forum(channel), .aiAssistant, .aiChat(1), .empty] { XCTAssertEqual(ChatListLoomRows.selectionKey(id, folderId: 7), ChatListLoomRows.key(id)) }
    }

    func testLinksWidthDeferralAndCacheInvalidation() throws {
        let entries = ChatListLoomBench.entries(ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(24), base: 1_700_000_000))
        let shape = ChatListLoomRows.chatRecordShape
        func row(_ id: String, forum: Bool = false, next: String = "") -> Value {
            var fields = LoomRecord(shape: shape, values: shape.keys.map(Value.string))
            fields["id"] = .string(id); fields["next"] = .string(next)
            if forum { fields["chips"] = .spans(.empty) }
            return .record(fields)
        }
        let cache = ChatListLoomRows.Cache()
        var head = [row("a", next: "b")], pinned = [row("b", forum: true, next: "missing")], rest = [ChatListLoomRows.pendingRecord(key: "c"), row("d", forum: true, next: "absent")]
        cache.records = ["a": (entries[0], head[0]), "b": (entries[1], pinned[0]), "d": (entries[3], rest[1])]
        ChatListLoomRows.link(&head, &pinned, &rest, cache: cache)
        for (value, next) in zip(head + pinned + rest, ["b", "c", "d", ""]) {
            guard case let .record(fields) = value else { return XCTFail() }
            XCTAssertEqual(fields["next"], .string(next))
        }
        XCTAssertEqual(cache.records["b"]?.1, pinned[0]); XCTAssertEqual(cache.records["d"]?.1, rest[1]); XCTAssertNil(cache.records["c"])

        var emptyH = [Value](), emptyP = [Value](), pending = ["a", "b", "c"].map { ChatListLoomRows.pendingRecord(key: $0) }
        ChatListLoomRows.link(&emptyH, &emptyP, &pending, cache: ChatListLoomRows.Cache())
        XCTAssertEqual(pending[0], .record(["height": .double(Double(ChatListLoomRows.rowHeight)), "id": .string("a"), "kind": .string("pending"), "next": .string("b")]))

        let plain = entries[0].entry, tagged = ChatListLoomBench.entries([ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(1), base: 1_700_000_000)[0]], mix: "tags")[0].entry
        for (entry, fields, depends) in [(plain, ["topic": ""], false), (tagged, ["topic": ""], true), (plain, ["topic": "Updates"], true), (plain, ["chips": .spans(.empty)], true)] as [(UIChatListEntry, LoomRecord, Bool)] { XCTAssertEqual(ChatListLoomRows.dependsOnWidth(entry, record: .record(fields)), depends) }
        XCTAssertFalse(ChatListLoomRows.dependsOnWidth(.space, record: ChatListLoomRows.spaceRecord(key: "space")))
        let preparation = ChatListLoomBody.Preparation(context: SearchCaptionTestContext(peerId: PeerId(1)), groupId: .root, savedMessages: false, window: 0)
        preparation.prepare([], width: 380) { _ in fatalError() }
        XCTAssertEqual([(380, ["a"]), (300, ["a"]), (300, ["a"]), (380, [])].map { (width: CGFloat, dependent: Set<String>) -> CGFloat? in
            _ = preparation.viewWidth.swap(width); preparation.cache.tagged = dependent
            preparation.prepareLatest(resized: true) { _ in fatalError() }
            return preparation.prepared.swap(nil)?.width
        }, [380, 300, nil, nil])

        let deferCache = ChatListLoomRows.Cache()
        let baseNow: Double = 1_700_000_000, day0: Double = 1_699_920_000, day1: Double = day0 + 86_400
        for (i, e) in entries.enumerated() {
            let key = ChatListLoomRows.key(e.entry.stableId)
            deferCache.records[key] = (e, ChatListLoomRows.pendingRecord(key: key))
            deferCache.presenceExpiries[key] = i == 0 ? baseNow + 10 : (i == 1 ? baseNow + 120 : nil)
        }
        let orig = entries[0].appearance
        let larger = Appearance(language: orig.language, presentation: orig.presentation.withUpdatedFontSize(orig.presentation.fontSize + 2))
        XCTAssertFalse(ChatListLoomRows.deferrable(entries, cache: deferCache, window: 5))
        XCTAssertTrue(ChatListLoomRows.deferrable(entries.map { AppearanceWrapperEntry(entry: $0.entry, appearance: larger) }, cache: deferCache, window: 5))
        let changed = ChatListLoomBench.entries(ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(24), base: 1_700_000_000), mix: "shortChats")
        let threshold = ChatListLoomRows.deferThreshold
        XCTAssertFalse(ChatListLoomRows.deferrable(Array(entries.dropLast(threshold - 1) + changed.suffix(threshold - 1)), cache: deferCache, window: 5))
        XCTAssertTrue(ChatListLoomRows.deferrable(Array(entries.dropLast(threshold) + changed.suffix(threshold)), cache: deferCache, window: 5))

        XCTAssertEqual(deferCache.invalidateExpired(now: baseNow + 5, dayStart: day0), 0)
        XCTAssertEqual(deferCache.invalidateExpired(now: baseNow + 10, dayStart: day0), 1)
        XCTAssertEqual(deferCache.invalidateExpired(now: baseNow + 200, dayStart: day1), entries.count - 1)
        XCTAssertTrue(deferCache.records.isEmpty && deferCache.presenceExpiries.isEmpty)
        XCTAssertEqual(ChatListLoomRows.presenceOfflineAt(TelegramUserPresence(status: .present(until: Int32(baseNow + 30)), lastActivity: Int32(baseNow)), timeDifference: 0, now: baseNow), baseNow + 31)
        XCTAssertNil(ChatListLoomRows.presenceOfflineAt(TelegramUserPresence(status: .present(until: Int32(baseNow - 5)), lastActivity: Int32(baseNow - 60)), timeDifference: 0, now: baseNow))
        XCTAssertEqual(ChatListLoomRows.presenceOfflineAt(TelegramUserPresence(status: .recently(isHidden: false), lastActivity: Int32(baseNow - 10)), timeDifference: 0, now: baseNow), baseNow + 21)
    }

    func testRoutingAndSyntheticRows() throws {
        let users = ChatListLoomBench.sampleUsers(4), items = ChatListLoomBench.sampleItems(users, base: 1_700_000_000)
        let first = items[0], peer = EnginePeer(users[0])
        let anonymous = try XCTUnwrap(ChatListLoomBench.sampleItems(users, base: 1_700_000_000, mix: "anonSaved").first { $0.renderedPeer.peerId.isAnonymousSavedMessages })
        let noPeer = try XCTUnwrap(ChatListLoomBench.sampleItems(users, base: 1_700_000_000, mix: "noPeer").first { $0.renderedPeer.chatMainPeer == nil })
        for entry in [ChatListLoomBench.sampleEntry(first, index: 0, mix: ""), ChatListLoomBench.sampleEntry(first, index: 0, mix: "shortChats"), ChatListLoomBench.sampleEntry(noPeer, index: 1, mix: "noPeer"), ChatListLoomBench.sampleEntry(anonymous, index: 1, mix: "anonSaved")] {
            XCTAssertTrue(ChatListLoomRows.isNative(entry)); XCTAssertEqual(ChatListLoomRows.route(entry), .chat)
        }
        for mix in ["aiAssistant", "aiChat"] {
            let entry = try XCTUnwrap(ChatListLoomBench.sampleArchive(items, mix: mix))
            XCTAssertEqual(ChatListLoomRows.route(entry), .synthetic); XCTAssertNotNil(ChatListLoomRows.synthesized(entry))
        }
        XCTAssertEqual(ChatListLoomRows.route(try XCTUnwrap(ChatListLoomBench.sampleArchive(items, mix: "archive"))), .archive)
        XCTAssertEqual(ChatListLoomRows.route(.space), .space)
        for state: UIChatListEntry in [.empty(.allChats, .plain, .dual, nil, hideContent: false), .loading(.allChats), .grace(true), .birthdays([]), .systemDeprecated(.allChats), .suspicious(NewSessionReview(id: 1, device: "Mac", location: "Here", timestamp: 0))] {
            XCTAssertEqual(ChatListLoomRows.route(state), .state)
        }
        XCTAssertEqual(ChatListLoomRows.route(.group(0, EngineChatList.GroupItem(id: .root, topMessage: nil, items: [], unreadCount: 0), false, .normal, .normal, false, nil)), .none)
        XCTAssertNil(ChatListLoomRows.synthesized(.htmlDemo(0, "missing-demo")))

        let assistant = try XCTUnwrap(ChatListLoomRows.synthesized(.aiAssistant(ChatListAIAssistantItem(peer: peer, preview: "Ask me", timestamp: 1_700_000_000, isOnline: true, unread: 2))))
        XCTAssertEqual(assistant.synthetic, ChatListLoomRows.Synthetic(title: nil, pinned: true, card: true))
        guard case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = assistant.entry else { return XCTFail() }
        XCTAssertEqual(item.messages.first?._asMessage().text, "Ask me"); XCTAssertEqual(item.readCounters?.count, 2)
        XCTAssertNil(AIAssistantChatListRowItem.readState(ChatListAIAssistantItem(peer: peer, preview: "", timestamp: 1, isOnline: false, unread: -1)))
        XCTAssertTrue(AIAssistantChatListRowItem.previewMessages(ChatListAIAssistantItem(peer: peer, preview: "", timestamp: 1, isOnline: false, unread: 0)).isEmpty)
        XCTAssertNil(AIChatListRowItem.readState(ChatListAIChatItem(id: 5, peer: peer, title: "B", preview: "", timestamp: 1, unread: -2)))
        XCTAssertEqual(ChatListSyntheticPreview.messages(peer: peer._asPeer(), text: "", id: 5, timestamp: 100, allowEmpty: true).first?.stableId, 5)

        let pinnedChat = ChatListAIChatItem(id: 7, peer: peer, title: "Trip", preview: "Draft", timestamp: 1_700_000_100, unread: 3, pinned: 1)
        let aiChat = try XCTUnwrap(ChatListLoomRows.synthesized(.aiChat(pinnedChat, appearMode: .short, hideContent: true)))
        XCTAssertEqual(aiChat.synthetic, ChatListLoomRows.Synthetic(title: "Trip", pinned: true, card: false))
        let record: Value = .record(["title": .string("Assistant"), "badge": .string("3"), "pinned": .bool(false), "canMove": .bool(true), "tags": .list([.record(["text": .string("WORK")])]), "swipe": .record(["pinned": false])])
        guard case let .record(chat) = ChatListLoomRows.applySynthetic(record, .init(title: "Trip", pinned: true, card: false)) else { return XCTFail() }
        XCTAssertEqual(chat["title"], .string("Trip")); XCTAssertEqual(chat["pinned"], .bool(true)); XCTAssertEqual(chat["canMove"], .bool(false)); XCTAssertEqual(chat["tags"], .list([])); XCTAssertNil(chat["swipe"])
    }

    func testAScreenReaderHearsWhichRowIsOpen() throws {
        func chosen(_ name: String, _ state: [String: Value]) throws -> [String] {
            let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "loomb", subdirectory: "Loom"))
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = LoomTelegramLibraries.registry()
            let view = LoomView(document: try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram)), context: context, initialState: state, frame: CGRect(x: 0, y: 0, width: 380, height: 400), trust: .app)
            view.updateNow()
            return view.inspectionRows().filter { $0["selected"] as? Bool == true }.compactMap { $0["path"] as? String }
        }
        let rows = Value.list(["first", "second"].map { .record(["id": .string($0), "kind": .string("chat"), "title": .string($0), "label": .string($0), "next": .string(""), "swipe": .null]) })
        let peers = Value.list(["first", "second"].map { .record(["id": .string($0), "title": .string($0), "presence": .null]) })
        let contacts = Value.record(["ready": .bool(true), "items": peers, "now": .int(100), "timeDifference": .int(0)])
        let documents: [(String) throws -> [String]] = [
            { try chosen("chatlist.list", ["rows": .record(["head": .list([]), "pinned": .list([]), "rest": rows]), "selected": .string($0)]) },
            { try chosen("forum.sidebar.rows", ["rows": rows, "selected": .string($0)]) },
            { try chosen("contacts.list", ["visible": .bool(true), "data": contacts, "selection": .string($0)]) }
        ]
        for paths in documents {
            let first = try paths("first"), second = try paths("second")
            XCTAssertEqual([first.count, second.count], [1, 1], "\(first) \(second)")
            XCTAssertNotEqual(first, second)
        }
    }
}
