import AppWiring
import ChatCore
import HiddenChats
import LoomNavigation
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramMedia
@testable import TelegramStart
import ThemeTestSupport
import XCTest

final class RunningCallTests: XCTestCase, LoomWindowPresenter {
    private static var start: TelegramStart?
    private var shown: [LoomPresentedWindow] = []

    func present(_ window: LoomPresentedWindow) { if window !== Self.start?.window, !shown.contains(where: { $0 === window }) { shown.append(window) } }
    func withdraw(_ window: LoomPresentedWindow) { shown.removeAll { $0 === window } }
    func place(_ window: LoomPresentedWindow, _ frame: CGRect) {}
    func setFullScreen(_ window: LoomPresentedWindow, _ full: Bool) {}
    func setTitle(_ window: LoomPresentedWindow, _ title: String) {}

    private func settles(_ isReady: () -> Bool) -> Bool {
        let limit = Date(timeIntervalSinceNow: 60)
        while !isReady() {
            guard Date() < limit else { return false }
            LoomHostMotion.advance(to: LoomHostMotion.now() + 1)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        return true
    }

    private func value<Value>(_ signal: Signal<Value, NoError>) -> Value? {
        var value: Value?
        let reads = (signal |> take(1) |> deliverOnMainQueue).start(next: { value = $0 })
        defer { reads.dispose() }
        return settles { value != nil } ? value : nil
    }

    private func signIn(_ shared: StartShared) throws -> AccountRecordId {
        shared.beginNewAuth(testingEnvironment: true)
        let account = try XCTUnwrap(value(shared.openAccounts.signIns |> filter { $0 != nil }) ?? nil).account, id = account.id
        _ = value(account.postbox.transaction {
            $0.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_770_009)), state: nil, invalidatedChannels: []))
        })
        _ = value(shared.accountManager.transaction {
            $0.updateRecord(id) { _ in AccountRecord(id: id, attributes: [.environment(AccountEnvironmentAttribute(environment: .test)), .sortOrder(AccountSortOrderAttribute(order: 2))], temporarySessionId: nil) }
            $0.setCurrentId(id)
            $0.removeAuth()
        })
        return id
    }

    private var bars: [AnyObject?] { StartContext.current.map { [$0.bindings.rootNavigation().headerOwners[.call], $0.bindings.rootNavigation().headerOwners[.audio]] } ?? [] }
    private var hasBar: Bool { bars.first.map { $0 != nil } ?? false }
    private var hasPlayer: Bool { bars.last.map { $0 != nil } ?? false }

    func testACallAndThePlayerStayWhenTheAccountChanges() throws {
        guard ProcessInfo.processInfo.environment["TELEGRAM_TEST_ALONE"] != nil else { return try runAlone("testACallAndThePlayerStayWhenTheAccountChanges") }
        let usual = Platform.current, presenter = LoomPresentedWindow.presenter, folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
        defer {
            Platform.install(usual)
            LoomPresentedWindow.presenter = presenter
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Platform.install(Platform.headless(capturePermissions: HeadlessCapturePermissions(statuses: [.audio: .granted])))
        LoomPictureBackends.current = BlankInkBackend()
        let start = try TelegramStart(folder: folder.appendingPathComponent("root"), size: TelegramStart.size, warn: { _ in })
        Self.start = start
        start.start(sample: folder.path)
        XCTAssertTrue(settles { StartContext.current != nil })
        let context = try XCTUnwrap(StartContext.current), shared = context.sharedContext, first = context.account.id
        LoomPresentedWindow.presenter = self

        let starting = ChatNavigationHooks.startPhoneCall(context, AccountMediaTests.friend, false)
        defer { starting.dispose() }
        XCTAssertTrue(settles { shared.hasActiveCall && shown.count == 1 && hasBar })
        let call = try XCTUnwrap(shared.getCrossAccountCallSession())
        let sound = APSingleWrapper(resource: LocalFileMediaResource(fileId: 9_002), name: "Sound", performer: nil, duration: 1, id: "sound")
        APSingleResourceController(context: context, wrapper: sound, streamable: false).show()
        XCTAssertTrue(hasPlayer)

        let second = try signIn(shared)
        XCTAssertTrue(settles { StartContext.current?.account.id == second })
        XCTAssertTrue(shared.getCrossAccountCallSession() === call)
        XCTAssertTrue(hasBar)
        XCTAssertTrue(hasPlayer)
        XCTAssertEqual(shown.map(\.title), ["Alice Cooper"])

        _ = logoutFromAccount(id: first, accountManager: shared.accountManager, alreadyLoggedOutRemotely: true).start()
        XCTAssertTrue(settles { !shared.hasActiveCall && shown.isEmpty && !hasBar && shared.getAudioPlayer() == nil && !hasPlayer })
        XCTAssertTrue(settles { !HiddenChatsContext.all().contains { $0.accountId == first } })
    }
}
