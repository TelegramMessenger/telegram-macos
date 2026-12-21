import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import HiddenChats
import CallsUI
import TelegramCallsCore
import PlatformServices

final class SharedWakeupManager {
    private var accounts: [(Account, Bool)] = []
    private let subscriptions = DisposableSet()
    private let sharedContext: SharedAccountContext
    
    private var ringingStatesDisposables: [AccountRecordId: Disposable] = [:]
    private var presentingIncomingCallId: CallSessionInternalId?
    private var inForeground: Bool = false

    private var systemSleeping = false
    private var screensSleeping = false

    var isSleeping: Bool {
        systemSleeping || screensSleeping
    }

    var onSleepValueUpdated:((Bool)->Void)?
    private var workspaceObservations: [PlatformObservation] = []
    
    init(sharedContext: SharedAccountContext, inForeground: Signal<Bool, NoError>) {
        self.sharedContext = sharedContext

        let workspace = Platform.current.workspace
        self.workspaceObservations = [
            workspace.observe(.willSleep) { [weak self] in self?.setSleeping(true, system: true) },
            workspace.observe(.didWake) { [weak self] in self?.setSleeping(false, system: true) },
            workspace.observe(.screensDidWake) { [weak self] in self?.setSleeping(false, system: false) },
            workspace.observe(.screensDidSleep) { [weak self] in self?.setSleeping(true, system: false) },
        ]

        subscriptions.add((inForeground |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.inForeground = value
            self?.updateAccounts()
        }))

        let active = sharedContext.activeAccounts |> mapToSignal { state -> Signal<[(Account, Bool)], NoError> in
            combineLatest(state.accounts.map { _, account, _ in
                let primary = state.primary?.id == account.id
                return account.importantTasksRunning |> map { _ in (account, primary) }
            })
        }
        subscriptions.add((active |> deliverOnMainQueue).start(next: { [weak self] accounts in
            guard let self else { return }
            self.accounts = accounts
            self.updateRingingStates(accounts.map { $0.0 })
            self.updateAccounts()
        }))
    }

    deinit {
        subscriptions.dispose()
        for disposable in ringingStatesDisposables.values { disposable.dispose() }
    }

    private func setSleeping(_ value: Bool, system: Bool) {
        let previous = isSleeping
        if system {
            systemSleeping = value
        } else {
            screensSleeping = value
        }
        guard previous != isSleeping else { return }
        onSleepValueUpdated?(isSleeping)
        updateAccounts()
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
                let conferenceSourceId = (self.sharedContext.getCrossAccountGroupCall()?.call as? PresentationGroupCallImpl)?.conferenceSource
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

    private func updateAccounts() {
        for (account, primary) in accounts {
            account.shouldBeServiceTaskMaster.set(.single(isSleeping ? .never : .always))
            account.shouldExplicitelyKeepWorkerConnections.set(.single(false))
            
            let based = appDelegate?.supportAccountContextValue?.find(account.id)
            
            let foreground = !isSleeping && (primary || based != nil) && inForeground
            account.applicationInForeground.set(.single(foreground))
            account.shouldKeepOnlinePresence.set(.single(foreground))
            account.shouldKeepBackgroundDownloadConnections.set(.single(false))

        }
    }

}
