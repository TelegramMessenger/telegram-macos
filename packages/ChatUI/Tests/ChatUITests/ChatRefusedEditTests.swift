import ChatCore
import ChatHistoryModel
import ChatInputPanel
import ChatModeTypes
import InputDataUI
import InputView
import LoomUI
import NetworkPrimitives
import Postbox
import RichTextEditorViews
import SwiftSignalKit
@testable import TelegramCore
import TelegramTheme
import XCTest
@testable import ChatUI

private let anna = makeChatTestUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(20)), accessHash: .personal(5), firstName: "Anna")
private let boris = makeChatTestUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(21)), accessHash: .personal(5), firstName: "Boris")
private let link = TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 5), content: .Pending(0, "https://example.org/rig"))
private typealias Draft = (blocks: [RichTextOutgoingBlock], media: [String: EngineMedia])

private func article(_ title: String, isComplete: Bool = true) -> InstantPage { InstantPage(blocks: [.heading(text: .plain(title), level: 1)], media: [:], isComplete: isComplete, rtl: false, url: "", views: nil) }

private func words(_ text: String, _ entities: [MessageTextEntity] = []) -> Draft { (outgoingBlocks(fromSelection: richTextDocument(text: text, entities: entities).blocks), [:]) }

private let photo = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 7), representations: [.init(dimensions: PixelDimensions(width: 90, height: 90), resource: LocalFileMediaResource(fileId: 7), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)],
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

    func outgoing(_ id: Int32, _ text: String, _ attributes: [MessageAttribute] = [], _ media: [Media] = [], to peer: Peer = anna, in namespace: Int32 = Namespaces.Message.Cloud) -> StoreMessage {
        StoreMessage(id: MessageId(peerId: peer.id, namespace: namespace, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1_790_000_000 + id * 60, flags: [], tags: [],
                     globalTags: [], localTags: [], forwardInfo: nil, authorId: context.peerId, text: text, attributes: attributes, media: media)
    }

    func begin(_ id: Int32) {
        chat.chatInteraction.beginEditingMessage(write { $0.getMessage(MessageId(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: id)) })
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

    @available(macOS 12, *)
    var editor: EditorSession? { LoomModals.controllers(in: window).lazy.compactMap { ($0 as? LoomScreenModal)?.screen.hostObject("messages.draft") }.last }

    @available(macOS 12, *)
    var shownArticle: InstantPage? { editor.flatMap { $0.handleAppear(); return richTextInstantPage(from: $0.editor.canvas.outgoingBlocks(), media: [:]) } }

    @available(macOS 12, *)
    func save(_ draft: Draft, over message: Message) {
        let session = editor ?? EditorSession(context: context, initialDocument: nil, initialDraft: draft, chat: chat.chatInteraction, editing: EngineMessage(message), isPasted: true)
        context.hasPremium = true
        session.handleAppear()
        session.editor.setOutgoingBlocks(draft.blocks)
        let (snapshot, mode) = session.prepareDraft()
        session.commitSend(snapshotId: snapshot, mode: mode)
    }

    func putDraftOfAnotherDevice(_ text: String) {
        let draft = SynchronizeableChatInputState(replySubject: nil, content: .textEntities(text: text, entities: []), timestamp: Int32(Date().timeIntervalSince1970) + 5, textSelection: nil, messageEffectId: nil, suggestedPost: nil)
        write { _internal_updateChatInputState(transaction: $0, peerId: anna.id, threadId: nil, inputState: draft, clearedAt: nil) }
        XCTAssertEqual(savedText(in: anna), text)
    }

    func kept(_ id: Int32) -> ChatEditState? {
        let edits = RefusedEdits(), account = context.peerId
        edits.restore(account, from: context.account.postbox)
        settle()
        return edits.refused(MessageId(peerId: anna.id, namespace: id == 64 ? Namespaces.Message.ScheduledCloud : Namespaces.Message.Cloud, id: id), account: account)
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
        let environment = AlertsLoomScreens.environment, toast = LoomToast.presentProvider, ask = LoomAsk.presentProvider
        AlertsLoomScreens.environment = { _ in requests.alerts += 1; return nil }
        LoomToast.presentProvider = { _, _ in requests.toasts += 1; return nil }
        addTeardownBlock {
            chat.settle()
            OfflineRequests.received = nil
            (AlertsLoomScreens.environment, LoomToast.presentProvider, LoomAsk.presentProvider) = (environment, toast, ask)
            for id in 1 ... 63 { RefusedEdits.shared.take(MessageId(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: Int32(id)), account: chat.context.peerId) }
        }
        for peer in [anna, boris] {
            chat.seed([peer], (1 ... 60).map { chat.outgoing($0, "message \($0)", to: peer) })
        }
        chat.open(anna)
        return (chat, requests)
    }

    @available(macOS 12, *)
    private func openArticle(_ page: InstantPage) throws -> (OpenChat, EditRequests) {
        let (chat, requests) = try openEditing()
        ChatLoomScreens.register()
        chat.context.hasPremium = true
        chat.add([chat.outgoing(61, "", [RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)])])
        chat.settle()
        return (chat, requests)
    }

    @available(macOS 12, *)
    func testAnUntouchedArticleIsNotSent() throws {
        let page = article("Only the first part is loaded", isComplete: false), (chat, requests) = try openArticle(page)
        chat.begin(61)
        XCTAssertNotNil(chat.editor)
        chat.save(richTextOutgoing(from: page), over: try chat.shownMessage(61))
        XCTAssertTrue(chat.reach { chat.editor == nil })
        chat.untilNothingIsPending()
        XCTAssertTrue(requests.held.with { $0.isEmpty })
        XCTAssertEqual(requests.notices, 0)
    }

    @available(macOS 12, *)
    func testTheArticleOfAGoneMessageBecomesTheDraft() throws {
        let (chat, requests) = try openArticle(article("Sent")), typed = article("Typed"), draft = article("A draft")
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in reply(LoomAsk.answer(button: "ok", checked: false)) }
        chat.submit(56, "typed", to: requests)
        chat.begin(56)
        chat.refuse(requests)
        chat.chat.chatInteraction.deleteMessages([try chat.shownMessage(56).id], nil)
        XCTAssertTrue(chat.reach { !chat.ids.contains(56) })
        chat.settle()
        XCTAssertEqual(chat.text, "")
        for (number, gone, text, page, left, notices) in [
            (58, "before the save", "", nil, typed.blocks, 2),
            (59, "before the answer", "a draft", nil, typed.blocks + [.paragraph(.plain("a draft"))], 3),
            (60, "under the returned article", "", nil, typed.blocks, 5),
            (61, "under the article", "", draft, typed.blocks + draft.blocks, 6),
            (57, "by hand", "", nil, nil, 6),
        ] as [(Int32, String, String, InstantPage?, [InstantPageBlock]?, Int)] {
            let message = try chat.shownMessage(number)
            chat.write(text)
            chat.chat.chatInteraction.setRichTextDraft(page)
            if gone == "before the save" { chat.delete(anna, [number]) }
            if page == nil {
                chat.save(richTextOutgoing(from: typed), over: message)
                XCTAssertTrue(gone == "before the save" || chat.reach { requests.held.with { $0.count } == 1 }, gone)
                if gone == "before the answer" { chat.delete(anna, [number]) }
                if gone == "by hand" { chat.chat.chatInteraction.deleteMessages([message.id], nil) }
                XCTAssertTrue(gone.hasPrefix("under") || chat.reach { !chat.ids.contains(number) }, gone)
                requests.answer("MESSAGE_ID_INVALID")
            } else {
                chat.begin(number)
                chat.editor?.handleAppear()
                chat.editor?.editor.setOutgoingBlocks(richTextOutgoing(from: typed).blocks)
            }
            if gone.hasPrefix("under") {
                XCTAssertTrue(chat.reach { chat.editor != nil }, gone)
                chat.settle()
                chat.delete(anna, [number])
            }
            XCTAssertTrue(chat.reach { (left == nil || chat.chat.chatInteraction.holdsSending()) && chat.chat.chatInteraction.richTextDraft?.blocks == left }, gone)
            chat.settle()
            XCTAssertNil(chat.editor, gone)
            XCTAssertEqual(chat.text, "", gone)
            XCTAssertEqual(requests.notices, notices, gone)
            XCTAssertEqual(chat.chat.chatInteraction.richTextDraft?.blocks, left, gone)
        }
    }

    @available(macOS 12, *)
    func testAGoneMessageUnderAPastedArticleLeavesEveryTextOnce() throws {
        let (chat, requests) = try openArticle(article("Sent")), interaction = chat.chat.chatInteraction
        let title = InstantPageBlock.heading(text: .plain("Title"), level: 1), page = InstantPage(blocks: [.paragraph(.plain(" words")), title], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let changed = "a new text words", phone = "from the phone"
        let cases: [(number: Int32, first: String, piece: String, left: [String])] = [
            (60, "chat", "article", [changed, phone, "a draft"]), (59, "editor", "article", [changed, phone, "a draft"]),
            (58, "chat", " words", [changed, phone, "a draft"]), (57, "editor", " words", [changed, phone, "a draft"]),
            (56, "chat", "", [phone, "a new text", "a draft"]), (55, "editor", "", [phone, "a new text", "a draft"]),
            (54, "chat", "over", [" words", phone, "a new text", "a draft"]), (53, "editor", "over", [" words", phone, "a new text", "a draft"]),
            (52, "chat", "closed", [phone, changed, "a draft"]), (51, "editor", "beside", [changed, phone, "a draft"]),
        ]
        for (number, _, piece, _) in cases where !piece.isEmpty { chat.submit(number, "an earlier text", to: requests) }
        var earlier = requests.held.swap([])
        let second = OpenChat(chat.context)
        second.open(anna)
        for (number, first, piece, left) in cases {
            chat.type("a draft", in: anna)
            let message = try chat.shownMessage(number), edited = piece == "beside" ? 50 : number, isPasted = edited == number && piece != "over"
            chat.begin(edited)
            chat.write("a new text")
            showRichTextEditor(chatInteraction: interaction, editing: isPasted ? nil : EngineMessage(message), seed: isPasted ? .seeding(piece == "article" ? richTextDocument(from: page) : richTextDocument(text: piece.isEmpty ? "" : " words", entities: [])) : .empty)
            if first == "editor" {
                interaction.cancelEditing(true)
                chat.begin(edited)
                chat.write("a new text")
            }
            chat.settle()
            chat.editor?.handleAppear()
            if piece.isEmpty { chat.editor?.editor.setOutgoingBlocks([]) }
            if !isPasted { chat.editor?.editor.setOutgoingBlocks((piece == "over" ? richTextOutgoing(from: page) : words(changed)).blocks) }
            var heard: [Bool] = []
            let leave = interaction.leaveGoneArticle
            interaction.leaveGoneArticle = {
                heard.append(chat.editor != nil)
                leave?($0)
                if piece == "closed" { chat.editor?.cancel(discard: false) }
            }
            chat.putDraftOfAnotherDevice("from the phone")
            chat.delete(anna, [number])
            XCTAssertTrue(chat.reach { chat.editor == nil && chat.edited == (edited == number ? nil : "a new text") }, "\(number)")
            if !piece.isEmpty { requests.refuse(earlier.removeFirst(), "MESSAGE_ID_INVALID") }
            chat.settle()
            let isRich = piece == "article" || piece == "over", text = isRich ? "" : left.joined(separator: "\n")
            XCTAssertEqual(heard, first == "chat" ? [true] : piece.isEmpty ? [false] : [], "\(number)")
            XCTAssertEqual(interaction.richTextDraft?.blocks, isRich ? [.paragraph(.plain(left[0])), title] + left.dropFirst().map { .paragraph(.plain($0)) } : nil, "\(number)")
            XCTAssertEqual(chat.text, text, "\(number)")
            XCTAssertEqual(second.text, text, "\(number)")
            XCTAssertEqual(chat.savedText(in: anna), text, "\(number)")
            XCTAssertEqual(requests.notices, 61 - Int(number), "\(number)")
            XCTAssertNil(RefusedEdits.shared.refused(message.id, account: chat.context.peerId), "\(number)")
            interaction.setRichTextDraft(nil)
        }
    }

    @available(macOS 12, *)
    func testAReturnedArticleLeavesANewerChangeOfAnotherWindow() throws {
        let sent = article("Sent"), (chat, requests) = try openArticle(sent), second = OpenChat(chat.context), message = try chat.shownMessage(61)
        second.open(anna)
        chat.save(richTextOutgoing(from: article("Refused")), over: message)
        for way in ["discard", "save", "from outside"] {
            XCTAssertTrue(chat.reach { requests.held.with { $0.count } == 1 }, way)
            chat.refuse(requests)
            XCTAssertTrue(chat.reach { chat.shownArticle != nil }, way)
            second.save(richTextOutgoing(from: article("Newer \(way)")), over: message)
            if way == "from outside" {
                chat.editor?.editor.setOutgoingBlocks(richTextOutgoing(from: article("Typed on")).blocks)
                LoomModals.closeAll(in: chat.window)
                XCTAssertTrue(chat.reach { requests.held.with { $0.count } == 1 && RefusedEdits.shared.refused(message.id, account: chat.context.peerId) != nil && chat.kept(61)?.article == article("Newer \(way)") })
                second.close()
                chat.refuse(requests)
                XCTAssertTrue(chat.reach { chat.shownArticle == article("Newer \(way)") })
                chat.save(richTextOutgoing(from: article("Newer \(way)")), over: message)
                XCTAssertTrue(chat.reach { chat.shownArticle == article("Typed on") })
            }
            if way == "save" { chat.save(richTextOutgoing(from: sent), over: message) } else { chat.editor?.cancel(discard: true) }
            XCTAssertEqual(chat.kept(61)?.article, article("Newer \(way)"), way)
        }
    }

    @available(macOS 12, *)
    func testAReturnedArticleStaysUntilItsDeletionIsConfirmed() throws {
        let typed = article("Typed"), (chat, requests) = try openArticle(article("Sent"))
        chat.save(richTextOutgoing(from: typed), over: try chat.shownMessage(61))
        XCTAssertTrue(chat.reach { requests.held.with { $0.count } == 1 })
        chat.refuse(requests)
        XCTAssertTrue(chat.reach { chat.shownArticle == typed })
        for button in ["cancel", "ok"] {
            var questions = 0
            LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in questions += 1; reply(LoomAsk.answer(button: button, checked: false)) }
            chat.editor?.editor.setOutgoingBlocks([])
            XCTAssertEqual(chat.editor?.prepareDraft().1, "delete", button)
            chat.editor?.deleteMessage()
            XCTAssertTrue(chat.reach { questions > 0 && (button == "cancel" || chat.editor == nil) }, button)
            XCTAssertEqual(chat.kept(61)?.article, button == "cancel" ? typed : nil, button)
        }
        XCTAssertNil(chat.chat.chatInteraction.richTextDraft)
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
        chat.write { $0.deleteMessages([MessageId(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 60)], forEachMedia: nil) }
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
        _ = chat.context.account.postbox.transaction { _ in gate.wait() }.start()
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

    func testAnEditRefusedAfterAnotherIsComparedWithTheSentText() throws {
        let (chat, requests) = try submitAnEdit()
        XCTAssertTrue(chat.reach { (try? chat.shownMessage(60).text) == "typed for ten minutes" })
        chat.chat.chatInteraction.beginEditingMessage(try chat.shownMessage(60))
        for (text, count) in [("typed again", 2), ("typed for ten minutes", 1)] {
            chat.write(text)
            chat.chat.chatInteraction.sendMessage(false, nil, nil)
            XCTAssertTrue(chat.reach { requests.held.with { $0.count } == count }, text)
            chat.refuse(requests)
        }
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

    @available(macOS 12, *)
    func testOnlyWhatChangedInTheArticleEditorIsSentShownAndKept() throws {
        let (chat, requests) = try openEditing(), text = RichText.concat([.plain("some "), .bold(.plain("words"))])
        let title = article("Title")
        let rows = [RichText.plain("Title"), text].map { InstantPageTableRow(cells: [InstantPageTableCell(text: $0, header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)]) }, button = InstantPageButton(text: .plain("Open"), action: .url("https://example.org"), color: nil)
        let several = InstantPage(blocks: [
            .heading(text: text, level: 2), .paragraph(text), .image(id: photo.imageId, caption: InstantPageCaption(text: text, credit: .empty), url: nil, webpageId: nil, spoiler: false),
            .preformatted(text: .plain("let x = 1"), language: "swift"), .pullQuote(text: .italic(.plain("words")), caption: .empty), .blockQuote(blocks: [.paragraph(text)], caption: .empty, collapsed: true),
            .list(items: [.text(text, nil, nil), .text(text, nil, nil)], ordered: true), .list(items: [.text(text, nil, true)], ordered: false),
            .table(title: .empty, rows: rows, bordered: true, striped: false, compact: false), .buttonRow(alignment: .justify, buttons: [button]),
        ], media: [photo.imageId: EngineMedia(photo)], isComplete: true, rtl: false, url: "", views: nil)
        func page(_ blocks: [RichTextOutgoingBlock]?) -> InstantPage? { blocks.flatMap { richTextInstantPage(from: $0, media: richTextOutgoing(from: several).media) } }
        let typed = words("typed for ten minutes", [.init(range: 0 ..< 5, type: .Bold)]), sent = [MessageTextEntity(range: 0 ..< 7, type: .Italic)]
        ChatLoomScreens.register()
        chat.add([chat.outgoing(61, "", [RichTextMessageAttribute(instantPage: several, fullInstantPage: nil)]), chat.outgoing(62, "Title", [RichTextMessageAttribute(instantPage: title, fullInstantPage: nil)]),
                  chat.outgoing(60, "message 60", [TextEntitiesMessageAttribute(entities: sent)]), chat.outgoing(63, "a link", [], [link]), chat.outgoing(64, "a link", [], [link], in: Namespaces.Message.ScheduledCloud)])
        chat.begin(60)
        for (row, (number, draft, isSent, text, isRefused)) in ([
            (60, words("message 60", sent), false, nil, false), (61, richTextOutgoing(from: several), false, nil, false), (62, richTextOutgoing(from: title), false, nil, false),
            (60, typed, true, "typed for ten minutes", false), (60, typed, false, "typed for ten minutes", false), (60, words("message 60", sent), true, nil, false),
            (60, typed, true, "typed for ten minutes", true), (60, richTextOutgoing(from: several), true, "", true), (60, typed, true, "typed for ten minutes", false),
            (60, richTextOutgoing(from: several), true, "", true), (60, typed, true, "typed for ten minutes", true),
            (62, words("Title"), true, "Title", true), (62, words("Title"), true, "Title", true), (62, richTextOutgoing(from: title), false, nil, false),
            (64, richTextOutgoing(from: several), true, nil, false), (63, richTextOutgoing(from: several), false, "", true),
        ] as [(Int32, Draft, Bool, String?, Bool)]).enumerated() {
            let id = MessageId(peerId: anna.id, namespace: number == 64 ? Namespaces.Message.ScheduledCloud : Namespaces.Message.Cloud, id: number), stored = try XCTUnwrap(chat.write { $0.getMessage(id) })
            let message = number == 64 ? stored : try chat.shownMessage(number), before = requests.held.with { $0.count }, article = text == "" ? several : nil, isWaiting = text != nil && (isSent || !isRefused)
            chat.save(draft, over: message)
            let edit = chat.kept(number), shown = number == 64 ? stored : try chat.shownMessage(number)
            XCTAssertNil(chat.edited, "\(row)")
            XCTAssertEqual(requests.held.with { $0.count } - before, isSent ? 1 : 0, "\(row)")
            XCTAssertTrue(!isSent || requests.held.with { $0.last.map { $0.payload[4] & 8 == 0 } } == (article != nil || number == 64), "\(row)")
            XCTAssertTrue(!isWaiting || article == nil || shown.textEntities == nil, "\(row)")
            XCTAssertEqual(edit?.inputState.inputText, text, "\(row)")
            XCTAssertEqual(edit?.article, article, "\(row)")
            XCTAssertEqual(shown.text, isWaiting ? text : stored.text, "\(row)")
            XCTAssertEqual(shown.richText?.instantPage, isWaiting ? article : stored.richText?.instantPage, "\(row)")
            guard isRefused else { continue }
            if isSent { chat.refuse(requests) }
            chat.settle()
            XCTAssertEqual(chat.edited, number == 60 && article == nil ? text : nil, "\(row)")
            XCTAssertEqual(page(chat.editor?.editor.canvas.outgoingBlocks()), chat.edited == nil ? page(draft.blocks) : nil, "\(row)")
            if number == 60, row > 9 { chat.chat.chatInteraction.cancelEditing(true) }
        }
        XCTAssertEqual(requests.alerts, 7)
        XCTAssertEqual(requests.toasts, 0)
        chat.editor?.editor.setOutgoingBlocks(richTextOutgoing(from: title).blocks)
        LoomModals.closeAll(in: chat.window)
        XCTAssertTrue(chat.reach { chat.kept(63)?.article == title })
        chat.close()
        chat.open(anna)
        XCTAssertTrue(chat.reach { chat.shownArticle == title })
        chat.editor?.cancel(discard: true)
        XCTAssertNil(chat.kept(63))
        XCTAssertNil(chat.editor)
    }

    func testRefusedEditStaysOutOfAHiddenChat() throws {
        let (chat, requests) = try submitAnEdit()
        chat.chat.chatInteraction.hiddenChatsFloor = 1
        chat.refuse(requests)
        XCTAssertEqual(requests.toasts, 1)
        XCTAssertNil(chat.edited)
    }

    private func openLink() throws -> (OpenChat, EditRequests) {
        let (chat, requests) = try openEditing()
        chat.add([chat.outgoing(61, "https://example.org/rig", [WebpagePreviewMessageAttribute(leadingPreview: true, forceLargeMedia: nil, isManuallyAdded: false, isSafe: true), InvertMediaMessageAttribute()], [link])])
        chat.begin(61)
        return (chat, requests)
    }

    @available(macOS 12, *)
    func testAnEditMovesItsLinkPreviewBelowTheText() throws {
        for (isAbove, isPasted) in [(true, false), (false, false), (true, true), (false, true)] {
            let (chat, requests) = try openLink()
            XCTAssertTrue(chat.reach { chat.state.urlPreview != nil })
            chat.chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedLinkBelowMessage(!isAbove).withUpdatedLargeMedia(true) } }
            if isPasted { chat.save(words("https://example.org/rig"), over: try chat.shownMessage(61)) } else { chat.chat.chatInteraction.sendMessage(false, nil, nil) }
            XCTAssertTrue(chat.reach { requests.held.with { $0.first?.payload[6] } == (isAbove ? 1 : 0) }, "\(isAbove) \(isPasted)")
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
        let (chat, requests) = try openLink(), account = chat.context.peerId, interaction = chat.chat.chatInteraction
        func restored() -> ChatInterfaceState? {
            let edits = RefusedEdits()
            edits.restore(account, from: chat.context.account.postbox)
            XCTAssertTrue(chat.reach { edits.next(in: interaction.editPlace, over: .init()) != nil })
            return edits.take(MessageId(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 61), account: account)?.reopened(in: .init())
        }
        for peer in [boris, anna] { chat.close(); chat.open(peer) }
        XCTAssertTrue(chat.reach { chat.state.urlPreview != nil })
        for below in [true, false] {
            interaction.update { $0.updatedInterfaceState { $0.withUpdatedLinkBelowMessage(below).withUpdatedLargeMedia(below ? nil : true) } }
            ChatUnfinishedEdits.store()
            let draft = try XCTUnwrap(restored()?.editState)
            XCTAssertEqual(draft.linkBelowMessage, below)
            XCTAssertEqual(draft.largeMedia, below ? nil : true)
        }
        interaction.update { $0.updatedInterfaceState { $0.withUpdatedLargeMedia(nil).withUpdatedInputState(.init(inputText: "read https://example.org/rig")) } }
        chat.chat.chatInteraction.sendMessage(false, nil, nil)
        XCTAssertTrue(chat.reach { requests.held.with { $0.first?.payload[6] } == 1 })
        XCTAssertEqual(restored()?.effectiveLinkBelowMessage, false)
    }

    func testAnEditShowsNoPageOfARemovedLink() throws {
        let old = "https://example.org/old", page = TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 5), content: .Loaded(.init(url: old, displayUrl: old, hash: 0, type: nil, websiteName: nil, title: "Old", text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: nil)))
        for link in [old, "https://example.org/new", nil] {
            let (chat, requests) = try openEditing(), interaction = chat.chat.chatInteraction
            chat.add([chat.outgoing(61, "read docs", [TextEntitiesMessageAttribute(entities: [.init(range: 5 ..< 9, type: .TextUrl(url: old))])], [page])])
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
