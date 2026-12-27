import Foundation
import XCTest
import ChatCore
import ChatHistoryModel
import InputDataUI
@testable import ChatUI

func applyChatTokens(_ tokens: [String: Int]?) {
    _ = ChatHistoryMetrics.current
    LoomSkinHost.chat = tokens.map { LoomChatStyle(tokens: $0, bubbles: nil) }
    NotificationCenter.default.post(name: LoomSkinHost.changed, object: nil)
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
}

final class ChatHistoryWideLayoutTests: XCTestCase {
    override func tearDown() {
        applyChatTokens(nil)
        super.tearDown()
    }

    private func row(width: CGFloat, incoming: Bool, chrome: ChatCompactRowGeometry.Chrome = .none) -> ChatCompactRowGeometry {
        ChatCompactRowGeometry(.init(rowWidth: width, isIncoming: incoming, sideButtons: 0, text: .init(size: CGSize(width: 120, height: 17), lastLine: (width: 120, single: true), forcesLine: false), right: .init(date: CGSize(width: 30, height: 14)), chrome: chrome))
    }

    func testBuiltInAndSkinTokensControlWideLayoutAvatarsCardsAndMetrics() {
        applyChatTokens(nil)
        let builtIn = ChatHistoryMetrics.current
        let out = row(width: 1000, incoming: false, chrome: .init(wideAvatarInset: 36))
        XCTAssertTrue(!out.leading && out.bubbleFrame.maxX == 987 && row(width: 1000, incoming: true).bubbleFrame.minX == 13)
        XCTAssertTrue(builtIn.bubbleGapDelta(attachedBelow: true) == 0 && builtIn.bubbleGapDelta(attachedBelow: false) == 0 && builtIn.avatarLift == 1 && builtIn.fileButton == 40 && builtIn.fileTextInset == 50)
        XCTAssertEqual(ChatRowGeometry.avatarFrame(leftInset: 13, rowHeight: 60, isBubbled: true), CGRect(x: 13, y: 24, width: 36, height: 36))
        XCTAssertTrue(builtIn.mediaMaxSize == 320 && builtIn.stickerSize == 208 && builtIn.roundVideoSize == 280 && builtIn.wideAvatars == 1)
        XCTAssertEqual(ChatBubbleFonts.current.nameWeight, 500)
        let standardPlate = ChatAccessoryPlate()
        XCTAssertEqual([builtIn.replyLeadingInset, builtIn.replyTrailingInset, builtIn.replyVerticalInset, builtIn.replyMinimumHeight], [standardPlate.leading, standardPlate.trailing, standardPlate.vertical, standardPlate.minimumHeight])
        XCTAssertTrue(ChatCompactChrome.wideAvatarColumn(.group) == 0 && ChatCompactChrome.wideAvatarColumn(.user) == 0)

        applyChatTokens(["historyInset": 16, "avatarColumn": 40, "bubbleMaxWidth": 430, "historyWideWidth": 880, "historyColumn": 542])
        XCTAssertTrue(ChatHistoryMetrics.current.historyInset == 16 && ChatHistoryMetrics.current.bubbleMaxWidth == 430)
        let wideIn = row(width: 1000, incoming: true), wideOut = row(width: 1000, incoming: false)
        XCTAssertTrue(wideIn.bubbleFrame.minX == 16 && wideOut.leading && wideOut.bubbleFrame.minX == 16 && wideOut.contentFrame.minX == wideIn.contentFrame.minX)
        let chrome40 = ChatCompactRowGeometry.Chrome(wideAvatarInset: 40)
        XCTAssertEqual(row(width: 1000, incoming: false, chrome: chrome40).bubbleFrame.minX, 56)
        let narrow = row(width: 800, incoming: false, chrome: chrome40)
        XCTAssertTrue(!narrow.leading && narrow.bubbleFrame.maxX == 784)
        XCTAssertTrue(ChatCompactChrome.wideAvatarColumn(.group) > 0 && ChatCompactChrome.wideAvatarColumn(.user) == 0 && ChatCompactChrome.wideAvatarColumn(.channel) == 0)

        let right = ChatCompactRowGeometry.Right(date: CGSize(width: 30, height: 14))
        let wideCard = ChatCompactCardGeometry(rowWidth: 1000, isIncoming: false, chrome: chrome40, content: CGSize(width: 200, height: 60), right: right, captionHeight: 0, forceRightLine: { _, _ in false })
        let narrowCard = ChatCompactCardGeometry(rowWidth: 800, isIncoming: false, chrome: chrome40, content: CGSize(width: 200, height: 60), right: right, captionHeight: 0, forceRightLine: { _, _ in false })
        XCTAssertTrue(wideCard.leading && wideCard.bubbleFrame.minX == 56 && !narrowCard.leading && narrowCard.bubbleFrame.maxX == 784)
        let wideRound = ChatCompactMediaGeometry(audioWidth: 1000, contentSize: CGSize(width: 240, height: 240), incoming: false, round: true, canTranscribe: false, dateBelow: false, date: CGSize(width: 30, height: 14), state: nil, read: nil, chrome: chrome40)
        let narrowRound = ChatCompactMediaGeometry(audioWidth: 800, contentSize: CGSize(width: 240, height: 240), incoming: false, round: true, canTranscribe: false, dateBelow: false, date: CGSize(width: 30, height: 14), state: nil, read: nil, chrome: chrome40)
        XCTAssertTrue(wideRound.leading == true && wideRound.media.minX < 120 && narrowRound.leading == false && narrowRound.media.maxX > 700)

        applyChatTokens(["historyInset": 16, "avatarColumn": 40, "historyWideWidth": 880, "historyColumn": 542, "wideAvatars": 2])
        XCTAssertTrue(ChatCompactChrome.wideAvatarColumn(.user) == 40 && ChatCompactChrome.wideAvatarColumn(.group) > 0 && ChatCompactChrome.wideAvatarColumn(.channel) == 0)
        XCTAssertTrue(row(width: 1000, incoming: true, chrome: chrome40).bubbleFrame.minX == 56 && row(width: 800, incoming: true, chrome: chrome40).bubbleFrame.minX == 16)
        applyChatTokens(["historyWideWidth": 880, "wideAvatars": 0])
        XCTAssertEqual(ChatCompactChrome.wideAvatarColumn(.group), 0)

        applyChatTokens(["historyInset": 16, "bubbleGap": 2, "bubbleGroupGap": 8, "avatarSize": 33, "avatarLeft": 14, "avatarLift": 0, "fileButton": 44, "fileButtonGap": 11, "mediaMaxSize": 430, "stickerSize": 256, "roundVideoSize": 240, "nameFontWeight": 600, "replyLeadingInset": 11, "replyMinimumHeight": 40])
        let custom = ChatHistoryMetrics.current
        XCTAssertTrue(custom.bubbleGapDelta(attachedBelow: true) == -2 && custom.bubbleGapDelta(attachedBelow: false) == 4 && custom.fileButton == 44 && custom.fileTextInset == 55 && custom.mediaMaxSize == 430 && custom.stickerSize == 256 && custom.roundVideoSize == 240 && custom.replyLeadingInset == 11 && custom.replyMinimumHeight == 40 && custom.replyTrailingInset == standardPlate.trailing)
        XCTAssertEqual(ChatRowGeometry.avatarFrame(leftInset: 16, rowHeight: 60, isBubbled: true), CGRect(x: 14, y: 27, width: 33, height: 33))
        XCTAssertEqual(ChatHistoryMetrics.current.avatarSize, 33)
        XCTAssertEqual(ChatBubbleFonts.current.nameWeight, 600)

        applyChatTokens(["bubbleGap": 1, "avatarSize": 30, "fontSize": 15])
        XCTAssertTrue(ChatHistoryMetrics.current.bubbleGap == 4 && ChatHistoryMetrics.current.avatarSize == 36 && ChatBubbleFonts.current.nameWeight == 500)
    }
}
