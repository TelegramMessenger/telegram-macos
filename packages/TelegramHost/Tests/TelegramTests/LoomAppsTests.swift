@testable import AppWiring
import FeatureNavigation
import Foundation
@testable import HiddenChats
import InputDataUI
import LoomAppsBridge
import LoomAppsCore
import LoomCore
import LoomNavigation
import LoomTelegramAPI
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramHelpers
@testable import TelegramStart
import ThemeTestSupport
import XCTest

final class LoomAppsTests: XCTestCase {
    private final class Slot: HiddenChatsSpaceSlot {
        let index = 0, directory = LoomAppsTests.folder
        private var files: [String: Data] = [:]

        func readPaddedSealedFile(name: String, label: String) -> Data? { files[name] }
        func writePaddedSealedFile(_ data: Data, name: String, label: String) throws { files[name] = data }
        func scrubFile(name: String) throws { files[name] = nil }
    }

    private typealias Words = AppWiring.L

    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
    private static let friend = TelegramReadPeerID(namespace: 0, id: 7_770_002), stranger = TelegramReadPeerID(namespace: 0, id: 7_770_003)
    private static var usual: PlatformServicing!, program: TelegramStart!, problem = "the program has no account"

    private let passcode = ValuePromise(false)
    private var questions: [(title: String, text: String, answer: (Bool) -> Void)] = []
    private var changes = 0
    private var context: (any AppAccountContext)!

    private var manager: LoomAppsManager { TelegramLoomApps.manager! }
    private var alerts: [LoomScreenModal] { LoomModals.controllers(in: Self.program.window).compactMap { $0 as? LoomScreenModal } }

    override class func setUp() {
        usual = Platform.current
        Platform.install(Platform.headless())
        LoomPictureBackends.current = BlankInkBackend()
        do {
            program = try TelegramStart(folder: folder.appendingPathComponent("root"), size: TelegramStart.size) { _ in }
            OfflineAccountsTestCase.loggers.append(.shared)
            program.start(sample: folder.path)
            _ = wait { TelegramLoomApps.context != nil }
        } catch {
            problem = "\(error)"
        }
    }

    override class func tearDown() {
        TelegramLoomApps.shutdown()
        Platform.install(usual)
        temporaryMediaFolder = NSTemporaryDirectory()
        try? FileManager.default.removeItem(at: folder)
    }

    override func setUpWithError() throws {
        context = try XCTUnwrap(TelegramLoomApps.context, Self.problem)
        activate { [unowned self] _, title, text, answer in questions.append((title, text, answer)) }
    }

    override func tearDownWithError() throws {
        TelegramLoomApps.isEnabled = { true }
        TelegramLoomApps.activate(TelegramLoomApps.context ?? context, passcode: .single(false)) {}
        for app in manager.store.list() { try FileManager.default.removeItem(at: manager.store.root.appendingPathComponent(app.manifest.id)) }
        for alert in alerts { alert.modal?.close() }
    }

    private func activate(_ question: TelegramLoomApps.Question?) {
        TelegramLoomApps.activate(context, passcode: passcode.get(), question: question) { [weak self] in self?.changes += 1 }
    }

    private func finish(_ signal: Signal<Never, NoError>) {
        var isDone = false
        let subscription = (signal |> deliverOnMainQueue).start(completed: { isDone = true })
        XCTAssertTrue(Self.wait { isDone })
        subscription.dispose()
    }

    @discardableResult
    private func install(_ title: String, isApproved: Bool = false) throws -> LoomAppManifest {
        let manifest = try LoomAppManifest(id: title.lowercased(), title: title, permissions: ["chats.read"])
        try manager.store.save(manifest)
        if isApproved { try manager.store.approve(manifest.id, ["chats.read"]) }
        return manifest
    }

    private func useAHelperThatWaits() throws {
        let helper = Self.folder.appendingPathComponent("waits")
        try Data("#!/bin/sh\nexec /usr/bin/head -c 1 <&3\n".utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let waiting = LoomAppsManager(store: manager.store, hooks: manager.hooks, helper: helper)
        waiting.extraArguments = ["--headless"]
        waiting.onChange = manager.onChange
        TelegramLoomApps.manager = waiting
    }

    private func row(_ title: String) throws -> PlatformStatusMenuRow { try XCTUnwrap(TelegramLoomApps.menu?.children.first { $0.title == title }, title) }
    private func choose(_ title: String) throws { try XCTUnwrap(row(title).action, title)() }

    private func isReady(_ alert: LoomScreenController) -> Bool {
        guard case let .record(data)? = alert.currentState["data"] else { return false }
        return data.dictionary["ready"]?.isTruthy == true
    }

    private func ask(_ manifest: LoomAppManifest) -> () -> Bool? {
        var answer: Bool?
        manager.hooks.consent(manifest, ["chats.read"]) { answer = $0 }
        return { answer }
    }

    private func perform(_ name: String) -> [String: Any] {
        var output: [String: Any] = [:]
        TelegramLoomApps.perform(name, [:]) { output = $0 }
        return output
    }

    func testAnAppAsksOnceAndIsStartedAndStoppedInTheMenu() throws {
        try useAHelperThatWaits()
        try install("Glance")
        try choose("Glance")
        XCTAssertEqual(questions.map(\.title), [Words.loomApps.consentTitle("Glance")])
        XCTAssertEqual(questions.map(\.text), [Words.loomApps.consentText("chats.read")])
        XCTAssertEqual(manager.running, [])
        XCTAssertFalse(try row("Glance").isChecked)
        XCTAssertNil(try row(Words.loomApps.quitAll).action)
        changes = 0
        questions[0].answer(true)
        XCTAssertEqual(manager.running, ["glance"])
        XCTAssertGreaterThan(changes, 0)
        XCTAssertTrue(try row("Glance").isChecked)
        try choose("Glance")
        XCTAssertTrue(Self.wait { self.manager.running.isEmpty })
        try choose("Glance")
        XCTAssertEqual(questions.count, 1)
        XCTAssertEqual(manager.running, ["glance"])
        try choose(Words.loomApps.quitAll)
        XCTAssertTrue(Self.wait { self.manager.running.isEmpty })
        XCTAssertTrue(alerts.isEmpty)
    }

    func testASecondQuestionIsRefusedWhileOneIsOpen() throws {
        let glance = try install("Glance"), notes = try install("Notes")
        let first = ask(glance), second = ask(notes)
        XCTAssertNil(first())
        XCTAssertEqual(second(), false)
        XCTAssertEqual(questions.map(\.title), [Words.loomApps.consentTitle("Glance")])
        questions[0].answer(false)
        XCTAssertEqual(first(), false)
        let third = ask(notes)
        XCTAssertEqual(questions.map(\.title), [Words.loomApps.consentTitle("Glance"), Words.loomApps.consentTitle("Notes")])
        questions[1].answer(true)
        XCTAssertEqual(third(), true)
    }

    func testARefusedAppDoesNotStartAndShowsNoNotice() throws {
        try useAHelperThatWaits()
        try install("Glance")
        try choose("Glance")
        questions[0].answer(false)
        XCTAssertEqual(manager.running, [])
        XCTAssertEqual(manager.store.approved("glance"), [])
        XCTAssertTrue(alerts.isEmpty)
    }

    func testAPasscodeStopsTheAppsAndEveryAnswerIsNo() throws {
        try useAHelperThatWaits()
        let glance = try install("Glance", isApproved: true)
        try install("Notes")
        try choose("Glance")
        try choose("Notes")
        XCTAssertEqual(manager.running, ["glance"])
        XCTAssertNotNil(manager.hooks.readBackend())
        XCTAssertNotNil(manager.hooks.writeBackend())
        XCTAssertEqual((perform("loom_list_apps")["apps"] as? [Any])?.count, 2)

        passcode.set(true)
        XCTAssertTrue(Self.wait { self.manager.running.isEmpty })
        questions[0].answer(true)
        XCTAssertEqual(manager.store.approved("notes"), [])
        XCTAssertNil(manager.hooks.readBackend())
        XCTAssertNil(manager.hooks.writeBackend())
        XCTAssertFalse(manager.hooks.openChat(Self.friend.string, nil))
        XCTAssertEqual(ask(glance)(), false)
        try choose("Glance")
        XCTAssertEqual(manager.running, [])
        XCTAssertEqual(perform("loom_list_apps")["ok"] as? Bool, false)
        XCTAssertEqual(questions.count, 1)
        XCTAssertTrue(alerts.isEmpty)

        passcode.set(false)
        XCTAssertNotNil(manager.hooks.readBackend())
        XCTAssertEqual((perform("loom_list_apps")["apps"] as? [Any])?.count, 2)
    }

    func testNothingIsReadUntilThePasscodeIsKnown() {
        TelegramLoomApps.activate(context, passcode: .never()) {}
        XCTAssertNil(manager.hooks.readBackend())
        XCTAssertNil(manager.hooks.writeBackend())
        XCTAssertEqual(perform("loom_list_apps")["ok"] as? Bool, false)
    }

    func testHiddenAndSecretChatsStayOut() throws {
        let hidden = HiddenChatsContext.context(for: context.account), isVisible = manager.hooks.isPeerVisible
        let friend = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(Self.friend.id))
        let pages = context.bindings.rootNavigation(), empty = pages.controller
        XCTAssertTrue(Self.wait { hidden.isLoaded })
        XCTAssertTrue(isVisible(Self.friend))
        XCTAssertFalse(isVisible(TelegramReadPeerID(namespace: Namespaces.Peer.SecretChat._internalGetInt32Value(), id: 5)))

        hidden.enterPrivate(slot: Slot())
        finish(hidden.hide([friend]))
        XCTAssertFalse(isVisible(Self.friend))
        XCTAssertFalse(isVisible(Self.stranger))
        hidden.leavePrivate()
        XCTAssertTrue(Self.wait { !isVisible(Self.friend) })
        XCTAssertTrue(isVisible(Self.stranger))
        XCTAssertFalse(manager.hooks.openChat(Self.friend.string, nil))
        XCTAssertTrue(pages.controller === empty)

        finish(HiddenChatsStorage.update(postbox: context.account.postbox, userId: context.account.peerId) { $0.removing([friend]) })
        XCTAssertTrue(Self.wait { isVisible(Self.friend) })
        XCTAssertFalse(manager.hooks.openChat("friend", nil))
        XCTAssertTrue(manager.hooks.openChat(Self.friend.string, nil))
        XCTAssertTrue(Self.wait { pages.controller !== empty })
    }

    func testNoChatIsVisibleBeforeTheHiddenOnesAreRead() {
        let account = context.account, gate = DispatchSemaphore(value: 0)
        let work = account.postbox.transaction { _ in gate.wait() }.start()
        let unread = HiddenChatsContext(accountId: account.id, userId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7)), postbox: account.postbox, account: nil)
        XCTAssertFalse(TelegramLoomApps.isVisible(Self.friend, unread))
        gate.signal()
        XCTAssertTrue(Self.wait { TelegramLoomApps.isVisible(Self.friend, unread) })
        work.dispose()
    }

    func testAWriteNeedsAYesInTelegram() throws {
        let manifest = try install("Glance"), authority = TelegramWriteHostAuthority()
        let confirmer = try XCTUnwrap(manager.hooks.confirmer(manifest))
        let proposal = TelegramWriteProposal(pluginId: "glance", pluginName: "Glance", operation: .sendText, permission: TelegramWritePermission.messagesWrite, title: "Send a message", targetPeerId: Self.friend.string,
                                             targetTitle: "Alice Cooper", exactPreviewText: "Hello", fields: [TelegramWritePreviewField(label: "Silent", value: "Yes")], isDestructive: false, isUndoable: false, createdAt: 0)
        var receipts: [TelegramWriteConfirmationReceipt?] = []
        func confirm(answers: Int) {
            confirmer.confirmWrite(proposal, authority: authority) { receipts.append($0) }
            XCTAssertTrue(Self.wait { self.questions.count + receipts.count == answers })
        }

        confirm(answers: 1)
        XCTAssertEqual(questions.map(\.title), [Words.loomApps.writeTitle("Glance", "Send a message")])
        XCTAssertEqual(questions.map(\.text), ["Alice Cooper\nHello\nSilent: Yes"])
        confirm(answers: 2)
        XCTAssertEqual(receipts, [nil])
        questions[0].answer(true)
        XCTAssertEqual(receipts, [nil, proposal.approve(hostAuthority: authority)])
        confirm(answers: 4)
        questions[1].answer(false)
        XCTAssertEqual(receipts, [nil, proposal.approve(hostAuthority: authority), nil])
        confirm(answers: 6)
        passcode.set(true)
        questions[2].answer(true)
        XCTAssertEqual(receipts, [nil, proposal.approve(hostAuthority: authority), nil, nil])
        confirm(answers: 8)
        XCTAssertEqual(receipts.count, 5)
        XCTAssertNil(receipts[4])
    }

    func testTheTrayShowsTheAppsWhenThereIsOneOrTheFlagIsOn() throws {
        let tray = try XCTUnwrap(context.sharedContext as? StartShared).tray
        let actions = ["", Words.loomApps.installDemo, Words.loomApps.showFolder, Words.loomApps.quitAll]
        func shown() -> [String]? { tray.menu()?.items.first { $0.title == Words.loomApps.menu }?.children.map(\.title) }

        TelegramLoomApps.isEnabled = { false }
        XCTAssertNil(shown())
        XCTAssertNotNil(tray.menu())
        TelegramLoomApps.isEnabled = { true }
        XCTAssertEqual(shown(), [Words.loomApps.empty] + actions)
        XCTAssertNil(try row(Words.loomApps.empty).action)
        TelegramLoomApps.isEnabled = { false }
        try install("Notes")
        try install("Glance")
        XCTAssertEqual(shown(), ["Glance", "Notes"] + actions)
        TelegramLoomApps.activate(nil, passcode: passcode.get()) {}
        TelegramLoomApps.isEnabled = { true }
        XCTAssertNil(shown())
    }

    func testTheExampleIsInstalledFromTheMenuAndAsksFirst() throws {
        try choose(Words.loomApps.installDemo)
        XCTAssertEqual(manager.store.list().map(\.manifest.id), [LoomAppsDemo.chatsGlanceID])
        XCTAssertEqual(questions.map(\.title), [Words.loomApps.consentTitle("Chats Glance")])
        questions[0].answer(false)
        XCTAssertEqual(manager.running, [])
    }

    func testAnAppThatCannotStartShowsWhy() throws {
        try install("Glance", isApproved: true)
        try choose("Glance")
        XCTAssertEqual(manager.running, [])
        XCTAssertEqual(alerts.map(\.screen.screenId), ["alerts.loom_app_error"])
        XCTAssertEqual(alerts.first?.screen.currentState["app"], .string("Glance"))
        XCTAssertEqual(alerts.first?.screen.currentState["error"], .string("Telegram Apps is missing from this build."))
    }

    func testTheQuestionIsAnAlertInTheWindowAndOnlyAllowIsAYes() throws {
        activate(nil)
        let manifest = try install("Glance")
        for (press, expected) in [("primary", true), ("cancel", false)] {
            let answer = ask(manifest)
            let alert = try XCTUnwrap(alerts.first).screen
            XCTAssertTrue(Self.wait { self.isReady(alert) })
            XCTAssertNil(answer())
            _ = alert.handle(press)
            XCTAssertTrue(Self.wait { answer() != nil })
            XCTAssertEqual(answer(), expected)
            XCTAssertTrue(Self.wait { self.alerts.isEmpty })
        }
        let answer = ask(manifest)
        XCTAssertTrue(Self.wait { self.alerts.first.map { self.isReady($0.screen) } == true })
        alerts.first?.modal?.close()
        XCTAssertTrue(Self.wait {
            LoomHostMotion.advance(to: LoomHostMotion.now() + 1)
            return answer() != nil
        })
        XCTAssertEqual(answer(), false)
    }

    func testWithoutAnAccountThereAreNoApps() throws {
        try useAHelperThatWaits()
        let glance = try install("Glance", isApproved: true), earlier = manager
        try choose("Glance")
        let answer = ask(glance)
        XCTAssertEqual(earlier.running, ["glance"])
        TelegramLoomApps.activate(nil, passcode: passcode.get()) {}
        XCTAssertTrue(Self.wait { earlier.running.isEmpty })
        questions[0].answer(true)
        XCTAssertEqual(answer(), false)
        XCTAssertNil(TelegramLoomApps.manager)
        XCTAssertNil(TelegramLoomApps.menu)
        XCTAssertNil(earlier.hooks.readBackend())
        XCTAssertNil(earlier.hooks.writeBackend())
        XCTAssertFalse(earlier.hooks.openChat(Self.friend.string, nil))
        XCTAssertEqual(perform("loom_list_apps")["ok"] as? Bool, false)
    }

    func testAnotherAccountOfTheProgramStopsTheAppsAndHasItsOwn() throws {
        try useAHelperThatWaits()
        let glance = try install("Glance", isApproved: true), earlier = manager, first = try XCTUnwrap(context)
        try choose("Glance")
        let answer = ask(glance)
        let shared = try XCTUnwrap(first.sharedContext as? StartShared)
        shared.beginNewAuth(testingEnvironment: true)
        signIn(2, to: try XCTUnwrap(value(shared.openAccounts.signIns, { $0 != nil }) ?? nil).account, of: shared.accountManager)
        XCTAssertTrue(Self.wait { TelegramLoomApps.context.map { $0 !== first } ?? false })
        XCTAssertTrue(Self.wait { earlier.running.isEmpty })
        questions[0].answer(true)
        XCTAssertEqual(answer(), false)
        let second = try XCTUnwrap(TelegramLoomApps.context)
        XCTAssertNotEqual(second.account.id, first.account.id)
        XCTAssertEqual(manager.store.root.path, second.account.basePath + "/loom-apps")
        XCTAssertEqual(manager.store.list(), [])

        XCTAssertTrue(Self.wait { self.manager.hooks.readBackend() != nil })
        shared.lock.update { $0.isPasscodeLocked = true }
        XCTAssertTrue(Self.wait { self.manager.hooks.readBackend() == nil })
        shared.lock.update { $0.isPasscodeLocked = false }
        XCTAssertTrue(Self.wait { self.manager.hooks.readBackend() != nil })
        try FileManager.default.removeItem(at: earlier.store.root)
        shared.openAccounts.select(first.account.id)
        XCTAssertTrue(Self.wait { TelegramLoomApps.context?.account.id == first.account.id })
    }
}
