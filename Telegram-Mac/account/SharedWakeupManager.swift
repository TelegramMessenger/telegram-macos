import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import HiddenChats
import CallsUI
import TelegramCallsCore
import TelegramContext

final class SharedWakeupManager {
    let presence: AccountPresence
    private let sharedContext: SharedAccountContext
    private let accounts = MetaDisposable()

    private var ringingStatesDisposables: [AccountRecordId: Disposable] = [:]
    private var presentingIncomingCallId: CallSessionInternalId?

    init(sharedContext: SharedAccountContext, isLocked: @escaping () -> Bool) {
        self.sharedContext = sharedContext
        presence = AccountPresence(sharedContext.openAccounts, isLocked: isLocked, isSupport: { appDelegate?.supportAccountContextValue?.find($0) != nil })
        accounts.set((sharedContext.activeAccounts |> deliverOnMainQueue).start(next: { [weak self] in self?.updateRingingStates($0.accounts.map { $0.1 }) }))
    }

    deinit {
        accounts.dispose()
        for disposable in ringingStatesDisposables.values { disposable.dispose() }
    }

    private func updateRingingStates(_ accounts: [Account]) {
        
        let activeIds = Set(accounts.map { $0.id })
        for (id, disposable) in self.ringingStatesDisposables where !activeIds.contains(id) {
            disposable.dispose()
            self.ringingStatesDisposables.removeValue(forKey: id)
            HiddenChatsContext.remove(accountId: id)
        }
        let accountManager = sharedContext.accountManager
        for account in accounts where ringingStatesDisposables[account.id] == nil {
            let hiddenChats = HiddenChatsContext.context(for: account)
            let engine = TelegramEngine(account: account)
            let blocked = engine.accountData.simBindState() |> map { $0?.restricted == true } |> distinctUntilChanged
            let combine = combineLatest(account.stateManager.isUpdating, account.callSessionManager.ringingStates(), blocked)
            |> mapToSignal { loading, states, blocked -> Signal<(CallSessionRingingState, PCallSession.InitialData, Bool, Bool), NoError> in
                guard !loading, !blocked, let state = states.first else { return .complete() }
                let acceptedOnThisDevice: Signal<Bool, NoError> = state.conferenceSource != nil ? currentSessionAcceptsIncomingCalls(engine) : .single(true)
                return combineLatest(getPrivateCallSessionData(account, accountManager: accountManager, peerId: state.peerId), hiddenChats.currentWhenLoaded, acceptedOnThisDevice)
                |> map { data, visibility, accepted in (state, data, visibility.allowsActivity(from: state.peerId), accepted) }
            }
            |> deliverOnMainQueue
            ringingStatesDisposables[account.id] = combine.start(next: { [weak self] state, initialData, allowedByHiddenChats, acceptedOnThisDevice in
                guard let self else { return }
                let conferenceSourceId = self.sharedContext.getCrossAccountGroupCall()?.call.conferenceSource
                switch incomingRingingAction(state.id, hasActiveCall: self.sharedContext.hasActiveCall, activeCallId: self.sharedContext.getCrossAccountCallSession()?.internalId, activeConferenceSourceId: conferenceSourceId, presentingId: self.presentingIncomingCallId, acceptedOnThisDevice: acceptedOnThisDevice) {
                case .dropAsMissed:
                    account.callSessionManager.drop(internalId: state.id, reason: .missed, debugLog: .single(nil))
                case .ignore:
                    break
                case .present:
                    if !allowedByHiddenChats {
                        account.callSessionManager.drop(internalId: state.id, reason: .busy, debugLog: .single(nil))
                        return
                    }

                    #if DEBUG
                    let fake = TelegramUser(id: PeerId(1), accessHash: nil, firstName: L.appearanceSettings.chatPreviewUserName1, lastName: "", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)

                    let otherParticipants = [EnginePeer(fake)]
                    #else
                    let otherParticipants = state.otherParticipants
                    #endif

                    if state.peerId != account.peerId {
                        self.presentingIncomingCallId = state.id
                        showCallWindow(PCallSession(sharedContext: self.sharedContext, account: account, isOutgoing: false, incomingConferenceSource: state.conferenceSource, incomingParticipants: otherParticipants, peerId: state.peerId, id: state.id, initialState: nil, startWithVideo: state.isVideo, isVideoPossible: state.isVideoPossible, data: initialData))
                        DispatchQueue.main.async { [weak self] in
                            self?.presentingIncomingCallId = nil
                        }
                    }
                }
            })
        }
    }
}
