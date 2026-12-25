import AppWiring
import EncryptionProvider
@testable import InputDataUI
import LoomCore
import LoomSignalBridge
import LoomUI
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
@testable import TelegramStart
import XCTest

final class SeveralAccountsTests: XCTestCase {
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

    private static var loggers: [Logger] = []

    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("several-accounts-" + UUID().uuidString)
    private let window = PortableWindow(size: CGSize(width: 900, height: 640))
    private var shared: StartShared!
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

    private func offlineHost() -> OpenAccounts.Host {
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

    private func value<T>(_ signal: Signal<T, NoError>, _ isExpected: @escaping (T) -> Bool = { _ in true }) -> T? {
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

    private func person(_ id: Int64) -> PeerId { PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)) }

    private func signIn(_ id: Int64) throws {
        let account = try XCTUnwrap(value(shared.openAccounts.signIns, { $0 != nil }) ?? nil).account
        XCTAssertTrue(account.testingEnvironment)
        let user = TelegramUser(id: person(id), accessHash: nil, firstName: "Person \(id)", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        _ = value(account.postbox.transaction { transaction in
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
    }
}
