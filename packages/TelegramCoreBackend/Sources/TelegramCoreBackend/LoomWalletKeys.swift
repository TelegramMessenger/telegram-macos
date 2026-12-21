import Foundation
import PasscodeCore
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import WalletContext

@available(macOS 10.15, *)
public protocol LoomWalletRecovery: LoomProtectedWords {
    var walletContext: WalletContext { get }
    var snapshot: (() -> WalletContext.State)? { get set }
    var prepareRecovery: (([String], PasscodeSession) -> Signal<WalletContext.PreparedRecoveryPhraseImport, WalletContext.WalletError>)? { get set }
    var completeRecovery: ((WalletContext.PreparedRecoveryPhraseImport, PasscodeSession) -> Signal<WalletContext.WalletInfo, WalletContext.WalletError>)? { get set }
    var discardRecovery: ((WalletContext.PreparedRecoveryPhraseImport) -> Void)? { get set }
    var enableBackup: ((String, [String], PasscodeSession) -> Signal<WalletContext.WalletInfo, WalletContext.WalletError>)? { get set }
    var importWallet: (([String], String?, PasscodeSession) -> Signal<WalletContext.WalletInfo, WalletContext.WalletError>)? { get set }
}

@available(macOS 10.15, *)
public protocol LoomWalletKeyAccess: AnyObject {
    var walletContext: WalletContext { get }
    var progressId: Signal<String, NoError> { get }
    var snapshot: (() -> WalletContext.State)? { get set }
    var backupInfo: ((Bool) -> WalletContext.WalletInfo?)? { get set }
    var enable: ((String, PasscodeSession) -> Signal<WalletContext.WalletInfo, WalletContext.WalletError>)? { get set }
    var prepare: ((Bool, PasscodeSession) -> Signal<WalletContext.PreparedBackupDisable, WalletContext.WalletError>)? { get set }
    var refresh: ((WalletContext.PreparedBackupDisable, PasscodeSession) -> Signal<WalletContext.PreparedBackupDisable, WalletContext.WalletError>)? { get set }
    var disable: ((WalletContext.PreparedBackupDisable, String?, PasscodeSession) -> Signal<WalletContext.WalletInfo, WalletContext.WalletError>)? { get set }
    var discard: ((WalletContext.PreparedBackupDisable) -> Void)? { get set }
    var previous: ((String) -> Signal<[String], WalletContext.WalletError>?)? { get set }
    func attach(_ call: LoomCall)
    var backupIdentity: (String, String, Data?, Bool)? { get }
    func abandonBackupAccess()
    func walletChanged(_ notifyChange: Bool)
    func showRecoveryPhrase(_ request: @escaping (String?) -> Signal<[String], WalletContext.WalletError>)
    func enterRecoveryPhrase()
    func backup(_ enable: Bool)
    func answer(_ id: Int, _ accepted: Bool, _ choice: Value)
    func refuse()
    func showPreviousWallet(_ id: String)
    func deleteWallet()
}

@available(macOS 10.15, *)
extension LoomAppDataAccountBackend {
    static func walletPhase(_ phase: WalletContext.Phase) -> String {
        switch phase {
        case .wallet: return "wallet"
        case .creating: return "creating"
        case .restoring: return "restoring"
        case .empty: return "empty"
        case .failed: return "failed"
        }
    }

    func walletKeys(_ call: LoomCall) -> (any LoomWalletKeyAccess)? {
        let host = hooks.hostObject("walletKeys", call) as? any LoomWalletKeyAccess
        host?.attach(call)
        return host
    }

    func previousWallets(_ wallet: WalletContext) -> Signal<[WalletContext.PreviousWallet], NoError> {
        wallet.state |> distinctUntilChanged(isEqual: { $0.phase == $1.phase && $0.walletAddress == $1.walletAddress })
        |> mapToSignal { _ in wallet.previousWallets() |> `catch` { _ in Signal<[WalletContext.PreviousWallet], NoError>.complete() } }
    }

    static func previousRecords(_ accounts: [WalletContext.PreviousWallet]) -> Value {
        .list(accounts.map { ["id": .string($0.id), "address": .string($0.address),
                             "balance": .optionalInt($0.balance), "lastUsedAt": .integer($0.lastUsedAt)] })
    }

    func observeKeys(_ keys: any LoomWalletKeyAccess, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let wallet = keys.walletContext
        var previousPhase = wallet.stateValue.phase
        var known = Set<String>()
        keys.snapshot = { wallet.stateValue }
        keys.backupInfo = { enabling in
            let state = wallet.stateValue
            guard state.activeOperation == nil, case let .wallet(info) = state.phase,
                  enabling ? info.canEnableBackup : info.backupEnabled else { return nil }
            return info
        }
        keys.enable = { wallet.enableBackup(expectedAddress: $0, session: $1) }
        keys.prepare = { wallet.prepareDisableBackup(updateSecretPhrase: $0, session: $1) }
        keys.refresh = { wallet.refreshPreparedBackupDisable($0, session: $1) }
        keys.disable = { wallet.disableBackup($0, password: $1, session: $2) }
        keys.discard = { wallet.discardPreparedBackupDisable($0) }
        keys.previous = { id in
            guard known.contains(id), wallet.stateValue.activeOperation == nil else { return nil }
            return wallet.previousWalletRecoveryPhrase(id: id)
        }
        let previous = Signal<[WalletContext.PreviousWallet], NoError>.single([]) |> then(previousWallets(wallet))
        let state = wallet.state |> deliverOnMainQueue |> map { [weak keys] state in
            if case let .wallet(old) = previousPhase {
                switch state.phase {
                case let .wallet(info) where info.address == old.address && info.publicKey == old.publicKey: break
                default: keys?.abandonBackupAccess()
                }
            }
            previousPhase = state.phase
            if let (address, key, rotation, disabling) = keys?.backupIdentity {
                switch state.phase {
                case .restoring, .creating: break
                case let .wallet(info) where info.address == address && info.publicKey == key:
                    if !info.backupEnabled && !disabling { keys?.walletChanged(false) }
                case let .wallet(info) where info.address == address && rotation?.map({ String(format: "%02x", $0) }).joined() == info.publicKey: break
                default: keys?.walletChanged(true)
                }
            }
            return state
        }
        let updates = combineLatest(queue: .mainQueue(), state, previous, keys.progressId)
        let job = (updates |> map { state, accounts, pending -> Value in
            known = Set(accounts.map(\.id))
            var info: WalletContext.WalletInfo?
            if case let .wallet(value) = state.phase { info = value }
            let phase = Self.walletPhase(state.phase)
            return ["ready": true, "phase": .string(phase), "canSign": .bool(info?.canSign == true),
                    "canExportPhrase": .bool(info?.canExportPhrase == true), "canEnableBackup": .bool(info?.canEnableBackup == true),
                    "backupEnabled": .bool(info?.backupEnabled == true), "previous": Self.previousRecords(accounts), "pending": .string(pending)]
        } |> distinctUntilChanged).start(next: { emit(LoomAppDataUpdate($0)) })
        return { [weak keys] in job.dispose(); keys?.refuse() }
    }

    func keyAction(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard let keys = walletKeys(call) else { return }
        switch requestAction.fields {
        case .showPhrase:
            let wallet = keys.walletContext
            guard case let .wallet(info) = wallet.stateValue.phase, info.canRevealPhrase else { return }
            keys.showRecoveryPhrase { wallet.recoveryPhrase(password: $0) }
        case .enterPhrase: if keys.walletContext.stateValue.activeOperation == nil { keys.enterRecoveryPhrase() }
        case .enableBackup, .disableBackup: keys.backup(requestAction.operation == .enableBackup)
        case .deleteWallet: keys.deleteWallet()
        case .walletAnswer(let inputId, let inputAccepted, let inputChoice): keys.answer(inputId, inputAccepted, inputChoice)
        case .openPrevious(let inputId): keys.showPreviousWallet(inputId)
        default: break
        }
    }
}

extension LoomAppDataAccountBackend {
    func protectedWords(_ call: LoomCall) -> (any LoomProtectedWords)? {
        hooks.hostObject("protectedWords", call) as? any LoomProtectedWords
    }

    func observeWords(_ words: any LoomProtectedWords, _ call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        guard #available(macOS 10.15, *), let input = words as? any LoomWalletRecovery else {
            return words.subscribe(call) { emit(LoomAppDataUpdate($0.value)) }
        }
        let wallet = input.walletContext
        input.snapshot = { wallet.stateValue }
        input.prepareRecovery = { wallet.prepareRecoveryPhraseImport(words: $0, session: $1) }
        input.completeRecovery = { wallet.completeRecoveryPhraseImport($0, session: $1) }
        input.discardRecovery = { _ = wallet.discardRecoveryPhraseImport($0).startStandalone() }
        input.enableBackup = { wallet.enableBackup(expectedAddress: $0, words: $1, session: $2) }
        input.importWallet = { wallet.importWallet(words: $0, password: $1, session: $2) }
        let fields = Signal<Value, NoError> { subscriber in
            ActionDisposable(action: words.subscribe(call) { subscriber.putNext($0.value) })
        }
        let status = wallet.state |> map { state -> Value in
            ["phase": .string(Self.walletPhase(state.phase)), "hasActiveOperation": .bool(state.activeOperation != nil)]
        } |> distinctUntilChanged
        return combineLatest(queue: .mainQueue(), fields, status).start(next: { value, phase in
            guard case let .record(record) = value, case let .record(details) = phase else { return }
            emit(LoomAppDataUpdate(.record(record.merging(details.dictionary))))
        }).dispose
    }
}
