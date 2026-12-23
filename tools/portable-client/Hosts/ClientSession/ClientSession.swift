import ClientSecurity
import EncryptionProvider
import Foundation
import MTProtoRustEngine
import Postbox
import SwiftSignalKit
import TelegramCore

public struct ClientSessionError: Error, CustomStringConvertible {
    public let description: String

    init(_ description: String) {
        self.description = description
    }
}

public final class ClientSession {
    public enum State {
        case loading
        case signIn(UnauthorizedAccount)
        case ready(Account)
    }

    public struct AccountInfo {
        public let account: Account
        public let user: TelegramUser?
        public let unread: Int

        fileprivate static func observe(_ account: Account) -> Signal<AccountInfo, NoError> {
            let key = PostboxViewKey.unreadCounts(items: [.total(nil)])
            let unread = account.postbox.combinedView(keys: [key]) |> map { view -> Int in
                guard let counts = view.views[key] as? UnreadMessageCountsView, let (_, total) = counts.total() else { return 0 }
                return Int(total.count(for: .filtered, in: .chats, with: .all))
            } |> distinctUntilChanged
            return combineLatest(account.postbox.peerView(id: account.peerId), unread) |> map { view, unread in
                AccountInfo(account: account, user: peerViewMainPeer(view) as? TelegramUser, unread: unread)
            }
        }
    }

    public static let normalAccountLimit = 3
    public var accounts: Signal<[AccountInfo], NoError> { accountInfo.get() }
    public var activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account)]), NoError> { active.get() }
    public typealias Phone = (String, AccountRecordId, Bool)
    public var otherAccountPhoneNumbers: (Phone?, [Phone]) {
        let phones = current.map { ($0.user?.phone ?? "", $0.account.id, $0.account.testingEnvironment) }
        return (phones.first { $0.1 == primary }, phones)
    }

    public let manager: AccountManager<TelegramAccountManagerTypes>
    public let state = Promise<State>(.loading)

    private let root: String
    private let testing: Bool
    private let online: Bool
    private let locked: Signal<Bool, NoError>
    private let parameters: ValueBoxEncryptionParameters
    private let network: NetworkInitializationArguments
    private let methods = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
    private let records = MetaDisposable()
    private let cleanup = MetaDisposable()
    private let opening = MetaDisposable()
    private let observing = MetaDisposable()
    private let accountInfo = Promise<[AccountInfo]>([])
    private let active = Promise<(primary: Account?, accounts: [(AccountRecordId, Account)])>((nil, []))
    private var current: [AccountInfo] = []
    private var primary: AccountRecordId?
    private var authorizing: UnauthorizedAccount?

    public init(vault: ClientVault, testing: Bool, version: String, device: String, online: Bool = true, locked: Signal<Bool, NoError> = .single(false)) throws {
        guard let stored = vault.key else {
            throw ClientSessionError("\(vault.root) is locked with a passcode")
        }
        guard let key = ValueBoxEncryptionParameters.Key(data: stored.key), let salt = ValueBoxEncryptionParameters.Salt(data: stored.salt) else {
            throw ClientSessionError("the storage key in \(vault.root) is damaged")
        }
        let parameters = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: true, key: key, salt: salt)
        self.root = vault.root
        self.testing = testing
        self.online = online
        self.locked = locked
        self.parameters = parameters
        self.network = NetworkInitializationArguments(
            apiId: ClientCredentials.id,
            apiHash: ClientCredentials.hash,
            languagesCategory: "macos",
            appVersion: version,
            voipMaxLayer: 92,
            voipVersions: [],
            appData: .single(nil),
            externalRequestVerificationStream: .single([:]),
            externalRecaptchaRequestVerification: { _, _ in .complete() },
            autolockDeadine: locked |> map { $0 ? 0 : nil },
            encryptionProvider: PortableEncryptionProvider(),
            deviceModelName: device,
            useBetaFeatures: false,
            isICloudEnabled: false,
            networkEngineFactory: RustNetworkEngineFactory()
        )
        initializeAccountManagement()
        self.manager = AccountManager<TelegramAccountManagerTypes>(
            basePath: vault.root + "/accounts-metadata",
            isTemporary: false,
            isReadOnly: false,
            useCaches: true,
            removeDatabaseOnError: true,
            accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { _, _ in vault.challenge }, finishInitialization: {}),
            encryptionParameters: parameters,
            loginKeyCipher: LoginKeyCipher(seal: { ClientSeal.seal($0, key: stored.key) }, open: { ClientSeal.open($0, key: stored.key) }),
            sealsLoginKeys: true
        )
    }

    public var apiId: Int32 {
        return self.network.apiId
    }

    public var apiHash: String {
        return self.network.apiHash
    }

    deinit {
        records.dispose()
        cleanup.dispose()
        opening.dispose()
        observing.dispose()
    }

    private struct Record: Equatable {
        let id: AccountRecordId
        var order: Int32 = 0
        var testing = false

        init?(_ id: AccountRecordId, _ attributes: [TelegramAccountRecordAttribute]) {
            self.id = id
            for attribute in attributes {
                switch attribute {
                case .loggedOut: return nil
                case let .sortOrder(value): order = value.order
                case let .environment(value):
                    if case .test = value.environment { testing = true }
                default: break
                }
            }
        }
    }

    private struct Records: Equatable {
        let accounts: [Record]
        let primary: AccountRecordId?
        let auth: Record?
    }

    private static func available(_ records: [AccountRecord<TelegramAccountRecordAttribute>]) -> [Record] {
        records.compactMap { Record($0.id, $0.attributes) }.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
    }

    public func start() {
        let _ = manager.setLoginKeysSealed(true).start()
        cleanup.set(managedCleanupAccounts(networkArguments: network, accountManager: manager, rootPath: root, auxiliaryMethods: methods, encryptionParameters: parameters).start())
        let snapshots = manager.accountRecords() |> map { view in
            Records(accounts: Self.available(view.records), primary: view.currentRecord?.id,
                    auth: view.currentAuthAccount.flatMap { Record($0.id, $0.attributes) })
        } |> distinctUntilChanged
        records.set((snapshots |> deliverOnMainQueue).start(next: { [weak self] in self?.update($0) }))
    }

    public func beginAddingAccount() {
        guard authorizing == nil, !current.isEmpty else { return }
        let premium = current.contains { $0.user?.isPremium == true }
        guard current.count < Self.normalAccountLimit + (premium ? 1 : 0) else { return }
        beginSignIn(keeping: current.map { $0.account.id })
    }

    private func beginSignIn(keeping ids: [AccountRecordId]) {
        let environment: AccountEnvironment = testing ? .test : .production
        let _ = manager.transaction { transaction -> Void in
            guard transaction.getCurrentAuth() == nil, Self.available(transaction.getRecords()).map(\.id) == ids else { return }
            _ = transaction.createAuth([.environment(AccountEnvironmentAttribute(environment: environment))])
        }.start()
    }

    public func switchToAccount(_ id: AccountRecordId) {
        let _ = manager.transaction { transaction -> Void in
            guard transaction.getCurrent()?.0 != id, Self.available(transaction.getRecords()).contains(where: { $0.id == id }) else { return }
            transaction.setCurrentId(id)
        }.start()
    }

    public func logout(_ id: AccountRecordId) {
        guard current.contains(where: { $0.account.id == id }) else { return }
        let _ = logoutFromAccount(id: id, accountManager: manager, alreadyLoggedOutRemotely: !online).start()
    }

    public func logoutAll() -> Signal<Void, NoError> {
        let marked = manager.transaction { $0.getRecords().map(\.id) } |> mapToSignal { [manager, online] ids in
            combineLatest(ids.map { logoutFromAccount(id: $0, accountManager: manager, alreadyLoggedOutRemotely: !online) }) |> map { _ in }
        }
        guard online else { return marked }
        return marked |> mapToSignal { [manager] in
            manager.accountRecords() |> filter { view in view.records.allSatisfy { Record($0.id, $0.attributes) != nil } } |> map { _ in }
        } |> take(1)
    }

    private func update(_ snapshot: Records) {
        opening.set(nil)
        let retained = current.filter { info in snapshot.accounts.contains { $0.id == info.account.id } }
        if retained.count != current.count {
            let selected = retained.first { $0.account.id == snapshot.primary } ?? retained.first
            let auth = authorizing.flatMap { $0.id == snapshot.auth?.id ? $0 : nil }
            publish(retained.map(\.account), selected: selected?.account, auth: auth)
        }
        let records = snapshot.accounts + (snapshot.auth.map { [$0] } ?? [])
        let requests = records.map { record -> Signal<State, NoError> in
            if let auth = authorizing, auth.id == record.id, record.id == snapshot.auth?.id { return .single(.signIn(auth)) }
            if let known = current.first(where: { $0.account.id == record.id }) { return .single(.ready(known.account)) }
            return open(record)
        }
        opening.set(combineLatest(queue: .mainQueue(), requests).start(next: { [weak self] states in
            self?.observe(states, snapshot)
        }))
    }

    private func observe(_ states: [State], _ snapshot: Records) {
        var accounts: [Account] = []
        var auth: UnauthorizedAccount?
        var completed: AccountRecordId?
        var primary = snapshot.primary
        var stale: [AccountRecordId] = []
        for state in states {
            switch state {
            case let .ready(account):
                let existing = accounts.first { $0.peerId == account.peerId && $0.testingEnvironment == account.testingEnvironment }
                if account.id == snapshot.auth?.id {
                    completed = existing?.id ?? account.id
                } else if let existing {
                    stale.append(account.id)
                    if account.id == primary { primary = existing.id }
                } else {
                    accounts.append(account)
                }
            case let .signIn(account) where account.id == snapshot.auth?.id: auth = account
            case let .signIn(account): stale.append(account.id)
            case .loading: return
            }
        }
        let selected = accounts.first { $0.id == primary } ?? accounts.first
        let target = completed ?? selected?.id
        if !stale.isEmpty || completed != nil || (target != nil && target != snapshot.primary) {
            let _ = manager.transaction { [stale, completed] transaction -> Void in
                guard Self.available(transaction.getRecords()) == snapshot.accounts, transaction.getCurrent()?.0 == snapshot.primary,
                      transaction.getCurrentAuth()?.id == snapshot.auth?.id else { return }
                for id in stale { transaction.updateRecord(id) { _ in nil } }
                if let completed, completed == snapshot.auth?.id {
                    Self.finishSignIn(completed, transaction)
                } else {
                    if let target, target != snapshot.primary { transaction.setCurrentId(target) }
                    if completed != nil { transaction.removeAuth() }
                }
            }.start()
            return
        }
        publish(accounts, selected: selected, auth: auth)
    }

    private func publish(_ accounts: [Account], selected: Account?, auth: UnauthorizedAccount?) {
        let subscriptions = DisposableSet()
        observing.set(subscriptions)
        for account in accounts {
            if !current.contains(where: { $0.account === account }) {
                setupAccount(account)
                if online {
                    account.resetStateManagement()
                    account.shouldBeServiceTaskMaster.set(.single(.always))
                    account.network.shouldKeepConnection.set(.single(true))
                }
            }
            if online {
                let isSelected = account === selected
                account.shouldKeepOnlinePresence.set(locked |> map { isSelected && !$0 })
            }
            let revoked = account.loggedOut |> filter { $0 } |> take(1) |> mapToSignal { [manager, online, id = account.id] _ in
                logoutFromAccount(id: id, accountManager: manager, alreadyLoggedOutRemotely: !online)
            }
            subscriptions.add(revoked.start())
        }
        if online {
            auth?.shouldBeServiceTaskMaster.set(.single(.always))
            for entry in current where !accounts.contains(where: { $0 === entry.account }) {
                entry.account.shouldKeepOnlinePresence.set(.single(false))
                entry.account.shouldBeServiceTaskMaster.set(.single(.never))
                entry.account.network.shouldKeepConnection.set(.single(false))
            }
        }
        active.set(.single((selected, accounts.map { ($0.id, $0) })))
        let info = combineLatest(accounts.map(AccountInfo.observe)) |> deliverOnMainQueue
        subscriptions.add(info.start(next: { [weak self] entries in
            guard let self else { return }
            self.current = entries
            self.accountInfo.set(.single(entries))
            let changed = self.primary != selected?.id || self.authorizing?.id != auth?.id
            self.primary = selected?.id
            self.authorizing = auth
            if let auth {
                if changed { self.state.set(.single(.signIn(auth))) }
            } else if let selected {
                if changed { self.state.set(.single(.ready(selected))) }
            } else {
                self.state.set(.single(.loading))
                self.beginSignIn(keeping: [])
            }
        }))
    }

    private func open(_ record: Record) -> Signal<State, NoError> {
        func whenStorageIsReady(_ media: MediaBox, _ state: State) -> Signal<State, NoError> {
            combineLatest(media.storageBox.totalSize(), media.cacheStorageBox.totalSize()) |> map { _ in state }
        }
        return accountWithId(accountManager: self.manager, networkArguments: self.network, id: record.id, encryptionParameters: self.parameters, supplementary: false, isSupportUser: false, rootPath: self.root, beginWithTestingEnvironment: record.testing, backupData: nil, auxiliaryMethods: methods, encryptsDatabase: true)
        |> mapToSignal { result -> Signal<State, NoError> in
            switch result {
            case .upgrading: return .complete()
            case let .unauthorized(account): return whenStorageIsReady(account.postbox.mediaBox, .signIn(account))
            case let .authorized(account): return whenStorageIsReady(account.postbox.mediaBox, .ready(account))
            }
        }
        |> take(1)
    }

    private static func finishSignIn(_ id: AccountRecordId, _ transaction: AccountManagerModifier<TelegramAccountManagerTypes>) {
        guard let auth = transaction.getCurrentAuth(), auth.id == id else { return }
        let order = Int32(clamping: Int(available(transaction.getRecords()).last?.order ?? 0) + 1)
        transaction.updateRecord(id) { existing in
            existing ?? AccountRecord(id: id, attributes: auth.attributes + [.sortOrder(AccountSortOrderAttribute(order: order))], temporarySessionId: nil)
        }
        transaction.setCurrentId(id)
        transaction.removeAuth()
    }

    public func adopt(_ account: UnauthorizedAccount, as peerId: PeerId, _ fill: @escaping (Transaction) -> Void) -> Signal<Void, NoError> {
        return account.postbox.transaction { transaction -> Void in
            fill(transaction)
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: account.testingEnvironment, masterDatacenterId: account.masterDatacenterId, peerId: peerId, state: nil, invalidatedChannels: []))
        }
        |> mapToSignal { _ in
            self.manager.transaction { Self.finishSignIn(account.id, $0) }
        }
    }

    public func sendCode(account: UnauthorizedAccount, phone: String) -> Signal<UnauthorizedAccount?, AuthorizationCodeRequestError> {
        return sendAuthorizationCode(accountManager: self.manager, account: account, phoneNumber: phone, apiId: self.network.apiId, apiHash: self.network.apiHash, pushNotificationConfiguration: nil, firebaseSecretStream: .single([:]), syncContacts: false, forcedPasswordSetupNotice: { _ in nil })
        |> map { result -> UnauthorizedAccount? in
            if case let .sentCode(account) = result {
                return account
            }
            return nil
        }
    }

    public struct SentCode {
        public let type: String
        public let length: Int
        public let datacenter: Int32
    }

    public func sentCode(account: UnauthorizedAccount) -> Signal<SentCode, NoError> {
        return account.postbox.stateView()
        |> mapToSignal { view -> Signal<SentCode, NoError> in
            guard let state = view.state as? UnauthorizedAccountState, case let .confirmationCodeEntry(_, type, _, _, _, _, _, _) = state.contents else {
                return .complete()
            }
            let length: Int32
            switch type {
            case let .otherSession(value), let .sms(value), let .call(value), let .missedCall(_, value), let .fragment(_, value):
                length = value
            case let .email(_, value, _, _, _, _):
                length = value
            default:
                length = 5
            }
            return .single(SentCode(type: "\(type)", length: Int(length), datacenter: state.masterDatacenterId))
        }
        |> take(1)
    }

    public func signIn(account: UnauthorizedAccount, code: String) -> Signal<AuthorizeWithCodeResult, AuthorizationCodeVerificationError> {
        return authorizeWithCode(accountManager: self.manager, account: account, code: .phoneCode(code), termsOfService: nil, forcedPasswordSetupNotice: { _ in nil })
    }

    public func signUp(account: UnauthorizedAccount, first: String, last: String) -> Signal<Void, SignUpError> {
        return signUpWithName(accountManager: self.manager, account: account, firstName: first, lastName: last, avatarData: nil, avatarVideo: nil, videoStartTimestamp: nil, forcedPasswordSetupNotice: { _ in nil }, simCheckRequiredNotice: { nil })
    }
}

public extension ClientVault {
    var challenge: PostboxAccessChallengeData {
        return self.passcode.map { .secured(id: $0, kind: .alphanumeric) } ?? .none
    }
}
