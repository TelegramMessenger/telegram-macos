import AccountTestSupport
import ApiCredentials
import AppWiring
import ChatCore
@testable import InputDataUI
import LoomCore
import LoomSignalBridge
import LoomUI
import NetworkPrimitives
import PlatformServices
import SwiftSignalKit
import TelegramContext
@testable import TelegramCore
import TelegramMedia
import TelegramMediaResources
import TelegramScreenBackend
import ThemeTestSupport
@testable import TelegramStart
import TelegramUtils
import XCTest

extension XCTestCase {
    func value<T>(_ signal: Signal<T, NoError>, _ isExpected: @escaping (T) -> Bool = { _ in true }) -> T? {
        let arrives = expectation(description: "a value arrives")
        var result: T?
        let disposable = (signal |> filter(isExpected) |> take(1) |> deliverOnMainQueue).start(next: {
            result = $0
            arrives.fulfill()
        })
        wait(for: [arrives], timeout: 30)
        disposable.dispose()
        return result
    }

    func person(_ id: Int64) -> EnginePeer.Id { EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)) }

    func signIn(_ id: Int64, to account: UnauthorizedAccount, of manager: AccountManager<TelegramAccountManagerTypes>, state: EnginePreferencesEntry? = nil) {
        let user = TelegramUser(id: person(id), accessHash: nil, firstName: "Person \(id)", lastName: nil, username: nil, phone: id == 2 ? "15550100" : nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        _ = value(account.postbox.transaction { transaction in
            transaction.setPreferencesEntry(key: PreferencesKeys.simBindState, value: state)
            transaction.updatePeersInternal([user]) { $1 }
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: user.id, state: nil, invalidatedChannels: []))
        })
        _ = value(manager.transaction { transaction in
            transaction.updateRecord(account.id) { _ in AccountRecord(id: account.id, attributes: [.environment(AccountEnvironmentAttribute(environment: .test)), .sortOrder(AccountSortOrderAttribute(order: Int32(id)))], temporarySessionId: nil) }
            transaction.setCurrentId(account.id)
            transaction.removeAuth()
        })
    }
}

extension OpenAccounts.Host {
    static func offline(at root: String, manager: OfflineAccount.Manager, server: OfflineServer = OfflineServer(),
                        encryption: EngineValueBoxEncryptionParameters = OfflineAccount.encryption, supplementary: Bool = true) -> OpenAccounts.Host {
        let network = OfflineAccount.network(server)
        let open = { (entry: AccountEntry) in
            accountWithId(accountManager: manager, networkArguments: network, id: entry.id, encryptionParameters: encryption, supplementary: supplementary,
                          isSupportUser: false, rootPath: root, beginWithTestingEnvironment: entry.isTesting, backupData: nil, auxiliaryMethods: telegramAccountAuxiliaryMethods)
        }
        return OpenAccounts.Host(open: open, openSignIn: open, setup: { _ in }, cleanup: { .complete() }, signsInToTest: true)
    }
}

class OfflineAccountsTestCase: FolderTestCase {
    final class Server: OfflineServer {
        var answer: (String) -> Any? = { _ in nil }
        private let queue = Queue(name: "OfflineAccountsTestCase.Server")
        private let log = Atomic<[String]>(value: [])

        var asked: [String] { log.with { $0 } }

        override func add(_ request: NetworkEngineRequest) -> Disposable {
            let name = request.metadata.description
            _ = log.modify { $0 + [name] }
            guard let answer = answer(name) else { return EmptyDisposable }
            queue.justDispatch {
                guard let error = answer as? MTRpcError else {
                    return request.completed(.success(NetworkEngineResponse(result: BoxedMessage(answer), info: NetworkEngineResponseInfo(timestamp: Date().timeIntervalSince1970, networkType: 0, duration: 0.01))))
                }
                if !request.shouldContinueAfterError(NetworkEngineErrorContext(floodWaitSeconds: 0, floodWaitErrorText: nil, internalServerErrorCount: 1)) {
                    request.completed(.failure(NetworkEngineRequestFailure(error: error, info: NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0))))
                }
            }
            return EmptyDisposable
        }
    }

    static var loggers: [Logger] = []

    let server = Server()
    var shared: StartShared!
    lazy var window = PortableWindow(size: CGSize(width: 900, height: 640))

    override func setUpWithError() throws {
        try super.setUpWithError()
        install(Platform.headless())
        ApiEnvironment.ownFolder = folder
        addTeardownBlock { ApiEnvironment.ownFolder = nil }
    }

    func offlineHost() -> OpenAccounts.Host {
        .offline(at: folder.path, manager: shared.accountManager, server: server)
    }

    func signIn(_ id: Int64, state: EnginePreferencesEntry? = nil) throws {
        let (account, others) = try XCTUnwrap(value(shared.openAccounts.signIns, { $0 != nil }) ?? nil)
        XCTAssertEqual(others.map { $0.1 }, shared.openAccounts.state?.accounts.map { $0.0 })
        XCTAssertEqual(others.map { $0.0 }, (1 ..< id).map { $0 == 2 ? "15550100" : nil })
        XCTAssertTrue(others.allSatisfy { $0.2 })
        XCTAssertTrue(account.testingEnvironment)
        signIn(id, to: account, of: shared.accountManager, state: state)
        XCTAssertEqual(value(shared.activeAccounts) { $0.primary?.peerId == self.person(id) }?.accounts.count, Int(id))
    }
}

final class SeveralAccountsTests: OfflineAccountsTestCase {
    private var libraries: StartLibraries!
    private var calls: IncomingCalls!

    override func setUpWithError() throws {
        try super.setUpWithError()
        StartTheme.install()
        let opened = try StartFolder(folder, warn: { _ in })
        shared = StartAccounts.open(opened, encryption: try XCTUnwrap(opened.encryption), usesTestServers: true)
        Self.loggers.append(.shared)
        libraries = StartLibraries(shared, window: window)
        shared.beginNewAuth(testingEnvironment: false)
        _ = value(shared.accountManager.accountRecords()) { $0.currentAuthAccount != nil }
        shared.openAccounts(with: offlineHost())
        shared.openAccounts.start()
        calls = IncomingCalls(shared)
    }

    private func logOutPage() throws -> LoomView {
        let environment = LoomUIEnvironment { [libraries] in libraries!.context() }
        let context = StartContext(try XCTUnwrap(shared.openAccounts.state?.primary), shared: shared, window: window, environment: environment)
        addTeardownBlock { context.cleanup() }
        let modal = try XCTUnwrap(LoomScreens.modal("settings.logout", environment: environment, account: context))
        addTeardownBlock { _ = modal }
        _ = modal.screen.view
        return try XCTUnwrap(modal.screen.loomView)
    }

    private func checkTheWarning(of page: LoomView) {
        func warning(_ libraries: LoomLibraries, _ origin: LoomView?) -> Value? {
            let answers = expectation(description: "the warning is loaded")
            var answer: Value?
            let token = LoomCallToken {
                answer = try? $0.get()
                answers.fulfill()
            }
            _ = libraries.invokeAsync("account.logoutWarning", [], LoomCall(origin: origin, trust: .app, token: token, send: { _, _ in }))
            wait(for: [answers], timeout: 10)
            return answer
        }
        XCTAssertEqual(warning(page.context.libraries, page), .record(["balance": .null]))
        XCTAssertEqual(warning(page.context.libraries, nil), .null)

        let wallet = StartLibraries.registry { _, _ in nil }
        AppLibrary.install(wallet, walletBalance: { _ in .single(1_250_000_000) })
        XCTAssertEqual(warning(wallet, page), .record(["balance": 1_250_000_000]))
    }

    func testAnErrorWithoutAnAlertToShowItInDoesNotAskForTheNextOne() {
        let usual = LoomAsk.presentProvider
        defer { LoomAsk.presentProvider = usual }
        var shown = 0
        LoomAsk.presentProvider = { [unowned self] _, _, _, _, _, _, _, _ in
            shown += 1
            if shown < 5 { libraries.unavailable() }
        }

        libraries.unavailable()
        XCTAssertEqual(shown, 1)
        libraries.unavailable()
        XCTAssertEqual(shown, 2)
    }

    private func showAndLeave(_ id: Int64, _ environment: LoomUIEnvironment, leaving: () throws -> Void = {}) throws -> () -> AnyObject? {
        shared.switchToAccount(id: try XCTUnwrap(shared.openAccounts.state?.accounts.first { $0.1.peerId == self.person(id) }?.0), action: nil)
        let account = try XCTUnwrap(value(shared.activeAccounts) { $0.primary?.peerId == self.person(id) }?.primary)
        let context = StartContext(account, shared: shared, window: window, environment: environment)
        let main = MainWindow(context, window: window, first: nil)
        _ = context.loomAppData
        try leaving()
        main.close()
        context.cleanup()
        return { [weak context] in context }
    }

    func testTheAccountThatIsLeftAndTheOneThatIsLoggedOutLeaveMemory() throws {
        try signIn(1)
        shared.beginNewAuth(testingEnvironment: false)
        try signIn(2)
        let usualScale = System.backingScale, missing = LoomScreenConfiguration.missingLibrary
        System.updateScaleFactor(2)
        LoomPictureBackends.current = BlankInkBackend()
        LoomScreenConfiguration.missingLibrary = { _ in }
        defer {
            System.updateScaleFactor(usualScale)
            LoomScreenConfiguration.missingLibrary = missing
        }
        let environment = LoomUIEnvironment { [libraries] in libraries!.context() }
        let left = try (0 ..< 6).map { account in try autoreleasepool { try showAndLeave(Int64(account % 2 + 1), environment) } }.dropLast()
        XCTAssertTrue(wait { left.allSatisfy { $0() == nil } }, "\(left.filter { $0() != nil }.count) of 5 account contexts are still there")

        weak var loggedOut: Account?
        let last = try autoreleasepool { try showAndLeave(2, environment) {
            loggedOut = shared.openAccounts.state?.primary
            _ = value(logoutFromAccount(id: try XCTUnwrap(loggedOut).id, accountManager: shared.accountManager, alreadyLoggedOutRemotely: false))
            _ = value(shared.activeAccounts) { $0.accounts.count == 1 }
        } }
        XCTAssertTrue(wait { last() == nil && loggedOut == nil }, "after logging out the context is \(last() == nil ? "gone" : "there"), the account \(loggedOut == nil ? "gone" : "there")")
    }

    func testTheWarningTheLimitOfThreeAndTheAccountThatOpensAfterLoggingOut() throws {
        try signIn(1)
        var page = try logOutPage()
        checkTheWarning(of: page)
        for id in 2 ... 3 {
            shared.releaseDatabaseMemory(keepingPrimary: true)
            page.context.libraries.callAction("account.add", [], LoomCall(origin: page, send: { _, _ in }))
            try signIn(Int64(id))
        }
        XCTAssertTrue(wait { page.runtime.value(of: "canAddAccount") == .bool(false) })

        page = try logOutPage()
        page.context.libraries.callAction("account.logout", [], LoomCall(origin: page, send: { _, _ in }))
        let left = try XCTUnwrap(value(shared.activeAccounts) { $0.accounts.count == 2 })
        XCTAssertEqual(left.accounts.map { $0.1.peerId }, [person(1), person(2)])
        XCTAssertNil(left.currentAuth)
        XCTAssertTrue(wait { page.runtime.value(of: "canAddAccount") == .bool(true) })
        let primary = try XCTUnwrap(left.primary)
        XCTAssertEqual(primary.peerId, person(1))
        shared.clearDatabaseMemoryCaches()
        XCTAssertEqual((value(TelegramEngine(account: primary).withStoredData { $0.peer(primary.peerId) }) ?? nil)?.debugDisplayTitle, "Person 1")
        try checkThatOnlyTheClosedAccountStops(primary, other: left.accounts[1].1)
    }

    private func checkThatOnlyTheClosedAccountStops(_ account: Account, other: Account) throws {
        let host = shared!, environment = LoomUIEnvironment { [libraries] in libraries!.context() }
        let context = StartContext(account, shared: host, window: window, environment: environment)
        let pages = LoomNavigationHost(LoomScreenHost(frame: .zero), window)
        context.bindings = AccountContextBindings(rootNavigation: { pages })
        addTeardownBlock { context.cleanup() }
        install(Platform.headless(capturePermissions: HeadlessCapturePermissions(statuses: [.audio: .granted])))
        InputDataUIHooks.install(mainWindow: { [window] in window }, loomEnvironment: { _ in environment })
        TelegramPeerAvatars.install()
        installCalls()
        AppHooks.install { nil }
        AppHooks.installChat()
        (Platform.current.captureDevices as? HeadlessCaptureDevices)?.microphones = [HeadlessMicrophoneInput(uniqueID: "microphone")]
        let calling = ChatNavigationHooks.startPhoneCall(context, person(9), false)
        defer { calling.dispose() }
        let song = folder.appendingPathComponent("song.mp3")
        try Data().write(to: song)
        let wrapper = APSingleWrapper(resource: LocalFileReferenceMediaResource(localFilePath: song.path, randomId: 1), name: nil, performer: nil, duration: 1, id: 0)
        host.show(APSingleResourceController(context: context, wrapper: wrapper, streamable: false), attachVisible: nil)
        XCTAssertTrue(wait { host.hasActiveCall })

        other.network.loggedOut?()
        XCTAssertEqual(value(host.activeAccounts) { $0.accounts.count == 1 }?.accounts.map { $0.1.peerId }, [account.peerId])
        XCTAssertTrue(host.hasActiveCall)
        XCTAssertNotNil(host.getAudioPlayer())

        _ = logoutFromAccount(id: account.id, accountManager: host.accountManager, alreadyLoggedOutRemotely: false).start()
        XCTAssertNotNil(value(host.activeAccounts) { $0.accounts.isEmpty })
        XCTAssertFalse(host.hasActiveCall)
        XCTAssertNil(host.getAudioPlayer())
    }
}
