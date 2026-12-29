@testable import AppWiring
import ChatUI
@testable import FeatureScreensUI
@testable import InputDataUI
import LoomUI
import PlatformServices
@_spi(Testing) import TelegramCore
@testable import TelegramStart
import ThemeTestSupport
import XCTest

final class StartArrivalsTests: OfflineAccountsTestCase {
    private static var started: TelegramStart?

    private let file = URL(fileURLWithPath: CommandLine.arguments[0]).path
    private var warnings: [String] = []
    private var commands: [String] { server.asked.filter { $0.contains("messages.startBot") } }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func link(_ bot: String, _ parameter: String) -> String { "tg://resolve?domain=\(bot)&start=\(parameter)" }

    private func start(_ links: [String], files: [String] = [], passcode: String? = nil) throws -> TelegramStart {
        Platform.install(Platform.headless())
        LoomPictureBackends.current = BlankInkBackend()
        if let passcode {
            _ = try StartFolder(folder) { _ in }
            Self.loggers.append(.shared)
            try updateDatabasePasscode(rootPath: folder.path, current: nil, code: passcode)
        }
        let start = try TelegramStart(folder: folder, size: TelegramStart.size, links: links, files: files) { [weak self] in self?.warnings.append($0) }
        Self.started = start
        Self.loggers.append(.shared)
        return start
    }

    private func app(_ start: TelegramStart) throws -> StartApp {
        let app = try XCTUnwrap(start.app)
        shared = app.shared
        shared.openAccounts(with: offlineHost())
        return app
    }

    private func signInBesideTwoBots() throws {
        let account = try XCTUnwrap(value(shared.openAccounts.signIns) { $0 != nil } ?? nil).account, now = Int32(Date().timeIntervalSince1970)
        _ = value(account.postbox.transaction { transaction in
            for (number, name) in [(Int64(101), "first_bot"), (102, "second_bot")] {
                let id = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(number))
                let bot = TelegramUser(id: id, accessHash: .personal(1), firstName: name, lastName: nil, username: name, phone: nil, photo: [], botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
                transaction.updatePeersInternal([bot]) { $1 }
                guard let entry = EngineCodableEntry(CachedResolvedByNamePeer(peerId: id, timestamp: now)) else { return XCTFail("Could not cache the test bot") }
                transaction.putItemCacheEntry(id: EngineItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.resolvedByNamePeers, key: CachedResolvedByNamePeer.key(name: name)), entry: entry)
                _ = transaction.addMessages((1 ... 2).map {
                    EngineTestStoreMessage(id: EngineMessage.Id(peerId: id, namespace: Namespaces.Message.Cloud, id: $0), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: now - 60 + $0, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id, text: "message \($0)", attributes: [], media: [])
                }, location: .UpperHistoryBlock)
                transaction.closeHistoryRange(peerId: id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
            }
        })
        try signIn(1)
    }

    private func startBesideAnUnfinishedSignIn(_ app: StartApp) throws {
        shared.openAccounts.start()
        try signInBesideTwoBots()
        shared.beginNewAuth(testingEnvironment: true)
        _ = value(shared.openAccounts.signIns) { $0 != nil }
        app.start()
    }

    private func button(in app: StartApp) -> (() -> Void)? {
        guard let chat = ChatController<StartContext>.binding(app.main?.pages.controller)?.chatInteraction, chat.presentation.historyCount ?? 0 > 1, case let .botStart(_, press) = chat.presentation.state else { return nil }
        return { press(chat) }
    }

    private func enterPasscode(in window: PortableWindow) throws {
        let passcode = try XCTUnwrap((LoomModals.controllers(in: window).last as? LoomScreenModal)?.screen.loomView).secretField("coldStartLock.passcode")
        XCTAssertTrue(wait { passcode.onSubmit != nil })
        passcode.onSubmit?("1234")
    }

    private func shares(in app: StartApp) -> [[String]] {
        LoomModals.controllers(in: app.window).compactMap { (($0 as? LoomScreenModal)?.screen.host() as ShareHost?)?.share as? ShareFilesObject }.map { $0.urls.map(\.path) }
    }

    func testALinkAndFilesFromBeforeThePasscodeOpenWithTheAccountAndTheBotWaitsForTheButton() throws {
        guard ProcessInfo.processInfo.environment["TELEGRAM_TEST_ALONE"] != nil else { return try runAlone("testALinkAndFilesFromBeforeThePasscodeOpenWithTheAccountAndTheBotWaitsForTheButton") }
        let start = try start([link("first_bot", "waited")], files: [file, file + ".gone"], passcode: "1234")
        XCTAssertTrue(wait { warnings.contains { $0.hasPrefix("Not shared") } })
        try enterPasscode(in: start.window)
        XCTAssertTrue(wait { start.app != nil })
        let app = try app(start)
        try startBesideAnUnfinishedSignIn(app)

        XCTAssertTrue(wait { button(in: app) != nil })
        XCTAssertEqual(commands, [])
        XCTAssertEqual(shares(in: app), [[file]])
        button(in: app)?()
        XCTAssertTrue(wait { commands.count == 1 })
        DispatchQueue.global().async { [folder, link = link("second_bot", "usual")] in _ = try? StartLinks.hold(folder, links: [link], openLinks: { _ in }, warn: { _ in }) }
        XCTAssertTrue(wait { commands.count > 1 })
        XCTAssertEqual(commands.map { $0.contains("waited") }, [true, false])
    }

    func testAProxyLinkWaitsForTheAccountBesideAnUnfinishedSignIn() throws {
        guard ProcessInfo.processInfo.environment["TELEGRAM_TEST_ALONE"] != nil else { return try runAlone("testAProxyLinkWaitsForTheAccountBesideAnUnfinishedSignIn") }
        let app = try app(start(["tg://socks?server=127.0.0.1&port=1080"]))
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, _ in XCTFail("asked as if nobody were signed in") }
        try startBesideAnUnfinishedSignIn(app)
        XCTAssertTrue(wait { LoomModals.controllers(in: app.window).contains { ($0 as? LoomScreenModal)?.screen.screenId == "proxy.alert" } })
    }

    func testFilesAreRefusedOnlyWithoutAnAccountAndOpenInOneWindowOverWhatTheUnlockOpens() throws {
        guard ProcessInfo.processInfo.environment["TELEGRAM_TEST_ALONE"] != nil else { return try runAlone("testFilesAreRefusedOnlyWithoutAnAccountAndOpenInOneWindowOverWhatTheUnlockOpens") }
        let app = try app(start([link("first_bot", "replaced"), link("first_bot", "last")])), files = ["a", "b"].map { folder.appendingPathComponent($0) }
        var refusals = 0
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, _ in refusals += 1 }
        app.start()
        app.open(.files(files), receivedWhileLocked: false)
        XCTAssertEqual(refusals, 0)
        try signInBesideTwoBots()
        XCTAssertEqual(refusals, 1)
        XCTAssertTrue(wait { !commands.isEmpty && shared.lock.isResolved })
        XCTAssertEqual(shares(in: app), [])

        XCTAssertTrue(shared.folder.key.change("1234"))
        _ = value(shared.accountManager.transaction { $0.setAccessChallengeData(.plaintextPassword(value: "")) })
        for (arrivals, shown) in [([.link(link("second_bot", "locked"))], []), ([.files([files[0]]), .files(files.reversed() + files)], [files.map(\.path)])] as [([StartArrival], [[String]])] {
            shared.lock.lock()
            XCTAssertTrue(wait { shared.lock.state.isPasscodeLocked })
            for arrival in arrivals { app.open(arrival, receivedWhileLocked: false) }
            XCTAssertTrue(shared.lock.deferUntilUnlock { LoomModals.closeAll(in: app.window) })
            XCTAssertEqual(shares(in: app), [])
            app.window.isKeyWindow = false
            try enterPasscode(in: app.window)
            XCTAssertTrue(wait { button(in: app) != nil && app.window.isKeyWindow && shares(in: app) == shown })
        }
        XCTAssertEqual(commands.map { $0.contains("last") }, [true])
    }
}
