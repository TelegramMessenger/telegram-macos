import AccountTestSupport
import Foundation
import LoomUI
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import ContextTestSupport
import TelegramContext
import TelegramCore
import XCTest
@testable import SettingsUI

final class SettingsRootDataTests: XCTestCase {
    private let server = SilentServer()
    private var context: OfflineContext?
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("settings-" + UUID().uuidString).path
    private let password = TwoStepVeriticationAccessConfiguration.set(hint: "", hasRecoveryEmail: false, hasSecureValues: true, pendingResetTimestamp: nil)

    override func tearDown() {
        AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
        Postbox.sharedQueue.sync { try? FileManager.default.removeItem(atPath: root) }
        super.tearDown()
    }

    func testPrivacySettingsDoNotWaitForTheServerAfterARefresh() throws {
        let data = SettingsRootData(context: try openContext())
        data.start()
        data.refresh()
        var answered = false
        let disposable = (data.privacySettings |> take(1) |> deliverOnMainQueue).start(next: { _ in answered = true })
        defer { disposable.dispose() }
        wait { answered }
    }

    func testARefreshKeepsWhatIsKnownUntilTheServerAnswers() throws {
        let data = SettingsRootData(context: try openContext())
        server.days = 10
        var open: [SettingsRootSource] = [], reopened: [SettingsRootSource] = []
        data.start()
        let first = data.source.start(next: { open.append($0) })
        defer { first.dispose() }
        wait { open.last?.privacy != nil && open.last?.hasPassport == true }
        let privacy = try XCTUnwrap(open.last?.privacy), known = open.count - 1

        server.days = nil
        data.refresh()
        let second = data.source.start(next: { reopened.append($0) })
        defer { second.dispose() }
        wait { !reopened.isEmpty }
        for source in open[known...] + reopened {
            guard case let .privacy(initial, twoStep) = SettingsRootAction.resolve("privacy", source: source) else { return XCTFail("The Privacy page has to open") }
            XCTAssertEqual(initial, privacy)
            XCTAssertEqual(twoStep, password)
            XCTAssertTrue(source.hasPassport)
        }

        server.days = 20
        wait { open.last?.privacy?.accountRemovalTimeout == 20 * 86400 }
    }

    func testAChangeWinsOverAnOlderAnswerAndANewAnswerWinsOverTheChange() throws {
        let context = try openContext(), data = SettingsRootData(context: context)
        server.days = 10
        var values: [Int32] = []
        data.start()
        let disposable = (data.privacySettings |> deliverOnMainQueue).start(next: { if let value = $0 { values.append(value.accountRemovalTimeout / 86400) } })
        defer { disposable.dispose() }
        wait { values == [10] }

        server.days = nil
        data.refresh()
        data.updatePrivacySettings { $0.accountRemovalTimeout = 15 * 86400 }
        wait { values.last == 15 }
        server.days = 20
        var answered = false
        let later = (context.engine.privacy.requestAccountPrivacySettings() |> deliverOnMainQueue).start(next: { _ in answered = true })
        defer { later.dispose() }
        wait { answered }
        XCTAssertEqual(values, [10, 15])

        server.days = 30
        data.refresh()
        wait { values.last == 30 }
        XCTAssertEqual(values, [10, 15, 30])
    }

    private func wait(line: UInt = #line, _ condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 10)
        while !condition() {
            guard Date() < deadline else { return XCTFail("Nothing came in 10 seconds", line: line) }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
    }

    private func openContext() throws -> OfflineContext {
        UITestBootstrap.install()
        let offline = try OfflineAccount.open(at: root, server: server), context = OfflineContext(offline.account, offline.manager)
        self.context = context
        return context
    }
}

private final class SilentServer: OfflineServer {
    var days: UInt32? {
        didSet {
            guard let days else { return }
            waiting.forEach { answer($0, days) }
            waiting = []
        }
    }
    private var waiting: [NetworkEngineRequest] = []

    override func add(_ request: NetworkEngineRequest) -> Disposable {
        DispatchQueue.main.async { [self] in
            if let days { answer(request, days) } else { waiting.append(request) }
        }
        return EmptyDisposable
    }

    private func answer(_ request: NetworkEngineRequest, _ days: UInt32) {
        let none: [UInt32] = [0x1cb5c415, 0], answers: [UInt32: [UInt32]] = [
            0x548a30f5: [0x957b50fb, 6, 0xd45ab096, 0, 0, 0, 0xd45ab096, 0x004a8537, 0], 0xdadbc950: [0x50a04e45] + none + none + none,
            0x08fc711d: [0xb8d0afdf, days], 0xeb2b4cf6: [0xfe41b34f, 0], 0x658b7188: [0x43b46b20, 0],
        ]
        guard let words = answers.first(where: { request.payload.starts(with: Self.bytes([$0.key])) })?.value, let result = request.parse(Self.bytes(words)) else { return }
        Queue.concurrentDefaultQueue().async {
            request.completed(.success(NetworkEngineResponse(result: result, info: NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0))))
        }
    }

    private static func bytes(_ words: [UInt32]) -> Data { Data(words.flatMap { word in (0 ..< 4).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) } }) }
}

private final class OfflineContext: TestAccountContext, TestSharedContext {
    let account: Account, accountManager: AccountManager<TelegramAccountManagerTypes>, cancelGlobalSearch = ValuePromise<Bool>(false), globalPeerHandler = Promise<ChatLocation?>(nil), globalForumId = ValuePromise<PeerId?>(nil)
    lazy var engine = TelegramEngine(account: account)
    lazy var starsContext = engine.payments.peerStarsContext()
    lazy var tonContext = engine.payments.peerTonContext()
    lazy var activeSessionsContext = engine.privacy.activeSessions()
    lazy var webSessions = engine.privacy.webSessions()
    var contentConfig = ContentSettingsConfiguration.default, isInGlobalSearch = false, callStatusBarMenuItems: (() -> [ContextMenuItem])?
    init(_ account: Account, _ manager: AccountManager<TelegramAccountManagerTypes>) { (self.account, accountManager) = (account, manager) }

    var sharedContext: OfflineContext { self }
    var peerId: PeerId { account.peerId }
    var meUrlPrefix: String { "" }
    var meUrlDisplayPrefix: String { "" }
    var meUrlHost: String { "" }
}
