import ClientSession
import ClientTestSupport
import Foundation
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

private final class Observation: PlatformObservation {
    private let end: () -> Void

    init(_ end: @escaping () -> Void) { self.end = end }

    func cancel() { end() }
}

private final class Shortages: PlatformMemoryPressure {
    private(set) var handlers: [UUID: (PlatformMemoryPressureLevel) -> Void] = [:]

    func observe(on queue: DispatchQueue, _ handler: @escaping (PlatformMemoryPressureLevel) -> Void) -> PlatformObservation {
        XCTAssertEqual(queue.label, DispatchQueue.main.label)
        let id = UUID()
        handlers[id] = handler
        return Observation { [weak self] in self?.handlers[id] = nil }
    }

    func report(_ level: PlatformMemoryPressureLevel) { handlers.values.forEach { $0(level) } }
}

final class ClientSessionTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let present = ValuePromise(false, ignoreRepeated: true)
    private let shortages = Shortages()
    private var session: ClientSession!
    private var postboxes: [Postbox] = []

    override class func setUp() {
        super.setUp()
        _ = clientTestLogs
    }

    override func setUpWithError() throws {
        session = try ClientSession(root: root.path, testing: true, version: "12.0", device: "Test", online: false, present: present.get(), memory: shortages)
        session.start()
    }

    override func tearDownWithError() throws {
        session = nil
        postboxes.removeAll()
        Postbox.sharedQueue.sync {}
        AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
        let deadline = Date().addingTimeInterval(2)
        while true {
            do {
                return try FileManager.default.removeItem(at: root)
            } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileWriteNoPermission {
                guard Date() < deadline else { throw error }
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
        }
    }

    private func first<T>(_ signal: Signal<T, NoError>, line: UInt = #line) throws -> T {
        let received = expectation(description: "Session update at line \(line)")
        var result: T?
        let subscription = (signal |> take(1) |> deliverOnMainQueue).start(next: {
            result = $0
            received.fulfill()
        })
        defer { subscription.dispose() }
        wait(for: [received], timeout: 15)
        return try XCTUnwrap(result, line: line)
    }

    private func signingIn() throws -> UnauthorizedAccount {
        try first(session.state.get() |> mapToSignal { state -> Signal<UnauthorizedAccount, NoError> in
            if case let .signIn(account) = state { return .single(account) }
            return .complete()
        })
    }

    private func ready(_ id: AccountRecordId) throws -> Account {
        try first(session.state.get() |> mapToSignal { state -> Signal<Account, NoError> in
            if case let .ready(account) = state, account.id == id { return .single(account) }
            return .complete()
        })
    }

    @discardableResult
    private func signIn(_ number: Int64, premium: Bool = false) throws -> Account {
        if number > 1 { session.beginAddingAccount() }
        let pending = try signingIn()
        let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(number))
        let user = TelegramUser(id: id, accessHash: .personal(number), firstName: "Test", lastName: nil, username: nil, phone: "1555010000\(number)", photo: [], botInfo: nil,
                                restrictionInfo: nil, flags: premium ? [.isPremium] : [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                                profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        try first(session.adopt(pending, as: id) { transaction in
            transaction.updatePeersInternal([user]) { $1 }
        })
        let account = try ready(pending.id)
        postboxes.append(account.postbox)
        return account
    }

    func testCancelAdditionalSignInKeepsTheSelectedAccount() throws {
        let original = try signIn(1)
        let other = try signIn(2)
        session.switchToAccount(original.id)
        XCTAssertTrue(try ready(original.id) === original)
        session.beginAddingAccount()
        session.beginAddingAccount()
        let pending = try signingIn()
        XCTAssertNotEqual(original.id, pending.id)
        XCTAssertEqual(session.otherAccountPhoneNumbers.0?.0, "15550100001")
        XCTAssertEqual(session.otherAccountPhoneNumbers.1.map { $0.1 }, [original.id, other.id])
        XCTAssertTrue(try first(session.activeAccounts).primary === original)
        try first(session.manager.transaction { transaction -> Void in
            XCTAssertEqual(transaction.getCurrentAuth()?.id, pending.id)
            transaction.removeAuth()
        })
        XCTAssertTrue(try ready(original.id) === original)
    }

    func testSwitchAndLogoutOnlyRemoveTheRequestedAccount() throws {
        let one = try signIn(1)
        let two = try signIn(2)
        let three = try signIn(3)
        session.switchToAccount(two.id)
        XCTAssertTrue(try ready(two.id) === two)
        XCTAssertEqual(try first(session.manager.transaction { $0.getCurrent()?.0 }), two.id)
        session.logout(three.id)
        let remaining = try first(session.accounts |> filter { $0.count == 2 })
        XCTAssertEqual(remaining.map { $0.account.id }, [one.id, two.id])
        XCTAssertTrue(try first(session.activeAccounts).primary === two)
        session.logout(two.id)
        XCTAssertTrue(try ready(one.id) === one)
        session.switchToAccount(two.id)
        XCTAssertEqual(try first(session.manager.transaction { $0.getCurrent()?.0 }), one.id)
        session.logout(one.id)
        let pending = try signingIn()
        XCTAssertNotEqual(pending.id, one.id)
        XCTAssertTrue(try first(session.accounts).isEmpty)
        XCTAssertNil(try first(session.activeAccounts).primary)
    }

    func testOnlyTheSelectedAccountIsOnlineWhileSomeoneIsThere() throws {
        let one = try signIn(1)
        let two = try signIn(2)
        func online(_ expected: [Bool], line: UInt = #line) throws {
            let _ = try first(combineLatest(one.shouldKeepOnlinePresence.get(), two.shouldKeepOnlinePresence.get()) |> filter { [$0, $1] == expected }, line: line)
        }
        try online([false, false])
        present.set(true)
        try online([false, true])
        session.switchToAccount(one.id)
        try online([true, false])
        present.set(false)
        try online([false, false])
    }

    func testAShortageEmptiesTheDatabaseCachesOfEveryAccount() throws {
        final class Known { weak var group: TelegramGroup? }
        let id = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(77))
        let accounts = [try signIn(1), try signIn(2)]
        for level in [PlatformMemoryPressureLevel.warning, .critical] {
            let known = accounts.map { _ in Known() }
            func title(_ index: Int) throws -> String? {
                try first(accounts[index].postbox.transaction { transaction in
                    let group = transaction.getPeer(id) as? TelegramGroup
                    known[index].group = group
                    return group?.title
                })
            }
            for (index, account) in accounts.enumerated() {
                try first(account.postbox.transaction { transaction -> Void in
                    let group = TelegramGroup(id: id, title: "Group \(index)", photo: [], participantCount: 1, role: .member, membership: .Member, flags: [], defaultBannedRights: nil,
                                              migrationReference: nil, creationDate: 0, version: 0)
                    transaction.updatePeersInternal([group]) { $1 }
                })
                XCTAssertEqual(try title(index), "Group \(index)")
            }
            for account in accounts { try first(account.postbox.transaction { _ in }) }
            XCTAssertEqual(known.map { $0.group == nil }, [false, false])
            shortages.report(level)
            for account in accounts { try first(account.postbox.transaction { _ in }) }
            XCTAssertEqual(known.map { $0.group == nil }, [true, true])
            XCTAssertEqual(try accounts.indices.map(title), ["Group 0", "Group 1"])
        }
    }

    func testShortagesAreFollowedOnlyWhileTheSessionLives() throws {
        try signIn(1)
        XCTAssertEqual(shortages.handlers.count, 1)
        session = nil
        XCTAssertTrue(shortages.handlers.isEmpty)
    }

    func testUserSelectionWinsOverAutomaticPromotion() throws {
        try signIn(1)
        let two = try signIn(2)
        let three = try signIn(3)
        session.logout(three.id)
        session.switchToAccount(two.id)
        XCTAssertTrue(try ready(two.id) === two)
        XCTAssertEqual(try first(session.manager.transaction { $0.getCurrent()?.0 }), two.id)
    }

    func testAnUnauthorizedRecordDoesNotBlockAddingAnAccount() throws {
        let one = try signIn(1)
        let stale = try first(session.manager.transaction { transaction -> AccountRecordId in
            let id = transaction.createRecord([.environment(AccountEnvironmentAttribute(environment: .test))])
            transaction.setCurrentId(id)
            return id
        })
        let records = try first(session.manager.accountRecords() |> filter { view in
            view.currentRecord?.id == one.id && !view.records.contains(where: { $0.id == stale })
        })
        XCTAssertEqual(records.records.map(\.id), [one.id])
        let two = try signIn(2)
        XCTAssertEqual(try first(session.accounts).map { $0.account.id }, [one.id, two.id])
    }

    func testSigningInAgainSelectsTheExistingAccount() throws {
        let one = try signIn(1)
        let two = try signIn(2)
        session.switchToAccount(one.id)
        XCTAssertTrue(try ready(one.id) === one)
        session.beginAddingAccount()
        let pending = try signingIn()
        try first(session.adopt(pending, as: two.peerId) { _ in })
        XCTAssertTrue(try ready(two.id) === two)
        XCTAssertEqual(try first(session.accounts).map { $0.account.id }, [one.id, two.id])
    }

    func testThreeStandardAccountsCannotStartAnotherSignIn() throws {
        for number: Int64 in 1...3 { try signIn(number) }
        session.beginAddingAccount()
        XCTAssertNil(try first(session.manager.transaction { $0.getCurrentAuth()?.id }))
    }

    func testPremiumOnAnInactiveAccountAllowsExactlyOneExtraAccount() throws {
        try signIn(1, premium: true)
        for number: Int64 in 2...4 { try signIn(number) }
        XCTAssertEqual(try first(session.accounts).count, 4)
        session.beginAddingAccount()
        XCTAssertNil(try first(session.manager.transaction { $0.getCurrentAuth()?.id }))
    }
}
