import ChatHistoryModel
import ChatInputText
import ChatModeTypes
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import XCTest

final class RefusedEditsTests: XCTestCase {
    private let me = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
    private let anna = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(20))
    private let boris = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(21))
    private let edits = RefusedEdits()

    private func message(_ id: Int32) -> Message {
        Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: anna, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000, flags: [], tags: [],
                globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "sent", attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                associatedThreadInfo: nil, associatedStories: [:])
    }

    private func edit(_ id: Int32, _ text: String, loading: EditStateLoading = .none, media: RequestEditMessageMedia = .keep) -> ChatEditState {
        ChatEditState(message: message(id), state: ChatTextInputState(inputText: text), loadingState: loading, editMedia: media)
    }

    private func composer(_ text: String = "", forwards: [MessageId] = [], reply: Int32? = nil, edit: ChatEditState? = nil, offer: ChatInterfaceState.ChannelSuggestPost? = nil) -> ChatInterfaceState {
        ChatInterfaceState(timestamp: 0, inputState: ChatTextInputState(inputText: text), replyMessageId: reply.map { .init(messageId: message($0).id, quote: nil, innerSubject: nil) }, forwardMessageIds: forwards, editState: edit, suggestPost: offer)
    }

    private func place(_ peer: PeerId? = nil, account: PeerId? = nil, thread: Int64? = nil, mode: ChatMode = .history) -> SubmittedEdit.Place {
        let peer = peer ?? anna
        return .init(account: account ?? me, location: thread.map { id in
            .thread(.init(peerId: peer, threadId: id, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0,
                          initialFilledHoles: .init(), initialAnchor: .automatic, isNotAvailable: false))
        } ?? .peer(peer), mode: mode)
    }

    private func refuse(_ edit: ChatEditState, over composer: ChatInterfaceState? = nil) {
        let submitted = edits.submit(edit, in: place(), over: composer ?? self.composer())
        XCTAssertTrue(edits.keep(submitted))
        XCTAssertFalse(edits.offer(submitted))
    }

    func testTheEditComesBackWithItsTextAndMediaAndIsNoLongerLoading() {
        let photo = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 5), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let media = RequestEditMessageMedia.update(.standalone(media: photo))
        refuse(edit(7, "typed", loading: .progress(0.2), media: media))
        XCTAssertEqual(edits.next(in: place(), over: composer())?.id, message(7).id)
        XCTAssertEqual(edits.take(message(7).id, account: me)?.reopened(in: composer()).editState, edit(7, "typed", media: media))
        XCTAssertNil(edits.next(in: place(), over: composer()))
        XCTAssertNil(edits.take(message(7).id, account: me))
    }

    func testTheEditWaitsWhileTheFieldHoldsSomethingNew() {
        refuse(edit(7, "typed"), over: composer("draft", reply: 3))
        let offer = ChatInterfaceState.ChannelSuggestPost(amount: nil, date: nil, mode: .new)
        for busy in [composer("a new message"), composer("draft", forwards: [message(1).id]), composer("draft", reply: 4), composer(edit: edit(8, "another")), composer(offer: offer)] {
            XCTAssertNil(edits.next(in: place(), over: busy))
        }
        for free in [composer(), composer("draft"), composer("draft", reply: 3)] { XCTAssertNotNil(edits.next(in: place(), over: free)) }
    }

    func testTheEditComesBackOnlyInItsChat() {
        refuse(edit(7, "typed"))
        for other in [place(boris), place(account: boris), place(thread: 9), place(mode: .scheduled)] { XCTAssertNil(edits.next(in: other, over: composer())) }
        XCTAssertNil(edits.take(message(7).id, account: boris))
        XCTAssertNotNil(edits.next(in: place(), over: composer()))
    }

    func testSeveralEditsComeBackOneByOneAndTheLastTextOfAMessageWins() {
        refuse(edit(7, "first"))
        refuse(edit(8, "other"))
        refuse(edit(7, "second"))
        var texts: [String] = []
        while let next = edits.next(in: place(), over: composer()), let edit = edits.take(next.id, account: me)?.reopened(in: composer()).editState { texts.append(edit.inputState.inputText) }
        XCTAssertEqual(texts, ["other", "second"])
    }

    func testARefusalSaysWhetherTheOpenChatTookTheEdit() {
        let watch = edits.changes.start(next: { [edits, me] count in
            if count > 0, let next = edits.next(in: self.place(), over: self.composer()) { edits.take(next.id, account: me) }
        })
        for (place, isTaken) in [(place(), true), (place(boris), false)] {
            let submitted = edits.submit(edit(7, "typed"), in: place, over: composer())
            XCTAssertTrue(edits.keep(submitted))
            XCTAssertEqual(edits.offer(submitted), isTaken)
        }
        watch.dispose()
    }

    func testALateRefusalOfAnOlderTextDoesNotReplaceTheNewerOne() {
        let older = edits.submit(edit(7, "first"), in: place(), over: composer())
        let newer = edits.submit(edit(7, "second"), in: place(), over: composer())
        XCTAssertFalse(edits.keep(older))
        XCTAssertNil(edits.next(in: place(), over: composer()))
        XCTAssertTrue(edits.keep(newer))
        XCTAssertEqual(edits.take(message(7).id, account: me)?.reopened(in: composer()).editState?.inputState.inputText, "second")
    }

    func testSendingAMessageAgainDropsItsWaitingText() {
        refuse(edit(7, "first"))
        _ = edits.submit(edit(7, "second"), in: place(), over: composer())
        XCTAssertNil(edits.next(in: place(), over: composer()))
    }

    func testTheEditComesBackWithItsLinkPreview() throws {
        refuse(edit(7, "typed"), over: composer().withUpdatedLinkBelowMessage(false).withUpdatedLargeMedia(true))
        let state = try XCTUnwrap(edits.take(message(7).id, account: me)).reopened(in: composer("a draft"))
        XCTAssertFalse(state.linkBelowMessage)
        XCTAssertEqual(state.largeMedia, true)
        XCTAssertEqual(state.inputState.inputText, "a draft")
    }
}
