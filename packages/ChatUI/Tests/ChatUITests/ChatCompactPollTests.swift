import ChatPollRules
import HostedRows
@testable import InputDataUI
import LoomCompiler
import Localization
import TelegramCore
@testable import ChatUI

final class ChatCompactPollSolutionTests: ChatUITestCase {
    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(5))

    private func quizPoll(id: Int64, selected: UInt8?, solution: TelegramMediaPollResults.Solution? = nil, isClosed: Bool = false, deadlineTimeout: Int32? = nil) -> TelegramMediaPoll {
        let options = [("Red", UInt8(0)), ("Green", 1), ("Blue, a longer answer that wraps onto a second line", 2)].map {
            TelegramMediaPollOption(text: $0.0, entities: [], opaqueIdentifier: Data([$0.1]), date: nil, addedBy: nil)
        }
        let voters = zip([0, 1, 2] as [UInt8], [12, 30, 7] as [Int32]).map {
            TelegramMediaPollOptionVoters(selected: selected == $0, opaqueIdentifier: Data([$0]), count: $1, isCorrect: $0 == 1)
        }
        return TelegramMediaPoll(pollId: EngineMedia.Id(namespace: Namespaces.Media.CloudPoll, id: id), publicity: .anonymous, kind: .quiz(multipleAnswers: false),
                                 text: "Quiz \(id)", textEntities: [], options: options, correctAnswers: [Data([1])],
                                 results: TelegramMediaPollResults(voters: voters, totalVoters: 49, recentVoters: [], solution: solution, hasUnseenVotes: nil, canViewStats: false),
                                 isClosed: isClosed, deadlineTimeout: deadlineTimeout, deadlineDate: nil, pollHash: 0)
    }

    private func source(_ poll: TelegramMediaPoll, revealed: Bool = false, action: String? = nil, titleOverride: String? = nil,
                        showsSolutionOverride: Bool? = nil, description: ChatCompactCaption.Text? = nil, isTranslateLoading: Bool = false,
                        attached: ChatCompactPollCard.AttachedSource? = nil) -> ChatCompactPollCard.Source {
        let text = theme.chat.bubble(true, false).text
        let gray = theme.chat.bubble(true, false).grayText
        let options = poll.options.map { opt -> ChatCompactPollCard.OptionSource in
            let vote = poll.results.voters?.first(where: { $0.opaqueIdentifier == opt.opaqueIdentifier })
            return .init(option: opt, name: .init(opt.text, color: text, font: .normal(.text)), percent: vote == nil ? nil : 0.5, realPercent: vote == nil ? 0 : 33,
                         voteCount: vote?.count ?? 0, isSelected: vote?.selected ?? false, isCorrect: vote?.isCorrect, isMultipleSelected: false,
                         isLoading: false, hideResults: false, recentVoters: [], media: nil)
        }
        let explanation = revealed ? poll.results.solution.map {
            ChatCompactPollCard.ExplanationSource(spans: ChatTextSpans("Explanation\n\($0.text)", color: text, font: .normal(.text)),
                                                  activity: .init(main: PlatformColor.black, secondary: nil, tertiary: nil), linkIsText: false, webpage: nil)
        } : nil
        let msg = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1, flags: [.Incoming], media: [poll])
        return .init(poll: poll, message: msg, isIncoming: true, isBubbled: false, grayColor: gray, identifiers: [], isLoading: false, isClosed: poll.isClosed,
                     title: .init(titleOverride ?? poll.text, color: text, font: .medium(.text)), description: description,
                     style: .init(selectText: PlatformColor(0x0000ff), strokeLinks: false, mayItems: true, spoilerColor: PlatformColor(white: 0.5, alpha: 1), spoilerRevealed: false),
                     type: .init(poll.title, color: gray, font: .normal(12)), total: action == nil ? .init("62 votes", color: gray, font: .normal(12)) : nil,
                     actionText: action, actionEnabled: false, options: options, showsSolution: showsSolutionOverride ?? (ChatPollRules(poll).solution != nil),
                     explanation: explanation, showResultsIn: false, deadlineEnd: nil, canAddOption: false, isBotQuiz: false,
                     isTranslateLoading: isTranslateLoading, attached: attached, account: nil, timeDifference: 0)
    }

    private func draw(_ source: ChatCompactPollCard.Source) throws -> (card: ChatCompactPollCard, bubble: ChatLoomTextBubble) {
        let card = try XCTUnwrap(ChatCompactPollCard.make(source, blockWidth: 300))
        let backdrop = try XCTUnwrap(ChatLoomBubbleBackdrop.list(width: 400, height: card.contentSize.height + 40))
        var chrome = ChatLoomDrawnChrome(rowItem: nil, rowContext: nil, backdrop: backdrop,
                                         content: CGRect(x: 11, y: 8, width: card.contentSize.width, height: card.contentSize.height), stamp: .zero,
                                         time: nil, state: nil, read: nil, fillMode: ChatLoomTextBubble.stretchFill, families: [])
        return (card, try XCTUnwrap(ChatLoomDrawnPoll.draw(card, presentation: theme, chrome: &chrome, listScale: 2)))
    }

    private func anchors(_ bubble: ChatLoomTextBubble) -> [String: CGRect] {
        Dictionary(bubble.extras.anchors.map { ($0.0, $0.1) }, uniquingKeysWith: { first, _ in first })
    }

    func testPollCardSolutionGeometryHitTestingAttachmentWrapAndDeadlineClamp() throws {
        let wrong = quizPoll(id: 4, selected: 0, solution: .init(text: "Green is right", entities: []))
        let closed = quizPoll(id: 5, selected: nil, solution: .init(text: "Green is right", entities: []), isClosed: true)
        let plain = quizPoll(id: 3, selected: 1)

        let (collapsed, collapsedBubble) = try draw(source(wrong))
        let bulb = try XCTUnwrap(anchors(collapsedBubble)["poll:solution"])
        XCTAssertEqual(bulb.maxX, collapsed.contentSize.width - ChatLoomDrawnPoll.solutionRightInset, accuracy: 0.5)
        XCTAssertNotNil(anchors(try draw(source(closed)).bubble)["poll:solution"])
        XCTAssertNil(anchors(try draw(source(plain)).bubble)["poll:solution"])

        let (expanded, expandedBubble) = try draw(source(wrong, revealed: true))
        let expAnchors = anchors(expandedBubble)
        let block = try XCTUnwrap(expAnchors["poll:explanation"])
        XCTAssertTrue(block.contains(try XCTUnwrap(expAnchors["poll:explanation:close"])))
        let expOffset = block.height + ChatHistoryMetrics.defaultContentInnerInset
        XCTAssertEqual(expanded.contentSize.height - collapsed.contentSize.height, expOffset, accuracy: 0.5)
        var firstOpt: CGFloat = 0
        while collapsed.optionIndex(at: CGPoint(x: 20, y: firstOpt)) != 0 { firstOpt += 1 }
        XCTAssertEqual(expanded.optionIndex(at: CGPoint(x: 20, y: firstOpt + 2 + expOffset)), 0)
        XCTAssertNotEqual(expanded.optionIndex(at: CGPoint(x: 20, y: firstOpt + 2)), 0)

        let longTitle = String(repeating: "W", count: 90)
        let narrow = try XCTUnwrap(ChatCompactPollCard.make(source(wrong, titleOverride: longTitle, showsSolutionOverride: true), blockWidth: 300))
        let wide = try XCTUnwrap(ChatCompactPollCard.make(source(wrong, titleOverride: longTitle, showsSolutionOverride: false), blockWidth: 300))
        XCTAssertLessThanOrEqual(narrow.title.layoutSize.width, 279.5)
        XCTAssertLessThan(narrow.title.layoutSize.width, wide.title.layoutSize.width)

        let map = TelegramMediaMap(latitude: 25.2, longitude: 55.3, heading: nil, accuracyRadius: nil, venue: nil)
        let (attCard, attBubble) = try draw(source(plain, attached: .init(media: map, layout: nil)))
        let (noDescCard, plainBubble) = try draw(source(plain))
        XCTAssertEqual(try XCTUnwrap(attBubble.body).origin.y - (try XCTUnwrap(plainBubble.body).origin.y), try XCTUnwrap(attCard.attached).size.height + ChatHistoryMetrics.defaultContentInnerInset, accuracy: 0.5)
        XCTAssertFalse(attBubble.extras.rich.contains { $0.id == "poll.media" })

        let right = CGSize(width: 36, height: 14)
        for title in ["Submit Vote", "عرض النتائج", "查看结果"] {
            let (card, bubble) = try draw(source(plain, action: title))
            let w = try XCTUnwrap(anchors(bubble)["poll:action"]).width + 2 * (right.width + 10)
            XCTAssertFalse(card.forceRightLine(CGSize(width: w, height: 100), right: right))
            XCTAssertTrue(card.forceRightLine(CGSize(width: w - 1, height: 100), right: right))
        }

        let spoilerSpans = try XCTUnwrap(ChatTextSpans(message: "A hidden answer here", entities: [.init(range: 2 ..< 8, type: .Spoiler)], fontSize: 13, color: .black, spoilers: true))
        let (descCard, descBubble) = try draw(source(plain, description: ChatCompactCaption.Text(spans: spoilerSpans)))
        let descOffset = descCard.contentSize.height - noDescCard.contentSize.height
        XCTAssertTrue(descBubble.families.contains(.richText) && !descBubble.extras.textRuns.isEmpty)
        var optY: CGFloat = 0
        while noDescCard.optionIndex(at: CGPoint(x: 20, y: optY)) != 0 { optY += 1 }
        XCTAssertEqual(descCard.optionIndex(at: CGPoint(x: 20, y: optY + 2 + descOffset)), 0)
    }
}

extension ChatHistoryMediaModeTests {
    private struct PollRow {
        let item: ChatCompactCardItem
        let interaction: ChatInteraction
        let message: EngineRawMessage
        let entry: ChatHistoryEntry
    }

    private var pollPeerId: EnginePeer.Id { EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)) }

    private func makeQuiz(solution: TelegramMediaPollResults.Solution? = nil, voted: Bool = true, isQuiz: Bool = true,
                          deadlineTimeout: Int32? = nil, openAnswers: Bool = false, attached: EngineRawMedia? = nil,
                          options: [TelegramMediaPollOption]? = nil, recentVoters: [EnginePeer.Id] = []) -> TelegramMediaPoll {
        let opts = options ?? ["Red", "Green", "Blue"].enumerated().map {
            TelegramMediaPollOption(text: $0.element, entities: [], opaqueIdentifier: Data([UInt8($0.offset)]), date: nil, addedBy: nil)
        }
        let voters: [TelegramMediaPollOptionVoters]? = isQuiz || !recentVoters.isEmpty ? [
            .init(selected: voted, opaqueIdentifier: Data([0]), count: 12, isCorrect: false),
            .init(selected: false, opaqueIdentifier: Data([1]), count: 30, isCorrect: true, recentVoters: recentVoters),
            .init(selected: false, opaqueIdentifier: Data([2]), count: 7, isCorrect: false)
        ] : nil
        return TelegramMediaPoll(pollId: EngineMedia.Id(namespace: Namespaces.Media.CloudPoll, id: 9_200_001), publicity: recentVoters.isEmpty ? .anonymous : .public,
                                 kind: isQuiz ? .quiz(multipleAnswers: false) : .poll(multipleAnswers: false),
                                 text: "Pick a colour", textEntities: [], options: opts, correctAnswers: isQuiz ? [Data([1])] : nil,
                                 results: TelegramMediaPollResults(voters: voters, totalVoters: voters == nil ? 0 : 49, recentVoters: [], solution: solution, hasUnseenVotes: nil, canViewStats: false),
                                 isClosed: false, deadlineTimeout: deadlineTimeout, deadlineDate: nil, pollHash: 0, openAnswers: openAnswers, attachedMedia: attached)
    }

    private func pollRow(poll: TelegramMediaPoll, text: String = "", attributes: [EngineMessage.Attribute] = [], revealed: Bool = false,
                         bubble: Bool = true, bot: Bool = false, timestamp: Int32 = 1_800_000_000, id: Int32 = 1, flags: EngineMessage.Flags = [],
                         translate: ChatLiveTranslateContext.State.Result? = nil, quoteRevealed: Set<Int> = [], in context: MediaModeTestContext) throws -> PollRow {
        let plain = user(pollPeerId, name: "Alice")
        let peer = bot ? makeChatTestUser(id: plain.id, firstName: "Quizzer", botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil)) : plain
        let message = makeChatTestMessage(stableId: UInt32(id), id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), timestamp: timestamp,
                                          flags: flags.union(.Incoming), author: peer, text: text, attributes: attributes, media: [poll], peers: EngineSimpleDictionary([peer.id: peer]))
        let data = ChatHistoryEntryData(nil, MessageEntryAdditionalData(translate: translate, solutionRevealed: revealed, quoteRevealed: quoteRevealed))
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, bubble ? .bubble : .list, .Full(rank: nil, rankType: .none, header: .normal), nil, data)
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let item = try XCTUnwrap(ChatCompactCardItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme))
        _ = item.makeSize(460, oldWidth: 0)
        return PollRow(item: item, interaction: interaction, message: message, entry: entry)
    }

    func testPollAndArticleOpenTheSelectedVenue() throws {
        try cardContext { account, peer, _ in
            let context = LoomMediaTestContext(account: account.account, accountManager: account.accountManager)
            let page = "location.preview"
            LoomScreenIndex.added[page] = LoomScreenEntry(source: .binary(try LoomCompiler.compile("meta host = \"ChatUITests.OpenedGiftPage\"\nRect()").encoded()), header: LoomScreenHeader(id: page))
            defer { (LoomScreenIndex.added[page], OpenedGiftPage.opened) = (nil, []) }
            func place(_ name: String) -> TelegramMediaMap {
                TelegramMediaMap(latitude: 25.2, longitude: 55.3, heading: nil, accuracyRadius: nil, venue: MapVenue(title: name, address: "Main St", provider: nil, id: nil, type: nil))
            }
            let option = TelegramMediaPollOption(text: "One", entities: [], opaqueIdentifier: Data([0]), media: place("Option"), date: nil, addedBy: nil)
            let row = try pollRow(poll: makeQuiz(voted: false, isQuiz: false, attached: place("Poll"), options: [option]), in: context)
            guard case let .poll(card) = row.item.card else { return XCTFail() }
            XCTAssertTrue(row.item.activate("poll:media"))
            XCTAssertTrue(card.openOptionMedia(Data([0]), interaction: row.interaction))
            let article = cardMessage(chat: peer, media: []).withUpdatedText("Article")
            let item = try XCTUnwrap(prepareRows([bubbleTestEntry(article, isRead: false)], interaction: row.interaction).first as? ChatCompactTextItem)
            try XCTUnwrap(ChatLoomDrawnRichText.mediaConfig(item, place("Article"), .zero, 0)?.parameters as? ChatMediaMapLayoutParameters).execute()
            let chat = bubbleTestEntry(cardMessage(chat: peer, media: [place("Chat")]), isRead: false)
            let location = try XCTUnwrap(prepareRows([chat], interaction: row.interaction).first as? ChatCompactLocationItem)
            XCTAssertTrue(location.activateMedia())
            XCTAssertEqual(OpenedGiftPage.opened.map(\.state), ["Poll", "Option", "Article", "Chat"].map {
                ["venue": ["title": .string($0), "address": "Main St", "latitude": 25.2, "longitude": 55.3]]
            })
        }
    }

    func testPollExplanationLinksToggleDescriptionAndExpandableQuote() throws {
        try withContext { context in
            let text = "  Answer secret code quote \u{1F600} see https://telegram.org end  "
            func rng(_ part: String) -> Range<Int> { let r = (text as NSString).range(of: part); return r.location ..< NSMaxRange(r) }
            let entities = [
                MessageTextEntity(range: rng("see"), type: .TextMention(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)))),
                MessageTextEntity(range: rng("secret"), type: .Spoiler), MessageTextEntity(range: rng("code"), type: .Pre(language: nil)),
                MessageTextEntity(range: rng("quote"), type: .BlockQuote(isCollapsed: false)), MessageTextEntity(range: rng("\u{1F600}"), type: .CustomEmoji(stickerPack: nil, fileId: 5_000_000_001))
            ]
            let poll = makeQuiz(solution: .init(text: text, entities: entities))

            var toggled: [EngineMessage.Id] = []
            for revealed in [false, true] {
                let row = try pollRow(poll: poll, revealed: revealed, bubble: revealed, in: context)
                row.interaction.togglePollSolution = { toggled.append($0) }
                let anchors = Set(try XCTUnwrap(row.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2)).extras.anchors.map(\.0))
                XCTAssertEqual(anchors.contains("poll:solution"), !revealed)
                XCTAssertEqual(anchors.contains("poll:explanation:close"), revealed)
                XCTAssertTrue(row.item.activate(revealed ? "poll:explanation:close" : "poll:solution"))
                if revealed {
                    let src = try XCTUnwrap(ChatCompactPollCard.source(row.message, entry: row.entry, context: context, interaction: row.interaction, presentation: theme, isIncoming: true))
                    let str = try XCTUnwrap(src.explanation?.spans.paragraph.layout(width: .greatestFiniteMagnitude).string)
                    XCTAssertTrue(str.string.contains("\nAnswer secret") && str.string.hasSuffix(" end"))
                    var linked: [String] = []
                    str.enumerateAttribute(.link, in: NSRange(location: 0, length: str.length), options: []) { value, range, _ in if value != nil { linked.append((str.string as NSString).substring(with: range)) } }
                    XCTAssertEqual(linked, ["see", "https://telegram.org"])
                }
            }
            XCTAssertEqual(toggled.count, 2)
            XCTAssertFalse(try pollRow(poll: poll, in: context).item.activate("poll:bogus"))

            let mention = TextEntitiesMessageAttribute(entities: [.init(range: 6 ..< 11, type: .TextMention(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))))])
            let descRow = try pollRow(poll: makeQuiz(), text: "Hello Alice, vote", attributes: [mention], in: context)
            XCTAssertTrue(try XCTUnwrap(descRow.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2)).extras.parts.contains { $0.suffix == "pd" })
            let descSpans = try XCTUnwrap(ChatCompactPollCard.source(descRow.message, entry: descRow.entry, context: context, interaction: descRow.interaction, presentation: theme, isIncoming: true)?.description?.spans)
            XCTAssertEqual(descSpans.links.map { (descSpans.string as NSString).substring(with: $0.range) }, ["Alice"])

            let quoteText = "First line\nSecond line\nThird line\nFourth line\nFifth line"
            let quoteAttr = TextEntitiesMessageAttribute(entities: [.init(range: 0 ..< quoteText.utf16.count, type: .BlockQuote(isCollapsed: true))])
            var revealedQuotes: Set<Int> = []
            func quoteRow() throws -> (PollRow, ChatLoomDrawnTextRun) {
                let row = try pollRow(poll: makeQuiz(), text: quoteText, attributes: [quoteAttr], quoteRevealed: revealedQuotes, in: context)
                let owner = ChatLoomDrawnRows(textOffset: 0)
                let drawnBubble = try XCTUnwrap(row.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2))
                owner.begin(row.item, key: 1, revision: 1, palette: LoomTheme.light.identity, candidate: .bubble(drawnBubble))
                defer { owner.end(row.item) }
                let reg = try XCTUnwrap(owner.registration(for: 1))
                let run = try XCTUnwrap(reg.textRuns.first { $0.kind == .quoteExpand(block: 0) })
                XCTAssertEqual(run.part, "pd0")
                XCTAssertTrue(reg.regions.contains { $0.region == .quoteExpand && $0.frame == run.frame })
                XCTAssertEqual(registeredQuoteHeight(reg.value, block: 0), Double(run.frame.height))
                return (row, run)
            }
            let (collapsed, run) = try quoteRow()
            XCTAssertEqual(run.lineCount, 5)
            XCTAssertLessThan(run.frame.height, run.layout.layoutSize.height)
            collapsed.interaction.toggleQuote = { [id = collapsed.message.id] idx in XCTAssertEqual(idx, QuoteMessageIndex(messageId: id, index: 0)); revealedQuotes.insert(idx.index) }
            XCTAssertTrue(run.perform(item: collapsed.item, window: nil))
            let (expanded, expRun) = try quoteRow()
            XCTAssertEqual(expRun.frame.height, expRun.layout.layoutSize.height)
            XCTAssertGreaterThan(expanded.item.height, collapsed.item.height)
        }
    }

    func testPollDeadlinesOpenAnswersBotQuizTranslationMediaProtectionAndOffScreenState() throws {
        installPreviewHooks()
        try withContext { context in
            XCTAssertTrue(ChatLoomHistoryList.isOnScreen(positioned: true, realised: true))
            XCTAssertFalse(ChatLoomHistoryList.isOnScreen(positioned: true, realised: false))
            XCTAssertFalse(ChatLoomHistoryList.isOnScreen(positioned: false, realised: true))

            let deadline = makeQuiz(voted: false, isQuiz: false, deadlineTimeout: 3600)
            let dDrawn = try XCTUnwrap(try pollRow(poll: deadline, in: context).item.drawnBubble(width: 460, textOffset: 0, backingScale: 2))
            XCTAssertEqual(try XCTUnwrap(dDrawn.extras.rich.first { $0.custom == ChatLoomDrawnPoll.timeKind }).frame.height, ChatLoomDrawnPoll.resultsInHeight)
            XCTAssertTrue(ChatLoomDrawnPoll.resultsIn(until: 1_000_010, now: 1_000_000, hidden: true).live)
            XCTAssertFalse(ChatLoomDrawnPoll.resultsIn(until: 1_000_000, now: 1_000_005, hidden: true).live)
            for (hidden, key) in [(false, "ChatPoll.EndsIn"), (true, "ChatPoll.ResultsIn")] {
                XCTAssertEqual(ChatLoomDrawnPoll.resultsIn(until: 1_000_010, now: 1_000_000, hidden: hidden).text, translate(key: key, ["00:10"]))
            }

            let owner = NSObject()
            var invalidations = 0
            ChatLoomDrawnRichTextRefresh.register(owner) { _ in invalidations += 1 }
            let expiredRow = try pollRow(poll: makeQuiz(voted: false, isQuiz: false, deadlineTimeout: 60), timestamp: 1_700_000_000, in: context)
            for _ in 0 ..< 3 { _ = expiredRow.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2) }
            XCTAssertEqual(invalidations, 0)

            let long = [TelegramMediaPollOption(text: String(repeating: "Long ", count: 60), entities: [], opaqueIdentifier: Data([0]), date: nil, addedBy: nil)]
            let closedRow = try pollRow(poll: makeQuiz(voted: false, isQuiz: false, options: long), in: context)
            let openRow = try pollRow(poll: makeQuiz(voted: false, isQuiz: false, openAnswers: true, options: long), in: context)
            let add = try XCTUnwrap(openRow.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2)?.extras.anchors.first { $0.0 == "poll:addOption" }?.1.height)
            XCTAssertTrue(add < 60 && abs(openRow.item.height - closedRow.item.height - add) < 1)
            XCTAssertFalse(closedRow.item.activate("poll:addOption"))

            let botRow = try pollRow(poll: makeQuiz(voted: false), bot: true, in: context)
            let botSrc = try XCTUnwrap(ChatCompactPollCard.source(botRow.message, entry: botRow.entry, context: context, interaction: botRow.interaction, presentation: theme, isIncoming: true))
            XCTAssertTrue(botSrc.isBotQuiz && botSrc.actionText == nil && botSrc.total == nil && botSrc.type.string == ChatUI.L.chat.quizTextType)

            let transPoll = makeQuiz(solution: .init(text: "Original", entities: []))
            let translation = TranslationMessageAttribute(text: "Choisissez", entities: [], additional: [.init(text: "Rouge", entities: []), .init(text: "Vert", entities: []), .init(text: "Bleu", entities: [])], pollSolution: .init(text: "Traduite", entities: []), toLang: "fr")
            let transDone = try pollRow(poll: transPoll, attributes: [translation], translate: .complete(toLang: "fr"), in: context)
            let transSrc = try XCTUnwrap(ChatCompactPollCard.source(transDone.message, entry: transDone.entry, context: context, interaction: transDone.interaction, presentation: theme, isIncoming: true))
            XCTAssertEqual(transSrc.title.string, "Choisissez")
            XCTAssertEqual(transSrc.options.map(\.name.string), ["Rouge", "Vert", "Bleu"])
            XCTAssertEqual(transSrc.poll.results.solution?.text, "Traduite")
            let shimmers = try XCTUnwrap(try pollRow(poll: transPoll, translate: .loading(toLang: "fr"), in: context).item.drawnBubble(width: 460, textOffset: 0, backingScale: 2)).extras.rich.filter { $0.custom == ChatLoomDrawnPoll.shimmerKind }
            XCTAssertEqual(shimmers.count, 1 + transPoll.options.count)

            let map = TelegramMediaMap(latitude: 25.2, longitude: 55.3, heading: nil, accuracyRadius: nil, venue: nil)
            let withMapDrawn = try XCTUnwrap(try pollRow(poll: makeQuiz(voted: false, isQuiz: false, attached: map), in: context).item.drawnBubble(width: 460, textOffset: 0, backingScale: 2))
            let mapAnchor = try XCTUnwrap(withMapDrawn.extras.anchors.first { $0.0 == "poll:media" }?.1)
            XCTAssertEqual(mapAnchor.height, 120, accuracy: 0.5)
            XCTAssertLessThan(mapAnchor.maxY, try XCTUnwrap(withMapDrawn.body).origin.y + 1)

            let voted = try pollRow(poll: makeQuiz(isQuiz: false, recentVoters: [pollPeerId]), in: context)
            let extras = try XCTUnwrap(voted.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2)).extras
            let avatar = try XCTUnwrap(extras.rich.first { $0.id == "poll.oAQ==.voters.a0" }?.frame)
            XCTAssertEqual(extras.anchors.last { $0.frame.contains(CGPoint(x: avatar.midX, y: avatar.midY)) }?.id, "poll:option:AQ==")
            let optMediaPoll = makeQuiz(voted: false, isQuiz: false, options: [
                .init(text: "One", entities: [], opaqueIdentifier: Data([0]), media: localTestPhoto(9_600_001), date: nil, addedBy: nil),
                .init(text: "Place", entities: [], opaqueIdentifier: Data([1]), media: map, date: nil, addedBy: nil),
                .init(text: "Two", entities: [], opaqueIdentifier: Data([2]), media: localTestPhoto(9_600_002), date: nil, addedBy: nil),
                .init(text: "Plain", entities: [], opaqueIdentifier: Data([3]), date: nil, addedBy: nil)
            ])
            let optRow = try pollRow(poll: optMediaPoll, in: context)
            let thumbs = try XCTUnwrap(optRow.item.drawnBubble(width: 460, textOffset: 0, backingScale: 2)).extras.anchors.filter { $0.0.hasPrefix("poll:option:") && $0.0.hasSuffix(":media") }
            XCTAssertEqual(thumbs.count, 3)
            XCTAssertTrue(thumbs.allSatisfy { $0.1.size == CGSize(width: ChatLoomDrawnPoll.optionMediaSize, height: ChatLoomDrawnPoll.optionMediaSize) })
            guard case let .poll(optCard) = optRow.item.card else { return XCTFail("expected poll card") }
            let gallery = optCard.galleryMedias()
            XCTAssertEqual(gallery.medias.count, 2)
            XCTAssertEqual(gallery.optionIndexes[Data([0])], 0)
            XCTAssertEqual(gallery.optionIndexes[Data([2])], 1)
            XCTAssertNil(gallery.optionIndexes[Data([1])])
            XCTAssertFalse(optCard.openOptionMedia(Data([9]), interaction: optRow.interaction))

            func doc(_ id: Int64) -> TelegramMediaFile {
                makeChatTestMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: id), resource: LocalFileMediaResource(fileId: id), mimeType: "application/pdf", size: 1000, attributes: [.FileName(fileName: "report.pdf")])
            }
            for protected in [false, true] {
                let flags: EngineMessage.Flags = protected ? .CopyProtected : []
                let attRow = try pollRow(poll: makeQuiz(voted: false, isQuiz: false, attached: doc(9_900_001)), flags: flags, in: context)
                let attParams = try XCTUnwrap(ChatCompactPollCard.source(attRow.message, entry: attRow.entry, context: context, interaction: attRow.interaction, presentation: theme, isIncoming: true)?.attached?.layout?.parameters as? ChatFileLayoutParameters)
                XCTAssertEqual(attParams.isCopyProtected, protected)
                XCTAssertEqual(attParams.isProtected, protected)

                let expRow = try pollRow(poll: makeQuiz(solution: .init(text: "See report", entities: [], media: doc(9_900_002))), revealed: true, flags: flags, in: context)
                let expLayout = try XCTUnwrap(ChatCompactPollCard.source(expRow.message, entry: expRow.entry, context: context, interaction: expRow.interaction, presentation: theme, isIncoming: true)?.explanation?.webpage as? WPMediaLayout)
                XCTAssertEqual((expLayout.parameters as? ChatFileLayoutParameters)?.isCopyProtected, protected)
                XCTAssertEqual(expLayout.parameters?.isProtected, protected)
            }

            let rows = try (1 ... 6).map { try pollRow(poll: deadline, id: Int32($0), in: context).item }
            let frame = CGRect(x: 0, y: 0, width: 460, height: 160)
            let window = UITestBootstrap.window(size: frame.size, deferred: false)
            defer { window.close() }
            let list = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, frame: frame, bubbleShape: .direct))
            window.mount(list.view)
            list.set(newestFirst: rows.reversed(), animated: false, drawnWidth: .init(points: frame.width, epoch: 1, isSettled: true))
            let farthest = try XCTUnwrap(rows.first)
            let key = list.key(for: farthest)
            XCTAssertNil(list.drawnRows.token(for: key))
            ChatLoomDrawnRowState.set(farthest, id: "pollTime", value: .string("results in 01:00"))
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            XCTAssertTrue(list.rowStateKeys.contains("\(key)"))
            ChatLoomDrawnRichTextRefresh.invalidate(farthest)
            XCTAssertTrue(list.pendingInvalidations.contains(key))
        }
    }

    func testAChecklistRowIsReadWithItsTasks() throws {
        applyMacEnglishStrings()
        defer { applyMacEnglishStrings([:]) }
        try cardContext { _, peer, interaction in
            let todo = TelegramMediaTodo(flags: [.othersCanComplete], text: "Trip", textEntities: [], items: [.init(text: "Book", entities: [], id: 1), .init(text: "Pack Bob", entities: [.init(range: 5 ..< 8, type: .Spoiler)], id: 2)],
                                         completions: [.init(id: 1, date: 1_800_000_000, completedBy: peer.id)])
            let item = try XCTUnwrap(ChatCompactCardItem.make(CGSize(width: 460, height: 0), entry: bubbleTestEntry(cardMessage(chat: peer, media: [todo])), interaction: interaction, presentation: theme))
            for part in ["Trip", "1 of 2 completed", "Book, Done. Pack Spoiler, Not done"] { XCTAssertTrue(item.accessibilityValue?.contains(part) == true, item.accessibilityValue ?? "no value") }
            XCTAssertEqual(item.accessibilityCustomActions?.map(\.name), ["Uncheck: Book", "Check: Pack Spoiler"])
            let closed = TelegramMediaPoll(pollId: EngineMedia.Id(namespace: Namespaces.Media.CloudPoll, id: 7), publicity: .anonymous, kind: .quiz(multipleAnswers: false), text: "Tea?", textEntities: [],
                                           options: [TelegramMediaPollOption(text: "Yes", entities: [], opaqueIdentifier: Data([0]), date: nil, addedBy: nil)], correctAnswers: nil,
                                           results: TelegramMediaPollResults(voters: nil, totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false), isClosed: true, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
            for media in [closed, TelegramMediaTodo(flags: [], text: "Trip", textEntities: [], items: todo.items, completions: [])] as [EngineRawMedia] {
                let row = try XCTUnwrap(ChatCompactCardItem.make(CGSize(width: 460, height: 0), entry: bubbleTestEntry(cardMessage(chat: peer, media: [media])), interaction: interaction, presentation: theme))
                XCTAssertNil(row.accessibilityCustomActions)
                XCTAssertEqual(row.accessibilityLabel?.contains("Anonymous Quiz"), media is TelegramMediaPoll)
            }
        }
    }

    func testDrawnButtonsOfAMessageAreOfferedToAScreenReader() throws {
        applyMacEnglishStrings()
        defer { applyMacEnglishStrings([:]) }
        try cardContext { _, peer, interaction in
            var opened: [EnginePeer.Id] = [], pressed = 0
            interaction.openInfo = { id, _, _, _ in opened.append(id) }
            interaction.requestMessageActionCallback = { _, _, _ in pressed += 1 }
            let button = ReplyMarkupButton(title: "Open", titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: EngineMemoryBuffer(data: Data([1]))), style: nil)
            let keyboard = [ReplyMarkupMessageAttribute(rows: [.init(buttons: [button])], flags: [.inline], placeholder: nil)]
            func row(_ media: [EngineRawMedia], _ attributes: [EngineMessage.Attribute] = [], text: String = "") throws -> HostedRowItem {
                let message = cardMessage(chat: peer, media: media).withUpdatedFlags([.Incoming]).withUpdatedAttributes(attributes).withUpdatedText(text)
                return try XCTUnwrap(prepareRows([bubbleTestEntry(message)], interaction: interaction).first)
            }
            let contact = try row([TelegramMediaContact(firstName: "Bob", lastName: "", phoneNumber: "", peerId: peer.id, vCardData: nil)])
            XCTAssertEqual(contact.accessibilityCustomActions?.map(\.name), [ChatUI.L.chat.contactSendMessage])
            XCTAssertEqual(contact.accessibilityCustomActions?.map { $0.perform() }, [true])
            XCTAssertEqual(opened, [peer.id])
            let content = TelegramMediaWebpageLoadedContent(url: "https://t.me/example", displayUrl: "t.me/example", hash: 1, type: "telegram_channel", websiteName: "Telegram", title: "Example", text: "News", embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: nil)
            let preview = try XCTUnwrap(row([TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: Namespaces.Media.CloudWebpage, id: 1), content: .Loaded(content))], keyboard, text: content.url) as? ChatCompactTextItem)
            _ = preview.makeSize(460, oldWidth: 0)
            XCTAssertEqual(preview.accessibilityCustomActions?.map(\.name), [try XCTUnwrap(preview.webpageLayout?.action_text), "Open", ChatUI.L.voiceOver.messageContextOpenMessageMenu, ChatUI.L.voiceOver.messageContextReply])
            for item in [preview, try row([localTestPhoto(9_700_001)], keyboard)] {
                XCTAssertTrue(item.accessibilityCustomActions?.first { $0.name == "Open" }?.perform() == true, "\(type(of: item))")
            }
            XCTAssertEqual(pressed, 2)
        }
    }
}
