import SwiftSignalKit
import TelegramCore

public extension AccountContextProtocol {
    var sessionDrafts: AccountDrafts? { (sharedContext as? SharedAccountCore)?.openAccounts?.drafts[ObjectIdentifier(account)] }
}

public final class AccountDrafts {
    private var values: [ObjectIdentifier: Any] = [:]
    public init() {}
    public subscript<K: Hashable, V>(_ type: [K: V].Type) -> [K: V] {
        get { values[ObjectIdentifier(type)] as? [K: V] ?? [:] }
        set { values[ObjectIdentifier(type)] = newValue }
    }
}

public final class OpenAccounts {
    fileprivate var drafts: [ObjectIdentifier: AccountDrafts] = [:]
    public typealias State = (primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?)
    public typealias SignInRequest = (account: UnauthorizedAccount, otherAccounts: [(String?, AccountRecordId, Bool)])

    public struct Host {
        let open: (AccountEntry) -> Signal<AccountResult, NoError>, openSignIn: (AccountEntry) -> Signal<AccountResult, NoError>
        let setup: (Account) -> Void, upgrading: (Float, Bool) -> Void
        let cleanup: () -> Signal<Void, NoError>, signsInToTest: Bool, forcesTestSignIn: Bool

        public init(open: @escaping (AccountEntry) -> Signal<AccountResult, NoError>, openSignIn: @escaping (AccountEntry) -> Signal<AccountResult, NoError>, setup: @escaping (Account) -> Void,
                    upgrading: @escaping (Float, Bool) -> Void = { _, _ in }, cleanup: @escaping () -> Signal<Void, NoError>, signsInToTest: Bool, forcesTestSignIn: Bool? = nil) {
            (self.open, self.openSignIn, self.setup, self.upgrading, self.cleanup, self.signsInToTest, self.forcesTestSignIn) = (open, openSignIn, setup, upgrading, cleanup, signsInToTest, forcesTestSignIn ?? signsInToTest)
        }
    }

    enum Opened { case upgrading(Float), ready(AccountRecordId, Account?, Int32) }
    private struct Person: Hashable { let peerId: EnginePeer.Id, isTesting: Bool }

    public private(set) var state: State?
    public var states: Signal<State, NoError> { published.get() }
    public var signIns: Signal<SignInRequest?, NoError> {
        states |> distinctUntilChanged(isEqual: { $0.currentAuth === $1.currentAuth }) |> mapToSignal { state -> Signal<SignInRequest?, NoError> in
            guard let account = state.currentAuth else { return .single(nil) }
            let others = state.accounts.map { id, opened, _ in
                TelegramEngine(account: opened).withStoredData { data in
                    ((data.peer(opened.peerId) as? TelegramUser)?.phone, id, opened.testingEnvironment)
                }
            }
            return combineLatest(others) |> map { (account, $0) }
        } |> deliverOnMainQueue
    }

    public let manager: AccountManager<TelegramAccountManagerTypes>
    private let host: Host, closed: (AccountRecordId) -> Void
    private let published = Promise<State>()
    private let records = MetaDisposable(), opening = MetaDisposable(), cleanup = MetaDisposable(), backups = DisposableDict<AccountRecordId>(), sessions = DisposableDict<AccountRecordId>()
    private var cleansUp = false

    public init(_ manager: AccountManager<TelegramAccountManagerTypes>, host: Host, closed: @escaping (AccountRecordId) -> Void) {
        (self.manager, self.host, self.closed) = (manager, host, closed)
    }

    deinit {
        for disposable in [records, opening, cleanup, backups, sessions] as [Disposable] { disposable.dispose() }
    }

    public func start() {
        records.set((manager.accountRecords() |> map(AccountEntries.init) |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] in self?.open($0) }))
    }

    public func beginSignIn(testing: Bool) {
        _ = manager.transaction { [host] in _ = $0.createAuth([.environment(AccountEnvironmentAttribute(environment: testing || host.forcesTestSignIn ? .test : .production))]) }.start()
    }

    public func select(_ id: AccountRecordId) {
        _ = manager.transaction { $0.switchCurrent(to: id) }.start()
    }

    public func show(_ id: AccountRecordId) {
        guard var state, let account = state.accounts.first(where: { $0.0 == id }) else { return }
        state.primary = account.1
        self.state = state
        published.set(.single(state))
    }

    public func releaseMemory(keepingPrimary: Bool = false) {
        if keepingPrimary && state == nil { return }
        for (_, account, _) in state?.accounts ?? [] {
            let keepDatabase = keepingPrimary && account === state?.primary
            TelegramEngine(account: account).resources.releaseMemory(includingDatabase: !keepDatabase)
        }
        manager.releaseMemory()
    }

    private func open(_ entries: AccountEntries) {
        let added = entries.accounts.filter { entry in state?.accounts.contains { $0.0 == entry.id } != true }.map { [host] entry in
            host.open(entry) |> map { result -> Opened in
                switch result {
                case let .authorized(account):
                    host.setup(account)
                    return .ready(entry.id, account, entry.order)
                case let .upgrading(progress): return .upgrading(progress)
                case .unauthorized: return .ready(entry.id, nil, entry.order)
                }
            }
        }
        var signIn: Signal<UnauthorizedAccount?, NoError> = .single(nil)
        if let auth = entries.auth, auth.id != state?.currentAuth?.id {
            signIn = host.openSignIn(auth) |> map { if case let .unauthorized(account) = $0 { account } else { nil } }
        }
        opening.set(combineLatest(queue: .mainQueue(), combineLatest(queue: .mainQueue(), added), signIn).start(next: { [weak self] added, auth in
            self?.update(entries, added, auth)
        }))
    }

    static func upgrade(of results: [Opened]) -> (progress: Float, running: Bool) {
        var progress: Float = 0, running = false
        for result in results {
            switch result {
            case .ready: progress += 1
            case let .upgrading(value):
                progress += value
                if value > 0 { running = true }
            }
        }
        return (results.isEmpty ? 0 : progress / Float(results.count), running)
    }

    private func update(_ entries: AccountEntries, _ results: [Opened], _ auth: UnauthorizedAccount?) {
        var added: [(AccountRecordId, Account?, Int32)] = []
        for case let .ready(id, account, order) in results { added.append((id, account, order)) }
        guard added.count == results.count else {
            let (progress, running) = Self.upgrade(of: results)
            return host.upgrading(progress, running)
        }

        var state = self.state ?? (nil, [], nil), changed = self.state == nil, people = Set<Person>()
        for (id, candidate, order) in added {
            guard let account = candidate, people.insert(Person(peerId: account.peerId, isTesting: account.testingEnvironment)).inserted else {
                _ = manager.transaction { $0.updateRecord(id) { _ in nil } }.start()
                continue
            }
            state.accounts.removeAll { $0.0 == account.id }
            state.accounts.append((account.id, account, order))
            backups.set(dropBackup(of: account).start(), forKey: account.id)
            #if !SHARE
            sessions.set(logOutWhenEnded(account).start(), forKey: account.id)
            #endif
            account.resetStateManagement()
            changed = true
        }
        let gone = state.accounts.map { $0.0 }.filter { id in !entries.accounts.contains { $0.id == id } }
        if !gone.isEmpty {
            state.accounts.removeAll { gone.contains($0.0) }
            changed = true
        }
        let primary = state.accounts.first { $0.0 == entries.primary }?.1 ?? state.accounts.first?.1
        if primary !== state.primary {
            if let previous = state.primary { TelegramEngine(account: previous).resources.clearCaches() }
            state.primary = primary
            changed = true
        }
        if state.currentAuth?.id != entries.auth?.id {
            if let previous = state.currentAuth { TelegramEngineUnauthorized(account: previous).resources.clearCaches() }
            (state.currentAuth, changed) = (nil, true)
        }
        if let auth { (state.currentAuth, changed) = (auth, true) }
        if changed {
            state.accounts.sort { $0.2 < $1.2 }
            drafts = Dictionary(uniqueKeysWithValues: state.accounts.map { ObjectIdentifier($0.1) }.map { ($0, drafts[$0] ?? AccountDrafts()) })
        }
        self.state = state
        for id in gone {
            backups.set(nil, forKey: id)
            sessions.set(nil, forKey: id)
            closed(id)
        }
        if changed { published.set(.single(state)) }
        if state.primary == nil && state.currentAuth == nil { beginSignIn(testing: host.signsInToTest) }
        if (auth != nil || state.primary != nil) && !cleansUp {
            cleansUp = true
            cleanup.set(host.cleanup().start())
        }
    }

    private func logOutWhenEnded(_ account: Account) -> Signal<Void, NoError> {
        account.loggedOut |> filter { $0 } |> take(1) |> mapToSignal { [manager, id = account.id] _ in
            logoutFromAccount(id: id, accountManager: manager, alreadyLoggedOutRemotely: false)
        }
    }

    private func dropBackup(of account: Account) -> Signal<Void, NoError> {
        TelegramEngine(account: account).sealedAccountBackupData() |> mapToSignal { [manager, id = account.id] _ in
            manager.transaction { transaction in
                transaction.updateRecord(id) { record in
                    guard let record else { return nil }
                    let attributes = record.attributes.filter { if case .backupData = $0 { false } else { true } }
                    return AccountRecord(id: record.id, attributes: attributes, temporarySessionId: record.temporarySessionId)
                }
            }
        }
    }
}
