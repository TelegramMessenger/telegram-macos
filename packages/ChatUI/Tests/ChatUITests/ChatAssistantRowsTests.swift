import Foundation
import TelegramMedia
import XCTest
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatModeTypes
import ChatCompactRows
import InputDataUI
import LoomCompiler
import LoomCore
import LoomUI
import LoomAppKit; import FoundationUtils; import Colors; import TelegramTheme
@testable import ChatUI

final class AssistantContents: ChatCustomContentsProtocol {
    let kind: ChatCustomContentsKind
    let messageLimit: Int? = nil
    var streaming = false
    init(_ kind: ChatCustomContentsKind) { self.kind = kind }
    var historyView: Signal<(MessageHistoryView, ViewUpdateType), NoError> { .never() }
    func isStreaming(_ message: Message) -> Bool { streaming }
    func enqueueMessages(messages: [EnqueueMessage]) -> Signal<[MessageId?], NoError> { .single([]) }
    func deleteMessages(ids: [EngineMessage.Id]) {}
    func messagesAtIds(_ ids: [MessageId], album: Bool) -> Signal<[Message], NoError> { .single([]) }
    func loadMore() {}
}

final class ChatAssistantRowsTests: XCTestCase {
    private let me = makeChatTestUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(100)), firstName: "Me")
    private let assistant = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(9_990_777_001)), accessHash: nil, firstName: "AI", lastName: "Assistant", username: nil, phone: nil, photo: [], botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)

    private func message(_ id: Int32, namespace: MessageId.Namespace = Namespaces.Message.Local, outgoing: Bool, flags: MessageFlags = [], peerId: PeerId? = nil, attributes: [MessageAttribute] = []) -> Message {
        makeChatTestMessage(stableId: UInt32(id), id: MessageId(peerId: peerId ?? assistant.id, namespace: namespace, id: id), timestamp: 1_793_673_600 + id % 1_000_000, flags: outgoing ? flags : flags.union(.Incoming), author: outgoing ? me : assistant, text: outgoing ? "Summarize" : "Summary", attributes: attributes, peers: SimpleDictionary([assistant.id: assistant, me.id: me]))
    }

    func testAssistantAdmissionTimestampHidingDraftsAndOrdinaryChatRules() {
        let contents = AssistantContents(.aiAssistant(title: "Chat", status: "AI assistant"))
        let mode = ChatMode.customChatContents(contents: contents)
        XCTAssertTrue(ChatCompactChrome.localConversation(mode))
        for outgoing in [true, false] {
            let row = message(outgoing ? 1 : 2, outgoing: outgoing)
            XCTAssertTrue(ChatCompactTextEntry.admitsMessageId(row, mode: mode) && ChatCompactChrome.localMessage(row, mode: mode))
            XCTAssertEqual(ChatCompactChrome.historyPeer(row, chatPeerId: me.id, chatPeer: me, mode: mode)?.id, assistant.id)
        }

        let answer = message(2, outgoing: false)
        let hides = ChatCompactChrome.hidesTimestamp(answer, mode: mode, isIncoming: true, isList: true)
        XCTAssertTrue(hides)
        XCTAssertFalse(ChatCompactChrome.hidesTimestamp(answer, mode: .history, isIncoming: true, isList: true))
        XCTAssertFalse(ChatCompactChrome.hidesTimestamp(answer, mode: mode, isIncoming: true, isList: false))
        XCTAssertFalse(ChatCompactChrome.hidesTimestamp(message(1, outgoing: true), mode: mode, isIncoming: false, isList: true))
        XCTAssertFalse(ChatCompactChrome.hidesTimestamp(message(3, outgoing: false, attributes: [TypingDraftMessageAttribute(randomId: 3, canStop: false, keepOnStop: true, isStopped: false)]), mode: mode, isIncoming: true, isList: true))
        contents.streaming = true
        XCTAssertFalse(ChatCompactChrome.hidesTimestamp(answer, mode: mode, isIncoming: true, isList: true))

        typealias G = ChatCompactRowGeometry
        let body = G.Body(size: CGSize(width: 30, height: 10), lastLine: nil, forcesLine: false), right = G.Right(date: CGSize(width: 38, height: 12), hidesDate: hides)
        let geo = G(.init(rowWidth: 300, isIncoming: true, sideButtons: 0, text: body, right: right, isList: true, listAvatarColumn: false))
        XCTAssertTrue(geo.rightFrames?.date == nil && geo.stampFrame.size == .zero && geo.blockWidth == 300 - G.leftInset - 44 && geo.height == body.size.height + G.listTopOffset * 2 && G.rightFrames(right, isIncoming: true, isList: true, leading: 24).width > 24)

        let draft = message(Int32.max - 50_000 - 7, outgoing: false, peerId: me.id, attributes: [TypingDraftMessageAttribute(randomId: 7, canStop: true, keepOnStop: false, isStopped: false)])
        XCTAssertTrue(ChatCompactTextEntry.typingDraft(draft) && ChatCompactTextEntry.admitsMessageId(draft, mode: .history) && !ChatCompactTextEntry.admitsMessageId(message(8, outgoing: false, peerId: me.id), mode: .history))

        XCTAssertFalse(ChatCompactChrome.localConversation(.history) || ChatCompactChrome.localConversation(.customChatContents(contents: AssistantContents(.searchHashtag(hashtag: "lab", onlyMy: false)))))
        XCTAssertTrue(ChatCompactTextEntry.admitsMessageId(message(1, namespace: Namespaces.Message.Cloud, outgoing: false), mode: .history) && !ChatCompactTextEntry.admitsMessageId(message(2, outgoing: true), mode: .history) && ChatCompactTextEntry.admitsMessageId(message(3, outgoing: true, flags: [.Unsent]), mode: .history) && !ChatCompactTextEntry.admitsMessageId(message(4, namespace: Namespaces.Message.Cloud, outgoing: false), mode: .scheduled))
        XCTAssertNil(ChatCompactChrome.historyPeer(message(5, outgoing: false), chatPeerId: me.id, chatPeer: me, mode: .history))
        XCTAssertEqual(ChatCompactChrome.historyPeer(message(6, namespace: Namespaces.Message.Cloud, outgoing: false, peerId: me.id), chatPeerId: me.id, chatPeer: me, mode: .history)?.id, me.id)
    }
}

private final class TestAssistantCard: ChatEmbeddedCard {
    let revision = 0
    let canvas: LoomView

    init() throws {
        canvas = LoomView(document: try LoomCompiler.compile("Rect().background(.accent).fillWidth().fillHeight()"), frame: CGRect(x: 0, y: 0, width: 10, height: 10))
    }

    func estimatedHeight(for _: CGFloat) -> CGFloat { 80 }
    func measure(width _: CGFloat) -> CGFloat { 80 }
    func view(width _: CGFloat) -> LoomView? { canvas }
}

extension ChatHistoryMediaModeTests {
    func testAssistantCardsAreProjectedIntoTheHistoryAndReplacedWithTheirRow() throws {
        let shared = try sharedCardAccount()
        let context = MediaModeTestContext(account: shared.account, accountManager: shared.accountManager)
        let assistant = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(9_990_777_001))
        let interaction = ChatInteraction(chatLocation: .peer(assistant), context: context, mode: .customChatContents(contents: AssistantContents(.aiAssistant(title: "Assistant", status: ""))))
        let frame = CGRect(x: 0, y: 0, width: 420, height: 300)
        let list = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, frame: frame, bubbleShape: .direct))
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = list.view; defer { window.close() }
        func show(_ card: TestAssistantCard) throws -> ChatCompactEmbeddedCardItem {
            let message = makeChatTestMessage(stableId: 9, id: MessageId(peerId: assistant, namespace: Namespaces.Message.Local, id: 9), timestamp: 1, flags: [.Incoming], author: nil,
                                              attributes: [ChatEmbeddedCardAttribute(card)])
            let layout = ChatCompactEmbeddedCardItem.Layout(x: 12, width: 320, padding: 3)
            let item = try XCTUnwrap(ChatCompactEmbeddedCardItem.make(frame.size, entry: bubbleTestEntry(message), interaction: interaction, initial: layout) { _ in layout })
            _ = item.makeSize(frame.width, oldWidth: 0)
            list.set(newestFirst: [item], animated: false, drawnWidth: .init(points: frame.width, epoch: 1, isSettled: true))
            list.view.updateNow()
            return item
        }
        let first = try TestAssistantCard(), second = try TestAssistantCard()
        let item = try show(first)
        let row = try XCTUnwrap(list.view.element(id: "m\(list.key(for: item))"))
        XCTAssertEqual(list.view.rect(of: row).height, 86)
        XCTAssertTrue(first.canvas.isDescendant(of: list.view))
        XCTAssertEqual(first.canvas.convert(first.canvas.bounds, to: list.view), CGRect(x: 12, y: list.view.rect(of: row).minY + 3, width: 320, height: 80))
        XCTAssertFalse(first.canvas.layer?.sublayers?.contains { !$0.bounds.isEmpty } ?? false)
        _ = try show(second)
        XCTAssertTrue(first.canvas.superview == nil && second.canvas.isDescendant(of: list.view))
        list.set(newestFirst: [], animated: false)
        list.view.updateNow()
        XCTAssertTrue(second.canvas.superview == nil && second.canvas.layer?.sublayers?.isEmpty == false)
    }

    func testAssistantAudioSelectsTheDeliveredResourceWithSavedMessagesAsTheHost() throws {
        let shared = try sharedCardAccount()
        let context = MediaModeTestContext(account: shared.account, accountManager: shared.accountManager)
        context.playbackWindow = UITestBootstrap.window()
        let assistant = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(9_990_777_001))
        let mode = ChatMode.customChatContents(contents: AssistantContents(.aiAssistant(title: "Assistant", status: "")))
        for voice in [true, false] {
            let file = makeChatTestMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 42), resource: LocalFileMediaResource(fileId: 42), mimeType: "audio/ogg", size: 100, attributes: [.Audio(isVoice: voice, duration: 12, title: nil, performer: nil, waveform: nil)])
            let message = makeChatTestMessage(stableId: 7, id: MessageId(peerId: assistant, namespace: Namespaces.Message.Local, id: 7), timestamp: 100, flags: [.Incoming], media: [file])
            let parameters = ChatMediaLayoutParameters.layout(for: file, isWebpage: false, showPlayer: { _ in }, isLogInteraction: false, presentation: .Empty, automaticDownload: false, isIncoming: true, autoplayMedia: .defaultSettings)
            parameters.chatMode = mode
            parameters.chatLocationInput = { _ in XCTFail(); return .peer(peerId: context.peerId, threadId: nil) }
            let savedFile = file.withUpdatedResource(LocalFileMediaResource(fileId: 43))
            let saved = message.withUpdatedId(id: MessageId(peerId: context.peerId, namespace: Namespaces.Message.Cloud, id: 81)).withUpdatedMedia([savedFile])
            if voice {
                let savedVoice = StoreMessage(id: .Id(saved.id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: saved.timestamp, flags: [.Incoming], tags: [.voiceOrInstantVideo], globalTags: [], localTags: [], forwardInfo: nil, authorId: context.peerId, text: "", attributes: [], media: [savedFile])
                let host = user(context.peerId, name: "Fixture")
                let loaded = expectation(description: "playlist")
                let read = (context.account.postbox.transaction {
                    $0.updatePeersInternal([host], update: { _, p in p })
                    $0.addMessages([savedVoice], location: .UpperHistoryBlock)
                    $0.closeHistoryRange(peerId: host.id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .tag(.voiceOrInstantVideo), range: 1 ... Int32.max - 1)
                } |> mapToSignal { _ in
                    context.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: host.id, threadId: nil), index: .message(message.index), anchorIndex: .message(message.index), count: 100, fixedCombinedReadStates: nil, tag: .tag(.voiceOrInstantVideo))
                } |> take(1)).start(next: {
                    XCTAssertTrue($0.0.entries.first?.message.id == saved.id && ($0.0.entries.first?.message.media.first as? TelegramMediaFile)?.resource.id == savedFile.resource.id)
                    loaded.fulfill()
                })
                wait(for: [loaded], timeout: 5); read.dispose()
            }
            let controller = parameters.audioController(for: message, file: file, context: context)
            let started = expectation(description: "started")
            let ready = (controller.ready.get() |> filter { $0 } |> take(1)).start(next: { _ in XCTAssertEqual(controller.currentSong?.resource.id, file.resource.id); started.fulfill() })
            controller.start(); wait(for: [started], timeout: 5); ready.dispose(); controller.stop()
            if voice { _ = context.account.postbox.transaction { $0.deleteMessages([saved.id], forEachMedia: nil) }.start() }
            XCTAssertEqual((controller as? APSingleResourceController)?.wrapper.file?.resource.id, file.resource.id)
            XCTAssertFalse(ChatLoomDrawnRichPlayback.matches(APSongItem(.song(saved), context.account), stableId: message.chatStableId, resource: file.resource.id))
        }
    }
}
