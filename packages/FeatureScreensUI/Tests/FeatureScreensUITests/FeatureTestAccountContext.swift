@_spi(Testing) import AccountTestSupport
import InputDataUI; import LoomApp
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMedia
import UITestSupport
import XCTest

final class FeatureTestAccountContext: TestAccountContext, SharedAudioPlayer {
    var manager: OfflineAccount.Manager!
    var offline: Account!, premium = false, audio: APController?, endedAudio = 0
    private lazy var testEngine = TelegramEngine(account: offline)
    private lazy var stars = testEngine.payments.peerStarsContext()
    private lazy var testWindow = FeatureTestWindow(CGSize(width: 400, height: 300))
    lazy var navigation = LoomNavigationHost(LoomScreenHost(), testWindow)
    override var sharedContext: FeatureTestAccountContext { self }
    override var hostWindow: PlatformWindow { testWindow }
    override var account: Account { offline }
    override var accountManager: OfflineAccount.Manager { manager }
    override var engine: TelegramEngine { testEngine }
    override var bindings: AccountContextBindings { AccountContextBindings(rootNavigation: { [navigation] in navigation }) }
    override var starsContext: StarsContext { stars }
    override var peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager { PeerChannelMemberCategoriesContextsManager(testEngine, account: offline) }
    override var isPremium: Bool { premium }
    var inlineAudioController: Signal<APController?, NoError> { .single(audio) }
    func getAudioPlayer() -> APController? { audio }
    func show(_ controller: APController, attachVisible: ((APController) -> Void)?) { audio = controller }
    func endInlinePlayer(animated: Bool) { endedAudio += 1 }
}

class FeaturePageTestCase: XCTestCase {
    override func setUp() {
        super.setUp()
        FeatureScreensTestTheme.install()
    }
}

class OfflinePageTestCase: FeaturePageTestCase {
    let context = FeatureTestAccountContext()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDown() {
        OfflineAccount.removeAccountDirectory(root)
        super.tearDown()
    }

    func open(_ server: OfflineServer = OfflineServer(), peers: [EngineRawPeer] = []) throws {
        let opened = try OfflineAccount.open(at: root.path, server: server) { transaction in
            if !peers.isEmpty { transaction.updatePeersInternal(peers) { $1 } }
        }
        (context.offline, context.manager) = (opened.account, opened.manager)
    }

    func backend(hidden: Set<EnginePeer.Id> = [], configure: (inout LoomAppDataAccountHooks) -> Void = { _ in }) -> LoomAppDataAccountBackend {
        var hooks = LoomAppDataAccountHooks(visibility: .single(LoomTelegramReadVisibility(hiddenPeerIds: hidden, isPrivate: false) { !hidden.contains($0) }))
        hooks.context = context
        configure(&hooks)
        return LoomAppDataAccountBackend(engine: context.engine, hooks: hooks)
    }

    func wait(line: UInt = #line, until isDone: () -> Bool) throws {
        let end = Date().addingTimeInterval(15)
        while !isDone(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        try XCTUnwrap(isDone() ? true : nil, "nothing happened", line: line)
    }
}
