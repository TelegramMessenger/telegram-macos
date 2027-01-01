import Foundation
import TelegramCore
import XCTest
@testable import ChatModeTypes

final class ChatListTextTests: XCTestCase {
    func testTopicIconDoesNotReplaceAnIdenticalAuthorName() {
        MessageTextTestFixtures.applyStrings([.string(key: "Chat.Service.Group.TopicEdited.Icon", value: "%1$@ 👋 %2$@ / %2$@")])
        defer { MessageTextTestFixtures.applyStrings([]) }
        let preview = forumTopicServiceText(.topicEdited(components: [.iconFileId(7)]), authorName: "~~7~~", authoredByAccount: false)
        XCTAssertEqual(preview.text, "~~7~~ 👋 ~~7~~ / ~~7~~")
        XCTAssertEqual(preview.entities, [.init(range: 9..<14, type: .CustomEmoji(stickerPack: nil, fileId: 7))])
    }

    func testMediaLabelIsTheTextBeforeTheCaption() {
        XCTAssertEqual(chatListMediaLabelLength("Photo", caption: ""), 5)
        XCTAssertEqual(chatListMediaLabelLength("GIF, a\u{1F3B2}b", caption: "a\u{1F3B2}b"), 5)
        XCTAssertEqual(chatListMediaLabelLength("\u{1F5BC} caption", caption: "caption"), 3)
        XCTAssertEqual(chatListMediaLabelLength("plain text", caption: "plain text"), 0)
        XCTAssertEqual(chatListMediaLabelLength("Self-destructing photo", caption: "secret"), 0)
    }

    func testPreviewPrefixDoesNotChangeWhichEmojiOverlapsASpoiler() {
        var preview = ChatListPreviewText("📎 😀 ⠁⠂")
        preview.embedEmoji([
            .init(range: 0..<2, type: .CustomEmoji(stickerPack: nil, fileId: 1)),
            .init(range: 3..<5, type: .CustomEmoji(stickerPack: nil, fileId: 2)),
            .init(range: 3..<5, type: .Spoiler)
        ], associatedMedia: [:], ignoreSpoiler: true, offset: "📎 ".utf16.count)
        XCTAssertEqual(preview.text, "📎 \(ChatListPreviewText.clown) ⠁⠂")
        XCTAssertEqual(preview.marks, [.init(location: 3, length: 2, style: .emoji(fileId: 1, text: "😀", file: nil))])
    }

    func testEmojiAreCutToTheFreeTextAndNeverSplit() {
        func emoji(_ range: Range<Int>, _ id: Int64) -> MessageTextEntity { .init(range: range, type: .CustomEmoji(stickerPack: nil, fileId: id)) }
        let clown = ChatListPreviewText.clown
        var preview = ChatListPreviewText("abcdef")
        preview.embedEmoji([emoji(0..<4, 1), emoji(2..<9, 2), emoji(2..<3, 3), emoji(7..<8, 4)], associatedMedia: [:])
        XCTAssertEqual(preview.text, clown + clown)
        XCTAssertEqual(preview.marks, [.init(location: 2, length: 2, style: .emoji(fileId: 2, text: "cdef", file: nil)), .init(location: 0, length: 2, style: .emoji(fileId: 1, text: "ab", file: nil))])
        preview.replace([(NSRange(location: 3, length: 1), "x")], keeping: { _ in false })
        XCTAssertEqual(preview.marks.map(\.location), [0])
        preview.replace([(NSRange(location: 0, length: 2), "ab")], keeping: { _ in false })
        XCTAssertTrue(preview.marks.isEmpty)
    }

    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))

    private func message(_ text: String = "", _ entities: [MessageTextEntity] = [], attributes: [EngineMessage.Attribute] = [], media: [EngineRawMedia] = [], group: Int64? = nil, from title: String = "Ada") -> EngineRawMessage {
        let peer = TelegramUser(id: peerId, accessHash: nil, firstName: title, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        return EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: group, groupInfo: nil, threadId: nil, timestamp: 1, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: text, attributes: attributes + [TextEntitiesMessageAttribute(entities: entities)], media: media, peers: EngineSimpleDictionary([peerId: peer]), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testAlbumPreviewShowsTheCommentFromAnyOfItsMessages() {
        func file(_ name: String) -> EngineRawMedia {
            TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 1), partialReference: nil, resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "text/plain", size: 7, attributes: [.FileName(fileName: name)], alternativeRepresentations: [])
        }
        func preview(_ album: [EngineRawMessage]) -> String {
            chatListPreviewText(accountPeerId: peerId, for: album.first, album: album).text
        }
        let first = message(media: [file("doc11.txt")], group: 7)
        XCTAssertEqual(preview([first, message("my comment", media: [file("doc12.txt")], group: 7)]), "📎 my comment")
        XCTAssertEqual(preview([first, message(media: [file("doc12.txt")], group: 7)]), "doc11.txt")
        XCTAssertEqual(preview([first, message("another send", group: 8)]), "doc11.txt")
    }

    func testMessageAttributesKeepTheFirstMatchOfEachType() {
        let first = TextEntitiesMessageAttribute(entities: [.init(range: 0..<1, type: .Bold)])
        let content = ConsumableContentMessageAttribute(consumed: false)
        let value = message("a").withUpdatedAttributes([
            content, first, TextEntitiesMessageAttribute(entities: []), ConsumableContentMessageAttribute(consumed: true)
        ])

        XCTAssertTrue(value.textEntities === first)
        XCTAssertTrue(value.consumableContent === content)
        XCTAssertNil(value.replyMarkup)
        XCTAssertNil(value.withUpdatedAttributes([]).textEntities)
    }

    func testPresenceChecksAndScheduledFlagFallback() {
        let plain = message()
        XCTAssertFalse(plain.wasScheduled)
        XCTAssertFalse(plain.hasInlineAttribute)
        XCTAssertFalse(plain.isMediaSpoilered)
        XCTAssertTrue(plain.withUpdatedFlags([.WasScheduled]).wasScheduled)

        let marked = plain.withUpdatedAttributes([
            InlineBotMessageAttribute(peerId: peerId, title: nil),
            MediaSpoilerMessageAttribute(),
            OutgoingScheduleInfoMessageAttribute(scheduleTime: 100, repeatPeriod: nil)
        ])
        XCTAssertTrue(marked.wasScheduled)
        XCTAssertTrue(marked.hasInlineAttribute)
        XCTAssertTrue(marked.isMediaSpoilered)
    }

    func testChatPeerUsesTheFirstSourceReference() throws {
        let sender = try XCTUnwrap(message().author)
        let account = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
        let channelId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3))
        let channel = TelegramChannel(id: channelId, accessHash: nil, title: "Source", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        let forward = EngineMessage.ForwardInfo(author: sender, source: nil, sourceMessageId: nil, date: 1, authorSignature: nil, psaType: nil, flags: [])
        let value = message().withUpdatedForwardInfo(forward).withUpdatedAuthor(nil).withUpdatedPeers(EngineSimpleDictionary([sender.id: sender, channel.id: channel]))
        let source = SourceReferenceMessageAttribute(messageId: EngineMessage.Id(peerId: channelId, namespace: Namespaces.Message.Cloud, id: 1))
        let other = SourceReferenceMessageAttribute(messageId: EngineMessage.Id(peerId: account, namespace: Namespaces.Message.Cloud, id: 2))
        let post = value.withUpdatedAttributes([source, other])
        XCTAssertEqual(post.chatPeer(account)?.id, channelId)
        XCTAssertEqual(post.chatPeer(peerId)?.id, sender.id)
        XCTAssertEqual(value.withUpdatedAttributes([other, source]).chatPeer(account)?.id, sender.id)
    }

    func testAPollOrChecklistPreviewShowsTheEmojiOfTheQuotedLine() {
        func emoji(_ location: Int, _ id: Int64) -> [MessageTextEntity] { [.init(range: location..<location + 2, type: .CustomEmoji(stickerPack: nil, fileId: id))] }
        let option = Data([1])
        let poll = TelegramMediaPoll(pollId: EngineMedia.Id(namespace: Namespaces.Media.CloudPoll, id: 1), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Lunch 😀?", textEntities: emoji(6, 1),
                                     options: [TelegramMediaPollOption(text: "🍎 Apple", entities: emoji(0, 2), opaqueIdentifier: option, date: nil, addedBy: nil)],
                                     correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                                     isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        let todo = TelegramMediaTodo(flags: [], text: "Shop 😀", textEntities: emoji(5, 3), items: [.init(text: "a 🍎", entities: emoji(2, 4), id: 1), .init(text: "🍎 b", entities: emoji(0, 5), id: 2)],
                                     completions: [.init(id: 1, date: 1, completedBy: peerId)])
        func check(_ media: EngineRawMedia, _ subject: EngineMessageReplyInnerSubject?, folder: Bool = false, _ text: String, _ id: Int64, _ original: String, line: UInt = #line) {
            let preview = chatListPreviewText(accountPeerId: peerId, for: message(media: [media]), folder: folder, isReplied: !folder, innerSubject: subject)
            XCTAssertEqual(preview.text, text, line: line)
            let marks = preview.marks.filter { if case .emoji = $0.style { return true } else { return false } }
            XCTAssertEqual(marks, [.init(location: (text as NSString).range(of: ChatListPreviewText.clown).location, length: 2, style: .emoji(fileId: id, text: original, file: nil))], line: line)
        }
        check(poll, nil, "📊 Lunch 🤡?", 1, "😀")
        check(poll, .pollOption(option), "📊 🤡 Apple", 2, "🍎")
        check(todo, nil, "☑️ Shop 🤡", 3, "😀")
        check(todo, .todoItem(1), "✅ a 🤡", 4, "🍎")
        check(todo, .todoItem(2), "☑️ 🤡 b", 5, "🍎")
        check(poll, nil, folder: true, "Ada\r📊 Lunch 🤡?", 1, "😀")
        check(todo, nil, folder: true, "Ada\r☑️ Shop 🤡", 3, "😀")
    }

    func testManyEmojiKeepTheirTextStyleAndOrder() {
        let count = 5000
        var preview = ChatListPreviewText("Draft ", style: .draft)
        preview.append(ChatListPreviewText(String(repeating: "👍🏽 ", count: count), style: .service))
        preview.embedEmoji((0..<count).map { .init(range: $0 * 5..<$0 * 5 + 4, type: .CustomEmoji(stickerPack: nil, fileId: Int64($0))) }, associatedMedia: [:], offset: 6)
        XCTAssertEqual(preview.text, "Draft " + String(repeating: "\(ChatListPreviewText.clown) ", count: count))
        let emoji = (0..<count).reversed().map { (index: Int) -> ChatListPreviewText.Mark in .init(location: 6 + index * 3, length: 2, style: .emoji(fileId: Int64(index), text: "👍🏽", file: nil)) }
        XCTAssertEqual(preview.marks, [.init(location: 0, length: 6, style: .draft), .init(location: 6, length: count * 3, style: .service)] + emoji)
    }

    private func styles(_ text: ChatListPreviewText, at index: Int) -> [ChatListPreviewText.Style] {
        text.marks.filter { $0.location <= index && index < $0.location + $0.length }.map(\.style)
    }

    func testPreviewStylesHonorUTF16OffsetsClippingAndEntityOrder() {
        var text = ChatListPreviewText("🎉abcdefgh")
        text.applyStyles([
            .init(range: 0..<4, type: .Italic), .init(range: 2..<6, type: .Code),
            .init(range: 1..<5, type: .Strikethrough), .init(range: 5..<7, type: .Italic),
            .init(range: 7..<20, type: .Pre(language: nil)), .init(range: 0..<8, type: .Bold),
            .init(range: 0..<8, type: .Underline), .init(range: 30..<40, type: .Italic)
        ], offset: 2)
        XCTAssertEqual(text.text, "🎉abcdefgh")
        for index in 0..<text.length {
            let found = styles(text, at: index)
            XCTAssertEqual(found.contains(.strike), (3..<7).contains(index), "\(index)")
            let italic = (2..<4).contains(index) || (7..<9).contains(index)
            XCTAssertEqual(found.contains(.italic), italic, "\(index)")
            XCTAssertEqual(found.contains(.mono), index >= 2 && !italic, "\(index)")
        }
    }

    func testServiceLinesDropTheMarksOfTheTranslationAndKeepTheOnesOfAName() {
        MessageTextTestFixtures.applyStrings([
            .string(key: "Chat.Service.Group.TookScreenshot", value: "**%1$@** took a **screenshot"),
            .string(key: "Chat.Service.Group.TopicCreated.Icon", value: "**Topic** %1$@ %2$@"),
            .string(key: "Chat.Service.GramTransferIncoming", value: "**sent** you %1$@"),
            .string(key: "Chat.Service.Group.UpdatedTitle1", value: "**%1$@** named it %2$@"),
            .string(key: "ChatService.JoinedGroupByRequest", value: "**Your** request was approved"),
        ])
        defer { MessageTextTestFixtures.applyStrings([]) }
        let me = MessageTextTestFixtures.user(id: 1, firstName: "Alex")
        for name in ["Ada", "**[a](b)**", "**", "{{0}}", "שלום"] {
            let person = MessageTextTestFixtures.user(id: 2, firstName: name)
            func line(_ action: TelegramMediaActionType, by author: TelegramUser? = nil, replied: Bool = false, notification: Bool = false) -> String {
                let message = MessageTextTestFixtures.message(peerId: person.id, flags: [.Incoming], author: author ?? person, media: [TelegramMediaAction(action: action)],
                                                              peers: EngineSimpleDictionary([person.id: person]))
                return chatListPreviewText(accountPeerId: me.id, for: message, isReplied: replied, notifications: notification).text
            }
            for (replied, notification) in [(false, false), (true, false), (false, true)] {
                XCTAssertEqual(line(.historyScreenshot, replied: replied, notification: notification), name + " took a screenshot")
                XCTAssertEqual(line(.titleUpdated(title: name), replied: replied, notification: notification), name + " named it " + name)
            }
            XCTAssertEqual(line(.joinedByRequest, by: me), "Your request was approved")
            XCTAssertTrue(line(.gramTransfer(amount: 5_000_000_000, peerAddress: "", transactionId: "", comment: nil, commentEncrypted: false, onrampProviderName: nil)).hasPrefix("sent you "))
            let topic = forumTopicServiceText(.topicCreated(title: name, iconColor: 0, iconFileId: 7), authorName: "", authoredByAccount: false)
            XCTAssertEqual(topic.text, "Topic ~~7~~ " + name)
            XCTAssertEqual(topic.entities.map(\.range), [6 ..< 11])
        }
    }

    func testPreviewPrefixKeepsStyleAndEmojiWhenDroppingExcessAccents() {
        let emoji = ChatListPreviewText.Style.emoji(fileId: 7, text: "🎉", file: nil)
        var preview = ChatListPreviewText("a" + String(repeating: "\u{301}", count: 5) + "b🤡" + String(repeating: "c", count: 398), style: .italic)
        preview.mark(NSRange(location: 7, length: 2), emoji)
        let prefix = preview.previewPrefix(lines: 1)
        XCTAssertEqual(prefix.text, "a" + String(repeating: "\u{301}", count: 4) + "b🤡" + String(repeating: "c", count: 397))
        XCTAssertEqual(prefix.marks, [.init(location: 0, length: 405, style: .italic),
                                     .init(location: 6, length: 2, style: emoji)])
    }

    func testPreviewPrefixDropsLooseMarksInAnyText() {
        func units(_ text: String) -> [UInt16] {
            Array(ChatListPreviewText(text).previewPrefix(lines: 1).text.utf16)
        }
        XCTAssertEqual(units("\n\u{300}\u{200D}a"), [0x0A, 0x200D, 0x61])
        XCTAssertEqual(units("\u{300}\u{94D}\u{200D}🏽"), [0x200D, 0xD83C, 0xDFFD])
        let pieces = ["\n", "\u{1}", " ", "a", "\u{300}", "\u{33D}", "\u{200D}", "👍", "🏽", "\u{FE0F}", "\u{20E3}", "क", "\u{94D}", "\r\n", "🇫"]
        for _ in 0 ..< 3_000 {
            let text = (0 ..< 8).map { _ in pieces.randomElement() ?? "" }.joined()
            let source = Array(text.utf16)
            let (end, removals) = text.previewCut(lines: 1, emojis: [])
            XCTAssertTrue(zip(removals, removals.dropFirst()).allSatisfy { NSMaxRange($0) <= $1.location }, "\(removals)")
            XCTAssertEqual(units(text), (0 ..< end).filter { unit in !removals.contains { $0.contains(unit) } }.map { source[$0] }, "\(source)")
        }
    }

    func testLongRunsOfMarksAreSortedAndOtherTextStays() {
        let high = String(repeating: "\u{301}", count: 40)
        let low = String(repeating: "\u{323}", count: 40)
        XCTAssertEqual(Array("x\(high)\(low)z".sortedMarks.unicodeScalars), Array("x\(low)\(high)z".unicodeScalars))
        for text in ["", "plain", "Привет, 你好 👩🏽‍💻", "e\u{301}\u{323}", "x\(low)\(high)z"] {
            XCTAssertEqual(Array(text.sortedMarks.utf16), Array(text.utf16))
        }
    }

    func testDeletingAnyPartOfACustomEmojiDropsItsMark() {
        let emoji = "👩🏽‍💻"
        for range in [0..<2, 2..<4, 5..<7, 0..<7] {
            var preview = ChatListPreviewText(emoji, style: .emoji(fileId: 7, text: emoji, file: nil))
            preview.replace(NSRange(range), with: "", inherits: false)
            XCTAssertTrue(preview.marks.isEmpty, "\(range)")
        }
    }

    func testReplacingCurrencyWithAnIconLeavesServiceStyleOnBothSides() {
        var preview = ChatListPreviewText("aXTRb", style: .service)
        preview.insertIcon("star", for: "XTR")
        XCTAssertEqual(preview.text, "a🤡b")
        XCTAssertEqual(preview.marks, [.init(location: 0, length: 1, style: .service),
                                      .init(location: 3, length: 1, style: .service),
                                      .init(location: 1, length: 2, style: .icon("star"))])
    }

    func testADateShowsTheTimeOfTheReaderInEveryShortText() {
        let format = MessageTextEntityType.DateTimeFormat.full(timeFormat: .short, dateFormat: nil, dayOfWeek: false)
        let entities: [MessageTextEntity] = [.init(range: 8..<12, type: .FormattedDate(format: format, date: 1_700_000_000)), .init(range: 14..<17, type: .Strikethrough)]
        let call = message("Call at noon, Ada", entities)
        let quote = EngineMessageReplyQuote(text: call.text, offset: nil, entities: entities, media: nil)
        let preview = chatListPreviewText(accountPeerId: peerId, for: call)
        XCTAssertEqual([preview.text, chatListPreviewText(accountPeerId: peerId, for: call, applyUserName: true, notifications: true).text, pullText(from: call).string as String, messageReplyQuoteText(quote).text],
                       Array(repeating: "Call at \(formatDateTimeEntity(format: format, date: 1_700_000_000)), Ada", count: 4))
        XCTAssertEqual(preview.marks.map { (preview.text as NSString).substring(with: NSRange(location: $0.location, length: $0.length)) }, ["Ada"])
    }

    func testAnAlbumOfPhotosAndVideosIsCalledMedia() {
        let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let video = TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 2), partialReference: nil, resource: LocalFileMediaResource(fileId: 2), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [.Video(duration: 1, size: .init(width: 1, height: 1), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
        func label(_ media: [EngineRawMedia], _ caption: String = "") -> String {
            pullText(from: message(caption, media: [media[0]]), album: media.map { message(caption, media: [$0]) }).string as String
        }
        func paid(_ durations: Int32?...) -> EngineRawMedia { TelegramMediaPaidContent(amount: 1, extendedMedia: durations.map { .preview(dimensions: nil, immediateThumbnailData: nil, videoDuration: $0) }) }
        XCTAssertEqual([label([photo, photo]), label([video, video]), label([photo, photo, video, video]), label([video, photo])], [ChatModeTypes.L.chat.listPhoto1(2), ChatModeTypes.L.chat.listVideo1(2), ChatModeTypes.L.sharedMedia.mediaCount(4), ChatModeTypes.L.sharedMedia.mediaCount(2)])
        XCTAssertEqual([label([photo, video], "Hi"), label([paid(nil, nil)]), label([paid(1, 1)]), label([paid(nil, 1)])], ["\u{1F5BC} Hi", ChatModeTypes.L.chat.listPhoto1(2), ChatModeTypes.L.chat.listVideo1(2), ChatModeTypes.L.sharedMedia.mediaCount(2)])
    }

    func testAVanishingPictureIsCalledThatWithoutItsText() {
        let timer = AutoclearTimeoutMessageAttribute(timeout: viewOnceTimeout, countdownBeginTime: nil)
        let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        func file(_ flags: TelegramMediaVideoFlags) -> TelegramMediaFile {
            TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 2), partialReference: nil, resource: LocalFileMediaResource(fileId: 2), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil,
                              attributes: [.Video(duration: 1, size: .init(width: 10, height: 10), flags: flags, preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
        }
        func texts(_ message: EngineRawMessage) -> [String] {
            [chatListPreviewText(accountPeerId: peerId, for: message).text, chatListPreviewText(accountPeerId: peerId, for: message, applyUserName: true, notifications: true).text, pullText(from: message).string as String]
        }
        let opened: [(TelegramMediaExpiredContentData, String)] = [(.image, L.serviceMessage.expiredPhoto), (.file, L.serviceMessage.expiredVideo), (.voiceMessage, L.serviceMessage.expiredVoiceMessage), (.videoMessage, L.serviceMessage.expiredVideoMessage)]
        let waiting: [(EngineRawMedia, String)] = [(photo, L.chatList.serviceDestructingPhoto), (file([]), L.chatList.serviceDestructingVideo)]
        for (media, line) in waiting + opened.map({ (TelegramMediaExpiredContent(data: $0.0), $0.1) }) {
            XCTAssertEqual(texts(message("Hello", [.init(range: 0 ..< 5, type: .Italic)], attributes: [timer], media: [media])), Array(repeating: line, count: 3))
        }
        XCTAssertEqual(texts(message("Hello", media: [photo])).filter { $0.contains("Hello") }.count, 3)
        XCTAssertFalse(message(attributes: [timer], media: [file(.instantRoundVideo)]).hasVanishingMedia)
    }

    func testStylesAndDatesFollowCustomEmojiOfAnyLength() {
        let clown = ChatListPreviewText.clown
        for emoji in ["\u{2705}", "\u{1F525}", "1\u{FE0F}\u{20E3}", "\u{1F1FA}\u{1F1F8}"] {
            let text = "\(emoji) Pay 100 at 18:00 \(emoji) sharp" as NSString
            func entity(_ part: String, _ type: MessageTextEntityType, options: NSString.CompareOptions = []) -> MessageTextEntity {
                .init(range: Range(text.range(of: part, options: options))!, type: type)
            }
            func preview(_ format: MessageTextEntityType.DateTimeFormat?) -> ChatListPreviewText {
                chatListPreviewText(accountPeerId: peerId, for: message(text as String, [
                    entity(emoji, .CustomEmoji(stickerPack: nil, fileId: 1)), entity(emoji, .CustomEmoji(stickerPack: nil, fileId: 2), options: .backwards),
                    entity("100", .Strikethrough), entity("sharp", .Italic), entity("18:00", .FormattedDate(format: format, date: 1_700_000_000))
                ]))
            }
            let absolute = preview(nil)
            XCTAssertEqual(absolute.text, "\(clown) Pay 100 at 18:00 \(clown) sharp")
            let marked = absolute.marks.filter { if case .emoji = $0.style { return false } else { return true } }
            XCTAssertEqual(marked.map { (absolute.text as NSString).substring(with: NSRange(location: $0.location, length: $0.length)) }, ["100", "sharp"], emoji)
            let relative = preview(.relative)
            XCTAssertTrue(relative.text.hasPrefix("\(clown) Pay 100 at ") && relative.text.hasSuffix(" \(clown) sharp"), relative.text)
            XCTAssertFalse(relative.text.contains("18:00"))
        }
    }

    func testEmojiAndDatesOfTheMessageLeaveTheChatTitleAndTheSongTitleAlone() {
        let preview = chatListPreviewText(accountPeerId: peerId, for: message("\u{1F525}", [.init(range: 0..<2, type: .CustomEmoji(stickerPack: nil, fileId: 1))], from: "\u{1F525} Deals"), folder: true)
        XCTAssertEqual(preview.text, "\u{1F525} Deals\r\(ChatListPreviewText.clown)")
        let song = TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: 10,
                                     attributes: [.Audio(isVoice: false, duration: 180, title: "now playing", performer: nil, waveform: nil)], alternativeRepresentations: [])
        let caption = message("now", [.init(range: 0..<3, type: .FormattedDate(format: .relative, date: 1_700_000_000))], media: [song])
        XCTAssertEqual(chatListPreviewText(accountPeerId: peerId, for: caption).text, "\u{1F3B5} now playing")
    }

    func testADateUnderASpoilerStaysHidden() {
        for format in [nil, MessageTextEntityType.DateTimeFormat.relative] {
            let preview = chatListPreviewText(accountPeerId: peerId, for: message("See you at 18:00", [.init(range: 8..<16, type: .Spoiler), .init(range: 11..<16, type: .FormattedDate(format: format, date: 1_700_000_000))]))
            XCTAssertTrue(preview.marks.isEmpty)
            XCTAssertTrue(preview.text.hasPrefix("See you ") && !preview.text.contains(where: { $0.isASCII && $0.isNumber }), preview.text)
        }
    }

    func testSpoilersOfARichMessageStayHiddenUntilTheTextIsCopied() {
        let page = InstantPage(blocks: [.paragraph(.concat([.plain("Code "), .textSpoiler(text: .plain("1234"))]))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let rich = message(attributes: [RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)])
        for text in [chatListPreviewText(accountPeerId: peerId, for: rich).text, chatListPreviewText(accountPeerId: peerId, for: rich, applyUserName: true, notifications: true).text, pullText(from: rich).string as String] {
            XCTAssertTrue(text.hasPrefix("Code "))
            XCTAssertEqual(text.utf16.count, 9)
            XCTAssertFalse(text.contains("1234"))
        }
        XCTAssertEqual(pullText(from: rich, showsSpoilers: true).string as String, "Code 1234")
    }
}
