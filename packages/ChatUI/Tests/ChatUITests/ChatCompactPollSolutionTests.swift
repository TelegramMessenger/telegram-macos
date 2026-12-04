import AppKit
import ChatHistoryModel
import ColorPalette
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import InputTextView
import TGUIKit
import XCTest
@testable import ChatUI

final class ChatCompactPollSolutionTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(5))

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        LinkHooks.install(.init(callbackLink: { text, _ in text }, globalLinkExecutor: { TextViewInteractions() },
                                openExternalLink: { _, _ in }, markdownLink: { $0 }, externalLink: { _, text in text },
                                linkPayload: { $0 as? String }, detectLinks: { _, _ in }))
    }

    private var answeredWrongQuiz: TelegramMediaPoll {
        ChatLoomDrawnPoll.corpusMedia(4, chat: peerId).first as! TelegramMediaPoll
    }

    private var answeredRightQuizWithoutExplanation: TelegramMediaPoll {
        ChatLoomDrawnPoll.corpusMedia(3, chat: peerId).first as! TelegramMediaPoll
    }

    private func message(_ poll: TelegramMediaPoll) -> Message {
        Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1),
                globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [.Incoming], tags: [],
                globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [poll],
                peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                associatedThreadInfo: nil, associatedStories: [:])
    }

    private func source(_ poll: TelegramMediaPoll, revealed: Bool) -> ChatCompactPollCard.Source {
        let text = theme.chat.textColor(true, false)
        let gray = theme.chat.grayText(true, false)
        let selected = poll.results.voters?.contains(where: { $0.selected }) ?? false
        let options = poll.options.map { option -> ChatCompactPollCard.OptionSource in
            let vote = poll.results.voters?.first(where: { $0.opaqueIdentifier == option.opaqueIdentifier })
            return ChatCompactPollCard.OptionSource(option: option, name: .initialize(string: option.text, color: text, font: .normal(.text)),
                                                    percent: vote == nil ? nil : 0.5, realPercent: vote == nil ? 0 : 33, voteCount: vote?.count ?? 0,
                                                    isSelected: vote?.selected ?? false, isCorrect: vote?.isCorrect, isMultipleSelected: false,
                                                    isLoading: false, hideResults: false, recentVoters: [], media: nil)
        }
        let showsSolution = ChatCompactPollCard.showsSolution(poll, hasSelected: selected, isClosed: poll.isClosed)
        let explanation = revealed ? poll.results.solution.map {
            ChatCompactPollCard.ExplanationSource(string: .initialize(string: "Explanation\n\($0.text)", color: text, font: .normal(.text)),
                                                  activity: PeerNameColors.Colors(main: .systemBlue, secondary: nil, tertiary: nil), linkIsText: false, webpage: nil)
        } : nil
        return ChatCompactPollCard.Source(poll: poll, message: message(poll), isIncoming: true, isBubbled: false, grayColor: gray, identifiers: [],
                                          isLoading: false, isClosed: poll.isClosed,
                                          title: .initialize(string: poll.text, color: text, font: .medium(.text)), description: nil, style: nil,
                                          type: .initialize(string: poll.title, color: gray, font: .normal(12)),
                                          total: .initialize(string: "62 votes", color: gray, font: .normal(12)), actionText: nil, actionEnabled: false,
                                          options: options, showsSolution: showsSolution, solutionRevealed: revealed, explanation: explanation, showResultsIn: false, deadlineEnd: nil, canAddOption: false, isBotQuiz: false, isTranslateLoading: false, attached: nil, account: nil, timeDifference: 0)
    }

    func testAnAttachmentThatCannotBeDrawnStillDrawsThePollWithItsSpaceKept() throws {
        let poll = answeredRightQuizWithoutExplanation
        let base = source(poll, revealed: false)
        let map = TelegramMediaMap(latitude: 25.2, longitude: 55.3, heading: nil, accuracyRadius: nil, venue: nil)
        let withMap = ChatCompactPollCard.Source(poll: base.poll, message: base.message, isIncoming: base.isIncoming, isBubbled: base.isBubbled, grayColor: base.grayColor,
                                                 identifiers: base.identifiers, isLoading: base.isLoading, isClosed: base.isClosed, title: base.title, description: base.description,
                                                 style: base.style, type: base.type, total: base.total, actionText: base.actionText, actionEnabled: base.actionEnabled,
                                                 options: base.options, showsSolution: base.showsSolution, solutionRevealed: base.solutionRevealed, explanation: base.explanation,
                                                 showResultsIn: base.showResultsIn, deadlineEnd: base.deadlineEnd, canAddOption: base.canAddOption, isBotQuiz: base.isBotQuiz,
                                                 isTranslateLoading: base.isTranslateLoading, attached: ChatCompactPollCard.AttachedSource(media: map, layout: nil), account: nil,
                                                 timeDifference: base.timeDifference)
        let (card, bubble) = try draw(withMap)
        let attached = try XCTUnwrap(card.attached)
        let drawn = try XCTUnwrap(bubble, "the poll must stay a visible row")
        let plain = try draw(base).bubble
        let shifted = try XCTUnwrap(drawn.body).origin.y - (try XCTUnwrap(plain?.body).origin.y)
        XCTAssertEqual(shifted, attached.size.height + ChatHistoryMetrics.defaultContentInnerInset, accuracy: 0.5)
        XCTAssertFalse(drawn.extras.rich.contains(where: { $0.id == "poll.media" }))
    }

    private func draw(_ source: ChatCompactPollCard.Source) throws -> (card: ChatCompactPollCard, bubble: ChatLoomTextBubble?) {
        let card = try XCTUnwrap(ChatCompactPollCard.make(source, blockWidth: 300))
        let backdrop = try XCTUnwrap(ChatLoomBubbleBackdrop.list(width: 400, height: card.contentSize.height + 40))
        var chrome = ChatLoomDrawnChrome(rowItem: nil, rowContext: nil, width: 400, textOffset: 0, backdrop: backdrop,
                                         content: CGRect(x: 11, y: 8, width: card.contentSize.width, height: card.contentSize.height), stamp: .zero,
                                         time: nil, edit: nil, state: nil, read: nil, fillMode: ChatLoomTextBubble.stretchFill, families: [])
        let bubble = ChatLoomDrawnPoll.draw(card.drawn(presentation: theme), chrome: &chrome, listScale: 2)
        return (card, bubble)
    }

    private func anchors(_ bubble: ChatLoomTextBubble) -> [String: CGRect] {
        Dictionary(bubble.extras.anchors.map { ($0.0, $0.1) }, uniquingKeysWith: { first, _ in first })
    }

    func testAnsweredQuizWithAnExplanationDrawsACardWithTheBulbAnchor() throws {
        let poll = answeredWrongQuiz
        XCTAssertNotNil(poll.results.solution)
        XCTAssertTrue(ChatCompactPollCard.showsSolution(poll, hasSelected: true, isClosed: false))
        let (card, bubble) = try draw(source(poll, revealed: false))
        let drawn = try XCTUnwrap(bubble, "the answered quiz must draw instead of falling back to a blank hosted row")
        let found = anchors(drawn)
        let bulb = try XCTUnwrap(found["poll:solution"])
        XCTAssertNil(found["poll:explanation"])
        XCTAssertNil(found["poll:explanation:close"])
        XCTAssertGreaterThan(bulb.width, 0)
        XCTAssertEqual(bulb.maxX, card.contentSize.width - ChatLoomDrawnPoll.solutionRightInset, accuracy: 0.5)
        XCTAssertTrue(drawn.extras.rich.contains(where: { $0.id == "poll.solution" }))
    }

    func testClosedQuizWithAnExplanationShowsTheBulbWithoutAVote() throws {
        let answered = answeredWrongQuiz
        let closed = TelegramMediaPoll(pollId: answered.pollId, publicity: answered.publicity, kind: answered.kind, text: answered.text, textEntities: [],
                                       options: answered.options, correctAnswers: answered.correctAnswers,
                                       results: TelegramMediaPollResults(voters: answered.results.voters?.map {
                                           TelegramMediaPollOptionVoters(selected: false, opaqueIdentifier: $0.opaqueIdentifier, count: $0.count, isCorrect: $0.isCorrect)
                                       }, totalVoters: answered.results.totalVoters, recentVoters: [], solution: answered.results.solution,
                                                                         hasUnseenVotes: nil, canViewStats: false),
                                       isClosed: true, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        XCTAssertTrue(ChatCompactPollCard.showsSolution(closed, hasSelected: false, isClosed: true))
        XCTAssertFalse(ChatCompactPollCard.showsSolution(closed, hasSelected: false, isClosed: false))
        let (_, bubble) = try draw(source(closed, revealed: false))
        XCTAssertNotNil(anchors(try XCTUnwrap(bubble))["poll:solution"])
    }

    func testQuizWithoutAnExplanationHasNoBulb() throws {
        let poll = answeredRightQuizWithoutExplanation
        XCTAssertNil(poll.results.solution)
        XCTAssertFalse(ChatCompactPollCard.showsSolution(poll, hasSelected: true, isClosed: false))
        let (_, bubble) = try draw(source(poll, revealed: false))
        XCTAssertNil(anchors(try XCTUnwrap(bubble))["poll:solution"])
    }

    func testRevealedExplanationReplacesTheBulbWithABlockAndCloseButton() throws {
        let poll = answeredWrongQuiz
        let (collapsed, _) = try draw(source(poll, revealed: false))
        let (expanded, bubble) = try draw(source(poll, revealed: true))
        let found = anchors(try XCTUnwrap(bubble))
        XCTAssertNil(found["poll:solution"])
        let block = try XCTUnwrap(found["poll:explanation"])
        let close = try XCTUnwrap(found["poll:explanation:close"])
        XCTAssertTrue(block.contains(close))
        XCTAssertEqual(block.minX, 11, accuracy: 0.5)
        let offset = expanded.explanationOffset
        XCTAssertGreaterThan(offset, 0)
        XCTAssertEqual(expanded.contentSize.height - collapsed.contentSize.height, offset, accuracy: 0.5)
        XCTAssertEqual(block.height + ChatHistoryMetrics.defaultContentInnerInset, offset, accuracy: 0.5)
    }

    func testOptionHitTestingFollowsTheExplanationBlock() throws {
        let poll = answeredWrongQuiz
        let collapsed = try XCTUnwrap(ChatCompactPollCard.make(source(poll, revealed: false), blockWidth: 300))
        let expanded = try XCTUnwrap(ChatCompactPollCard.make(source(poll, revealed: true), blockWidth: 300))
        var firstOption: CGFloat = 0
        while collapsed.optionIndex(at: CGPoint(x: 20, y: firstOption)) != 0 { firstOption += 1 }
        XCTAssertEqual(collapsed.optionIndex(at: CGPoint(x: 20, y: firstOption + 2)), 0)
        XCTAssertEqual(expanded.optionIndex(at: CGPoint(x: 20, y: firstOption + 2 + expanded.explanationOffset)), 0)
        XCTAssertNotEqual(expanded.optionIndex(at: CGPoint(x: 20, y: firstOption + 2)), 0)
    }

    func testBulbNarrowsTheTitleAndTypeLikeRelease() throws {
        let poll = answeredWrongQuiz
        var withBulb = source(poll, revealed: false)
        XCTAssertTrue(withBulb.showsSolution)
        let long = String(repeating: "W", count: 90)
        withBulb = ChatCompactPollCard.Source(poll: poll, message: withBulb.message, isIncoming: true, isBubbled: false, grayColor: withBulb.grayColor,
                                              identifiers: [], isLoading: false, isClosed: false,
                                              title: .initialize(string: long, color: .black, font: .medium(.text)), description: nil, style: nil, type: withBulb.type, total: withBulb.total,
                                              actionText: nil, actionEnabled: false, options: withBulb.options, showsSolution: true,
                                              solutionRevealed: false, explanation: nil, showResultsIn: false, deadlineEnd: nil, canAddOption: false, isBotQuiz: false, isTranslateLoading: false, attached: nil, account: nil, timeDifference: 0)
        let without = ChatCompactPollCard.Source(poll: poll, message: withBulb.message, isIncoming: true, isBubbled: false, grayColor: withBulb.grayColor,
                                                 identifiers: [], isLoading: false, isClosed: false, title: withBulb.title, description: nil, style: nil, type: withBulb.type,
                                                 total: withBulb.total, actionText: nil, actionEnabled: false, options: withBulb.options, showsSolution: false,
                                                 solutionRevealed: false, explanation: nil, showResultsIn: false, deadlineEnd: nil, canAddOption: false, isBotQuiz: false, isTranslateLoading: false, attached: nil, account: nil, timeDifference: 0)
        let narrow = try XCTUnwrap(ChatCompactPollCard.make(withBulb, blockWidth: 300))
        let wide = try XCTUnwrap(ChatCompactPollCard.make(without, blockWidth: 300))
        XCTAssertLessThanOrEqual(narrow.title.layoutSize.width, 300 - ChatCompactPollCard.bubbleContentInset - ChatCompactPollCard.solutionTextInset + 0.5)
        XCTAssertLessThan(narrow.title.layoutSize.width, wide.title.layoutSize.width)
    }

    private func richStyle() -> ChatCompactPollCard.RichStyle {
        ChatCompactPollCard.RichStyle(selectText: .blue, strokeLinks: false, mayItems: true, spoilerColor: .gray, spoilerRevealed: false)
    }

    private func withDescription(_ base: ChatCompactPollCard.Source, _ description: NSAttributedString?) -> ChatCompactPollCard.Source {
        ChatCompactPollCard.Source(poll: base.poll, message: base.message, isIncoming: base.isIncoming, isBubbled: base.isBubbled, grayColor: base.grayColor,
                                   identifiers: [], isLoading: false, isClosed: base.isClosed, title: base.title, description: description, style: richStyle(),
                                   type: base.type, total: base.total, actionText: nil, actionEnabled: false, options: base.options,
                                   showsSolution: base.showsSolution, solutionRevealed: false, explanation: nil, showResultsIn: false, deadlineEnd: nil, canAddOption: false, isBotQuiz: false, isTranslateLoading: false, attached: nil, account: nil, timeDifference: 0)
    }

    func testDescriptionIsDrawnBetweenTheQuestionAndTheTypeLine() throws {
        let base = source(answeredWrongQuiz, revealed: false)
        let text = NSAttributedString.initialize(string: "Pick the colour you like best", color: theme.chat.textColor(true, false), font: .normal(.text))
        let plain = try XCTUnwrap(ChatCompactPollCard.make(withDescription(base, nil), blockWidth: 300))
        let described = try XCTUnwrap(ChatCompactPollCard.make(withDescription(base, text), blockWidth: 300))
        let description = try XCTUnwrap(described.description)
        XCTAssertEqual(described.contentSize.height - plain.contentSize.height, description.layoutSize.height + ChatHistoryMetrics.defaultContentInnerInset, accuracy: 0.5)
        XCTAssertEqual(described.descriptionOffset, description.layoutSize.height + ChatHistoryMetrics.defaultContentInnerInset, accuracy: 0.5)
        let (_, bubble) = try draw(withDescription(base, text))
        let drawn = try XCTUnwrap(bubble)
        XCTAssertTrue(drawn.extras.parts.contains(where: { $0.suffix == "pd" }))
        XCTAssertNil(try draw(withDescription(base, nil)).bubble?.extras.parts.first(where: { $0.suffix == "pd" }))
    }

    func testOptionHitTestingFollowsTheDescription() throws {
        let base = source(answeredRightQuizWithoutExplanation, revealed: false)
        let text = NSAttributedString.initialize(string: "Pick one", color: .black, font: .normal(.text))
        let plain = try XCTUnwrap(ChatCompactPollCard.make(withDescription(base, nil), blockWidth: 300))
        let described = try XCTUnwrap(ChatCompactPollCard.make(withDescription(base, text), blockWidth: 300))
        var firstOption: CGFloat = 0
        while plain.optionIndex(at: CGPoint(x: 20, y: firstOption)) != 0 { firstOption += 1 }
        XCTAssertEqual(described.optionIndex(at: CGPoint(x: 20, y: firstOption + 2 + described.descriptionOffset)), 0)
    }

    func testSpoilerDescriptionKeepsItsRunsAndRichFamily() throws {
        let base = source(answeredRightQuizWithoutExplanation, revealed: false)
        let text = NSMutableAttributedString(attributedString: .initialize(string: "A hidden answer here", color: .black, font: .normal(.text)))
        text.addAttribute(TextInputAttributes.spoiler, value: true as NSNumber, range: NSRange(location: 2, length: 6))
        let (_, bubble) = try draw(withDescription(base, text))
        let drawn = try XCTUnwrap(bubble)
        XCTAssertTrue(drawn.families.contains(.richText))
        XCTAssertFalse(drawn.extras.textRuns.isEmpty)
    }
}
