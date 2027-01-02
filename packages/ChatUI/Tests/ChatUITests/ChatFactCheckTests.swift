import Foundation
import ChatCore
import ChatModeTypes
import LoomCompiler
import LoomUI
import TelegramCore
import TelegramTheme
import LoomCore; import PlatformServices; import LoomSignalBridge; import Colors
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func factCheck(_ text: String, entities: [MessageTextEntity] = [], revealed: Bool = false) throws -> FactCheckMessageLayout {
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
        let peer = user(peerId, name: "Channel")
        let attr = FactCheckMessageAttribute(content: .Loaded(text: text, entities: entities, country: "US"), hash: 1)
        let msg = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000, flags: [.Incoming], author: peer, text: "Claim", attributes: [attr], peers: EngineSimpleDictionary([peerId: peer]))
        let bubble = theme.chat.bubble(true, true)
        return FactCheckMessageLayout(EngineMessage(msg), factCheck: attr, context: context, presentation: WPLayoutPresentation(text: bubble.text, activity: .init(main: PlatformColor(0x007aff)), link: bubble.link, selectText: bubble.selectText, renderType: .bubble, pattern: nil), chatInteraction: ChatInteraction(chatLocation: .peer(peerId), context: context, mode: .history), revealed: revealed)
    }

    func testFactCheckLayoutFoldingRemeasureEntitiesAndRevealActions() throws {
        let short = try factCheck("One\nTwo"); short.measure(for: 300)
        XCTAssertTrue(short.text.lineCount == 2 && short.size == CGSize(width: 300, height: 56))
        let folded = try factCheck("One\nTwo\nThree"); folded.measure(for: 300)
        XCTAssertTrue(folded.text.lineCount == 3 && folded.text.layoutSize.height == 48 && folded.size == CGSize(width: 300, height: 69) && folded.clarification == nil)
        let revealed = try factCheck("One\nTwo\nThree", revealed: true); revealed.measure(for: 300)
        let clar = try XCTUnwrap(revealed.clarification)
        XCTAssertTrue(clar.lineCount > 1 && clar.layoutSize.height == CGFloat(clar.lineCount) * 13 && revealed.size == CGSize(width: 300, height: 80 + clar.layoutSize.height))

        let narrow = try factCheck("One"); narrow.measure(for: 40)
        XCTAssertTrue(narrow.title.layoutSize.height == 16 && narrow.whatThisLayout.layoutSize.height == 13 && narrow.size.width == narrow.title.layoutSize.width + narrow.whatThisLayout.layoutSize.width + 30)

        let remeasure = try factCheck("The claim that the bridge was closed for the whole summer is wrong, it was open on every day except one.")
        remeasure.measure(for: 300)
        let wide = remeasure.text, wideLines = wide.lineCount
        remeasure.text.selectedRange.range = NSRange(location: 4, length: 5)
        remeasure.measure(for: 300); XCTAssertTrue(remeasure.text === wide)
        remeasure.measure(for: 220)
        XCTAssertTrue(remeasure.text.lineCount > wideLines && remeasure.text.layoutSize.width <= 200 && remeasure.text.selectedRange.range == NSRange(location: 4, length: 5))
        let narrowSize = remeasure.size
        remeasure.measure(for: 300); remeasure.measure(for: 220); XCTAssertEqual(remeasure.size, narrowSize)

        let entities = [MessageTextEntity(range: 0 ..< 4, type: .Bold), MessageTextEntity(range: 6 ..< 12, type: .Spoiler), MessageTextEntity(range: 17 ..< 19, type: .CustomEmoji(stickerPack: nil, fileId: 5_000_000_011))]
        for (isRev, suffixes) in [(false, ["fct", "fcw", "fcx"]), (true, ["fct", "fcw", "fcx", "fcc"])] {
            let layout = try factCheck("Bold, hidden and \u{1F600}\nsecond line\nthird line", entities: entities, revealed: isRev)
            layout.measure(for: 300)
            var chrome = ChatLoomDrawnRowChrome()
            XCTAssertTrue(ChatLoomDrawnRowChrome.addFactCheck(layout, frame: CGRect(origin: CGPoint(x: 40, y: 60), size: layout.size), into: &chrome))
            XCTAssertEqual(chrome.parts.map(\.suffix), suffixes)
            guard case let .record(bodyPlan) = chrome.factCheck?["tx"], case let .record(arrow) = chrome.factCheck?["ar"] else { return XCTFail() }
            XCTAssertTrue(bodyPlan["m"] == .bool(!isRev) && ChatHistoryStatus.rect(.record(arrow)) == CGRect(x: 40 + layout.size.width - 25, y: 60 + layout.size.height - 14, width: 15, height: 9) && arrow["c"] == ChatLoomDrawnRecord.color(layout.presentation.activity.main) && chrome.pictures.isEmpty && chrome.families.contains(.richText))
            var links: [String: ChatLoomTextBubble.Link] = [:]
            let body = try XCTUnwrap(ChatLoomTextBubble.hostParts(chrome.parts, prefix: "f", palette: 0, families: chrome.families, links: &links)?.first { $0.id == "f.fcx" }?.layout)
            XCTAssertTrue(body.lines.count == 3 && body.origins.map(\.y) == [13, 29, 45] && body.spoilers.count == 1 && body.emojis.count == 1)
        }

        var clicks: [EngineMessage.Id] = []
        folded.chatInteraction.revealFactCheck = { clicks.append($0) }
        let frame = CGRect(origin: CGPoint(x: 40, y: 60), size: folded.size)
        let root = LoomPlatformView.openPage(document: try LoomCompiler.compile("ZStack {}"), rendersInitially: false)
        func click(_ layout: FactCheckMessageLayout, _ x: CGFloat, _ y: CGFloat) -> Bool {
            ChatLoomDrawnRowActions.factCheck(layout, frame: frame, local: CGPoint(x: frame.minX + x, y: frame.minY + y), root: root, rootRect: { $0 })
        }
        XCTAssertTrue(click(folded, frame.width - 17, frame.height - 9) && click(folded, 12, 20) && !click(folded, frame.width - 60, 30) && !click(short, 12, 20))
        XCTAssertEqual(clicks, [folded.message.id, folded.message.id])
    }

    func testEditAndFactCheckShareMediaExclusions() throws {
        let chat = try resizeConversation(id: 4186, title: "Eligibility", forwardName: "Origin"), context = chat.interaction.interactionContext
        let now = context.account.network.getApproximateRemoteTimestamp()
        func edits(_ message: EngineRawMessage, ignorePoll: Bool = false) -> Bool { canEditMessage(message, chatInteraction: chat.interaction, context: context, ignorePoll: ignorePoll) }
        let label = TelegramMediaFileAttribute.Sticker(displayText: "😀", packReference: nil, maskData: nil), size = PixelDimensions(width: 240, height: 240)
        func video(_ flags: TelegramMediaVideoFlags) -> TelegramMediaFileAttribute { .Video(duration: 5, size: size, flags: flags, preloadSize: nil, coverTime: nil, videoCodec: nil) }
        func file(_ mime: String, _ attributes: TelegramMediaFileAttribute...) -> TelegramMediaFile { localTestFile(1, mime: mime, attributes: attributes) }
        let poll = TelegramMediaPoll(pollId: EngineMedia.Id(namespace: Namespaces.Media.CloudPoll, id: 1), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Q", textEntities: [], options: [], correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        let cases: [(name: String, media: EngineRawMedia?, edit: Bool, editIgnoringPoll: Bool, factCheck: Bool)] = [
            ("text", nil, true, true, true), ("photo", localTestPhoto(1), true, true, true), ("poll", poll, false, true, false),
            ("contact", TelegramMediaContact(firstName: "Ada", lastName: "", phoneNumber: "+15550100", peerId: nil, vCardData: nil), false, false, false),
            ("action", TelegramMediaAction(action: .groupCreated(title: "Team")), false, false, false), ("dice", TelegramMediaDice(emoji: "🎲", value: 4, gameOutcome: nil), false, false, false),
            ("map", TelegramMediaMap(latitude: 1, longitude: 1, heading: nil, accuracyRadius: nil, venue: nil), false, false, false),
            ("voice", file("audio/ogg", .Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: nil)), true, true, true),
            ("video", file("video/mp4", video([])), true, true, true), ("round", file("video/mp4", video([.instantRoundVideo])), false, false, false),
            ("sticker", file("image/webp", label), false, false, false), ("video sticker", file("video/webm", label, video([])), false, false, false),
            ("animated sticker", file("application/x-tgsticker", .FileName(fileName: "sticker.tgs"), label), false, false, false),
            ("animated emoji", file("application/x-tgsticker", .FileName(fileName: "telegram-animoji.tgs"), label), true, true, false)
        ]
        for item in cases {
            let message = chat.message(1, incoming: false, media: item.media.map { [$0] } ?? [], timestamp: now)
            XCTAssertEqual([edits(message), edits(message, ignorePoll: true), canFactCheck(message)], [item.edit, item.editIgnoringPoll, item.factCheck], item.name)
            XCTAssertFalse(edits(chat.message(1, incoming: true, media: message.media, timestamp: now), ignorePoll: true), item.name)
        }
        for blocked in [chat.message(1, incoming: false, timestamp: now - 3 * 86_400), chat.message(1, incoming: false, forward: chat.forward, timestamp: now),
                        chat.message(1, incoming: false, attributes: [AutoremoveTimeoutMessageAttribute(timeout: 60, countdownBeginTime: nil)], timestamp: now),
                        chat.message(1, incoming: false, attributes: [InlineBotMessageAttribute(peerId: chat.friend.id, title: nil)], timestamp: now)] {
            XCTAssertTrue(!edits(blocked, ignorePoll: true) && canFactCheck(blocked))
        }
    }
}
