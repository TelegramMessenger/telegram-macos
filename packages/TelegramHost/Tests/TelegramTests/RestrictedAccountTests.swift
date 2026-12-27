import Foundation
@testable import InputDataUI
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import TelegramStart
import TelegramUtils
import ThemeTestSupport
import XCTest

final class RestrictedAccountTests: OfflineAccountsTestCase {
    private static var start: StartApp!

    private let usual = Platform.current

    private var page: LoomScreenController? { shown("sessions.restricted") }
    private var chats: Account? {
        guard let context = StartContext.current, context.panes?.columns.split.view.window === Self.start.window else { return nil }
        return context.account
    }

    override func setUpWithError() throws {
        Platform.install(Platform.headless())
        LoomPictureBackends.current = BlankInkBackend()
        let opened = try StartFolder(folder, warn: { _ in })
        Self.start = StartApp(opened, encryption: try XCTUnwrap(opened.encryption), window: PortableWindow(size: TelegramStart.size), scale: .single(1),
                              isDark: false, usesTestServers: true, language: AppLanguage(in: opened.url), updates: StartUpdates {}, warn: { _ in })
        shared = Self.start.shared
        Self.loggers.append(.shared)
        shared.openAccounts(with: offlineHost())
        shared.beginNewAuth(testingEnvironment: false)
        _ = value(shared.accountManager.accountRecords()) { $0.currentAuthAccount != nil }
        Self.start.start(first: "settings.litemode")
    }

    override func tearDownWithError() throws {
        Platform.install(usual)
        try? FileManager.default.removeItem(at: folder)
    }

    private func saved(isRestricted: Bool, warning: Bool = false) -> PreferencesEntry? {
        struct Saved: Codable {
            var bound = false, primary = false, weak = false, required = true, restricted: Bool, prompt: String?, receivedAt: Int32 = 0
        }
        return PreferencesEntry(Saved(restricted: isRestricted, prompt: warning ? "warning" : nil))
    }

    private func save(_ state: PreferencesEntry?, in account: Account) throws {
        _ = try XCTUnwrap(value(account.postbox.transaction { $0.setPreferencesEntry(key: PreferencesKeys.simBindState, value: state) }))
    }

    private func shown(_ id: String) -> LoomScreenController? { LoomScreenController.live.allObjects.first { $0.screenId == id && $0.view.window === Self.start.window } }

    private func frozenAccount(_ number: Int64 = 1) throws -> Account {
        try signIn(number, state: saved(isRestricted: true))
        let id = try XCTUnwrap(shared.openAccounts.state?.primary?.id)
        XCTAssertTrue(wait { [self] in page != nil || chats?.id == id })
        return try XCTUnwrap((page?.account as? StartContext)?.account, "the chats of the frozen account are open")
    }

    private func click(_ id: String, in page: LoomScreenController?) throws {
        let view = try XCTUnwrap(page?.loomView)
        XCTAssertTrue(wait { view.element(id: id) != nil })
        let row = view.rect(of: try XCTUnwrap(view.element(id: id)))
        XCTAssertTrue(view.click(at: CGPoint(x: row.midX, y: row.midY)))
    }

    private func frozenSecondAccount() throws -> (other: AccountRecordId, account: Account) {
        try signIn(1)
        let other = try XCTUnwrap(shared.openAccounts.state?.primary?.id)
        shared.beginNewAuth(testingEnvironment: false)
        return (other, try frozenAccount(2))
    }

    func testAFrozenAccountShowsWhereToConfirmItInsteadOfItsChats() throws {
        let account = try frozenAccount()
        let page = try XCTUnwrap(page), view = try XCTUnwrap(page.loomView)
        XCTAssertNil(chats)
        XCTAssertFalse(Self.start.open("settings.litemode"))
        XCTAssertNil(shown("settings.litemode"))
        XCTAssertTrue(shared.openWindows.isEmpty, "a call or a song would look for the chats of the frozen account")
        XCTAssertEqual(view.element(id: "title")?.style.text, "Confirm on your phone")
        XCTAssertNil(view.element(id: String(account.id.int64)))
        for size in [TelegramStart.size, CGSize(width: 700, height: 500)] {
            Self.start.window.setFrame(CGRect(origin: .zero, size: size), display: true)
            XCTAssertEqual(page.view.frame, CGRect(origin: .zero, size: size))
        }
        XCTAssertTrue(page.view.superview === Self.start.window.root)
        XCTAssertEqual(Self.start.window.rootController?.view.isHidden, true, "an empty window lies over the page")
    }

    func testTheChatsOpenOnceTheAccountIsConfirmedAndCloseWhenItIsFrozenAgain() throws {
        let account = try frozenAccount()
        try save(saved(isRestricted: false), in: account)
        XCTAssertTrue(wait { [self] in chats === account && page == nil })
        XCTAssertTrue(wait { [self] in shown("settings.litemode") != nil })
        try save(saved(isRestricted: true), in: account)
        XCTAssertTrue(wait { [self] in chats == nil && (page?.account as? StartContext)?.account === account && shown("settings.litemode") == nil })
    }

    func testAnotherAnswerOfTheServerKeepsThePageOfAFrozenAccount() throws {
        let account = try frozenAccount(), first = page
        try save(saved(isRestricted: true, warning: true), in: account)
        _ = value(TelegramEngine(account: account).accountData.simBindState()) { $0?.prompt == .warning }
        XCTAssertTrue(page === first)
    }

    func testAnotherAccountOpensFromThePageAndTheTrayMenuBringsTheWindowForward() throws {
        let (other, account) = try frozenSecondAccount()
        XCTAssertNil(page?.loomView?.element(id: String(account.id.int64)))
        try click(String(other.int64), in: page)
        XCTAssertTrue(wait { [self] in shared.openAccounts.state?.primary?.id == other })
        XCTAssertTrue(wait { [self] in chats?.id == other && page == nil })

        let people = try XCTUnwrap(value(shared.activeAccountsWithInfo) { $0.primary == other })
        var shown = 0
        let menu = PlatformStatusMenu(shared, primary: other, accounts: people.accounts, isWindowShown: { false }) { shown += 1 }
        for id in [other, account.id] { menu.choose("account \(id.int64)") }
        XCTAssertEqual(shown, 2)
        XCTAssertTrue(wait { [self] in page != nil && chats == nil })
    }

    func testLoggingOutOnThePageOpensTheOtherAccount() throws {
        let (other, account) = try frozenSecondAccount(), usualAsk = LoomAsk.presentProvider
        defer { LoomAsk.presentProvider = usualAsk }
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in reply(LoomAsk.answer(button: "ok", checked: false)) }
        try click("logout", in: page)
        XCTAssertTrue(wait { [self] in chats?.id == other && page == nil })
        XCTAssertFalse(shared.openAccounts.state?.accounts.contains { $0.0 == account.id } ?? true)
    }

    func testThePasscodeAlsoLocksThePageOfAFrozenAccount() throws {
        _ = try frozenAccount()
        let page = try XCTUnwrap(page)
        XCTAssertFalse(page.view.isHidden)
        XCTAssertTrue(shared.folder.key.change("1234"))
        _ = value(shared.accountManager.transaction { $0.setAccessChallengeData(.plaintextPassword(value: "")) })
        shared.lock.lock()
        XCTAssertTrue(wait { [self] in shared.lock.state.isPasscodeLocked && page.view.isHidden })
        XCTAssertTrue(LoomModals.controllers(in: Self.start.window).contains { [self] in shared.lock.isLockScreen($0) })
    }
}
