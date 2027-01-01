@testable import ChatCore
import ChatHistoryModel
import ChatModeTypes
import InputDataUI
import InputView
import LoomUI
@testable import MediaRecorder
import SwiftSignalKit
@_spi(Testing) @testable import TelegramCore
import XCTest
@testable import ChatUI

private let anna = makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(20)), accessHash: .personal(5), firstName: "Anna")
private let boris = makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(21)), accessHash: .personal(5), firstName: "Boris")
private let longAgo: Int32 = 1_790_009_000

private func channel(_ id: Int64, _ info: TelegramChannelInfo, _ flags: TelegramChannelFlags, linked: Int64? = nil) -> TelegramChannel {
    func peerId(_ id: Int64) -> EnginePeer.Id { EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)) }
    return makeChatTestChannel(id: peerId(id), accessHash: .personal(5), title: "Channel \(id)", info: info, flags: flags, adminRights: .init(rights: .all), linkedMonoforumId: linked.map(peerId))
}

private func message(_ id: Int32, in peerId: EnginePeer.Id, thread: Int64? = nil, namespace: Int32 = Namespaces.Message.Cloud, flags: EngineTestStoreMessageFlags = .Incoming) -> EngineTestStoreMessage {
    EngineTestStoreMessage(id: EngineMessage.Id(peerId: peerId, namespace: namespace, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread, timestamp: 1_790_000_000 + id * 60, flags: flags, tags: [],
                 globalTags: [], localTags: [], forwardInfo: nil, authorId: anna.id, text: "message \(id)", attributes: [], media: [])
}

private func reply(to id: Int32) -> EngineMessageReplySubject {
    EngineMessageReplySubject(messageId: EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: id), quote: nil, innerSubject: nil)
}

private func draft(_ text: String, at date: Int32, reply: EngineMessageReplySubject? = nil, price: Int64? = nil, content: SynchronizeableChatInputState.Content? = nil) -> SynchronizeableChatInputState {
    SynchronizeableChatInputState(replySubject: reply, content: content ?? .textEntities(text: text, entities: []), timestamp: date, textSelection: nil, messageEffectId: nil,
                                  suggestedPost: price.map { .init(price: CurrencyAmount(amount: StarsAmount(value: $0, nanos: 0), currency: .stars), timestamp: nil) })
}

private func offer(_ price: Int64, date: Int32? = nil) -> ChatInterfaceState.ChannelSuggestPost {
    .init(amount: CurrencyAmount(amount: StarsAmount(value: price, nanos: 0), currency: .stars), date: date, mode: .new)
}

private var now: Int32 { Int32(Date().timeIntervalSince1970) }

private extension OpenChat {
    var offer: ChatInterfaceState.ChannelSuggestPost? { state.interfaceState.suggestPost }

    func pause(_ seconds: TimeInterval = 0.3) { reach(within: seconds) { false } }

    func type(_ text: String, _ attributes: [ChatTextInputAttribute] = []) {
        chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(ChatTextInputState(inputText: text, selectionRange: text.utf16.count ..< text.utf16.count, attributes: attributes)) } }
    }

    func suggest(_ post: ChatInterfaceState.ChannelSuggestPost?) { chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedSuggestPost(post) } } }

    func focus(_ isKey: Bool) { window.announceKey(isKey) }

    func click() {
        focus(true)
        pause()
    }

    func click(showing text: String, line: UInt = #line) {
        click()
        expectField(text, line: line)
    }

    func leaveWindow() {
        focus(false)
        pause()
    }

    func typeAndLeave(_ text: String, _ attributes: [ChatTextInputAttribute] = []) {
        type(text, attributes)
        leaveWindow()
    }

    func leaveWindow(keeping text: String?, _ name: String = "", line: UInt = #line) {
        leaveWindow()
        XCTAssertEqual(stored()?.text, text, name, line: line)
    }

    func expectField(_ text: String, line: UInt = #line) {
        XCTAssertTrue(reach(within: 1) { self.text == text }, "field: \(self.text)", line: line)
    }

    func pick(_ topic: Int, of topics: [Int64]) {
        chat.chatInteraction.updateChatLocationThread(topics[topic])
        XCTAssertTrue(reach { !ids.isEmpty && ids.allSatisfy { Int($0 % 2) == topic } })
        pause()
    }

    func waitForSending(_ count: Int) {
        var sending: Int?
        let watch = (context.account.pendingMessageManager.pendingMessageCount |> deliverOnMainQueue).start(next: { sending = $0[anna.id] ?? 0 })
        XCTAssertTrue(reach { sending == count }, "sending: \(sending ?? -1)")
        watch.dispose()
        pause()
    }

    private func internalState(_ transaction: EngineTestTransaction, _ peerId: EnginePeer.Id, _ topic: Int64?) -> InternalChatInterfaceState? {
        let stored = topic.map { transaction.getPeerChatThreadInterfaceState(peerId, threadId: $0) } ?? transaction.getPeerChatInterfaceState(peerId)
        return stored?.data.flatMap { try? EngineAdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: $0) }
    }

    func stored(in peerId: EnginePeer.Id = anna.id, topic: Int64? = nil) -> SynchronizeableChatInputState? {
        write { self.internalState($0, peerId, topic)?.synchronizeableInputState }
    }

    func readWithoutTheMainQueue() -> (state: ChatInterfaceState?, texts: [String]) {
        var result: (ChatInterfaceState?, [String]) = (nil, [])
        let done = DispatchSemaphore(value: 0)
        _ = context.engine.messages.debugApplySampleUpdates { transaction in
            var texts: [String] = []
            transaction.withAllMessages(peerId: anna.id) { texts.append($0.text); return true }
            result = (self.internalState(transaction, anna.id, nil)?.opaqueData.flatMap { try? EngineDecoder.decode(ChatInterfaceState.self, from: $0) }, texts)
        }.start(completed: { done.signal() })
        XCTAssertEqual(done.wait(timeout: .now() + 20), .success)
        return result
    }

    func storedScroll(in peerId: EnginePeer.Id = anna.id) -> EngineMessage.Index? { write { self.internalState($0, peerId, nil)?.historyScrollMessageIndex } }

    func syncs(in peerId: EnginePeer.Id = anna.id) -> Int32 {
        write { $0.operationLogGetNextEntryLocalIndex(peerId: peerId, tag: OperationLogTags.SynchronizeChatInputStates) }
    }

    func phone(_ draft: SynchronizeableChatInputState?, in peerId: EnginePeer.Id = anna.id, topic: Int64? = nil) {
        let isAccepted = write { transaction -> Bool in
            let date = draft?.timestamp ?? now
            if let local = self.internalState(transaction, peerId, topic)?.localDraftTimestamp, date < local { return false }
            _internal_updateChatInputState(transaction: transaction, peerId: peerId, threadId: topic, inputState: draft, clearedAt: draft == nil ? date : nil)
            return true
        }
        XCTAssertTrue(isAccepted, "the engine drops a draft older than the stored one")
        pause()
        XCTAssertEqual(stored(in: peerId, topic: topic), draft)
    }

    func clear() {
        phone(nil)
        click()
    }

    func clear(keeping text: String?, _ name: String = "", line: UInt = #line) {
        clear()
        XCTAssertEqual(self.text, text, name, line: line)
    }

    func take(_ draft: SynchronizeableChatInputState, in peerId: EnginePeer.Id = anna.id) {
        phone(draft, in: peerId)
        click(showing: draft.text)
    }
}

private final class RoundRecording: ChatRecordingState { override var isRoundVideo: Bool { true } }

extension ChatHistoryMediaModeTests {
    private func openAnna(_ stored: SynchronizeableChatInputState? = nil) throws -> OpenChat {
        let chat = try makeChat()
        chat.seed([anna], (1 ... 60).map { message($0, in: anna.id) })
        if let stored { chat.phone(stored) }
        chat.open(anna)
        XCTAssertEqual(chat.text, stored?.text ?? "")
        return chat
    }

    private func openSecond(_ first: OpenChat, _ peer: EngineRawPeer = anna, hiddenFloor: Int32? = nil) -> OpenChat {
        let second = OpenChat(first.context)
        addTeardownBlock { second.close(); second.window.close() }
        second.open(peer, hiddenFloor: hiddenFloor)
        return second
    }

    private func makeDirect(open: Bool = true) throws -> (chat: OpenChat, direct: TelegramChannel, topics: [Int64]) {
        let news = channel(40, .broadcast(.init(flags: [])), .isCreator, linked: 41), direct = channel(41, .group(.init(flags: [])), .isMonoforum, linked: 40)
        let topics = [anna.id.toInt64(), boris.id.toInt64()], chat = try makeChat()
        chat.seed([anna, boris, news, direct], (1 ... 40).map { message($0, in: direct.id, thread: topics[Int($0 % 2)]) })
        if open { chat.open(direct) }
        return (chat, direct, topics)
    }

    func testPhoneDraftSurvivesLeavingTheChatAndQuitting() throws {
        let ways: [(String, (OpenChat) -> Void)] = [
            ("window loses focus", { $0.leaveWindow() }),
            ("chat closes", { $0.close() }),
            ("app quits", { $0.chat.chatInteraction.saveState(until: .now() + 2) }),
        ]
        for (name, leave) in ways {
            let chat = try openAnna()
            chat.phone(draft("from the phone", at: now))
            leave(chat)
            chat.pause()
            XCTAssertEqual(chat.stored()?.text, "from the phone", name)
        }
    }

    func testSavingBeforeLeavingKeepsTheTextItsClearingAndADraftFromThePhone() throws {
        let chat = try openAnna()
        for text in ["typed", ""] {
            chat.type(text)
            chat.chat.saveBeforeLeaving(until: .now() + 2)
            XCTAssertEqual(chat.stored()?.text ?? "", text)
            XCTAssertFalse(chat.chat.chatInteraction.hasUnsavedDraft)
        }
        let syncs = chat.syncs()
        chat.phone(draft("from the phone", at: now))
        chat.chat.saveBeforeLeaving(until: .now() + 2)
        XCTAssertEqual(chat.stored()?.text, "from the phone")
        XCTAssertEqual(chat.syncs(), syncs)
    }

    func testLeavingAChatThatIsStillOpeningKeepsWhatItStored() throws {
        let source = EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 60)
        for typed in ["", "typed very early"] {
            let chat = try openAnna()
            chat.type("a comment")
            chat.chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedForwardMessageIds([source]) } }
            chat.chat.saveBeforeLeaving(until: .now() + 2)
            chat.close()
            chat.push(anna)
            XCTAssertTrue(chat.history.isEmpty)
            if !typed.isEmpty { chat.type(typed) }
            chat.chat.saveBeforeLeaving(until: .now() + 2)
            let stored = chat.readWithoutTheMainQueue().state
            XCTAssertEqual(stored?.inputState.inputText, typed.isEmpty ? "a comment" : typed)
            if typed.isEmpty { XCTAssertEqual(stored?.forwardMessageIds, [source]) }
        }
    }

    func testEachForwardIsSentOrStaysWhenTheChatIsLeftDuringTheSend() throws {
        let source = EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 60)
        for (isReading, closes) in [(false, false), (false, true), (true, false), (true, true)] {
            let chat = try openAnna(), interaction = chat.chat.chatInteraction, name = "reading: \(isReading), closes: \(closes)"
            func check(_ moment: String) {
                let (stored, texts) = chat.readWithoutTheMainQueue(), kept = stored?.forwardMessageIds ?? []
                XCTAssertEqual(kept.count + texts.filter { $0 == "message 60" }.count - 1, 1, name + moment)
                XCTAssertEqual((stored?.inputState.inputText == "a comment" ? 1 : 0) + texts.filter { $0 == "a comment" }.count, 1, name + moment)
                XCTAssertEqual(stored?.hideSendersName, !kept.isEmpty, name + moment)
            }
            interaction.update { $0.updatedInterfaceState { $0.withUpdatedForwardMessageIds([source]).withUpdatedHideSendersName(true, saveTempValue: false) } }
            chat.type("a comment")
            interaction.sendMessage(false, nil, nil)
            if !isReading { XCTAssertTrue(chat.reach { !interaction.isPreparingForwardSend }, name) }
            XCTAssertEqual(interaction.isPreparingForwardSend, isReading, name)
            chat.chat.saveBeforeLeaving(until: .now() + 2)
            XCTAssertFalse(interaction.isPreparingForwardSend, name)
            check(", the app ends here")
            if closes { chat.close() }
            chat.pause(1)
            check(", the app goes on")
        }
    }

    func testPhoneDraftAppearsInTheUntouchedField() throws {
        for (old, movesCursor) in [(nil, false), (draft("old", at: longAgo), false), (draft("old", at: longAgo), true)] as [(SynchronizeableChatInputState?, Bool)] {
            let chat = try openAnna(old), phone = draft("from the phone", at: now - 100), syncs = chat.syncs()
            if movesCursor { chat.chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(ChatTextInputState(inputText: "old", selectionRange: 0 ..< 0, attributes: [])) } } }
            chat.take(phone)
            XCTAssertEqual(chat.stored(), phone)
            XCTAssertEqual(chat.syncs() - syncs, 0)
        }
    }

    func testPhoneDraftSurvivesAnEditOpenHere() throws {
        let chat = try openAnna(draft("old", at: longAgo))
        let undo = { _ = (chat.chat.genericView.inputView.textView.view.textView.surface as? any LoomPageView)?.documentTextInput?.performCommand("undo:") }
        undo(); chat.expectField("old")
        chat.chat.chatInteraction.beginEditingMessage(chat.write { $0.getMessage(EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 60)) })
        undo()
        XCTAssertEqual(chat.state.interfaceState.editState?.inputState.inputText, "message 60")
        chat.phone(draft("from the phone", at: now))
        chat.click()
        XCTAssertEqual(chat.stored()?.text, "from the phone")
        XCTAssertEqual(chat.state.interfaceState.editState?.inputState.inputText, "message 60")
        chat.chat.chatInteraction.update { $0.withUpdatedEffectiveInputState(ChatTextInputState(inputText: "new words")) }
        XCTAssertEqual(openSecond(chat).state.interfaceState.editState?.inputState.inputText, "new words")
        XCTAssertNil(openSecond(chat, hiddenFloor: now).state.interfaceState.editState)
        chat.chat.chatInteraction.cancelEditing(true)
        undo()
        XCTAssertNil(chat.state.interfaceState.editState)
        XCTAssertNil(openSecond(chat).state.interfaceState.editState)
        chat.click(showing: "from the phone")
        chat.chat.chatInteraction.beginEditingMessage(chat.write { $0.getMessage(EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 60)) })
        chat.chat.chatInteraction.update { $0.withUpdatedEffectiveInputState(ChatTextInputState(inputText: "new words")) }
        chat.phone(draft("later from the phone", at: now + 5))
        chat.delete(anna, [60])
        XCTAssertTrue(chat.reach { chat.text == "later from the phone\nnew words\nfrom the phone" }, chat.text)
    }

    func testUntouchedDraftSentFromThePhoneDoesNotComeBack() throws {
        let chat = try openAnna()
        chat.take(draft("begun on the phone", at: longAgo))
        chat.phone(nil)
        chat.leaveWindow(keeping: nil)
        chat.click(showing: "")
        XCTAssertNil(chat.stored())
    }

    func testStoredTextTypedHereSurvivesTheClearing() throws {
        for old in [nil, "from the phone"] {
            let chat = try openAnna(old.map { draft($0, at: longAgo) }), text = (old ?? "") + " typed on the Mac"
            chat.type(text)
            chat.leaveWindow(keeping: text)
            chat.clear(keeping: text)
            chat.leaveWindow(keeping: text)
        }
    }

    func testTextSurvivesTheClearingAfterAReturnToTheChat() throws {
        for isTyped in [true, false] {
            let chat = try openAnna(), text = isTyped ? "typed on the Mac" : "from the phone"
            chat.seed([boris], (1 ... 5).map { message($0, in: boris.id) })
            if isTyped { chat.type(text) } else { chat.take(draft(text, at: longAgo)) }
            chat.close()
            chat.open(boris)
            chat.close()
            chat.open(anna)
            chat.expectField(text)
            chat.clear(keeping: text)
            chat.leaveWindow(keeping: text)
        }
    }

    func testTextTypedHereSurvivesTheClearingAfterAReturnToTheTopic() throws {
        let (chat, direct, topics) = try makeDirect()
        chat.pick(0, of: topics)
        chat.type("typed on the Mac")
        chat.pick(1, of: topics)
        chat.pick(0, of: topics)
        XCTAssertEqual(chat.text, "typed on the Mac")
        chat.phone(nil, in: direct.id, topic: topics[0])
        chat.click(showing: "typed on the Mac")
        chat.leaveWindow()
        XCTAssertEqual(topics.map { chat.stored(in: direct.id, topic: $0)?.text }, ["typed on the Mac", nil])
    }

    func testTextTypedBelowAndInScheduledMessagesSurvivesTheClearing() throws {
        for isBelow in [true, false] {
            let chat = try openAnna(), below = chat.chat.chatInteraction
            chat.add([message(1, in: anna.id, namespace: Namespaces.Message.ScheduledCloud, flags: [])])
            if isBelow { chat.type("typed on the Mac"); chat.leaveWindow() }
            chat.open(anna, mode: .scheduled)
            if isBelow { chat.expectField("typed on the Mac"); chat.phone(nil) } else { chat.type("typed on the Mac") }
            chat.close()
            chat.click()
            XCTAssertEqual(below.presentation.interfaceState.inputState.inputText, "typed on the Mac")
            chat.leaveWindow()
            if !isBelow {
                chat.clear()
                XCTAssertEqual(below.presentation.interfaceState.inputState.inputText, "typed on the Mac")
                chat.leaveWindow()
            }
            XCTAssertEqual(chat.stored()?.text, "typed on the Mac")
        }
    }

    private func openTypedAndCleared() throws -> OpenChat {
        let chat = try openAnna()
        chat.type("typed on the Mac")
        chat.leaveWindow(keeping: "typed on the Mac")
        chat.clear(keeping: "typed on the Mac")
        return chat
    }

    func testStoredTextSurvivesTheClearingAClickAndQuittingOrAnAccountSwitch() throws {
        for isQuitting in [true, false] {
            let chat = try openTypedAndCleared(), interaction = chat.chat.chatInteraction
            if interaction.hasUnsavedDraft { isQuitting ? interaction.saveState(until: .now() + 2) : chat.chat.windowKeyChanged(false) }
            chat.pause()
            XCTAssertEqual(chat.stored()?.text, "typed on the Mac")
        }
    }

    func testCaptionSurvivesTheClearingAfterAPhoneDraft() throws {
        let chat = try openAnna(), interaction = chat.chat.chatInteraction
        chat.take(draft("from the phone", at: longAgo))
        chat.leaveWindow()
        chat.clear(keeping: "")
        interaction.setSendWindowText { ChatTextInputState(inputText: "caption typed on the Mac") }
        chat.leaveWindow(keeping: "caption typed on the Mac")
        chat.clear()
        XCTAssertEqual(chat.stored()?.text, "caption typed on the Mac")
        interaction.saveState(until: .now() + 2)
        chat.pause()
        XCTAssertEqual(chat.stored()?.text, "caption typed on the Mac")
    }

    func testPhoneDraftWaitsForAnOpenArticle() throws {
        let chat = try openAnna(), interaction = chat.chat.chatInteraction
        XCTAssertEqual(chat.chat.arrowKeyAction(forward: true), .invoked)
        interaction.setRichTextDraft(InstantPage(blocks: [.paragraph(.plain("an article"))], media: [:], isComplete: true, rtl: false, url: "", views: nil), persist: false)
        addTeardownBlock { interaction.setRichTextDraft(nil, persist: false) }
        chat.pause()
        chat.phone(draft("from the phone", at: now))
        chat.click(showing: "")
        XCTAssertEqual(chat.stored()?.text, "from the phone")
        XCTAssertEqual([chat.chat.arrowKeyAction(forward: true), chat.chat.editOrScrollHistory(command: false)], [.rejected, .rejected])
        interaction.setRichTextDraft(nil, persist: false)
        chat.click(showing: "from the phone")
        XCTAssertEqual(chat.chat.arrowKeyAction(forward: true), .rejected)
    }

    func testMovedCursorAndPinsLeaveAPhoneDraftUntouched() throws {
        let changes: [(String, (ChatInterfaceState) -> ChatInterfaceState)] = [
            ("cursor", { $0.withUpdatedInputState($0.inputState.withUpdatedRange(0 ..< 3)) }),
            ("pins", { $0.withAddedDismissedPinnedIds([EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 3)]) }),
            ("link place", { $0.withUpdatedLinkBelowMessage(false) }),
            ("caption", { $0.withUpdatedHideCaption(true) }),
        ]
        for (name, change) in changes {
            let chat = try openAnna()
            chat.take(draft("from the phone", at: longAgo))
            chat.chat.chatInteraction.update { $0.updatedInterfaceState(change) }
            chat.pause()
            chat.leaveWindow()
            chat.click()
            chat.clear(keeping: "", name)
            chat.leaveWindow()
            XCTAssertNil(chat.stored(), name)
        }
    }

    func testFormattedPhoneDraftFollowsItsClearing() throws {
        func content(_ text: String, _ entities: [(Range<Int>, MessageTextEntityType)]) -> SynchronizeableChatInputState.Content {
            .textEntities(text: text, entities: entities.map { MessageTextEntity(range: $0.0, type: $0.1) })
        }
        let drafts: [(String, SynchronizeableChatInputState.Content)] = [
            ("bold", content("from the phone", [(0 ..< 4, .Bold)])),
            ("bold and italic", content("from the phone", [(0 ..< 8, .Bold), (3 ..< 10, .Italic)])),
            ("code", content("from the phone", [(5 ..< 8, .Code)])),
            ("spoiler", content("from the phone", [(5 ..< 8, .Spoiler)])),
            ("quote", content("from\nthe phone", [(0 ..< 4, .BlockQuote(isCollapsed: false))])),
            ("link", content("see https://telegram.org now", [(4 ..< 24, .Url)])),
            ("text link", content("from the phone", [(5 ..< 8, .TextUrl(url: "https://telegram.org"))])),
            ("new lines", content("from the phone\n\n", [])),
            ("spaces", content("  from the phone  ", [])),
            ("emoji", content("from 😀 the :) phone -- ok", [])),
        ]
        for (name, content) in drafts {
            let chat = try openAnna(), phone = draft("", at: longAgo, content: content)
            chat.take(phone)
            chat.leaveWindow()
            chat.click()
            chat.clear(keeping: "", name)
        }
    }

    func testStoredTextIsWrittenOnceAfterTheClearing() throws {
        let first = try openTypedAndCleared(), second = openSecond(first)
        let kept = first.stored(), syncs = first.syncs()
        XCTAssertEqual(kept?.text, "typed on the Mac")
        for _ in 1 ... 2 {
            for chat in [first, second] {
                chat.pause(1.1)
                chat.click()
                chat.leaveWindow()
            }
        }
        XCTAssertEqual(first.stored(), kept)
        XCTAssertEqual(first.syncs(), syncs)
    }

    func testTextWrittenAfterTheClearingKeepsThePlaceInTheHistory() throws {
        let chat = try openAnna()
        chat.resize(width: 600, height: 400)
        chat.scrollAndSettle(by: 1_000)
        chat.typeAndLeave("typed on the Mac")
        let place = try XCTUnwrap(chat.storedScroll())
        chat.clear()
        XCTAssertEqual(chat.stored()?.text, "typed on the Mac")
        XCTAssertEqual(chat.storedScroll(), place)
    }

    func testPhoneDraftChangedHereSurvivesTheClearing() throws {
        for (changes, leaves) in [(["from the phone and the Mac"], true), (["changed", "from the phone"], true), (["", "from the phone"], false), (["from the phone and the Mac", "from the phone"], false)] {
            let chat = try openAnna()
            chat.take(draft("from the phone", at: longAgo))
            for text in changes {
                chat.type(text)
                if leaves { chat.leaveWindow() }
            }
            chat.clear(keeping: changes.last)
            chat.leaveWindow(keeping: changes.last)
        }
    }

    func testTextTypedHereSurvivesTheClearingOfTheSameTextFromThePhone() throws {
        let chat = try openAnna()
        chat.typeAndLeave("the same text")
        chat.phone(draft("the same text", at: now))
        chat.click()
        chat.clear(keeping: "the same text")
        chat.leaveWindow(keeping: "the same text")
    }

    func testStoredTextTypedHereSurvivesTheClearingABusyFieldAndLeavingTheChat() throws {
        let sixty = EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 60), ways: [(String, (OpenChat) -> Void)] = [
            ("edit", { chat in chat.chat.chatInteraction.beginEditingMessage(chat.write { $0.getMessage(sixty) }) }),
            ("forward", { $0.chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedForwardMessageIds([sixty]) } } }),
            ("another chat", { chat in
                chat.seed([boris], (1 ... 5).map { message($0, in: boris.id) })
                chat.open(boris)
            }),
            ("chat closes", { $0.close() }),
            ("app quits", { $0.chat.chatInteraction.saveState(until: .now() + 2) }),
        ]
        for (index, (name, way)) in ways.enumerated() {
            let chat = try openAnna()
            chat.typeAndLeave("typed on the Mac")
            if index < 2 { way(chat) }
            chat.phone(nil)
            index < 2 ? chat.click() : way(chat)
            chat.pause()
            XCTAssertEqual(chat.stored()?.text, "typed on the Mac", name)
        }
    }

    func testStoredTextTypedHereSurvivesTheClearingAndASwitchToAnotherTopic() throws {
        let (chat, direct, topics) = try makeDirect()
        chat.pick(0, of: topics)
        chat.typeAndLeave("typed on the Mac")
        chat.phone(nil, in: direct.id, topic: topics[0])
        chat.pick(1, of: topics)
        XCTAssertEqual(chat.text, "")
        chat.leaveWindow()
        XCTAssertEqual(topics.map { chat.stored(in: direct.id, topic: $0)?.text }, ["typed on the Mac", nil])
        chat.pick(0, of: topics)
        XCTAssertEqual(chat.text, "typed on the Mac")
    }

    func testPhoneDraftReplacesStoredTextAndFollowsItsClearing() throws {
        let chat = try openAnna()
        chat.typeAndLeave("typed on the Mac")
        chat.take(draft("from the phone", at: now))
        chat.clear(keeping: "")
        chat.leaveWindow(keeping: nil)
    }

    func testStoredTextSentFromHereDoesNotComeBackAfterTheClearing() throws {
        for old in [nil, draft("sent", at: longAgo)] {
            let chat = try openAnna(old)
            if old == nil {
                chat.typeAndLeave("sent")
            }
            chat.type("")
            chat.clear(keeping: "")
            chat.leaveWindow(keeping: nil)
        }
    }

    func testAnOfferComesBackWithItsTextUntilTheTextIsSent() throws {
        for offer in [nil, offer(500, date: 1_900_000_000)] {
            let (chat, direct, topics) = try makeDirect()
            chat.pick(0, of: topics)
            chat.type("a post")
            chat.suggest(offer)
            chat.pick(1, of: topics)
            XCTAssertNil(chat.offer)
            chat.close()
            chat.open(direct)
            chat.pick(0, of: topics)
            XCTAssertEqual(chat.text, "a post")
            XCTAssertEqual(chat.offer, offer)
            chat.chat.chatInteraction.sendMessage(false, nil, nil)
            XCTAssertTrue(chat.reach { chat.text.isEmpty && chat.sent.first?.text == "a post" })
            XCTAssertEqual(chat.sent.first?.suggestPostAttribute, offer?.attribute)
            chat.leaveWindow()
            XCTAssertNil(chat.offer)
            XCTAssertNil(chat.stored(in: direct.id, topic: topics[0]))
        }
    }

    func testAnOfferFollowsThePhoneWithItsText() throws {
        let chat = try openAnna(draft("old", at: longAgo, price: 50))
        XCTAssertEqual(chat.offer, offer(50))
        for (date, price) in zip((longAgo + 1)..., [70, nil, 90] as [Int64?]) {
            chat.take(draft("new \(date)", at: date, price: price))
            XCTAssertEqual(chat.offer, price.map { offer($0) })
        }
        chat.clear(keeping: "")
        XCTAssertNil(chat.offer)
    }

    func testAnOfferStaysWithATextThatStaysAndWithoutAText() throws {
        for (text, phone) in [("old", nil), ("", nil), ("", "from the phone")] {
            let chat = try openAnna(draft(text, at: longAgo))
            chat.suggest(offer(50))
            chat.leaveWindow()
            chat.phone(phone.map { draft($0, at: now) })
            chat.click(showing: text)
            XCTAssertEqual(chat.offer, offer(50))
        }
    }

    func testAnEditLeavesTheOfferOfTheDraft() throws {
        let id = EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 60)
        for (mode, price) in [(nil, 50), (.edit(id), 50), (.suggest(id), 50), (.edit(id), nil), (.suggest(id), nil)] as [(ChatInterfaceState.ChannelSuggestPost.Mode?, Int64?)] {
            let old = draft("old", at: longAgo, price: price), chat = try openAnna(old), second = openSecond(chat), syncs = chat.syncs()
            chat.chat.chatInteraction.beginEditingMessage(chat.write { $0.getMessage(id) })
            if let mode { chat.suggest(.init(amount: nil, date: 100, mode: mode)) }
            chat.leaveWindow()
            XCTAssertEqual(chat.stored(), old)
            XCTAssertEqual(chat.syncs(), syncs)
            XCTAssertEqual(second.offer, price.map { offer($0) })
            second.typeAndLeave("newer")
            XCTAssertEqual(chat.offer?.mode, mode ?? price.map { _ in .new })
            chat.chat.chatInteraction.cancelEditing()
            XCTAssertEqual(chat.text, "newer")
            XCTAssertEqual(chat.offer, price.map { offer($0) })
        }
    }

    func testReplyChosenHereWithoutTextFollowsTheClearing() throws {
        let chat = try openAnna()
        chat.chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedReplyMessageId(reply(to: 60)) } }
        chat.leaveWindow()
        XCTAssertEqual(chat.stored()?.replySubject, reply(to: 60))
        chat.clear()
        XCTAssertNil(chat.state.interfaceState.replyMessageId)
        XCTAssertNil(chat.stored())
    }

    func testTextTypedWhileTheStoredDraftIsReadStays() throws {
        let chat = try openAnna(draft("old", at: longAgo))
        chat.phone(draft("from the phone", at: now))
        chat.chat.chatInteraction.readStoredDraft {
            chat.type("typed on the Mac")
            return true
        }
        chat.pause()
        XCTAssertEqual(chat.text, "typed on the Mac")
        chat.leaveWindow(keeping: "typed on the Mac")
    }

    func testTheDraftAndTheRecordingOfAGroupGoOnInItsSupergroup() throws {
        let group = makeChatTestGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(30)), title: "Club", participantCount: 3)
        let provider = LoomAsk.presentProvider
        defer { LoomAsk.presentProvider = provider }
        for (count, own, text) in [(1, nil, "typed here"), (3, nil, "typed here"), (2, "own", "typed here\nown"), (0, nil, "typed here"), (0, "own", "typed here\nown")] {
            let chat = try makeChat(), upgraded = channel(31, .group(TelegramChannelGroupInfo(flags: [])), [])
            chat.seed([group, upgraded], [group.id, upgraded.id].flatMap { id in (1 ... 60).map { message($0, in: id) } })
            chat.open(group)
            chat.typeAndLeave("typed here", [.bold(0 ..< 5)])
            let windows = count == 2 ? [chat, openSecond(chat, group)] : [chat]
            if let own { chat.phone(draft(own, at: longAgo), in: upgraded.id) }
            if count == 0 { chat.close() }
            let syncs = chat.syncs(in: upgraded.id), recording = [1: ChatRecordingState(autohold: false), 3: RoundRecording(autohold: false)][count]
            var discard: (() -> Void)?
            LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in discard = { reply(LoomAsk.answer(button: "ok", checked: false)) } }
            if let recording { chat.chat.chatInteraction.update { $0.withRecordingState(recording) } }
            chat.update([makeChatTestGroup(id: group.id, title: "Club", participantCount: 3, supergroup: upgraded.id)])
            if count == 0 { chat.open(upgraded) }
            XCTAssertEqual(chat.reach(within: 1) { discard != nil }, count == 3)
            if count == 3 { XCTAssertEqual([chat.text, chat.state.recordingState === recording ? "" : "lost"], ["typed here", ""]) }
            discard?()
            chat.write { $0.updatePeerCachedData(peerIds: [upgraded.id]) { _, _ in CachedChannelData().withUpdatedMigrationReference(.init(maxMessageId: EngineMessage.Id(peerId: group.id, namespace: Namespaces.Message.Cloud, id: 60))) } }
            for window in windows {
                window.click()
                func shown() -> ChatInteraction? { ChatController<LoomMediaTestContext>.binding(window.navigation.controller)?.chatInteraction }
                XCTAssertTrue(chat.reach { shown()?.peerId == upgraded.id && shown()?.presentation.interfaceState.inputState.inputText == text }, "\(count) chats, \(own ?? "no") draft: \(shown()?.presentation.interfaceState.inputState.inputText ?? "none")")
                XCTAssertEqual(shown()?.presentation.interfaceState.inputState.messageTextEntities(), [.init(range: 0 ..< 5, type: .Bold)])
                XCTAssertTrue(shown()?.presentation.recordingState === (count == 3 ? nil : recording))
                XCTAssertEqual(recording?.isCancelled ?? false, count == 3)
            }
            chat.pause()
            XCTAssertEqual([chat.stored(in: group.id)?.text, chat.stored(in: upgraded.id)?.text], [nil, text])
            XCTAssertLessThanOrEqual(Int(chat.syncs(in: upgraded.id) - syncs), windows.count)
        }
    }

    func testFocusChangesLeaveAnUntouchedDraftAlone() throws {
        let page = InstantPage(blocks: [.paragraph(.bold(.plain("a list")))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        for old in [draft("untouched", at: longAgo), draft("a post", at: longAgo, price: 50), draft("", at: longAgo, content: .instantPage(page))] {
            let chat = try openAnna(old), syncs = chat.syncs()
            var dates: [Int32?] = []
            for isKey in [false, true, false] {
                chat.focus(isKey)
                chat.pause(1.1)
                dates.append(chat.stored()?.timestamp)
            }
            XCTAssertEqual(dates, [longAgo, longAgo, longAgo], old.text)
            XCTAssertEqual(chat.syncs() - syncs, 0, "syncs of \(old.text)")
            XCTAssertEqual(chat.stored()?.content, old.content)
            XCTAssertEqual(chat.stored()?.suggestedPost, old.suggestedPost)
        }
    }

    func testSecondWindowSharesWhatItWroteAndWhatItSent() throws {
        let forwarded = EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 59)
        for (text, isPending, caption, newer) in [("typed", false, nil, nil), ("typed", true, nil, nil), ("typed", false, "typedtyped", nil), ("typed", true, "typedtyped", nil), ("typed", false, "a caption", nil), ("typed", false, nil, "typed later"), ("", false, nil, nil)] {
            let first = try openAnna(), answered = text.isEmpty ? nil : reply(to: 60)
            first.chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedReplyMessageId(answered).withUpdatedForwardMessageIds([forwarded]) } }
            first.typeAndLeave(text)
            if isPending {
                first.add([message(61, in: anna.id, namespace: Namespaces.Message.Local, flags: .Unsent)])
                first.waitForSending(1)
            }
            let second = openSecond(first)
            second.typeAndLeave(text + text)
            first.focus(true)
            first.pause(1)
            XCTAssertEqual([first.text, first.stored()?.text ?? ""], [text + text, text + text])
            if let newer { first.type(newer) }
            if let caption {
                first.chat.chatInteraction.setSendWindowText { ChatTextInputState(inputText: caption) }
                first.typeAndLeave("")
                XCTAssertEqual(second.text, caption)
            }
            second.chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(.init()).withUpdatedReplyMessageId(nil).withUpdatedForwardMessageIds([]) } }
            second.leaveWindow()
            if caption == text + text { first.click() }
            if caption != nil {
                first.type(text + text)
                first.chat.chatInteraction.cancelSendWindow()
            }
            for chat in [first, second] { chat.click() }
            if isPending { first.pause(11) }
            XCTAssertEqual([first.text, second.text], [newer ?? "", newer ?? ""])
            XCTAssertEqual(first.state.interfaceState.replyMessageId, newer == nil ? nil : answered)
            XCTAssertEqual(first.state.interfaceState.forwardMessageIds, newer == nil ? [] : [forwarded])
            first.leaveWindow(keeping: newer)
        }
    }

    func testAForwardComesAlongIntoAWindowThatIsStillOpening() throws {
        let forwarded = [EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 59)]
        let article = InstantPage(blocks: [.paragraph(.plain("an article"))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        for (name, text, page, topic) in [("nothing stored", nil, nil, nil), ("stored", "", nil, nil), ("a draft", "old", nil, nil), ("an article", nil, article, nil), ("opened ahead", "", nil, 7), ("typed early", nil, nil, nil)] as [(String, String?, InstantPage?, Int64?)] {
            let first = try makeChat(), second = OpenChat(first.context)
            first.seed([anna], (1 ... 60).map { message($0, in: anna.id, thread: 7) })
            first.open(anna, topic: topic)
            let interaction = first.chat.chatInteraction, tracker: AccountViewTracker = first.context.account.viewTracker
            addTeardownBlock { second.close(); second.window.close(); interaction.setRichTextDraft(nil, persist: false) }
            if let text { first.typeAndLeave(text) }
            if let page { interaction.setRichTextDraft(page, persist: false) }
            interaction.update { $0.updatedInterfaceState { $0.withUpdatedForwardMessageIds(forwarded) } }
            second.push(anna, topic: topic, opening: tracker.aroundMessageOfInterestHistoryViewForLocation(.peer(peerId: anna.id, threadId: topic), count: 50, tag: nil, orderStatistics: [], additionalData: []) |> map { ($0.0, $0.1, nil) })
            let early = name == "typed early" ? name : nil
            if let early { second.type(early) }
            first.close()
            XCTAssertTrue(second.reach(within: 3) { !second.history.isEmpty && second.text == early ?? text ?? "" && (early != nil || second.forwards == forwarded) }, name)
            second.close()
            first.open(anna, topic: topic)
            XCTAssertTrue(first.text == early ?? text ?? "" && (early != nil || first.forwards == forwarded), name)
        }
    }

    func testPhotoWithACaptionLeavesWhatTheSecondWindowWroteMeanwhile() throws {
        let first = try openAnna(draft("old", at: longAgo)), second = openSecond(first)
        first.chat.chatInteraction.setSendWindowText { ChatTextInputState(inputText: "old") }
        first.type("")
        second.typeAndLeave("newer")
        first.chat.chatInteraction.setSendWindowText { nil }
        first.pause()
        XCTAssertEqual([first.text, second.text], ["", "newer"])
    }

    func testPhoneDraftOfATopicSurvivesAClick() throws {
        let chat = try makeChat(), forum = channel(54, .group(.init(flags: [])), .isForum)
        chat.seed([forum, anna], (1 ... 60).map { message($0, in: forum.id, thread: 7) })
        chat.phone(draft("general", at: longAgo), in: forum.id)
        chat.open(forum, topic: 7)
        XCTAssertEqual(chat.text, "")
        let phone = draft("from the phone", at: now - 100), syncs = chat.syncs(in: forum.id)
        chat.phone(phone, in: forum.id, topic: 7)
        chat.click(showing: "from the phone")
        XCTAssertEqual(chat.stored(in: forum.id, topic: 7), phone)
        XCTAssertEqual(chat.syncs(in: forum.id) - syncs, 0)
        XCTAssertEqual(chat.stored(in: forum.id), draft("general", at: longAgo))
    }

    func testPhoneDraftSurvivesASwitchToAnotherTopic() throws {
        let (chat, direct, topics) = try makeDirect(open: false)
        chat.phone(draft("second", at: longAgo), in: direct.id, topic: topics[1])
        chat.open(direct)
        chat.pick(0, of: topics)
        chat.phone(draft("from the phone", at: now), in: direct.id, topic: topics[0])
        chat.pick(1, of: topics)
        XCTAssertEqual(chat.text, "second")
        XCTAssertEqual(chat.stored(in: direct.id, topic: topics[0])?.text, "from the phone")
        chat.click()
        XCTAssertEqual(chat.stored(in: direct.id, topic: topics[1])?.timestamp, longAgo)
        chat.type("typed in the second")
        chat.pick(0, of: topics)
        XCTAssertEqual(chat.stored(in: direct.id, topic: topics[1])?.text, "typed in the second")
    }

    func testSameTextTypedInTwoTopicsIsStoredInBoth() throws {
        let (chat, direct, topics) = try makeDirect()
        for topic in topics.indices {
            chat.pick(topic, of: topics)
            XCTAssertEqual(chat.text, "")
            chat.type("ok")
        }
        chat.leaveWindow()
        XCTAssertEqual(topics.map { chat.stored(in: direct.id, topic: $0)?.text }, ["ok", "ok"])
    }

    func testDraftOfTheLeftTopicStaysOutOfTheNextOne() throws {
        let (chat, direct, topics) = try makeDirect(open: false), provider = LoomAsk.presentProvider, recording = ChatRecordingState(autohold: true)
        defer { LoomAsk.presentProvider = provider }
        for (topic, text) in zip(topics, ["first", "second"]) { chat.phone(draft(text, at: longAgo), in: direct.id, topic: topic) }
        chat.open(direct)
        chat.pick(0, of: topics)
        chat.expectField("first")
        MediaRecorderHooks.installChat()
        for button in ["cancel", "ok"] {
            var answer: (() -> Void)?
            LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in answer = { reply(LoomAsk.answer(button: button, checked: false)) } }
            chat.chat.chatInteraction.updateChatLocationThread(topics[1])
            chat.focus(true)
            chat.type("first, typed on")
            chat.chat.chatInteraction.update { $0.withRecordingState(recording) }
            XCTAssertTrue(chat.reach(within: 2) { answer != nil }, "nothing asked before \(button)")
            XCTAssertEqual(chat.state.chatLocation.threadId, topics[0])
            answer?()
        }
        XCTAssertTrue(chat.reach { recording.isCancelled && chat.state.chatLocation.threadId == topics[1] })
        chat.pause()
        XCTAssertEqual(chat.text, "second")
        XCTAssertEqual(topics.map { chat.stored(in: direct.id, topic: $0)?.text }, ["first, typed on", "second"])
    }

    func testUnfinishedEditReturnsOnlyToItsOwnTopic() throws {
        let (chat, direct, topics) = try makeDirect()
        for (step, id) in [Int32(40), 39, 40, 39].enumerated() {
            chat.pick(step % 2, of: topics)
            XCTAssertEqual(chat.state.interfaceState.editState?.message.id.id, step < 2 ? nil : id)
            chat.chat.chatInteraction.beginEditingMessage(chat.write { $0.getMessage(EngineMessage.Id(peerId: direct.id, namespace: Namespaces.Message.Cloud, id: id)) })
        }
    }

    func testTextTypedHereSurvivesThePhone() throws {
        let cases: [(name: String, old: String?, phone: String?)] = [
            ("over an empty field", nil, "from the phone"), ("over an old draft", "old", "from the phone"), ("after the phone sent it", "old", nil),
        ]
        for item in cases {
            let chat = try openAnna(item.old.map { draft($0, at: longAgo) }), text = (item.old ?? "") + " typed on the Mac"
            chat.type(text)
            chat.phone(item.phone.map { draft($0, at: now) })
            XCTAssertEqual(chat.text, text, item.name)
            let syncs = chat.syncs()
            chat.leaveWindow()
            chat.click()
            XCTAssertEqual(chat.text, text, item.name)
            XCTAssertEqual(chat.stored()?.text, text, item.name)
            XCTAssertGreaterThan(chat.syncs(), syncs, item.name)
        }
    }

    func testEveryChangeMadeHereIsStoredOnAFocusChange() throws {
        let changes: [(name: String, change: (OpenChat) -> Void, isStored: (SynchronizeableChatInputState?) -> Bool)] = [
            ("erased", { $0.type("") }, { $0 == nil }),
            ("bold", { $0.type("old", [.bold(0 ..< 3)]) }, { $0?.entities.map(\.type) == [.Bold] }),
            ("reply", { chat in
                chat.chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedReplyMessageId(reply(to: 60)) } }
            }, { $0?.replySubject?.messageId.id == 60 && $0?.text == "old" }),
        ]
        for item in changes {
            let chat = try openAnna(draft("old", at: longAgo)), syncs = chat.syncs()
            item.change(chat)
            chat.leaveWindow()
            XCTAssertTrue(item.isStored(chat.stored()), item.name)
            XCTAssertGreaterThan(chat.syncs(), syncs, item.name)
        }
    }

    func testFocusChangeAndClosingStoreThePlaceInTheHistory() throws {
        let chat = try openAnna(draft("old", at: longAgo))
        chat.resize(width: 600, height: 400)
        chat.scrollAndSettle(by: 1_000)
        chat.leaveWindow(keeping: "old")
        let place = try XCTUnwrap(chat.storedScroll())
        weak var closed = chat.chat.chatInteraction
        chat.close()
        XCTAssertTrue(chat.reach { closed == nil }, "a closed chat saves once more when it is released")
        XCTAssertFalse(chat.reach(within: 0.3) { chat.storedScroll() != place })
    }

    func testStoredTextSurvivesTheClearingOfAMessageSentFromHere() throws {
        let id = EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Local, id: 61)
        for isTyped in [true, false] {
            let chat = try openAnna()
            if isTyped {
                chat.typeAndLeave("next")
            } else {
                chat.take(draft("next", at: longAgo))
            }
            chat.add([message(61, in: anna.id, namespace: Namespaces.Message.Local, flags: .Unsent)])
            chat.waitForSending(1)
            chat.phone(nil)
            chat.write { $0.updateMessage(id, update: { _ in .update(message(61, in: anna.id, flags: [])) }) }
            chat.waitForSending(0)
            chat.click(showing: "next")
            XCTAssertEqual(chat.stored()?.text, "next")
            chat.clear()
            chat.expectField(isTyped ? "next" : "")
        }
    }

    func testTextChangedRightAfterAClickDoesNotComeBack() throws {
        for text in ["", "new"] {
            let chat = try openAnna(draft("old", at: longAgo))
            chat.focus(true)
            chat.typeAndLeave(text)
            XCTAssertEqual(chat.text, text)
            XCTAssertEqual(chat.stored()?.text ?? "", text)
        }
    }

    func testPhoneDraftWaitsForTheMessageBeingSent() throws {
        let chat = try openAnna(draft("being sent", at: longAgo))
        chat.phone(draft("from the phone", at: now))
        chat.focus(true)
        _ = chat.chat.nextTransaction.swap({})
        chat.pause()
        XCTAssertEqual(chat.text, "being sent")
        XCTAssertEqual(chat.stored()?.text, "from the phone")
        XCTAssertNotNil(chat.chat.nextTransaction.swap(nil))
        chat.click(showing: "from the phone")
    }

    func testReplySentFromThePhoneLeavesTheField() throws {
        for (text, isOpen) in [("old", true), ("", true), ("", false)] {
            let old = draft(text, at: longAgo, reply: reply(to: 60)), chat = try openAnna(isOpen ? nil : old)
            if isOpen { chat.take(old) }
            XCTAssertEqual(chat.state.interfaceState.replyMessageId, reply(to: 60))
            chat.clear(keeping: "")
            XCTAssertNil(chat.state.interfaceState.replyMessageId, "after \"\(text)\"")
            chat.take(draft("from the phone", at: now))
            XCTAssertEqual(chat.stored()?.text, "from the phone")
        }
    }

    func testPhoneDraftDoesNotJoinAForwardChosenHere() throws {
        let chat = try openAnna(), phone = draft("from the phone", at: now - 100)
        func forward(_ ids: [Int32]) {
            chat.chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedForwardMessageIds(ids.map { EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: $0) }) } }
        }
        forward([60])
        chat.phone(phone)
        chat.click(showing: "")
        chat.leaveWindow()
        XCTAssertEqual(chat.stored(), phone)
        XCTAssertEqual(chat.state.interfaceState.forwardMessageIds.map(\.id), [60])
        forward([])
        chat.click(showing: "from the phone")
    }

    func testPhoneDraftStaysOutOfAChatHiddenAfterAClick() throws {
        let chat = try openAnna()
        chat.phone(draft("from the phone", at: now))
        chat.focus(true)
        chat.chat.chatInteraction.hiddenChatsFloor = now
        chat.pause()
        XCTAssertEqual(chat.text, "")
        chat.click(showing: "")
        chat.chat.chatInteraction.hiddenChatsFloor = nil
        chat.click(showing: "from the phone")
    }

    func testShowingAPhoneDraftDoesNotTellThePeerWeAreTyping() throws {
        let typings = Atomic<Int>(value: 0), chat = try makeChat(), group = channel(62, .group(.init(flags: [])), [])
        OfflineRequests.received = { request in
            if String(describing: request.metadata).contains("setTyping"), request.payload.range(of: Data([62, 0, 0, 0, 0, 0, 0, 0])) != nil { _ = typings.modify { $0 + 1 } }
        }
        addTeardownBlock { OfflineRequests.received = nil }
        chat.seed([group, anna], (1 ... 60).map { message($0, in: group.id) })
        chat.open(group)
        chat.take(draft("from the phone", at: now), in: group.id)
        chat.pause(1)
        XCTAssertEqual(typings.with { $0 }, 0)
        chat.type("typed on the Mac")
        XCTAssertTrue(chat.reach(within: 2) { typings.with { $0 } > 0 })
    }

    func testPhoneDraftAppearsOnReturnFromAnotherPage() throws {
        let chat = try openAnna(), below = chat.chat
        chat.seed([boris], (1 ... 5).map { message($0, in: boris.id) })
        chat.open(boris)
        chat.phone(draft("from the phone", at: now))
        chat.close()
        XCTAssertTrue(chat.reach(within: 2) { below.chatInteraction.presentation.interfaceState.inputState.inputText == "from the phone" })
        XCTAssertEqual(chat.stored()?.text, "from the phone")
    }
}
