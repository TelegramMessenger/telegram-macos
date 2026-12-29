import ChatCore
import ChatHistoryModel
import ChatModeTypes
import InputDataUI
import InputView
import LoomUI
import NetworkPrimitives
import SwiftSignalKit
@_spi(Testing) @testable import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import XCTest
@testable import ChatUI

private let anna = makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(20)), accessHash: .personal(5), firstName: "Anna")
private let boris = makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(21)), accessHash: .personal(5), firstName: "Boris")

private let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 7), representations: [.init(dimensions: PixelDimensions(width: 90, height: 90), resource: LocalFileMediaResource(fileId: 7), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)],
                                       immediateThumbnailData: nil, reference: .cloud(imageId: 7, accessHash: 7, fileReference: Data([7])), partialReference: nil, flags: [])

private final class EditRequests {
    let held = Atomic<[NetworkEngineRequest]>(value: [])
    var alerts = 0, toasts = 0
    var notices: Int { alerts + toasts }

    private let info = NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0)

    func answer(_ error: String) { held.swap([]).forEach { refuse($0, error) } }

    func refuse(_ request: NetworkEngineRequest, _ error: String = "MESSAGE_EDIT_TIME_EXPIRED") {
        request.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: error), info: info)))
    }

    func accept() throws {
        for request in held.swap([]) { request.completed(.success(.init(result: try XCTUnwrap(request.parse(Data([0x7E, 0xAF, 0x17, 0xE3]))), info: info))) }
    }
}

private extension OpenChat {
    var edited: String? { state.interfaceState.editState?.inputState.inputText }

    func begin(_ id: Int32) {
        chat.chatInteraction.beginEditingMessage(write { $0.getMessage(EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: id)) })
    }

    func write(_ text: String) { chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(.init(inputText: text)) } } }

    func submit(_ id: Int32, _ text: String, to requests: EditRequests) {
        let sent = requests.held.with { $0.count }
        begin(id); write(text)
        chat.chatInteraction.sendMessage(false, nil, nil)
        XCTAssertNil(edited)
        XCTAssertTrue(reach { requests.held.with { $0.count } == sent + 1 })
    }

    func refuse(_ requests: EditRequests, _ held: NetworkEngineRequest? = nil, _ error: String = "MESSAGE_EDIT_TIME_EXPIRED") {
        let before = requests.notices
        if let held { requests.refuse(held, error) } else { requests.answer(error) }
        XCTAssertTrue(reach { requests.notices == before + 1 })
    }

    func untilNothingIsPending() {
        var isEmpty = false
        let watch = (context.account.pendingUpdateMessageManager.updatingMessageMedia |> deliverOnMainQueue).start(next: { isEmpty = $0.isEmpty })
        XCTAssertTrue(reach { isEmpty })
        watch.dispose(); settle()
    }
}

extension ChatHistoryMediaModeTests {
    private func openEditing() throws -> (OpenChat, EditRequests) {
        let requests = EditRequests(), chat = try makeChat()
        OfflineRequests.received = { request in
            if String(describing: request.metadata).contains("editMessage") { _ = requests.held.modify { $0 + [request] } }
        }
        let environment = AlertsLoomScreens.environment, toast = LoomToast.presentProvider
        AlertsLoomScreens.environment = { _ in requests.alerts += 1; return nil }
        LoomToast.presentProvider = { _, _ in requests.toasts += 1; return nil }
        addTeardownBlock {
            chat.settle()
            OfflineRequests.received = nil
            (AlertsLoomScreens.environment, LoomToast.presentProvider) = (environment, toast)
            for id in 1 ... 60 { RefusedEdits.shared.take(EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: Int32(id)), account: chat.context.peerId) }
        }
        for peer in [anna, boris] {
            chat.seed([peer], (1 ... 60).map { id in
                EngineTestStoreMessage(id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1_790_000_000 + id * 60, flags: [], tags: [],
                             globalTags: [], localTags: [], forwardInfo: nil, authorId: chat.context.peerId, text: "message \(id)", attributes: [], media: [])
            })
        }
        chat.open(anna)
        return (chat, requests)
    }

    private func submitAnEdit() throws -> (OpenChat, EditRequests) {
        let (chat, requests) = try openEditing()
        chat.submit(60, "typed for ten minutes", to: requests)
        return (chat, requests)
    }

    func testRefusedEditComesBackWithItsTextAndTheReason() throws {
        let (chat, requests) = try submitAnEdit()
        chat.refuse(requests)
        XCTAssertEqual(chat.edited, "typed for ten minutes")
        XCTAssertEqual(requests.alerts, 1)
        XCTAssertEqual(requests.toasts, 0)
    }

    func testUnchangedEditSendsNothingAndAnsweredEditsDoNotComeBack() throws {
        let (chat, requests) = try openEditing()
        chat.begin(60)
        chat.chat.chatInteraction.sendMessage(false, nil, nil)
        XCTAssertNil(chat.edited)
        XCTAssertFalse(chat.reach(within: 1) { requests.held.with { !$0.isEmpty } })
        for isAccepted in [false, true] {
            chat.submit(60, "typed for ten minutes", to: requests)
            chat.settle()
            XCTAssertNil(chat.edited)
            XCTAssertEqual(requests.held.with { $0.count }, 1)
            if isAccepted { try requests.accept() } else { requests.answer("MESSAGE_NOT_MODIFIED") }
            chat.untilNothingIsPending()
            XCTAssertNil(chat.edited)
            XCTAssertEqual(requests.alerts, 0)
        }
    }

    func testRefusedCaptionComesBackWithTheReplacedPhoto() throws {
        let (chat, requests) = try openEditing()
        chat.begin(60)
        chat.chat.chatInteraction.update { $0.updatedInterfaceState { $0.updatedEditState { $0?.withUpdatedMedia(photo) } } }
        chat.write("a new caption")
        chat.chat.chatInteraction.sendMessage(false, nil, nil)
        XCTAssertTrue(chat.reach { requests.held.with { $0.count } == 1 })
        chat.refuse(requests)
        XCTAssertEqual(chat.edited, "a new caption")
        XCTAssertEqual(chat.state.interfaceState.editState?.editMedia, .update(.standalone(media: photo)))
    }

    func testRefusedEditOfADeletedMessageSaysSoAndClosesLikeAnyEditOfIt() throws {
        let (chat, requests) = try submitAnEdit()
        chat.write { $0.deleteMessages([EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 60)], forEachMedia: nil) }
        chat.refuse(requests, nil, "MESSAGE_ID_INVALID")
        XCTAssertTrue(chat.reach { chat.edited == nil })
        chat.settle()
        XCTAssertNil(chat.edited)
        XCTAssertEqual(chat.text, "typed for ten minutes")
        XCTAssertEqual(requests.notices, 1)
    }

    func testTheTextOfAnEditStaysWhenItsMessageGoes() throws {
        for (typed, draft, left) in [("a new text", "", "a new text"), ("a new text", "a draft", "a new text\na draft"), ("message 60", "a draft", "a draft"), ("", "a draft", "a draft")] {
            let (chat, requests) = try openEditing()
            chat.write(draft)
            chat.begin(60)
            chat.write(typed)
            chat.delete(anna, [59])
            chat.settle()
            XCTAssertEqual(chat.edited, typed)
            chat.delete(anna, [60])
            XCTAssertTrue(chat.reach { chat.edited == nil })
            XCTAssertEqual(chat.text, left)
            XCTAssertEqual(requests.toasts, left == draft ? 0 : 1)
            guard left != draft else { continue }
            chat.chat.chatInteraction.sendMessage(false, nil, nil)
            chat.settle()
            XCTAssertEqual(chat.text, left)
            XCTAssertFalse(chat.reach(within: 1) { false })
            chat.chat.chatInteraction.sendMessage(false, nil, nil)
            XCTAssertTrue(chat.reach { chat.text.isEmpty && chat.sent.contains { $0.text == left } })
        }
    }

    func testTwoEditsRefusedInTheOtherOrderBothComeBack() throws {
        let (chat, requests) = try openEditing()
        chat.submit(60, "the first edit", to: requests)
        chat.submit(59, "the second edit", to: requests)
        let held = requests.held.swap([])
        chat.refuse(requests, held[1])
        XCTAssertEqual(chat.edited, "the second edit")
        chat.refuse(requests, held[0])
        XCTAssertEqual(chat.edited, "the second edit")
        chat.chat.chatInteraction.cancelEditing(true)
        XCTAssertTrue(chat.reach { chat.edited == "the first edit" })
    }

    func testRefusedEditDoesNotOpenUnderTheTypingHand() throws {
        let (chat, requests) = try submitAnEdit()
        chat.write("a new message")
        chat.refuse(requests)
        XCTAssertEqual(requests.toasts, 1)
        XCTAssertNil(chat.edited)
        XCTAssertEqual(chat.text, "a new message")
        chat.write("")
        chat.settle()
        XCTAssertNil(chat.edited)
        chat.write("a new message")
        chat.chat.chatInteraction.sendMessage(false, nil, nil)
        XCTAssertTrue(chat.reach { chat.text.isEmpty && chat.sent.contains { $0.text == "a new message" } })
        chat.settle()
        XCTAssertNil(chat.edited)
        XCTAssertEqual(requests.alerts, 0)
        chat.begin(60)
        XCTAssertEqual(chat.edited, "typed for ten minutes")
    }

    private func refuseWhileSending() throws -> (OpenChat, EditRequests, () -> Void) {
        let (chat, requests) = try openEditing()
        chat.write("a draft")
        chat.submit(60, "typed for ten minutes", to: requests)
        let gate = DispatchSemaphore(value: 0)
        _ = chat.context.engine.messages.debugApplySampleUpdates { _ in gate.wait() }.start()
        chat.chat.chatInteraction.sendMessage(false, nil, nil)
        XCTAssertTrue(chat.reach { chat.chat.nextTransaction.with { $0 != nil } })
        chat.refuse(requests)
        XCTAssertEqual(requests.toasts, 1)
        XCTAssertNil(chat.edited)
        return (chat, requests, { gate.signal() })
    }

    func testRefusalWhileAMessageIsBeingSentKeepsTheEdit() throws {
        let (chat, requests, store) = try refuseWhileSending()
        store()
        XCTAssertTrue(chat.reach { chat.text.isEmpty && chat.sent.contains { $0.text == "a draft" } })
        chat.settle()
        XCTAssertNil(chat.edited)
        XCTAssertEqual(requests.notices, 1)
        chat.begin(60)
        XCTAssertEqual(chat.edited, "typed for ten minutes")
    }

    func testChatClosedWhileAMessageIsBeingSentKeepsTheEdit() throws {
        let (chat, requests, store) = try refuseWhileSending()
        chat.close()
        store()
        chat.open(boris)
        XCTAssertEqual(requests.notices, 1)
        chat.close()
        chat.open(anna)
        XCTAssertTrue(chat.reach { chat.edited == "typed for ten minutes" })
        XCTAssertEqual(requests.notices, 1)
    }

    func testRefusedEditWaitsForAnotherEdit() throws {
        let (chat, requests) = try submitAnEdit()
        chat.begin(59)
        chat.write("another edit")
        chat.refuse(requests)
        XCTAssertEqual(chat.edited, "another edit")
        chat.chat.chatInteraction.cancelEditing(true)
        XCTAssertTrue(chat.reach { chat.edited == "typed for ten minutes" })
    }

    func testEditingTheMessageAgainShowsTheRefusedText() throws {
        let other = try openEditing().0, (chat, requests) = try openEditing()
        other.type("a draft", in: anna)
        other.close()
        chat.submit(60, "typed for ten minutes", to: requests)
        chat.write("a new message")
        chat.refuse(requests)
        chat.begin(60)
        XCTAssertEqual(chat.edited, "typed for ten minutes")
        XCTAssertEqual(chat.text, "a new message")
        chat.chat.chatInteraction.saveState()
        other.open(anna)
        XCTAssertNil(other.edited)
    }

    func testRefusedEditOfAClosedChatComesBackWhenItOpens() throws {
        let (chat, requests) = try submitAnEdit()
        chat.close()
        chat.open(boris)
        chat.refuse(requests)
        XCTAssertNil(chat.edited)
        XCTAssertEqual(requests.alerts, 0)
        chat.close()
        chat.open(anna)
        XCTAssertTrue(chat.reach(within: 3) { chat.edited == "typed for ten minutes" })
    }

    func testRefusedEditWaitsUnderACoveringWindow() throws {
        let (chat, requests) = try submitAnEdit()
        let environment = AlertsLoomScreens.environment
        AlertsLoomScreens.environment = { _ in chat.context.chatEnvironment }
        let cover = presentModalAlert(for: chat.window, data: ModalAlertData(info: "cover"), completion: { _ in }, cancel: {}, onDeinit: nil, presentation: theme, takeNewData: nil)
        AlertsLoomScreens.environment = environment
        XCTAssertTrue(chatHasCoveringModal(chat.context))
        chat.refuse(requests)
        XCTAssertEqual(requests.toasts, 1)
        XCTAssertNil(chat.edited)
        cover?.close()
        XCTAssertTrue(chat.reach { chat.edited == "typed for ten minutes" })
    }

    func testRefusedEditStaysOutOfAHiddenChat() throws {
        let (chat, requests) = try submitAnEdit()
        chat.chat.chatInteraction.hiddenChatsFloor = 1
        chat.refuse(requests)
        XCTAssertEqual(requests.toasts, 1)
        XCTAssertNil(chat.edited)
    }

    private func openLink() throws -> (OpenChat, EditRequests) {
        let (chat, requests) = try openEditing(), page = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: Namespaces.Media.CloudWebpage, id: 5), content: .Pending(0, "https://example.org/rig"))
        chat.add([EngineTestStoreMessage(id: EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 61), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1_790_004_000, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                               authorId: chat.context.peerId, text: "https://example.org/rig", attributes: [WebpagePreviewMessageAttribute(leadingPreview: true, forceLargeMedia: nil, isManuallyAdded: false, isSafe: true), InvertMediaMessageAttribute()], media: [page])])
        chat.begin(61)
        return (chat, requests)
    }

    func testAnEditMovesItsLinkPreviewBelowTheText() throws {
        for isAbove in [true, false] {
            let (chat, requests) = try openLink()
            XCTAssertTrue(chat.reach { chat.state.urlPreview != nil })
            chat.chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedLinkBelowMessage(!isAbove).withUpdatedLargeMedia(true) } }
            chat.chat.chatInteraction.sendMessage(false, nil, nil)
            XCTAssertTrue(chat.reach { requests.held.with { $0.first?.payload[6] } == (isAbove ? 1 : 0) }, "\(isAbove)")
        }
    }

    func testTheLookOfALinkPreviewIsOnlyForItsMessage() throws {
        let (chat, _) = try openLink(), interaction = chat.chat.chatInteraction
        interaction.cancelEditing(true)
        XCTAssertTrue(chat.state.interfaceState.linkBelowMessage)
        interaction.update { $0.updatedInterfaceState { $0.withUpdatedLinkBelowMessage(false).withUpdatedLargeMedia(true) } }
        chat.begin(60)
        interaction.cancelEditing(true)
        for (text, isAbove, isLarge) in [("first", true, true), ("second", false, nil)] as [(String, Bool, Bool?)] {
            chat.write(text)
            interaction.sendMessage(false, nil, nil)
            XCTAssertTrue(chat.reach { chat.text.isEmpty && chat.sent.contains { $0.text == text } })
            let look = chat.sent.first { $0.text == text }?.webpagePreviewAttribute
            XCTAssertEqual(look?.leadingPreview, isAbove, text)
            XCTAssertEqual(look?.forceLargeMedia, isLarge, text)
        }
    }

    func testAnEditKeepsItsLinkPreviewAboveInAnotherChatAndAfterARestart() throws {
        let (chat, requests) = try openLink()
        for peer in [boris, anna] { chat.close(); chat.open(peer) }
        func restored() -> ChatInterfaceState? {
            let edits = RefusedEdits()
            edits.restore(chat.context.peerId, from: chat.context.engine.loomWriteRestoredEdits)
            XCTAssertTrue(chat.reach { edits.next(in: chat.chat.chatInteraction.editPlace, over: .init()) != nil })
            return edits.take(EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 61), account: chat.context.peerId)?.reopened(in: .init())
        }
        XCTAssertTrue(chat.reach { chat.state.urlPreview != nil })
        for below in [true, false] {
            chat.chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedLinkBelowMessage(below).withUpdatedLargeMedia(below ? nil : true) } }
            ChatUnfinishedEdits.store()
            let draft = try XCTUnwrap(restored()?.editState)
            XCTAssertEqual(draft.linkBelowMessage, below)
            XCTAssertEqual(draft.largeMedia, below ? nil : true)
        }
        chat.chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedLargeMedia(nil).withUpdatedInputState(.init(inputText: "read https://example.org/rig")) } }
        chat.chat.chatInteraction.sendMessage(false, nil, nil)
        XCTAssertTrue(chat.reach { requests.held.with { $0.first?.payload[6] } == 1 })
        XCTAssertEqual(restored()?.effectiveLinkBelowMessage, false)
    }

    func testAnEditShowsNoPageOfARemovedLink() throws {
        let old = "https://example.org/old", page = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: Namespaces.Media.CloudWebpage, id: 5), content: .Loaded(.init(url: old, displayUrl: old, hash: 0, type: nil, websiteName: nil, title: "Old", text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: nil)))
        for link in [old, "https://example.org/new", nil] {
            let (chat, requests) = try openEditing(), interaction = chat.chat.chatInteraction
            chat.add([EngineTestStoreMessage(id: EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 61), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1_790_004_000, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: chat.context.peerId, text: "read docs", attributes: [TextEntitiesMessageAttribute(entities: [.init(range: 5 ..< 9, type: .TextUrl(url: old))])], media: [page])])
            chat.begin(61)
            XCTAssertTrue(chat.reach { chat.state.urlPreview != nil })
            interaction.update { $0.updatedInterfaceState { $0.updatedEditState { $0?.withUpdated(state: ChatTextInputState(inputText: "read dogs", selectionRange: 0 ..< 0, attributes: link.map { [.url(5 ..< 9, $0)] } ?? [])) } } }
            XCTAssertTrue(link != nil || chat.reach { chat.state.urlPreview == nil })
            interaction.sendMessage(false, nil, nil)
            XCTAssertTrue(chat.reach { requests.held.with { $0.first.map { $0.payload.range(of: Data(old.utf8)) != nil } } == (link == old) }, link ?? "none")
        }
    }

    func testThePlaceOfACustomChatDoesNotKeepItsContents() {
        func place(_ kind: ChatCustomContentsKind) -> (SubmittedEdit.Place, () -> AssistantContents?) {
            let contents = AssistantContents(kind)
            return (.init(account: anna.id, location: .peer(anna.id), mode: .customChatContents(contents: contents)), { [weak contents] in contents })
        }
        let (hello, contents) = place(.quickReplyMessageInput(shortcut: "hello"))
        XCTAssertNil(contents())
        XCTAssertEqual(hello, place(.quickReplyMessageInput(shortcut: "hello")).0)
        XCTAssertNotEqual(hello, place(.quickReplyMessageInput(shortcut: "bye")).0)
        XCTAssertNotEqual(hello, .init(account: anna.id, location: .peer(anna.id), mode: .history))
    }
}
