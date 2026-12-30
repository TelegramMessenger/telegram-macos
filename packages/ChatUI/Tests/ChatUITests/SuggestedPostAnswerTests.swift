import SwiftSignalKit
import TelegramCore
@testable import ChatCore
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testASuggestedPostIsAnsweredOnceAndLosesItsButtons() throws {
        try cardContext { context, author, interaction in
            context.playbackWindow = UITestBootstrap.window()
            func id(_ value: Int64) -> EnginePeer.Id { .init(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(value)) }
            let channel = makeChatTestChannel(id: id(71), title: "News", info: .broadcast(.init(flags: [])), flags: [.isCreator])
            let direct = makeChatTestChannel(id: id(72), title: "News", info: .group(.init(flags: [])), flags: [.isMonoforum], linkedMonoforumId: channel.id)
            func post(_ state: SuggestedPostMessageAttribute.State?) -> EngineRawMessage {
                cardMessage(chat: direct, media: [], peers: [channel]).withUpdatedAuthor(author).withUpdatedFlags([.Incoming]).withUpdatedAttributes([
                    SuggestedPostMessageAttribute(amount: .init(amount: .init(value: 500, nanos: 0), currency: .stars), timestamp: 1_797_508_800, state: state)
                ])
            }
            var replies: [() -> Void] = []
            func press(_ post: EngineRawMessage) {
                let answer = SuggestedPostAnswer(context: context, id: post.id, analyticsContext: interaction.captureAnalyticsContext(), load: .single(post), perform: { _ in
                    Signal { replies.append($0.putCompletion); return EmptyDisposable }
                })
                answer.approve(agreed: ["stars", 500, 0, 1_797_508_800, false])
            }
            let pending = post(nil)
            let regular = ChatCompactChrome.markupSource(EngineMessage(pending), entry: bubbleTestEntry(pending), presentation: theme, isIncoming: true, isLogInteraction: false)
            XCTAssertEqual(regular.source?.rows.map(\.count), [2, 1])
            let log = ChatCompactChrome.markupSource(EngineMessage(pending), entry: bubbleTestEntry(pending), presentation: theme, isIncoming: true, isLogInteraction: true)
            XCTAssertTrue(log.supported)
            XCTAssertNil(log.source)
            XCTAssertEqual(SuggestedPostAnswer.markup(pending)?.rows.map(\.buttons.count), [2, 1])
            XCTAssertNil(SuggestedPostAnswer.markup(post(.accepted)))
            for _ in 0 ..< 3 { press(post(nil)) }
            XCTAssertEqual(replies.count, 1)
            replies[0]()
            press(post(.accepted))
            XCTAssertEqual(replies.count, 1)
            press(post(nil))
            XCTAssertEqual(replies.count, 2)
            replies[1]()
        }
    }
}
