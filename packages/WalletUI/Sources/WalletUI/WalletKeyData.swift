import Foundation
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramEngineBackend
import WalletContext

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

    func previousWallets(_ wallet: WalletContext) -> Signal<[WalletContext.PreviousWallet], NoError> {
        wallet.state |> distinctUntilChanged(isEqual: { $0.phase == $1.phase && $0.walletAddress == $1.walletAddress })
        |> mapToSignal { _ in wallet.previousWallets() |> `catch` { _ in Signal<[WalletContext.PreviousWallet], NoError>.complete() } }
    }

    static func previousRecords(_ accounts: [WalletContext.PreviousWallet]) -> Value {
        .list(accounts.map { ["id": .string($0.id), "address": .string($0.address),
                             "balance": .optionalInt($0.balance), "lastUsedAt": .integer($0.lastUsedAt)] })
    }

    func observeKeys(_ keys: WalletKeyAccess, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let wallet = keys.walletContext
        let previous = Signal<[WalletContext.PreviousWallet], NoError>.single([]) |> then(previousWallets(wallet))
        let state = wallet.state |> deliverOnMainQueue |> map { [weak keys] state in
            keys?.receive(state)
            return state
        }
        let updates = combineLatest(queue: .mainQueue(), state, previous, keys.progressId)
        let job = (updates |> map { [weak keys] state, accounts, pending -> Value in
            keys?.previousWallets = Set(accounts.map(\.id))
            let info = state.phase.walletInfo
            return ["ready": true, "phase": .string(Self.walletPhase(state.phase)), "canSign": .bool(info?.canSign == true),
                    "canExportPhrase": .bool(info?.canExportPhrase == true), "canEnableBackup": .bool(info?.canEnableBackup == true),
                    "backupEnabled": .bool(info?.backupEnabled == true), "previous": Self.previousRecords(accounts), "pending": .string(pending)]
        } |> distinctUntilChanged).start(next: { emit(LoomAppDataUpdate($0)) })
        return { [weak keys] in job.dispose(); keys?.questions.refuse() }
    }

    func observeWords(_ input: WalletPhraseInput, _ call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let fields = Signal<Value, NoError> { subscriber in
            ActionDisposable(action: input.subscribe(call, subscriber.putNext))
        }
        let status = input.walletContext.state |> map { state -> Value in
            ["phase": .string(Self.walletPhase(state.phase)), "hasActiveOperation": .bool(state.activeOperation != nil)]
        } |> distinctUntilChanged
        return combineLatest(queue: .mainQueue(), fields, status).start(next: { value, phase in
            guard case let .record(record) = value, case let .record(details) = phase else { return }
            emit(LoomAppDataUpdate(.record(record.merging(details.dictionary))))
        }).dispose
    }
}
