import AppKit
import ChatHistoryModel
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private struct PollRow {
        let item: ChatCompactCardItem
        let interaction: ChatInteraction
        let message: Message
        let entry: ChatHistoryEntry
        let context: MediaModeTestContext
    }

    private func solutionText() -> (text: String, entities: [MessageTextEntity]) {
        let text = "  Answer secret code quote \u{1F600} see https://telegram.org end  "
        let ns = text as NSString
        func range(_ part: String) -> Range<Int> {
            let found = ns.range(of: part)
            return found.location ..< found.location + found.length
        }
        return (text, [MessageTextEntity(range: range("see"), type: .TextMention(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)))), MessageTextEntity(range: range("secret"), type: .Spoiler),
                       MessageTextEntity(range: range("code"), type: .Pre(language: nil)), MessageTextEntity(range: range("quote"), type: .BlockQuote(isCollapsed: false)),
                       MessageTextEntity(range: range("\u{1F600}"), type: .CustomEmoji(stickerPack: nil, fileId: 5_000_000_001))])
    }

    private func quiz(solution: TelegramMediaPollResults.Solution?, voted: Bool = true) -> TelegramMediaPoll {
        let options = ["Red", "Green", "Blue"].enumerated().map {
            TelegramMediaPollOption(text: $0.element, entities: [], opaqueIdentifier: Data([UInt8($0.offset)]), date: nil, addedBy: nil)
        }
        func voters(_ tag: UInt8, _ count: Int32, selected: Bool = false, correct: Bool = false) -> TelegramMediaPollOptionVoters {
            TelegramMediaPollOptionVoters(selected: selected, opaqueIdentifier: Data([tag]), count: count, isCorrect: correct)
        }
        return TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 9_200_001), publicity: .anonymous, kind: .quiz(multipleAnswers: false),
                                 text: "Pick a colour", textEntities: [], options: options, correctAnswers: [Data([1])],
                                 results: TelegramMediaPollResults(voters: [voters(0, 12, selected: voted), voters(1, 30, correct: true), voters(2, 7)], totalVoters: 49,
                                                                   recentVoters: [], solution: solution, hasUnseenVotes: nil, canViewStats: false),
                                 isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
    }

    private func pollRow(poll: TelegramMediaPoll, text: String = "", attributes: [MessageAttribute] = [], revealed: Bool = false, incoming: Bool = true,
                         bubble: Bool = true, bot: Bool = false, timestamp: Int32 = 1_800_000_000, id: Int32 = 1, flags: MessageFlags = [],
                         translate: ChatLiveTranslateContext.State.Result? = nil, quoteRevealed: Set<Int> = [], in context: MediaModeTestContext) throws -> PollRow {
        let plain = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Alice")
        let peer = bot ? TelegramUser(id: plain.id, accessHash: nil, firstName: "Quizzer", lastName: nil, username: nil, phone: nil, photo: [],
                                      botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
                                      storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                                      subscriberCount: nil, verificationIconFileId: nil) : plain
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peer.id] = peer
        let message = Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil,
                              groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: incoming ? flags.union(.Incoming) : flags, tags: [], globalTags: [],
                              localTags: [], customTags: [], forwardInfo: nil, author: peer, text: text, attributes: attributes, media: [poll], peers: peers,
                              associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let data = ChatHistoryEntryData(nil, MessageEntryAdditionalData(translate: translate, solutionRevealed: revealed, quoteRevealed: quoteRevealed))
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, bubble ? .bubble : .list, .Full(rank: nil, rankType: .none, header: .normal), nil, data)
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let item = try XCTUnwrap(ChatCompactCardItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme))
        _ = item.makeSize(460, oldWidth: 0)
        return PollRow(item: item, interaction: interaction, message: message, entry: entry, context: context)
    }

    func testRevealedExplanationWithSpoilerCodeQuoteAndCustomEmojiStillDrawsTheCard() throws {
        try withContext { context in
            let parts = solutionText()
            let poll = quiz(solution: .init(text: parts.text, entities: parts.entities))
            for bubble in [true, false] {
                let row = try pollRow(poll: poll, revealed: true, bubble: bubble, in: context)
                let drawn = try XCTUnwrap(row.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2), "bubble \(bubble)")
                let anchors = Set(drawn.extras.anchors.map(\.0))
                XCTAssertTrue(anchors.contains("poll:explanation:close"), "bubble \(bubble)")
                XCTAssertFalse(anchors.contains("poll:solution"))
            }
        }
    }

    func testExplanationLinkLandsOnItsEntityAndLeadingBlanksAreTrimmed() throws {
        try withContext { context in
            let parts = solutionText()
            let poll = quiz(solution: .init(text: parts.text, entities: parts.entities))
            let row = try pollRow(poll: poll, revealed: true, in: context)
            let source = try XCTUnwrap(ChatCompactPollCard.source(row.message, entry: row.entry, context: context, interaction: row.interaction, presentation: theme,
                                                                   isIncoming: true))
            let string = try XCTUnwrap(source.explanation).string
            XCTAssertTrue(string.string.contains("\nAnswer secret"), string.string.debugDescription)
            XCTAssertTrue(string.string.hasSuffix(" end"), string.string.debugDescription)
            var linked: [String] = []
            string.enumerateAttribute(.link, in: NSRange(location: 0, length: string.length), options: []) { value, range, _ in
                if value != nil { linked.append((string.string as NSString).substring(with: range)) }
            }
            XCTAssertEqual(linked, ["see"])
        }
    }

    func testTheLampAndCloseAnchorsToggleTheExplanationThroughTheRow() throws {
        try withContext { context in
            let parts = solutionText()
            let poll = quiz(solution: .init(text: parts.text, entities: parts.entities))
            var toggled: [MessageId] = []
            for revealed in [false, true] {
                let row = try pollRow(poll: poll, revealed: revealed, in: context)
                row.interaction.togglePollSolution = { toggled.append($0) }
                let drawn = try XCTUnwrap(row.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2))
                let anchors = Set(drawn.extras.anchors.map(\.0))
                XCTAssertEqual(anchors.contains("poll:solution"), !revealed)
                XCTAssertEqual(anchors.contains("poll:explanation:close"), revealed)
                XCTAssertTrue(row.item.activate(revealed ? "poll:explanation:close" : "poll:solution"))
            }
            XCTAssertEqual(toggled.count, 2)
            let row = try pollRow(poll: poll, in: context)
            XCTAssertFalse(row.item.activate("poll:bogus"))
        }
    }

    func testDescriptionAndRichQuestionDrawForARealRow() throws {
        try withContext { context in
            let poll = quiz(solution: nil)
            let mention = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 6 ..< 11, type: .TextMention(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))))])
            let row = try pollRow(poll: poll, text: "Hello Alice, vote for your favourite", attributes: [mention], in: context)
            let drawn = try XCTUnwrap(row.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2))
            XCTAssertTrue(drawn.extras.parts.contains(where: { $0.suffix == "pd" }))
            let source = try XCTUnwrap(ChatCompactPollCard.source(row.message, entry: row.entry, context: context, interaction: row.interaction, presentation: theme,
                                                                   isIncoming: true))
            let description = try XCTUnwrap(source.description)
            var linked: [String] = []
            description.enumerateAttribute(.link, in: NSRange(location: 0, length: description.length), options: []) { value, range, _ in
                if value != nil { linked.append((description.string as NSString).substring(with: range)) }
            }
            XCTAssertEqual(linked, ["Alice"])
        }
    }

    func testExpandableQuoteInDrawnPollDescription() throws {
        try withContext { context in
            let poll = quiz(solution: nil)
            let text = "First line\nSecond line\nThird line\nFourth line\nFifth line"
            let attributes = TextEntitiesMessageAttribute(entities: [
                MessageTextEntity(range: 0 ..< text.utf16.count, type: .BlockQuote(isCollapsed: true))
            ])
            var revealed: Set<Int> = []
            func row() throws -> (PollRow, ChatLoomDrawnTextRun) {
                let row = try pollRow(poll: poll, text: text, attributes: [attributes], quoteRevealed: revealed, in: context)
                let bubble = try XCTUnwrap(row.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2))
                let owner = ChatLoomDrawnRows(textOffset: 0)
                owner.begin(row.item, key: 1, revision: 1, palette: LoomTheme.light.identity, candidate: .bubble(bubble))
                defer { owner.end(row.item) }
                let layout = try XCTUnwrap(owner.registration(for: 1))
                let run = try XCTUnwrap(layout.textRuns.first { $0.kind == .quoteExpand(block: 0) })
                XCTAssertEqual(run.part, "pd0")
                XCTAssertTrue(layout.regions.contains { $0.region == .quoteExpand && $0.frame == run.frame })
                XCTAssertEqual(registeredQuoteHeight(layout.value, block: 0), Double(run.frame.height))
                return (row, run)
            }
            let (collapsed, run) = try row()
            XCTAssertEqual(run.layout.lines.count, 5)
            XCTAssertLessThan(run.frame.height, run.layout.layoutSize.height)
            collapsed.interaction.toggleQuote = { [messageId = collapsed.message.id] index in
                XCTAssertEqual(index, QuoteMessageIndex(messageId: messageId, index: 0))
                revealed.insert(index.index)
            }
            XCTAssertTrue(run.perform(item: collapsed.item, window: nil))
            let (expanded, expandedRun) = try row()
            XCTAssertEqual(expandedRun.frame.height, expandedRun.layout.layoutSize.height)
            XCTAssertGreaterThan(expanded.item.height, collapsed.item.height)
        }
    }

    func testARowIsOnScreenOnlyWhenItIsPositionedAndRealised() {
        XCTAssertTrue(ChatLoomHistoryList.isOnScreen(positioned: true, realised: true))
        XCTAssertFalse(ChatLoomHistoryList.isOnScreen(positioned: true, realised: false))
        XCTAssertFalse(ChatLoomHistoryList.isOnScreen(positioned: false, realised: true))
        XCTAssertFalse(ChatLoomHistoryList.isOnScreen(positioned: false, realised: false))
    }

    func testDeadlinePollCountsDownUnderTheTypeLineUntilTheViewerVotes() throws {
        try withContext { context in
            let base = quiz(solution: nil, voted: false)
            let deadlinePoll = TelegramMediaPoll(pollId: base.pollId, publicity: .anonymous, kind: .poll(multipleAnswers: false), text: base.text, textEntities: [],
                                                 options: base.options, correctAnswers: nil,
                                                 results: TelegramMediaPollResults(voters: nil, totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                                                 isClosed: false, deadlineTimeout: 3600, deadlineDate: nil, pollHash: 0)
            XCTAssertTrue(ChatCompactPollCard.showResultsIn(deadlinePoll, isClosed: false, hasVoted: false))
            XCTAssertFalse(ChatCompactPollCard.showResultsIn(deadlinePoll, isClosed: false, hasVoted: true))
            XCTAssertFalse(ChatCompactPollCard.showResultsIn(deadlinePoll, isClosed: true, hasVoted: false))
            XCTAssertFalse(ChatCompactPollCard.showResultsIn(base, isClosed: false, hasVoted: false))
            let row = try pollRow(poll: deadlinePoll, in: context)
            let drawn = try XCTUnwrap(row.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2))
            let countdown = try XCTUnwrap(drawn.extras.rich.first(where: { $0.custom == ChatLoomDrawnPoll.timeKind }))
            XCTAssertEqual(countdown.frame.height, ChatLoomDrawnPoll.resultsInHeight)
            XCTAssertFalse(drawn.extras.rich.contains(where: { $0.id.hasPrefix("poll.timer") || $0.id.hasPrefix("poll.resultsIn") }))
            XCTAssertEqual(ChatLoomDrawnPoll.timeText(remaining: 3725), "1:02:05")
            XCTAssertEqual(ChatLoomDrawnPoll.timeText(remaining: 65), "01:05")
            XCTAssertEqual(ChatLoomDrawnPoll.timeText(remaining: 0), "00:00")
            XCTAssertTrue(ChatLoomDrawnPoll.resultsIn(until: 1_000_000 + 10, now: 1_000_000).live)
            XCTAssertFalse(ChatLoomDrawnPoll.resultsIn(until: 1_000_000, now: 1_000_005).live)
        }
    }

    private func openPoll(_ base: TelegramMediaPoll, openAnswers: Bool) -> TelegramMediaPoll {
        TelegramMediaPoll(pollId: base.pollId, publicity: .anonymous, kind: .poll(multipleAnswers: false), text: base.text, textEntities: [], options: base.options,
                          correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                          isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0, openAnswers: openAnswers)
    }

    func testOpenAnswersPollShowsAnAddOptionRowThatOpensTheEditor() throws {
        try withContext { context in
            let base = quiz(solution: nil, voted: false)
            XCTAssertTrue(ChatCompactPollCard.canAddOption(openPoll(base, openAnswers: true), isClosed: false, limit: 10))
            XCTAssertFalse(ChatCompactPollCard.canAddOption(openPoll(base, openAnswers: true), isClosed: false, limit: 3))
            XCTAssertFalse(ChatCompactPollCard.canAddOption(openPoll(base, openAnswers: true), isClosed: true, limit: 10))
            XCTAssertFalse(ChatCompactPollCard.canAddOption(openPoll(base, openAnswers: false), isClosed: false, limit: 10))
            let closedRow = try pollRow(poll: openPoll(base, openAnswers: false), in: context)
            let openRow = try pollRow(poll: openPoll(base, openAnswers: true), in: context)
            XCTAssertGreaterThan(openRow.item.geometry?.height ?? 0, closedRow.item.geometry?.height ?? 0)
            let drawn = try XCTUnwrap(openRow.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2))
            XCTAssertTrue(drawn.extras.anchors.contains(where: { $0.0 == "poll:addOption" }))
            XCTAssertFalse(try XCTUnwrap(closedRow.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2)).extras.anchors.contains(where: { $0.0 == "poll:addOption" }))
            XCTAssertFalse(closedRow.item.activate("poll:addOption"))
        }
    }

    func testBotQuizHasNoActionNoTotalAndTheQuizTypeLine() throws {
        try withContext { context in
            let poll = quiz(solution: nil, voted: false)
            let botRow = try pollRow(poll: poll, bot: true, in: context)
            let source = try XCTUnwrap(ChatCompactPollCard.source(botRow.message, entry: botRow.entry, context: context, interaction: botRow.interaction,
                                                                   presentation: theme, isIncoming: true))
            XCTAssertTrue(source.isBotQuiz)
            XCTAssertNil(source.actionText)
            XCTAssertNil(source.total)
            XCTAssertEqual(source.type.string, ChatUI.L.chat.quizTextType)
            let regular = try pollRow(poll: poll, in: context)
            let regularSource = try XCTUnwrap(ChatCompactPollCard.source(regular.message, entry: regular.entry, context: context, interaction: regular.interaction,
                                                                          presentation: theme, isIncoming: true))
            XCTAssertFalse(regularSource.isBotQuiz)
            XCTAssertNotNil(regularSource.total)
            XCTAssertNotNil(botRow.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2))
        }
    }

    func testTranslatedPollUsesTheTranslatedTextAndShimmersWhileLoading() throws {
        try withContext { context in
            let poll = quiz(solution: .init(text: "Original solution", entities: []))
            let translation = TranslationMessageAttribute(text: "Choisissez une couleur", entities: [],
                                                          additional: [.init(text: "Rouge", entities: []), .init(text: "Vert", entities: []), .init(text: "Bleu", entities: [])],
                                                          pollSolution: .init(text: "Solution traduite", entities: []), toLang: "fr")
            let done = try pollRow(poll: poll, attributes: [translation], translate: .complete(toLang: "fr"), in: context)
            let source = try XCTUnwrap(ChatCompactPollCard.source(done.message, entry: done.entry, context: context, interaction: done.interaction, presentation: theme,
                                                                   isIncoming: true))
            XCTAssertEqual(source.title.string, "Choisissez une couleur")
            XCTAssertEqual(source.options.map { $0.name.string }, ["Rouge", "Vert", "Bleu"])
            XCTAssertEqual(source.poll.results.solution?.text, "Solution traduite")
            XCTAssertFalse(source.isTranslateLoading)
            let loading = try pollRow(poll: poll, translate: .loading(toLang: "fr"), in: context)
            let drawn = try XCTUnwrap(loading.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2))
            XCTAssertTrue(drawn.extras.rich.contains(where: { $0.id == "poll.title.shimmer" }))
            let shimmers = drawn.extras.rich.filter { $0.custom == ChatLoomDrawnPoll.shimmerKind }
            XCTAssertEqual(shimmers.count, 1 + poll.options.count)
            XCTAssertEqual(Set(shimmers.map(\.id)).count, shimmers.count)
        }
    }

    private func mapPoll(attached: Media?) -> TelegramMediaPoll {
        let base = quiz(solution: nil, voted: false)
        return TelegramMediaPoll(pollId: base.pollId, publicity: .anonymous, kind: .poll(multipleAnswers: false), text: base.text, textEntities: [], options: base.options,
                                 correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                                 isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0, attachedMedia: attached)
    }

    func testPollWithAMapDrawsTheSnapshotAboveTheQuestion() throws {
        try withContext { context in
            let map = TelegramMediaMap(latitude: 25.2, longitude: 55.3, heading: nil, accuracyRadius: nil, venue: nil)
            let plain = try pollRow(poll: mapPoll(attached: nil), in: context)
            let withMap = try pollRow(poll: mapPoll(attached: map), in: context)
            XCTAssertEqual((withMap.item.geometry?.height ?? 0) - (plain.item.geometry?.height ?? 0), 120 + ChatHistoryMetrics.defaultContentInnerInset, accuracy: 1)
            let drawn = try XCTUnwrap(withMap.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2))
            let anchors = Dictionary(drawn.extras.anchors.map { ($0.0, $0.1) }, uniquingKeysWith: { first, _ in first })
            let media = try XCTUnwrap(anchors["poll:media"])
            XCTAssertEqual(media.height, 120, accuracy: 0.5)
            XCTAssertTrue(drawn.extras.rich.contains(where: { $0.id == "poll.media" }))
            XCTAssertTrue(drawn.extras.rich.contains(where: { $0.id == "poll.media.pin" }))
            let question = try XCTUnwrap(drawn.body)
            XCTAssertLessThan(media.maxY, question.origin.y + 1)
        }
    }

    func testOptionsWithMediaDrawA34ptThumbnailEach() throws {
        try withContext { context in
            let image = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 9_500_001),
                                           representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 480, height: 320), resource: LocalFileMediaResource(fileId: 9_500_001),
                                                                                              progressiveSizes: [], immediateThumbnailData: nil)],
                                           immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let map = TelegramMediaMap(latitude: 25.2, longitude: 55.3, heading: nil, accuracyRadius: nil, venue: nil)
            let options = [TelegramMediaPollOption(text: "Photo", entities: [], opaqueIdentifier: Data([0]), media: image, date: nil, addedBy: nil),
                           TelegramMediaPollOption(text: "Place", entities: [], opaqueIdentifier: Data([1]), media: map, date: nil, addedBy: nil),
                           TelegramMediaPollOption(text: "Plain", entities: [], opaqueIdentifier: Data([2]), date: nil, addedBy: nil)]
            let base = quiz(solution: nil, voted: false)
            let poll = TelegramMediaPoll(pollId: base.pollId, publicity: .anonymous, kind: .poll(multipleAnswers: false), text: base.text, textEntities: [], options: options,
                                         correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                                         isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
            let row = try pollRow(poll: poll, in: context)
            let drawn = try XCTUnwrap(row.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2))
            let thumbnails = drawn.extras.anchors.filter { $0.0.hasSuffix(":media") && $0.0.hasPrefix("poll:option:") }
            XCTAssertEqual(thumbnails.count, 2)
            for thumbnail in thumbnails {
                XCTAssertEqual(thumbnail.1.width, ChatLoomDrawnPoll.optionMediaSize)
                XCTAssertEqual(thumbnail.1.height, ChatLoomDrawnPoll.optionMediaSize)
            }
            XCTAssertEqual(drawn.extras.rich.filter { $0.id.hasSuffix(".media") && $0.id.hasPrefix("poll.o") }.count, 2)
        }
    }

    func testOptionMediaOpensTheGalleryAtItsOwnEntry() throws {
        try withContext { context in
            let image = { (id: Int64) in
                TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id),
                                   representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 480, height: 320), resource: LocalFileMediaResource(fileId: id),
                                                                                      progressiveSizes: [], immediateThumbnailData: nil)],
                                   immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            }
            let map = TelegramMediaMap(latitude: 25.2, longitude: 55.3, heading: nil, accuracyRadius: nil, venue: nil)
            let options = [TelegramMediaPollOption(text: "One", entities: [], opaqueIdentifier: Data([0]), media: image(9_600_001), date: nil, addedBy: nil),
                           TelegramMediaPollOption(text: "Place", entities: [], opaqueIdentifier: Data([1]), media: map, date: nil, addedBy: nil),
                           TelegramMediaPollOption(text: "Two", entities: [], opaqueIdentifier: Data([2]), media: image(9_600_002), date: nil, addedBy: nil)]
            let base = quiz(solution: nil, voted: false)
            let poll = TelegramMediaPoll(pollId: base.pollId, publicity: .anonymous, kind: .poll(multipleAnswers: false), text: base.text, textEntities: [], options: options,
                                         correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                                         isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
            let row = try pollRow(poll: poll, in: context)
            guard case let .poll(card) = row.item.card else { return XCTFail("expected a poll card") }
            let first = try XCTUnwrap(card.galleryMedias(opening: Data([0])))
            XCTAssertEqual(first.medias.count, 2)
            XCTAssertEqual(first.index, 0)
            XCTAssertEqual(try XCTUnwrap(card.galleryMedias(opening: Data([2]))).index, 1)
            XCTAssertNil(card.galleryMedias(opening: Data([1])))
            XCTAssertFalse(card.openOptionMedia(Data([9]), interaction: row.interaction))
        }
    }

    private func deadlinePoll(timeout: Int32) -> TelegramMediaPoll {
        let base = quiz(solution: nil, voted: false)
        return TelegramMediaPoll(pollId: base.pollId, publicity: .anonymous, kind: .poll(multipleAnswers: false), text: base.text, textEntities: [], options: base.options,
                                 correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                                 isClosed: false, deadlineTimeout: timeout, deadlineDate: nil, pollHash: 0)
    }

    func testAnExpiredDeadlinePollNeverInvalidatesItsRowWhileItDraws() throws {
        try withContext { context in
            let owner = NSObject()
            var invalidations = 0
            ChatLoomDrawnRichTextRefresh.register(owner) { _ in invalidations += 1 }
            let row = try pollRow(poll: deadlinePoll(timeout: 60), timestamp: 1_700_000_000, in: context)
            for _ in 0 ..< 3 {
                let drawn = try XCTUnwrap(row.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2))
                XCTAssertTrue(drawn.extras.rich.contains(where: { $0.custom == ChatLoomDrawnPoll.timeKind }))
            }
            XCTAssertEqual(invalidations, 0)
            XCTAssertFalse(ChatLoomDrawnPoll.resultsIn(until: 1_700_000_060, now: currentNow()).live)
        }
    }

    private func currentNow() -> Int32 { ChatLoomDrawnPoll.currentTimestamp(0) }

    func testProtectionRuleOnlyProtectsCopyProtectedMessages() throws {
        let plain = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), namespace: Namespaces.Message.Cloud, id: 1),
                            globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [],
                            forwardInfo: nil, author: nil, text: "", attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [],
                            associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        XCTAssertFalse(ChatCompactPollCard.mediaProtected(plain, cachedData: nil))
        XCTAssertTrue(ChatCompactPollCard.mediaProtected(plain.withUpdatedFlags(.CopyProtected), cachedData: nil))
    }

    private func document(_ id: Int64) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [],
                          videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/pdf", size: 1000,
                          attributes: [.FileName(fileName: "report.pdf")], alternativeRepresentations: [])
    }

    func testPollDocumentsAreCopyProtectedExactlyInProtectedChats() throws {
        installPreviewHooks()
        try withContext { context in
            let base = quiz(solution: nil, voted: false)
            for protected in [false, true] {
                let flags: MessageFlags = protected ? .CopyProtected : []
                let attached = mapPoll(attached: document(9_900_001))
                let row = try pollRow(poll: attached, flags: flags, in: context)
                let source = try XCTUnwrap(ChatCompactPollCard.source(row.message, entry: row.entry, context: context, interaction: row.interaction, presentation: theme, isIncoming: true))
                let parameters = try XCTUnwrap(source.attached?.layout?.parameters as? ChatFileLayoutParameters)
                XCTAssertEqual(parameters.isCopyProtected, protected, "attached, protected \(protected)")
                XCTAssertEqual(source.attached?.layout?.parameters?.isProtected, protected)

                let withSolution = quiz(solution: .init(text: "See the report", entities: [], media: document(9_900_002)), voted: true)
                let explained = try pollRow(poll: withSolution, revealed: true, flags: flags, in: context)
                let explainedSource = try XCTUnwrap(ChatCompactPollCard.source(explained.message, entry: explained.entry, context: context, interaction: explained.interaction,
                                                                                presentation: theme, isIncoming: true))
                let layout = try XCTUnwrap(explainedSource.explanation?.webpage as? WPMediaLayout)
                XCTAssertEqual((layout.parameters as? ChatFileLayoutParameters)?.isCopyProtected, protected, "explanation, protected \(protected)")
                XCTAssertEqual(layout.parameters?.isProtected, protected)
            }
        }
    }

    func testRowStateOfRowsOffScreenIsKeptAndTheirInvalidationWaits() throws {
        ChatMediaUIHooks.install(.placeholder)
        try withContext { context in
            let rows = try (1 ... 6).map { try pollRow(poll: deadlinePoll(timeout: 3600), id: Int32($0), in: context).item }
            let frame = CGRect(x: 0, y: 0, width: 460, height: 160)
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
            let list = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: environment, frame: frame, bubbleShape: .direct))
            window.contentView?.addSubview(list.view)
            list.set(newestFirst: rows.reversed(), animated: false, drawnWidth: .init(points: frame.width, epoch: 1, isSettled: true))
            let farthest = try XCTUnwrap(rows.first)
            let key = list.key(for: farthest)
            XCTAssertNil(list.drawnRows?.token(for: key), "the oldest row must be off screen")
            ChatLoomDrawnRowState.set(farthest, id: "pollTime", value: .string("results in 01:00"))
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            XCTAssertTrue(list.rowStateKeys.contains("\(key)"))
            ChatLoomDrawnRichTextRefresh.invalidate(farthest)
            XCTAssertTrue(list.pendingInvalidations.contains(key))
        }
    }
}
