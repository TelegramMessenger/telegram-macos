import TelegramCore
import TelegramMediaResources
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import FoundationUtils; import Colors; import Localization
@testable import ChatUI

private let deliveryCases: [(EngineMessage.Flags, Bool, Bool)] = [(.Unsent, true, false), (.Failed, false, true), ([], false, false)]

extension ChatHistoryMediaModeTests {
    private func checkDelivery(_ row: any ChatHistoryMessageRow, sending: Bool, failed: Bool, delivery: ChatCompactChrome.Delivery?,
                               expected: (sending: Bool, failed: Bool), label: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(sending, expected.sending, label, file: file, line: line)
        XCTAssertEqual(failed, expected.failed, label, file: file, line: line)
        XCTAssertEqual(delivery?.clock != nil, expected.sending, label, file: file, line: line)
        XCTAssertEqual(delivery?.failed != nil, expected.failed, label, file: file, line: line)
        XCTAssertEqual(row.historyRowActions.sending, expected.sending, label, file: file, line: line)
        XCTAssertEqual(row.historyRowActions.isFailed, expected.failed, label, file: file, line: line)
    }

    private func deliveryMessage(id: Int32 = 1, namespace: Int32 = Namespaces.Message.Local, flags: EngineMessage.Flags = [], chat: EngineRawPeer,
                                 extraPeers: [EngineRawPeer] = [], media: [EngineRawMedia], group: EngineMessage.GroupInfo? = nil,
                                 timestamp: Int32 = 1_800_000_000, attributes: [EngineMessage.Attribute] = []) -> EngineRawMessage {
        var peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>([chat.id: chat])
        for peer in extraPeers { peers[peer.id] = peer }
        return makeChatTestMessage(
            stableId: UInt32(id), id: EngineMessage.Id(peerId: chat.id, namespace: namespace, id: id),
            groupingKey: group.map { Int64($0.stableId) }, groupInfo: group, timestamp: timestamp,
            flags: flags, attributes: attributes, media: media, peers: peers
        )
    }

    private func highlightedEntry(_ message: EngineRawMessage, highlight: String? = nil) -> ChatHistoryEntry {
        let data = ChatHistoryEntryData(nil, MessageEntryAdditionalData(highlightFoundText: highlight.map { HighlightFoundText(query: $0, isMessage: true) }))
        return .MessageEntry(message, message.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, data)
    }

    private func deliveryAudioFile(_ id: Int64, round: Bool) -> TelegramMediaFile {
        let attrs: [TelegramMediaFileAttribute] = round
            ? [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)]
            : [.Audio(isVoice: false, duration: 150, title: "Track \(id)", performer: "Band", waveform: nil), .FileName(fileName: "track\(id).mp3")]
        return makeChatTestMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), resource: LocalFileMediaResource(fileId: id),
                                     mimeType: round ? "video/mp4" : "audio/mpeg", size: 600_000, attributes: attrs)
    }

    func testARefusedWelcomeMessageShowsItsFailureMark() throws {
        try cardContext { context, peer, _ in
            let editor = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .customChatContents(contents: AssistantContents(.welcomeMessages)))
            for state in [EphemeralOutgoingMessageAttribute.State.sending, .failed] {
                let message = deliveryMessage(namespace: Namespaces.Message.WelcomeMessageLocal, chat: peer, media: [],
                                              attributes: [EphemeralOutgoingMessageAttribute(botPeerId: peer.id, randomId: 1, state: state)]).withUpdatedText("Welcome")
                let row = try XCTUnwrap(prepareRows([bubbleTestEntry(message, isRead: false)], interaction: editor).first as? ChatCompactTextItem, "\(state)")
                _ = row.makeSize(460, oldWidth: 0)
                XCTAssertEqual(row.historyRowActions.isFailed, state == .failed)
                let geometry = try XCTUnwrap(row.geometry), frames = try XCTUnwrap(geometry.rightFrames)
                let mark = try XCTUnwrap(state == .failed ? frames.failed : frames.sending, "\(state)")
                XCTAssertTrue(frames.date == nil && geometry.visibilityBadgeFrame == nil && mark.maxX <= frames.width, "\(state) \(mark) \(frames.width)")
            }
        }
    }

    func testDeliveryStateResolution() {
        let chatId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let contact = TelegramMediaContact(firstName: "Ada", lastName: "Lovelace", phoneNumber: "+15550100", peerId: nil, vCardData: nil)
        for (flags, sending, failed) in [([.Unsent], true, false), ([.Failed, .Unsent], false, true), ([], false, false)] as [(EngineMessage.Flags, Bool, Bool)] {
            let msg = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: chatId, namespace: Namespaces.Message.Local, id: 1), timestamp: 1, flags: flags, media: [contact])
            let state = ChatCompactChrome.Delivery.state([msg], updating: false)
            XCTAssertEqual(state.sending, sending, "\(flags)")
            XCTAssertEqual(state.failed, failed, "\(flags)")
        }
    }

    func testOutgoingMediaAlbumDiceLocationAndCardSendingStates() throws {
        try cardContext { context, peer, interaction in
            let size = CGSize(width: 460, height: 0)
            let zip = localTestFile(12, mime: "application/zip", attributes: [.FileName(fileName: "Telegram Archive.zip")])
            let archive = zip.withUpdatedResource(LocalFileArchiveMediaResource(randomId: 12, path: "/archive"))
            let upload = deliveryMessage(flags: [.Unsent], chat: peer, media: [archive])
            XCTAssertNotNil(ChatCompactAttachmentItem.make(size, entry: bubbleTestEntry(upload, isRead: false), interaction: interaction, presentation: theme))
            for (stored, isReady) in [(.Local, true), (.Remote(progress: 0), false)] as [(EngineMediaResourceStatus, Bool)] {
                let known = expectation(description: "\(stored)")
                let status = ChatLoomDrawnRichMediaStatus.fileStatus(.single(stored), message: deliveryMessage(chat: peer, media: [archive]), context: context, archive: archive.resource as? LocalFileArchiveMediaResource)
                _ = status.start(next: {
                    XCTAssertEqual($0.archive == nil, isReady)
                    known.fulfill()
                })
                wait(for: [known], timeout: 5)
            }
            for round in [true, false] {
                for (flags, sending, failed) in deliveryCases {
                    let ns = flags.isEmpty ? Namespaces.Message.Cloud : Namespaces.Message.Local
                    let msg = deliveryMessage(namespace: ns, flags: flags, chat: peer, media: [deliveryAudioFile(11, round: round)])
                    let item = try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: bubbleTestEntry(msg, isRead: false), interaction: interaction, presentation: theme), "round \(round) \(flags)")
                    _ = item.makeSize(460, oldWidth: 0)
                    checkDelivery(item, sending: item.sending, failed: item.isFailed, delivery: item.delivery, expected: (sending, failed), label: "round \(round)")
                    if sending || failed { XCTAssertTrue(item.statusMarks.isEmpty) }
                }
            }

            let info = EngineMessage.GroupInfo(stableId: 7)
            for (flags, sending, failed) in deliveryCases.prefix(2) {
                let entries = [21, 22].map { bubbleTestEntry(deliveryMessage(id: Int32($0), flags: flags, chat: peer, media: [deliveryAudioFile(Int64($0), round: false)], group: info), isRead: false) }
                let item = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: .groupedPhotos(entries, groupInfo: info), interaction: interaction, presentation: theme), "album \(flags)")
                _ = item.makeSize(460, oldWidth: 0)
                checkDelivery(item, sending: item.sending, failed: item.isFailed, delivery: item.delivery, expected: (sending, failed))
            }

            let media: [EngineRawMedia] = [TelegramMediaDice(emoji: "🎲"), TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: nil)]
            for item in media {
                for (flags, sending, failed) in deliveryCases {
                    let ns = flags.isEmpty ? Namespaces.Message.Cloud : Namespaces.Message.Local
                    let entry = bubbleTestEntry(deliveryMessage(id: 31, namespace: ns, flags: flags, chat: peer, media: [item]), isRead: false)
                    let row: ChatCompactStickerLocationRow = try XCTUnwrap(item is TelegramMediaDice
                        ? ChatCompactStickerItem.make(size, entry: entry, interaction: interaction, presentation: theme)
                        : ChatCompactLocationItem.make(size, entry: entry, interaction: interaction, presentation: theme), "\(item) \(flags)")
                    _ = row.makeSize(460, oldWidth: 0)
                    checkDelivery(row, sending: row.sending, failed: row.isFailed, delivery: row.delivery, expected: (sending, failed), label: "\(item)")
                }
            }

            let contact = TelegramMediaContact(firstName: "Ada", lastName: "Lovelace", phoneNumber: "+15550100", peerId: nil, vCardData: "BEGIN:VCARD\nEND:VCARD")
            for (flags, sending, failed) in deliveryCases {
                let ns = flags.isEmpty ? Namespaces.Message.Cloud : Namespaces.Message.Local
                let msg = deliveryMessage(namespace: ns, flags: flags, chat: peer, media: [contact])
                let item = try XCTUnwrap(ChatCompactCardItem.make(size, entry: highlightedEntry(msg), interaction: interaction, presentation: theme), "card \(flags)")
                _ = item.makeSize(460, oldWidth: 0)
                checkDelivery(item, sending: item.sending, failed: item.isFailed, delivery: item.delivery, expected: (sending, failed))
                let frames = try XCTUnwrap(item.geometry?.rightFrames)
                XCTAssertEqual(frames.state == nil, sending || failed)
                XCTAssertEqual(frames.sending != nil, sending)
                XCTAssertEqual(frames.failed != nil, failed)
            }
        }
    }

    func testContactAndAttachmentRowsInSecretAndScheduledChats() throws {
        try cardContext { context, regular, history in
            let secretId = EnginePeer.Id(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(3))
            let secret = TelegramSecretChat(id: secretId, creationDate: 0, regularPeerId: regular.id, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
            let secretInteraction = ChatInteraction(chatLocation: .peer(secretId), context: context, mode: .history)
            let scheduled = ChatInteraction(chatLocation: .peer(regular.id), context: context, mode: .scheduled)
            let size = CGSize(width: 460, height: 0)
            let contact = TelegramMediaContact(firstName: "Ada", lastName: "Lovelace", phoneNumber: "+15550100", peerId: nil, vCardData: "BEGIN:VCARD\nEND:VCARD")

            let secretOut = deliveryMessage(id: 1, namespace: Namespaces.Message.Local, chat: secret, extraPeers: [regular], media: [contact])
            let secretIn = deliveryMessage(id: 2, namespace: Namespaces.Message.SecretIncoming, flags: [.Incoming], chat: secret, extraPeers: [regular], media: [contact])
            let cloud = deliveryMessage(id: 3, namespace: Namespaces.Message.Cloud, chat: regular, media: [contact])
            XCTAssertTrue(ChatCompactCardItem.eligible(highlightedEntry(secretOut), interaction: secretInteraction))
            XCTAssertTrue(ChatCompactCardItem.eligible(highlightedEntry(secretIn), interaction: secretInteraction))
            XCTAssertTrue(ChatCompactCardItem.eligible(highlightedEntry(cloud, highlight: "Ada"), interaction: history))

            let poll = TelegramMediaPoll(pollId: EngineMedia.Id(namespace: Namespaces.Media.CloudPoll, id: 1), publicity: .public, kind: .poll(multipleAnswers: false), text: "Lunch?", textEntities: [.init(range: 0..<5, type: .Spoiler)], options: [.init(text: "Yes", entities: [.init(range: 0..<3, type: .Spoiler)], opaqueIdentifier: Data([1]), date: nil, addedBy: nil)],
                                         correctAnswers: nil, results: .init(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false), isClosed: false, deadlineTimeout: 600, deadlineDate: nil, pollHash: 0)
            let todo = TelegramMediaTodo(flags: [], text: "Trip", textEntities: [], items: [.init(text: "Book", entities: [], id: 1)], completions: [])
            let untilOnline = translate(key: "Chat.Date.ScheduledUntilOnline", []), online = scheduleWhenOnlineTimestamp, later = Int32(1_800_000_000)
            var votes: [EngineMessage.Id] = []; for chat in [history, scheduled] { chat.vote = { id, _, _ in votes.append(id) } }
            for msg in [secretOut, secretIn] { XCTAssertEqual(ChatCompactCardItem.make(size, entry: highlightedEntry(msg), interaction: secretInteraction, presentation: theme).map { _ = $0.makeSize(460, oldWidth: 0); return $0.geometry?.drawable == true && $0.height > 0 }, true) }
            for (media, ns) in ([contact, poll, todo] as [EngineRawMedia]).flatMap({ [($0, Namespaces.Message.ScheduledCloud), ($0, Namespaces.Message.ScheduledLocal)] }) {
                for (time, attributes) in [(later, []), (online, []), (later, [ScheduledRepeatAttribute(repeatPeriod: 86400)])] {
                    let entry = highlightedEntry(deliveryMessage(id: 3, namespace: ns, chat: regular, media: [media], timestamp: time, attributes: attributes))
                    XCTAssertFalse(ChatCompactCardItem.eligible(entry, interaction: history))
                    let item = try XCTUnwrap(ChatCompactCardItem.make(size, entry: entry, interaction: scheduled, presentation: theme), "\(media) \(ns)")
                    _ = item.makeSize(460, oldWidth: 0)
                    XCTAssertTrue(item.geometry?.drawable == true && item.height > 0 && (item.fullDate == untilOnline) == (time == online), "\(media) \(time)")
                    XCTAssertEqual(item.activate("poll:option:AQ=="), media is TelegramMediaPoll)
                }
            }
            let sent = deliveryMessage(id: 3, namespace: Namespaces.Message.Cloud, chat: regular, media: [poll])
            let card = try XCTUnwrap(ChatCompactCardItem.make(size, entry: highlightedEntry(sent), interaction: history, presentation: theme))
            XCTAssertFalse(try XCTUnwrap(card.accessibilityValue).contains("Lunch"))
            XCTAssertTrue(try XCTUnwrap(card.accessibilityCustomActions).contains { $0.name == L.textView.transformSpoiler })
            XCTAssertFalse(card.accessibilityCustomActions?.contains { $0.name == "Yes" } == true)
            XCTAssertTrue(card.activate("poll:option:AQ==") && votes == [sent.id])
            for time in [later, online] {
                let pending = deliveryMessage(namespace: Namespaces.Message.ScheduledLocal, flags: [.Unsent], chat: regular, media: [], timestamp: time).withUpdatedText("Later")
                let row = try XCTUnwrap(prepareRows([highlightedEntry(pending)], interaction: scheduled).first as? ChatCompactTextItem)
                XCTAssertTrue((row.dateText?.string == untilOnline) == (time == online) && (row.fullDate == untilOnline) == (time == online), "\(time)")
            }

            let withTimer = deliveryMessage(id: 6, namespace: Namespaces.Message.Local, chat: secret, extraPeers: [regular], media: [contact],
                                            attributes: [AutoremoveTimeoutMessageAttribute(timeout: 3600, countdownBeginTime: context.timestamp)])
            let plainCard = try XCTUnwrap(ChatCompactCardItem.make(size, entry: highlightedEntry(secretOut), interaction: secretInteraction, presentation: theme))
            let timerCard = try XCTUnwrap(ChatCompactCardItem.make(size, entry: highlightedEntry(withTimer), interaction: secretInteraction, presentation: theme))
            XCTAssertNil(plainCard.countdownText)
            let countdown = try XCTUnwrap(timerCard.countdownText)
            let fullDate = try XCTUnwrap(timerCard.fullDate)
            XCTAssertTrue(countdown.hasPrefix(fullDate))
            XCTAssertGreaterThan(countdown.count, fullDate.count + 2)

            let voice = localTestFile(1, mime: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: Data(repeating: 3, count: 63))])
            let doc = localTestFile(2, mime: "application/pdf", attributes: [.FileName(fileName: "report.pdf")])
            for (media, name) in [(voice, "voice"), (doc, "file")] {
                for (ns, ts, flags) in [(Namespaces.Message.ScheduledCloud, Int32(1_800_000_000), EngineMessage.Flags()),
                                        (Namespaces.Message.ScheduledLocal, scheduleWhenOnlineTimestamp, EngineMessage.Flags.Unsent)] {
                    let entry = bubbleTestEntry(deliveryMessage(namespace: ns, flags: flags, chat: regular, media: [media], timestamp: ts))
                    let row = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: entry, interaction: scheduled, presentation: theme), "\(name) \(ns)")
                    XCTAssertGreaterThan(row.height, 0)
                    if ts == scheduleWhenOnlineTimestamp { XCTAssertFalse(row.fullDate.isEmpty) }
                    XCTAssertNil(ChatCompactAttachmentItem.make(size, entry: entry, interaction: history, presentation: theme), "\(name) in history")
                }
            }
        }
    }
}
