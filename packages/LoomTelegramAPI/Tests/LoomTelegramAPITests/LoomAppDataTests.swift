import LoomCompiler
import LoomCore
import LoomTelegram
@testable import LoomTelegramAPI
import XCTest

func loomFixture(_ name: String) throws -> String {
    let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
    return try String(contentsOf: directory.appendingPathComponent(name + ".loom"), encoding: .utf8)
}

final class LoomAppDataTests: XCTestCase {
    func testTransferWaitsForReceiptAfterRelease() {
        var progress = LoomTransferProgress(registered: false)
        XCTAssertNil(progress.receipt(.missing))
        XCTAssertEqual(progress.submitted(uncertain: true), [.submitted, .uncertain])
        XCTAssertNil(progress.receipt(.pending))
        XCTAssertEqual(progress.submitted(uncertain: false), [])
        XCTAssertEqual(progress.release(), .released)
        XCTAssertFalse(progress.finished)
        XCTAssertEqual(progress.receipt(.confirmed), .confirmed)
        XCTAssertNil(progress.receipt(.confirmed))
        XCTAssertTrue(progress.finished)
    }

    func testReceiptBeforeSubmissionSuppressesPendingNotice() {
        var progress = LoomTransferProgress(registered: true)
        XCTAssertEqual(progress.receipt(.confirmed), .confirmed)
        XCTAssertFalse(progress.finished)
        XCTAssertEqual(progress.submitted(uncertain: true), [.submitted])
        XCTAssertEqual(progress.release(), .released)
        XCTAssertTrue(progress.finished)
    }

    func testLostFailedOrSwitchedTransferCannotConfirm() {
        for receipt in [LoomTransferProgress.Receipt.missing, .failed, .walletChanged] {
            var progress = LoomTransferProgress(registered: true)
            XCTAssertEqual(progress.receipt(receipt), receipt == .walletChanged ? .walletChanged : nil)
            XCTAssertNil(progress.receipt(.confirmed))
            XCTAssertFalse(progress.finished)
            XCTAssertEqual(progress.release(), .released)
            XCTAssertNil(progress.release())
            XCTAssertTrue(progress.finished)
        }
    }

    private final class FakeBackend: LoomAppDataBackend {
        var premiumObserver: ((Bool) -> Void)?
        func observePremium(_ update: @escaping (Bool) -> Void) -> () -> Void {
            premiumObserver = update
            update(false)
            return { [weak self] in self?.premiumObserver = nil }
        }

        let hub = LoomAppDataHub()
        var emitters: [String: (LoomAppDataUpdate) -> Void] = [:]
        var started: [String] = []
        var cancelled: [String] = []
        var performed: [String] = []
        var presented: [String] = []
        var store: [String: Value] = ["rtf": .bool(false), "fontSize": .int(13), "sending": .string("enter")]
        var settingObservers: [String: [(Int, (Value) -> Void)]] = [:]
        var observerId = 0
        var settingStarts = 0
        var values: [LoomAppDataRead: Value] = [:]
        var scopes: [LoomAppDataScope] = []
        var written: [[Value]] = []

        func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
            let read = request.operation, key = ([request.operation.rawValue] + request.values.map(\.text)).joined(separator: "|")
            started.append(key)
            emitters[key] = emit
            if let value = values[read] { emit(LoomAppDataUpdate(value, native: key)) }
            return { [weak self] in
                self?.cancelled.append(key)
                self?.emitters[key] = nil
            }
        }

        func present(_ native: Any, for call: LoomCall) { if let key = native as? String { presented.append(key) } }

        func setting(_ key: String) -> LoomAppSetting? {
            let kind: LoomAppSetting.Kind
            switch key {
            case "rtf", "media.group_attachments", "input.channel_hashtag_used", "emoji.suggest": kind = .bool
            case "fontSize": kind = .int(10...20, step: 1)
            case "sending": kind = .choice(["enter", "cmdEnter"])
            case "battery": kind = .int(10...100, step: 10)
            case "keys": kind = .subset(["video", "gif", "blur"])
            default: return nil
            }
            return LoomAppSetting(key, kind, observe: { [weak self] update in
                guard let self else { return {} }
                settingStarts += 1
                observerId += 1
                let id = observerId
                settingObservers[key, default: []].append((id, update))
                update(store[key] ?? .null)
                return { [weak self] in self?.settingObservers[key]?.removeAll { $0.0 == id } }
            }, write: { [weak self] value in
                guard let self else { return }
                store[key] = value
                for (_, observer) in settingObservers[key] ?? [] { observer(value) }
            })
        }

        func perform(_ request: LoomActionRequest, _ call: LoomCall) {
            performed.append(([request.operation.rawValue] + request.values.map(\.text)).joined(separator: "|"))
        }

        func write(_ request: LoomWriteRequest, _ call: LoomCall) {
            written.append([.string(request.operation.rawValue)] + request.values)
            switch request.fields {
            case .prepareFeeException: call.reply(["token": "once", "revenue": 4])
            case .bidStatus(let gift): call.reply(["giftId": gift, "active": true, "hasVariants": true, "bidPeerId": "27"])
            case .revokeConferenceLink: call.reply("replacement")
            case .createBot: call.reply("901")
            case .importContact: call.reply("100")
            case .convertToBroadcastGroup: call.fail("failed")
            case .loginWidgetRefresh: call.reply(["domain": "example.com", "bot": "Bot"])
            case .loginWidgetVerify: call.reply(.bool(true))
            case .loginWidgetAccept: call.reply(["status": "accepted", "url": "https://example.com/ok"])
            case .authApplyLanguage: call.reply(.bool(true))
            default: call.reply()
            }
        }
    }

    private var writeSource: String { get throws { try loomFixture("Writes") } }
    private let backend = FakeBackend()

    private func drainMainQueue(flushing runtime: LoomRustSession? = nil, passes: Int = 3) {
        for _ in 0..<passes {
            let drained = expectation(description: "main queue drained")
            DispatchQueue.main.async { drained.fulfill() }
            wait(for: [drained], timeout: 5)
        }
        _ = runtime?.flush()
    }

    private func libraries(_ backend: FakeBackend, only: LoomAppDataScope? = nil) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        LoomAppData.install(libraries, qrMatrix: { ["payload": .string($0)] }, formatPhone: { "formatted " + $0 }, backend: { _, scope in
            backend.scopes.append(scope)
            return only == nil || only == scope ? backend : nil
        })
        return libraries
    }

    private func runtime(_ backend: FakeBackend, libraries: LoomLibraries? = nil, source: String? = nil) throws -> LoomRustSession {
        let libraries = libraries ?? self.libraries(backend)
        let document = try LoomCompiler.compile(source ?? loomFixture("Account"), libraries: libraries, trust: .app)
        let runtime = LoomRustSession(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func dataRuntime(_ values: [LoomAppDataRead: Value] = [:], source: String) throws -> LoomRustSession {
        backend.values = values
        return try runtime(backend, source: source)
    }

    private func sampleValues() -> [LoomAppDataRead: Value] {
        Dictionary(uniqueKeysWithValues: LoomAppDataRead.allCases.filter { $0 != .setting }.map {
            ($0, ["read": .string($0.rawValue), "revision": 1])
        })
    }

    private let slots: [(String, LoomAppDataRead)] = [
        ("me", .me), ("connection", .connection), ("limits", .limits), ("config", .config), ("stars", .stars), ("peer", .peer), ("chat", .chat),
        ("ton", .ton), ("mainPeer", .mainPeer), ("history", .history), ("unread", .unread), ("chatPage", .chatPage),
        ("message", .message), ("receipt", .receipt), ("chatList", .chats), ("folderList", .folders), ("contactList", .contacts), ("directory", .directory), ("location", .location),
        ("theme", .theme), ("locale", .locale), ("info", .info),
    ]

    func testMissingGiftAndSharePeersClearLegacySourcesWithoutStartingBackend() throws {
        let backend = FakeBackend()
        let registry = libraries(backend)
        for (library, name) in [("gifts", "inventory"), ("peers", "shareStyle")] {
            XCTAssertEqual(registry.function("\(library).\(name)", kind: .source)?.arity, 1...1)
            registry.declare(LoomLibrary(name: library, summary: "", functions: [LoomFunction(name, kind: .source, summary: "")]))
            let source = "import \(library)\nstate data = false from \(library).\(name)()\nText(\"\")"
            let screen = try runtime(backend, libraries: registry, source: source)
            XCTAssertEqual(screen.value(of: "data"), .null)
        }
        XCTAssertTrue(backend.started.isEmpty)
    }

    func testShareStyleAndMedia() throws {
        try exercise([(.inventory, #""42""#, ["ready": true, "collections": [["id": 7]], "gifts": [["key": "a"]]]),
                      (.shareStyle, "42", ["theme": ["kind": "gift", "id": "55"], "backdrops": []])],
                     actions: [#"peers.stageShareStyle(["kind": "gift", "giftId": "55", "gifts": ["55"], "emoji": []])"#, "peers.saveShareStyle()"])
        let symbol: Value = ["id": "9007199254740993"]
        let style: Value = ["kind": "emoji", "emoji": [["text": "🎉"], symbol], "gifts": []]
        XCTAssertEqual(LoomShareStyle(style)?.emoji, [.text("🎉"), .custom(9007199254740993)])
        XCTAssertNil(LoomAppDataAction.stageShareStyle.normalized([["kind": "emoji", "emoji": .list(Array(repeating: symbol, count: 7)), "gifts": []]]))
        XCTAssertNil(LoomAppDataAction.stageShareStyle.normalized([["kind": "gift", "giftId": "?", "gifts": [], "emoji": []]]))
        XCTAssertNil(LoomAppDataRead.shareStyle.normalized(["invalid"]))
        XCTAssertNil(LoomAppDataAction.saveShareStyle.normalized([true]))
    }

    func testAttachmentControlArguments() {
        XCTAssertNil(LoomAttachmentCommand.decode("app.replaceAttachment", []))
        XCTAssertNil(LoomAttachmentCommand.decode("app.replaceAttachment", [1]))
        guard case .replaceAttachment("row")? = LoomAttachmentCommand.decode("app.replaceAttachment", ["row"]) else { return XCTFail() }
        guard case .deleteAttachment("row")? = LoomAttachmentCommand.decode("app.deleteAttachment", ["row"]) else { return XCTFail() }
        XCTAssertNil(LoomAttachmentCommand.decode("app.setAttachmentSpoiler", [2, true]))
        XCTAssertNil(LoomAttachmentCommand.decode("app.reorderAttachments", ["1", 2]))
        XCTAssertNil(LoomAttachmentCommand.decode("app.positionCaption", ["above"]))
        XCTAssertNotNil(LoomAttachmentCommand.decode("app.setAttachmentSpoiler", [.null, true]))
        XCTAssertNotNil(LoomAttachmentCommand.decode("app.setAttachmentSpoiler", ["id", false]))
        XCTAssertNotNil(LoomAttachmentCommand.decode("app.openSendMenu", ["choice", "anchor", [], false, ""]))
    }

    func testEmojiWindowAndRecentMutations() throws {
        try exercise([(.emojiWindow, "", ["ready": true, "packs": []])],
                     actions: [#"account.setEmojiStatus("saved", "1_99")"#, "stickers.moreEmoji()", "stickers.clearRecentEmoji()", #"stickers.forgetAnimatedEmoji("1_99")"#,
                               #"stickers.forgetEmoji("👍")"#, #"stickers.setSkinTone("👍", nil, "")"#])
        XCTAssertNil(LoomAppDataAction.setEmojiStatus.normalized(["", "1_99"]))
        XCTAssertNil(LoomAppDataAction.setEmojiStatus.normalized(["saved", "1_bad"]))
        XCTAssertNil(LoomAppDataAction.forgetAnimatedEmoji.normalized(["abc_12"]))
        XCTAssertNil(LoomAppDataAction.setSkinTone.normalized(["", .null, ""]))
        XCTAssertEqual(LoomReadRequest(.emojiFound, ["cat", ["🐈"], ["🐈"], true])?.values, ["cat", ["🐈"], ["🐈"], true])
        let hostedReads: [(LoomAppDataRead, String)] = [
            (.stickerGrid, "stickerGrid"), (.featuredState, "stickerGrid"), (.stickerCategories, "stickerGrid"), (.stickerRestriction, "stickerGrid"),
            (.emojiWindow, "emojiWindow"), (.emojiCatalog, "emojiMedia"), (.loadSets, "stickerMedia"), (.setContents, "stickerMedia"),
            (.composer, "stickerMedia"), (.savedGifs, "pickerMedia"), (.gifRestriction, "pickerMedia"),
            (.emojiKeywords, "entertainment"), (.emojiFound, "entertainment"),
            (.attachmentDraft, "attachmentDraft"), (.channelMembers, "channelMembers"),
            (.reactionNotifications, "notifications"), (.notificationPreferences, "notifications"), (.notificationCategory, "notifications"),
            (.notificationException, "notifications"), (.notificationSounds, "notifications"), (.sessions, "sessions"), (.session, "sessions"), (.webSessions, "sessions"),
            (.inviteLink, "invites"), (.inviteLinks, "invites"), (.inviteLinkDetails, "invites"), (.joinRequests, "invites"),
            (.businessHours, "business"), (.businessRecipients, "business"), (.businessMessage, "business"), (.searchBots, "business"), (.greetingSticker, "business"),
            (.viewerStats, "storyViewers"), (.viewers, "storyViewers"), (.audienceNames, "storyPost"), (.albumStories, "storyAlbum"), (.mediaPanel, "storyMedia"), (.mediaGrid, "storyMedia"), (.languages, "language"), (.blockedPeers, "blockedPeople"),
            (.speech, "transcription"), (.proxySettings, "proxy.connections"), (.proxyServers, "proxy.connections"), (.proxyPreview, "proxy.editor"), (.proxyPing, "proxy.offer"),
            (.lockdown, "lockdown"), (.lockdownPrivacy, "lockdown"),
            (.folderCounts, "folder.sharing"), (.invitations, "folder.sharing"), (.linkPeers, "folder.sharelink"),
        ]
        for (read, host) in hostedReads { XCTAssertEqual(read.hostKey, host, read.rawValue) }
        XCTAssertEqual(LoomAppDataRead.allCases.filter { $0.hostKey != nil && $0.route != .scoped }, [])
        XCTAssertEqual([LoomAppDataRead.storyViewer, .storyComposer, .storyMentions, .webAppPage, .webAppTabs, .webAppFind, .starsSubscription, .resaleFloor, .auction, .billing, .paymentCountries, .newsSettings, .newsInterests, .newsHiddenChannels].map(\.route), Array(repeating: .native, count: 14))
        let hostedActions: [(LoomAppDataAction, String)] = [
            (.searchStickers, "stickerGrid"), (.cancelStickerSearch, "stickerGrid"), (.retainStickerSearch, "stickerGrid"),
            (.removeRecentSticker, "stickerGrid"), (.favoriteSticker, "stickerGrid"), (.unfavoriteSticker, "stickerGrid"),
            (.setEmojiStatus, "emojiWindow"), (.setSkinTone, "emojiWindow"), (.forgetEmoji, "emojiWindow"),
            (.forgetAnimatedEmoji, "emojiWindow"), (.clearRecentEmoji, "emojiWindow"), (.moreEmoji, "emojiWindow"), (.chooseMedia, "emojiMedia"), (.copyEmoji, "emojiMedia"),
            (.deleteSet, "stickerMedia"), (.renameSet, "stickerMedia"), (.editSticker, "stickerMedia"), (.deleteSticker, "stickerMedia"), (.moveSticker, "stickerMedia"),
            (.searchGifs, "pickerMedia"), (.cancelGifSearch, "pickerMedia"), (.setGifSaved, "pickerMedia"),
            (.setFocusEmoji, "entertainment"), (.installSets, "entertainment"),
            (.prepareAttachments, "attachmentDraft"), (.sendAttachments, "attachmentDraft"),
            (.moreChannelMembers, "channelMembers"),
            (.checkNewPasscode, "passcodeForm"), (.verifyCurrentPasscode, "passcodeForm"), (.applyPasscode, "passcodeForm"), (.measurePasscode, "passcodeForm"),
            (.toggleNotification, "notifications"), (.setExceptionStories, "notifications"), (.removeExceptions, "notifications"), (.setNotificationTone, "notifications"), (.renameDevice, "sessions"), (.reloadSessions, "sessions"),
            (.moreInviteLinks, "invites"), (.reviewJoinRequest, "invites"),
            (.postStory, "storyPost"), (.savePostPreferences, "storyPost"), (.submitAlbumStories, "storyAlbum"), (.mediaLoadMore, "storyMedia"), (.removeLanguage, "language"), (.dismissLanguageSuggestion, "language"), (.toggleRTL, "language"),
            (.twoStepCheck, "twoStep"), (.twoStepSetPassword, "twoStep"), (.twoStepDisable, "twoStep"), (.twoStepReset, "twoStep"), (.loadBlockedPeers, "blockedPeople"),
            (.refreshSpeech, "transcription"), (.setSpeechSelection, "transcription"), (.setSpeechVariant, "transcription"), (.setSpeechLiveText, "transcription"), (.setSpeechLocalTranscription, "transcription"), (.downloadSpeechModel, "transcription"), (.pauseSpeechModel, "transcription"), (.deleteSpeechModels, "transcription"), (.importProxyClipboard, "proxy.connections"), (.connectProxy, "proxy.connections"), (.editProxy, "proxy.connections"), (.saveProxy, "proxy.editor"), (.copyProxyLink, "proxy.editor"), (.addProxy, "proxy.offer"),
            (.enableLockdown, "lockdown"), (.disableLockdown, "lockdown"), (.setLockdownRule, "lockdown"),
            (.confirmDissolve, "confirmSlider"), (.confirmSlide, "confirmSlider"), (.confirmInteracting, "confirmSlider"),
            (.openModel, "modelViewer"), (.showModelInFinder, "modelViewer"), (.saveModelAs, "modelViewer"),
            (.leaveFolder, "folder.sharing"),
        ]
        for (action, host) in hostedActions { XCTAssertEqual(action.hostKey, host, action.rawValue) }
        XCTAssertEqual([LoomAppDataWrite.installSet, .createInviteLink, .setBusinessMessage, .setChatbot, .createBusinessLink, .applyLanguage, .unblock, .setContactsOnly].map(\.hostKey), ["stickerGrid", "invites", "business", "business", "business", "language", "blockedPeople", "lockdown"])
        for write in [LoomAppDataWrite.setSessionTTL, .terminateOthers, .terminateSession, .setAcceptance, .removeWebSession, .removeAllWebSessions] { XCTAssertEqual(write.hostKey, "sessions", write.rawValue) }
        for write in [LoomAppDataWrite.joinFolderInvite, .exportLink, .removeLink] { XCTAssertEqual(write.hostKey, "folder.sharing", write.rawValue) }
        for write in [LoomAppDataWrite.editLink, .deleteLink] { XCTAssertEqual(write.hostKey, "folder.sharelink", write.rawValue) }
    }

    func testStatusEmojiUpdatesInPackOrderAndStopsWithTheScreen() throws {
        let runtime = try runtime(backend, source: loomFixture("StatusEmojiUpdatesInPackOrderAndStopsWithTheScreen"))
        XCTAssertEqual(runtime.value(of: "ids"), [])
        let emit = try XCTUnwrap(backend.emitters["stickers.statusEmoji"])
        emit(LoomAppDataUpdate(["777", "123"]))
        emit(LoomAppDataUpdate(["777", "123"]))
        XCTAssertEqual(runtime.value(of: "ids"), ["777", "123"])
        emit(LoomAppDataUpdate([]))
        XCTAssertEqual(runtime.value(of: "ids"), [])
        runtime.stopSources()
        XCTAssertEqual(backend.cancelled, ["stickers.statusEmoji"])
        XCTAssertNil(LoomAppDataRead.statusEmoji.normalized([1]))
        XCTAssertEqual(LoomAppDataRead.topicEmoji.normalized([]), [])
        XCTAssertNil(LoomAppDataRead.topicEmoji.normalized([1]))
    }

    private func exercise(_ reads: [(LoomAppDataRead, String, Value)], actions: [String] = [], writes: [String] = [],
                          file: StaticString = #filePath, line: UInt = #line) throws {
        let backend = FakeBackend()
        var statements: [String] = []
        for (index, read) in reads.enumerated() {
            backend.values[read.0] = read.2
            statements.append("state item\(index) = nil from \(read.0.rawValue)(\(read.1))")
        }
        let calls = actions + writes.map { "try { await \($0) } catch err {}" }
        let imports = Set((reads.map { $0.0.rawValue } + actions + writes).map { "import " + $0.prefix { $0 != "." } })
        let source = imports.sorted() + statements + ["on run() {"] + calls + ["}", "Text(\"\")"]
        let runtime = try runtime(backend, source: source.joined(separator: "\n"))
        for (index, read) in reads.enumerated() {
            XCTAssertEqual(runtime.value(of: "item\(index)"), read.2, read.0.rawValue, file: file, line: line)
        }
        XCTAssertTrue(runtime.handle("run"), file: file, line: line)
        drainMainQueue(passes: writes.count + 1)
        XCTAssertEqual(backend.performed.map { $0.prefix { $0 != "|" } }, actions.map { $0.prefix { $0 != "(" } }, file: file, line: line)
        XCTAssertEqual(backend.written.map { $0.first?.text }, writes.map { String($0.prefix { $0 != "(" }) }, file: file, line: line)
    }

    func testTopicSnapshotPreservesPeerFallbackAndUnreadChanges() throws {
        func item(_ count: Int) -> Value {
            LoomAppData.topic(id: 9007199254740993, key: "peer", index: 2, title: nil, peerTitle: "Name", media: "avatar",
                              pinnedIndex: 0, closed: false, muted: true, unreadCount: count, monochrome: false)
        }
        XCTAssertEqual(item(0), ["id": 9007199254740993, "key": "peer", "index": 2, "title": .null, "peerTitle": "Name", "media": "avatar",
                                 "pinnedIndex": 0, "closed": false, "muted": true, "unreadCount": 0, "monochrome": false])
        XCTAssertNotEqual(item(0), item(1))
    }

    func testSecretWordCommandsNeverAcceptText() throws {
        let state = LoomProtectedWordState(mode: .verify, fields: [.empty, .mnemonic, .unknown, .whitespace], importing: false,
            pending: false, authorizing: true, verified: false, pasteable: false, indices: [3, 7], mismatches: [1], suggestions: (2, 3))
        guard case let .record(fields) = state.value else { return XCTFail("Expected protected input metadata") }
        XCTAssertEqual(fields["words"], ["empty", "mnemonic", "unknown", "whitespace"])
        XCTAssertEqual(fields["suggestions"], ["index": 2, "chips": 3])
        try exercise([(.secretWords, "", state.value)],
            actions: ["app.wordCount(12)", "app.editWord(0)", "app.wordSuggestions(-1)", "app.applySuggestion(2, 3)",
                      "app.wordClipboard()", "app.pasteWords()", "app.pasteIntoWord(3)", "app.clearWords(0)", "app.submitWords()", "app.cancelWords()"])
        XCTAssertNil(LoomAppDataAction.editWord.normalized(["word"]))
        XCTAssertNil(LoomAppDataAction.applySuggestion.normalized([24, 1]))
        XCTAssertNil(LoomAppDataAction.applySuggestion.normalized([0, 4]))
        XCTAssertNil(LoomAppDataAction.submitWords.normalized([["word"]]))
        XCTAssertNil(LoomAppDataAction.clearWords.normalized([.int(Int.max)]))
    }

    func testStarLedgerAndPurchases() throws {
        try exercise([(.ledger, "", ["currency": "ton", "transactions": [["key": "tx", "paidImage": "media:paid"]],
                                              "subscriptions": [["key": "sub", "observedAt": 11, "renewDate": 10, "cancelled": true]]])],
                     actions: ["payments.ledgerNext()", "payments.subscriptionsNext()", #"payments.withdrawRevenue("wallet")"#,
                         "navigate.giftStars()", "navigate.starRevenue()", "navigate.starApps()", "navigate.affiliateProgram()",
                         #"navigate.starReceipt("tx", "row")"#, #"navigate.starSubscription("sub", "row")"#],
                     writes: [#"payments.purchaseStars("500")"#])
        XCTAssertNil(LoomAppDataAction.withdrawRevenue.normalized(["unknown"]))
        XCTAssertNil(LoomAppDataWrite.purchaseStars.normalized([]))
    }

    func testTransferOrderRevalidatesTheBalanceAtPreparation() {
        let order = LoomTransferOrder(address: "recipient", amount: 20, sendAll: true, comment: nil, encrypted: true, estimatedFee: 2)
        XCTAssertFalse(order.encrypted)
        XCTAssertEqual(order.funding(balance: nil), .insufficient)
        XCTAssertEqual(order.funding(balance: 19), .insufficient)
        XCTAssertEqual(order.funding(balance: 20), .ready)
        XCTAssertEqual(order.funding(balance: 21), .changed)
        let partial = LoomTransferOrder(address: "recipient", amount: 20, sendAll: false, comment: "invoice", encrypted: true, estimatedFee: 2)
        XCTAssertTrue(partial.encrypted)
        XCTAssertEqual(partial.funding(balance: 21), .ready)
    }

    func testTransferDraftQuotesAndAuthorization() throws {
        try exercise([(.transferDraft, "", ["balance": 10, "feeEstimate": ["fee": 1, "matchesRequest": true],
            "quota": ["available": true, "left": 2, "minimum": 4], "recipient": ["hasPeer": true, "peerId": "123"]])],
                     actions: ["payments.setTransferAmount(8, true)", "payments.submitTransfer()", "payments.cancelTransfer()",
                         "navigate.transferComment()", "navigate.transferDetails()", "navigate.transferPeer()", #"navigate.walletReceive("anchor")"#,
                         "app.prepareTransfer()", "app.launchTransfer(false)", "app.dismissTransfer()"])
        XCTAssertNil(LoomAppDataAction.setTransferAmount.normalized([-1, true]))
        XCTAssertNil(LoomAppDataAction.submitTransfer.normalized(["recipient"]))
    }

    func testBoundTransferConfirmationAndComments() throws {
        try exercise([(.transferReview, "", ["amount": 30, "canSign": true, "commentEncrypted": true,
            "explorerBase": "https://example.org/", "transactionHash": "abc",
            "details": ["party": ["kind": "telegramGift", "ownProfile": true], "accountId": "123"]])],
            actions: ["payments.checkFirstTransfer()", "payments.toggleEncryption()", #"payments.setTransferComment("")"#,
                      "payments.decryptComment()", "payments.confirmTransfer()", "app.openWallet()", "app.returnTransfer(true)",
                      #"navigate.sendToCounterparty("123", "")"#, "navigate.gramInfo(true)"])
        XCTAssertNil(LoomAppDataAction.confirmTransfer.normalized(["other"]))
        XCTAssertNil(LoomAppDataAction.decryptComment.normalized(["other"]))
        XCTAssertNil(LoomAppDataAction.setTransferComment.normalized([.string(String(repeating: "x", count: 5000))]))
    }

    func testCollectibleDetailsAndOwnershipActions() throws {
        try exercise([(.detail, "", ["mode": "quickLook", "converted": true, "profileSaved": false,
            "listing": ["currency": "ton", "value": 500], "fixedSale": true, "buyingForSelf": false,
            "menu": ["usesOnchainSale": true, "isListedOnchain": true, "manages": false]])],
            actions: [#"app.trackGiftMode("gift")"#, #"app.dismissGift("close")"#, #"app.acceptGiftDetail("done")"#, "gifts.toggleSaved()",
                      #"gifts.togglePin("current")"#, #"gifts.toggleWear("current")"#, #"navigate.transferGift("done")"#, "navigate.moveToGifts()",
                      "navigate.craftGift()", #"navigate.giftTrait("models")"#, #"navigate.giftValue("done")"#, "navigate.giftSender()",
                      #"navigate.giftAuthor("anchor")"#, #"navigate.giftPeer("owner")"#, "gifts.dropOriginal()", "navigate.giftSale()",
                      "navigate.editGiftSale(true)", "navigate.giftOffer()", #"navigate.giftTheme("done")"#],
            writes: ["gifts.nextUpgrade()", "gifts.unlist()", "gifts.upgrade(true)", "gifts.wear()"])
        XCTAssertNil(LoomAppDataWrite.upgradeGift.normalized(["false"]))
        XCTAssertNil(LoomAppDataWrite.unlist.normalized(["other"]))
    }

    func testSponsoredHistoryPreservesOpaqueIDsAndMediaFlag() {
        var received: [Data] = []
        let actions = LoomSponsoredActions(viewed: { received.append($0) }, opened: { id, media in
            XCTAssertTrue(media)
            received.append(id)
        }, removed: { received.append($0) })
        let ids = [Data([0, 254]), Data([255, 0]), Data([13, 0, 42])]
        actions.viewed(ids[0])
        actions.opened(ids[1], true)
        actions.removed(ids[2])
        XCTAssertEqual(received, ids)
    }

    func testBoundDraftSubmission() throws {
        try exercise([], actions: [#"messages.prepareDraft("prepared")"#, #"messages.commitDraft(1, "direct")"#,
                                  #"messages.commitDraft(2, "secretFallback")"#, #"messages.commitDraft(3, "stripFormatting")"#])
        XCTAssertNil(LoomAppDataAction.prepareDraft.normalized([""]))
        XCTAssertNil(LoomAppDataAction.commitDraft.normalized([0, "direct"]))
        XCTAssertNil(LoomAppDataAction.commitDraft.normalized([1, "unknown"]))
        XCTAssertNil(LoomAppDataAction.commitDraft.normalized([1, "direct", true]))
    }

    func testVisibleTransfersAndPlayback() throws {
        try exercise([(.transferStatus, #""slot", ["track"]"#, ["track": ["kind": "remote", "progress": 0, "changedAt": .null]])],
                     actions: [#"app.playMedia("slot", "track")"#, #"media.fetch("slot", "track")"#, #"media.cancel("slot", "track", false)"#])
        for session in ["", "slot"] { XCTAssertNotNil(LoomAppDataRead.transferStatus.normalized([.string(session), .list(["track"])])) }
        XCTAssertNil(LoomAppDataRead.transferStatus.normalized(["slot", .list(["a", "a"])]))
        XCTAssertNil(LoomAppDataRead.transferStatus.normalized(["slot", .list([1])]))
        XCTAssertNil(LoomAppDataRead.transferStatus.normalized(["slot", .list((0...256).map { .string(String($0)) })]))
        XCTAssertNil(LoomAppDataAction.playMedia.normalized(["slot"]))
        XCTAssertNil(LoomAppDataAction.playMedia.normalized(["slot", ""]))
    }

    func testPremiumSharesOnlyTheCurrentAccountFlag() throws {
        let backend = FakeBackend()
        let source = """
        import account
        state premium = false from account.isPremium()
        Text("")
        """
        let first = try runtime(backend, source: source)
        let second = try runtime(backend, source: source)
        XCTAssertEqual(backend.hub.starts, 1)
        XCTAssertEqual(first.value(of: "premium"), false)
        backend.premiumObserver?(true)
        XCTAssertEqual(first.value(of: "premium"), true)
        XCTAssertEqual(second.value(of: "premium"), true)
        XCTAssertEqual(LoomTelegramLibraries.registry().function("account.isPremium")?.access, .user)
    }

    func testBoundPlaybackAndMessageConsumption() throws {
        try exercise([(.mediaInfo, "", ["audioVoiceFlags": [false, true], "incoming": true, "supergroup": true, "own": false, "authorized": true]),
                      (.mediaExists, "", true), (.playbackState, #""media""#, ["phase": "playing", "current": 2, "duration": 5])],
                     actions: ["app.playMedia()", "messages.consumeMedia()", "app.stopMedia()", #"app.dissolveMedia("media", "close")"#, "app.releaseMedia()"])
        XCTAssertNil(LoomAppDataAction.consumeMedia.normalized(["anotherMessage"]))
        XCTAssertNil(LoomAppDataRead.mediaInfo.normalized([42]))
        XCTAssertNil(LoomAppDataRead.mediaExists.normalized([42]))
        XCTAssertNil(LoomAppDataAction.dissolveMedia.normalized(["", "close"]))
        XCTAssertNil(LoomAppDataAction.dissolveMedia.normalized(["media", 3]))
    }

    func testNewsFeedReadsActionsAndJoinWrite() throws {
        let libraries = LoomTelegramLibraries.registry()
        LoomAppData.install(libraries, newsPure: { name, args in
            if name == "newsList.menu" { return args.first?.asInt.map { .list([.int($0)]) } ?? .list([]) }
            if name == "newsHome.unreadCounts" { return .list([.int(3)]) }
            return .null
        }) { [backend] _, _ in backend }
        XCTAssertEqual(libraries.callPure("newsList.menu", [.int(7)]), .list([.int(7)]))
        XCTAssertEqual(libraries.callPure("newsHome.unreadCounts", []), .list([.int(3)]))
        backend.values = [.newsHomeState: ["mode": 1], .newsListRows: [], .newsSearchResults: ["attempt": 1]]
        let runtime = try runtime(backend, libraries: libraries, source: loomFixture("NewsFeeds"))
        _ = runtime.handle("act"); drainMainQueue(flushing: runtime)
        XCTAssertEqual(runtime.value(of: "menu"), .list([.int(7)]))
        XCTAssertEqual(runtime.value(of: "unread"), .list([.int(3)]))
        XCTAssertEqual(backend.performed.count, 25)
        XCTAssertEqual(backend.written, [["newsList.join", .int(7), .bool(true)]])
        XCTAssertNil(LoomAppDataAction.newsHomeSelectTab.normalized([2]))
        XCTAssertNil(LoomAppDataWrite.newsListJoin.normalized(["bad", true]))
    }

    func testEveryReadDeliversAndUpdates() throws {
        backend.values = sampleValues()
        let runtime = try runtime(backend)
        for (slot, read) in slots {
            XCTAssertEqual(runtime.value(of: slot), backend.values[read], slot)
        }
        XCTAssertEqual(runtime.value(of: "rtf"), .bool(false))
        XCTAssertEqual(runtime.value(of: "hidden"), .null)
        var label = ""
        runtime.root.forEachDescendant { element in
            if element.style.id == "rtf" { label = element.style.text }
        }
        XCTAssertEqual(label, "false formatted +1")
        XCTAssertEqual(Set(backend.started), [
            "account.me", "account.connection", "account.limits", "account.config|boosts", "account.stars", "peers.peer|42", "peers.chat|42",
            "account.ton", "chats.mainPeer|42", "messages.history|42|10|older", "chats.unread|42", "chats.page|1|200|older",
            "messages.get|42|7", "messages.receipt|42|7", "chats.list|1|200", "chats.folders", "contacts.list", "contacts.directory|true", "chats.location", "app.theme", "app.locale", "app.info",
        ])
        XCTAssertEqual(Set(backend.presented), Set(backend.started))

        for (slot, read) in slots {
            let key = try XCTUnwrap(backend.started.first { $0 == read.rawValue || $0.hasPrefix(read.rawValue + "|") })
            let updated = Value.record(["read": .string(read.rawValue), "revision": .int(2)])
            try XCTUnwrap(backend.emitters[key])(LoomAppDataUpdate(updated))
            _ = runtime.flush()
            XCTAssertEqual(runtime.value(of: slot), updated, slot)
        }

        runtime.set("peerId", .string("43"))
        _ = runtime.flush()
        XCTAssertTrue(backend.cancelled.contains("peers.peer|42"))
        XCTAssertTrue(backend.started.contains("peers.peer|43"))
        XCTAssertTrue(backend.started.contains("messages.get|43|7"))
    }

    func testPageArgumentsAndChangingCursor() throws {
        XCTAssertEqual(LoomAppDataRead.history.normalized([.int(42)]), [.string("42"), .int(50), .null])
        XCTAssertEqual(LoomAppDataRead.chatPage.normalized([]), [.int(0), .int(50), .null])
        XCTAssertNil(LoomAppDataRead.history.normalized([]))
        XCTAssertNil(LoomAppDataRead.chatPage.normalized([.int(-1)]))
        XCTAssertNil(LoomAppDataRead.unread.normalized([.bool(true)]))
        for read in [LoomAppDataRead.history, .chatPage] {
            XCTAssertNil(read.normalized([.int(42), .int(0)]))
            XCTAssertNil(read.normalized([.int(42), .int(5), .int(1)]))
            XCTAssertNil(read.normalized([.int(42), .int(5), .string(String(repeating: "x", count: 129))]))
        }
        backend.values[.history] = .record(["items": .list([.record(["id": .int(7)])]), "nextCursor": .string("next")])
        let runtime = try runtime(backend)
        XCTAssertEqual(runtime.value(of: "history"), backend.values[.history])
        runtime.set("cursor", .string("next"))
        _ = runtime.flush()
        XCTAssertEqual(Set(backend.cancelled), ["messages.history|42|10|older", "chats.page|1|200|older"])
        XCTAssertNotNil(backend.emitters["messages.history|42|10|next"])
        XCTAssertNotNil(backend.emitters["chats.page|1|200|next"])
        try XCTUnwrap(backend.emitters["chats.unread|42"])(LoomAppDataUpdate(.null))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "unread"), .null)
    }

    func testScreensShareOneSubscriptionPerKey() throws {
        backend.values = sampleValues()
        let libraries = libraries(backend)
        let first = try runtime(backend, libraries: libraries)
        let starts = backend.started.count
        let settingStarts = backend.settingStarts
        let second = try runtime(backend, libraries: libraries)
        XCTAssertEqual(backend.started.count, starts)
        XCTAssertEqual(backend.settingStarts, settingStarts)
        XCTAssertEqual(second.value(of: "peer"), first.value(of: "peer"))
        XCTAssertEqual(second.value(of: "rtf"), .bool(false))
        XCTAssertEqual(backend.hub.activeKeys, starts + 1)

        let updated = Value.record(["read": .string("peers.peer"), "revision": .int(3)])
        try XCTUnwrap(backend.emitters["peers.peer|42"])(LoomAppDataUpdate(updated))
        _ = first.flush()
        _ = second.flush()
        XCTAssertEqual(first.value(of: "peer"), updated)
        XCTAssertEqual(second.value(of: "peer"), updated)

        first.stopSources()
        XCTAssertTrue(backend.cancelled.isEmpty)
        second.stopSources()
        XCTAssertEqual(Set(backend.cancelled), Set(backend.started))
        XCTAssertEqual(backend.hub.activeKeys, 0)
        XCTAssertEqual(backend.hub.stops, backend.hub.starts)
    }

    func testClosingStopsBackendWorkAndNothingStartsUnread() throws {
        let libraries = libraries(backend)
        XCTAssertTrue(backend.started.isEmpty)
        _ = try runtime(backend, libraries: libraries, source: "import ui\nstate n = 0\nVStack { Text(\"\\(n)\") }")
        XCTAssertTrue(backend.started.isEmpty)
        XCTAssertEqual(backend.hub.activeKeys, 0)

        let runtime = try runtime(backend, libraries: libraries)
        XCTAssertEqual(backend.started.count, slots.count)
        XCTAssertEqual(backend.settingObservers["rtf"]?.count, 1)
        runtime.stopSources()
        XCTAssertEqual(Set(backend.cancelled), Set(backend.started))
        XCTAssertTrue(backend.emitters.isEmpty)
        XCTAssertEqual(backend.settingObservers["rtf"]?.count, 0)
        XCTAssertEqual(backend.hub.activeKeys, 0)

        let late = Value.record(["late": .bool(true)])
        backend.store["rtf"] = .bool(true)
        _ = runtime.flush()
        XCTAssertNotEqual(runtime.value(of: "me"), late)
        XCTAssertEqual(runtime.value(of: "rtf"), .bool(false))
    }

    func testDocumentsBelowAppTrustCannotReachTheLayer() throws {
        let source = try loomFixture("Account")
        backend.values = sampleValues()
        let libraries = libraries(backend)
        for trust in [LoomTrust.user, .untrusted] {
            XCTAssertThrowsError(try LoomCompiler.compile(source, libraries: libraries, trust: trust)) { error in
                XCTAssertTrue("\(error)".contains("needs app access"), "\(error)")
            }
            XCTAssertThrowsError(try LoomCompiler.compile("import settings\nstate v = nil from settings.get(\"rtf\")\nVStack { }", libraries: libraries, trust: trust))
            XCTAssertThrowsError(try LoomCompiler.compile("import ui\non go() { ui.copy(\"x\") }\nVStack { }", libraries: libraries, trust: trust))
        }

        let document = try LoomCompiler.compile(source, libraries: libraries, trust: .app)
        XCTAssertNotNil(libraries.violation(document, trust: .user))
        let runtime = LoomRustSession(document: document, libraries: libraries, trust: .user)
        runtime.activateSources()
        _ = runtime.handle("act")
        _ = runtime.handle("fire", [.string("rtf"), .bool(true)])
        _ = runtime.flush()
        XCTAssertTrue(backend.started.isEmpty)
        XCTAssertEqual(backend.settingStarts, 0)
        XCTAssertTrue(backend.performed.isEmpty)
        XCTAssertEqual(backend.store["rtf"], .bool(false))
        XCTAssertEqual(runtime.value(of: "me"), .null)

        let granted = libraries.granted(Set(LoomAppDataRead.allCases.map(\.rawValue) + LoomAppDataAction.allCases.map(\.rawValue) + ["settings.set"]))
        XCTAssertTrue(granted.libraries.isEmpty)
    }

    func testSuggestionPreferencesAcceptOnlyBooleanUpdates() throws {
        let runtime = try runtime(backend)
        for (key, value) in [("input.channel_hashtag_used", true), ("emoji.suggest", false)] {
            _ = runtime.handle("fire", [.string(key), .bool(value)])
            XCTAssertEqual(backend.store[key], .bool(value))
            _ = runtime.handle("fire", [.string(key), .string("invalid")])
            XCTAssertEqual(backend.store[key], .bool(value))
        }
    }

    func testSettingsWritesFollowTheAllowList() throws {
        let runtime = try runtime(backend)
        XCTAssertEqual(runtime.value(of: "rtf"), .bool(false))

        _ = runtime.handle("save", [.string("passcode"), .bool(true)])
        drainMainQueue(flushing: runtime)
        XCTAssertEqual(runtime.value(of: "result"), .string("passcode is not a setting documents may change"))
        XCTAssertNil(backend.store["passcode"])

        _ = runtime.handle("save", [.string("rtf"), .string("yes")])
        drainMainQueue(flushing: runtime)
        XCTAssertEqual(runtime.value(of: "result"), .string("yes is not a valid value for rtf"))
        XCTAssertEqual(backend.store["rtf"], .bool(false))

        _ = runtime.handle("fire", [.string("fontSize"), .int(99)])
        _ = runtime.handle("fire", [.string("sending"), .string("shiftEnter")])
        _ = runtime.handle("fire", [.string("unknown"), .int(1)])
        XCTAssertEqual(backend.store["fontSize"], .int(13))
        XCTAssertEqual(backend.store["sending"], .string("enter"))
        XCTAssertNil(backend.store["unknown"])

        _ = runtime.handle("save", [.string("rtf"), .bool(true)])
        drainMainQueue(flushing: runtime)
        XCTAssertEqual(runtime.value(of: "result"), .string("saved"))
        XCTAssertEqual(backend.store["rtf"], .bool(true))
        XCTAssertEqual(runtime.value(of: "rtf"), .bool(true))

        _ = runtime.handle("fire", [.string("fontSize"), .double(15)])
        _ = runtime.handle("fire", [.string("sending"), .string("cmdEnter")])
        _ = runtime.handle("fire", [.string("media.group_attachments"), .bool(false)])
        XCTAssertEqual(backend.store["fontSize"], .int(15))
        XCTAssertEqual(backend.store["sending"], .string("cmdEnter"))
        XCTAssertEqual(backend.store["media.group_attachments"], .bool(false))

        _ = runtime.handle("fire", [.string("fontSize"), .string("16")])
        _ = runtime.handle("fire", [.string("battery"), .int(35)])
        _ = runtime.handle("fire", [.string("battery"), .int(110)])
        _ = runtime.handle("fire", [.string("keys"), .list([.string("video"), .string("sound")])])
        _ = runtime.handle("fire", [.string("keys"), .string("video")])
        XCTAssertEqual(backend.store["fontSize"], .int(15))
        XCTAssertNil(backend.store["battery"])
        XCTAssertNil(backend.store["keys"])
        _ = runtime.handle("fire", [.string("battery"), .int(40)])
        _ = runtime.handle("fire", [.string("keys"), .list([.string("blur"), .string("video"), .string("blur")])])
        XCTAssertEqual(backend.store["battery"], .int(40))
        XCTAssertEqual(backend.store["keys"], .list([.string("video"), .string("blur")]))
        XCTAssertNil(LoomAppData.write([.string("rtf"), .bool(false)], backend: backend))
        XCTAssertEqual(LoomAppData.write([.string("rtf"), .bool(false)], backend: nil), "no account")
    }

    func testActionsAndWritesNormaliseAndDropMalformedCalls() throws {
        let actRuntime = try runtime(backend)
        _ = actRuntime.handle("act")
        XCTAssertEqual(backend.performed, [
            "navigate.peer|42", "navigate.message|42|7", "navigate.url|tg://settings",
            "chats.mute|42|-1", "chats.mute|42|0", "chats.archive|42|true",
            "ui.copy|text|", "ui.share|https://t.me/telegram",
        ])

        let runtime = try runtime(backend, source: writeSource)
        let entity: Value = .record(["type": .string("bold"), "offset": .int(0), "length": .int(4)])
        _ = runtime.handle("add", [.int(42), .string("Ada"), .string("1415"), .string("yes"), .list([entity])])
        _ = runtime.handle("add", [.string("x"), .string("Ada"), .string(""), .bool(false), .null])
        _ = runtime.handle("add", [.string("42"), .string(""), .string(""), .bool(false), .null])
        _ = runtime.handle("add", [.string("42"), .string("Ada"), .string(""), .bool(false), .list([.record(["type": .string("bold"), "offset": .int(-1), "length": .int(2)])])])
        _ = runtime.handle("importPhone", [.record(["firstName": .string("Ada"), "phone": .string("+44 20")])])
        _ = runtime.handle("importPhone", [.record(["firstName": .string("Ada"), "phone": .string("")])])
        _ = runtime.handle("convert", [.string("-100")])
        _ = runtime.handle("tag", [.record(["builtin": .string("👍"), "extra": .int(1)]), .string("")])
        _ = runtime.handle("tag", [.record(["custom": .string("5435957248314579621")]), .string("To Do")])
        _ = runtime.handle("tag", [.record(["stars": .bool(false)]), .string("x")])
        _ = runtime.handle("tagNow", [.record(["stars": .bool(true)])])
        _ = runtime.handle("factCheck", [.string("-100"), .int(7), .string("Taken in 2019"), .list([entity])])
        _ = runtime.handle("factCheck", [.string("-100"), .int(0), .string("x"), .null])
        _ = runtime.handle("factCheck", [.string("-100"), .int(7), .string(""), .null])
        _ = runtime.handle("removeFactCheck", [.string("-100"), .string("7")])
        _ = runtime.handle("removeFactCheck", [.string("-100"), .int(-7)])
        _ = runtime.handle("autoremove", [.string("42"), .int(86400)])
        _ = runtime.handle("autoremove", [.string("42"), .int(-1)])
        _ = runtime.handle("pins", [.int(42), .list([.string("99"), .int(11)])])
        _ = runtime.handle("pins", [.int(42), .list([.int(11), .int(11)])])
        _ = runtime.handle("pins", [.int(42), .list([.int(0)])])
        _ = runtime.handle("pins", [.int(42), .list([.string("invalid")])])
        _ = runtime.handle("direct", [.int(42), .bool(true), .int(500)])
        _ = runtime.handle("direct", [.int(42), .bool(true), .int(-1)])
        _ = runtime.handle("direct", [.int(42), .string("yes"), .int(1)])
        _ = runtime.handle("clear", [.string("42"), .bool(true)])
        _ = runtime.handle("clear", [.string("42"), .null])
        _ = runtime.handle("clear", [.string("42"), .string("yes")])
        drainMainQueue(flushing: runtime)
        XCTAssertEqual(backend.written, [
            [.string("contacts.add"), .string("42"), .string("Ada"), .string(""), .string("1415"), .string("note"), .bool(true), .list([entity])],
            [.string("contacts.import"), .string("Ada"), .string(""), .string("+44 20"), .string(""), .list([])],
            [.string("chats.convertToBroadcastGroup"), .string("-100")],
            [.string("savedMessages.setTagTitle"), .record(["builtin": .string("👍")]), .null],
            [.string("savedMessages.setTagTitle"), .record(["custom": .int(5_435_957_248_314_579_621)]), .string("To Do")],
            [.string("savedMessages.setTagTitle"), .record(["stars": .bool(true)]), .string("Ideas")],
            [.string("messages.setFactCheck"), .string("-100"), .int(7), .string("Taken in 2019"), .list([entity])],
            [.string("messages.removeFactCheck"), .string("-100"), .int(7)],
            [.string("chats.setAutoremove"), .string("42"), .int(86400)],
            [.string("chats.setPinnedTopics"), .string("42"), .list([.int(99), .int(11)])],
            [.string("chats.setDirectMessages"), .string("42"), .bool(true), .int(500)],
            [.string("chats.clearHistory"), .string("42"), .bool(true)],
        ])
        XCTAssertEqual(runtime.value(of: "results"), .list([
            "add:", "add:invalid", "add:invalid", "add:invalid", "import:100", "import:invalid", "convert:failed",
            "tag:", "tag:", "tag:invalid", "factCheck:", "factCheck:invalid", "factCheck:invalid",
            "autoremove:", "autoremove:invalid", "pins:", "pins:invalid", "pins:invalid", "pins:invalid",
            "direct:", "direct:invalid", "direct:invalid", "clear:", "clear:invalid", "clear:invalid",
        ].map(Value.string)))

        let noAccountLibs = LoomTelegramLibraries.registry()
        LoomAppData.install(noAccountLibs, backend: { _, _ in nil })
        let noAccount = try self.runtime(backend, libraries: noAccountLibs, source: writeSource)
        _ = noAccount.handle("convert", [.string("42")])
        drainMainQueue(flushing: noAccount)
        XCTAssertEqual(noAccount.value(of: "results"), .list([.string("convert:no account")]))
    }

    func testHubDropsRepeatsAndLateValues() {
        let hub = LoomAppDataHub()
        var emit: ((LoomAppDataUpdate) -> Void)?
        var received: [Value] = []
        var cancelled = 0
        let stop = hub.subscribe([.string("k")], start: { e in
            emit = e
            return { cancelled += 1 }
        }, { received.append($0.value) })
        emit?(LoomAppDataUpdate(.int(1)))
        emit?(LoomAppDataUpdate(.int(1)))
        emit?(LoomAppDataUpdate(.int(2)))
        XCTAssertEqual(received, [.int(1), .int(2)])
        stop()
        stop()
        emit?(LoomAppDataUpdate(.int(3)))
        XCTAssertEqual(received, [.int(1), .int(2)])
        XCTAssertEqual(cancelled, 1)
        XCTAssertEqual(hub.starts, 1)
        XCTAssertEqual(hub.stops, 1)

        var synchronous = 0
        let immediate = hub.subscribe([.string("sync")], start: { e in
            e(LoomAppDataUpdate(.int(7)))
            return { synchronous += 1 }
        }, { received.append($0.value) })
        XCTAssertEqual(received.last, .int(7))
        immediate()
        XCTAssertEqual(synchronous, 1)
    }

    func testDeclaredFunctionsMatchTheImplementation() {
        let registry = LoomTelegramLibraries.registry()
        let groups: [(LoomFunction.Kind, [String])] = [
            (.source, LoomAppDataRead.allCases.map(\.rawValue)), (.action, LoomAppDataAction.allCases.map(\.rawValue)), (.async, LoomAppDataWrite.allCases.map(\.rawValue))
        ]
        for (kind, names) in groups {
            for name in names { XCTAssertEqual(registry.function(name, kind: kind)?.access, .app, name) }
        }
        XCTAssertEqual(registry.function("account.emojiGame")?.sensitive, .money)
        XCTAssertEqual(registry.function("savedMessages.setTagTitle", kind: .action)?.access, .app)
        XCTAssertEqual(registry.function("settings.set", kind: .action)?.access, .app)
        XCTAssertEqual(registry.function("settings.set", kind: .async)?.access, .app)
        let libraries = LoomTelegramLibraries.registry()
        LoomAppData.install(libraries, backend: { _, _ in nil })
        let names = Set(groups.flatMap { $0.1 } + ["settings.set"])
        XCTAssertFalse(libraries.unimplemented.contains { $0.hasPrefix("loomdev.") })
        LoomAppData.installDrawer(libraries, observe: { _ in {} }, perform: { _, _ in })
        XCTAssertFalse(libraries.unimplemented.contains { $0.hasPrefix("skin.") })
        XCTAssertTrue(names.isDisjoint(with: Set(libraries.unimplemented)))
        XCTAssertFalse(libraries.unimplemented.contains("app.formatPhone"))
        XCTAssertEqual(libraries.callPure("app.formatPhone", [.string("")]), .string(""))
        XCTAssertFalse(libraries.unimplemented.contains("app.fullDate"))
        XCTAssertEqual(libraries.callPure("app.fullDate", [.int(1_800_000_000)]), .string(""))
    }

    func testGroupStatsTakeAPeer() {
        XCTAssertEqual(LoomAppDataRead.groupStats.normalized([.int(-100)]), ["-100"])
        XCTAssertNil(LoomAppDataRead.groupStats.normalized([]))
        XCTAssertEqual(LoomAppDataRead.channelBoosts.normalized(["-100"]), ["-100"])
        XCTAssertNil(LoomAppDataRead.channelBoosts.normalized(["x"]))
        XCTAssertEqual(LoomAppDataAction.translateBegin.normalized([292, 66, 40]), [.double(292), .double(66), .double(40)])
        XCTAssertNil(LoomAppDataAction.translateBegin.normalized([.double(.nan), 66, 40]))
        XCTAssertEqual(LoomAppDataAction.translateRequest.normalized([1, "translate", .null, "en", "", .null, false]), [1, "translate", .null, "en", "", .null, false])
        XCTAssertNil(LoomAppDataAction.translateRequest.normalized([1, "translate", .int(1), "en", "", .null, false]))
        XCTAssertEqual(LoomAppDataAction.translateSave.normalized(["style", "", "formal", true]), ["style", "", "formal", true])
        XCTAssertEqual(LoomAppDataAction.translateDeleteStyle.normalized(["custom_1", false]), ["custom_1", false])
        XCTAssertNil(LoomAppDataAction.translateDeleteStyle.normalized(["", false]))
        XCTAssertEqual(LoomAppDataAction.translateApply.normalized([true]), [true])
        XCTAssertEqual(LoomAppDataAction.translateCopy.normalized([]), [])
        let coord: Value = ["latitude": .double(37.79), "longitude": .double(-122.39)]
        XCTAssertEqual(LoomAppDataRead.locationVenues.normalized([coord, "cafe", true]), [coord, "cafe", true])
        XCTAssertEqual(LoomAppDataRead.locationVenues.normalized([.null, "", false]), [.null, "", false])
        XCTAssertNil(LoomAppDataRead.locationVenues.normalized([["latitude": .double(91), "longitude": .double(0)], "", true]))
        XCTAssertEqual(LoomAppDataRead.locationStoryChoices.normalized([coord]), [coord])
        XCTAssertEqual(LoomAppDataRead.locationAddress.normalized([.null]), [.null])
        XCTAssertEqual(LoomAppDataAction.locationFocus.normalized(["user", .double(0.005), false]), ["user", .double(0.005), false])
        XCTAssertEqual(LoomAppDataAction.locationFocus.normalized([coord, .double(0.005), true]), [coord, .double(0.005), true])
        XCTAssertNil(LoomAppDataAction.locationFocus.normalized(["other", .double(0.005), false]))
        XCTAssertEqual(LoomAppDataAction.locationZoom.normalized([.double(0.5)]), [.double(0.5)])
        XCTAssertNil(LoomAppDataAction.locationZoom.normalized([.double(0)]))
        XCTAssertEqual(LoomAppDataAction.locationConfirm.normalized(["confirmed", "v1"]), ["confirmed", "v1"])
        XCTAssertEqual(LoomAppDataAction.locationStoryVenue.normalized(["storyResolved", coord, .null]), ["storyResolved", coord, .null])
        XCTAssertEqual(LoomAppDataRead.shareFolders.normalized([]), [])
        XCTAssertEqual(LoomAppDataRead.shareDefaults.normalized([]), [])
        XCTAssertEqual(LoomAppDataRead.shareItems.normalized(["q", true, 0, "forum", "-100", false, true, 50]), ["q", true, 0, "forum", "-100", false, true, 50])
        XCTAssertNil(LoomAppDataRead.shareItems.normalized(["q", "bad", 0, "", "", false, true, 50]))
        XCTAssertEqual(LoomAppDataAction.shareCopyLink.normalized(["linkCopied"]), ["linkCopied"])
        XCTAssertEqual(LoomAppDataAction.shareNavigated.normalized(["back"]), ["back"])
        XCTAssertEqual(LoomAppDataAction.shareTooltip.normalized(["commentSeparator", "wait"]), ["commentSeparator", "wait"])
        XCTAssertEqual(LoomAppDataAction.shareTooltip.normalized(["tokenField", "wait", "123"]), ["tokenField", "wait", "123"])
        XCTAssertEqual(LoomAppDataAction.sharePremiumRequired.normalized(["123", "Need", "More"]), ["123", "Need", "More"])
        XCTAssertEqual(LoomAppDataAction.shareSendToAI.normalized(["aiSent", 1, "hi"]), ["aiSent", 1, "hi"])
        XCTAssertEqual(LoomAppDataAction.shareSelectRecipient.normalized(["done", "123", "", "hi", [], "returnKey"]), ["done", "123", "", "hi", [], "returnKey"])
        XCTAssertEqual(LoomAppDataAction.shareSubmit.normalized(["done", ["123"], [:], "hi", [], "send", 0, "sendButton"]), ["done", ["123"], [:], "hi", [], "send", 0, "sendButton"])
        XCTAssertEqual(LoomAppDataAction.moreBoosters.normalized([.int(-100)]), ["-100"])
        XCTAssertNil(LoomAppDataAction.moreBoosters.normalized([]))
        XCTAssertEqual(LoomAppDataRead.channelStats.normalized(["-100"]), ["-100"])
        XCTAssertEqual(LoomAppDataWrite.chartDetail.normalized(["chart:growthGraph#3", .int(1_700_000_000)]), ["chart:growthGraph#3", .double(1_700_000_000)])
        XCTAssertNil(LoomAppDataWrite.chartDetail.normalized(["growthGraph", .int(1)]))
        XCTAssertNil(LoomAppDataWrite.chartDetail.normalized(["chart:a#1", .double(.infinity)]))
        XCTAssertEqual(LoomAppDataRead.postStats.normalized(["story:-100:7"]), ["story:-100:7"])
        XCTAssertNil(LoomAppDataRead.postStats.normalized(["-100"]))
        XCTAssertEqual(LoomAppDataAction.loadPostForwards.normalized(["message:-100:0:7"]), ["message:-100:0:7"])
        XCTAssertNil(LoomAppDataAction.loadPostForwards.normalized(["-100"]))
    }

    func testAvatarDefaultsValidation() {
        XCTAssertEqual(LoomAppDataRead.avatarDefaults.normalized(["100", "🤖"]), ["100", "🤖"])
        XCTAssertEqual(LoomAppDataRead.avatarDefaults.normalized(["100", ""]), ["100", ""])
        XCTAssertNil(LoomAppDataRead.avatarDefaults.normalized(["bad", "🤖"]))
        XCTAssertNil(LoomAppDataRead.avatarDefaults.normalized(["100"]))
        XCTAssertEqual(LoomAppDataRead.premiumBoarding.normalized([]), [])
        XCTAssertNil(LoomAppDataRead.premiumBoarding.normalized([["source": "settings"]]))
        XCTAssertEqual(LoomAppDataAction.dismissPremiumPerk.normalized(["stories"]), ["stories"])
        XCTAssertNil(LoomAppDataAction.dismissPremiumPerk.normalized([""]))
        XCTAssertEqual(LoomAppDataAction.logPremiumAccept.normalized([]), [])
        XCTAssertNil(LoomAppDataAction.logPremiumAccept.normalized(["extra"]))
        XCTAssertEqual(LoomAppDataWrite.cachePeers.normalized([["10", "20"]]), [["10", "20"]])
        XCTAssertEqual(LoomAppDataWrite.cachePeers.normalized([[]]), [[]])
        XCTAssertNil(LoomAppDataWrite.cachePeers.normalized([["bad"]]))
    }

    func testAudioPlaylistCallsValidateArguments() {
        for read in [LoomAppDataRead.audioPlaylistTracks, .audioPlaylistSavedIds] {
            XCTAssertEqual(read.normalized([]), [])
            XCTAssertNil(read.normalized(["extra"]))
        }
        XCTAssertEqual(LoomAppDataAction.audioPlaylistPlay.normalized(["t9"]), ["t9"])
        XCTAssertNil(LoomAppDataAction.audioPlaylistPlay.normalized([""]))
        XCTAssertEqual(LoomAppDataAction.audioPlaylistSearchArtist.normalized(["M83"]), ["M83"])
        XCTAssertEqual(LoomAppDataAction.audioPlaylistPage.normalized(["top"]), ["top"])
        XCTAssertEqual(LoomAppDataAction.audioPlaylistPage.normalized(["bottom"]), ["bottom"])
        XCTAssertNil(LoomAppDataAction.audioPlaylistPage.normalized(["left"]))
        XCTAssertEqual(LoomAppDataAction.audioPlaylistSetSaved.normalized(["123", true, false]), ["123", true, false])
        XCTAssertEqual(LoomAppDataAction.audioPlaylistSendToSelf.normalized(["t1"]), ["t1"])
        XCTAssertEqual(LoomAppDataAction.audioPlaylistMove.normalized(["t1", "t2"]), ["t1", "t2"])
        XCTAssertEqual(LoomAppDataAction.audioPlaylistMove.normalized(["t1", .null]), ["t1", .null])
        XCTAssertNil(LoomAppDataAction.foldersSidebarPerform.normalized(["3", "bogus"]))
        XCTAssertNil(LoomAppDataAction.foldersSidebarSelect.normalized(["abc", true]))
        XCTAssertNil(LoomAppDataAction.foldersSidebarSelect.normalized(["2"]))
        XCTAssertNil(LoomAppDataAction.foldersSidebarMove.normalized([-1, 0]))
        XCTAssertNil(LoomAppDataAction.foldersSidebarEdit.normalized(["extra"]))
        XCTAssertNil(LoomAppDataWrite.foldersSidebarAllMuted.normalized(["abc"]))
    }

    func testAppReadsWorkWithoutAnAccount() throws {
        let appBackend = backend
        appBackend.values = sampleValues()
        let libraries = libraries(appBackend, only: .app)
        let runtime = try runtime(appBackend, libraries: libraries)
        for (slot, read) in slots {
            XCTAssertEqual(runtime.value(of: slot), read.scope == .app ? appBackend.values[read] : .null, slot)
        }
        XCTAssertEqual(runtime.value(of: "rtf"), .bool(false))
        XCTAssertEqual(Set(appBackend.started), ["app.theme", "app.locale", "app.info"])
        XCTAssertEqual(Set(LoomAppDataRead.allCases.filter { $0.scope == .app }), [.setting, .proxySettings, .systemProxy, .proxyServers, .proxyPreview, .skinCatalog, .theme, .locale, .info, .features, .callDevices, .callInputLevel, .captureDefaults, .shortcuts, .speech, .update, .playbackState, .passlocked, .videoRecorderStatus, .videoRecorderDuration, .videoRecorderPreviewCommands, .lockdown])
        XCTAssertTrue(appBackend.scopes.contains(.account))

        _ = runtime.handle("act")
        XCTAssertEqual(appBackend.performed, ["ui.copy|text|"])
        _ = runtime.handle("save", [.string("rtf"), .bool(true)])
        drainMainQueue(flushing: runtime)
        XCTAssertEqual(runtime.value(of: "rtf"), .bool(true))
        XCTAssertEqual(runtime.value(of: "result"), .string("saved"))
    }

    func testPerScreenAndMediaHistoryIsolation() throws {
        backend.values[.composeRich] = ["id": 1, "hasPage": true]
        let libraries = libraries(backend)
        let composeSource = """
        import messages
        state request = ["id": 1, "prompt": "hello"]
        state answer = nil from messages.composeRich(request, true)
        on edit() { request = nil }
        Spacer()
        """
        let screens = try (0..<2).map { _ in try runtime(backend, libraries: libraries, source: composeSource) }
        for screen in screens { XCTAssertEqual(screen.value(of: "answer"), backend.values[.composeRich]) }
        XCTAssertEqual(backend.started.count, 2)
        XCTAssertEqual(backend.hub.activeKeys, 0)
        screens[0].handle("edit")
        _ = screens[0].flush()
        XCTAssertEqual(backend.cancelled.count, 1)

        for (library, function) in [("account", "themePreview"), ("themes", "catalog"), ("account", "profile"), ("account", "privacyState"), ("account", "privacyRule")] {
            let name = "\(library).\(function)"
            let source = "import \(library)\nstate draft = nil from \(name)()\nVStack { Text(\"theme\") }"
            let pair = try (0..<2).map { _ in try runtime(backend, source: source) }
            XCTAssertEqual(backend.started.suffix(2), [name, name])
            pair.forEach { $0.stopSources() }
        }
        screens.forEach { $0.stopSources() }
        XCTAssertEqual(backend.cancelled.count, backend.started.count)

        let document = try LoomCompiler.compile(loomFixture("MediaHistorySubscriptionsAreSeparateForEachScreen"), libraries: LoomTelegramLibraries.registry(), trust: .app)
        func make(_ backend: FakeBackend) -> LoomRustSession {
            let libraries = LoomTelegramLibraries.registry()
            LoomAppData.install(libraries, backend: { _, scope in scope == .account ? backend : nil })
            let runtime = LoomRustSession(document: document, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
            return runtime
        }
        let first = FakeBackend(), second = FakeBackend()
        first.values[.mediaPolls] = ["rows": [3]]
        second.values[.mediaSavedMessages] = ["rows": [8]]
        let polls = make(first), saved = make(second)
        XCTAssertEqual(polls.value(of: "polls"), ["rows": [3]])
        XCTAssertEqual(saved.value(of: "saved"), ["rows": [8]])
        XCTAssertTrue(polls.handle("vote", []))
        XCTAssertTrue(saved.handle("page", []))
        XCTAssertTrue(saved.handle("search", []))
        second.emitters["peerMediaSavedMessages.state"]?(LoomAppDataUpdate(["rows": [9]]))
        _ = saved.flush()
        XCTAssertEqual(saved.value(of: "saved"), ["rows": [9]])
        XCTAssertEqual(first.performed.count, 1)
        XCTAssertEqual(second.performed, ["peerMediaSavedMessages.page|older", "peerMediaSavedMessages.search|story"])
        polls.stopSources()
        XCTAssertTrue(second.cancelled.isEmpty)
        saved.stopSources()
        XCTAssertEqual(second.cancelled.count, 2)
    }

    func testPasslockAndOnrampLifecycle() throws {
        backend.values[.passlocked] = false
        let view = try runtime(backend, libraries: libraries(backend, only: .app), source: """
        import app
        state locked = nil from app.passlocked()
        Text("")
        """)
        XCTAssertEqual(view.value(of: "locked"), false)
        backend.emitters["app.passlocked"]?(LoomAppDataUpdate(true))
        _ = view.flush()
        XCTAssertEqual(view.value(of: "locked"), true)
        view.stopSources()
        XCTAssertEqual(backend.cancelled, ["app.passlocked"])

        try exercise([], actions: ["payments.prepareOnramp()", "app.openOnramp()"])
        XCTAssertNil(LoomAppDataAction.prepareOnramp.normalized(["substitute"]))
        XCTAssertNil(LoomAppDataAction.openOnramp.normalized(["url"]))
        var visits: [String] = []
        let slot = LoomOnramp(address: "bound") { url in { visits.append(url) } }
        XCTAssertTrue(slot.prepare("first"))
        slot.start { {} }
        slot.open()
        XCTAssertTrue(slot.prepare("second"))
        slot.open()
        slot.open()
        XCTAssertEqual(visits, ["second"])
        let qr = try runtime(backend, source: """
        import app
        state matrix = nil
        state empty = 1
        on make() { matrix = app.qrMatrix("hello"); empty = app.qrMatrix("") }
        Text("")
        """)
        XCTAssertTrue(qr.handle("make"))
        XCTAssertEqual(qr.value(of: "matrix"), ["payload": "hello"])
        XCTAssertEqual(qr.value(of: "empty"), .null)
    }

    func testWalletSecurityBoundariesAndTransferLinks() throws {
        try exercise([(.walletKeys, "", ["ready": true, "phase": "wallet", "canSign": true, "previous": []])],
                     actions: ["navigate.showPhrase()", "navigate.enterPhrase()", "payments.enableBackup()", "payments.disableBackup()",
                               "navigate.deleteWallet()", "app.walletAnswer(4, true, false)", #"navigate.openPrevious("w1")"#])
        try exercise([(.secretWords, "", ["ready": true, "words": ["empty", "mnemonic"]])],
                     actions: ["app.wordCount(12)", "app.editWord(0)", "app.wordSuggestions(-1)", "app.applySuggestion(2, 3)",
                               "app.wordClipboard()", "app.pasteWords()", "app.pasteIntoWord(3)", "app.clearWords(0)", "app.submitWords()", "app.cancelWords()"])
        try exercise([(.walletRequest, "", ["kind": "operation", "messages": [["id": "first", "amountNanograms": "1000000001", "payloadKind": "comment", "payload": "hello"]], "inputOpen": true])],
                     actions: [#"payments.approveWalletRequest(["failed": "Failed", "connectedTitle": "Connected", "connected": nil])"#, "payments.rejectWalletRequest()"])
        try exercise([(.checkout, "", ["status": "ready", "currency": "USD", "method": ["title": "Card", "version": 2]])],
                     actions: ["payments.selectShipping(0)", "payments.savePaymentMethod(2)", "payments.preparePayment()", "payments.submitPayment(nil, false)", "payments.submitPayment(200, true)"])
        try exercise([(.walletApps, "", ["ready": true, "items": [["id": "-9223372036854775808", "name": "Test"]]])],
                     actions: [#"payments.disconnectWallet("-9223372036854775808")"#, "payments.disconnectWallet()"])
        try exercise([(.walletCard, "", ["peerId": 42, "accountPeerId": 1, "name": "Pat", "balance": 3000000000, "address": "UQabc", "walletAddress": .null])],
                     actions: ["payments.createWallet()", "payments.resetWalletTooltip()"])
        try exercise([(.depositFee, "", 1234567890)], actions: ["gifts.prepareDeposit()"])

        let link = LoomTransferLink(" ton://transfer/alice.ton?amount=5000000000&text=invoice%2042 ")
        XCTAssertEqual(link.address, "alice.ton")
        XCTAssertEqual(link.amount, 5_000_000_000)
        XCTAssertEqual(link.comment, "invoice 42")
        XCTAssertEqual(LoomTransferLink("  alice.ton  ").address, "alice.ton")
        XCTAssertNil(LoomTransferLink("ton://transfer/alice.ton?text=").comment)
        for bad in ["ton://bob.ton?amount=-1", "ton://transfer/alice.ton?amount=0", "ton://transfer/alice.ton?amount=oops", "ton://bob.ton?amount=9223372036854775808"] {
            XCTAssertNil(LoomTransferLink(bad).amount, bad)
        }
    }

    func testALinkThatNeedsMoreThanATransferOfGramsHasNoDestinationAmountOrComment() {
        for detail in ["jetton=token", "bin=AA%3D%3D", "init=AA%3D%3D", "Jetton=token", "jetton=&jetton=token"] {
            for link in ["ton://transfer/alice.ton?amount=5000000000&text=invoice&\(detail)", "ton://alice.ton?\(detail)&amount=5000000000&text=invoice"] {
                let parsed = LoomTransferLink(link)
                XCTAssertEqual(parsed.address, "", link)
                XCTAssertNil(parsed.amount, link)
                XCTAssertNil(parsed.comment, link)
            }
        }
        XCTAssertEqual(LoomTransferLink("ton://transfer:port/alice.ton?amount=5000000000").address, "")
        for detail in ["jetton=", "bin=&init=", "jetton", "exp=1800000000"] {
            let parsed = LoomTransferLink("ton://transfer/alice.ton?\(detail)&amount=5000000000&text=invoice")
            XCTAssertEqual(parsed.address, "alice.ton", detail)
            XCTAssertEqual(parsed.amount, 5_000_000_000, detail)
            XCTAssertEqual(parsed.comment, "invoice", detail)
        }
    }

    func testMiniAppTicketsRequireTheOriginalSessionAndOperation() {
        let requests = LoomAppDataRequests()
        var starts = 0
        let ticket = requests.reserve(.viewerMessage) { starts += 1 }
        LoomAppDataRequests().start(.viewerMessage, ticket)
        requests.start(.viewerPeer, ticket)
        XCTAssertEqual(starts, 0)
        requests.start(.viewerMessage, ticket)
        requests.start(.viewerMessage, ticket)
        let other = requests.reserve(.viewerLink) { starts += 1 }
        requests.cancel(other)
        requests.start(.viewerLink, other)
        XCTAssertEqual(starts, 1)
    }

    func testStreamCredentialsRedactAndRotateAcrossLifetimes() throws {
        backend.values[.groupSettings] = ["title": "Meeting"]
        backend.values[.groupCaptions] = ["available": true]
        backend.values[.groupCredentials] = ["url": "url", "key": "first"]
        let libraries = libraries(backend)
        let groupRuntime = try runtime(backend, libraries: libraries, source: loomFixture("GroupCallSettingsAndCredentialRotation"))
        func reference(_ rt: LoomRustSession, _ slot: String) throws -> Value {
            _ = rt.flush()
            guard case let .record(fields)? = rt.value(of: slot) else { return .null }
            XCTAssertNil(fields["key"])
            return try XCTUnwrap(fields["reference"])
        }
        let firstRef = try reference(groupRuntime, "stream")
        XCTAssertEqual(libraries.callPure("rtmp.credential", [firstRef, "stream-key"]), "first")
        groupRuntime.handle("applySettings")
        drainMainQueue(passes: 6)
        XCTAssertEqual(backend.written, [["rtmp.revokeGroupKey"], ["calls.endGroup"]])
        backend.emitters["rtmp.groupCredentials"]?(LoomAppDataUpdate(["url": "url", "key": "other"]))
        let secondRef = try reference(groupRuntime, "stream")
        XCTAssertEqual(libraries.callPure("rtmp.credential", [firstRef, "stream-key"]), "")
        XCTAssertEqual(libraries.callPure("rtmp.credential", [secondRef, "stream-key"]), "other")
        groupRuntime.stopSources()
        XCTAssertEqual(libraries.callPure("rtmp.credential", [secondRef, "stream-key"]), "")

        let streamBackend = FakeBackend()
        streamBackend.values[.streamCredentials] = ["url": "rtmps://example.org", "key": "test-key"]
        let streamLibs = self.libraries(streamBackend)
        let document = try LoomCompiler.compile(loomFixture("CallRatingAndStreamCredentialLifetime"), libraries: streamLibs, trust: .app)
        func openScreen() throws -> (LoomRustSession, Value) {
            let rt = LoomRustSession(document: document, libraries: streamLibs, trust: .app)
            rt.activateSources()
            _ = rt.flush()
            guard case let .record(data)? = rt.value(of: "data") else {
                XCTFail("Missing stream credentials")
                return (rt, .null)
            }
            XCTAssertNil(data["key"])
            XCTAssertNil(data["url"])
            XCTAssertEqual(data["keyLength"], 8)
            return (rt, try XCTUnwrap(data["reference"]))
        }
        let (first, one) = try openScreen()
        let (second, two) = try openScreen()
        XCTAssertNotEqual(one, two)
        XCTAssertEqual(streamBackend.started, ["rtmp.credentials|42"])
        XCTAssertEqual(streamLibs.callPure("rtmp.credential", [one, "stream-key"]), "test-key")
        XCTAssertEqual(streamLibs.callPure("rtmp.credential", [two, "invalid"]), "")
        _ = first.handle("rate", [2])
        _ = first.handle("rate", [0])
        _ = first.handle("rate", [6])
        drainMainQueue()
        XCTAssertEqual(streamBackend.performed, ["calls.rate|call-1|2|echo|true|false"])
        first.stopSources()
        XCTAssertEqual(streamLibs.callPure("rtmp.credential", [one, "stream-key"]), "")
        XCTAssertEqual(streamLibs.callPure("rtmp.credential", [two, "server-url"]), "rtmps://example.org")
        streamBackend.emitters["rtmp.credentials|42"]?(LoomAppDataUpdate(.null))
        XCTAssertEqual(streamLibs.callPure("rtmp.credential", [two, "stream-key"]), "")
        second.stopSources()
        XCTAssertEqual(streamBackend.cancelled, streamBackend.started)
    }

    func testAuthTwoStepPasskeyAndLoginWidgetFlows() throws {
        let twoStep = try dataRuntime(source: loomFixture("TwoStepUsesNativeSecrets"))
        _ = twoStep.handle("save")
        drainMainQueue()
        XCTAssertEqual(backend.performed, ["account.twoStepHoldPassword", "account.twoStepSetPassword|saved|false||"])

        let passkeyBackend = FakeBackend()
        passkeyBackend.values[.passkeys] = [["id": "key"]]
        let passkeyRuntime = try runtime(passkeyBackend, source: loomFixture("PasskeyRegistrationIsScopedAndCancellable"))
        XCTAssertEqual(passkeyRuntime.value(of: "keys"), passkeyBackend.values[.passkeys])
        _ = passkeyRuntime.handle("advance", directInput: true)
        _ = passkeyRuntime.flush()
        XCTAssertTrue(passkeyBackend.started.contains("passkeys.create|1"))
        XCTAssertTrue(passkeyBackend.cancelled.contains("passkeys.create|0"))

        let widgetBackend = FakeBackend()
        widgetBackend.values[.loginWidgetAccounts] = ["preferred": "1", "items": [["id": "1", "name": "Ann", "phone": "", "avatar": "peer:1"]]]
        widgetBackend.values[.loginWidgetEmoji] = ["12": "sticker:1:inline"]
        let widgetLibs = libraries(widgetBackend)
        let widgetDoc = try Document(data: LoomCompiler.compile(try loomFixture("LoginWidgetFlows"), prelude: LoomPrelude.telegram, libraries: widgetLibs, trust: .app).encoded())
        let widgetRuntime = LoomRustSession(document: widgetDoc, libraries: widgetLibs, trust: .app)
        widgetRuntime.activateSources()
        drainMainQueue(flushing: widgetRuntime)
        XCTAssertEqual(widgetRuntime.value(of: "accounts"), widgetBackend.values[.loginWidgetAccounts])
        XCTAssertEqual(widgetRuntime.value(of: "emoji"), widgetBackend.values[.loginWidgetEmoji])
        for action in ["decline", "refresh", "verify", "accept"] { XCTAssertTrue(widgetRuntime.handle(action)) }
        drainMainQueue(flushing: widgetRuntime)
        XCTAssertEqual(widgetBackend.performed, ["loginWidget.decline|1"])
        XCTAssertEqual(widgetRuntime.value(of: "refreshed"), ["domain": "example.com", "bot": "Bot"])
        XCTAssertEqual(widgetRuntime.value(of: "verified"), .bool(true))
        XCTAssertEqual(widgetRuntime.value(of: "accepted"), ["status": "accepted", "url": "https://example.com/ok"])

        let authBackend = FakeBackend()
        authBackend.values[.authState] = ["stage": "phoneEntry", "locked": false]
        authBackend.values[.authStep] = ["ready": true, "locked": false]
        let authLibs = libraries(authBackend)
        let authDoc = try Document(data: LoomCompiler.compile(try loomFixture("AuthFlows"), prelude: LoomPrelude.telegram, libraries: authLibs, trust: .app).encoded())
        let authRuntime = LoomRustSession(document: authDoc, libraries: authLibs, trust: .app)
        authRuntime.activateSources()
        drainMainQueue(flushing: authRuntime)
        for slot in ["phone", "code", "password", "qr", "signup"] {
            XCTAssertEqual(authRuntime.value(of: slot), ["ready": true, "locked": false])
        }
        for action in ["appear", "runPhone", "runCode", "runPassword", "runQr", "runSignup", "runOther", "applyLang"] {
            XCTAssertTrue(authRuntime.handle(action))
        }
        drainMainQueue(flushing: authRuntime)
        XCTAssertEqual(authRuntime.value(of: "langApplied"), .bool(true))
        for expected in ["app.activate", "auth.submitPhone|+1 555", "auth.sendCode|+15550100",
                         "auth.useQr", "auth.submitSecret|code", "auth.clearSecret|code", "auth.clearError|code",
                         "auth.changeNumber", "auth.resendCode", "auth.submitSecret|password",
                         "auth.forgotPassword|recoveryFailed|false", "auth.performAccountReset", "auth.cancelQr",
                         "auth.passkey", "auth.pickSignupPhoto|photoPicked", "auth.removeSignupPhoto",
                         "auth.submitSignup|Ann|Lee|/tmp/a.jpg", "auth.openProxy", "auth.switchToAccount|switch-1",
                         "auth.cancelLogin", "auth.removeAuth", "auth.requestReset", "auth.submitEmail|a@b.com",
                         "auth.clearError|emailSetup", "auth.requestEmailReset", "auth.checkWord"] {
            XCTAssertTrue(authBackend.performed.contains(expected), expected)
        }
    }

    func testCommandDecodersAndHelperTypes() {
        XCTAssertNotNil(LoomMediaCommand.decode("stickerPanel.sendSticker", ["file", "", false, true]))
        XCTAssertNil(LoomMediaCommand.decode("stickerPanel.sendSticker", ["file", "", 1, true]))
        XCTAssertNil(LoomMediaCommand.decode("stickerPanel.restoreMedia", [["key": "x", "offset": .double(.infinity)]]))
        XCTAssertNotNil(LoomMediaCommand.decode("stickerPanel.restoreMedia", [.null]))
        XCTAssertNil(LoomMediaCommand.decode("stickerPanel.scrollMedia", ["h", "s", 0, ""]))
        XCTAssertNil(LoomMediaCommand.decode("stickerPanel.dragMedia", [.string(String(repeating: "x", count: 1025)), true]))

        XCTAssertNil(LoomCardCommand.decode("app.panCard", [.double(.nan), 2, true]))
        let card: [String: Value] = ["ink": "#050506", "shape": ["M0 0H12V12H0Z"], "logo": 50, "line": ["text": "DUROV", "size": 24]]
        let cardLink: Value = "https://t.me/durov"
        XCTAssertNotNil(LoomCardCommand.decode("app.exportCard", ["share", cardLink, .record(card)]))
        XCTAssertNotNil(LoomCardCommand.decode("app.exportCard", ["copy", cardLink, .record(card.merging(["line": .null]) { $1 })]))
        XCTAssertNil(LoomCardCommand.decode("app.exportCard", ["copy", "", .record(card)]))
        XCTAssertNil(LoomCardCommand.decode("app.exportCard", ["send", cardLink, .record(card)]))
        XCTAssertNil(LoomCardCommand.decode("app.exportCard", ["share", .string(String(repeating: "x", count: 8193)), .record(card)]))
        let long = Value.string(String(repeating: "0", count: 70_000))
        for wrong: [String: Value] in [["logo": 201], ["logo": .double(.nan)], ["ink": long], ["shape": []], ["shape": [""]], ["shape": [long]],
                                       ["shape": .list(Array(repeating: "M0 0", count: 17))],
                                       ["line": ["text": long]], ["line": ["size": 5000]], ["line": "DUROV"]] {
            XCTAssertNil(LoomCardCommand.decode("app.exportCard", ["share", cardLink, .record(card.merging(wrong) { $1 })]), "\(wrong.keys)")
        }

        XCTAssertNil(LoomAttachmentCommand.decode("app.addDroppedFiles", [["a", false]]))
        XCTAssertNotNil(LoomAttachmentCommand.decode("app.addDroppedFiles", [["a", "b"]]))
        XCTAssertNil(LoomAttachmentCommand.decode("app.reorderAttachments", [0]))
        XCTAssertNil(LoomAttachmentCommand.decode("app.groupAttachments", [1]))
        XCTAssertNotNil(LoomAttachmentCommand.decode("app.openSendMenu", ["choice", "anchor", [], false, ""]))

        XCTAssertNotNil(LoomEmojiCommand.decode("emojiPanel.insertCustomEmoji", ["1_3", "", .null, "cell"]))
        XCTAssertNil(LoomEmojiCommand.decode("emojiPanel.insertCustomEmoji", ["1_3", "", .int(Int.max), "cell"]))
        XCTAssertNil(LoomEmojiCommand.decode("emojiPanel.focusMediaSearch", ["false"]))
        XCTAssertNotNil(LoomEmojiCommand.decode("emojiPanel.dragEmoji", ["unicode", "⭐", 0, 0, true]))

        XCTAssertNil(LoomListCommand.decode("app.activateRow", ["one", "bad"]))
        guard case .activate("one", .story) = LoomListCommand.decode("app.activateRow", ["one", "story"]) else { return XCTFail() }
        var cancelled = 0, window: LoomDialogWindow? = .init()
        for _ in 0..<2 { window?.cancel = { cancelled += 1 } }
        XCTAssertEqual(cancelled, 1)
        window = nil
        XCTAssertEqual(cancelled, 2)

        for (expires, now, attempt, expected): (Int, Int, Int, Double) in [(1300, 1000, 0, 300), (1005, 1000, 0, 5), (900, 1000, 0, 1), (1000, 1000, 3, 8), (900, 1000, 10, 15)] {
            XCTAssertEqual(LoomContactLink.delay(expires: expires, now: now, attempt: attempt), expected)
        }
        XCTAssertEqual(LoomAppData.pollOptions(["AQI=", "AwQ="]), [Data([1, 2]), Data([3, 4])])
        XCTAssertEqual(LoomAppData.pollOptions([]), [])
        XCTAssertNil(LoomAppData.pollOptions(["AQI=", "!!!not-base64!!!"]))
        XCTAssertEqual(LoomAppData.reaction(["custom": "9007199254740993"]), ["custom": 9007199254740993])
        XCTAssertNil(LoomAppData.reaction(["custom": "0"]))
        XCTAssertNil(LoomAppData.reaction(["custom": "bad"]))
        let symbol: Value = ["id": "9007199254740993"]
        XCTAssertEqual(LoomShareStyle(["kind": "emoji", "emoji": [["text": "🎉"], symbol], "gifts": []])?.emoji, [.text("🎉"), .custom(9007199254740993)])
        XCTAssertNil(LoomAppDataAction.stageShareStyle.normalized([["kind": "emoji", "emoji": .list(Array(repeating: symbol, count: 7)), "gifts": []]]))
        XCTAssertNil(LoomAppDataAction.stageShareStyle.normalized([["kind": "gift", "giftId": "?", "gifts": [], "emoji": []]]))

        XCTAssertNil(LoomAttachmentCommand.decode("app.setAttachmentSpoiler", [2, true]))
        XCTAssertNil(LoomAttachmentCommand.decode("app.positionCaption", ["above"]))
        XCTAssertNotNil(LoomAttachmentCommand.decode("app.setAttachmentSpoiler", [.null, true]))
        XCTAssertNotNil(LoomAttachmentCommand.decode("app.setAttachmentSpoiler", ["id", false]))

        let order = LoomTransferOrder(address: "r", amount: 20, sendAll: true, comment: nil, encrypted: true, estimatedFee: 2)
        XCTAssertTrue(!order.encrypted && order.funding(balance: nil) == .insufficient && order.funding(balance: 19) == .insufficient && order.funding(balance: 20) == .ready && order.funding(balance: 21) == .changed)
        XCTAssertEqual(LoomTransferOrder(address: "r", amount: 20, sendAll: false, comment: "i", encrypted: true, estimatedFee: 2).funding(balance: 21), .ready)

        let pws = LoomProtectedWordState(mode: .verify, fields: [.empty, .mnemonic, .unknown, .whitespace], importing: false, pending: false, authorizing: true, verified: false, pasteable: false, indices: [3, 7], mismatches: [1], suggestions: (2, 3))
        if case let .record(pwf) = pws.value { XCTAssertEqual(pwf["suggestions"], ["index": 2, "chips": 3]) } else { XCTFail() }

        var sponsored: [Data] = []
        let sa = LoomSponsoredActions(viewed: { sponsored.append($0) }, opened: { id, m in XCTAssertTrue(m); sponsored.append(id) }, removed: { sponsored.append($0) })
        let sids = [Data([0, 254]), Data([255, 0]), Data([13, 0, 42])]
        sa.viewed(sids[0]); sa.opened(sids[1], true); sa.removed(sids[2])
        XCTAssertEqual(sponsored, sids)

        XCTAssertNotEqual(LoomAppData.topic(id: 9007199254740993, key: "p", index: 2, title: nil, peerTitle: "N", media: "a", pinnedIndex: 0, closed: false, muted: true, unreadCount: 0, monochrome: false),
                          LoomAppData.topic(id: 9007199254740993, key: "p", index: 2, title: nil, peerTitle: "N", media: "a", pinnedIndex: 0, closed: false, muted: true, unreadCount: 1, monochrome: false))
    }

    func testNamesAreSortedWithTheOrderOfTheHost() {
        let libraries = LoomTelegramLibraries.registry()
        LoomAppData.install(libraries, compareNames: { $1.compare($0) }, backend: { _, _ in nil })

        XCTAssertEqual(libraries.callPure("app.localizedOrder", [["Anna", "1", "Zoe", "Bo"], true]), [2, 3, 0, 1])
    }

    func testPureFunctions() {
        var detected: [String] = []
        let libraries = LoomTelegramLibraries.registry()
        LoomAppData.install(
            libraries,
            fullDate: { "date \($0)" },
            listDate: { "d\($0)" },
            formatDay: { _ in "Today" },
            shortTime: { _ in "12:00" },
            formatDistance: { "\($0) m" },
            linkAddress: { "https://" + $0 },
            detectExternalURL: { candidate in
                detected.append(candidate)
                return candidate == "https://example.com/Path" ? candidate : nil
            },
            translationCatalog: { ("de", [("en", "English"), ("de", "German"), ("zh-CN", "Chinese (Simplified)"), ("zh-TW", "Chinese (Traditional)")], ["en", "de"]) },
            appendShortcut: { .string("\($0)+\($1)") }, sidebarSymbol: { name, _, _, _ in ["image": .string(name)] },
            newsPure: { name, args in
                if name == "newsList.menu" { return args.first?.asInt.map { .list([.int($0)]) } ?? .list([]) }
                if name == "newsHome.unreadCounts" { return .list([.int(3)]) }
                return .null
            },
            backend: { _, _ in nil }
        )

        XCTAssertEqual(libraries.callPure("app.isLetter", ["李"]), true)
        XCTAssertEqual(libraries.callPure("app.isLetter", ["1"]), false)
        XCTAssertEqual(libraries.callPure("app.localizedOrder", [["123", " Person 10", "Person 2", "Person 2"], true]), [2, 3, 1, 0])
        XCTAssertEqual(libraries.callPure("app.urlNormalize", ["HTTPS://EXAMPLE.COM/Path"]), "https://example.com/Path")
        XCTAssertEqual(libraries.callPure("app.urlDecode", ["a%2Fb"]), "a/b")
        XCTAssertEqual(libraries.callPure("app.urlDecode", ["%GG"]), .null)
        XCTAssertEqual(libraries.callPure("app.urlAuthority", ["https://user@example.com/Path"]), .record(["hasScheme": .bool(true), "user": "user", "host": "example.com"]))
        XCTAssertEqual(libraries.callPure("app.urlAuthority", ["example.com"]), .record(["hasScheme": .bool(false), "user": .null, "host": "example.com"]))
        XCTAssertEqual(libraries.callPure("app.urlDetect", ["HTTPS://EXAMPLE.COM/Path"]), .null)
        XCTAssertEqual(libraries.callPure("app.urlDetect", ["https://example.com/Path"]), "https://example.com/Path")
        XCTAssertEqual(detected, ["HTTPS://EXAMPLE.COM/Path", "https://example.com/Path"])
        XCTAssertEqual(libraries.callPure("app.listDate", [.int(5)]), .string("d5"))
        XCTAssertEqual(libraries.callPure("app.listDate", [.int(0)]), .string(""))
        XCTAssertEqual(libraries.callPure("app.listDate", [.string("x")]), .string(""))
        XCTAssertEqual(libraries.callPure("app.fullDate", [.int(1_800_000_000)]), .string("date 1800000000"))
        XCTAssertEqual(libraries.callPure("app.fullDate", [.string("1800000000")]), .string("date 1800000000"))
        for args: [Value] in [[0], [-5], [.int(Int(Int32.max) + 1)], ["soon"], []] {
            XCTAssertEqual(libraries.callPure("app.fullDate", args), "")
        }
        if case let .record(full) = libraries.callPure("app.dateMoment", [.double(1_800_000_000)]) {
            XCTAssertEqual(full["title"], "Today")
            XCTAssertEqual(full["time"], "12:00")
        } else { XCTFail("Expected record") }
        if case let .record(noTime) = libraries.callPure("app.dateMoment", [.double(1_800_000_000), false]) {
            XCTAssertEqual(noTime["time"], .null)
        } else { XCTFail("Expected record") }
        XCTAssertEqual(libraries.callPure("app.dateMoment", ["bad"]), .null)
        XCTAssertEqual(libraries.callPure("app.formatDistance", [.double(3215.4)]), .string("3215.4 m"))
        XCTAssertEqual(libraries.callPure("app.formatDistance", [.int(0)]), .string("0.0 m"))
        for args: [Value] in [[-1], [.double(.infinity)], ["far"], []] {
            XCTAssertEqual(libraries.callPure("app.formatDistance", args), "")
        }
        XCTAssertEqual(libraries.callPure("messages.linkAddress", ["a.org"]), "https://a.org")
        XCTAssertEqual(libraries.callPure("newsSettings.defaultLanguage", []), "de")
        let languages = [("de", "Deutsch"), ("zh-TW", "Chinesisch (traditionell)"), ("zh-CN", "Chinesisch (vereinfacht)"), ("en", "Englisch")]
        XCTAssertEqual(libraries.callPure("newsSettings.languages", []), .list(languages.map { ["code": .string($0.0), "title": .string($0.1)] }))
        XCTAssertEqual(libraries.callPure("ai.appendShortcutStep", ["step", "done"]), "step+done")
        XCTAssertEqual(libraries.callPure("assistantSidebar.symbol", ["star", 16, 32, "accent"]), ["image": "star"])
    }

    func testEveryAppDataSignatureRejectsMalformedArguments() {
        func sweep<Operation: AppDataOperation, Request>(_ operations: [Operation], _ decode: (Operation, [Value]) -> Request?) {
            for op in operations {
                let signature = op.signature
                if signature.parameters.isEmpty { XCTAssertNotNil(decode(op, []), op.rawValue) }
                let valid = signature.parameters.map { ["1", 1, true, .list([]), .record([:])].first(where: $0.accepts) ?? .null }
                XCTAssertLessThanOrEqual(signature.minimum + signature.defaults.count, signature.parameters.count, op.rawValue)
                XCTAssertTrue(signature.accepts(valid), op.rawValue)
                for count in 0..<signature.minimum { XCTAssertNil(decode(op, Array(valid.prefix(count))), op.rawValue) }
                for (i, type) in signature.parameters.enumerated() where !type.accepts(.spans(.init(plain: "bad"))) {
                    var wrong = valid
                    wrong[i] = .spans(.init(plain: "bad"))
                    XCTAssertNil(decode(op, wrong), "\(op.rawValue) argument \(i)")
                }
                XCTAssertNil(decode(op, valid + [.null]), op.rawValue)
            }
        }
        XCTAssertNil(LoomAppDataRead(rawValue: "chats.dialogRows"))
        XCTAssertNil(LoomAppDataAction(rawValue: "chats.pageDialogs"))
        sweep(LoomAppDataRead.allCases, LoomReadRequest.init)
        sweep(LoomAppDataAction.allCases, LoomActionRequest.init)
        sweep(LoomAppDataWrite.allCases, LoomWriteRequest.init)
    }

    func testReadNormalizationAndScopes() {
        let valid: [(LoomAppDataRead, [Value], [Value])] = [
            (.peerList, [.list([.string("10"), .int(11), .string("10")])], [.list([.string("10"), .string("11")])]),
            (.limitUsage, ["none"], ["none", 0]), (.storyMentions, ["editor", .null], ["editor", .null]),
            (.callInputLevel, [""], [""]), (.directory, [false], [false]), (.botUsername, ["HelpBot", true], ["helpbot", true]),
            (.joinRequests, ["42", .null], ["42", ""]), (.joinRequests, [42, "bo"], ["42", "bo"]),
            (.inviteLinkDetails, [42, "https://t.me/+AbC"], ["42", "https://t.me/+AbC"]),
            (.inviteLinks, [42, .null], ["42", ""]), (.inviteLinks, ["42", "7"], ["42", "7"]),
            (.businessRecipients, [["contacts", 42]], [["contacts", "42"]]),
            (.businessMessage, ["away"], ["away"]), (.searchBots, ["helper"], ["helper"]),
            (.affiliatePrograms, [42, true], ["42", true]), (.affiliateProgram, ["42", 7], ["42", "7"]), (.starRefProgram, ["7"], ["7"]),
            (.notificationSounds, [], [["kind": "app"]]),
            (.notificationSounds, [["kind": "peer", "category": "stories", "peer": 42, "extra": true]], [["kind": "peer", "category": "stories", "peer": "42"]]),
            (.notificationCategory, ["channels"], ["channels"]), (.notificationException, [42, "stories"], ["42", "stories"]),
            (.starMonetization, ["42"], ["42"]), (.monetizationRevenue, ["42"], ["42", false]),
            (.monetizationRevenue, ["42", true], ["42", true]), (.monetizationAdControls, ["42", true], ["42", true]),
            (.starsSubscription, ["sub1"], ["sub1"]), (.groupStats, [-100], ["-100"]),
            (.channelBoosts, ["-100"], ["-100"]), (.channelStats, ["-100"], ["-100"]), (.postStats, ["story:-100:7"], ["story:-100:7"]),
            (.proxyPing, [["kind": "socks5", "host": "proxy.example", "port": 1080, "username": "sam", "address": "x"], 1], [["kind": "socks5", "host": "proxy.example", "port": 1080, "username": "sam"], 1]),
            (.proxyPreview, ["mtp", "host", "443", .null, false, 1], ["mtp", "host", "443", .null, false, 1]),
            (.checkUsername, [.null], [.null]), (.checkUsername, ["ada"], ["ada"]),
            (.lockdownPrivacy, [], [true]), (.lockdownPrivacy, [false], [false]), (.checkThemeSlug, [.null], [.null]),
            (.settingsCatalog, ["off"], ["off"]), (.settingsCatalog, ["recent"], ["recent"]), (.settingsCatalog, ["all"], ["all"]),
            (.groupStickerPack, [42], ["42"]), (.stickerPackById, ["10", "20"], ["10", "20"]),
            (.resolveStickerPack, ["cats"], ["cats"]), (.searchEmojiPacks, ["office"], ["office"]),
            (.discussionLink, ["42"], ["42"]), (.channelMembers, ["100"], ["100"]), (.visibility, ["100"], ["100"]),
            (.checkPublicName, ["fresh", "100"], ["fresh", "100"]), (.checkPublicName, ["fresh", ""], ["fresh"]),
            (.avatarDefaults, ["100", "🤖"], ["100", "🤖"]), (.avatarDefaults, ["100", ""], ["100", ""]),
            (.topicEmoji, [], []), (.transferStatus, ["slot", .list([])], ["slot", .list([])]),
            (.premiumBoarding, [], []),
            (.chatCalendar, ["", .null], ["", .null]), (.chatCalendar, ["42", 1770000000], ["42", 1770000000]),
            (.communityView, ["42"], ["42"]), (.communityEdit, ["42"], ["42"]),
            (.channelAdmins, ["10"], ["10"]), (.channelAdminInfo, ["10", "77"], ["10", "77"]),
            (.recentActionsHistory, ["weekend", 8192, ["10"]], ["weekend", 8192, ["10"]]), (.recentActionsHistory, ["", 65211, .null], ["", 65211, .null]),
            (.loginWidgetEmoji, [.null], [.list([])]), (.videoRecorderDuration, [true], [true]),
        ]
        for (read, args, expected) in valid {
            XCTAssertEqual(LoomReadRequest(read, args)?.values, expected, "\(read.rawValue)(\(args))")
        }

        let invalid: [(LoomAppDataRead, [Value])] = [
            (.downloadSettings, ["unknown"]), (.stars, ["true"]),
            (.inlineEmoji, ["0"]), (.inlineEmoji, ["bad"]), (.inlineEmoji, [.double(123.4)]), (.setContents, [-1]), (.emojiKeywords, [7]), (.emojiFound, ["cat", [7], [], true]),
            (.contactLink, [true, -1]), (.nonContactFee, ["true"]), (.shareStyle, ["invalid"]),
            (.animatedEmoji, [["🐈", 1]]), (.savedGifs, [1]), (.gifRestriction, [-1]), (.canSend, [1]), (.statusEmoji, [1]),
            (.peerList, [.list(Array(repeating: .string("1"), count: 201))]), (.playbackState, [""]),
            (.walletRequest, ["id"]), (.checkout, ["another"]), (.staking, ["unknown", true]), (.walletCard, [42]), (.depositFee, ["another"]),
            (.reactionSenders, [false]), (.mediaExists, [42]), (.chatThemeCatalog, ["true"]),
            (.composeRich, [["id": 0, "prompt": "hello"], true]), (.composeRich, [["id": 1, "prompt": ""], true]),
            (.composeRich, [["id": 1, "prompt": .string(String(repeating: "a", count: 1025))], true]),
            (.topics, [["peer": "bad", "generation": 0]]), (.discovery, ["a", "accounts"]),
            (.searchCommunity, [true, "", "", false, -1, "chats", "all"]), (.starsInvoice, ["5"]), (.premiumOptions, ["5"]), (.auction, [0]),
            (.starsRevenue, ["x"]), (.limitUsage, ["pinned", -1]), (.displayAs, ["invalid"]),
            (.room, [-1]), (.storyMentions, ["editor", 1]), (.viewers, ["hidden", "", ""]),
            (.articleTables, [500]), (.articleAudio, ["extra"]),
            (.agentModels, ["", "", .null, 1]), (.agentModels, ["p", "", 4, 1]), (.agentProviders, [-1]),
            (.linkPreview, ["draft", ""]), (.pollTimeline, [42, 0]), (.callInputLevel, [1]),
            (.aiGroupAgents, ["bad"]), (.assistantTabPresentation, ["yes"]), (.newsHiddenChannels, [["query": "a"]]),
            (.joinRequests, ["42", .string(String(repeating: "q", count: 200))]), (.joinRequests, ["x", ""]),
            (.inviteLinkDetails, ["42", ""]), (.inviteLinkDetails, ["42", .string(String(repeating: "l", count: 600))]), (.inviteLinkDetails, ["x", "https://t.me/+AbC"]),
            (.inviteLinks, ["42", "admin"]), (.businessRecipients, [["groups"]]), (.businessMessage, ["hello"]),
            (.affiliatePrograms, ["42", "yes"]), (.affiliateProgram, ["42", .null]),
            (.directory, ["no"]), (.botUsername, ["HelpBot", "true"]), (.permissions, ["x"]),
            (.notificationSounds, [["kind": "category", "category": "secret"]]), (.notificationCategory, ["other"]), (.notificationException, ["x", "stories"]),
            (.monetizationRevenue, ["", false]), (.createPasskey, [-1]), (.starsSubscription, [""]), (.starsSubscription, [1]),
            (.groupStats, []), (.channelBoosts, ["x"]), (.postStats, ["-100"]),
            (.proxyPing, [["kind": "socks5", "host": "proxy.example", "port": 1080]]),
            (.checkUsername, [1]), (.checkUsername, []), (.checkUsername, [.string(String(repeating: "a", count: 257))]),
            (.checkThemeSlug, [false]), (.settingsCatalog, ["unknown"]),
            (.groupStickerPack, ["bad"]), (.stickerPackById, ["", "20"]), (.resolveStickerPack, [""]), (.searchEmojiPacks, [""]),
            (.discussionLink, ["bad"]), (.channelMembers, ["bad"]), (.visibility, ["bad"]), (.checkPublicName, ["fresh", "bad"]),
            (.avatarDefaults, ["bad", "🤖"]), (.avatarDefaults, ["100"]), (.chatCalendar, ["bad", 1770000000]),
            (.topicEmoji, [1]), (.transferStatus, ["slot", .list(["a", "a"])]), (.transferStatus, ["slot", .list([1])]),
            (.transferStatus, ["slot", .list((0...256).map { .string(String($0)) })]),
            (.premiumBoarding, [["source": "settings"]]),
            (.recentActionsHistory, ["extra"]), (.loginWidgetEmoji, [1]), (.authStep, ["bogus"]), (.videoRecorderDuration, ["yes"]),
        ]
        for (read, args) in invalid { XCTAssertNil(read.normalized(args), "\(read.rawValue)(\(args))") }
        for badBot in ["a", "1TestBot", "bad name", "bad-username", "ßTestBot", String(repeating: "a", count: 33)] {
            XCTAssertNil(LoomAppDataRead.botUsername.normalized([.string(badBot)]))
        }
        XCTAssertEqual(LoomAppDataRead.authState.scope, .auth)
        XCTAssertEqual(LoomAppDataRead.authStep.scope, .auth)
        XCTAssertEqual(LoomAppDataRead.starsRevenue.scope, .account)
        XCTAssertEqual(LoomAppDataRead.networkUsage.scope, .account)
        XCTAssertEqual(LoomAppDataRead.passcodeSettings.scope, .account)
        XCTAssertEqual(LoomAppDataRead.lockdownPrivacy.scope, .account)
        XCTAssertEqual(LoomAppDataRead.videoRecorderStatus.scope, .app)
        XCTAssertNil(LoomAppDataAction.prepareDraft.normalized([""]))
        XCTAssertNil(LoomAppDataAction.commitDraft.normalized([0, "direct"]))
        XCTAssertNil(LoomAppDataAction.commitDraft.normalized([1, "unknown"]))
        XCTAssertNil(LoomAppDataAction.playMedia.normalized(["slot"]))
        XCTAssertEqual(LoomAppDataAction.dismissPremiumPerk.normalized(["stories"]), ["stories"])
        XCTAssertNil(LoomAppDataAction.dismissPremiumPerk.normalized([""]))
        XCTAssertEqual(LoomAppDataAction.logPremiumAccept.normalized([]), [])
        XCTAssertNil(LoomAppDataAction.logPremiumAccept.normalized(["extra"]))
        XCTAssertEqual(LoomAppDataWrite.cachePeers.normalized([["10", "20"]]), [["10", "20"]])
        XCTAssertNil(LoomAppDataWrite.cachePeers.normalized([["bad"]]))
    }

    func testActionNormalizationAndScopes() {
        let token = Value.string(UUID().uuidString)
        let privacy: Value = ["sendAs": "", "selected": "contacts", "screenshots": false, "pin": true,
                              "audiences": ["everyone": [], "contacts": ["42"], "friends": [], "selected": []]]
        let pollDraft: Value = ["question": "Q", "options": [["id": "opt_1", "text": "A"]]]
        let proxyServer: Value = ["kind": "socks5", "host": "proxy.example", "port": 1080, "username": "sam", "address": "x"]
        let proxyClean: Value = ["kind": "socks5", "host": "proxy.example", "port": 1080, "username": "sam"]

        for action: LoomAppDataAction in [.measurePasscode, .refreshDataStorageUsage, .resetAutoDownload,
                                          .storageUsageClearSelected, .storageUsageScrollTop, .clearRecentSettings,
                                          .deleteHiddenSpace, .channelAdminTwoStep, .recentActionsLoadMore, .recentActionsPlayAudio,
                                          .recentActionsRestoreAudio, .foldersCreate, .channelWallpapersCancelImport,
                                          .cancelWallpaperImport, .wallpaperPreviewToggleBlur, .giveawayCelebrate,
                                          .installUpdateWithNotes, .videoRecorderStart, .cancelPollRewrite] {
            XCTAssertEqual(action.normalized([]), [], action.rawValue)
        }
        let valid: [(LoomAppDataAction, [Value], [Value])] = [
            (.sendAttachments, ["sent", false, "online", true, "sendMenu"], ["sent", false, "online", true, "sendMenu"]),
            (.searchGifs, ["page", "trending", "", "", 0, 0], ["page", "trending", "", "", 0, 0]),
            (.submitPayment, [.double(200), true], [200, true]), (.savedVote, [1, [], true], [1, [], true]),
            (.mediaSetPinned, ["pinned", [3, 1], [1]], ["pinned", [3, 1], [1]]),
            (.mediaSetPinned, ["unpinned", [], []], ["unpinned", [], []]),
            (.mediaPrepareDeleteStories, [[4, 5]], [[4, 5]]),
            (.mediaDeleteStories, [[4, 5], token], [[4, 5], token]), (.mediaDeleteAlbum, [9, token], [9, token]),
            (.rewritePoll, [pollDraft], [pollDraft]),
            (.sendPoll, [pollDraft], [pollDraft]),
            (.postStory, [privacy, "", [], 24, ["1"]], [privacy, "", [], 24, ["1"]]),
            (.savePostPreferences, [privacy], [privacy]),
            (.setShortcuts, [[["id": "quick_search", "key": ""], ["id": 4], "bad"], []], [[["id": "quick_search", "key": ""]], []]),
            (.setPasscodeTimeout, [.int(Int(Int32.max) + 1)], [.int(Int(Int32.max))]),
            (.reviewJoinRequest, ["42", "7", true], ["42", "7", true]), (.reviewAllJoinRequests, ["42", false], ["42", false]),
            (.moreJoinRequests, ["42", "bo"], ["42", "bo"]), (.moreInviteImporters, ["42", "https://t.me/+AbC", true], ["42", "https://t.me/+AbC", true]),
            (.moreInviteLinks, ["42", ""], ["42", ""]),
            (.renameBusinessLink, ["https://t.me/m/a", ""], ["https://t.me/m/a", ""]), (.deleteBusinessLink, ["https://t.me/m/a"], ["https://t.me/m/a"]),
            (.renameQuickReply, [.double(5), .string(String(repeating: "あ", count: 32))], [5, .string(String(repeating: "あ", count: 32))]), (.deleteQuickReplies, [[1, 2]], [[1, 2]]),
            (.moreAffiliatePrograms, ["42", "revenue"], ["42", "revenue"]), (.leaveAffiliateProgram, ["42", "https://t.me/bot?start=_tgr_a"], ["42", "https://t.me/bot?start=_tgr_a"]),
            (.toggleNotification, ["calls"], ["calls"]), (.toggleImportantStories, ["stories"], ["stories"]),
            (.muteExceptionUntil, [7, .double(1_900_000_000)], ["7", 1_900_000_000]),
            (.removeExceptions, ["groupChats", [1, "2", "1"]], ["groupChats", ["1", "2"]]),
            (.saveException, ["7", "privateChats", "on", "", "cloud.8"], ["7", "privateChats", "on", "", "cloud.8"]),
            (.verifyCurrentPasscode, ["verified"], ["verified"]), (.checkNewPasscode, ["checked", true], ["checked", true]), (.applyPasscode, ["applied", false], ["applied", false]),
            (.setDownloadFolder, ["/tmp/downloads"], ["/tmp/downloads"]), (.setAutoDownload, [true], [true]), (.setAutoplayGifs, [false], [false]), (.setAutoplayVideos, [true], [true]),
            (.monetizationLoadMore, ["42", "TON"], ["42", "TON"]), (.monetizationOpenTransaction, ["42", "tx.1"], ["42", "tx.1"]),
            (.monetizationSetAdsRestricted, ["42", true], ["42", true]),
            (.monetizationAuthorizeWithdrawal, ["42", "url", 1000, "T", "D", "F", "E", "M"], ["42", "url", 1000, "T", "D", "F", "E", "M"]),
            (.monetizationAuthorizeWithdrawal, ["42", "url", .null, "T", "D", "F", "E", "M"], ["42", "url", .null, "T", "D", "F", "E", "M"]),
            (.storageUsageSetEditing, [true], [true]), (.storageUsageClearAll, [["photos", "videos"], false], [["photos", "videos"], false]),
            (.storageUsageLimit, [16], [16]), (.storageUsageKeepMedia, ["groups", 86400], ["groups", 86400]),
            (.storageUsageChatOpen, [42], ["42"]), (.storageMediaSelect, ["1_0_5", "paint", true], ["1_0_5", "paint", true]),
            (.storageMediaSelect, ["1_0_5", "toggle"], ["1_0_5", "toggle"]), (.storageMediaClear, ["1_0_5"], ["1_0_5"]),
            (.colorBoost, [], [.null, 0]), (.developerSet, ["logs", false], ["logs", false]), (.openSection, ["privacy"], ["privacy", ""]),
            (.cancelStarsSubscription, ["sub1", true], ["sub1", true]), (.moreBoosters, [-100], ["-100"]),
            (.addProxy, [proxyServer], [proxyClean]), (.editProxy, [""], [""]),
            (.setMessagePrivacy, [["mode": "paid", "price": 25, "nanos": 12]], [["mode": "paid", "price": 25, "nanos": 12]]), (.setMessagePrivacy, [.null], [.null]),
            (.setStorageExceptionTimeout, [7, 86400], ["7", 86400]), (.removeStorageExceptions, [["7", 8, "7"]], [["7", "8"]]),
            (.disableLockdown, [["title": "T", "text": "X", "ok": "Off", "extra": 1]], ["T", "X", "Off"]),
            (.setLockdownRule, ["bots", "never"], ["bots", "never"]), (.confirmDissolve, ["dissolved"], ["dissolved"]),
            (.confirmSlide, [0.5, 0.2, "slid"], [.double(0.5), .double(0.2), "slid"]), (.confirmInteracting, [true], [true]),
            (.setAccountTimeout, [15811200], [15811200]), (.setNightHours, [0, 23], [0, 23]), (.setNightHours, [4, .null], [4, .null]), (.setNightHours, [.null, 9], [.null, 9]),
            (.previewEmojiPack, ["12", true], ["12", true]), (.createDiscussionGroup, ["groupCreated", "Chat"], ["groupCreated", "Chat"]),
            (.moreChannelMembers, ["100"], ["100"]), (.setMembersHidden, ["100", true], ["100", true]), (.clipboardURL, ["clipboard"], ["clipboard"]),
            (.refreshCommunity, ["42"], ["42"]), (.pickCommunityChat, ["42", "Add", "picked"], ["42", "Add", "picked"]),
            (.pickCommunityPhoto, ["42", "failed"], ["42", "failed"]), (.cancelCommunityPhoto, ["42"], ["42"]),
            (.channelAdminsOpen, ["10", "77"], ["10", "77"]),
            (.channelAdminsRemove, ["10", "removed", "77"], ["10", "removed", "77"]),
            (.channelAdminUpgradeForTransfer, ["10", "up"], ["10", "up"]),
            (.channelAdminTransfer, ["10", "77", "done", "T", "D", ["generic": "err"]], ["10", "77", "done", "T", "D", ["generic": "err"]]),
            (.recentActionsMessages, [["10"], ["10"], "a", "Original"], [["10"], ["10"], "a", "Original"]), (.recentActionsMenu, [[]], [[]]), (.recentActionsOpenPeer, ["42"], ["42"]), (.recentActionsFocusMessage, [7], [7]),
            (.foldersOpen, ["4"], ["4"]), (.foldersAddRecommended, [1], [1]), (.foldersMove, [0, 2], [0, 2]),
            (.foldersSidebarSelect, ["-1", true], ["-1", true]), (.foldersSidebarSelect, [2, false], ["2", false]),
            (.foldersSidebarPerform, ["3", "unmute"], ["3", "unmute"]), (.foldersSidebarMove, [2, 1], [2, 1]),
            (.foldersSidebarEdit, [], []),
            (.foldersSetSidebar, [true], [true]), (.foldersSetTags, [false], [false]), (.foldersRemove, ["4"], ["4"]),
            (.folderEditorEdit, [["removed": "101"]], [["removed": "101"]]), (.folderEditorPickIcon, ["folderIcon"], ["folderIcon"]),
            (.folderEditorOpenPeer, ["201"], ["201"]),
            (.folderEditorCreateInviteLink, ["err"], ["err"]),
            (.folderEditorOpenInviteLink, ["err", "https://t.me/addlist/abc"], ["err", "https://t.me/addlist/abc"]),
            (.folderEditorDeleteLink, ["done", "https://t.me/addlist/abc"], ["done", "https://t.me/addlist/abc"]),
            (.channelWallpapersImportFile, ["custom", "done"], ["custom", "done"]),
            (.previewWallpaper, ["accent"], ["accent"]), (.applyWallpaper, ["default"], ["default"]),
            (.deleteWallpaper, ["cloud-1"], ["cloud-1"]), (.importWallpaper, ["imported"], ["imported"]),
            (.wallpaperPreviewSetColors, [[0xff112233], 45], [[0xff112233], 45]),
            (.wallpaperPreviewRotate, [90], [90]), (.wallpaperPreviewRotate, [.null], [.null]),
            (.wallpaperPreviewSelectPattern, ["none"], ["none"]), (.wallpaperPreviewSetIntensity, [80], [80]), (.wallpaperPreviewApply, [true], [true]),
            (.giveawayPickRecipients, ["picked", ["1", "2"], true], ["picked", ["1", "2"], true]),
            (.giveawayPickRecipients, ["picked", ["1"]], ["picked", ["1"]]),
            (.giveawayPickChannel, ["picked", []], ["picked", []]),
            (.giveawayPurchase, ["done", ["mode": "stars"]], ["done", ["mode": "stars"]]),
            (.videoRecorderSeekPreview, [[0.5, 2.0], 1.25, true], [[0.5, 2.0], .double(1.25), true]),
            (.videoRecorderSubmitAtLimit, ["limitRequested"], ["limitRequested"]),
        ]
        for (action, args, expected) in valid {
            XCTAssertEqual(LoomActionRequest(action, args)?.values, expected, "\(action.rawValue)(\(args))")
        }

        let invalid: [(LoomAppDataAction, [Value])] = [
            (.dismissNotice, ["other"]), (.renameDevice, [.string(String(repeating: "🙂", count: 17))]),
            (.setArchiveField, ["unknown", true]), (.setArchiveField, ["keepArchivedFolders", "true"]), (.setDefaultTimer, [-1]),
            (.installSets, [["1", "bad"]]), (.moveSticker, ["moved", "1", "7", -1]),
            (.editSticker, ["done", "1", "replace", ""]), (.editSticker, ["done", "1", "create", "7"]), (.deleteSticker, ["done", "1", "0"]),
            (.chooseMedia, ["result", "file", 0, "tile"]), (.chooseMedia, ["result", "file", .int(Int.max), "tile"]),
            (.copyEmoji, ["id", "a", 1]), (.setFocusEmoji, [""]),
            (.searchStickers, ["found", 1, "cat", "", -1, [:]]), (.retainStickerSearch, [1, [-1], []]), (.favoriteSticker, ["ok", "file", -1]),
            (.saveShareStyle, [true]), (.prepareAttachments, [""]),
            (.sendAttachments, ["sent", true, "invalid", false, "enter"]), (.sendAttachments, ["sent", true, "", "yes", "enter"]),
            (.forgetAnimatedEmoji, ["abc_12"]), (.setSkinTone, ["", .null, ""]),
            (.movePinned, [0, -1]), (.movePinned, [1, 1]),
            (.searchGifs, ["page", "recent", "", "", 0, 0]), (.searchGifs, ["page", "search", "", "", 0, 6]),
            (.setGifSaved, ["", true]), (.cancelGifSearch, []),
            (.setStickerSuggestion, ["other"]), (.setQuickReaction, [["stars": true]]), (.setQuickReaction, [["custom": 0]]),
            (.replayMedia, ["hero", "other"]), (.replayMedia, [1]),
            (.resaleCurrencies, [["USD"]]), (.resaleCollections, [["1", "2", "3", "4", "5", "6"]]), (.resaleSort, ["other"]),
            (.walletRecipient, [0, "text"]), (.walletPeer, ["unknown", "missing"]), (.deleteReceived, ["other"]), (.convert, ["event", "other"]),
            (.selectCollection, [.int(Int.max)]), (.setNotifications, ["true"]),
            (.selectCollectible, [-1]), (.displayOnProfile, ["slug", "yes", "done"]), (.placeCollectible, [true, "done", -1]),
            (.walletAnswer, [1, "yes", false]), (.enableBackup, ["secret"]), (.deleteWallet, ["wallet"]),
            (.editWord, ["word"]), (.applySuggestion, [24, 1]), (.applySuggestion, [0, 4]), (.submitWords, [["word"]]), (.clearWords, [.int(Int.max)]),
            (.walletNext, ["bad"]), (.showWalletCard, ["bad"]), (.withdrawRevenue, ["unknown"]),
            (.setTransferAmount, [-1, true]), (.submitTransfer, ["recipient"]),
            (.confirmTransfer, ["other"]), (.decryptComment, ["other"]), (.setTransferComment, [.string(String(repeating: "x", count: 5000))]),
            (.approveWalletRequest, [["failed": "Failed", "connectedTitle": "OK", "amount": 100]]), (.rejectWalletRequest, ["other"]),
            (.selectShipping, [-1]), (.savePaymentMethod, [.null]), (.preparePayment, ["secret"]),
            (.submitPayment, [.double(1.25), false]), (.submitPayment, [0, "yes"]), (.submitPayment, [0, true, "token"]),
            (.disconnectWallet, [.null]), (.disconnectWallet, [""]), (.disconnectWallet, ["1", "2"]), (.disconnectWallet, ["9223372036854775808"]),
            (.submitStake, [true, 0, true]), (.submitStake, [true, -1, false]), (.submitStake, [1, 1, true]), (.submitStake, [true, 1, "yes"]),
            (.createWallet, ["password"]), (.resetWalletTooltip, [1]), (.prepareDeposit, ["another"]),
            (.craft, [["Rose-7", "Rose-7"]]), (.craft, [["a", "b", "c", "d", "e"]]),
            (.sendPaidReaction, [0, .null, "knob"]), (.sendPaidReaction, [1, "bad", "knob"]), (.reactionPrivacy, ["bad"]),
            (.consumeMedia, ["anotherMessage"]), (.dissolveMedia, ["", "close"]), (.dissolveMedia, ["media", 3]),
            (.applyChatTheme, ["", true]), (.moderate, [["delete": true]]),
            (.finishFeeException, ["", true, true]), (.finishFeeException, ["once", "false", true]),
            (.dismissUpdates, [0]), (.dismissUpdates, [-1]), (.dismissUpdates, ["7"]), (.dismissUpdates, [.int(Int.max)]), (.dismissUpdates, [7, 8]),
            (.reorderFolders, [0, 0]), (.reorderFolders, [-1, 2]), (.reorderFolders, [1, -1]), (.reorderFolders, [1]),
            (.controlDownload, ["d1", "delete"]), (.filterInventory, [["unique": true]]), (.sortInventory, ["invalid"]),
            (.reorderSaved, [["5", "5"]]), (.deleteSaved, ["bad"]), (.changeCommunityLink, ["invalid", .null]), (.payStars, [123]),
            (.loadPollVoters, [42, 0, "AQ=="]), (.copyPollText, [42, 9, ""]), (.loadCommonGroups, ["invalid"]),
            (.roomSetVolume, ["12", .int(Int.max), false]), (.setMainTab, ["", "music"]),
            (.cancelSharedMedia, ["files", "m1", 1]), (.fetchSharedMedia, ["files", ""]), (.enableSensitiveMedia, [""]),
            (.savedVote, [1, ["bad option"], true]), (.pollsPage, ["invalid"]), (.submitAlbumStories, [["1"], ["1"]]),
            (.mediaDeleteStories, [[4, 5], ""]), (.mediaDeleteAlbum, [9, ""]),
            (.mediaDeleteStories, [[], token]), (.mediaDeleteStories, [[4, .int(Int.max)], token]),
            (.mediaSetPinned, ["pinned", [1, "3"], []]),
            (.sendPoll, [["question": "Q"]]), (.addPollOption, [["text": "A"]]),
            (.uploadPollMedia, [""]),
            (.postStory, [["sendAs": "", "selected": "contacts", "screenshots": false, "pin": true, "audiences": ["everyone": []]], "", [], 24, ["1"]]),
            (.postStory, [["sendAs": "", "selected": "contacts", "screenshots": false, "pin": true, "audiences": ["everyone": [], "contacts": ["invalid"], "friends": [], "selected": []]], "", [], 24, ["1"]]),
            (.setArticleSerif, [1]), (.deleteRecentCalls, [[1], true]),
            (.removeMember, ["group", "invalid", "failed"]), (.refreshMemberStories, ["group", ["invalid"]]),
            (.setInputMode, ["unknown"]), (.recordGroup, [true, .null, "no"]),
            (.rateCall, ["", 3, "", false, true]), (.rateCall, ["id", 3, "", false, "yes"]),
            (.loadPollTimeline, [42, .int(Int.max)]), (.resetNetworkUsage, [true]),
            (.setCallDevice, ["unknown", "usb"]), (.setCallDevice, ["camera", .null]),
            (.setCaptureSource, ["desktop:"]), (.setCaptureSource, ["other:front"]), (.setCaptureMicrophone, ["true"]),
            (.aiAccessSetLevel, ["general", "invalid"]), (.aiAgentEditorSave, ["Name", "Inst", "notBool"]),
            (.dictatorShowInFinder, ["nope"]), (.shortcutLibraryMove, ["s1", "bad"]),
            (.aiProfileSetMembers, [2, ["bad"]]), (.assistantSidebarDragSection, ["s", "bad", false, []]),
            (.setNewsView, [2]), (.newsHomeSelectTab, [2]),
            (.openModel, [true]), (.showModelInFinder, [true]), (.saveModelAs, [true]),
            (.chooseSkin, [""]), (.setShortcuts, [[]]), (.setShortcuts, ["cmd+K", []]),
            (.setSpeechLiveText, ["on"]), (.deleteSpeechModels, [true]),
            (.reviewJoinRequest, ["42", "7", "yes"]), (.moreInviteImporters, ["42", "https://t.me/+AbC", "requested"]),
            (.renameBusinessLink, ["", "Shop"]), (.deleteBusinessLink, [1]),
            (.renameQuickReply, [0, "hello"]), (.renameQuickReply, [5, ""]), (.reorderQuickReplies, [[1, "a"]]),
            (.moreAffiliatePrograms, ["42", "name"]), (.leaveAffiliateProgram, ["42", ""]),
            (.toggleNotification, ["unknown"]), (.setReactionNotifications, ["friends"]), (.resetNotifications, [true]),
            (.setExceptionPreviews, ["7", "true"]), (.removeExceptions, [["1"]]),
            (.saveException, ["7", "privateChats", "maybe", "", ""]), (.setNotificationTone, [["kind": "reactions"], ""]),
            (.applyPasscode, [""]), (.applyPasscode, []), (.applyPasscode, ["checked", "yes"]), (.verifyCurrentPasscode, [""]),
            (.setDownloadFolder, [""]), (.monetizationLoadMore, ["42", "EUR"]),
            (.monetizationAuthorizeWithdrawal, ["42", "url", 0, "T", "D", "F", "E", "M"]),
            (.storageUsageClearAll, [["bogus"], false]), (.storageUsageLimit, [10]), (.storageUsageKeepMedia, ["other", 86400]),
            (.storageMediaSelect, ["1_0_5", "other"]),
            (.cancelStarsSubscription, ["sub1"]), (.cancelStarsSubscription, ["sub1", "yes"]),
            (.moreBoosters, []), (.saveProxy, ["mtp", "host", "443", .null, false, "secret"]), (.connectProxy, [""]),
            (.addProxy, [["kind": "http", "host": "a", "port": 1]]), (.addProxy, [["kind": "mtp", "host": "", "port": 1]]),
            (.addProxy, [["kind": "mtp", "host": "a", "port": 70000]]), (.addProxy, [["kind": "mtp", "host": "a", "port": 1, "secret": 5]]),
            (.setMessagePrivacy, [["mode": "paid", "price": 0, "nanos": 0]]), (.setMessagePrivacy, [["mode": "contacts", "price": 1, "nanos": 0]]),
            (.setMessagePrivacy, [["mode": "other", "price": 0, "nanos": 0]]), (.setMessagePrivacy, [["mode": "paid", "price": .double(1.5), "nanos": 0]]),
            (.setMessagePrivacy, [["mode": "paid", "price": 1, "nanos": 1000000000]]),
            (.setStorageExceptionTimeout, ["7", 0]), (.addStorageExceptions, [[]]), (.addStorageExceptions, [["x"]]),
            (.disableLockdown, []), (.disableLockdown, [["title": "T", "text": 1, "ok": "Off"]]),
            (.setLockdownRule, ["bots", "sometimes"]), (.setLockdownRule, ["", "allow"]),
            (.confirmDissolve, [""]), (.confirmSlide, [0.5, -1, ""]), (.confirmInteracting, ["yes"]),
            (.themeFontSize, [19]), (.pickAvatar, ["remote"]),
            (.setAccountTimeout, [-1]), (.setAccountTimeout, [0]), (.setAccountTimeout, [.int(Int(Int32.max) + 1)]),
            (.savePrivacyRule, [["setting": "invalid"]]), (.privacyExceptions, ["p2p", "Calls"]),
            (.setNightHours, [.null, .null]), (.setNightHours, [-1, 2]), (.setNightHours, [1, 24]), (.setNightHours, [1]),
            (.setNightMode, ["unknown"]),
            (.twoStepCheck, ["checked", "secret"]), (.twoStepHoldPassword, ["secret"]), (.twoStepSetPassword, ["saved", "secret", "", ""]),
            (.deleteHiddenSpace, ["secret"]), (.previewEmojiPack, ["12", "yes"]),
            (.createDiscussionGroup, ["", "Chat"]), (.setMembersHidden, ["100"]), (.clipboardURL, [""]), (.clipboardURL, []),
            (.folderEditorEdit, [9]), (.wallpaperPreviewSetColors, [[], 0]), (.wallpaperPreviewSetIntensity, [120]),
            (.previewWallpaper, [""]), (.cancelWallpaperImport, ["x"]), (.installUpdateWithNotes, [true]),
            (.loginWidgetDecline, [""]),
            (.authSendCode, [""]), (.authClearError, ["qr"]), (.authSubmitSecret, ["phone"]), (.authClearSecret, ["password"]),
            (.authSubmitSignup, ["", "Lee", ""]),
            (.videoRecorderSeekPreview, [[0.5, 2.0], .double(.nan), true]), (.videoRecorderSubmitAtLimit, [""]),
        ]
        for (action, args) in invalid { XCTAssertNil(action.normalized(args), "\(action.rawValue)(\(args))") }
        for appAction: LoomAppDataAction in [.openModel, .showModelInFinder, .saveModelAs, .setShortcuts, .confirmDissolve, .confirmSlide, .confirmInteracting, .enableLockdown, .clipboardURL, .installUpdateWithNotes, .activateApp, .videoRecorderStart] {
            XCTAssertEqual(appAction.scope, .app, appAction.rawValue)
        }
    }

    func testWriteNormalizationAndScopes() {
        let link = Value.string("https://t.me/+AbC")
        for write: LoomAppDataWrite in [.createBusinessLink, .checkStarsWithdrawal, .customStyleSlugs, .hiddenSpaceOpen, .checkHiddenPhrase, .declineTerms, .folderEditorSave] {
            XCTAssertEqual(write.normalized([]), [], write.rawValue)
        }
        let valid: [(LoomAppDataWrite, [Value], [Value])] = [
            (.setChatbot, [.null], [.null]),
            (.setChatbot, [["bot": "42", "exclude": false, "categories": ["nonContacts", "contacts"], "peers": [3], "rights": 15]],
             [["bot": "42", "exclude": false, "categories": ["contacts", "nonContacts"], "peers": ["3"], "excluded": [], "rights": 15]]),
            (.setBusinessMessage, ["greetings", ["shortcutId": 21, "exclude": false, "ids": ["201"], "period": 28]],
             ["greetings", ["shortcutId": 21, "exclude": false, "ids": ["201"], "period": 28]]),
            (.setBusinessMessage, ["away", .null], ["away", .null]),
            (.listForSale, [20000000, "ton"], [20000000, "ton"]),
            (.sendGiftOffer, ["42", "Gift-1", ["currency": "TON", "amount": 1_000_000_000, "duration": 120]], ["42", "Gift-1", "TON", 1_000_000_000, 120, .null]),
            (.saveSharedMedia, ["photos", "m1", .null], ["photos", "m1", .null]), (.saveSharedMedia, ["photos", "m1", 720], ["photos", "m1", 720]),
            (.showSenderBoost, ["42"], ["42"]), (.saveAudience, ["blocked", ["42", "42"]], ["blocked", ["42"]]),
            (.configureAgent, ["p", "effort", "fast"], ["p", "effort", "fast"]),
            (.revokeInviteLink, ["42", link], ["42", link]),
            (.deleteInviteLink, ["42", link], ["42", link]), (.deleteRevokedInviteLinks, ["42", ""], ["42", ""]),
            (.createInviteLink, ["42", ["title": .null, "expireDate": .double(1765803600), "usageLimit": 10, "requestNeeded": false, "stars": .double(500)]],
             ["42", ["title": .null, "expireDate": 1765803600, "usageLimit": 10, "requestNeeded": false, "stars": 500]]),
            (.editInviteLink, ["42", link, ["title": "", "usageLimit": 0]],
             ["42", link, ["title": "", "expireDate": .null, "usageLimit": 0, "requestNeeded": .null, "stars": .null]]),
            (.setStarRefProgram, ["7", .double(188), .null], ["7", 188, .null]), (.setStarRefProgram, ["7", 100, 12], ["7", 100, 12]), (.setStarRefProgram, ["7", .null, 12], ["7", .null, .null]),
            (.fulfilStarsSubscription, ["sub1"], ["sub1"]), (.connectAffiliate, [42, 7], ["42", "7"]), (.firstVisibleContact, [["42", "17", "42"]], [["42", "17"]]),
            (.applyBoosts, [99, [1, .double(2)]], ["99", [1, 2]]), (.boost, [99, .double(3)], ["99", 3]),
            (.addBotAdmin, [10, 77, true, ["changeInfo", "welcome"], "Mod"], ["10", "77", true, ["changeInfo", "welcome"], "Mod"]),
            (.addBotAdmin, ["10", "77", false, [], .null], ["10", "77", false, [], .null]),
            (.setDataSensitive, [true], [true, false]), (.setDataSensitive, [true, true], [true, true]),
            (.openSettingsHelp, ["faq", false], ["faq", false]), (.deletePasskey, ["key"], ["key"]),
            (.chartDetail, ["chart:growthGraph#3", 1_700_000_000], ["chart:growthGraph#3", .double(1_700_000_000)]),
            (.deleteStyle, ["11", "22", true], ["11", "22", true]), (.styleExample, ["concise", 2], ["concise", 2]), (.createStyle, ["Pirate", "Arr", true, 123, 5], ["Pirate", "Arr", true, "123", 5]),
            (.foldersSidebarAllMuted, ["3"], ["3"]), (.foldersSidebarAllMuted, [-1], ["-1"]),
            (.editStyle, ["11", "-22", "Pirate", "Arr", false, "5"], ["11", "-22", "Pirate", "Arr", false, "5"]),
            (.setContactsOnly, [true], [true]), (.updateTheme, ["New", ""], ["New", ""]), (.createTheme, ["Evening Sky"], ["Evening Sky"]),
            (.leaveChannels, [["101", 102]], [["101", "102"]]), (.openSetting, ["42", .null], ["42", .null]), (.openSetting, ["42", 0], ["42", 0]),
            (.pickTheme, ["local", false], ["local", false]), (.updateProfile, [.null, .null, ""], [.null, .null, ""]), (.setUsername, ["ada"], ["ada"]), (.setUsername, [.null], [""]), (.setSponsoredEnabled, [false], [false]), (.setBirthday, [.null], [.null]),
            (.saveHiddenPhrase, [true], [true]), (.saveHiddenPhrase, [false], [false]),
            (.sendLoginEmailCode, ["ada@example.test"], ["ada@example.test"]), (.verifyLoginEmail, ["loginEmail.code"], ["loginEmail.code"]),
            (.nextResetCode, ["+1555", "h"], ["+1555", "h"]), (.cancelReset, ["h", "accountReset.code"], ["h", "accountReset.code"]),
            (.acceptTerms, ["1-2"], ["1-2"]), (.setGroupStickerPack, [42, ""], ["42", ""]), (.setGroupStickerPack, ["42", "99"], ["42", "99"]),
            (.setDiscussionLink, ["42", "", false], ["42", "", false]), (.setDiscussionLink, ["42", "99", true], ["42", "99", true]),
            (.setMemberRank, ["10", "20", "Lead"], ["10", "20", "Lead"]), (.setMemberRank, ["10", "20", ""], ["10", "20", ""]),
            (.addMembers, ["100", ["1", "2"]], ["100", ["1", "2"]]), (.setReactions, ["42", ["allowed": "all"]], ["42", ["allowed": "all"]]),
            (.setReactions, ["42", ["allowed": "empty", "starsAllowed": false]], ["42", ["allowed": "empty", "starsAllowed": false]]),
            (.setReactions, ["42", ["allowed": [["builtin": "👍"], ["custom": "99"]], "maxReactionCount": 5, "starsAllowed": true]],
             ["42", ["allowed": [["builtin": "👍"], ["custom": 99]], "maxReactionCount": 5, "starsAllowed": true]]),
            (.createForumTopic, ["100", "General", ""], ["100", "General", .null]), (.createForumTopic, ["100", "Design", "77", 0x6FB9F0], ["100", "Design", "77", 0x6FB9F0]),
            (.editForumTopic, ["100", "5", "Design", "77", .null], ["100", "5", "Design", "77", .null]),
            (.editForumTopic, ["100", "1", .null, "", true], ["100", "1", .null, "", true]), (.editForumTopic, ["100", "5", "Design", .null, .null], ["100", "5", "Design", .null, .null]),
            (.setVisibility, ["100", ["address": "fresh", "forwarding": true, "joinToSend": "members", "approve": false]],
             ["100", ["address": "fresh", "forwarding": true, "joinToSend": "members", "approve": false]]),
            (.setVisibility, ["100", ["address": .null, "forwarding": .null]], ["100", [:]]),
            (.prepareCalendarClear, ["42", 100, 200], ["42", 100, 200]), (.clearCalendarRange, ["42", 100, 200, true], ["42", 100, 200, true]),
            (.setCommunityCollapsed, ["42", true], ["42", true]), (.setCommunityLink, ["42", "7", .null], ["42", "7", .null]),
            (.setCommunityLink, ["42", "7", true], ["42", "7", true]), (.saveCommunity, ["42", .string(String(repeating: "あ", count: 128)), false], ["42", .string(String(repeating: "あ", count: 128)), false]),
            (.saveCommunity, ["42", .null, .null], ["42", .null, .null]), (.setBusinessLocation, [.string(String(repeating: "あ", count: 96)), .null, .null], [.string(String(repeating: "あ", count: 96)), .null, .null]), (.deleteCommunity, ["42"], ["42"]),
            (.toggleAntispam, ["10", true], ["10", true]), (.setSignatures, ["10", true, false], ["10", true, false]), (.checkOwnershipTransfer, ["77"], ["77"]),
            (.channelAdminUpdate, ["10", "77", ["changeInfo"], "Mod", false], ["10", "77", ["changeInfo"], "Mod", false]),
            (.channelAdminUpdate, ["10", "77", .null, .null, false], ["10", "77", .null, .null, false]),
            (.recentActionsOpenFilters, [.null], [.null]), (.recentActionsOpenFilters, [["full": false]], [["full": false]]),
            (.loginWidgetAccept, ["1", true, false, .null], ["1", true, false, .null]),
        ]
        for (write, args, expected) in valid {
            XCTAssertEqual(LoomWriteRequest(write, args)?.values, expected, "\(write.rawValue)(\(args))")
        }

        let invalid: [(LoomAppDataWrite, [Value])] = [
            (.unblock, ["bad"]), (.removeWebSession, ["0"]), (.verifyAge, ["bot"]), (.removeAllWebSessions, [1]),
            (.terminateSession, ["0"]), (.reviewSession, ["0", true]), (.reviewSession, ["bad", false]), (.reviewSession, ["42", "no"]), (.setSessionTTL, [.int(Int.max)]),
            (.setAcceptance, ["42", "secret", "no"]), (.setAcceptance, ["42", "any", true]),
            (.applyTimer, [.int(Int.max)]), (.installSet, [""]), (.exportMessageLink, [true, 1]), (.bidStatus, [0]),
            (.sendGift, [false, false, 0, "", []]), (.sendGift, [false, false, 11, "", []]), (.sendGift, [false, false, 1, "", [], "substitute"]),
            (.premiumWithStars, ["", ["invalid"]]), (.buyPremium, [3, "", [], "other"]), (.buyPremium, [0]),
            (.previewUpgrade, [true]), (.purchaseStars, []), (.upgradeGift, ["false"]), (.unlist, ["other"]),
            (.listForSale, [0, "stars"]), (.listForSale, [500, "usd"]), (.prepareFeeException, ["11", "bad"]),
            (.validatePayment, [["id": -1]]), (.tokenize, [["number": "invalid"]]),
            (.joinFolderInvite, [["bad"]]), (.removeLink, [""]), (.editLink, ["Lab", []]), (.deleteLink, ["unrelated"]),
            (.createChannel, ["", "", ""]), (.createGroup, ["Team", ["9"], -1, "", false, false]), (.createGroup, ["Team", ["9"], .null, "", true, false]),
            (.submitBid, [0]), (.acquiredGifts, [-1]), (.sendGiftOffer, ["42", "", ["currency": "XTR", "amount": 250, "duration": 86400]]),
            (.roomRemoveParticipant, ["invalid"]), (.roomToggleReminder, ["yes"]),
            (.saveSharedMedia, ["photos", "", 720]), (.saveAudience, ["blocked", ["42", "bad"]]), (.saveAudience, ["unknown", ["42"]]),
            (.configureAgent, ["p", "effort", "invalid"]),
            (.connectAgent, ["", "fixture"]), (.connectAgent, ["provider", ""]), (.connectAgent, ["provider", .string(String(repeating: "x", count: 4097))]),
            (.redial, [""]), (.joinConference, [""]), (.revokeConferenceLink, ["room", ""]), (.clearRecentCalls, ["yes"]),
            (.endGroup, [""]), (.aiProfileAddAgent, ["bad", 3]), (.refreshNewsInterests, [1]), (.newsListJoin, ["bad", true]),
            (.revokeInviteLink, ["42"]), (.revokeInviteLink, ["100", ""]), (.createInviteLink, ["42", ["usageLimit": -1]]), (.createInviteLink, ["42", ["stars": 0]]),
            (.createInviteLink, ["42", ["price": 5]]), (.createInviteLink, ["42", ["requestNeeded": "yes"]]),
            (.editInviteLink, ["42", link, ["stars": 100]]),
            (.setBusinessIntro, [.string(String(repeating: "x", count: 1025)), "", ""]), (.setBusinessHours, [["timezone": "UTC", "intervals": [[0, 30_000]]]]),
            (.setChatbot, [["bot": "x"]]), (.setBusinessMessage, ["greetings", ["shortcutId": 21, "ids": [], "period": 5]]),
            (.setBusinessMessage, ["away", ["shortcutId": 21, "ids": [], "schedule": "custom"]]),
            (.createBusinessLink, ["x"]), (.connectAffiliate, [42]), (.fulfilStarsSubscription, []), (.setStarRefProgram, ["7", 1000, .null]), (.setStarRefProgram, ["7", 100, 0]), (.firstVisibleContact, [["not-an-id"]]),
            (.joinInvite, [.string(String(repeating: "a", count: 300))]),
            (.createBot, ["77", "", "HelpBot", false]), (.createBot, ["77", "Help", "HelpBot", "false"]),
            (.setDefaultRights, ["42", .null]), (.setMemberRights, ["42", "7", 4, -1]), (.setBanned, ["42", "7", "yes"]),
            (.applyBoosts, ["99", []]), (.applyBoosts, ["99", [.double(1.5)]]), (.applyBoosts, ["99", [.int(Int(Int32.max) + 1)]]), (.applyBoosts, ["x", [1]]),
            (.boost, ["99", -1]), (.boost, ["99", .double(1.5)]), (.boost, ["99", .int(Int(Int32.max) + 1)]), (.boost, ["x", 1]),
            (.addBotAdmin, ["10", "77", true, ["unknown"], .null]), (.addBotAdmin, ["x", "77", true, [], .null]),
            (.addBotAdmin, ["10", "77", "yes", [], .null]), (.addBotAdmin, ["10", "77", true, [], 1]),
            (.setDataSensitive, ["yes"]), (.confirmColorGift, ["other"]),
            (.developerReset, ["other"]), (.openSettingsHelp, ["other", true]),
            (.deletePasskey, [""]), (.chartDetail, ["growthGraph", 1]), (.chartDetail, ["chart:a#1", .double(.infinity)]),
            (.deleteStyle, ["11", "22"]), (.deleteStyle, ["0", "22", false]), (.customStyleSlugs, ["x"]), (.styleExample, ["", 0]), (.styleExample, ["concise", -1]),
            (.createStyle, ["", "Arr", true, "123", 5]), (.createStyle, ["Pirate", "", true, "123", 5]),
            (.createStyle, ["Pirate", "Arr", true, "0", 5]), (.createStyle, ["Pirate", "Arr", "yes", "123", 5]),
            (.createStyle, ["Pirate", "Arr", true, "123", -1]),
            (.editStyle, ["", "22", "Pirate", "Arr", false, "5"]), (.editStyle, ["11", "x", "Pirate", "Arr", false, "5"]),
            (.setContactsOnly, ["yes"]),
            (.updateTheme, ["", "blue"]), (.createTheme, []), (.createTheme, ["  "]), (.createTheme, [.string(String(repeating: "a", count: 101))]),
            (.leaveChannels, [[]]), (.leaveChannels, [["x"]]), (.leaveChannels, ["101"]), (.openSetting, ["42", -1]), (.openSetting, ["x", 0]),
            (.pickTheme, ["local", 1]), (.updateProfile, [false, "", ""]), (.setUsername, []), (.setSponsoredEnabled, ["false"]), (.hiddenSpaceOpen, ["secret"]), (.checkHiddenPhrase, ["secret"]),
            (.saveHiddenPhrase, ["secret"]), (.saveHiddenPhrase, [true, "secret"]),
            (.sendLoginEmailCode, [""]), (.sendLoginEmailCode, [1]), (.verifyLoginEmail, []),
            (.nextResetCode, ["+1555", ""]), (.cancelReset, ["h"]),
            (.acceptTerms, [""]), (.acceptTerms, [1]), (.acceptTerms, []), (.declineTerms, ["GDPR"]),
            (.setGroupStickerPack, ["42", "bad"]), (.setDiscussionLink, ["42", "bad", true]),
            (.setMemberRank, ["bad", "20", "Lead"]), (.setMemberRank, ["10", "20", .string(String(repeating: "a", count: 65))]),
            (.addMembers, ["100", []]),
            (.setReactions, ["42", ["allowed": "invalid"]]), (.setReactions, ["42", ["allowed": "all", "maxReactionCount": 0]]), (.setReactions, ["bad", ["allowed": "all"]]),
            (.createForumTopic, ["100", "", ""]), (.createForumTopic, ["bad", "Design", ""]),
            (.editForumTopic, ["100", "bad", "Design", "", .null]),
            (.setVisibility, ["100", ["joinToSend": "invalid"]]), (.setVisibility, ["bad", [:]]),
            (.prepareCalendarClear, ["42", 100]), (.clearCalendarRange, ["42", 100, 200, 1]),
            (.loginWidgetRefresh, [""]), (.loginWidgetVerify, ["1", ""]), (.loginWidgetAccept, ["1", true, false, ""]),
            (.authApplyLanguage, [""]),
            (.setNewsTranslation, ["bad code!", []]),
        ]
        for (write, args) in invalid { XCTAssertNil(write.normalized(args), "\(write.rawValue)(\(args))") }
        XCTAssertEqual(LoomAppDataWrite.authApplyLanguage.scope, .auth)
    }

    func testPeerHeaderPhotoAndOnlineCountsNormalizeAndDeliver() throws {
        XCTAssertEqual(LoomAppDataRead.expandedPhoto.normalized([""]), [""])
        XCTAssertEqual(LoomAppDataRead.expandedPhoto.normalized(["42"]), ["42"])
        XCTAssertNil(LoomAppDataRead.expandedPhoto.normalized(["bogus"]))
        XCTAssertEqual(LoomAppDataRead.avatarVideo.normalized([""]), [""])
        XCTAssertEqual(LoomAppDataRead.avatarVideo.normalized(["42"]), ["42"])
        XCTAssertNil(LoomAppDataRead.avatarVideo.normalized(["bogus"]))
        XCTAssertEqual(LoomAppDataRead.onlineCounts.normalized(["", ""]), ["", ""])
        XCTAssertEqual(LoomAppDataRead.onlineCounts.normalized(["42", ""]), ["", ""])
        XCTAssertEqual(LoomAppDataRead.onlineCounts.normalized(["42", "recent"]), ["42", "recent"])
        XCTAssertEqual(LoomAppDataRead.onlineCounts.normalized(["42", "small"]), ["42", "small"])
        XCTAssertNil(LoomAppDataRead.onlineCounts.normalized(["42", "all"]))

        let source = """
        import peers
        state photo = nil from peers.expandedPhoto("42")
        state video = nil from peers.avatarVideo("42")
        state counts = nil from peers.onlineCounts("42", "small")
        VStack {}
        """
        let runtime = try runtime(backend, source: source)
        XCTAssertEqual(Set(backend.started), ["peers.expandedPhoto|42", "peers.avatarVideo|42", "peers.onlineCounts|42|small"])
        backend.emitters["peers.expandedPhoto|42"]?(LoomAppDataUpdate(["id": "r1", "photo": "media:p1", "backdrop": "media:b1", "ready": true, "complete": true]))
        backend.emitters["peers.avatarVideo|42"]?(LoomAppDataUpdate(["id": "v1", "source": "peerHeader:avatarVideo:v1", "startTimestamp": 0.5]))
        backend.emitters["peers.onlineCounts|42|small"]?(LoomAppDataUpdate(["recent": 7, "total": 42]))
        drainMainQueue(flushing: runtime)
        XCTAssertEqual(runtime.value(of: "photo"), .record(["id": "r1", "photo": "media:p1", "backdrop": "media:b1", "ready": true, "complete": true]))
        XCTAssertEqual(runtime.value(of: "video"), .record(["id": "v1", "source": "peerHeader:avatarVideo:v1", "startTimestamp": .double(0.5)]))
        XCTAssertEqual(runtime.value(of: "counts"), .record(["recent": 7, "total": 42]))
        runtime.stopSources()
        XCTAssertEqual(Set(backend.cancelled), ["peers.expandedPhoto|42", "peers.avatarVideo|42", "peers.onlineCounts|42|small"])
    }
}
