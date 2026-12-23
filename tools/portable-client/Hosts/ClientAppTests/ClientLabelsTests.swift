@testable import ClientApp
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientLabelsTests: XCTestCase {
    private func labels(_ locale: String = "en_US") throws -> ClientLabels {
        let strings = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/assets/Localizable.strings").standardized
        return ClientLabels(try Environment(strings), account: SamplePeers.id(1), locale: Locale(identifier: locale))
    }

    private func reply(_ message: Message, to source: Message, known: Bool = true, quote: EngineMessageReplyQuote? = nil) -> Message {
        var associated = SimpleDictionary<MessageId, Message>()
        if known { associated[source.id] = source }
        return Message(stableId: 2, stableVersion: 0, id: MessageId(peerId: message.id.peerId, namespace: Namespaces.Message.Cloud, id: 2), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: message.flags, tags: [],
                       globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: message.author, text: message.text,
                       attributes: [ReplyMessageAttribute(messageId: source.id, threadMessageId: nil, quote: quote, isQuote: quote != nil, innerSubject: nil)], media: message.media, peers: message.peers, associatedMessages: associated,
                       associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testCountsOfMembersHaveSeparators() throws {
        let sample = try SampleApp(self), postbox = sample.account.postbox
        func status(_ members: Int, _ labels: ClientLabels) throws -> String {
            let group = SamplePeers.group(9, members: members)
            let view = postbox.transaction { transaction in transaction.updatePeersInternal([group]) { $1 } } |> mapToSignal { postbox.peerView(id: group.id) }
            return labels.status(try XCTUnwrap(first(view)))
        }
        let english = try labels()
        XCTAssertEqual(try [6, 12_345, 1_234_567].map { try status($0, english) }, ["6 members", "12,345 members", "1,234,567 members"])
        XCTAssertEqual(try status(12_345, labels("de_DE")), "12.345 members")
    }

    func testAChannelIsNotCreatedAsAGroup() throws {
        let labels = try labels(), channel = SamplePeers.channel(8), action = TelegramMediaActionType.groupCreated(title: "Layouts")
        XCTAssertEqual(labels.service(SamplePeers.service(action, in: channel, by: channel)), "Channel created")
        XCTAssertEqual(labels.service(SamplePeers.service(action, in: SamplePeers.group(9, members: 2), by: SamplePeers.user(2, "Ada"))), "Ada created the group \"Layouts\"")
    }

    func testMessagesOfOneDayHaveOneDateInTheChatList() throws {
        let labels = try labels(), calendar = Calendar.current, today = calendar.startOfDay(for: Date())
        func dates(_ days: Int) throws -> [String] {
            let start = try XCTUnwrap(calendar.date(byAdding: .day, value: -days, to: today)), end = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: start))
            return [start.addingTimeInterval(1), end.addingTimeInterval(-1)].map { labels.brief(Int32($0.timeIntervalSince1970)) }
        }
        for days in 1 ... 8 {
            let dates = try dates(days)
            XCTAssertEqual(dates[0], dates[1], "\(days) days ago")
            XCTAssertEqual(dates[0].contains("."), days > 6, "\(days) days ago: \(dates[0])")
        }
    }

    func testMediaWithoutACardIsNamed() throws {
        let labels = try labels(), ada = SamplePeers.user(2, "Ada"), message = SamplePeers.service(.historyCleared, in: ada, by: ada).withUpdatedFlags([])
        let until = Int32(1_800_000_000), channel = SamplePeers.channel(8).id
        let story = StoryId(peerId: ada.id, id: 1)
        let expected: [(Media, String)] = [
            (TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 1), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Lunch at noon?", textEntities: [], options: [], correctAnswers: nil,
                               results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0), "📊 Lunch at noon?"),
            (TelegramMediaTodo(flags: [], text: "Packing", textEntities: [], items: []), "☑️ Packing"),
            (TelegramMediaGame(gameId: 1, accessHash: 1, name: "lumber", title: "Lumberjack", description: "", image: nil, file: nil), "🎮 Lumberjack"),
            (TelegramMediaDice(emoji: "🎯", value: 6), "🎯"),
            (TelegramMediaInvoice(title: "Coffee beans", description: "", photo: nil, receiptMessageId: nil, currency: "EUR", totalAmount: 900, startParam: "", extendedMedia: nil, subscriptionPeriod: nil, flags: [], version: 0), "Coffee beans"),
            (TelegramMediaGiveaway(flags: [], channelPeerIds: [channel], countries: [], quantity: 5, prize: .premium(months: 3), untilDate: until, prizeDescription: nil), "Channel started a giveaway"),
            (TelegramMediaGiveawayResults(flags: [], launchMessageId: message.id, additionalChannelsCount: 0, winnersPeerIds: [], winnersCount: 5, unclaimedCount: 0, prize: .premium(months: 3), untilDate: until, prizeDescription: nil), "Giveaway Result"),
            (TelegramMediaStory(storyId: story, isMention: false), "Story"),
            (TelegramMediaStory(storyId: story, isMention: true), "You mentioned Ada in a story"),
            (TelegramMediaUnsupported(), "Message is not supported"),
        ]
        for (media, label) in expected { XCTAssertEqual(labels.preview(message.withUpdatedMedia([media])), label) }
        XCTAssertEqual(labels.preview(message.withUpdatedFlags(.Incoming).withUpdatedMedia([TelegramMediaStory(storyId: story, isMention: true)])), "Ada mentioned you in a story")
        let forwarded = message.withUpdatedForwardInfo(MessageForwardInfo(author: ada, source: nil, sourceMessageId: nil, date: until, authorSignature: nil, psaType: nil, flags: []))
        XCTAssertEqual(labels.preview(forwarded.withUpdatedMedia([expected[5].0])), "Ada started a giveaway")
    }

    func testAnAvatarHasTheColorOfItsPeer() throws {
        let window = try XCTUnwrap(SampleApp(self, opensSettings: false).app.window)
        for (peer, color, top, bottom) in [
            (SamplePeers.user(1001, "Kite Flyer 1"), "Red", 0xff885e, 0xff516a), (SamplePeers.user(1001, "Another Name"), "Red", 0xff885e, 0xff516a), (SamplePeers.user(1002, "Kite Flyer 1"), "Orange", 0xffcd6a, 0xffa85c),
            (SamplePeers.user(2, "Ada"), "Violet", 0x82b1ff, 0x665fff), (SamplePeers.group(10, members: 3), "Green", 0xa0de7e, 0x54cb68), (SamplePeers.channel(11), "Cyan", 0x53edd6, 0x28c9b7),
            (SamplePeers.channel(12), "Blue", 0x72d5fd, 0x2a9ef1), (SamplePeers.group(13, members: 3), "Pink", 0xe0a2f3, 0xd669ed),
        ] as [(Peer, String, UInt32, UInt32)] {
            let colors = ClientAvatars.colors(peer.id)
            XCTAssertEqual([colors.top, colors.bottom], ["palette.peerAvatar\(color)Top", "palette.peerAvatar\(color)Bottom"])
            XCTAssertEqual([window.ink(colors.top), window.ink(colors.bottom)], [Ink(rgb: top), Ink(rgb: bottom)], color)
        }
    }

    func testASignedInAccountGroupsPhoneNumbers() throws {
        let known = ClientPhone.countries
        ClientPhone.countries = []
        defer { ClientPhone.countries = known }
        let sample = try SampleApp(self)
        XCTAssertTrue(sample.texts().contains { $0.contains("+15550100123") })
        let list = CountriesList(countries: [Country(id: "US", name: "USA", localizedName: nil, countryCodes: [.init(code: "1", prefixes: [], patterns: ["XXX XXX XXXX"])], hidden: false)], hash: 1)
        _ = first(sample.app.session.manager.transaction { $0.updateSharedData(SharedDataKeys.countriesList) { _ in PreferencesEntry(list) } })
        try sample.tap("addAccount")
        try sample.settle("new account") { sample.shows("settings-open") && sample.app.screens["chats"] != nil }
        sample.draw(20)
        try sample.tap("settings-open")
        try sample.settle("grouped phone number") { sample.texts().contains { $0.contains("+1 555 010 0124") } }
    }

    func testSpoilersAndLoginCodesAreHiddenInPreviews() throws {
        let labels = try labels(), ada = SamplePeers.user(2, "Ada"), text = "The gift is a red kite", spoiler = [MessageTextEntity(range: 14 ..< 22, type: .Spoiler)]
        func message(_ text: String, _ entities: [MessageTextEntity] = [], in peer: Peer = ada, media: [Media] = []) -> Message {
            SamplePeers.service(.historyCleared, in: peer, by: peer).withUpdatedMedia(media).withUpdatedText(text).withUpdatedAttributes([TextEntitiesMessageAttribute(entities: entities)])
        }
        func check(_ shown: String?, _ start: String, line: UInt = #line) {
            XCTAssertEqual(shown?.hasPrefix(start), true, shown ?? "", line: line)
            XCTAssertEqual(shown?.contains("kite"), false, shown ?? "", line: line)
        }
        let secret = message(text, spoiler), contact = TelegramMediaContact(firstName: "Bo", lastName: "", phoneNumber: "", peerId: nil, vCardData: nil)
        check(labels.preview(secret), "The gift is a ")
        XCTAssertEqual(labels.preview(secret).count, text.count)
        check(labels.preview(message(text, spoiler, media: [contact])), "Contact, The gift is a ")
        XCTAssertEqual(labels.preview(message(text, [MessageTextEntity(range: 14 ..< 22, type: .Bold)])), text)

        check(labels.service(reply(SamplePeers.service(.pinnedMessageUpdated, in: ada, by: ada), to: secret)), "Ada pinned \"The gift is a ")

        let sample = try SampleApp(self), account = sample.account, pictures = ClientPictures(account), screen = try XCTUnwrap(sample.app.screens["chats"])
        let bubble = ClientBubble(screen: screen, labels: labels, account: account.peerId, width: 592, media: ClientMedia(account, engine: TelegramEngine(account: account), pictures: pictures), avatars: ClientAvatars(labels, pictures: pictures))
        for quote in [nil, EngineMessageReplyQuote(text: text, offset: nil, entities: spoiler, media: nil)] {
            let answer = reply(message("Thanks"), to: secret, quote: quote)
            let row = String(describing: bubble.row(MessageHistoryEntry(message: answer, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false)), previous: nil, next: nil).data)
            XCTAssertTrue(row.contains("The gift is a "))
            XCTAssertFalse(row.contains("kite"))
        }

        let code = "Login code: 12345. Do not give it to anyone."
        for service in [777_000, 489_000] {
            let shown = labels.preview(message(code, in: SamplePeers.user(Int64(service), "Telegram")))
            XCTAssertEqual(shown.hasPrefix("Login code: ") && shown.hasSuffix(". Do not give it to anyone."), true, shown)
            XCTAssertFalse(shown.contains("1234"), shown)
        }
        XCTAssertEqual(labels.preview(message(code)), code)
    }

    func testCopyingAndEditingASpoilerUseItsText() throws {
        let sample = try SampleApp(self), account = sample.account.peerId, robin = ClientSample.user(42, "Robin Fisher").peer, text = "The gift is a red kite", copy = Screen.copy
        var copied: [String] = []
        Screen.copy = { copied.append($0); return true }
        defer { Screen.copy = copy }
        _ = first(sample.account.postbox.transaction { transaction in
            transaction.updatePeersInternal([robin]) { $1 }
            ClientSample.keep([StoreMessage(id: MessageId(peerId: robin.id, namespace: Namespaces.Message.Cloud, id: 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: Int32(Date().timeIntervalSince1970), flags: [],
                                            tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: account, text: text, attributes: [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 14 ..< 22, type: .Spoiler)])], media: [])],
                              in: robin.id, last: 1, transaction)
        })
        let window = try XCTUnwrap(sample.app.window)
        try sample.tap("settings-close")
        try XCTUnwrap(sample.app.screens["chats"]).send("open", [.string("chat-\(robin.id.toInt64())")])
        try sample.settle("chat") { (sample.app.screens["history"]?.count("rows") ?? 0) > 1 }
        func menu(_ label: String) throws {
            let history = try XCTUnwrap(sample.app.screens["history"]), key = try XCTUnwrap(history.value("rows").asList?.last?.fields?["k"])
            XCTAssertEqual(history.emitted?("drawnRow", [key, "menu"]), true)
            try sample.tap(label)
            sample.draw(5)
        }
        try menu("Copy Text")
        XCTAssertEqual(copied, [text])
        for action in ["Reply", "Edit"] {
            try menu(action)
            let bar = String(describing: window.value("quote"))
            XCTAssertTrue(bar.contains("The gift is a "), bar)
            XCTAssertFalse(bar.contains("kite"), bar)
        }
        XCTAssertEqual(window.value("draft"), .string(text))
    }

    func testMusicAndSelfDestructingMediaAreNamed() throws {
        let labels = try labels(), ada = SamplePeers.user(2, "Ada")
        func file(_ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
            TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                              mimeType: "", size: nil, attributes: attributes, alternativeRepresentations: [])
        }
        func track(_ title: String?, _ performer: String?) -> TelegramMediaFile {
            file([.FileName(fileName: "music.mp3"), .Audio(isVoice: false, duration: 60, title: title, performer: performer, waveform: nil)])
        }
        func check(_ media: Media, _ expected: String, _ timer: MessageAttribute? = nil, hidesText: Bool = false, line: UInt = #line) {
            let message = SamplePeers.service(.historyCleared, in: ada, by: ada).withUpdatedMedia([media]).withUpdatedAttributes(timer.map { [$0] } ?? [])
            XCTAssertEqual(labels.preview(message), expected, line: line)
            XCTAssertEqual(labels.preview(message.withUpdatedText("Look")), hidesText ? expected : expected + ", Look", line: line)
        }
        check(track("Morning Tone", "Alex"), "🎵 Morning Tone - Alex")
        check(track("Morning Tone", nil), "🎵 Morning Tone")
        check(track(" ", ""), "🎵 music.mp3")
        check(file([.FileName(fileName: "notes.txt")]), "notes.txt")

        let photo = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let video = file([.Video(duration: 4, size: PixelDimensions(width: 1, height: 1), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        check(photo, "Photo")
        check(video, "Video")
        for timer in [AutoclearTimeoutMessageAttribute(timeout: 10, countdownBeginTime: nil), AutoremoveTimeoutMessageAttribute(timeout: 10, countdownBeginTime: nil)] as [MessageAttribute] {
            check(photo, "self-destructing photo", timer, hidesText: true)
            check(video, "self-destructing video", timer, hidesText: true)
        }
        check(photo, "Photo", AutoremoveTimeoutMessageAttribute(timeout: 86_400, countdownBeginTime: nil))

        let expired: [(TelegramMediaExpiredContentData, String)] = [(.image, "Expired photo"), (.file, "Expired video"), (.voiceMessage, "voice message has expired"), (.videoMessage, "video message has expired")]
        for (data, name) in expired { check(TelegramMediaExpiredContent(data: data), name) }
    }
}
