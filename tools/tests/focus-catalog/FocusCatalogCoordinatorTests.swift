import Foundation
import SwiftSignalKit

struct AccountRecordId {
    let int64: Int64
}

final class Account {
    let id: AccountRecordId
    let snapshots = Promise<FocusFilterCatalog>()
    var peerId: (id: AccountRecordId, namespace: Int32) { (id, 0) }

    init(_ id: Int64) { self.id = AccountRecordId(int64: id) }
}

extension AccountRecordId {
    func _internalGetInt64Value() -> Int64 { int64 }
}

struct AccountWithInfo {
    let account: Account
    let peer: String
}

func focusCatalogTitle(_ peer: String) -> String { peer }

final class SharedAccountContext {
    typealias Active = (primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: String?)
    typealias Infos = (primary: AccountRecordId?, accounts: [AccountWithInfo])
    private let membership = Promise<Active>()
    private let accountInfos = Promise<Infos>()
    var activeAccounts: Signal<Active, NoError> { membership.get() }
    var activeAccountsWithInfo: Signal<Infos, NoError> { accountInfos.get() }

    func set(active: [Account], info: [Account]) {
        membership.set(.single((active.first, active.map { ($0.id, $0, 0) }, nil)))
        accountInfos.set(.single((active.first?.id, info.map { AccountWithInfo(account: $0, peer: "Account " + String($0.id.int64)) })))
    }
}

final class FocusAccountCatalogContext {
    let account: Account
    var title: String
    var catalog: FocusFilterCatalog?
    private let disposable = MetaDisposable()

    init(account: Account, title: String, queue: Queue, updated: @escaping () -> Void) {
        self.account = account
        self.title = title
        disposable.set((account.snapshots.get() |> deliverOn(queue)).start(next: { [weak self] snapshot in
            self?.catalog = snapshot
            updated()
        }))
    }

    deinit { disposable.dispose() }
}

private enum Failure: Error {
    case unavailable
}

private final class Repository: FocusFilterRepository {
    private let saved: Atomic<FocusFilterPolicy>
    private let values: ValuePromise<FocusFilterPolicy>
    let failNextWrite = Atomic(value: false)
    let failures = Atomic(value: 0)

    init(catalog: FocusFilterCatalog) {
        let policy = FocusFilterPolicy(catalog: catalog)
        saved = Atomic(value: policy)
        values = ValuePromise(policy)
    }

    var policy: FocusFilterPolicy { saved.with { $0 } }
    func reload() {}
    func updateConfiguration(_ configuration: FocusFilterConfiguration) throws {}

    func updateCatalog(_ catalog: FocusFilterCatalog) throws {
        if failNextWrite.swap(false) {
            _ = failures.modify { $0 + 1 }
            throw Failure.unavailable
        }
        let policy = FocusFilterPolicy(catalog: catalog)
        _ = saved.swap(policy)
        values.set(policy)
    }

    func observe(_ observer: @escaping (FocusFilterPolicy) -> Void) -> any FocusFilterObservation {
        let disposable = values.get().start(next: observer)
        return FocusFilterObservationToken { disposable.dispose() }
    }
}

@main
enum FocusCatalogCoordinatorTests {
    static func wait(_ message: String, until condition: () -> Bool) {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        while !condition() {
            precondition(ProcessInfo.processInfo.systemUptime < deadline, message)
            Thread.sleep(forTimeInterval: 0.01)
        }
    }

    static func snapshot(_ id: Int64, _ title: String) -> FocusFilterCatalog {
        FocusFilterCatalog(
            chats: [.init(id: .init(accountId: id, peerId: 5), title: title)],
            folders: [.init(id: .init(accountId: id, folderId: 7), title: title, peerIds: [5])]
        )
    }

    static func main() {
        let ids: [Int64] = [1, 2, 3]
        let previous = ids.map { snapshot($0, "Prior") }
        let repository = Repository(catalog: FocusFilterCatalog(
            accounts: ids.map { .init(id: $0, title: "Account " + String($0)) },
            chats: previous.flatMap(\.chats),
            folders: previous.flatMap(\.folders)
        ))
        let unavailable = Atomic(value: true)
        let published = Atomic<Set<Int64>?>(value: nil)
        let shared = SharedAccountContext()
        let coordinator = FocusFilterCoordinator(sharedContext: shared, makeRepository: {
            if unavailable.swap(false) { throw Failure.unavailable }
            return repository
        }, catalogPublished: { _ = published.swap($0) })
        precondition(coordinator.policy.isNotificationFilteringUnavailable)
        let observed = Atomic(value: true)
        let observation = coordinator.observe { _ = observed.swap($0.isNotificationFilteringUnavailable) }

        let first = Account(1), second = Account(2)
        shared.set(active: [first, second], info: [first])
        first.snapshots.set(.single(snapshot(1, "First")))
        wait("Reconnect, preserve pending membership, and remove logged-out account") {
            !observed.with { $0 } && published.with { $0 } == [] && repository.policy.catalog.accounts.map(\.id) == [1, 2]
        }
        let retained = repository.policy.catalog
        precondition(retained.accounts.map(\.id) == [1, 2])
        precondition(retained.chats.map(\.id.accountId) == [1, 2])
        precondition(retained.folders.map(\.id.accountId) == [1, 2] && retained.folders[1].peerIds == [5])
        wait("Ready account can update while the second is still loading") {
            repository.policy.catalog.chats.first?.title == "First"
        }

        _ = repository.failNextWrite.swap(true)
        shared.set(active: [first, second], info: [first, second])
        second.snapshots.set(.single(FocusFilterCatalog()))
        wait("Write failure withdraws picker access") { repository.failures.with { $0 } == 1 && published.with { $0 } == [] }
        first.snapshots.set(.single(snapshot(1, "Latest")))
        wait("Automatic retry of the current snapshots") {
            let catalog = repository.policy.catalog
            return published.with { $0 } == [1, 2] && catalog.chats == snapshot(1, "Latest").chats && catalog.folders == snapshot(1, "Latest").folders
        }
        precondition(repository.policy.catalog.accounts.map(\.id) == [1, 2])

        let unknown = Account(4)
        shared.set(active: [first, unknown], info: [first])
        first.snapshots.set(.single(snapshot(1, "While new account loads")))
        wait("Hide unknown and logged-out accounts while publishing the ready account") {
            let catalog = repository.policy.catalog
            return published.with { $0 } == [] && catalog.accounts.map(\.id) == [1]
                && catalog.chats == snapshot(1, "While new account loads").chats
                && catalog.folders == snapshot(1, "While new account loads").folders
        }

        _ = repository.failNextWrite.swap(true)
        first.snapshots.set(.single(snapshot(1, "Before logout")))
        wait("Write failure before logout") { repository.failures.with { $0 } == 2 }
        shared.set(active: [], info: [])
        wait("Logout while retry pending") { published.with { $0 } == [] && repository.policy.catalog == FocusFilterCatalog() }

        observation.invalidate()
        withExtendedLifetime(coordinator) {}
        print("PASS repository recovery, account readiness, revocation, empty snapshots and latest-state write retries")
    }
}
