import ChatHistoryModel
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomUI
import NetworkPrimitives
import RichTextEditorViews
import SwiftSignalKit
@_spi(Testing) @testable import TelegramCore
import TelegramEngineBackend
import XCTest
@testable import ChatUI

private let anna = makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(20)), accessHash: .personal(5), firstName: "Anna")
private let boris = makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(21)), accessHash: .personal(5), firstName: "Boris")
private let link = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: Namespaces.Media.CloudWebpage, id: 5), content: .Pending(0, "https://example.org/rig"))
private func loadedPage(_ url: String, id: Int64 = 6) -> TelegramMediaWebpage {
    TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: Namespaces.Media.CloudWebpage, id: id), content: .Loaded(.init(url: url, displayUrl: url, hash: 0, type: nil, websiteName: nil, title: "Page", text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: nil)))
}
private typealias Draft = (blocks: [RichTextOutgoingBlock], media: [String: EngineMedia])

private func article(_ title: String, isComplete: Bool = true) -> InstantPage { InstantPage(blocks: [.heading(text: .plain(title), level: 1)], media: [:], isComplete: isComplete, rtl: false, url: "", views: nil) }

private func words(_ text: String, _ entities: [MessageTextEntity] = []) -> Draft { (outgoingBlocks(fromSelection: richTextDocument(text: text, entities: entities).blocks), [:]) }

private func picture(_ id: Int64) -> TelegramMediaImage {
    TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: id), representations: [.init(dimensions: PixelDimensions(width: 90, height: 90), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)],
                       immediateThumbnailData: nil, reference: .cloud(imageId: id, accessHash: id, fileReference: Data([UInt8(id)])), partialReference: nil, flags: [])
}
private let photo = picture(7)

private final class EditRequests {
    let held = Atomic<[NetworkEngineRequest]>(value: [])
    var alerts = 0, toasts = 0
    var notices: Int { alerts + toasts }

    private let info = NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0)

    func answer(_ error: String) { held.swap([]).forEach { refuse($0, error) } }

    func confirm(_ question: Value, _ reply: (Value) -> Void) {
        if case let .record(spec) = question, spec["single"] == true { alerts += 1 } else { reply(LoomAsk.answer(button: "ok", checked: false)) }
    }

    func refuse(_ request: NetworkEngineRequest, _ error: String = "MESSAGE_EDIT_TIME_EXPIRED") {
        request.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: error), info: info)))
    }

    func accept() throws {
        for request in held.swap([]) { request.completed(.success(.init(result: try XCTUnwrap(request.parse(Data([0x7E, 0xAF, 0x17, 0xE3]))), info: info))) }
    }
}

private extension OpenChat {
    var edited: String? { state.interfaceState.editState?.inputState.inputText }

    func reopen(_ peer: EngineRawPeer = anna) {
        close()
        open(peer)
    }

    func outgoing(_ id: Int32, _ text: String, _ attributes: [EngineMessage.Attribute] = [], _ media: [EngineRawMedia] = [], to peer: EngineRawPeer = anna, in namespace: Int32 = Namespaces.Message.Cloud, tags: EngineMessage.Tags = []) -> EngineTestStoreMessage {
        EngineTestStoreMessage(id: EngineMessage.Id(peerId: peer.id, namespace: namespace, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1_790_000_000 + id * 60, flags: [], tags: tags,
                     globalTags: [], localTags: [], forwardInfo: nil, authorId: context.peerId, text: text, attributes: attributes, media: media)
    }

    func begin(_ id: Int32, writing text: String? = nil) {
        chat.chatInteraction.beginEditingMessage(write { $0.getMessage(EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: id)) })
        if let text { write(text) }
    }

    func write(_ text: String) { chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(.init(inputText: text)) } } }

    func submit(_ id: Int32, _ text: String, to requests: EditRequests) {
        let sent = requests.held.with { $0.count }
        begin(id, writing: text)
        chat.chatInteraction.sendMessage(false, nil, nil)
        XCTAssertNil(edited)
        XCTAssertTrue(reach { requests.held.with { $0.count } == sent + 1 })
    }

    func refuse(_ requests: EditRequests, _ held: NetworkEngineRequest? = nil, _ error: String = "MESSAGE_EDIT_TIME_EXPIRED") {
        let before = requests.notices
        if let held { requests.refuse(held, error) } else { requests.answer(error) }
        XCTAssertTrue(reach { requests.notices == before + 1 })
    }

    func refuseWithToast(_ requests: EditRequests) {
        refuse(requests)
        XCTAssertEqual(requests.toasts, 1)
        XCTAssertNil(edited)
    }

    @available(macOS 12, *)
    var editor: EditorSession? { LoomModals.controllers(in: window).lazy.compactMap { ($0 as? LoomScreenModal)?.screen.hostObject("page") }.last }

    @available(macOS 12, *)
    var shownArticle: InstantPage? { editor.flatMap { $0.handleAppear(); return richTextInstantPage(from: $0.editor.canvas.outgoingBlocks(), media: [:]) } }

    @available(macOS 12, *)
    func save(_ draft: Draft?, over message: EngineRawMessage, premium: Bool = true, mode expected: String? = nil,
              expecting requests: EditRequests? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let session = editor ?? EditorSession(context: context, initialDocument: nil, initialDraft: draft, chat: chat.chatInteraction, editing: EngineMessage(message), isPasted: true)
        context.hasPremium = premium
        session.handleAppear()
        if let draft { session.setDraft(draft) }
        let (snapshot, mode) = session.prepareSend(silent: false, schedule: nil)
        if let expected { XCTAssertEqual(mode, expected, file: file, line: line) }
        session.commitSend(snapshotId: snapshot, mode: mode == "needsPremium" ? "stripFormatting" : mode)
        if let requests { XCTAssertTrue(reach { requests.held.with { $0.count } == 1 }, file: file, line: line) }
    }

    @available(macOS 12, *)
    func retry(_ requests: EditRequests, over id: Int32, manually: Bool = false, requestIndex: Int = 0) throws {
        let first = try XCTUnwrap(requests.held.with { $0.dropFirst(requestIndex).first?.payload })
        refuse(requests)
        if manually { begin(id) }
        XCTAssertTrue(reach { editor != nil && ids.contains(id) })
        save(nil, over: try shownMessage(id), expecting: requests)
        XCTAssertEqual(requests.held.with { $0.first?.payload }, first)
    }

    func sendField(to requests: EditRequests, count: Int = 1, file: StaticString = #filePath, line: UInt = #line) {
        chat.chatInteraction.sendMessage(false, nil, nil)
        XCTAssertTrue(reach { requests.held.with { $0.count == count } }, file: file, line: line)
    }

    func retryField(_ requests: EditRequests, check: () -> Void) throws {
        let sent = try XCTUnwrap(requests.held.with { $0.last?.payload })
        refuse(requests)
        check()
        sendField(to: requests)
        XCTAssertEqual(requests.held.with { $0.first?.payload }, sent)
    }

    func accept(_ requests: EditRequests, closing: Bool = false) throws {
        try requests.accept()
        untilNothingIsPending()
        if closing { close() }
    }

    func restoredEdits() -> RefusedEdits {
        let edits = RefusedEdits(), account = context.peerId
        var updates = 0
        let watch = edits.changes.start(next: { _ in updates += 1 })
        edits.restore(account, from: context.engine.loomWriteRestoredEdits)
        settle()
        XCTAssertTrue(reach { updates > 1 })
        watch.dispose()
        return edits
    }

    func kept(_ id: Int32, namespace: Int32 = Namespaces.Message.Cloud) -> ChatEditState? {
        restoredEdits().refused(EngineMessage.Id(peerId: anna.id, namespace: namespace, id: id), account: context.peerId)
    }

    func untilNothingIsPending() {
        var isEmpty = false
        let watch = (context.account.pendingUpdateMessageManager.updatingMessageMedia |> deliverOnMainQueue).start(next: { isEmpty = $0.isEmpty })
        XCTAssertTrue(reach { isEmpty })
        watch.dispose(); settle()
    }
}

extension ChatHistoryMediaModeTests {
    private func openEditing(_ articles: InstantPage...) throws -> (OpenChat, EditRequests) {
        let requests = EditRequests(), chat = try makeChat()
        ChatLoomScreens.register()
        OfflineRequests.received = { request in
            if String(describing: request.metadata).contains("editMessage") { _ = requests.held.modify { $0 + [request] } }
        }
        let environment = AlertsLoomScreens.environment, toast = LoomToast.presentProvider, ask = LoomAsk.presentProvider
        AlertsLoomScreens.environment = { _ in requests.alerts += 1; return nil }
        LoomToast.presentProvider = { _, _ in requests.toasts += 1; return nil }
        addTeardownBlock {
            if chat.presented != nil { chat.settle() }
            OfflineRequests.received = nil
            (AlertsLoomScreens.environment, LoomToast.presentProvider, LoomAsk.presentProvider) = (environment, toast, ask)
            for id in 1 ... 65 { RefusedEdits.shared.take(EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: Int32(id)), account: chat.context.peerId) }
        }
        for peer in [anna, boris] {
            chat.seed([peer], (1 ... 60).map { chat.outgoing($0, "message \($0)", to: peer) })
        }
        chat.open(anna)
        if !articles.isEmpty {
            chat.add(articles.enumerated().map { chat.outgoing(61 + Int32($0.offset), "", [RichTextMessageAttribute(instantPage: $0.element, fullInstantPage: nil)]) })
            chat.settle()
        }
        return (chat, requests)
    }

    func testAnUntouchedArticleIsNotSent() throws {
        guard #available(macOS 12, *) else { throw XCTSkip("The article editor requires macOS 12") }
        let (chat, requests) = try openEditing(article("Only the first part is loaded", isComplete: false), article("Heading"))
        for id: Int32 in [61, 62] {
            for premium in [true, false] {
                chat.context.hasPremium = premium
                chat.begin(id)
                XCTAssertEqual(chat.shownArticle?.blocks, try XCTUnwrap(chat.shownMessage(id).richText).instantPage.blocks)
                chat.save(nil, over: try chat.shownMessage(id), premium: premium, mode: "ignore")
                XCTAssertTrue(chat.reach { chat.editor == nil })
                XCTAssertFalse(chat.reach(within: 0.5) { requests.held.with { !$0.isEmpty } })
                XCTAssertEqual(requests.notices, 0)
                XCTAssertNil(chat.kept(id))
            }
        }
        chat.untilNothingIsPending()
        XCTAssertTrue(requests.held.with { $0.isEmpty })
        chat.begin(61)
        chat.save(words("Replacement"), over: try chat.shownMessage(61))
        XCTAssertNotNil(chat.editor)
        XCTAssertEqual(requests.toasts, 1)
        chat.editor?.cancel(discard: true)
        chat.context.hasPremium = false
        chat.begin(62)
        let changed = richTextOutgoing(from: article("Updated"))
        chat.save(changed, over: try chat.shownMessage(62), premium: false, mode: "needsPremium", expecting: requests)
        XCTAssertEqual(chat.kept(62)?.inputState.inputText, "Updated")
        XCTAssertNil(chat.kept(62)?.article)
        try chat.accept(requests)
    }

    func testTwoWindowsCanContinueAnEditTogetherOrSeparately() throws {
        let (chat, _) = try openEditing(), second = OpenChat(chat.context)
        let message = try chat.shownMessage(60)
        func checkStored(_ expected: String...) {
            ChatUnfinishedEdits.store()
            ChatUnfinishedEdits.store()
            let edits = chat.restoredEdits()
            for text in expected {
                XCTAssertEqual(edits.take(message.id, account: chat.context.peerId)?.edit.inputState.inputText, text)
            }
            XCTAssertNil(edits.take(message.id, account: chat.context.peerId))
        }
        for (leaving, staying) in [(chat, second), (second, chat)] {
            chat.begin(60, writing: "In both windows")
            second.open(anna)
            XCTAssertEqual(second.edited, "In both windows")
            let input = try XCTUnwrap(second.state.interfaceState.editState?.inputState)
            second.chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(input.withUpdatedRange(0 ..< 2)) } }
            XCTAssertEqual(second.state.interfaceState.editState?.inputState.selectionRange, 0 ..< 2)
            checkStored("In both windows")
            leaving.close()
            staying.write("Only here")
            staying.chat.chatInteraction.cancelEditing(true)
            staying.close()
            chat.open(anna)
            XCTAssertNil(chat.edited)
            checkStored()
        }
        chat.begin(60)
        second.open(anna)
        chat.write("First")
        second.write("Second")
        checkStored("Second", "First")
        second.chat.chatInteraction.cancelEditing(true)
        checkStored("First")
        chat.chat.chatInteraction.cancelEditing(true)
        checkStored()
        let loadCard = { second.chat.chatInteraction.update { $0.updatedUrlPreview(("example.com", loadedPage("example.com"))) } }, cancel = { chat.chat.chatInteraction.cancelEditing(true) }
        let moveCaret = { chat.chat.chatInteraction.update { state in state.updatedInterfaceState { $0.withUpdatedInputState(state.effectiveInput.withUpdatedRange(0 ..< 2)) } } }
        let start = { chat.begin(60, writing: "example.com") }, retype = { chat.write("No link"); chat.write("example.com") }, change = { chat.write("example.com/new") }
        for steps in [[cancel, loadCard], [loadCard, cancel], [loadCard, moveCaret, cancel], [loadCard, retype, cancel], [cancel, start, loadCard, change, cancel]] {
            start()
            second.reopen()
            steps.forEach { $0() }
            XCTAssertEqual(second.edited, "example.com")
            checkStored()
        }
        second.close()
    }

    func testAnArticleSavedFromHistoryOrPinsSurvivesAnUnfinishedEditInAnotherWindow() throws {
        guard #available(macOS 12, *) else { throw XCTSkip("The article editor requires macOS 12") }
        let (chat, requests) = try openEditing(), second = OpenChat(chat.context), typed = article("Typed")
        for (id, mode, premium, typedFirst) in [(Int32(61), ChatMode.history, true, false), (62, .pinned, true, false), (63, .history, false, false), (65, .history, true, true)] {
            chat.add([chat.outgoing(id, "Sent", tags: .pinned)])
            chat.begin(id)
            second.open(anna, mode: mode)
            let message = try second.shownMessage(id)
            if typedFirst { chat.write("Still typing") }
            second.begin(id, writing: "")
            showRichTextEditor(chatInteraction: second.chat.chatInteraction, seed: .seeding(richTextDocument(from: typed)))
            XCTAssertTrue(second.reach { second.shownArticle == typed })
            second.save(nil, over: message, premium: premium, expecting: requests)
            let sent = try XCTUnwrap(chat.kept(id))
            XCTAssertEqual(sent.article, premium ? typed : nil)
            XCTAssertEqual(sent.inputState.inputText, premium ? "" : "Typed")
            if !typedFirst { chat.write("Still typing") }
            XCTAssertEqual(chat.edited, "Still typing")
            ChatUnfinishedEdits.store()
            let restored = chat.restoredEdits()
            let pending = try XCTUnwrap(restored.take(message.id, account: chat.context.peerId))
            XCTAssertEqual(pending.edit, sent)
            let unfinished = try XCTUnwrap(restored.take(message.id, account: chat.context.peerId))
            XCTAssertEqual(unfinished.edit.inputState.inputText, "Still typing")
            restored.forget(unfinished, in: chat.context.engine)
            XCTAssertEqual(chat.kept(id), sent)
            restored.putBack(unfinished, as: unfinished.edit, in: chat.context.engine)
            second.close()
            if typedFirst {
                chat.refuse(requests)
                XCTAssertNil(chat.editor)
                chat.begin(id)
                XCTAssertTrue(chat.reach { chat.shownArticle == typed })
                chat.save(nil, over: message, expecting: requests)
                XCTAssertEqual(chat.edited, "Still typing")
            }
            try chat.accept(requests)
            XCTAssertEqual(chat.kept(id)?.inputState.inputText, "Still typing")
            chat.reopen()
            XCTAssertEqual(chat.edited, "Still typing")
            chat.write("Changed after reopening")
            chat.chat.chatInteraction.cancelEditing(true)
            chat.reopen()
            XCTAssertNil(chat.edited)
            XCTAssertNil(chat.kept(id))
        }
    }

    func testRetryingAnArticleParagraphKeepsLiteralMarkdown() throws {
        guard #available(macOS 12, *) else { throw XCTSkip("The article editor requires macOS 12") }
        let (chat, requests) = try openEditing()
        chat.add([chat.outgoing(61, "x", [TextEntitiesMessageAttribute(entities: [.init(range: 0 ..< 1, type: .Pre(language: nil))])])])
        for (id, literal) in [(Int32(60), "**bold**"), (61, "```x```")] {
            chat.save(words(literal), over: try chat.shownMessage(id), expecting: requests)
            XCTAssertEqual(chat.kept(id)?.inputState.inputText, literal)
            try chat.retry(requests, over: id)
            XCTAssertTrue(chat.reach { (try? chat.shownMessage(id))?.text == literal })
            try chat.accept(requests)
        }
    }

    func testAnArticlePasteDoesNotFollowASecondEditOfTheSameMessage() throws {
        guard #available(macOS 12, *) else { throw XCTSkip("The article editor requires macOS 12") }
        let picture = InstantPageBlock.image(id: photo.imageId, caption: InstantPageCaption(text: .plain("Copied"), credit: .empty), url: nil, webpageId: nil, spoiler: true)
        for (blocks, text, caret, expected): ([InstantPageBlock], String, Int, [InstantPageBlock]) in [
            ([picture], "Second edit", 11, [.paragraph(.plain("Second edit")), picture]),
            ([.paragraph(.plain("A")), picture, .paragraph(.plain("B"))], "HelloWorld", 5, [.paragraph(.plain("HelloA")), picture, .paragraph(.plain("BWorld"))])
        ] {
            let page = InstantPage(blocks: blocks, media: [photo.imageId: EngineMedia(photo)], isComplete: true, rtl: false, url: "", views: nil)
            let (chat, requests) = try openEditing(page), interaction = chat.chat.chatInteraction
            let source = try chat.shownMessage(61)
            func paste() { showRichTextEditor(chatInteraction: interaction, seed: .refetching(source.id)) }
            chat.begin(60)
            paste()
            interaction.cancelEditing(true)
            chat.begin(60)
            interaction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(.init(inputText: text, selectionRange: caret ..< caret, attributes: [])) } }
            chat.settle()
            XCTAssertNil(chat.editor)
            paste()
            XCTAssertTrue(chat.reach { chat.editor != nil })
            XCTAssertEqual(chat.edited, text)
            chat.save(nil, over: try chat.shownMessage(60), expecting: requests)
            XCTAssertEqual(chat.kept(60)?.article?.blocks, expected)
            try chat.accept(requests, closing: true)
        }
    }

    func testAFieldEditKeepsItsMarkdownWhenTheMessageBecomesAnArticle() throws {
        let (chat, requests) = try openEditing(article("New")), message = try chat.shownMessage(61)
        let field = ChatEditState(message: message, state: .init(inputText: "**abc**"))
        let queue = RefusedEdits.shared, submission = queue.submit(field, in: chat.chat.chatInteraction.editPlace, over: .init())
        queue.keep(submission, in: chat.context.engine)
        let recovered = try XCTUnwrap(chat.kept(61))
        let restored = queue.submit(recovered, in: chat.chat.chatInteraction.editPlace, over: .init())
        XCTAssertNotNil(queue.refuse(restored))
        guard chat.reach({ chat.edited == "**abc**" }) else { return XCTFail("expected a field edit") }
        if #available(macOS 12, *) { XCTAssertNil(chat.editor) }
        chat.sendField(to: requests)
        XCTAssertTrue(chat.reach { (try? chat.shownMessage(61))?.text == "abc" })
        XCTAssertEqual(try chat.shownMessage(61).textEntities?.entities, [.init(range: 0 ..< 3, type: .Bold)])
        try requests.accept()
    }

    func testARefusedCodeBlockKeepsItsLanguageAndPrivacy() throws {
        guard #available(macOS 12, *) else { throw XCTSkip("The article editor requires macOS 12") }
        let (chat, requests) = try openEditing(article("Sent")), code = "let x = 1"
        let draft = words(code, [.init(range: 0 ..< code.utf16.count, type: .Pre(language: "swift"))])
        for retry in [false, true] {
            chat.save(retry ? nil : draft, over: try chat.shownMessage(61), expecting: requests)
            XCTAssertTrue(try XCTUnwrap(chat.kept(61)).inputState.hasExcludedAnalytics)
            chat.refuse(requests)
            XCTAssertTrue(chat.reach { chat.shownArticle == richTextInstantPage(from: draft.blocks, media: [:]) })
            XCTAssertTrue(try XCTUnwrap(chat.editor).analyticsContext.isExcluded)
        }
        chat.editor?.cancel(discard: true)
    }

    func testARefusedArticleOfAGoneMessageStaysAway() throws {
        guard #available(macOS 12, *) else { throw XCTSkip("The article editor requires macOS 12") }
        let (chat, requests) = try openEditing(article("Sent")), typed = article("Typed")
        LoomAsk.presentProvider = { _, spec, _, _, _, _, _, reply in requests.confirm(spec, reply) }
        for (number, gone, notices) in [(61, "before the answer", 1), (60, "by hand", 2), (59, "before it opens", 3), (58, "under its window", 4), (57, "before the next save", 6)] as [(Int32, String, Int)] {
            let message = try chat.shownMessage(number)
            chat.save(richTextOutgoing(from: typed), over: message, expecting: requests)
            if gone == "before it opens" { chat.write("a new message") }
            if notices > 2 { chat.refuse(requests) }
            XCTAssertEqual(chat.shownArticle, notices > 3 ? typed : nil, gone)
            if gone == "by hand" { chat.chat.chatInteraction.deleteMessages([message.id], nil) } else { chat.delete(anna, [number]) }
            XCTAssertTrue(chat.reach { !chat.ids.contains(number) }, gone)
            chat.settle()
            XCTAssertEqual(chat.shownArticle, notices > 3 ? typed : nil, gone)
            switch gone {
            case "before it opens":
                chat.write("")
                chat.reopen()
            case "under its window":
                LoomModals.closeAll(in: chat.window)
            case "before the next save":
                chat.save(richTextOutgoing(from: article("Typed on")), over: message)
            default:
                requests.answer("MESSAGE_ID_INVALID")
            }
            XCTAssertTrue(chat.reach { chat.editor == nil && requests.notices == notices }, gone)
            chat.settle()
            XCTAssertNil(chat.editor, gone)
            XCTAssertNil(chat.kept(number), gone)
            XCTAssertNil(RefusedEdits.shared.refused(message.id, account: chat.context.peerId), gone)
            XCTAssertNil(chat.chat.chatInteraction.richTextDraft, gone)
            XCTAssertEqual(chat.text, "", gone)
        }
    }

    func testAnArticleContinuedBeforeTheNextSubmissionSurvivesIt() throws {
        let (chat, _) = try openEditing(article("Sent")), message = try chat.shownMessage(61)
        let edits = RefusedEdits(), place = chat.chat.chatInteraction.editPlace, engine = chat.context.engine
        func edit(_ title: String) -> ChatEditState { ChatEditState(message: message, article: article(title), origin: .editor) }
        let first = edits.submit(edit("Refused"), in: place, over: .init())
        edits.keep(first, in: engine)
        edits.putBack(first, as: edit("Continued"), in: engine)
        let second = edits.submit(edit("Newer"), in: place, over: .init())
        edits.keep(second, in: engine)
        XCTAssertEqual(edits.refuse(second), false)
        for queue in [edits, chat.restoredEdits()] {
            for title in ["Newer", "Continued"] {
                XCTAssertEqual(queue.take(message.id, account: chat.context.peerId)?.edit.article, article(title))
            }
            XCTAssertNil(queue.take(message.id, account: chat.context.peerId))
        }
    }

    func testAReturnedArticleLeavesANewerChangeOfAnotherWindow() throws {
        guard #available(macOS 12, *) else { throw XCTSkip("The article editor requires macOS 12") }
        let sent = article("Sent"), (chat, requests) = try openEditing(sent), second = OpenChat(chat.context), message = try chat.shownMessage(61)
        let edits = RefusedEdits(), place = chat.chat.chatInteraction.editPlace, edit = ChatEditState(message: message)
        let first = ChatInterfaceState().withUpdatedInputState(.init(inputText: "first")), other = ChatInterfaceState().withUpdatedInputState(.init(inputText: "second"))
        let older = edits.submit(edit, in: place, over: first), newer = edits.submit(edit, in: place, over: other)
        edits.putBack(older, as: edit, in: chat.context.engine)
        XCTAssertEqual(edits.refuse(newer), false)
        XCTAssertNil(edits.next(in: place, over: first))
        XCTAssertNotNil(edits.next(in: place, over: other))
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
                let restored = chat.restoredEdits()
                for title in ["Newer \(way)", "Typed on"] {
                    XCTAssertEqual(restored.take(message.id, account: chat.context.peerId)?.edit.article, article(title))
                }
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

    func testAReturnedArticleStaysUntilItsDeletionIsConfirmed() throws {
        guard #available(macOS 12, *) else { throw XCTSkip("The article editor requires macOS 12") }
        let typed = article("Typed"), (chat, requests) = try openEditing(article("Sent"))
        chat.save(richTextOutgoing(from: typed), over: try chat.shownMessage(61), expecting: requests)
        chat.refuse(requests)
        XCTAssertTrue(chat.reach { chat.shownArticle == typed })
        func clearAndDelete(_ button: String, closes: Bool) {
            var questions = 0
            LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in questions += 1; reply(LoomAsk.answer(button: button, checked: false)) }
            chat.editor?.editor.setOutgoingBlocks([])
            XCTAssertEqual(chat.editor?.prepareSend(silent: false, schedule: nil).1, "delete", button)
            chat.editor?.deleteMessage()
            XCTAssertTrue(chat.reach { questions > 0 && (chat.editor == nil) == closes }, button)
        }
        for button in ["cancel", "ok"] {
            clearAndDelete(button, closes: button == "ok")
            XCTAssertEqual(chat.kept(61)?.article, button == "cancel" ? typed : nil, button)
        }
        XCTAssertNil(chat.chat.chatInteraction.richTextDraft)
        chat.add([chat.outgoing(62, "", [], [picture(8)])])
        chat.begin(62)
        let interaction = chat.chat.chatInteraction
        interaction.update { $0.updatedInterfaceState { $0.updatedEditState { $0?.withUpdatedMedia(photo) } } }
        showRichTextEditor(chatInteraction: interaction, seed: .seeding(richTextDocument(from: typed)))
        XCTAssertTrue(chat.reach { chat.shownArticle == typed })
        clearAndDelete("cancel", closes: true)
        XCTAssertEqual(chat.state.interfaceState.editState?.editMedia, .update(.standalone(media: photo)))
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
        let original = picture(8), second = OpenChat(chat.context), interaction = chat.chat.chatInteraction
        let latest = picture(9)
        chat.add((61 ... 65).map { chat.outgoing($0, "Caption", [], [original]) })
        defer { second.close() }
        for id: Int32 in [60, 62, 61, 63, 64, 65] {
            chat.begin(id)
            interaction.update { $0.updatedInterfaceState { $0.updatedEditState { $0?.withUpdatedMedia(photo) } } }
            chat.write("a new caption")
            chat.sendField(to: requests)
            chat.refuse(requests)
            XCTAssertEqual(chat.edited, "a new caption")
            XCTAssertEqual(chat.state.interfaceState.editState?.editMedia, .update(.standalone(media: photo)))
            interaction.sendMessage(false, nil, nil)
            if id == 61 { second.open(anna) }
            let target = id == 61 || id == 63 ? second : chat
            func shownPhoto() -> EngineMedia.Id? { ((try? target.shownMessage(id))?.anyMedia as? TelegramMediaImage)?.imageId }
            XCTAssertTrue(chat.reach { requests.held.with { $0.count } == 1 && shownPhoto() == photo.imageId })
            let pending = try target.shownMessage(id), edit = ChatEditState(message: pending)
            XCTAssertEqual(RefusedEdits.shared.includingPendingMedia(edit, account: boris.id).editMedia, .keep)
            target.chat.chatInteraction.beginEditingMessage(pending)
            if #available(macOS 12, *), id == 60 {
                target.save(words("changed again"), over: pending)
            } else {
                target.write("changed again")
                if id == 62 { chat.refuse(requests) }
                if id == 63 {
                    interaction.beginEditingMessage(pending)
                    interaction.update { $0.updatedInterfaceState { $0.updatedEditState { $0?.withUpdatedMedia(latest) } } }
                    interaction.sendMessage(false, nil, nil)
                    XCTAssertTrue(chat.reach { requests.held.with { $0.count } == 2 && shownPhoto() == latest.imageId })
                }
                if id == 64 { chat.context.account.pendingUpdateMessageManager.cancel(messageId: pending.id) }
                target.chat.chatInteraction.sendMessage(false, nil, nil)
                if id == 65 {
                    chat.context.account.pendingUpdateMessageManager.cancel(messageId: pending.id)
                    chat.untilNothingIsPending()
                    XCTAssertFalse(chat.reach(within: 0.3) { (try? target.shownMessage(id))?.text == "changed again" })
                    XCTAssertEqual(shownPhoto(), original.imageId)
                    XCTAssertNil(chat.kept(id))
                    try chat.accept(requests)
                    continue
                }
            }
            let expected = id == 62 ? 1 : id == 63 ? 3 : 2
            XCTAssertTrue(chat.reach { requests.held.with { $0.count } == expected && (try? target.shownMessage(id))?.text == "changed again" })
            XCTAssertEqual(shownPhoto(), (id == 63 ? latest : id == 64 ? original : photo).imageId, "\(id)")
            XCTAssertEqual(requests.held.with { $0.last.map { $0.payload[5] & 64 } }, id == 64 ? 0 : 64, "\(id)")
            if id == 61 {
                chat.context.account.pendingUpdateMessageManager.cancel(messageId: pending.id)
                chat.untilNothingIsPending()
                XCTAssertTrue(chat.reach { shownPhoto() == original.imageId })
                XCTAssertNil(chat.kept(id))
            }
            try chat.accept(requests)
            XCTAssertEqual(RefusedEdits.shared.includingPendingMedia(edit, account: chat.context.peerId).editMedia, .keep)
        }
    }

    func testRefusedEditOfADeletedMessageSaysSoAndClosesLikeAnyEditOfIt() throws {
        let (chat, requests) = try submitAnEdit()
        chat.write { $0.deleteMessages([EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 60)], forEachMedia: nil) }
        chat.refuse(requests, nil, "MESSAGE_ID_INVALID")
        chat.assertReachesAndSettles { chat.edited == nil }
        XCTAssertNil(chat.edited)
        XCTAssertEqual(chat.text, "typed for ten minutes")
        XCTAssertEqual(requests.notices, 1)
    }

    func testTheTextOfAnEditStaysWhenItsMessageGoes() throws {
        for (typed, draft, left) in [("a new text", "", "a new text"), ("a new text", "a draft", "a new text\na draft"), ("message 60", "a draft", "a draft"), ("", "a draft", "a draft")] {
            let (chat, requests) = try openEditing()
            chat.write(draft)
            chat.begin(60, writing: typed)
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
        chat.refuseWithToast(requests)
        XCTAssertEqual(chat.text, "a new message")
        chat.write("")
        chat.settle()
        XCTAssertNil(chat.edited)
        chat.write("a new message")
        chat.chat.chatInteraction.sendMessage(false, nil, nil)
        chat.assertReachesAndSettles { chat.text.isEmpty && chat.sent.contains { $0.text == "a new message" } }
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
        chat.refuseWithToast(requests)
        return (chat, requests, { gate.signal() })
    }

    func testRefusalWhileAMessageIsBeingSentKeepsTheEdit() throws {
        let (chat, requests, store) = try refuseWhileSending()
        store()
        chat.assertReachesAndSettles { chat.text.isEmpty && chat.sent.contains { $0.text == "a draft" } }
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
        chat.reopen()
        XCTAssertTrue(chat.reach { chat.edited == "typed for ten minutes" })
        XCTAssertEqual(requests.notices, 1)
    }

    func testRefusedEditWaitsForAnotherEdit() throws {
        let (chat, requests) = try submitAnEdit()
        chat.begin(59, writing: "another edit")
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
            chat.sendField(to: requests, count: count)
            chat.refuse(requests)
        }
    }

    func testRefusedEditOfAClosedChatComesBackWhenItOpens() throws {
        let (chat, requests) = try submitAnEdit()
        chat.reopen(boris)
        chat.refuse(requests)
        XCTAssertNil(chat.edited)
        XCTAssertEqual(requests.alerts, 0)
        chat.reopen()
        XCTAssertTrue(chat.reach(within: 3) { chat.edited == "typed for ten minutes" })
    }

    func testRefusedEditWaitsUnderACoveringWindow() throws {
        let (chat, requests) = try submitAnEdit()
        let environment = AlertsLoomScreens.environment
        AlertsLoomScreens.environment = { _ in chat.context.chatEnvironment }
        let cover = LoomQuestion()
        LoomAppUI.ask("cover", question: cover, for: chat.window)
        AlertsLoomScreens.environment = environment
        XCTAssertTrue(chatHasCoveringModal(chat.context))
        chat.refuseWithToast(requests)
        cover.dismiss()
        XCTAssertTrue(chat.reach { chat.edited == "typed for ten minutes" })
    }

    func testOnlyWhatChangedInTheArticleEditorIsSentShownAndKept() throws {
        guard #available(macOS 12, *) else { throw XCTSkip("The article editor requires macOS 12") }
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
            let id = EngineMessage.Id(peerId: anna.id, namespace: number == 64 ? Namespaces.Message.ScheduledCloud : Namespaces.Message.Cloud, id: number), stored = try XCTUnwrap(chat.write { $0.getMessage(id) })
            let message = number == 64 ? stored : try chat.shownMessage(number), before = requests.held.with { $0.count }, article = text == "" ? several : nil, isWaiting = text != nil && (isSent || !isRefused)
            chat.save(draft, over: message)
            if isRefused && !isSent {
                XCTAssertTrue(chat.reach { chat.editor != nil }, "\(row)")
                chat.untilNothingIsPending()
                XCTAssertTrue(chat.reach { chat.ids.contains(number) && (try? chat.shownMessage(number))?.text == stored.text }, "\(row)")
            }
            let edit = chat.kept(number, namespace: id.namespace), shown = number == 64 ? stored : try chat.shownMessage(number)
            XCTAssertNil(chat.edited, "\(row)")
            XCTAssertEqual(requests.held.with { $0.count } - before, isSent ? 1 : 0, "\(row)")
            XCTAssertTrue(!isSent || requests.held.with { $0.last.map { $0.payload[4] & 8 == 0 } } == (article != nil || number == 64), "\(row)")
            XCTAssertTrue(!isWaiting || article == nil || shown.textEntities == nil, "\(row)")
            XCTAssertEqual(edit?.inputState.inputText, text, "\(row)")
            XCTAssertEqual(edit?.article, article, "\(row)")
            XCTAssertEqual(shown.text, isWaiting ? text : stored.text, "\(row)")
            XCTAssertEqual(shown.richText?.instantPage, isWaiting ? article : stored.richText?.instantPage, "\(row)")
            guard isRefused else { continue }
            if isSent { chat.refuse(requests, nil, row == 7 ? "MESSAGE_NOT_MODIFIED" : "MESSAGE_EDIT_TIME_EXPIRED") }
            chat.settle()
            if row == 7 { XCTAssertEqual(chat.kept(number)?.article, article) }
            XCTAssertNil(chat.edited, "\(row)")
            XCTAssertEqual(page(chat.editor?.editor.canvas.outgoingBlocks()), page(draft.blocks), "\(row)")
            if number == 60, row > 9 { chat.editor?.cancel(discard: true) }
        }
        XCTAssertEqual(requests.alerts, 7)
        XCTAssertEqual(requests.toasts, 0)
        chat.editor?.editor.setOutgoingBlocks(richTextOutgoing(from: title).blocks)
        LoomModals.closeAll(in: chat.window)
        XCTAssertTrue(chat.reach { chat.kept(63)?.article == title })
        chat.reopen()
        XCTAssertTrue(chat.reach { chat.shownArticle == title })
        chat.editor?.cancel(discard: true)
        XCTAssertNil(chat.kept(63))
        XCTAssertNil(chat.editor)
    }

    func testRefusedEditStaysOutOfAHiddenChat() throws {
        let (chat, requests) = try submitAnEdit()
        chat.chat.chatInteraction.hiddenChatsFloor = 1
        chat.refuseWithToast(requests)
    }

    private func openLink(_ page: TelegramMediaWebpage = link, text: String = "https://example.org/rig", entities: [MessageTextEntity] = [], above: Bool = true, isSafe: Bool = true, waitForPreview: Bool = true) throws -> (OpenChat, EditRequests) {
        let (chat, requests) = try openEditing()
        var attributes: [EngineMessage.Attribute] = above ? [WebpagePreviewMessageAttribute(leadingPreview: true, forceLargeMedia: nil, isManuallyAdded: false, isSafe: isSafe), InvertMediaMessageAttribute()] : []
        if !entities.isEmpty { attributes.append(TextEntitiesMessageAttribute(entities: entities)) }
        chat.add([chat.outgoing(61, text, attributes, [page])])
        chat.begin(61)
        if waitForPreview { XCTAssertTrue(chat.reach { chat.ids.contains(61) && chat.state.urlPreview?.0 == page.content.url && chat.state.urlPreview?.1 == page }, text) }
        return (chat, requests)
    }

    func testAnEditMovesItsLinkPreviewBelowTheText() throws {
        let original = "https://example.org/rig", new = "https://example.org/other"
        for (isAbove, isPasted, url, loaded, quick) in [(true, false, original, false, false), (false, false, original, false, false), (true, false, original, true, false), (true, false, original, true, true), (true, true, original, true, false), (false, true, original, true, false), (false, true, new, false, false), (true, false, new, true, true)] {
            if #unavailable(macOS 12), isPasted { continue }
            let page = loadedPage(url)
            let (chat, requests) = try openLink(loaded ? loadedPage(original) : link, isSafe: false)
            if !isPasted && url != original { chat.write(url) }
            if url != original { chat.chat.chatInteraction.update { $0.updatedUrlPreview((url, page)) } }
            chat.chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedLinkBelowMessage(!isAbove).withUpdatedLargeMedia(true) } }
            if #available(macOS 12, *), isPasted {
                chat.save(words(url), over: try chat.shownMessage(61))
            } else {
                chat.chat.chatInteraction.sendMessage(false, nil, nil)
            }
            XCTAssertTrue(chat.reach { requests.held.with { $0.first?.payload[6] } == (isAbove ? 1 : 0) }, "\(isAbove) \(isPasted)")
            XCTAssertTrue(chat.reach { (try? chat.shownMessage(61))?.webpagePreviewAttribute?.forceLargeMedia == true })
            let shown = try chat.shownMessage(61)
            XCTAssertEqual(shown.webpagePreviewAttribute?.leadingPreview, isAbove)
            XCTAssertEqual(shown.webpagePreviewAttribute?.isSafe, false)
            XCTAssertEqual((shown.anyMedia as? TelegramMediaWebpage)?.content.url, url)
            if isPasted || url != original {
                let first = try XCTUnwrap(requests.held.with { $0.first?.payload })
                XCTAssertEqual(chat.kept(61)?.preview?.1, page)
                XCTAssertNotNil(first.range(of: Data([5, 0, 0, 0, UInt8(url.utf8.count)]) + Data(url.utf8)))
                if #available(macOS 12, *), isPasted {
                    try chat.retry(requests, over: 61)
                } else {
                    try chat.retryField(requests) { XCTAssertEqual(chat.edited, url) }
                }
                if #available(macOS 12, *), !isPasted {
                    chat.refuse(requests)
                    let third = "https://example.org/third"
                    chat.write(third)
                    chat.chat.chatInteraction.update { $0.updatedUrlPreview((third, loadedPage(third))).updatedInterfaceState { $0.withUpdatedLinkBelowMessage(false).withUpdatedLargeMedia(true) } }
                    chat.save(words(third), over: try chat.shownMessage(61), expecting: requests)
                    let sent = try XCTUnwrap(requests.held.with { $0.first?.payload })
                    XCTAssertEqual(sent[6] & 1, 1)
                    XCTAssertNotNil(sent.range(of: Data([5, 0, 0, 0, UInt8(third.utf8.count)]) + Data(third.utf8)))
                    XCTAssertEqual(chat.kept(61)?.preview?.0, third)
                }
            } else {
                let interaction = chat.chat.chatInteraction
                interaction.beginEditingMessage(shown)
                if quick { chat.write("read \(url)") }
                else { XCTAssertTrue(chat.reach { chat.state.urlPreview != nil }) }
                interaction.update { $0.updatedInterfaceState { $0.withUpdatedLargeMedia(false) } }
                chat.sendField(to: requests, count: 2)
                XCTAssertTrue(chat.reach { (try? chat.shownMessage(61))?.webpagePreviewAttribute?.forceLargeMedia == false })
                XCTAssertEqual(try chat.shownMessage(61).webpagePreviewAttribute?.leadingPreview, isAbove)
                let sent = try XCTUnwrap(requests.held.with { $0.last?.payload })
                if quick {
                    XCTAssertEqual(sent[5] & 64, 64)
                    XCTAssertEqual(sent[6] & 1, 1)
                }
                if loaded { XCTAssertNotNil(sent.range(of: Data([6, 0, 0, 0, UInt8(url.utf8.count)]) + Data(url.utf8))) }
                try chat.retryField(requests) {
                    XCTAssertTrue(chat.reach { chat.state.urlPreview != nil })
                    XCTAssertEqual(chat.state.interfaceState.editState?.largeMedia, false)
                }
            }
            try chat.accept(requests, closing: true)
        }
    }

    func testSwitchingBetweenIdenticalLinksKeepsTheSecondPreviewHidden() throws {
        guard #available(macOS 12, *) else { throw XCTSkip("The article editor requires macOS 12") }
        let url = "https://example.org/rig", (chat, requests) = try openLink(loadedPage(url), waitForPreview: false)
        chat.add([chat.outgoing(62, url)])
        XCTAssertTrue(chat.reach { chat.ids.contains(62) && chat.state.urlPreview?.0 == url })
        chat.begin(62)
        XCTAssertNil(chat.state.urlPreview)
        XCTAssertEqual(chat.state.interfaceState.editState?.disableUrlPreview, url)
        chat.save(words("read \(url)"), over: try chat.shownMessage(62), expecting: requests)
        let saved = try XCTUnwrap(chat.kept(62))
        XCTAssertNil(saved.preview)
        XCTAssertTrue(chat.chat.chatInteraction.linkPreview(of: saved).isHidden)
        XCTAssertEqual(requests.held.with { $0.first.map { $0.payload[4] & 2 } }, 2)
        try chat.retry(requests, over: 62)
        try chat.accept(requests)
    }

    func testEditingAgainBeforeTheReplyKeepsThePreviewHidden() throws {
        guard #available(macOS 12, *) else { throw XCTSkip("The article editor requires macOS 12") }
        let anchor = "https://example.org/article#overview"
        try hideAndEditAgain(anchor, "https://example.org/article", field: true, second: anchor)
        try hideAndEditAgain("example.org", "https://example.org/", field: true, second: "example.org")
        for (url, address) in [("https://example.org/rig", "https://example.org/rig"), ("https://example.org", "https://example.org/")] {
            for field in [false, true] { try hideAndEditAgain(url, address, field: field, second: url) }
            if address != url { try hideAndEditAgain(url, address, field: true, second: address) }
        }
    }

    @available(macOS 12, *)
    private func hideAndEditAgain(_ url: String, _ address: String, field: Bool, second: String) throws {
        let (chat, requests) = try openLink(loadedPage(address), text: url)
        let interaction = chat.chat.chatInteraction
        interaction.update { $0.updatedInterfaceState { $0.withUpdatedEffectiveComposeDisableUrlPreview(address) } }
        chat.save(words("read \(url)"), over: try chat.shownMessage(61), expecting: requests)
        XCTAssertEqual(requests.held.with { $0.first.map { $0.payload[4] & 2 } }, 2)
        XCTAssertTrue(chat.reach { (try? chat.shownMessage(61))?.text == "read \(url)" })
        let pending = try chat.shownMessage(61)
        XCTAssertTrue(pending.media.isEmpty)
        XCTAssertNil(pending.webpagePreviewAttribute)
        interaction.beginEditingMessage(pending)
        XCTAssertEqual(chat.state.interfaceState.editState?.disableUrlPreview, url)
        if field {
            chat.write("read again \(second)")
            interaction.sendMessage(false, nil, nil)
        } else { chat.save(words("read again \(url)"), over: pending) }
        XCTAssertTrue(chat.reach { requests.held.with { $0.count == 2 } })
        XCTAssertEqual(requests.held.with { $0.last.map { $0.payload[4] & 2 } }, 2)
        if field {
            try chat.retryField(requests) {
                XCTAssertTrue(chat.reach { chat.edited == "read again \(second)" })
                XCTAssertFalse(chat.reach(within: 0.3) { chat.state.urlPreview.map { $0.0 != chat.state.interfaceState.effectiveComposeDisableUrlPreview } == true })
            }
        } else { try chat.retry(requests, over: 61, requestIndex: 1) }
        XCTAssertEqual(requests.held.with { $0.last.map { $0.payload[4] & 2 } }, 2)
        if url.hasSuffix("#overview") {
            chat.refuse(requests)
            chat.write("see \(address)#details")
            XCTAssertFalse(chat.reach(within: 0.3) { chat.state.urlPreview != nil })
            chat.sendField(to: requests)
            XCTAssertEqual(requests.held.with { $0.first.map { $0.payload[4] & 2 } }, 2)
            try chat.retryField(requests) { XCTAssertEqual(chat.edited, "see \(address)#details") }
        }
        try chat.accept(requests, closing: true)
    }

    func testAnEditKeepsItsOwnPreviewForADomainWithoutASlash() throws {
        let url = "https://example.org", plain = "http://example.org/"
        let post = "https://t.me/alice/42", alias = "https://alice.t.me/42"
        for (a, b, same) in [
            (url, "HTTPS://EXAMPLE.ORG/", true), (url + "?id=1", url + "/?id=1", true),
            (url + "/x", url + "/x/", false), (url + "?id=1", url + "/?id=2", false), (url, plain, false),
            (alias + "?single", "https://telegram.me/alice/42?single", true), ("http://t.me/alice/42", "http://alice.t.me/42", true),
            (post, "https://Alice.T.Me:443/42", true), ("http://t.me/alice/42", "http://alice.t.me:80/42", true),
            (post, "https://alice.t.me:80/42", false), (post, "https://user@alice.t.me:443/42", false),
            (post, alias + "?single", false), ("https://t.me/web/42", "https://web.t.me/42", false),
            ("https://telegram.dog/alice/42/?single", alias + "?single", true), (post, alias + "%2F", false),
            ("https://t.me/ALIce", "https://telegram.me/alice/", true), ("https://t.me/+AbC", "https://t.me/+abc", false),
            ("https://t.me/joinchat/AbC", "https://t.me/joinchat/abc", false), ("https://t.me/Alice/42?start=X", alias + "?start=x", false)
        ] {
            XCTAssertEqual(samePreviewURL(a, b), same, "\(a) vs \(b)")
            XCTAssertEqual(samePreviewURL(b, a), same, "\(b) vs \(a)")
        }
        for (text, address, link): (String, String, String?) in [
            (url, url + "/", nil), ("example.org", url + "/", nil), ("example.org", plain, nil),
            ("docs", url + "/article", url + "/article#overview"), ("post", post, alias),
            ("docs", "https://t.me/alice", "https://alice.t.me/"), ("post", post, alias + "/"),
            ("post", "https://t.me/Alice/42?single", alias + "/?single"), ("post", post, "https://Alice.T.Me:443/42")
        ] {
            let entities = link.map { [MessageTextEntity(range: 0 ..< text.utf16.count, type: .TextUrl(url: $0))] } ?? []
            let page = loadedPage(address)
            let (chat, requests) = try openLink(page, text: text, entities: entities)
            let hidden = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: [.url(0 ..< text.utf16.count, url + "/x")])
            XCTAssertFalse(matchesPreviewURL(url + "/", input: hidden, context: chat.context))
            XCTAssertTrue(matchesPreviewURL(url + "/x", input: hidden, context: chat.context))
            XCTAssertTrue(matchesPreviewURL(url, input: .init(inputText: url, selectionRange: 0 ..< 0, attributes: [.url(15 ..< 19, url + "/x")]), context: chat.context))
            for (card, input) in [(plain, url), (url, plain), ("https://me@example.com", "me@example.com"),
                                  (post, "http://alice.t.me/42"), (post, "https://alice.t.me/43")] {
                XCTAssertFalse(matchesPreviewURL(card, input: .init(inputText: input), context: chat.context), input)
            }
            if #available(macOS 12, *) {
                chat.save(words("\(text) here", entities), over: try chat.shownMessage(61), expecting: requests)
                XCTAssertEqual(chat.kept(61)?.preview?.1, page, address)
                XCTAssertEqual(requests.held.with { $0.first?.payload[6] }, 1)
                try chat.retry(requests, over: 61)
            }
            try chat.accept(requests, closing: true)
        }
    }

    func testAnEditSendsThePreviewShownAfterTheLinkChanges() throws {
        let (chat, requests) = try openLink(waitForPreview: false), interaction = chat.chat.chatInteraction
        let url = "https://example.org", page = loadedPage(url + "/")
        chat.write(url + "/")
        interaction.update { $0.updatedUrlPreview((url + "/", page)).updatedInterfaceState { $0.withUpdatedEffectiveComposeDisableUrlPreview(url + "/") } }
        chat.write(url)
        interaction.update { $0.updatedUrlPreview((url, page)) }
        XCTAssertNotEqual(chat.state.urlPreview?.0, chat.state.interfaceState.effectiveComposeDisableUrlPreview)
        chat.sendField(to: requests)
        let payload = try XCTUnwrap(requests.held.with { $0.first?.payload })
        XCTAssertEqual(payload[4] & 2, 0)
        XCTAssertNotNil(payload.range(of: Data((url + "/").utf8)))
        try chat.accept(requests, closing: true)
        let a = "https://example.org/a", b = "https://example.org/b", text = "\(a) \(b)"
        let first = loadedPage(a), second = loadedPage(b, id: 7)
        for (keep, hideFirst, photos) in [(false, false, []), (true, false, []), (true, true, []), (false, false, [photo]), (true, false, [photo, picture(8)]), (true, true, [photo, picture(8)])] {
            let (chat, edits) = try openLink(first, text: text)
            let interaction = chat.chat.chatInteraction
            if hideFirst { interaction.update { $0.updatedInterfaceState { $0.withUpdatedEffectiveComposeDisableUrlPreview(a) } } }
            chat.write(b)
            interaction.update { $0.updatedUrlPreview((b, second)) }
            XCTAssertFalse(chat.reach(within: 0.3) { chat.state.urlPreview?.1 != second })
            for photo in photos {
                interaction.applyMediaReplacement(photo, request: interaction.beginMediaReplacement(entry: .attachment, mode: .media))
                XCTAssertTrue(chat.reach { chat.state.urlPreview == nil })
                chat.write("no link")
                XCTAssertNil(interaction.fieldDraft?.preview)
            }
            if keep || !photos.isEmpty {
                if !hideFirst || !photos.isEmpty { chat.write(text) }
                for peer in [boris, anna] where keep { chat.reopen(peer) }
                if let last = photos.last {
                    if keep {
                        chat.sendField(to: edits)
                        chat.refuse(edits)
                    }
                    XCTAssertEqual(chat.state.interfaceState.editState?.editMedia, .update(.standalone(media: last)))
                    chat.chat.chatInteraction.update { $0.updatedInterfaceState { $0.updatedEditState { $0?.withoutAddedMedia() } } }
                }
                XCTAssertTrue(chat.reach { chat.state.urlPreview?.1 == second })
                ChatUnfinishedEdits.store()
                XCTAssertEqual(chat.kept(61)?.preview?.1, second)
                if hideFirst {
                    XCTAssertEqual(chat.kept(61)?.disableUrlPreview, a)
                    chat.write(a)
                    XCTAssertTrue(chat.reach { chat.state.urlPreview == nil })
                    chat.sendField(to: edits)
                    XCTAssertEqual(edits.held.with { $0.first.map { $0.payload[4] & 2 } }, 2)
                    try chat.accept(edits, closing: true)
                    continue
                }
            }
            var asked = false
            let provider = LoomAsk.presentProvider
            defer { LoomAsk.presentProvider = provider }
            LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in asked = true; reply(LoomAsk.answer(button: "ok", checked: false)) }
            chat.begin(61)
            XCTAssertTrue(asked)
            XCTAssertEqual(chat.edited, text)
            XCTAssertTrue(chat.reach(within: 0.5) { chat.state.urlPreview?.1 == first })
            let paste = chat.chat.chatInteraction.captureDocumentPasteAction()
            chat.begin(61)
            XCTAssertFalse(paste.isAvailable)
            XCTAssertTrue(chat.reach(within: 0.5) { chat.state.urlPreview?.1 == first })
            chat.chat.chatInteraction.sendMessage(false, nil, nil)
            XCTAssertFalse(chat.reach(within: 0.3) { edits.held.with { !$0.isEmpty } })
            try chat.accept(edits, closing: true)
        }
        for (paste, wait) in [(false, false), (false, true), (true, false), (true, true)] {
            if #unavailable(macOS 12), paste { continue }
            for hide in [true, false] { try changePreview(paste: paste, wait: wait, hide: hide) }
        }
    }

    private func changePreview(paste: Bool, wait: Bool, hide: Bool) throws {
        let a = hide ? "https://example.org/" : "https://example.org/a", b = hide ? "https://example.org" : "https://example.org/b"
        let first = loadedPage(a), second = hide ? first : loadedPage(b, id: 7)
        let text = hide ? b : paste ? "\(a) \(b)" : "\(b) \(a)", id: Int32 = paste && !hide ? 61 : 60
        let (chat, requests) = try id == 61 ? openLink(first, text: text) : openEditing()
        let interaction = chat.chat.chatInteraction
        if id == 61 {
            interaction.update { $0.updatedInterfaceState { $0.withUpdatedEffectiveComposeDisableUrlPreview(a) } }
        } else {
            chat.begin(id, writing: a)
            interaction.update { $0.updatedUrlPreview((a, first)) }
            chat.sendField(to: requests)
            chat.refuse(requests)
            XCTAssertEqual(chat.state.interfaceState.editState?.preview?.0, a)
            XCTAssertEqual(chat.state.interfaceState.editState?.preview?.1, first)
        }
        chat.write(b)
        interaction.update { state in
            let shown = state.updatedUrlPreview((b, second))
            return hide ? shown.updatedInterfaceState { $0.withUpdatedEffectiveComposeDisableUrlPreview(b) } : shown
        }
        if !paste && !hide { chat.write(text) }
        if wait && hide { XCTAssertTrue(chat.reach { chat.state.urlPreview == nil }) }
        if wait && !hide { XCTAssertFalse(chat.reach(within: 0.3) { chat.state.urlPreview?.0 != b }) }
        if !hide { XCTAssertEqual(chat.state.urlPreview?.0, b) }
        if #available(macOS 12, *), paste { chat.save(words(text), over: try chat.shownMessage(id), expecting: requests) }
        else { chat.sendField(to: requests) }
        let payload = try XCTUnwrap(requests.held.with { $0.first?.payload })
        XCTAssertEqual(payload[4] & 2, hide ? 2 : 0)
        XCTAssertEqual(chat.kept(id)?.preview?.1, hide ? nil : second)
        if !hide {
            XCTAssertTrue(chat.reach { (try? chat.shownMessage(id))?.anyMedia as? TelegramMediaWebpage == second })
        }
        if #available(macOS 12, *), paste { try chat.retry(requests, over: id) }
        else { try chat.retryField(requests) { XCTAssertEqual(chat.edited, text) } }
        XCTAssertEqual(chat.kept(id)?.preview?.1, hide ? nil : second)
        try chat.accept(requests, closing: true)
    }

    func testRetryingACaptionDoesNotPickUpAnotherEditsPreview() throws {
        guard #available(macOS 12, *) else { throw XCTSkip("The article editor requires macOS 12") }
        let url = "https://example.org/rig", (chat, requests) = try openLink(loadedPage(url), waitForPreview: false)
        chat.chat.chatInteraction.cancelEditing(true)
        chat.add([chat.outgoing(62, "Caption", [], [photo])])
        chat.begin(62)
        XCTAssertTrue(chat.reach { chat.ids.contains(62) && chat.state.urlPreview == nil })
        chat.save(words(url), over: try chat.shownMessage(62), expecting: requests)
        chat.begin(61)
        XCTAssertTrue(chat.reach { chat.state.urlPreview?.0 == url })
        try chat.retry(requests, over: 62, manually: true)
        XCTAssertEqual(chat.edited, url)
        XCTAssertEqual(chat.state.urlPreview?.0, url)
        XCTAssertTrue(chat.reach { chat.ids.contains(62) && (try? chat.shownMessage(62))?.text == url })
        XCTAssertEqual((try chat.shownMessage(62).anyMedia as? TelegramMediaImage)?.imageId, photo.imageId)
        try chat.accept(requests)
    }

    func testTheLookOfALinkPreviewIsOnlyForItsMessage() throws {
        let (chat, _) = try openLink(waitForPreview: false), interaction = chat.chat.chatInteraction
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
        let (chat, requests) = try openLink(waitForPreview: false)
        for peer in [boris, anna] { chat.reopen(peer) }
        func restored() -> ChatInterfaceState? {
            let edits = chat.restoredEdits()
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
        XCTAssertTrue(chat.reach { (try? chat.shownMessage(61)).map { $0.text == "read https://example.org/rig" && $0.webpagePreviewAttribute?.isSafe == true } == true })
        XCTAssertEqual(restored()?.effectiveLinkBelowMessage, false)
    }

    func testAnEditShowsNoPageOfARemovedLink() throws {
        let old = "https://example.org/old", page = loadedPage(old)
        let first = "https://example.org/first", (chat, _) = try openLink(page, text: "\(first) \(old)", above: false, waitForPreview: false)
        let edit = try XCTUnwrap(chat.state.interfaceState.editState).withUpdated(state: .init(inputText: first), article: nil)
        XCTAssertNil(chat.chat.chatInteraction.linkPreview(of: edit).look)
        chat.close()
        for text in ["no link", first] {
            guard #available(macOS 12, *) else { break }
            let (chat, requests) = try openLink(page, text: old)
            chat.save(words(text), over: try chat.shownMessage(61), expecting: requests)
            XCTAssertTrue(chat.reach { (try? chat.shownMessage(61))?.text == text })
            let shown = try chat.shownMessage(61)
            XCTAssertTrue(shown.media.isEmpty)
            XCTAssertNil(shown.webpagePreviewAttribute)
            XCTAssertFalse(shown.invertMedia)
            if text == first {
                XCTAssertEqual(requests.held.with { $0.first.map { $0.payload[4] & 2 } }, 0)
                chat.chat.chatInteraction.beginEditingMessage(shown)
                XCTAssertNil(chat.state.interfaceState.effectiveComposeDisableUrlPreview)
                chat.save(words("read \(text)"), over: shown)
                XCTAssertTrue(chat.reach { requests.held.with { $0.count == 2 } })
                XCTAssertEqual(requests.held.with { $0.last.map { $0.payload[4] & 2 } }, 0)
            }
            try chat.accept(requests, closing: true)
        }
        for link in [old, "https://example.org/new", nil] {
            let (chat, requests) = try openLink(page, text: "read docs", entities: [.init(range: 5 ..< 9, type: .TextUrl(url: old))], above: false)
            let interaction = chat.chat.chatInteraction
            let hidden = try XCTUnwrap(chat.state.interfaceState.editState).withUpdatedDisableUrlPreview(old)
            interaction.update { $0.updatedInterfaceState { $0.updatedEditState { $0?.withUpdated(state: ChatTextInputState(inputText: "read dogs", selectionRange: 0 ..< 0, attributes: link.map { [.url(5 ..< 9, $0)] } ?? [])) } } }
            XCTAssertEqual(interaction.linkPreview(of: hidden.withUpdated(state: chat.state.effectiveInput)).isHidden, link == old)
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
