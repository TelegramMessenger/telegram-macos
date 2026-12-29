import AccountTestSupport
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import UITestSupport
import XCTest

final class FeatureTestAccountContext: TestAccountContext, SharedAudioPlayer {
    var offline: Account!, manager: AccountManager<TelegramAccountManagerTypes>!, premium = false, audio: APController?, endedAudio = 0
    private lazy var testEngine = TelegramEngine(account: offline)
    private lazy var stars = testEngine.payments.peerStarsContext()
    private lazy var testWindow = FeatureTestWindow(CGSize(width: 400, height: 300))
    lazy var navigation = LoomNavigationHost(LoomScreenHost(), testWindow)
    override var sharedContext: FeatureTestAccountContext { self }
    override var hostWindow: PlatformWindow { testWindow }
    override var account: Account { offline }
    override var accountManager: AccountManager<TelegramAccountManagerTypes> { manager }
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

class OfflinePageTestCase: XCTestCase {
    let context = FeatureTestAccountContext()
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUp() {
        super.setUp()
        FeatureScreensTestTheme.install()
    }

    override func tearDown() {
        AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
        Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: root) }
        super.tearDown()
    }

    func open(_ server: OfflineServer = OfflineServer(), _ fill: @escaping (Transaction) -> Void = { _ in }) throws {
        let opened = try OfflineAccount.open(at: root.path, server: server, fill)
        (context.offline, context.manager) = (opened.account, opened.manager)
    }

    func wait(line: UInt = #line, until isDone: () -> Bool) throws {
        let end = Date().addingTimeInterval(15)
        while !isDone(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        try XCTUnwrap(isDone() ? true : nil, "nothing happened", line: line)
    }
}
