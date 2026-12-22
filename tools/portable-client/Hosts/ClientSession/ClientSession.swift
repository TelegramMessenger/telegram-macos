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

    public let manager: AccountManager<TelegramAccountManagerTypes>
    public let state = Promise<State>(.loading)

    private let root: String
    private let testing: Bool
    private let online: Bool
    private let parameters: ValueBoxEncryptionParameters
    private let network: NetworkInitializationArguments
    private let records = MetaDisposable()

    public init(root: String, testing: Bool, version: String, device: String, online: Bool = true) throws {
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        guard let parameters = try ClientStorageKey.load(root: root).parameters else {
            throw ClientSessionError("the storage key in \(root) is damaged")
        }
        self.root = root
        self.testing = testing
        self.online = online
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
            autolockDeadine: .single(nil),
            encryptionProvider: PortableEncryptionProvider(),
            deviceModelName: device,
            useBetaFeatures: false,
            isICloudEnabled: false,
            networkEngineFactory: RustNetworkEngineFactory()
        )
        initializeAccountManagement()
        self.manager = AccountManager<TelegramAccountManagerTypes>(
            basePath: root + "/accounts-metadata",
            isTemporary: false,
            isReadOnly: false,
            useCaches: true,
            removeDatabaseOnError: true,
            accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { value, _ in value }, finishInitialization: {}),
            encryptionParameters: parameters
        )
    }

    public var apiId: Int32 {
        return self.network.apiId
    }

    public var apiHash: String {
        return self.network.apiHash
    }

    deinit {
        self.records.dispose()
    }

    public func start() {
        struct Current: Equatable {
            let id: AccountRecordId?
            let authorizing: Bool
        }
        let current = self.manager.accountRecords()
        |> map { view -> Current in
            if let auth = view.currentAuthAccount {
                return Current(id: auth.id, authorizing: true)
            }
            return Current(id: view.currentRecord?.id, authorizing: false)
        }
        |> distinctUntilChanged
        self.records.set((current |> deliverOnMainQueue).start(next: { [weak self] current in
            guard let self else {
                return
            }
            guard let id = current.id else {
                self.beginSignIn()
                return
            }
            self.state.set(self.open(id))
        }))
    }

    private func beginSignIn() {
        let environment: AccountEnvironment = self.testing ? .test : .production
        let _ = self.manager.transaction { transaction -> Void in
            let _ = transaction.createAuth([.environment(AccountEnvironmentAttribute(environment: environment))])
        }.start()
    }

    private func open(_ id: AccountRecordId) -> Signal<State, NoError> {
        let methods = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        return accountWithId(accountManager: self.manager, networkArguments: self.network, id: id, encryptionParameters: self.parameters, supplementary: false, isSupportUser: false, rootPath: self.root, beginWithTestingEnvironment: self.testing, backupData: nil, auxiliaryMethods: methods, encryptsDatabase: true)
        |> deliverOnMainQueue
        |> map { result -> State in
            switch result {
            case .upgrading:
                return .loading
            case let .unauthorized(account):
                guard self.online else {
                    return .signIn(account)
                }
                account.shouldBeServiceTaskMaster.set(.single(.always))
                return .signIn(account)
            case let .authorized(account):
                setupAccount(account)
                guard self.online else {
                    return .ready(account)
                }
                account.resetStateManagement()
                account.shouldBeServiceTaskMaster.set(.single(.always))
                account.shouldKeepOnlinePresence.set(.single(true))
                account.network.shouldKeepConnection.set(.single(true))
                return .ready(account)
            }
        }
    }

    public func adopt(_ account: UnauthorizedAccount, as peerId: PeerId, _ fill: @escaping (Transaction) -> Void) -> Signal<Void, NoError> {
        return account.postbox.transaction { transaction -> Void in
            fill(transaction)
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: account.testingEnvironment, masterDatacenterId: account.masterDatacenterId, peerId: peerId, state: nil, invalidatedChannels: []))
        }
        |> mapToSignal { _ in
            return self.manager.transaction { transaction -> Void in
                transaction.updateRecord(account.id, { _ in
                    return AccountRecord(id: account.id, attributes: [.environment(AccountEnvironmentAttribute(environment: account.testingEnvironment ? .test : .production)), .sortOrder(AccountSortOrderAttribute(order: 1))], temporarySessionId: nil)
                })
                transaction.setCurrentId(account.id)
                transaction.removeAuth()
            }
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
