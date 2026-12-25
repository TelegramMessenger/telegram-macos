import CallsUI
import Foundation
import HiddenChats
import Postbox
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore

public final class IncomingCalls: Disposable {
    private let shared: AppShared & SharedAccountContextProtocol
    private let isUpdating: (Account) -> Signal<Bool, NoError>
    private let accounts = MetaDisposable()
    private var ringing: [AccountRecordId: Disposable] = [:]
    private var presentingId: CallSessionInternalId?

    public init(_ shared: AppShared & SharedAccountContextProtocol, isUpdating: @escaping (Account) -> Signal<Bool, NoError> = { $0.stateManager.isUpdating }) {
        (self.shared, self.isUpdating) = (shared, isUpdating)
        accounts.set((shared.activeAccounts |> deliverOnMainQueue).start(next: { [weak self] in self?.follow($0.accounts.map { $0.1 }) }))
    }

    deinit { dispose() }

    public func dispose() {
        accounts.dispose()
        for disposable in ringing.values { disposable.dispose() }
    }

    private func follow(_ accounts: [Account]) {
        let activeIds = Set(accounts.map { $0.id })
        for (id, disposable) in ringing where !activeIds.contains(id) {
            disposable.dispose()
            ringing.removeValue(forKey: id)
            HiddenChatsContext.remove(accountId: id)
        }
        let accountManager = shared.accountManager
        for account in accounts where ringing[account.id] == nil {
            let hiddenChats = HiddenChatsContext.context(for: account), engine = TelegramEngine(account: account)
            let blocked = engine.accountData.simBindState() |> map { $0?.restricted == true } |> distinctUntilChanged
            let calls = combineLatest(isUpdating(account), account.callSessionManager.ringingStates(), blocked) |> mapToSignal { loading, states, blocked -> Signal<(CallSessionRingingState, PCallSession.InitialData, Bool, Bool), NoError> in
                guard !loading, !blocked, let state = states.first else { return .complete() }
                let accepted: Signal<Bool, NoError> = state.conferenceSource != nil ? currentSessionAcceptsIncomingCalls(engine) : .single(true)
                return combineLatest(getPrivateCallSessionData(account, accountManager: accountManager, peerId: state.peerId), hiddenChats.currentWhenLoaded, accepted)
                    |> map { data, visibility, accepted in (state, data, visibility.allowsActivity(from: state.peerId), accepted) }
            }
            ringing[account.id] = (calls |> deliverOnMainQueue).start(next: { [weak self] in self?.ring(account, $0, $1, isAllowed: $2, isAccepted: $3) })
        }
    }

    private func ring(_ account: Account, _ state: CallSessionRingingState, _ data: PCallSession.InitialData, isAllowed: Bool, isAccepted: Bool) {
        let drop = { (reason: DropCallReason) in account.callSessionManager.drop(internalId: state.id, reason: reason, debugLog: .single(nil)) }
        switch incomingRingingAction(state.id, hasActiveCall: shared.hasActiveCall, activeCallId: shared.getCrossAccountCallSession()?.internalId, activeConferenceSourceId: shared.getCrossAccountGroupCall()?.call.conferenceSource,
                                      presentingId: presentingId, acceptedOnThisDevice: isAccepted) {
        case .dropAsMissed: drop(.missed)
        case .ignore: break
        case .present:
            guard isAllowed else { return drop(.busy) }
            guard state.peerId != account.peerId else { return }
            presentingId = state.id
            showCallWindow(PCallSession(sharedContext: shared, account: account, isOutgoing: false, incomingConferenceSource: state.conferenceSource, incomingParticipants: state.otherParticipants, peerId: state.peerId, id: state.id,
                                        initialState: nil, startWithVideo: state.isVideo, isVideoPossible: state.isVideoPossible, data: data))
            DispatchQueue.main.async { [weak self] in self?.presentingId = nil }
        }
    }
}
