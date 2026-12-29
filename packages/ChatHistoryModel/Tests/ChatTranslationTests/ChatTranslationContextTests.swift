@_spi(Testing) import AccountTestSupport
import Foundation
import InAppSettings
import SwiftSignalKit
@_spi(Testing) import TelegramCore
import XCTest
@testable import ChatTranslation

final class ChatTranslationContextTests: XCTestCase {
    private typealias State = ChatLiveTranslateContext.State

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let german = ["Guten Morgen! Der Nebel über dem Hafen ist heute besonders dicht.", "Die erste Fähre fährt deshalb erst um zehn Uhr.", "Ich habe frische Brötchen für alle mitgebracht."]
    private let server = TranslationServer()
    private var offline: OfflineAccount!
    private var available = true

    override func tearDown() {
        offline = nil
        OfflineAccount.removeAccountDirectory(root)
        super.tearDown()
    }

    private func id(_ id: Int32) -> EngineMessage.Id { EngineMessage.Id(peerId: OfflineAccount.chatId, namespace: Namespaces.Message.Cloud, id: id) }

    private func open(premium: Bool = true, messages: Int32 = 12, flags: CachedGroupFlags = []) throws {
        let own = TelegramUser(id: OfflineAccount.ownId, accessHash: nil, firstName: "Own", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: premium ? [.isPremium] : [],
                               emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let group = TelegramGroup(id: OfflineAccount.chatId, title: "Hafenrunde", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
        let stored = messages == 0 ? [] : (1 ... messages).map { index in
            EngineTestStoreMessage(id: id(index), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: index, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                                   authorId: group.id, text: german[Int(index) % german.count], attributes: [], media: [])
        }
        offline = try OfflineAccount.open(at: root.path, server: server) { transaction in
            transaction.updatePeersInternal([own, group]) { $1 }
            transaction.updatePeerCachedData(peerIds: [group.id]) { _, _ in CachedGroupData().withUpdatedFlags(flags) }
            _ = transaction.addMessages(stored, location: .UpperHistoryBlock)
            transaction.closeHistoryRange(peerId: group.id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max - 1)
        }
    }

    private func context(visibleHistory: Signal<[EngineRawMessage], NoError>? = nil, requestFailed: @escaping (Bool) -> Void = { _ in }) -> ChatLiveTranslateContext {
        let environment = ChatTranslationEnvironment(engine: TelegramEngine(account: offline.account), accountManager: offline.manager, language: .single("en"), currentLanguage: { "en" },
                                                     isAvailable: { [available] in available }, requestFailed: requestFailed)
        return ChatLiveTranslateContext(peerId: OfflineAccount.chatId, environment: environment, visibleHistory: visibleHistory)
    }

    private func enabled(requestFailed: @escaping (Bool) -> Void = { _ in }) throws -> ChatLiveTranslateContext {
        let context = context(requestFailed: requestFailed)
        try state(context, "offer") { $0.canTranslate }
        context.toggleTranslate()
        try state(context, "on") { $0.translate }
        return context
    }

    private func requests(_ count: Int) -> [TranslationServer.Request] {
        let deadline = Date().addingTimeInterval(10)
        while server.requests.count < count, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        return server.requests
    }

    private func requestedIds(_ count: Int) -> [[Int32]] {
        requests(count).compactMap { if case let .messages(ids) = $0.subject { return ids } else { return nil } }
    }

    private func first<T>(_ signal: Signal<T, NoError>, _ what: String = "value", line: UInt = #line) throws -> T {
        let received = expectation(description: "\(what), line \(line)")
        var result: T?
        let disposable = (signal |> take(1) |> deliverOnMainQueue).start(next: {
            result = $0
            received.fulfill()
        })
        defer { disposable.dispose() }
        wait(for: [received], timeout: 10)
        return try XCTUnwrap(result, line: line)
    }

    @discardableResult private func state(_ context: ChatLiveTranslateContext, _ what: String, line: UInt = #line, where accepts: @escaping (State) -> Bool) throws -> State {
        try first(context.state |> filter(accepts), what, line: line)
    }

    private func messages(_ ids: ClosedRange<Int32>) throws -> [EngineRawMessage] {
        let ids = ids.map(id)
        return try first(TelegramEngine(account: offline.account).withStoredData { data in ids.compactMap(data.message) })
    }

    private func settings(_ update: @escaping (BaseApplicationSettings) -> BaseApplicationSettings) throws {
        _ = try first(updateBaseAppSettingsInteractively(accountManager: offline.manager, update))
    }

    func testAForeignChatOffersTranslationAndRemembersItsLanguage() throws {
        try open()
        let offered = try state(context(), "offer") { $0.canTranslate }
        XCTAssertEqual(offered.from, "de")
        XCTAssertEqual(offered.to, "en")
        XCTAssertFalse(offered.translate)
        XCTAssertFalse(offered.paywall)
        XCTAssertEqual(try first(chatDictationLanguage(engine: TelegramEngine(account: offline.account), peerId: OfflineAccount.chatId)), "de")
        XCTAssertEqual(server.requests, [])
    }

    func testTheChoiceIsKeptForTheNextVisit() throws {
        try open()
        let context = context()
        try state(context, "offer") { $0.canTranslate }
        context.translate(toLang: "fr")
        try state(context, "French") { $0.translate && $0.to == "fr" }
        context.setTone(.formal)
        try state(context, "tone") { $0.tone == .formal }
        let next = try state(self.context(), "next visit") { $0.canTranslate }
        XCTAssertTrue(next.translate)
        XCTAssertEqual(next.to, "fr")
        XCTAssertEqual(next.tone, .formal)
    }

    func testVisibleMessagesAreRequestedOnceAndTheirTranslationIsStored() throws {
        try open()
        server.answer = { request in
            guard case let .messages(ids) = request.subject else { return nil }
            return .texts(ids.map { "Message \($0)" })
        }
        let context = try enabled(), visible = try messages(1 ... 3)
        context.translate(visible)
        context.translate(visible)
        let loading = try state(context, "loading") { $0.result.count == 3 }
        XCTAssertTrue(loading.result.values.allSatisfy { $0 == .loading(toLang: "en") })
        let translated = try first(TelegramEngine(account: offline.account).combinedView(keys: [.messages(Set(visible.map(\.id)))]) |> mapToSignal { view -> Signal<[EngineRawMessage], NoError> in
            let stored = ((view.views.values.first as? EngineRawMessagesView)?.messages.values).map(Array.init) ?? []
            return stored.count == 3 && stored.allSatisfy { $0.attributes.hasTranslationAttribute(toLang: "en", poll: $0.media.first as? TelegramMediaPoll) } ? .single(stored.sorted { $0.id < $1.id }) : .complete()
        }, "stored translation")
        XCTAssertEqual(translated.map { $0.attributes.translationAttribute(toLang: "en")?.text }, ["Message 1", "Message 2", "Message 3"])
        context.translate(translated)
        try state(context, "complete") { $0.result.values.allSatisfy { $0 == .complete(toLang: "en") } }
        XCTAssertEqual(requests(1), [.init(subject: .messages([3, 2, 1]), language: "en")])
    }

    func testARefusedTranslationIsSaidOnceAndTheBarGoesBack() throws {
        try open()
        server.answer = { _ in .failure("INPUT_TEXT_TOO_LONG") }
        let said = expectation(description: "said")
        let context = try enabled(requestFailed: { limited in XCTAssertFalse(limited); said.fulfill() })
        context.translate(try messages(1 ... 2))
        wait(for: [said], timeout: 10)
        XCTAssertTrue(try state(context, "back") { !$0.translate }.result.isEmpty)
        server.answer = nil
        context.toggleTranslate()
        try state(context, "on again") { $0.translate }
        context.translate(try messages(1 ... 3))
        try state(context, "second request") { $0.result.count == 3 }
        XCTAssertEqual(requestedIds(2), [[2, 1], [3, 2, 1]])
    }

    func testALongListGoesInBatchesOfTwentyFromTheNewest() throws {
        try open(messages: 45)
        let context = try enabled()
        context.translate(try messages(1 ... 45))
        try state(context, "every message") { $0.result.count == 45 }
        XCTAssertEqual(requestedIds(3), [Array((26 ... 45).reversed()), Array((6 ... 25).reversed()), Array((1 ... 5).reversed())])
    }

    func testAnotherLanguageStartsOver() throws {
        try open()
        let context = try enabled(), visible = try messages(1 ... 2)
        context.translate(visible)
        try state(context, "English") { $0.result.count == 2 }
        context.translate(toLang: "fr")
        XCTAssertTrue(try state(context, "French") { $0.to == "fr" }.result.isEmpty)
        context.setTone(.formal)
        try state(context, "tone") { $0.tone == .formal }
        context.translate(visible)
        try state(context, "French request") { $0.result.count == 2 }
        XCTAssertEqual(requests(2), [.init(subject: .messages([2, 1]), language: "en"), .init(subject: .messages([2, 1]), language: "fr", tone: TranslationTone.formal.rawValue)])
        context.toggleTranslate()
        XCTAssertTrue(try state(context, "off") { !$0.translate }.result.isEmpty)
    }

    func testStoredTranslationsAreNotRequestedAgain() throws {
        try open()
        let context = try enabled(), stored = try messages(1 ... 2)
        context.translate([stored[0].withUpdatedAttributes([TranslationMessageAttribute(text: "The first ferry leaves at ten.", entities: [], toLang: "en")]), stored[1]])
        let state = try state(context, "both") { $0.result.count == 2 }
        XCTAssertEqual(state.result[.Key(id: id(1), toLang: "en")], .complete(toLang: "en"))
        XCTAssertEqual(state.result[.Key(id: id(2), toLang: "en")], .loading(toLang: "en"))
        XCTAssertEqual(requestedIds(1), [[2]])
    }

    func testATranscriptIsTranslatedByItsText() throws {
        try open()
        server.answer = { request in request.subject == .texts(["Bis morgen am Hafen, ich bringe die Karte mit."]) ? .texts(["See you tomorrow at the harbour."]) : nil }
        let context = try enabled()
        let voice = try messages(1 ... 1)[0].withUpdatedAttributes([AudioTranscriptionMessageAttribute(id: 1, text: "Bis morgen am Hafen, ich bringe die Karte mit.", isPending: false, didRate: false, error: nil)])
        context.translateTranscription([voice, voice])
        let state = try state(context, "transcript") { $0.transcriptionResult.values.contains { $0.text != nil } }
        XCTAssertEqual(state.transcriptionTranslationResult(for: voice, accountPeerId: OfflineAccount.ownId), .complete(toLang: "en", text: "See you tomorrow at the harbour."))
        XCTAssertEqual(server.requests.count, 1)
    }

    func testAFailedSummaryIsReportedOnceAndCanBeAskedAgain() throws {
        try open()
        server.answer = { _ in .failure("FLOOD_WAIT_30") }
        let failed = expectation(description: "failure")
        var errors: [Bool] = []
        let context = context {
            XCTAssertTrue(Thread.isMainThread)
            errors.append($0)
            failed.fulfill()
        }
        try state(context, "offer") { $0.canTranslate }
        let message = try messages(1 ... 1)[0]
        context.summarize(message)
        context.summarize(message)
        wait(for: [failed], timeout: 10)
        XCTAssertEqual(errors, [true])
        XCTAssertTrue(try first(context.state).summarizeResult.isEmpty)

        server.answer = { _ in .texts(["Fog over the harbour"]) }
        let completed = expectation(description: "summary")
        let disposable = context.summarizeCompleted.start(next: { id in
            XCTAssertEqual(id, message.id)
            completed.fulfill()
        })
        context.summarize(message)
        wait(for: [completed], timeout: 10)
        disposable.dispose()
        XCTAssertEqual(try state(context, "summary") { !$0.summarizeResult.isEmpty }.summarizeResult, [.Key(id: message.id): .complete(toLang: "en")])
        XCTAssertEqual(try messages(1 ... 1)[0].attributes.summarizeAttribute?.summaryForLang("en")?.text, "Fog over the harbour")
        XCTAssertEqual(server.requests, Array(repeating: .init(subject: .summary(1), language: "en"), count: 2))
    }

    func testWithoutPremiumTheBarLeadsToThePaywallUntilItWasClosedOnce() throws {
        try open(premium: false)
        let context = context()
        XCTAssertTrue(try state(context, "offer") { $0.canTranslate }.paywall)
        context.translate(toLang: "fr")
        XCTAssertFalse(try state(context, "French") { $0.to == "fr" }.translate)
        context.translate(try messages(1 ... 3))
        context.enablePaywall()
        XCTAssertFalse(try state(context, "hidden bar") { !$0.canTranslate }.translate)
        XCTAssertEqual(server.requests, [])
    }

    func testSettingsAndTheServerCanHideTheBar() throws {
        try open()
        let context = context()
        try state(context, "offer") { $0.canTranslate }
        try settings { $0.with(\.doNotTranslate, ["de"]) }
        try state(context, "ignored language") { !$0.canTranslate }
        try settings { $0.with(\.doNotTranslate, []) }
        try state(context, "offer again") { $0.canTranslate }
        try settings { $0.with(\.translateChats, false) }
        try state(context, "switched off") { !$0.canTranslate }
        try settings { $0.with(\.translateChats, true) }
        try state(context, "switched on") { $0.canTranslate }
        _ = try first(TelegramEngine(account: offline.account).messages.debugApplySampleUpdates { $0.updatePeerCachedData(peerIds: [OfflineAccount.chatId]) { _, _ in CachedGroupData().withUpdatedFlags([.translationHidden]) } } |> map { _ in () } |> then(.single(())))
        try state(context, "hidden for this chat") { !$0.canTranslate }
    }

    func testAnUnavailableServiceNeverOffersTranslation() throws {
        try open()
        available = false
        let context = context()
        let offered = expectation(description: "offer")
        offered.isInverted = true
        let disposable = (context.state |> filter { $0.canTranslate }).start(next: { _ in offered.fulfill() })
        wait(for: [offered], timeout: 0.5)
        disposable.dispose()
    }

    func testHiddenHistoryIsTranslatedWithoutTouchingTheStoredChoice() throws {
        try open(messages: 11)
        let context = context(visibleHistory: .single(try messages(1 ... 11)))
        XCTAssertEqual(try state(context, "offer") { $0.canTranslate }.from, "de")
        context.translate(toLang: "fr")
        try state(context, "French") { $0.translate && $0.to == "fr" }
        let ordinary = try state(self.context(), "ordinary chat") { $0.canTranslate }
        XCTAssertEqual(ordinary.to, "en")
        XCTAssertFalse(ordinary.translate)
    }

    func testAPollIsSentAndShownWithItsOptions() throws {
        let options = ["Segelboot 🙂", "Fähre"].enumerated().map { TelegramMediaPollOption(text: $1, entities: [MessageTextEntity(range: 0 ..< 5, type: .Bold)], opaqueIdentifier: Data([UInt8($0)]), date: nil, addedBy: nil) }
        let poll = TelegramMediaPoll(pollId: EngineMedia.Id(namespace: Namespaces.Media.CloudPoll, id: 1), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Welches Boot?", textEntities: [], options: options,
                                     correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: 7, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false), isClosed: false,
                                     deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        let (text, entities) = poll.textForTranslation
        XCTAssertEqual(text, "Welches Boot?\n\n🔘 Segelboot 🙂\n🔘 Fähre")
        XCTAssertEqual(entities.map { (text as NSString).substring(with: NSRange(location: $0.range.lowerBound, length: $0.range.count)) }, ["Segel", "Fähre"])

        let translated = poll.translated(TranslationMessageAttribute(text: "Which boat?", entities: [], additional: [.init(text: "Sailing boat", entities: []), .init(text: "Ferry", entities: [])], toLang: "en"))
        XCTAssertEqual(translated.text, "Which boat?")
        XCTAssertEqual(translated.options.map(\.text), ["Sailing boat", "Ferry"])
        XCTAssertEqual(translated.options.map(\.opaqueIdentifier), options.map(\.opaqueIdentifier))
        XCTAssertEqual(translated.results.totalVoters, 7)
        let incomplete = poll.translated(TranslationMessageAttribute(text: "Which boat?", entities: [], additional: [.init(text: "Ferry", entities: [])], toLang: "en"))
        XCTAssertEqual(incomplete.options.map(\.text), options.map(\.text))
    }
}
