#if canImport(EncryptionProvider)
@testable import AppWiring
import BuildConfig
import ChatListUI
import EncryptionProvider
import FeatureNavigation
import Foundation
import GroupCallScreenUI
import InAppSettings
import InputDataUI
import LoomCore
import LoomSignalBridge
import LoomUI
import NetworkPrimitives
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
@testable import TelegramCore
import TelegramTheme
import TelegramUtils
import XCTest

final class ChatWindowsTests: XCTestCase {
    private final class Shared: SharedAccountCore, SharedAccountContextProtocol {
        let appEncryptionValue = AppEncryptionParameters(path: ChatWindowsTests.folder.path)
        let hasActiveCall = false
        var callStatusBarMenuItems: (() -> [ContextMenuItem])?
        func endCurrentCall() -> Signal<Bool, NoError> { .single(true) }
        func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> { .single(true) }
        func updateStatusBarImage(_ image: LoomPixelImage?, isTemplate: Bool) {}
    }

    private final class Context: AppContext<Shared>, AccountContextProtocol {
        let debug = false
    }

    private final class Window: PortableWindow {
        var fronts = 0
        override func makeKeyAndOrderFront(_ sender: Any?) {
            fronts += 1
            super.makeKeyAndOrderFront(sender)
        }
    }

    private typealias Windows = ChatWindows<Shared, Context>

    fileprivate static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chat-windows-" + UUID().uuidString)
    private static let ownIds = [1, 2, 3].map { peer($0) }
    private static let friend = peer(13), other = peer(14)
    private static var shared: Shared!, accounts: [Account] = []

    private static func peer(_ id: Int64) -> PeerId { PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)) }

    private static func user(_ id: PeerId, _ first: String, _ last: String?) -> TelegramUser {
        TelegramUser(id: id, accessHash: nil, firstName: first, lastName: last, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil,
                     nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private let locked = ValuePromise(false)
    private var closed: LoomNavigationHost!, made: [Window] = []
    private var parents: [Context] = []
    private lazy var windows = Windows(open: { [unowned self] parent, size, minimum in
        let window = Window(size: size)
        window.orderOut(nil)
        window.minSize = minimum
        made.append(window)
        return Context(engine: parent.engine, sharedContext: parent.sharedContext, window: window, isExternal: true)
    }, show: { $0.context.hostWindow.contentHost?.attachSlot($0.split.view, below: nil) }, account: { [unowned self] id in parents.first { $0.account.id == id } }, peer: { _ in nil }, entertainment: { _ in LoomScreenHost() }, isLocked: { [locked] in locked.get() })

    override class func setUp() {
        Platform.install(Platform.headless())
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in LoomImage(size: CGSize(width: 1, height: 1)) }, icons: generateIcons(from:bubbled:), setDefaultTheme: setDefaultTheme(for:), liteMode: { .standart }, darkAppearance: { theme }))
        setDefaultTheme()
        let logger = Logger(rootPath: "", basePath: "")
        (logger.logToFile, logger.logToConsole) = (false, false)
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: folder.path + "/accounts", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        shared = Shared(accountManager: manager)
        for id in ownIds { open(id, manager) }
    }

    override class func tearDown() {
        (shared, accounts) = (nil, [])
        try? FileManager.default.removeItem(at: folder)
    }

    private static func open(_ ownId: PeerId, _ manager: AccountManager<TelegramAccountManagerTypes>) {
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 7, count: 32))!, salt: .init(data: Data(repeating: 9, count: 16))!)
        let network = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: "ChatWindowsTests", voipMaxLayer: 92, voipVersions: [], appData: .single(nil),
                                                     externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil),
                                                     encryptionProvider: PortableEncryptionProvider(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: Offline())
        let methods = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        let root = folder.path, count = accounts.count
        let people = [user(ownId, "Owner", "Number\(ownId.id._internalGetInt64Value())"), user(friend, "Ada", "Lovelace"), user(other, "Alan", "Turing")]
        let opening = (manager.transaction { $0.createRecord([.environment(AccountEnvironmentAttribute(environment: .test))]) } |> mapToSignal { id in
            openPostbox(basePath: root + "/" + accountRecordIdPathName(id) + "/postbox", seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0,
                        isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> mapToSignal { result -> Signal<AccountRecordId, NoError> in
                guard case let .postbox(postbox) = result else { return .complete() }
                return postbox.transaction { transaction in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: ownId, state: nil, invalidatedChannels: []))
                    updatePeersCustom(transaction: transaction, peers: people, update: { _, updated in updated })
                    return id
                }
            } |> take(1)
        } |> mapToSignal { id in
            accountWithId(accountManager: manager, networkArguments: network, id: id, encryptionParameters: encryption, supplementary: false, isSupportUser: false, rootPath: root, beginWithTestingEnvironment: true,
                          backupData: nil, auxiliaryMethods: methods, shouldKeepAutoConnection: false)
        } |> deliverOnMainQueue).start(next: { if case let .authorized(account) = $0 { accounts.append(account) } })
        wait { accounts.count > count }
        opening.dispose()
    }

    @discardableResult private static func wait(_ done: () -> Bool) -> Bool {
        let end = Date(timeIntervalSinceNow: 20)
        while !done(), Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        return done()
    }

    override func setUpWithError() throws {
        try XCTSkipIf(Self.accounts.count < 3, "the accounts are not open")
        let window = PortableWindow(size: CGSize(width: 800, height: 600))
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { window }))
        closed = LoomNavigationHost(LoomScreenHost(), window)
        parents = Self.accounts.map { account in
            let context = Context(engine: TelegramEngine(account: account), sharedContext: Self.shared, window: window)
            context.bindings = AccountContextBindings(rootNavigation: { [unowned self] in closed })
            return context
        }
        windows.page = { _, _ in try! LoomScreenController(.binary(Document(nodes: [Node(kind: .group)]).encoded()), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }) }
        windows.register()
    }

    private func request(_ peerId: PeerId, from parent: Int = 0) { AppActions.perform(.chatListOpenPeerInNewWindow, parents[parent], peerId) }
    private func title(_ index: Int, becomes title: String, line: UInt = #line) {
        Self.wait { made[index].title == title }
        XCTAssertEqual(made[index].title, title, line: line)
    }

    func testASecondRequestBringsTheOpenWindowToTheFront() throws {
        request(Self.friend)
        XCTAssertEqual(made.count, 1)
        let window = made[0]
        XCTAssertEqual(window.root.bounds.size, CGSize(width: 500, height: 600))
        XCTAssertEqual(window.minSize, CGSize(width: 400, height: 550))
        let fronts = window.fronts
        request(Self.friend)
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(window.fronts, fronts + 1)
        XCTAssertTrue(window.isVisible)
    }

    func testEveryChatOfEveryAccountHasItsOwnWindow() {
        request(Self.friend)
        request(Self.other)
        request(Self.friend, from: 1)
        XCTAssertEqual(made.count, 3)
        let contexts = [(Self.friend, 0), (Self.other, 0), (Self.friend, 1)].map { windows.context(peerId: $0, accountId: parents[$1].account.id) }
        XCTAssertEqual(contexts.map { $0.map { ObjectIdentifier($0.hostWindow) } }, made.map { ObjectIdentifier($0) })
        XCTAssertNil(windows.context(peerId: Self.other, accountId: parents[1].account.id))
        XCTAssertEqual(contexts.compactMap { $0?.bindings.rootNavigation() }.map { ObjectIdentifier($0) }.count, Set(contexts.compactMap { $0.map { ObjectIdentifier($0.bindings.rootNavigation()) } }).count)
        XCTAssertFalse(contexts.contains { $0?.bindings.rootNavigation() === closed })
    }

    func testTheOwnerOfAChatIsTheContextOfItsWindowUntilItCloses() throws {
        XCTAssertNil(AppActions.perform(.featureExternalContext, parents[0], Self.friend) ?? nil)
        request(Self.friend)
        let owner = try XCTUnwrap(AppActions.perform(.featureExternalContext, parents[0], Self.friend) ?? nil)
        XCTAssertTrue(owner.isExternal && owner.hostWindow === made[0])
        XCTAssertEqual(AppActions.perform(.groupCallIsExternalChatOpen, owner), true)
        XCTAssertEqual(AppActions.perform(.groupCallIsExternalChatOpen, parents[0]), false)
        made[0].close()
        XCTAssertFalse(made[0].isVisible)
        XCTAssertNil(AppActions.perform(.featureExternalContext, parents[0], Self.friend) ?? nil)
        XCTAssertEqual(AppActions.perform(.groupCallIsExternalChatOpen, owner), false)
        request(Self.friend)
        XCTAssertEqual(made.count, 2)
    }

    func testClosingByChatLeavesTheOtherWindows() {
        request(Self.friend)
        request(Self.other)
        request(Self.friend, from: 1)
        windows.close(peerIds: [Self.friend], accountId: parents[0].account.id)
        var open: [ObjectIdentifier] = []
        windows.enumerate { open.append(ObjectIdentifier($0.hostWindow)) }
        XCTAssertEqual(Set(open), Set(made[1...].map { ObjectIdentifier($0) }))
    }

    func testSigningOutClosesTheWindowsOfThatAccount() {
        request(Self.friend, from: 2)
        request(Self.friend)
        parents[2].account.network.loggedOut?()
        XCTAssertTrue(Self.wait { windows.context(peerId: Self.friend, accountId: parents[2].account.id) == nil })
        XCTAssertFalse(made[0].isVisible)
        XCTAssertNotNil(windows.context(peerId: Self.friend, accountId: parents[0].account.id))
    }

    func testTheTitleNamesTheChatAndTheAccountAndHidesTheChatWhileLocked() {
        request(Self.friend)
        request(Self.ownIds[0])
        let account = " @ " + Self.user(Self.ownIds[0], "Owner", "Number1").compactDisplayTitle
        title(0, becomes: "Ada Lovelace" + account)
        title(1, becomes: L.peer.savedMessages + account)
        locked.set(true)
        title(0, becomes: appName + account)
        title(1, becomes: appName + account)
        locked.set(false)
        title(0, becomes: "Ada Lovelace" + account)
    }
}

private final class Offline: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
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
#endif
