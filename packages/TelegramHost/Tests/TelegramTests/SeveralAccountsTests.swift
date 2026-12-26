import AppWiring
import EncryptionProvider
@testable import InputDataUI
import LoomCore
import LoomSignalBridge
import LoomUI
import NetworkPrimitives
import PlatformServices
import Postbox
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

class OfflineAccountsTestCase: XCTestCase {
    private final class SilentServer: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
        let kind: NetworkEngineKind = .rust
        let datacenterId = 2
        var requestService: NetworkEngineRequestService { self }

        func makeEngine(context: MTContext) -> NetworkEngine { self }
        func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
        func setPaused(_ paused: Bool) {}
        func setOnline(_ online: Bool) {}
        func awaitLaunchLead() {}
        func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
        func stop() {}
        func add(_ request: NetworkEngineRequest) -> Disposable { EmptyDisposable }
    }

    static var loggers: [Logger] = []

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("several-accounts-" + UUID().uuidString)
    var shared: StartShared!

    func offlineHost() -> OpenAccounts.Host {
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 7, count: 32))!, salt: .init(data: Data(repeating: 9, count: 16))!)
        let network = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: "TelegramTests", voipMaxLayer: 92, voipVersions: [], appData: .single(nil),
                                                     externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil),
                                                     encryptionProvider: PortableEncryptionProvider(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: SilentServer())
        let open = { [manager = shared.accountManager, root = folder.path] (entry: AccountEntry) in
            accountWithId(accountManager: manager, networkArguments: network, id: entry.id, encryptionParameters: encryption, supplementary: true, isSupportUser: false, rootPath: root,
                          beginWithTestingEnvironment: entry.isTesting, backupData: nil, auxiliaryMethods: telegramAccountAuxiliaryMethods)
        }
        return OpenAccounts.Host(open: open, openSignIn: open, setup: { _ in }, cleanup: { .complete() }, signsInToTest: true)
    }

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

    fileprivate func person(_ id: Int64) -> PeerId { PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)) }

    func signIn(_ id: Int64, state: PreferencesEntry? = nil) throws {
        let (account, others) = try XCTUnwrap(value(shared.openAccounts.signIns, { $0 != nil }) ?? nil)
        XCTAssertEqual(others.map { $0.1 }, shared.openAccounts.state?.accounts.map { $0.0 })
        XCTAssertEqual(others.compactMap { $0.0 }, id == 3 ? ["15550100"] : [])
        XCTAssertTrue(others.allSatisfy { $0.2 })
        XCTAssertTrue(account.testingEnvironment)
        let user = TelegramUser(id: person(id), accessHash: nil, firstName: "Person \(id)", lastName: nil, username: nil, phone: id == 2 ? "15550100" : nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        _ = value(account.postbox.transaction { transaction in
            transaction.setPreferencesEntry(key: PreferencesKeys.simBindState, value: state)
            transaction.updatePeersInternal([user]) { $1 }
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: user.id, state: nil, invalidatedChannels: []))
        })
        _ = value(shared.accountManager.transaction { transaction in
            transaction.updateRecord(account.id) { _ in AccountRecord(id: account.id, attributes: [.environment(AccountEnvironmentAttribute(environment: .test)), .sortOrder(AccountSortOrderAttribute(order: Int32(id)))], temporarySessionId: nil) }
            transaction.setCurrentId(account.id)
            transaction.removeAuth()
        })
        XCTAssertEqual(value(shared.activeAccounts) { $0.primary?.peerId == user.id }?.accounts.count, Int(id))
    }
}

final class SeveralAccountsTests: OfflineAccountsTestCase {
    private let window = PortableWindow(size: CGSize(width: 900, height: 640))
    private var libraries: StartLibraries!

    override func setUpWithError() throws {
        StartTheme.install { .standart }
        let opened = try StartFolder(folder, warn: { _ in })
        shared = StartAccounts.open(opened, encryption: try XCTUnwrap(opened.encryption), usesTestServers: true)
        Self.loggers.append(.shared)
        libraries = StartLibraries(shared, window: window)
        shared.beginNewAuth(testingEnvironment: false)
        _ = value(shared.accountManager.accountRecords()) { $0.currentAuthAccount != nil }
        shared.openAccounts(with: offlineHost())
        shared.openAccounts.start()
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

    private func canAdd(_ page: LoomView, _ expected: Bool) -> Bool {
        let settles = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in page.runtime.value(of: "canAddAccount") == .bool(expected) }, object: nil)
        return XCTWaiter().wait(for: [settles], timeout: 10) == .completed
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

    private func isReleased(_ objects: @escaping () -> [AnyObject?]) -> Bool {
        let released = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in objects().allSatisfy { $0 == nil } }, object: nil)
        return XCTWaiter().wait(for: [released], timeout: 10) == .completed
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
        let usual = Platform.current, usualScale = System.backingScale, pictures = LoomPictureBackends.current, missing = LoomScreenConfiguration.missingLibrary
        Platform.install(Platform.headless())
        System.updateScaleFactor(2)
        LoomPictureBackends.current = BlankInkBackend()
        LoomScreenConfiguration.missingLibrary = { _ in }
        defer {
            Platform.install(usual)
            System.updateScaleFactor(usualScale)
            LoomPictureBackends.current = pictures
            LoomScreenConfiguration.missingLibrary = missing
        }
        let environment = LoomUIEnvironment { [libraries] in libraries!.context() }
        let left = try (0 ..< 6).map { try showAndLeave(Int64($0 % 2 + 1), environment) }.dropLast()
        XCTAssertTrue(isReleased { left.map { $0() } }, "\(left.filter { $0() != nil }.count) of 5 account contexts are still there")

        weak var loggedOut: Account?
        let last = try showAndLeave(2, environment) {
            loggedOut = shared.openAccounts.state?.primary
            _ = value(logoutFromAccount(id: try XCTUnwrap(loggedOut).id, accountManager: shared.accountManager, alreadyLoggedOutRemotely: false))
            _ = value(shared.activeAccounts) { $0.accounts.count == 1 }
        }
        XCTAssertTrue(isReleased { [last(), loggedOut] }, "after logging out the context is \(last() == nil ? "gone" : "there"), the account \(loggedOut == nil ? "gone" : "there")")
    }

    func testTheWarningTheLimitOfThreeAndTheAccountThatOpensAfterLoggingOut() throws {
        try signIn(1)
        var page = try logOutPage()
        checkTheWarning(of: page)
        for id in 2 ... 3 {
            page.context.libraries.callAction("account.add", [], LoomCall(origin: page, send: { _, _ in }))
            try signIn(Int64(id))
        }
        XCTAssertTrue(canAdd(page, false))

        page = try logOutPage()
        page.context.libraries.callAction("account.logout", [], LoomCall(origin: page, send: { _, _ in }))
        let left = try XCTUnwrap(value(shared.activeAccounts) { $0.accounts.count == 2 })
        XCTAssertEqual(left.accounts.map { $0.1.peerId }, [person(1), person(2)])
        XCTAssertNil(left.currentAuth)
        XCTAssertTrue(canAdd(page, true))
        let primary = try XCTUnwrap(left.primary)
        XCTAssertEqual(primary.peerId, person(1))
        XCTAssertEqual((value(primary.postbox.transaction { $0.getPeer(primary.peerId) }) ?? nil)?.debugDisplayTitle, "Person 1")
        try checkThatOnlyTheClosedAccountStops(primary, other: left.accounts[1].1)
    }

    private func checkThatOnlyTheClosedAccountStops(_ account: Account, other: Account) throws {
        let host = shared!, environment = LoomUIEnvironment { [libraries] in libraries!.context() }
        let context = StartContext(account, shared: host, window: window, environment: environment)
        let pages = LoomNavigationHost(LoomScreenHost(frame: .zero), window)
        context.bindings = AccountContextBindings(rootNavigation: { pages })
        addTeardownBlock { context.cleanup() }
        let usual = Platform.current
        Platform.install(Platform.headless(capturePermissions: HeadlessCapturePermissions(statuses: [.audio: .granted])))
        addTeardownBlock { Platform.install(usual) }
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { [window] in window }, loomEnvironment: { _ in environment }))
        TelegramPeerAvatars.install()
        TelegramUtilsHooks.install(TelegramUtilsHooks(isLite: { host.isLite($0) }))
        installCalls(shared: { host }, accountContext: { $0 == account.id ? context : nil }, activeWindow: { [window] in window })
        AppHooks.install { nil }
        let calling = AppHooks.navigation.startPhoneCall(context, person(9), false)
        defer { calling.dispose() }
        let song = folder.appendingPathComponent("song.mp3")
        try Data().write(to: song)
        let wrapper = APSingleWrapper(resource: LocalFileReferenceMediaResource(localFilePath: song.path, randomId: 1), name: nil, performer: nil, duration: 1, id: 0)
        host.show(APSingleResourceController(context: context, wrapper: wrapper, streamable: false), attachVisible: nil)
        let arrives = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in host.hasActiveCall }, object: nil)
        wait(for: [arrives], timeout: 30)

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
