import ImageDecodeXPC
import Cocoa
import AppAnalytics
import TelegramCore
import CurrencyFormat
import SwiftSignalKit
import Postbox
import HostedRows
import TGUIKit
import InputView
import AlertsUI
import LockdownMode
import AvatarEditorUI
import CallsUI
import ChannelAdminUI
import ChatHistoryModel
import ChatUI
import CommunityUI
import FilePanels
import InAppSettings
import InputDataUI
import LocalAnimations
import Localization
import LoomCore
import LoomUI
import PremiumUI
import ReportUI
import SelectPeersUI
import ShareUI
import StarsUI
import TelegramContext
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import WebAppUI
import ChatModeTypes
import InlineStickerLayer

struct UserInfoEditingState: Equatable {
    let editingFirstName: String?
    let editingLastName: String?
    let editingNotes: CachedUserData.Note?

    init(editingFirstName:String? = nil, editingLastName:String? = nil, editingNotes:CachedUserData.Note? = nil) {
        self.editingFirstName = editingFirstName
        self.editingLastName = editingLastName
        self.editingNotes = editingNotes
    }
    
    func withUpdatedEditingFirstNameText(_ editingFirstName: String?) -> UserInfoEditingState {
        return UserInfoEditingState(editingFirstName: editingFirstName, editingLastName: self.editingLastName, editingNotes: self.editingNotes)
    }
    func withUpdatedEditingLastNameText(_ editingLastName: String?) -> UserInfoEditingState {
        return UserInfoEditingState(editingFirstName: self.editingFirstName, editingLastName: editingLastName, editingNotes: self.editingNotes)
    }
    func withUpdatedEditingNotesText(_ editingNotes: CachedUserData.Note?) -> UserInfoEditingState {
        return UserInfoEditingState(editingFirstName: self.editingFirstName, editingLastName: self.editingLastName, editingNotes: editingNotes)
    }
    
}



final class UserInfoState : PeerInfoState {
    let editingState: UserInfoEditingState?
    let savingData: Bool
    let updatingPhotoState:PeerInfoUpdatingPhotoState?
    let suggestingPhotoState:PeerInfoUpdatingPhotoState?
    let businessHoursRevealed: Bool
    let businessHoursDisplayMyTimezone: Bool
    let agentState: AgentConnectionsState?
    let showsBotInfo: Bool
    let secretKey: SecretChatKeyIdenticon?
    init(editingState: UserInfoEditingState?, savingData: Bool, updatingPhotoState:PeerInfoUpdatingPhotoState?, suggestingPhotoState:PeerInfoUpdatingPhotoState?, businessHoursRevealed: Bool, businessHoursDisplayMyTimezone: Bool, agentState: AgentConnectionsState? = nil, showsBotInfo: Bool = LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .allow, secretKey: SecretChatKeyIdenticon? = nil) {
        self.editingState = editingState
        self.savingData = savingData
        self.updatingPhotoState = updatingPhotoState
        self.suggestingPhotoState = suggestingPhotoState
        self.businessHoursRevealed = businessHoursRevealed
        self.businessHoursDisplayMyTimezone = businessHoursDisplayMyTimezone
        self.agentState = agentState
        self.showsBotInfo = showsBotInfo
        self.secretKey = secretKey
    }
    
    override init() {
        self.editingState = nil
        self.savingData = false
        self.updatingPhotoState = nil
        self.suggestingPhotoState = nil
        self.businessHoursRevealed = false
        self.businessHoursDisplayMyTimezone = true
        self.agentState = nil
        self.showsBotInfo = LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .allow
        self.secretKey = nil
    }
    
    func isEqual(to: PeerInfoState) -> Bool {
        if let to = to as? UserInfoState {
            return self == to
        }
        return false
    }
    
    static func ==(lhs: UserInfoState, rhs: UserInfoState) -> Bool {
        if lhs.agentState != rhs.agentState {
            return false
        }
        if lhs.editingState != rhs.editingState {
            return false
        }
        if lhs.savingData != rhs.savingData {
            return false
        }
        if lhs.updatingPhotoState != rhs.updatingPhotoState {
            return false
        }
        if lhs.suggestingPhotoState != rhs.suggestingPhotoState {
            return false
        }
        if lhs.businessHoursRevealed != rhs.businessHoursRevealed {
            return false
        }
        if lhs.businessHoursDisplayMyTimezone != rhs.businessHoursDisplayMyTimezone {
            return false
        }
        if lhs.showsBotInfo != rhs.showsBotInfo {
            return false
        }
        if lhs.secretKey != rhs.secretKey {
            return false
        }
        return true
    }
    
    func withUpdatedSavingData(_ savingData: Bool) -> UserInfoState {
        return UserInfoState(editingState: self.editingState, savingData: savingData, updatingPhotoState: self.updatingPhotoState, suggestingPhotoState: self.suggestingPhotoState, businessHoursRevealed: self.businessHoursRevealed, businessHoursDisplayMyTimezone: self.businessHoursDisplayMyTimezone, agentState: self.agentState, showsBotInfo: self.showsBotInfo, secretKey: self.secretKey)
    }

    func withUpdatedAgentState(_ agentState: AgentConnectionsState) -> UserInfoState {
        return UserInfoState(editingState: self.editingState, savingData: self.savingData, updatingPhotoState: self.updatingPhotoState, suggestingPhotoState: self.suggestingPhotoState, businessHoursRevealed: self.businessHoursRevealed, businessHoursDisplayMyTimezone: self.businessHoursDisplayMyTimezone, agentState: agentState == .unavailable ? nil : agentState, showsBotInfo: self.showsBotInfo, secretKey: self.secretKey)
    }
    
    func withUpdatedEditingState(_ editingState: UserInfoEditingState?) -> UserInfoState {
        return UserInfoState(editingState: editingState, savingData: self.savingData, updatingPhotoState: self.updatingPhotoState, suggestingPhotoState: self.suggestingPhotoState, businessHoursRevealed: self.businessHoursRevealed, businessHoursDisplayMyTimezone: self.businessHoursDisplayMyTimezone, agentState: self.agentState, showsBotInfo: self.showsBotInfo, secretKey: self.secretKey)
    }
    
    func withUpdatedUpdatingPhotoState(_ f: (PeerInfoUpdatingPhotoState?) -> PeerInfoUpdatingPhotoState?) -> UserInfoState {
        return UserInfoState(editingState: self.editingState, savingData: self.savingData, updatingPhotoState: f(self.updatingPhotoState), suggestingPhotoState: self.suggestingPhotoState, businessHoursRevealed: self.businessHoursRevealed, businessHoursDisplayMyTimezone: self.businessHoursDisplayMyTimezone, agentState: self.agentState, showsBotInfo: self.showsBotInfo, secretKey: self.secretKey)
    }
    func withoutUpdatingPhotoState() -> UserInfoState {
        return UserInfoState(editingState: self.editingState, savingData: self.savingData, updatingPhotoState: nil, suggestingPhotoState: self.suggestingPhotoState, businessHoursRevealed: self.businessHoursRevealed, businessHoursDisplayMyTimezone: self.businessHoursDisplayMyTimezone, agentState: self.agentState, showsBotInfo: self.showsBotInfo, secretKey: self.secretKey)
    }
    
    func withUpdatedSuggestingPhotoState(_ f: (PeerInfoUpdatingPhotoState?) -> PeerInfoUpdatingPhotoState?) -> UserInfoState {
        return UserInfoState(editingState: self.editingState, savingData: self.savingData, updatingPhotoState: self.updatingPhotoState, suggestingPhotoState: f(self.updatingPhotoState), businessHoursRevealed: self.businessHoursRevealed, businessHoursDisplayMyTimezone: self.businessHoursDisplayMyTimezone, agentState: self.agentState, showsBotInfo: self.showsBotInfo, secretKey: self.secretKey)
    }
    func withoutSuggestingPhotoState() -> UserInfoState {
        return UserInfoState(editingState: self.editingState, savingData: self.savingData, updatingPhotoState: self.updatingPhotoState, suggestingPhotoState: nil, businessHoursRevealed: self.businessHoursRevealed, businessHoursDisplayMyTimezone: self.businessHoursDisplayMyTimezone, agentState: self.agentState, showsBotInfo: self.showsBotInfo, secretKey: self.secretKey)
    }
    func withBusinessHoursRevealed(_ revealed: Bool) -> UserInfoState {
        return UserInfoState(editingState: self.editingState, savingData: self.savingData, updatingPhotoState: self.updatingPhotoState, suggestingPhotoState: self.suggestingPhotoState, businessHoursRevealed: revealed, businessHoursDisplayMyTimezone: self.businessHoursDisplayMyTimezone, agentState: self.agentState, showsBotInfo: self.showsBotInfo, secretKey: self.secretKey)
    }
    func withBusinessHoursTimeZoneUpdated(_ businessHoursDisplayMyTimezone: Bool) -> UserInfoState {
        return UserInfoState(editingState: self.editingState, savingData: self.savingData, updatingPhotoState: self.updatingPhotoState, suggestingPhotoState: self.suggestingPhotoState, businessHoursRevealed: self.businessHoursRevealed, businessHoursDisplayMyTimezone: businessHoursDisplayMyTimezone, agentState: self.agentState, showsBotInfo: self.showsBotInfo, secretKey: self.secretKey)
    }

    func withUpdatedSecretKey(_ secretKey: SecretChatKeyIdenticon?) -> UserInfoState {
        return UserInfoState(editingState: self.editingState, savingData: self.savingData, updatingPhotoState: self.updatingPhotoState, suggestingPhotoState: self.suggestingPhotoState, businessHoursRevealed: self.businessHoursRevealed, businessHoursDisplayMyTimezone: self.businessHoursDisplayMyTimezone, agentState: self.agentState, showsBotInfo: self.showsBotInfo, secretKey: secretKey)
    }

    func withUpdatedShowsBotInfo(_ showsBotInfo: Bool) -> UserInfoState {
        return UserInfoState(editingState: self.editingState, savingData: self.savingData, updatingPhotoState: self.updatingPhotoState, suggestingPhotoState: self.suggestingPhotoState, businessHoursRevealed: self.businessHoursRevealed, businessHoursDisplayMyTimezone: self.businessHoursDisplayMyTimezone, agentState: self.agentState, showsBotInfo: showsBotInfo, secretKey: self.secretKey)
    }
}

enum UserInfoArgumentsSetPhotoType: Int, Equatable {
    case suggest = 0
    case set = 1
}

private enum UpdateError {
    case generic
}

class UserInfoArguments<Context: AccountContextProtocol> : PeerInfoArguments<Context> {
    
    
    typealias SetPhotoType = UserInfoArgumentsSetPhotoType
    

    private let shareDisposable = MetaDisposable()
    private let blockDisposable = MetaDisposable()
    private let startSecretChatDisposable = MetaDisposable()
    private let updatePeerNameDisposable = MetaDisposable()
    private let toggleCopyProtectionDisposable = MetaDisposable()
    private let botEmojiStatusDisposable = MetaDisposable()
    private var botEmojiStatusOperationId: UUID?
    private var acceptsEmojiPermissionRequests = true
    private let callDisposable = MetaDisposable()
    private let updatePhotoDisposable = MetaDisposable()
    private let agentStateDisposable = MetaDisposable()
    private let agentOperationDisposable = MetaDisposable()
    private let secretKeyDisposable = MetaDisposable()
    private var configuredSecretKey = false
    private var agentService: (any AgentService)?
    private var configuredAgent = false
    private var agentOperationInProgress = false

    var getController: (() -> PeerInfoController<Context>?)? = nil

    private func rowMorphSource(_ stableIndex: Int) -> (() -> NSView?) {
        return { [weak self] in
            guard let table = self?.getController?()?.genericView.list else { return nil }
            let stableId = IntPeerInfoEntryStableId(value: stableIndex).hashValue
            return (table.item(stableId: stableId)?.view as? PeerInfoContainableRowView)?.containerView ?? table.peerInfoEditMorphSource(stableId: stableId)
        }
    }

    func configureAgent(peer: Peer) {
        guard !configuredAgent else { return }
        configuredAgent = true
        guard let service = AgentServiceHooks.makeService(context, peer) else { return }
        agentService = service
        agentStateDisposable.set((service.state |> deliverOnMainQueue).start(next: { [weak self] state in
            self?.updateInfoState { current in
                return (current as! UserInfoState).withUpdatedAgentState(state)
            }
        }))
    }

    func configureSecretChatKey() {
        guard !configuredSecretKey, peerId.namespace == Namespaces.Peer.SecretChat else { return }
        configuredSecretKey = true
        secretKeyDisposable.set((SecretChatKeyLoomLibrary.rowIdenticon(context: context, peerId: peerId) |> deliverOnMainQueue).start(next: { [weak self] secretKey in
            self?.updateInfoState { current in
                return (current as! UserInfoState).withUpdatedSecretKey(secretKey)
            }
        }))
    }

    func addAgentProvider() {
        guard let service = agentService, let peer else { return }
        let start: () -> Void = { [weak self] in
            self?.sendMessage()
        }
        LoomScreens.open(
            "peerinfo.agentprovider",
            context: context,
            state: ["botName": .string(peer.addressName.map { "@\($0)" } ?? peer.displayTitle)],
            native: ["service": service, "start": start],
            presentation: .modal
        )
    }

    func openAgentPicker(_ mode: AgentPickerSession.Mode) {
        guard let service = agentService, !agentOperationInProgress,
              case let .loaded(connections) = (state as? UserInfoState)?.agentState,
              let configuration = connections.configuration,
              mode != .effort || configuration.effortSupported,
              let controller = AgentPickerController(context: context, service: service, mode: mode, configuration: configuration) else { return }
        showModal(with: controller, for: context.window)
    }

    func reloadAgentConnections() {
        agentService?.reload()
    }

    func selectAgentConnection(_ connection: AgentConnection) {
        guard let service = agentService else { return }
        guard case let .loaded(connections) = (state as? UserInfoState)?.agentState,
              connections.canSelectProvider, connections.selectedId != connection.id else { return }
        performAgentOperation(service.select(connectionId: connection.id))
    }

    func removeAgentConnection(_ connection: AgentConnection) {
        guard let service = agentService else { return }
        performAgentOperation(service.remove(connectionId: connection.id))
    }

    private func performAgentOperation(_ signal: Signal<Never, AgentServiceError>) {
        guard !agentOperationInProgress else { return }
        agentOperationInProgress = true
        agentOperationDisposable.set(showModalProgress(signal: signal |> deliverOnMainQueue, for: context.window).start(error: { [weak self] error in
            guard let self else { return }
            self.agentOperationInProgress = false
            alert(for: self.context.window, info: error.agentMessage(fallback: L.userInfo.entriesProviderUpdateFailed))
        }, completed: { [weak self] in
            self?.agentOperationInProgress = false
        }))
    }

    func giftPremium(_ isBirthday: Bool) {
        if let gifting = GiftingController(context: context, peerId: self.effectivePeerId, isBirthday: isBirthday, starGiftsContext: getStarGiftsContext?()) {
            showModal(with: gifting, for: context.window)
        }
    }
    
    func editBot(_ payload: String?, action: Bool = true) -> Void {
        let context = self.context
        if let username = peer?.addressName {
            let botFather = showModalProgress(signal: AppActions.perform(.peerInfoResolveUsername, context, "botfather") ?? .single(nil), for: context.window)
            _ = botFather.start(next: { [weak self] peer in
                if let peer = peer {
                    let payload = payload != nil ? "-\(payload!)" : ""
                    let initialAction: ChatInitialAction?
                    if action {
                        initialAction = .start(parameter: username + payload, behavior: .automatic)
                    } else {
                        initialAction = nil
                    }
                    self?.pullNavigation()?.push(ChatAdditionController(context: context, chatLocation: .peer(peer.id), initialAction: initialAction))
                }
            })
        }
    }
    
    func openApp() {
        if let peer {
            BrowserStateContext.get(context).open(tab: .mainapp(bot: .init(peer), source: .generic))
        }
    }
    func openBotfather() {
        self.editBot(nil, action: false)
    }
    func openEditBotUsername() {
        if let navigation = self.pullNavigation() {
            LoomScreens.open("peer.editbotusername", context: context, state: ["peerId": .int(Int(peerId.toInt64()))], presentation: .push, navigation: navigation)
        }
    }
    
    func openAffiliate(starRefProgram: TelegramStarRefProgram?) {
        if let starRefProgram, let peer, peer.botInfo?.flags.contains(.canEdit) == false {
            AppActions.perform(.peerInfoShowAffiliatePreview, context, (starRefProgram, peer))
        } else {
            if let navigation = self.pullNavigation() {
                var native: [String: Any] = ["peerId": peerId]
                if let starRefProgram {
                    native["starRefProgram"] = starRefProgram
                }
                LoomScreens.open("affiliate.start", context: context, native: native, presentation: .push, navigation: navigation)
            }
        }
    }
    
    func openVerifyAccounts(_ verification: BotVerifierSettings) {
        let context = self.context
        let botId = self.peerId
        
        
        _ = selectModalPeers(window: context.window, context: context, title: L.peerInfo.verifyAccounts, limit: 1, behavior: SelectChatsBehavior(settings: [.bots, .channels, .groups, .remote], excludePeerIds: [self.peerId], limit: 1), confirmation: { peerIds in
            
            return Signal { subscriber in
                
                if let peerId = peerIds.first {
                    
                    
                    let peer = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId), TelegramEngine.EngineData.Item.Peer.Verification(id: peerId)) |> deliverOnMainQueue
                    
                    _ = peer.startStandalone(next: { peer, currentVerification in
                        if let peer {
                            
                            let limit = context.appConfiguration.getGeneralValue("bot_verification_description_length_limit", orElse: 70)

                            let draft = PeerInfoVerifyFieldLoomLibrary.Draft()
                            
                            let title: String
                            let info: String
                            let ok: String
                            let field: ModalAlertData.Field?
                            if currentVerification?.botId == botId {
                                title = L.botVerification.removeTitle
                                if peer._asPeer().isBot {
                                    info = L.botVerification.removeBotText
                                } else if peer._asPeer().isChannel {
                                    info = L.botVerification.removeChannelText
                                } else if peer._asPeer().isSupergroup {
                                    info = L.botVerification.removeGroupText
                                } else {
                                    info = L.botVerification.removeUserText
                                }
                                ok = L.botVerification.removeRemove
                                field = nil
                            } else {
                                if peer._asPeer().isBot {
                                    title = L.botVerification.verifyBotTitle
                                } else if peer._asPeer().isChannel {
                                    title = L.botVerification.verifyChannelTitle
                                } else if peer._asPeer().isSupergroup {
                                    title = L.botVerification.verifyGroupTitle
                                } else {
                                    title = L.botVerification.verifyUserTitle
                                }
                                if peer._asPeer().isBot {
                                    info = L.botVerification.verifyBotText
                                } else if peer._asPeer().isChannel {
                                    info = L.botVerification.verifyChannelText
                                } else if peer._asPeer().isSupergroup {
                                    info = L.botVerification.verifyGroupText
                                } else {
                                    info = L.botVerification.verifyUserText
                                }
                                ok = L.botVerification.verifyVerify
                                field = PeerInfoVerifyFieldLoomLibrary.field(context: context, placeholder: L.botVerification.verifyPlaceholder, limit: limit, draft: draft)
                            }
                                                        
                            var data = ModalAlertData(title: title, info: info, description: nil, ok: ok, options: [], mode: .confirm(text: L.modal.cancel, isThird: false), footer: .init(id: "footer", value: { initialSize, stableId, presentation, _ in
                                return Bot_VerifyAccountRowItem(initialSize, stableId: stableId, peer: peer, context: context, fileId: verification.iconFileId)
                            }))
                            data.footer1Field = field
                            
                            showModalAlert(for: context.window, data: data, completion: { result in
                                
                                let update: UpdateCustomVerificationValue
                                if currentVerification?.botId == botId {
                                    update = .disabled
                                } else {
                                    update = PeerInfoVerifyFieldLoomLibrary.update(draft: draft)
                                }
                                
                                subscriber.putNext(true)
                                subscriber.putCompletion()
                                
                                _ = showModalProgress(signal: context.engine.peers.updateCustomVerification(botId: botId, peerId: peerId, value: update), for: context.window).start(error: { error in
                                    switch error {
                                    case .generic:
                                        showModalText(for: context.window, text: L.unscoped.unknownError)
                                    }
                                }, completed: {
                                    if currentVerification?.botId == botId {
                                        showModalText(for: context.window, text: L.botVerification.removed(peer._asPeer().displayTitle))
                                    } else {
                                        showModalText(for: context.window, text: L.botVerification.added(peer._asPeer().displayTitle))
                                    }
                                })
                            }, onDeinit: {
                                
                            })
                        }
                    })
                }
                
                return EmptyDisposable
            }
        }).start(next: { peerIds in
            
            
        })
    }
    
    func openStarsBalance() {
        if let revenueContext = getStarsContext?(),
           let controller = AppActions.perform(.peerInfoMakeStarMonetizationController, context, (peerId, revenueContext)) ?? nil {
            self.pullNavigation()?.push(controller)
        }
    }
    
    func openTonBalance() {
        if let revenueContext = getTonContext?() {
            if let controller = LoomScreens.controller("monetization.revenue", context: context, native: ["peerId": peerId, "onlyTonContext": revenueContext]) {
                self.pullNavigation()?.push(controller)
            }
        }
    }
    
    func shareContact() {
        let context = self.context
        let origin = captureAnalyticsContext()
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let journey = AnalyticsShareJourney(context: origin, entry: .profileContact, source: .peerInfo)
        let peer = getPeerView(peerId: effectivePeerId, postbox: context.account.postbox) |> take(1) |> deliverOnMainQueue
        shareDisposable.set(origin.preservingPresentation(peer).start(next: { [weak self] peer in
            guard let context = self?.context else {
                journey.discard()
                return
            }
            if let peer = peer as? TelegramUser {
                let origin = origin.restricting(peerId: peer.id)
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                journey.sourceReady()
                if let controller = ShareModalController(ShareContactObject(context, user: peer), analyticsContext: origin, shareJourney: journey) {
                    showModal(with: controller, for: context.window)
                } else {
                    journey.discard()
                }
            } else {
                journey.sourceUnavailable()
            }
        }))
    }
    
    func setEmojiPermissionRequestsActive(_ active: Bool) {
        acceptsEmojiPermissionRequests = active
        if !active {
            botEmojiStatusOperationId = nil
            botEmojiStatusDisposable.set(nil)
        }
    }

    func togglePermissionsStatus() {
        guard acceptsEmojiPermissionRequests, botEmojiStatusOperationId == nil else {
            return
        }
        let operationId = UUID()
        botEmojiStatusOperationId = operationId
        let pending = MetaDisposable()
        botEmojiStatusDisposable.set(pending)
        let signal = context.engine.peers.toggleBotEmojiStatusAccess(peerId: peerId, enabled: false)
        |> deliverOnMainQueue
        |> afterDisposed { [weak self] in
            Queue.mainQueue().async { [weak self] in
                if self?.botEmojiStatusOperationId == operationId {
                    self?.botEmojiStatusOperationId = nil
                }
            }
        }
        pending.set(showModalProgress(signal: signal, for: context.window).start(error: { [weak self] _ in
            guard let self, self.botEmojiStatusOperationId == operationId else {
                return
            }
            self.botEmojiStatusOperationId = nil
            alert(for: self.context.window, info: L.unscoped.unknownError)
        }, completed: { [weak self] in
            if self?.botEmojiStatusOperationId == operationId {
                self?.botEmojiStatusOperationId = nil
            }
        }))
    }
    func togglePermissionsGeo() {
        let _ = updateWebAppPermissionsStateInteractively(context: context, peerId: peerId) { current in
            return WebAppPermissionsState(location: WebAppPermissionsState.Location(isRequested: true, isAllowed: !(current?.location?.isAllowed ?? false)), emojiStatus: current?.emojiStatus)
        }.start()
    }

    func toggleCopyProtection(_ enabled: Bool) {
        toggleCopyProtectionDisposable.set((context.engine.peers.toggleMessageCopyProtection(peerId: peerId, enabled: enabled) |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let context = self?.context else { return }
            switch result {
            case .applied:
                showModalText(for: context.window, text: enabled ? L.chatService.copyProtectionSharingDisabledToast : L.chatService.copyProtectionSharingEnabledToast)
            case .requested:
                showModalText(for: context.window, text: enabled ? L.chatService.copyProtectionSharingWillBeDisabled : L.chatService.copyProtectionSharingWillBeEnabled)
            }
        }))
    }
    
    func addContact() {
        let context = self.context
        let morphSource = rowMorphSource(139)
        let peerView = getPeerView(peerId: peerId, postbox: context.account.postbox) |> take(1) |> deliverOnMainQueue
        _ = peerView.start(next: { peer in
            if let peer = peer, let modal = LoomScreens.modal("chat.newcontact", context: context, state: ["peerId": .string(String(peer.id.toInt64()))]) {
                showModal(with: modal, for: context.window, morphSource: morphSource)
            }
        })
    }

    override func updateEditable(_ editable:Bool, peerView:PeerView, controller: PeerInfoController<Context>) -> Bool {
        
        let context = self.context
        let peerId = self.peerId
        let isEditableBot = self.peer?.botInfo?.flags.contains(.canEdit) == true
        let updateState:((UserInfoState)->UserInfoState)->Void = { [weak self] f in
            self?.updateState(f)
        }
        
        let peer = self.peer as? TelegramUser
        
        let firstName: String = peerViewMainPeer(peerView)?.compactDisplayTitle ?? ""
        let lastName = isEditableBot ? (peerView.cachedData as? CachedUserData)?.about : peer?.lastName
        let note = (peerView.cachedData as? CachedUserData)?.note

        if editable {
            updateState { state -> UserInfoState in
                let state = context is LoomUIContextProviding ? state.withUpdatedSavingData(false) : state
                return state.withUpdatedEditingState(UserInfoEditingState(editingFirstName: firstName, editingLastName: lastName, editingNotes: note))
            }
        } else {
            let saveSession = ownedLoomEditSession
            let mountedSession = controller.mountedLoomEditSession(self)
            let restoreLoomEdit = mountedSession.map { controller.loomEditSaveFailureHandler(self, session: $0) }
            let submittedSession = saveSession?.id
            var updateValues: (firstName: String?, lastName: String?, note: CachedUserData.Note?) = (nil, nil, nil)
            updateState { state in
                if let peer = peerViewMainPeer(peerView) as? TelegramUser {
                    if peer.firstName != state.editingState?.editingFirstName {
                        updateValues.firstName = state.editingState?.editingFirstName
                    }
                    if lastName != state.editingState?.editingLastName {
                        updateValues.lastName = state.editingState?.editingLastName
                    }
                    if note != state.editingState?.editingNotes {
                        updateValues.note = state.editingState?.editingNotes
                    }
                    return submittedSession == nil ? state.withUpdatedSavingData(true) : state
                } else {
                    return state.withUpdatedEditingState(nil)
                }
            }
            
            if let firstName = updateValues.firstName, firstName.isEmpty {
                return false
            }
            
            
            if updateValues.firstName != nil || updateValues.lastName != nil || updateValues.note != nil{
                saveSession?.hasPendingLoomSubmission = true
                updateState { state in
                    return state.withUpdatedSavingData(true)
                }
                if let saveSession {
                    controller.releaseLoomEditFocus(for: saveSession)
                }
            } else {
                updateState { state in
                    return state.withUpdatedEditingState(nil)
                }
            }
            
            
            let cancelSubmission: () -> Void = { [weak self] in
                if let submittedSession { self?.clearSubmittedLoomDraft(session: submittedSession) }
            }
            func observeCancellation<T>(_ signal: Signal<T, UpdateError>) -> Signal<T, UpdateError> {
                saveSession?.observeCancellation(signal, cancelled: cancelSubmission) ?? signal
            }
            let updateNames: Signal<Never, UpdateError>
            
            
            if updateValues.firstName != nil || updateValues.lastName != nil || updateValues.note != nil  {
                if isEditableBot {
                    var signals:[Signal<Void, UpdateError>] = []
                    if let firstName = updateValues.firstName {
                        signals.append(context.engine.peers.updateBotName(peerId: peerId, name: firstName) |> mapError { _ in return UpdateError.generic })
                    }
                    
                    if let lastName = updateValues.lastName {
                        signals.append(context.engine.peers.updateBotAbout(peerId: peerId, about: lastName) |> mapError { _ in return UpdateError.generic })
                    }
                    
                    updateNames = observeCancellation(combineLatest(signals)) |> ignoreValues
                } else {
                    
                    var signals:[Signal<Never, UpdateError>] = []
                    
                    if let note = updateValues.note {
                        signals.append(context.engine.contacts.updateContactNote(peerId: peerId, text: note.text, entities: note.entities) |> mapError { _ in return UpdateError.generic })
                    }
                    if updateValues.firstName != nil || updateValues.lastName != nil {
                        signals.append(context.engine.contacts.updateContactName(peerId: peerId, firstName: updateValues.firstName ?? peer?.firstName ?? "", lastName: updateValues.lastName ?? peer?.lastName ?? "") |> mapError { _ in return UpdateError.generic } |> ignoreValues)
                    }
                    
                    updateNames = showModalProgress(signal: observeCancellation(combineLatest(signals)), for: context.window) |> ignoreValues
                }
            } else {
                updateNames = .complete()
            }
            
            self.updatePeerNameDisposable.set(updateNames.start(error: { [weak self] _ in
                if let submittedSession, self?.loomEditSession(matching: submittedSession)?.hasPendingLoomSubmission != true { return }
                updateState { $0.withUpdatedSavingData(false) }
                if let restoreLoomEdit {
                    restoreLoomEdit()
                } else {
                    _ = saveSession?.finishSubmission()
                }
            }, completed: { [weak self] in
                if let submittedSession {
                    self?.clearSubmittedLoomDraft(session: submittedSession)
                } else {
                    updateState { $0.withUpdatedSavingData(false).withUpdatedEditingState(nil) }
                }
            }))
            
        }
        
        return true
    }
    
    func sendMessage() {
        self.peerChat(self.effectivePeerId)
    }
    
    
    func openLocation(_ peer: Peer, _ location: TelegramBusinessLocation) {
        if let coordinates = location.coordinates,
           let modal = LoomScreens.modal("location.livepreview", context: context, state: [
               "coordinate": .record(["latitude": .double(coordinates.latitude), "longitude": .double(coordinates.longitude)]),
               "message": .string(""),
           ], native: ["peer": peer]) {
            showModal(with: modal, for: context.window, morphSource: rowMorphSource(129))
        }
    }
    func openHours() {
        let updateState:((UserInfoState)->UserInfoState)->Void = { [weak self] f in
            self?.updateState(f)
        }
        updateState { state in
            return state.withBusinessHoursRevealed(!state.businessHoursRevealed)
        }
    }
    
    func toggleDisplayZoneTime() {
        let updateState:((UserInfoState)->UserInfoState)->Void = { [weak self] f in
            self?.updateState(f)
        }
        updateState { state in
            return state.withBusinessHoursTimeZoneUpdated(!state.businessHoursDisplayMyTimezone).withBusinessHoursRevealed(true)
        }
    }
        
    func reportReaction(_ messageId: MessageId) {
        let block: Signal<Never, NoError> = context.blockedPeersContext.add(peerId: peerId) |> `catch` { _ in .complete() }
        let report = context.engine.peers.reportPeerReaction(authorId: self.peerId, messageId: messageId) |> ignoreValues
        let context = self.context
        _ = showModalProgress(signal: combineLatest(block, report), for: context.window).start(completed: {
            showModalText(for: context.window, text: L.peerInfo.reportReactionSuccess)
        })
    }
    
    func call(_ isVideo: Bool) {
        let context = self.context
        let peer = getPeerView(peerId: effectivePeerId, postbox: context.account.postbox) |> take(1) |> map {
            return $0?.id
        } |> filter { $0 != nil } |> map { $0! }
        
        let call = peer |> mapToSignal {
            phoneCall(context: context, peerId: $0, isVideo: isVideo)
        } |> deliverOnMainQueue
        
        self.callDisposable.set(call.start(next: { result in
            applyUIPCallResult(context, result)
        }))
    }
    
    func openPersonalChannel(_ item: UserInfoPersonalChannel) {
        self.pullNavigation()?.push(ChatAdditionController(context: context, chatLocation: .peer(item.peer.id)))
    }
        
    func botAddToGroup() {
        let context = self.context
        let peerId = self.peerId
        
        let result = selectModalPeers(window: context.window, context: context, title: L.selectPeers.titleSelectGroupOrChannel, behavior: SelectChatsBehavior(settings: [.groups, .channels], limit: 1), confirmation: { peerIds -> Signal<Bool, NoError> in
            return .single(true)
        })
        |> filter { $0.first != nil }
        |> map { $0.first! }
        |> mapToSignal { sourceId in
            return combineLatest(context.account.postbox.loadedPeerWithId(peerId), context.account.postbox.loadedPeerWithId(sourceId)) |> map {
                (dest: $0, source: $1)
            }
        } |> deliverOnMainQueue
        
        
        _ = result.start(next: { [weak self] values in
            
            let addAdmin:()->Void = {
                if let modal = ChannelBotAdminController(context: context, peer: values.source, admin: values.dest, callback: { [weak self] peerId in
                    self?.peerChat(peerId)
                }) {
                    showModal(with: modal, for: context.window)
                }
            }
            let addSimple:()->Void = {
                verifyAlert_button(for: context.window, information: L.confirm.addBotToGroup(values.source.displayTitle), successHandler: { [weak self] _ in
                    addBotAsMember(context: context, peer: values.dest, to: values.source, completion: { [weak self] peerId in
                        self?.peerChat(peerId, postId: nil)
                    }, error: { error in 
                        alert(for: context.window, info: error)
                    })
                })
            }
            if let peer = values.source as? TelegramChannel {
                if peer.groupAccess.isCreator {
                    addAdmin()
                } else if let adminRights = peer.adminRights, adminRights.rights.contains(.canAddAdmins) {
                    addAdmin()
                } else {
                    addSimple()
                }
            } else if let peer = values.source as? TelegramGroup {
                switch peer.role {
                case .creator:
                    addAdmin()
                default:
                    addSimple()
                }
            }
        })
    }

    func addBotToCommunity() {
        if let controller = LoomScreens.controller("community.intro", context: context, state: ["peerId": .int(Int(peerId.toInt64()))]) {
            self.pullNavigation()?.push(controller)
        }
    }

    func openCommunity(_ communityId: PeerId) {
        showCommunityView(context, communityId: communityId)
    }

    func removeBotFromCommunity(_ communityId: PeerId) {
        let context = self.context
        let peerId = self.peerId
        verifyAlert_button(for: context.window, information: L.userInfo.removeBotFromCommunity, successHandler: { _ in
            _ = context.engine.peers.toggleCommunityPeerLink(communityId: communityId, peerId: peerId, action: .unlink).start()
        })
    }
    func botShare(_ botName: String) {
        if let modal = ShareModalController(ShareLinkObject(context, link: context.meUrlPrefix + "\(botName)")) {
            showModal(with: modal, for: context.window)
        }
    }
    
    func giftBirthday() {
        let context = self.context
        
        let peerId = self.peerId
        
        multigift(context: context, selected: [peerId])
        
    }
    
    func botSettings() {
        _ = Sender.enqueue(input: ChatTextInputState(inputText: "/settings"), context: context, peerId: peerId, replyId: nil, threadId: nil).start()
        pullNavigation()?.back()
    }
    func botHelp() {
        _ = Sender.enqueue(input: ChatTextInputState(inputText: "/help"), context: context, peerId: peerId, replyId: nil, threadId: nil).start()
        pullNavigation()?.back()
    }
    
    func reportUser(_ user: TelegramUser) {
        guard let peerId = peerInfoUserReportTarget(user, accountPeerId: context.peerId) else {
            return
        }
        reportComplicated(context: context, subject: .peer(peerId), title: L.report.complicatedPeerTitle(user.displayTitle))
    }

    func reportBot() {
        let peerId = self.peerId
        let context = self.context
        
        reportComplicated(context: context, subject: .peer(peerId), title: L.report.complicatedPeerTitle(self.peer?.displayTitle ?? ""))
        
    }
    
    func botSearch() {
        confirmLockdownChatNavigation(context: context, peerId: peerId) { [weak self] in
            guard let self else { return }
            let controller = ChatAdditionController(context: self.context, chatLocation: .peer(self.peerId))
            self.pushViewController(controller)
            controller.chatInteraction.update({ $0.updatedSearchMode(.init(inSearch: true)) })
        }
    }

    func showBotInfo() {
        updateInfoState { current in
            return (current as! UserInfoState).withUpdatedShowsBotInfo(true)
        }
    }

    func showBotWidget() {
        confirmLockdownCategory(for: context.window, category: .miniApps, scope: .extended, title: L.lockdown.widgetRowItemLoadWidgetTitle, information: L.lockdown.confirmLoadWidgetBotInfo, action: L.lockdown.widgetRowItemLoadWidget, blockedInformation: L.lockdown.blockedWidgets, useLoomCaption: true) { [weak self] confirmed in
            if confirmed {
                self?.updateInfoState { current in
                    return (current as! UserInfoState).withUpdatedShowsBotInfo(false)
                }
            }
        }
    }

    func botPrivacy() {
        _ = Sender.enqueue(input: ChatTextInputState(inputText: "/privacy"), context: context, peerId: peerId, replyId: nil, threadId: nil).start()
        pullNavigation()?.back()
    }
    
    func startSecretChat() {
        let context = self.context
        let peerId = self.peerId
        
        let peer = context.account.postbox.loadedPeerWithId(peerId)
        let premiumRequired = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.IsPremiumRequiredForMessaging(id: peerId))
        
        let signal = combineLatest(peer, premiumRequired) |> castError(CreateSecretChatError.self) |> deliverOnMainQueue |> mapToSignal { peer, premiumRequired -> Signal<PeerId?, CreateSecretChatError> in
            if !context.isPremium && premiumRequired {
                return .single(nil)
            }
            let confirm = verifyAlertSignal(for: context.window, header: L.peerInfo.confirmSecretChatHeader, information: L.peerInfo.confirmStartSecretChat(peer.displayTitle), ok: L.peerInfo.confirmSecretChatOK) |> castError(CreateSecretChatError.self)
            return confirm |> filter { $0 == .basic } |> mapToSignal { _ in
                return confirmLockdownChatSignal(context: context, peerId: peer.id, scope: .extended) |> castError(CreateSecretChatError.self)
            } |> filter { $0 } |> mapToSignal { _ -> Signal<PeerId?, CreateSecretChatError> in
                return showModalProgress(signal: context.engine.peers.createSecretChat(peerId: peer.id), for: context.window) |> map(Optional.init)
            }
        } |> deliverOnMainQueue
        
        
        
        startSecretChatDisposable.set(signal.start(next: { [weak self] peerId in
            if let strongSelf = self {
                if let peerId = peerId {
                    confirmLockdownChat(context: strongSelf.context, peerId: strongSelf.peerId, scope: .extended) { [weak strongSelf] in
                        guard let strongSelf else { return }
                        strongSelf.pushViewController(ChatController(context: strongSelf.context, chatLocation: .peer(peerId)))
                    }
                }
            }
        }, error: { error in
            switch error {
            case .generic:
                showModalText(for: context.window, text: L.unscoped.unknownError)
            case .limitExceeded:
                showModalText(for: context.window, text: L.login.floodWait)
            case let .premiumRequired(peer):
                showModalText(for: context.window, text: L.chat.secretChatPremiumRequired(peer._asPeer().compactDisplayTitle), button: L.alert.learnMore, callback: { _ in
                    prem(with: PremiumBoardingController(context: context), for: context.window)
                })
            }
        }))
    }
    
    override func dismissEdition() {
        updateState { state in
            return state.withUpdatedSavingData(false).withUpdatedEditingState(nil)
        }
    }
    
    func updateState(refreshRows: Bool = true, _ f: (UserInfoState) -> UserInfoState) -> Void {
        updateInfoState(refreshRows: refreshRows) { state -> PeerInfoState in
            return f(state as! UserInfoState)
        }
    }
    
    func updateEditingNames(firstName: String?, lastName: String?, notes: CachedUserData.Note?, refreshRows: Bool = true) -> Void {
        updateState(refreshRows: refreshRows) { state in
            if let editingState = state.editingState, !isLoomEditSaving {
                return state.withUpdatedEditingState(
                    editingState
                    .withUpdatedEditingFirstNameText(firstName).withUpdatedEditingLastNameText(lastName)
                    .withUpdatedEditingNotesText(notes)
                )
            } else {
                return state
            }
        }
    }
    
    func updateBlocked(peer: Peer,_ blocked:Bool, _ isBot: Bool) {
        let context = self.context
        var peerId = peer.id
        if let peer = peer as? TelegramSecretChat {
            peerId = peer.regularPeerId
        }
        if blocked {
            verifyAlert_button(for: context.window, header: L.peerInfo.blockHeader, information: L.peerInfo.blockText(peer.displayTitle), ok: L.peerInfo.blockOK, successHandler: { [weak self] _ in
                let signal = showModalProgress(signal: context.blockedPeersContext.add(peerId: peerId) |> deliverOnMainQueue, for: context.window)
                self?.blockDisposable.set(signal.start(error: { error in
                    switch error {
                    case .generic:
                        alert(for: context.window, info: L.unscoped.unknownError)
                    }
                }, completed: {
                    
                }))
            })
        } else {
            let signal = showModalProgress(signal: context.blockedPeersContext.remove(peerId: peerId) |> deliverOnMainQueue, for: context.window)
            blockDisposable.set(signal.start(error: { error in
                switch error {
                case .generic:
                    alert(for: context.window, info: L.unscoped.unknownError)
                }
            }, completed: {
                
            }))
        }
        
        if !blocked && isBot {
            pushViewController(ChatController(context: context, chatLocation: .peer(peer.id), initialAction: ChatInitialAction.start(parameter: "", behavior: .automatic)))
        }

    }
    
    func deleteContact() {
        let context = self.context
        let peerId = self.peerId
        
        verifyAlert(for: context.window, information: L.peerInfo.confirmDeleteContact, ok: L.modal.delete, successHandler: { _ in
            _ = showModalProgress(signal: context.engine.contacts.deleteContactPeerInteractively(peerId: peerId) |> deliverOnMainQueue, for: context.window).start()
        })

    }
    
    
    func encryptionKey() {
        if let controller = LoomScreens.controller("peerinfo.secretkey", context: context, native: ["peerId": peerId]) {
            pushViewController(controller)
        }
    }
    
    func suggestBirthday() {
        let context = self.context
        let peerId = self.peerId
        guard let controller = (AppActions.perform(.featureMakeCalendarController, context, (Date(), 1900, true, 310, { date in
            let calendar = Calendar.current
            let day = calendar.component(.day, from: date)
            let month = calendar.component(.month, from: date)
            let year = calendar.component(.year, from: date)

            _ = showModalProgress(signal: context.engine.peers.suggestBirthday(peerId: peerId, birthday: .init(day: Int32(day), month: Int32(month), year: Int32(year))), for: context.window).startStandalone(error: { error in
                switch error {
                case .generic:
                    showModalText(for: context.window, text: L.unscoped.unknownError)
                }
            }, completed: {
                showModalText(for: context.window, text: L.peerInfo.birthdaySuggested)
            })
        })) ?? nil) as? ModalViewController else { return }
        showModal(with: controller, for: context.window, morphSource: rowMorphSource(145))
    }
    
    private func makeUpdatePhotoItems(_ custom: NSImage?, type: SetPhotoType) -> [ContextMenuItem] {
        let context = self.context
        let peerId = self.peerId
        let isEditableBot = self.peer?.botInfo?.flags.contains(.canEdit) == true
        let info = L.userInfo.setPhotoInfo(peer?.compactDisplayTitle ?? "")
        
        let updatePhoto:(Signal<NSImage, NoError>) -> Void = { [weak self] image in
            let signal = image |> mapToSignal { image in
                return putToTemp(image: image, compress: true)
            } |> deliverOnMainQueue
            _ = signal.start(next: { [weak self] path in
                loadEditImageModalController(URL(fileURLWithPath: path), context: context, settings: .disableSizes(dimensions: .square, circle: true), confirm: { url, f in
                    if isEditableBot {
                        f()
                    } else {
                        if let modal = UserInfoPhotoConfirmController(context: context, peerId: peerId, thumb: url, type: type, confirm: f) {
                            showModal(with: modal, for: context.window)
                        }
                    }
                }, onResult: { [weak self] url, _ in
                    DispatchQueue.main.async {
                        self?.updatePhoto(url.path, type: type)
                    }
                }) { [weak self] controller in
                    guard self != nil, let controller else { return }
                    showModal(with: controller, for: context.window, animationType: .scaleCenter)
                }
            })
        }
        if let image = custom {
            updatePhoto(.single(image))
        } else {
            
            let context = self.context
            let updateVideo = self.updateVideo
            
            let _:(MediaObjectToAvatar)->Void = { object in
                makeAvatarVideo(object, updatePhoto: updatePhoto, updateVideo: { updateVideo($0, type) })
            }
            
            
            var items:[ContextMenuItem] = []
            
            items.append(.init(L.editAvatar.photoOrVideo, handler: {
                filePanel(with: photoExts + videoExts, allowMultiple: false, canChooseDirectories: false, for: context.window, completion: { paths in
                    if let path = paths?.first {
                        isolatedImage(contentsOf: URL(fileURLWithPath: path)) { image in
                            if let image {
                                updatePhoto(.single(image))
                            } else {
                                selectVideoAvatar(context: context, path: path, localize: info, signal: { signal in
                                    updateVideo(signal, type)
                                }, confirm: { url, f in
                                    if isEditableBot {
                                        f()
                                    } else {
                                        if let modal = UserInfoPhotoConfirmController(context: context, peerId: peerId, thumb: url, type: type, confirm: f) {
                                            showModal(with: modal, for: context.window)
                                        }
                                    }
                                })
                            }
                        }
                    }
                })
            }, itemImage: MenuAnimation.menu_shared_media.value))
//            
//            items.append(.init(strings().editAvatarCustomize, handler: {
//                showModal(with: AvatarConstructorController(context, target: .avatar, videoSignal: makeVideo, confirm: { url, f in
//                    showModal(with: UserInfoPhotoConfirmController(context: context, peerId: peerId, thumb: url, type: type, confirm: f), for: context.window)
//                }), for: context.window)
//            }, itemImage: MenuAnimation.menu_view_sticker_set.value))
            
            return items
        }
        return []
    }
    
    func updateContactPhoto(_ custom: NSImage?, control: Control?, type: SetPhotoType) {
        let context = self.context
        let peerId = self.peerId
        let info = L.userInfo.setPhotoInfo(peer?.compactDisplayTitle ?? "")
        let updateVideo = self.updateVideo
        let updatePhoto:(Signal<NSImage, NoError>) -> Void = { [weak self] image in
            let signal = image |> mapToSignal { image in
                return putToTemp(image: image, compress: true)
            } |> deliverOnMainQueue
            _ = signal.start(next: { [weak self] path in
                loadEditImageModalController(URL(fileURLWithPath: path), context: context, settings: .disableSizes(dimensions: .square, circle: true), confirm: { url, f in
                    if let modal = UserInfoPhotoConfirmController(context: context, peerId: peerId, thumb: url, type: type, confirm: f) {
                        showModal(with: modal, for: context.window)
                    }
                }, onResult: { [weak self] url, _ in
                    DispatchQueue.main.async {
                        self?.updatePhoto(url.path, type: type)
                    }
                }) { [weak self] controller in
                    guard self != nil, let controller else { return }
                    showModal(with: controller, for: context.window, animationType: .scaleCenter)
                }
            })
        }
        let items = self.makeUpdatePhotoItems(custom, type: type)
        
        if let control = control, let event = Control.currentInteractionEvent, !items.isEmpty {
            let menu = ContextMenu()
            for item in items {
                menu.addItem(item)
            }
            let value = AppMenu(menu: menu)
            value.show(event: event, view: control)
        } else {
            filePanel(with: photoExts + videoExts, allowMultiple: false, canChooseDirectories: false, for: context.window, completion: { paths in
                if let path = paths?.first {
                    isolatedImage(contentsOf: URL(fileURLWithPath: path)) { image in
                        if let image {
                            updatePhoto(.single(image))
                        } else {
                            selectVideoAvatar(context: context, path: path, localize: info, signal: { signal in
                                updateVideo(signal, type)
                            }, confirm: { url, f in
                                if let modal = UserInfoPhotoConfirmController(context: context, peerId: peerId, thumb: url, type: type, confirm: f) {
                                    showModal(with: modal, for: context.window)
                                }
                            })
                        }
                    }
                }
            })
        }
            
    }
    
    
    func updatePhoto(_ path:String, type: SetPhotoType) -> Void {
        
        let updateState:((UserInfoState)->UserInfoState)->Void = { [weak self] f in
            self?.updateState(f)
        }
        
        let cancel = { [weak self] in
            self?.updatePhotoDisposable.set(nil)
            updateState { state -> UserInfoState in
                return state.withoutUpdatingPhotoState()
            }
        }
        
        let context = self.context
        let peerId = self.peerId
        let title = self.peer?.compactDisplayTitle ?? ""
        
        let isEditableBot = self.peer?.botInfo?.flags.contains(.canEdit) == true
        
        let suggestSignal = Signal<String, NoError>.single(path) |> map { path -> TelegramMediaResource in
            return LocalFileReferenceMediaResource(localFilePath: path, randomId: arc4random64())
            } |> castError(UploadPeerPhotoError.self) |> mapToSignal { resource -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> in
                return context.engine.contacts.updateContactPhoto(peerId: peerId, resource: EngineMediaResource(resource), videoResource: nil, videoStartTimestamp: nil, markup: nil, mode: .suggest, mapResourceToAvatarSizes: { resource, representations in
                    return mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
                })
        }
        
        let updateSignal = isolatedImageSignal(URL(fileURLWithPath: path)) |> beforeNext { image in
                updateState { state in
                    return state.withUpdatedUpdatingPhotoState { previous -> PeerInfoUpdatingPhotoState? in
                        return PeerInfoUpdatingPhotoState(progress: 0, image: image?._cgImage, cancel: cancel)
                    }
                }
            } |> map { _ -> TelegramMediaResource in
            return LocalFileReferenceMediaResource(localFilePath: path, randomId: arc4random64())
        } |> castError(UploadPeerPhotoError.self) |> mapToSignal { resource -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> in
                return context.engine.contacts.updateContactPhoto(peerId: peerId, resource: EngineMediaResource(resource), videoResource: nil, videoStartTimestamp: nil, markup: nil, mode: .custom, mapResourceToAvatarSizes: { resource, representations in
                    return mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
                })
        }
        
        switch type {
        case .suggest:
            self.updatePhotoDisposable.set((suggestSignal |> deliverOnMainQueue).start(next: { value in
                updateState { current in
                    return current.withUpdatedSuggestingPhotoState({ _ in
                        .init(progress: 0, cancel: {})
                    })
                }
            }, completed: { [weak self] in
                if !isEditableBot {
                    showModalText(for: context.window, text: L.userInfo.suggestTooltip(title))
                }
                updateState { current in
                    return current.withoutSuggestingPhotoState()
                }
                self?.pullNavigation()?.back()
            }))
        case .set:
            self.updatePhotoDisposable.set((updateSignal |> deliverOnMainQueue).start(next: { status in
                updateState { state in
                    switch status {
                    case .complete:
                        return state
                    case let .progress(progress):
                        return state.withUpdatedUpdatingPhotoState { previous -> PeerInfoUpdatingPhotoState? in
                            return previous?.withUpdatedProgress(progress)
                        }
                    }
                }
            }, error: { error in
                updateState { state in
                    return state.withoutUpdatingPhotoState()
                }
            }, completed: {
                updateState { state in
                    return state.withoutUpdatingPhotoState()
                }
                resetPeerPhotos(peerId: peerId)
                if !isEditableBot {
                    showModalText(for: context.window, text: L.userInfo.setPhotoTooltip(title))
                }
            }))
        }        
    }
    
    func updateVideo(_ signal:Signal<VideoAvatarGeneratorState, NoError>, type: SetPhotoType) -> Void {
        
        let updateState:((UserInfoState)->UserInfoState)->Void = { [weak self] f in
            self?.updateState(f)
        }
        
        let cancel = { [weak self] in
            self?.updatePhotoDisposable.set(nil)
            updateState { state in
                return state.withoutUpdatingPhotoState()
            }
        }
        
        let context = self.context
        let peerId = self.peerId
        let title = self.peer?.compactDisplayTitle ?? ""
        
        let suggestSignal: Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> = signal
        |> castError(UploadPeerPhotoError.self)
        |> mapToSignal { state in
            switch state {
            case .error:
                return .fail(.generic)
            case .start:
                return .next(.progress(0))
            case let .progress(value):
                return .next(.progress(value * 0.2))
            case let .complete(thumb, video, keyFrame):
                
                let (thumbResource, videoResource) = (LocalFileReferenceMediaResource(localFilePath: thumb, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true),
                                                      LocalFileReferenceMediaResource(localFilePath: video, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true))

                
                return context.engine.contacts.updateContactPhoto(peerId: peerId, resource: EngineMediaResource(thumbResource), videoResource: EngineMediaResource(videoResource), videoStartTimestamp: keyFrame, markup: nil, mode: .suggest, mapResourceToAvatarSizes: { resource, representations in
                    return mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
                }) |> mapToSignal { result in
                    switch result {
                    case let .progress(current):
                        if current == 1.0 {
                            return .single(.complete([]))
                        } else {
                            return .next(.progress(0.2 + (current * 0.8)))
                        }
                    default:
                        return .complete()
                    }
                }
            }
        }
        
        
        let updateSignal: Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> = prepareAvatarVideoImages(signal, includeCompleted: true)
            |> castError(UploadPeerPhotoError.self)
            |> mapToSignal { state, image in
                switch state {
                case .error:
                    return .fail(.generic)
                case .start:
                    updateState { state in
                        return state.withUpdatedUpdatingPhotoState { previous -> PeerInfoUpdatingPhotoState? in
                            return PeerInfoUpdatingPhotoState(progress: 0, image: image?._cgImage, cancel: cancel)
                        }
                    }
                    return .next(.progress(0))
                case let .progress(value):
                    return .next(.progress(value * 0.2))
                case let .complete(thumb, video, keyFrame):
                    
                    updateState { state in
                        return state.withUpdatedUpdatingPhotoState { previous -> PeerInfoUpdatingPhotoState? in
                            return PeerInfoUpdatingPhotoState(progress: 0.2, image: image?._cgImage, cancel: cancel)
                        }
                    }
                    
                    let (thumbResource, videoResource) = (LocalFileReferenceMediaResource(localFilePath: thumb, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true),
                                                          LocalFileReferenceMediaResource(localFilePath: video, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true))
                                        
                    return context.engine.contacts.updateContactPhoto(peerId: peerId, resource: EngineMediaResource(thumbResource), videoResource: EngineMediaResource(videoResource), videoStartTimestamp: keyFrame, markup: nil, mode: .custom, mapResourceToAvatarSizes: { resource, representations in
                        return mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
                    }) |> mapToSignal { result in
                        switch result {
                        case let .progress(current):
                            if current == 1.0 {
                                return .single(.complete([]))
                            } else {
                                return .next(.progress(0.2 + (current * 0.8)))
                            }
                        default:
                            return .complete()
                        }
                    }
                }
        }
        
        switch type {
        case .suggest:
            self.updatePhotoDisposable.set((suggestSignal |> deliverOnMainQueue).start(next: { [weak self] value in
                if case .complete = value {
                    showModalText(for: context.window, text: L.userInfo.suggestTooltip(title))
                    updateState { current in
                        return current.withoutSuggestingPhotoState()
                    }
                    self?.pullNavigation()?.back()
                } else {
                    updateState { current in
                        return current.withUpdatedSuggestingPhotoState({ _ in
                            .init(progress: 0, cancel: {})
                        })
                    }
                }
            }))
        case .set:
            self.updatePhotoDisposable.set((updateSignal |> deliverOnMainQueue).start(next: { status in
                updateState { state in
                    switch status {
                    case .complete:
                        return state.withoutUpdatingPhotoState()
                    case let .progress(progress):
                        return state.withUpdatedUpdatingPhotoState { previous -> PeerInfoUpdatingPhotoState? in
                            return previous?.withUpdatedProgress(progress)
                        }
                    }
                }
            }, error: { error in
                updateState { state in
                    return state.withoutUpdatingPhotoState()
                }
            }, completed: {
                updateState { state in
                    return state.withoutUpdatingPhotoState()
                }
                resetPeerPhotos(peerId: peerId)
                showModalText(for: context.window, text: L.userInfo.setPhotoTooltip(title))
            }))
        }
    }
    
    func resetPhoto() {
        let context = self.context
        let peerId = self.peerId
        verifyAlert_button(for: context.window, information: L.userInfo.resetPhotoConfirm(peer?.compactDisplayTitle ?? ""), ok: L.userInfo.resetPhotoConfirmOK, successHandler: { _ in
            let signal = context.engine.contacts.updateContactPhoto(peerId: peerId, resource: nil, videoResource: nil, videoStartTimestamp: nil, markup: nil, mode: .custom, mapResourceToAvatarSizes: { _,_  in
                return .complete()
            })
            _ = showModalProgress(signal: signal, for: context.window).start()
        })
    }
    
   
    
    deinit {
        agentStateDisposable.dispose()
        agentOperationDisposable.dispose()
        secretKeyDisposable.dispose()
        shareDisposable.dispose()
        blockDisposable.dispose()
        startSecretChatDisposable.dispose()
        updatePeerNameDisposable.dispose()
        callDisposable.dispose()
        updatePhotoDisposable.dispose()
        toggleCopyProtectionDisposable.dispose()
        botEmojiStatusDisposable.dispose()
    }
    
}

struct UserInfoAddress : Equatable {
    let username: String
}

final class UnofficialWarningItem: PeerInfoRowItem {
    private static let iconRange = NSRange(location: 0, length: clown.utf16.count)
    private let text: String
    private let font: NSFont
    private let textColor: NSColor
    let iconColor: NSColor
    private var maximumTextWidth: CGFloat?
    private var normalLayout: LoomHostTextLayout?
    private var coloredLayout: LoomHostTextLayout?

    init(_ initialSize: NSSize, stableId: AnyHashable, text: String, viewType: PeerInfoViewType, customTheme: PeerInfoRowTheme?) {
        self.text = text
        self.font = .normal(.text)
        self.textColor = theme.colors.text
        self.iconColor = theme.colors.redUI
        super.init(initialSize, stableId: stableId, viewType: viewType, customTheme: customTheme)
    }

    private func shape(width: CGFloat, color: NSColor) -> LoomHostTextLayout? {
        let content = NSMutableAttributedString(string: clown, attributes: [.font: font, .foregroundColor: NSColor.clear])
        content.append(string: " " + text, color: color, font: font)
        return TextSystem.shapeAttributedText(content, maxWidth: width, alignment: .natural)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        let textWidth = blockWidth - viewType.innerInset.left - viewType.innerInset.right
        guard maximumTextWidth != textWidth else { return true }
        maximumTextWidth = textWidth
        normalLayout = shape(width: textWidth, color: textColor)
        coloredLayout = nil
        return true
    }

    func caption(colored: Bool) -> LoomHostTextLayout? {
        guard colored, let width = maximumTextWidth else { return normalLayout }
        if let coloredLayout { return coloredLayout }
        let layout = shape(width: width, color: .white)
        coloredLayout = layout
        return layout
    }

    static func iconFrame(in layout: LoomHostTextLayout) -> CGRect? {
        guard let frame = layout.embeddedRect(for: iconRange), frame.width > 10 else { return nil }
        return frame
    }

    override var height: CGFloat {
        (normalLayout?.size.height ?? 0) + viewType.innerInset.top + viewType.innerInset.bottom
    }

    override var accessibilityLabel: String? {
        let text = TGUIKitAccessibility.spokenText(NSAttributedString(string: text)).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FFFC}")))
        return text.isEmpty ? nil : TGUIKitAccessibility.trimmingTrailingChevron(text)
    }

    override var accessibilityRole: NSAccessibility.Role? {
        .staticText
    }

    override var accessibilityIncludesChildren: Bool {
        false
    }
}

enum UserInfoEntry<Context: AccountContextProtocol>: PeerInfoEntry {
    case info(sectionId:Int, peerView: PeerView, editable:Bool, updatingPhotoState:PeerInfoUpdatingPhotoState?, stories: PeerExpiringStoryListContext.State?, savedMuicProfileState: ProfileSavedMusicContext.State?, isAgent: Bool, mutedByDefault: Bool, viewType: PeerInfoViewType)
    case personalChannel(sectionId:Int, item: UserInfoPersonalChannel, viewType: PeerInfoViewType)
    case setFirstName(sectionId:Int, text: String, viewType: PeerInfoViewType)
    case setLastName(sectionId:Int, text: String, placeholder: String, viewType: PeerInfoViewType)
    case setNotes(sectionId:Int, note: CachedUserData.Note, placeholder: String, viewType: PeerInfoViewType)
    case setNotesInfo(sectionId:Int, text: String, viewType: PeerInfoViewType)
    case agent(sectionId: Int, index: Int, row: AgentProfileRow, viewType: PeerInfoViewType)
    case about(sectionId:Int, text: String, launchApp: Bool, agentSetup: Bool = false, viewType: PeerInfoViewType)
    case aboutInfo(sectionId:Int, text: String, viewType: PeerInfoViewType)
    case botManager(sectionId:Int, peer: EnginePeer, viewType: PeerInfoViewType)
    case botInviteAttribution(sectionId: Int, isOwner: Bool, peer: EnginePeer?, viewType: PeerInfoViewType)
    case botStarsBalance(sectionId:Int, text: String, viewType: PeerInfoViewType)
    case botTonBalance(sectionId:Int, text: String, viewType: PeerInfoViewType)
    case botPermissionsHeader(sectionId:Int, text: String, viewType: PeerInfoViewType)
    case botPermissionsStatus(sectionId:Int, value: Bool, viewType: PeerInfoViewType)
    case botPermissionsGeo(sectionId:Int, value: Bool, viewType: PeerInfoViewType)
    case botEditUsername(sectionId:Int, text: String, viewType: PeerInfoViewType)
    case botAffiliate(sectionId:Int, text: String, starRefProgram: TelegramStarRefProgram?, viewType: PeerInfoViewType)
    case verifyAccounts(sectionId:Int, verification: BotVerifierSettings, viewType: PeerInfoViewType)
    case botEditIntro(sectionId:Int, viewType: PeerInfoViewType)
    case botEditCommands(sectionId:Int, viewType: PeerInfoViewType)
    case botEditSettings(sectionId:Int, viewType: PeerInfoViewType)
    case botEditInfo(sectionId:Int, viewType: PeerInfoViewType)
    case bio(sectionId:Int, text: String, PeerEquatable, viewType: PeerInfoViewType)
    case birthday(sectionId:Int, text: String, Bool, viewType: PeerInfoViewType)
    case scam(sectionId:Int, title: String, text: String, viewType: PeerInfoViewType)
    case unofficialWarning(sectionId:Int, text: String, viewType: PeerInfoViewType)
    case phoneNumber(sectionId:Int, index: Int, value: PhoneNumberWithLabel, canCopy: Bool, viewType: PeerInfoViewType)
    case notes(sectionId:Int, index: Int, value: CachedUserData.Note, viewType: PeerInfoViewType)
    case peerId(sectionId:Int, value: String, viewType: PeerInfoViewType)
    case userName(sectionId:Int, value: [UserInfoAddress], viewType: PeerInfoViewType)
    case verifiedInfo(sectionId: Int, value: PeerVerification, viewType: PeerInfoViewType)
    case businessLocation(sectionId:Int, peer: EnginePeer, businessLocation: TelegramBusinessLocation, viewType: PeerInfoViewType)
    case businessHours(sectionId:Int, peer: EnginePeer, businessHours: TelegramBusinessHours, revealed: Bool, displayMyZone: Bool, viewType: PeerInfoViewType)
    case reportReaction(sectionId: Int, value: MessageId, viewType: PeerInfoViewType)
    case botProfileWidget(sectionId: Int, widget: BotProfileWidget, viewType: PeerInfoViewType)
    case addContact(sectionId:Int, viewType: PeerInfoViewType)
    case botInvite(sectionId: Int, viewType: PeerInfoViewType)
    case botAddToGroup(sectionId: Int, viewType: PeerInfoViewType)
    case botAddToGroupInfo(sectionId: Int, viewType: PeerInfoViewType)
    case botAddToCommunity(sectionId: Int, viewType: PeerInfoViewType)
    case botAddToCommunityInfo(sectionId: Int, viewType: PeerInfoViewType)
    case botLinkedCommunity(sectionId: Int, peer: Peer, viewType: PeerInfoViewType)
    case botRemoveFromCommunity(sectionId: Int, communityId: PeerId, viewType: PeerInfoViewType)
    case suggestBirthday(sectionId:Int, string: String, nextType: PeerInfoInteractedType, viewType: PeerInfoViewType)
    case setPhoto(sectionId:Int, string: String, type: UserInfoArgumentsSetPhotoType, nextType: PeerInfoInteractedType, viewType: PeerInfoViewType)
    case resetPhoto(sectionId:Int, string: String, image: TelegramMediaImage, user: TelegramUser, viewType: PeerInfoViewType)
    case setPhotoInfo(sectionId:Int, string: String, viewType: PeerInfoViewType)
    case block(sectionId:Int, peer: Peer, blocked: Bool, isBot: Bool, viewType: PeerInfoViewType)
    case deleteContact(sectionId: Int, viewType: PeerInfoViewType)
    case encryptionKey(sectionId: Int, identicon: SecretChatKeyIdenticon?, viewType: PeerInfoViewType)
    case media(sectionId: Int, controller: PeerMediaControllerHandle, isVisible: Bool, viewType: PeerInfoViewType)
    case section(sectionId:Int)
    
    var viewType: PeerInfoViewType {
        switch self {
        case .info(_, _, _, _, _, _, _, _, let viewType):
            return viewType
        case .personalChannel(_, _, let viewType):
            return viewType
        case .setFirstName(_, _, let viewType):
            return viewType
        case .setLastName(_, _, _, let viewType):
            return viewType
        case .setNotes(_, _, _, let viewType):
            return viewType
        case .setNotesInfo(_, _, let viewType):
            return viewType
        case let .agent(_, _, _, viewType):
            return viewType
        case .about(_, _, _, _, let viewType):
            return viewType
        case .aboutInfo(_, _, let viewType):
            return viewType
        case .botInviteAttribution(_, _, _, let viewType), .botManager(_, _, let viewType):
            return viewType
        case .botStarsBalance(_, _, let viewType):
            return viewType
        case .botTonBalance(_, _, let viewType):
            return viewType
        case .botPermissionsHeader(_, _, let viewType):
            return viewType
        case .botPermissionsStatus(_, _, let viewType):
            return viewType
        case .botPermissionsGeo(_, _, let viewType):
            return viewType
        case .botEditUsername(_, _, let viewType):
            return viewType
        case .botAffiliate(_, _, _, let viewType):
            return viewType
        case .verifyAccounts(_, _, let viewType):
            return viewType
        case .botEditIntro(_, let viewType):
            return viewType
        case .botEditCommands(_, let viewType):
            return viewType
        case .botEditSettings(_, let viewType):
            return viewType
        case .botEditInfo(_, let viewType):
            return viewType
        case .bio(_, _, _, let viewType):
            return viewType
        case .birthday(_, _, _, let viewType):
            return viewType
        case .scam(_, _, _, let viewType):
            return viewType
        case .unofficialWarning(_, _, let viewType):
            return viewType
        case .phoneNumber(_, _, _, _, let viewType):
            return viewType
        case .notes(_, _, _, let viewType):
            return viewType
        case .peerId(_, _, let viewType):
            return viewType
        case .userName(_, _, let viewType):
            return viewType
        case .verifiedInfo(_, _, let viewType):
            return viewType
        case .businessLocation(_, _, _, let viewType):
            return viewType
        case .businessHours(_, _, _, _, _, let viewType):
            return viewType
        case .reportReaction(_,_, let viewType):
            return viewType
        case .addContact(_, let viewType):
            return viewType
        case .botProfileWidget(_, _, let viewType):
            return viewType
        case .botInvite(_, let viewType):
            return viewType
        case .botAddToGroup(_, let viewType):
            return viewType
        case .botAddToGroupInfo(_, let viewType):
            return viewType
        case .botAddToCommunity(_, let viewType):
            return viewType
        case .botAddToCommunityInfo(_, let viewType):
            return viewType
        case .botLinkedCommunity(_, _, let viewType):
            return viewType
        case .botRemoveFromCommunity(_, _, let viewType):
            return viewType
        case .suggestBirthday(_, _, _, let viewType):
            return viewType
        case .setPhoto(_, _, _, _, let viewType):
            return viewType
        case .resetPhoto(_, _, _, _, let viewType):
            return viewType
        case .setPhotoInfo(_, _, let viewType):
            return viewType
        case .block(_, _, _, _, let viewType):
            return viewType
        case .deleteContact(_, let viewType):
            return viewType
        case .encryptionKey(_, _, let viewType):
            return viewType
        case .media(_, _, _, let viewType):
            return viewType
        case .section(_):
            return .legacy
        }
    }
    
    func withUpdatedViewType(_ viewType: PeerInfoViewType) -> UserInfoEntry {
        switch self {
        case let .info(sectionId, peerView, editable, updatingPhotoState, stories, savedMusic, isAgent, mutedByDefault, _): return .info(sectionId: sectionId, peerView: peerView, editable: editable, updatingPhotoState: updatingPhotoState, stories: stories, savedMuicProfileState: savedMusic, isAgent: isAgent, mutedByDefault: mutedByDefault, viewType: viewType)
        case let .personalChannel(sectionId, item, _): return .personalChannel(sectionId: sectionId, item: item, viewType: viewType)
        case let .setFirstName(sectionId, text, _): return .setFirstName(sectionId: sectionId, text: text, viewType: viewType)
        case let .setLastName(sectionId, text, placeholder, _): return .setLastName(sectionId: sectionId, text: text, placeholder: placeholder, viewType: viewType)
        case let .setNotes(sectionId, note, placeholder, _): return .setNotes(sectionId: sectionId, note: note, placeholder: placeholder, viewType: viewType)
        case let .setNotesInfo(sectionId, text, _): return .setNotesInfo(sectionId: sectionId, text: text, viewType: viewType)
        case let .botStarsBalance(sectionId, text, _): return .botStarsBalance(sectionId: sectionId, text: text, viewType: viewType)
        case let .botTonBalance(sectionId, text, _): return .botTonBalance(sectionId: sectionId, text: text, viewType: viewType)
        case let .botPermissionsHeader(sectionId, text, _): return .botPermissionsHeader(sectionId: sectionId, text: text, viewType: viewType)
        case let .botPermissionsStatus(sectionId, value, _): return .botPermissionsStatus(sectionId: sectionId, value: value, viewType: viewType)
        case let .botPermissionsGeo(sectionId, value, _): return .botPermissionsGeo(sectionId: sectionId, value: value, viewType: viewType)
        case let .botEditUsername(sectionId, text, _): return .botEditUsername(sectionId: sectionId, text: text, viewType: viewType)
        case let .botAffiliate(sectionId, text, starRefProgram, _): return .botAffiliate(sectionId: sectionId, text: text, starRefProgram: starRefProgram, viewType: viewType)
        case let .verifyAccounts(sectionId, verification, _): return .verifyAccounts(sectionId: sectionId, verification: verification, viewType: viewType)
        case let .botEditIntro(sectionId, _): return .botEditIntro(sectionId: sectionId, viewType: viewType)
        case let .botEditCommands(sectionId, _): return .botEditCommands(sectionId: sectionId, viewType: viewType)
        case let .botEditSettings(sectionId, _): return .botEditSettings(sectionId: sectionId, viewType: viewType)
        case let .botEditInfo(sectionId, _): return .botEditInfo(sectionId: sectionId, viewType: viewType)
        case let .agent(sectionId, index, row, _): return .agent(sectionId: sectionId, index: index, row: row, viewType: viewType)
        case let .about(sectionId, text, launchApp, agentSetup, _): return .about(sectionId: sectionId, text: text, launchApp: launchApp, agentSetup: agentSetup, viewType: viewType)
        case let .aboutInfo(sectionId, text, _): return .aboutInfo(sectionId: sectionId, text: text, viewType: viewType)
        case let .botInviteAttribution(sectionId, isOwner, peer, _): return .botInviteAttribution(sectionId: sectionId, isOwner: isOwner, peer: peer, viewType: viewType)
        case let .botManager(sectionId, peer, _): return .botManager(sectionId: sectionId, peer: peer, viewType: viewType)
        case let .bio(sectionId, text, peer, _): return .bio(sectionId: sectionId, text: text, peer, viewType: viewType)
        case let .birthday(sectionId, text, peer, _): return .birthday(sectionId: sectionId, text: text, peer, viewType: viewType)
        case let .scam(sectionId, title, text, _): return .scam(sectionId: sectionId, title: title, text: text, viewType: viewType)
        case let .unofficialWarning(sectionId, text, _): return .unofficialWarning(sectionId: sectionId, text: text, viewType: viewType)
        case let .phoneNumber(sectionId, index, value, canCopy, _): return .phoneNumber(sectionId: sectionId, index: index, value: value, canCopy: canCopy, viewType: viewType)
        case let .notes(sectionId, index, value, _): return .notes(sectionId: sectionId, index: index, value: value, viewType: viewType)
        case let .userName(sectionId, value, _): return .userName(sectionId: sectionId, value: value, viewType: viewType)
        case let .verifiedInfo(sectionId, value, _): return .verifiedInfo(sectionId: sectionId, value: value, viewType: viewType)
        case let .peerId(sectionId, value, _): return .peerId(sectionId: sectionId, value: value, viewType: viewType)
        case let .businessLocation(sectionId, peer, location, _): return .businessLocation(sectionId: sectionId, peer: peer, businessLocation: location, viewType: viewType)
        case let .businessHours(sectionId, peer, businessHours, revealed, displayMyZone, _): return .businessHours(sectionId: sectionId, peer: peer, businessHours: businessHours, revealed: revealed, displayMyZone: displayMyZone, viewType: viewType)
        case let .reportReaction(sectionId, value, _): return .reportReaction(sectionId: sectionId, value: value, viewType: viewType)
        case let .addContact(sectionId, _): return .addContact(sectionId: sectionId, viewType: viewType)
        case let .botProfileWidget(sectionId, widget, _): return .botProfileWidget(sectionId: sectionId, widget: widget, viewType: viewType)
        case let .botInvite(sectionId, _): return .botInvite(sectionId: sectionId, viewType: viewType)
        case let .botAddToGroup(sectionId, _): return .botAddToGroup(sectionId: sectionId, viewType: viewType)
        case let .botAddToGroupInfo(sectionId, _): return .botAddToGroupInfo(sectionId: sectionId, viewType: viewType)
        case let .botAddToCommunity(sectionId, _): return .botAddToCommunity(sectionId: sectionId, viewType: viewType)
        case let .botAddToCommunityInfo(sectionId, _): return .botAddToCommunityInfo(sectionId: sectionId, viewType: viewType)
        case let .botLinkedCommunity(sectionId, peer, _): return .botLinkedCommunity(sectionId: sectionId, peer: peer, viewType: viewType)
        case let .botRemoveFromCommunity(sectionId, communityId, _): return .botRemoveFromCommunity(sectionId: sectionId, communityId: communityId, viewType: viewType)
        case let .suggestBirthday(sectionId, string, nextType, _): return .suggestBirthday(sectionId: sectionId, string: string, nextType: nextType, viewType: viewType)
        case let .setPhoto(sectionId, string, type, nextType, _): return .setPhoto(sectionId: sectionId, string: string, type: type, nextType: nextType, viewType: viewType)
        case let .resetPhoto(sectionId, string, image, user, _): return .resetPhoto(sectionId: sectionId, string: string, image: image, user: user, viewType: viewType)
        case let .setPhotoInfo(sectionId, string, viewType): return .setPhotoInfo(sectionId: sectionId, string: string, viewType: viewType)
        case let .block(sectionId, peer, blocked, isBot, _): return .block(sectionId: sectionId, peer: peer, blocked: blocked, isBot: isBot, viewType: viewType)
        case let .deleteContact(sectionId, _): return .deleteContact(sectionId: sectionId, viewType: viewType)
        case let .encryptionKey(sectionId, identicon, _): return .encryptionKey(sectionId: sectionId, identicon: identicon, viewType: viewType)
        case let .media(sectionId, controller, isVisible, _): return .media(sectionId: sectionId, controller: controller, isVisible: isVisible, viewType: viewType)
        case .section: return self
        }
    }
    
    var stableId: PeerInfoEntryStableId {
        if case let .agent(_, _, row, _) = self {
            return AgentProfileEntryStableId(value: row.id)
        }
        return IntPeerInfoEntryStableId(value: self.stableIndex)
    }
    
    func isEqual(to: PeerInfoEntry) -> Bool {
        guard let entry = to as? UserInfoEntry else {
            return false
        }
        
        switch self {
        case let .info(lhsSectionId, lhsPeerView, lhsEditable, lhsUpdatingPhotoState, lhsStories, lhsSavedMusic, lhsIsAgent, lhsMutedByDefault, lhsViewType):
            switch entry {
            case let .info(rhsSectionId, rhsPeerView, rhsEditable, rhsUpdatingPhotoState, rhsStories, rhsSavedMusic, rhsIsAgent, rhsMutedByDefault, rhsViewType):
                
                if lhsIsAgent != rhsIsAgent {
                    return false
                }
                if lhsSectionId != rhsSectionId {
                    return false
                }
                if lhsMutedByDefault != rhsMutedByDefault {
                    return false
                }
                if lhsViewType != rhsViewType {
                    return false
                }
                if lhsUpdatingPhotoState != rhsUpdatingPhotoState {
                    return false
                }
                if lhsEditable != rhsEditable {
                    return false
                }
                if lhsStories != rhsStories {
                    return false
                }
                if lhsSavedMusic != rhsSavedMusic {
                    return false
                }
                let lhsPeer = peerViewMainPeer(lhsPeerView)
                let lhsCachedData = lhsPeerView.cachedData
                let lhsNotificationSettings = lhsPeerView.notificationSettings

                let rhsPeer = peerViewMainPeer(rhsPeerView)
                let rhsCachedData = rhsPeerView.cachedData
                let rhsNotificationSettings = rhsPeerView.notificationSettings
                if let lhsPeer = lhsPeer, let rhsPeer = rhsPeer {
                    if !lhsPeer.isEqual(rhsPeer) {
                        return false
                    }
                } else if (lhsPeer != nil) != (rhsPeer != nil) {
                    return false
                }
                
                if let lhsNotificationSettings = lhsNotificationSettings, let rhsNotificationSettings = rhsNotificationSettings {
                    if !lhsNotificationSettings.isEqual(to: rhsNotificationSettings) {
                        return false
                    }
                } else if (lhsNotificationSettings != nil) != (rhsNotificationSettings != nil) {
                    return false
                }
                
                if let lhsCachedData = lhsCachedData, let rhsCachedData = rhsCachedData {
                    if !lhsCachedData.isEqual(to: rhsCachedData) {
                        return false
                    }
                } else if (lhsCachedData != nil) != (rhsCachedData != nil) {
                    return false
                }
                return true
            default:
                return false
            }
        case let .personalChannel(sectionId, item, viewType):
            if case .personalChannel(sectionId, item, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .setFirstName(sectionId, text, viewType):
            switch entry {
            case .setFirstName(sectionId, text, viewType):
                return true
            default:
                return false
            }
        case let .setLastName(sectionId, text, placeholder, viewType):
            switch entry {
            case .setLastName(sectionId, text, placeholder, viewType):
                return true
            default:
                return false
            }
        case let .setNotes(sectionId, text, placeholder, viewType):
            switch entry {
            case .setNotes(sectionId, text, placeholder, viewType):
                return true
            default:
                return false
            }
        case let .setNotesInfo(sectionId, text, viewType):
            switch entry {
            case .setNotesInfo(sectionId, text, viewType):
                return true
            default:
                return false
            }
        case let .botStarsBalance(sectionId, text, viewType):
            switch entry {
            case .botStarsBalance(sectionId, text, viewType):
                return true
            default:
                return false
            }
        case let .botTonBalance(sectionId, text, viewType):
            switch entry {
            case .botTonBalance(sectionId, text, viewType):
                return true
            default:
                return false
            }
        case let .botPermissionsHeader(sectionId, text, viewType):
            switch entry {
            case .botPermissionsHeader(sectionId, text, viewType):
                return true
            default:
                return false
            }
        case let .botPermissionsStatus(sectionId, value, viewType):
            switch entry {
            case .botPermissionsStatus(sectionId, value, viewType):
                return true
            default:
                return false
            }
        case let .botPermissionsGeo(sectionId, value, viewType):
            switch entry {
            case .botPermissionsGeo(sectionId, value, viewType):
                return true
            default:
                return false
            }
        case let .botEditUsername(sectionId, text, viewType):
            switch entry {
            case .botEditUsername(sectionId, text, viewType):
                return true
            default:
                return false
            }
        case let .botAffiliate(sectionId, text, starRefProgram, viewType):
            switch entry {
            case .botAffiliate(sectionId, text, starRefProgram, viewType):
                return true
            default:
                return false
            }
        case let .verifyAccounts(sectionId, text, viewType):
            switch entry {
            case .verifyAccounts(sectionId, text, viewType):
                return true
            default:
                return false
            }
        case let .botEditIntro(sectionId, viewType):
            switch entry {
            case .botEditIntro(sectionId, viewType):
                return true
            default:
                return false
            }
        case let .botEditCommands(sectionId, viewType):
            switch entry {
            case .botEditCommands(sectionId, viewType):
                return true
            default:
                return false
            }
        case let .botEditSettings(sectionId, viewType):
            switch entry {
            case .botEditSettings(sectionId, viewType):
                return true
            default:
                return false
            }
        case let .botEditInfo(sectionId, viewType):
            switch entry {
            case .botEditInfo(sectionId, viewType):
                return true
            default:
                return false
            }
        case let .agent(sectionId, index, row, viewType):
            if case .agent(sectionId, index, row, viewType) = entry { return true }
            return false
        case let .about(sectionId, text, launchLink, agentSetup, viewType):
            switch entry {
            case .about(sectionId, text, launchLink, agentSetup, viewType):
                return true
            default:
                return false
            }
        case let .aboutInfo(sectionId, text, viewType):
            switch entry {
            case .aboutInfo(sectionId, text, viewType):
                return true
            default:
                return false
            }
        case let .botInviteAttribution(sectionId, isOwner, peer, viewType):
            if case .botInviteAttribution(sectionId, isOwner, peer, viewType) = entry {
                return true
            }
            return false
        case let .botManager(sectionId, peer, viewType):
            switch entry {
            case .botManager(sectionId, peer, viewType):
                return true
            default:
                return false
            }
        case let .bio(sectionId, text, peer, viewType):
            switch entry {
            case .bio(sectionId, text, peer, viewType):
                return true
            default:
                return false
            }
        case let .birthday(sectionId, text, peer, viewType):
            switch entry {
            case .birthday(sectionId, text, peer, viewType):
                return true
            default:
                return false
            }
        case let .scam(sectionId, title, text, viewType):
            switch entry {
            case .scam(sectionId, title, text, viewType):
                return true
            default:
                return false
            }
        case let .unofficialWarning(sectionId, text, viewType):
            switch entry {
            case .unofficialWarning(sectionId, text, viewType):
                return true
            default:
                return false
            }
        case let .phoneNumber(sectionid, index, value, canCopy, viewType):
            switch entry {
            case .phoneNumber(sectionid, index, value, canCopy, viewType):
                return true
            default:
                return false
            }
        case let .notes(sectionid, index, value, viewType):
            switch entry {
            case .notes(sectionid, index, value, viewType):
                return true
            default:
                return false
            }
        case let .userName(sectionId, value, viewType):
            switch entry {
            case .userName(sectionId, value, viewType):
                return true
            default:
                return false
            }
        case let .verifiedInfo(sectionId, value, viewType):
            switch entry {
            case .verifiedInfo(sectionId, value, viewType):
                return true
            default:
                return false
            }
        case let .peerId(sectionId, value, viewType):
            switch entry {
            case .peerId(sectionId, value, viewType):
                return true
            default:
                return false
            }
        case let .businessLocation(sectionId, peer, location, viewType):
            switch entry {
            case .businessLocation(sectionId, peer: peer, businessLocation: location, viewType):
                return true
            default:
                return false
            }
        case let .businessHours(sectionId, peer, businessHours, revealed, displayMyZone, viewType):
            switch entry {
            case .businessHours(sectionId, peer, businessHours, revealed, displayMyZone, viewType):
                return true
            default:
                return false
            }
        case let .reportReaction(sectionId, value, viewType):
            switch entry {
            case .reportReaction(sectionId, value, viewType):
                return true
            default:
                return false
            }
        case let .botProfileWidget(sectionId, widget, viewType):
            if case .botProfileWidget(sectionId, widget, viewType) = entry {
                return true
            }
            return false
        case let .botInvite(sectionId, viewType):
            if case .botInvite(sectionId, viewType) = entry {
                return true
            }
            return false
        case let .botAddToGroup(sectionId, viewType):
            switch entry {
            case .botAddToGroup(sectionId, viewType):
                return true
            default:
                return false
            }
        case let .botAddToGroupInfo(sectionId, viewType):
            switch entry {
            case .botAddToGroupInfo(sectionId, viewType):
                return true
            default:
                return false
            }
        case let .botAddToCommunity(sectionId, viewType):
            switch entry {
            case .botAddToCommunity(sectionId, viewType):
                return true
            default:
                return false
            }
        case let .botAddToCommunityInfo(sectionId, viewType):
            switch entry {
            case .botAddToCommunityInfo(sectionId, viewType):
                return true
            default:
                return false
            }
        case let .botLinkedCommunity(sectionId, lhsPeer, viewType):
            switch entry {
            case .botLinkedCommunity(sectionId, let rhsPeer, viewType):
                return lhsPeer.isEqual(rhsPeer)
            default:
                return false
            }
        case let .botRemoveFromCommunity(sectionId, communityId, viewType):
            switch entry {
            case .botRemoveFromCommunity(sectionId, communityId, viewType):
                return true
            default:
                return false
            }
        case let .addContact(sectionId, viewType):
            switch entry {
            case .addContact(sectionId, viewType):
                return true
            default:
                return false
            }
        case let .suggestBirthday(sectionId, string, nextType, viewType):
            switch entry {
            case .suggestBirthday(sectionId, string, nextType, viewType):
                return true
            default:
                return false
            }
        case let .setPhoto(sectionId, string, type, nextType, viewType):
            switch entry {
            case .setPhoto(sectionId, string, type, nextType, viewType):
                return true
            default:
                return false
            }
        case let .resetPhoto(sectionId, string, image, user, viewType):
            switch entry {
            case .resetPhoto(sectionId, string, image, user, viewType):
                return true
            default:
                return false
            }
        case let .setPhotoInfo(sectionId, string, viewType):
            switch entry {
            case .setPhotoInfo(sectionId, string, viewType):
                return true
            default:
                return false
            }
        case let .block(sectionId, lhsPeer, isBlocked, isBot, viewType):
            switch entry {
            case .block(sectionId, let rhsPeer, isBlocked, isBot, viewType):
                return lhsPeer.isEqual(rhsPeer)
            default:
                return false
            }
        case let .deleteContact(sectionId, viewType):
            switch entry {
            case .deleteContact(sectionId, viewType):
                return true
            default:
                return false
            }
        case let .encryptionKey(sectionId, identicon, viewType):
            switch entry {
            case .encryptionKey(sectionId, identicon, viewType):
                return true
            default:
                return false
            }
        case let .media(sectionId, _, isVisible, viewType):
            switch entry {
            case .media(sectionId, _, isVisible, viewType):
                return true
            default:
                return false
            }
        case let .section(lhsId):
            switch entry {
            case let .section(rhsId):
                return lhsId == rhsId
            default:
                return false
            }
        }
    }
    
    private var stableIndex: Int {
        switch self {
        case .info:
            return 100
        case .personalChannel:
            return 102
        case .setFirstName:
            return 103
        case .setLastName:
            return 104
        case .setNotes:
            return 105
        case .setNotesInfo:
            return 106
        case .botEditUsername:
            return 107
        case .botAffiliate:
            return 108
        case .verifyAccounts:
            return 109
        case .botStarsBalance:
            return 110
        case .botTonBalance:
            return 111
        case .botPermissionsHeader:
            return 112
        case .botPermissionsStatus:
            return 113
        case .botPermissionsGeo:
            return 114
        case .botEditIntro:
            return 115
        case .botEditCommands:
            return 116
        case .botEditSettings:
            return 117
        case .botEditInfo:
            return 118
        case .userName:
            return 119
        case .unofficialWarning:
            return 99
        case .scam:
            return 120
        case let .agent(_, index, _, _):
            return 200 + index
        case .about:
            return 121
        case .aboutInfo:
            return 122
        case let .botInviteAttribution(_, isOwner, _, _):
            return isOwner ? 167 : 166
        case .botManager:
            return 160
        case .bio:
            return 123
        case .phoneNumber:
            return 124
        case .birthday:
            return 125
        case .peerId:
            return 126
        case .notes:
            return 127
        case .businessHours:
            return 128
        case .businessLocation:
            return 129
        case .botProfileWidget:
            return 101
        case .botInvite:
            return 165
        case .botAddToGroup:
            return 131
        case .botAddToGroupInfo:
            return 132
        case .botAddToCommunity:
            return 161
        case .botAddToCommunityInfo:
            return 162
        case .botLinkedCommunity:
            return 163
        case .botRemoveFromCommunity:
            return 164
        case .addContact:
            return 139
        case .encryptionKey:
            return 143
        case .suggestBirthday:
            return 145
        case let .setPhoto(_, _, type, _, _):
            return 146 + type.rawValue
        case .resetPhoto:
            return 150
        case .setPhotoInfo:
            return 151
        case .block:
            return 154
        case .reportReaction:
            return 155
        case .deleteContact:
            return 157
        case .verifiedInfo:
            return 158
        case .media:
            return 159
        case let .section(id):
            return (id + 1) * 1000 - id
        }
    }
    
    private var sortIndex:Int {
        switch self {
        case let .info(sectionId, _, _, _, _, _, _, _, _):
            return (sectionId * 1000) + stableIndex
        case let .personalChannel(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .setFirstName(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .setLastName(sectionId, _, _, _):
            return (sectionId * 1000) + stableIndex
        case let .setNotes(sectionId, _, _, _):
            return (sectionId * 1000) + stableIndex
        case let .setNotesInfo(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .botEditUsername(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .botAffiliate(sectionId, _, _, _):
            return (sectionId * 1000) + stableIndex
        case let .verifyAccounts(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .botStarsBalance(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .botTonBalance(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .botPermissionsHeader(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .botPermissionsStatus(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .botPermissionsGeo(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .botEditIntro(sectionId, _):
            return (sectionId * 1000) + stableIndex
        case let .botEditCommands(sectionId, _):
            return (sectionId * 1000) + stableIndex
        case let .botEditSettings(sectionId, _):
            return (sectionId * 1000) + stableIndex
        case let .botEditInfo(sectionId, _):
            return (sectionId * 1000) + stableIndex
        case let .agent(sectionId, _, _, _):
            return (sectionId * 1000) + stableIndex
        case let .about(sectionId, _, _, _, _):
            return (sectionId * 1000) + 123
        case let .aboutInfo(sectionId, _, _):
            return (sectionId * 1000) + 127
        case let .botInviteAttribution(sectionId, _, _, _), let .botManager(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .bio(sectionId, _, _, _):
            return (sectionId * 1000) + 124
        case let .birthday(sectionId, _, _, _):
            return (sectionId * 1000) + 121
        case let .phoneNumber(sectionId, _, _, _, _):
            return (sectionId * 1000) + 119
        case let .notes(sectionId, _, _, _):
            return (sectionId * 1000) + 125
        case let .userName(sectionId, _, _):
            return (sectionId * 1000) + 120
        case let .verifiedInfo(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .peerId(sectionId, _, _):
            return (sectionId * 1000) + 126
        case let .businessHours(sectionId, _, _, _, _, _):
            return (sectionId * 1000) + stableIndex
        case let .businessLocation(sectionId, _, _, _):
            return (sectionId * 1000) + stableIndex
        case let .reportReaction(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .scam(sectionId, _, _, _):
            return (sectionId * 1000) + 122
        case let .unofficialWarning(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .botProfileWidget(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .botInvite(sectionId, _):
            return (sectionId * 1000) + stableIndex
        case let .botAddToGroup(sectionId, _):
            return (sectionId * 1000) + stableIndex
        case let .botAddToGroupInfo(sectionId, _):
            return (sectionId * 1000) + stableIndex
        case let .botAddToCommunity(sectionId, _):
            return (sectionId * 1000) + stableIndex
        case let .botAddToCommunityInfo(sectionId, _):
            return (sectionId * 1000) + stableIndex
        case let .botLinkedCommunity(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .botRemoveFromCommunity(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .addContact(sectionId, _):
            return (sectionId * 1000) + stableIndex
        case let .encryptionKey(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .suggestBirthday(sectionId, _, _, _):
            return (sectionId * 1000) + stableIndex
        case let .setPhoto(sectionId, _, _, _, _):
            return (sectionId * 1000) + stableIndex
        case let .resetPhoto(sectionId, _, _, _, _):
            return (sectionId * 1000) + stableIndex
        case let .setPhotoInfo(sectionId, _, _):
            return (sectionId * 1000) + stableIndex
        case let .block(sectionId, _, _, _, _):
            return (sectionId * 1000) + stableIndex
        case let .deleteContact(sectionId, _):
            return (sectionId * 1000) + stableIndex
        case let .media(sectionId, _, _, _):
            return (sectionId * 1000) + stableIndex
        case let .section(id):
            return (id + 1) * 1000 - id
        }
        
    }
    
    func isOrderedBefore(_ entry: PeerInfoEntry) -> Bool {
        if let block = entry as? PeerInfoLoomRowsEntry, let first = block.rows.first {
            return isOrderedBefore(first)
        }
        guard let other = entry as? UserInfoEntry else {
            return false
        }
        
        return self.sortIndex < other.sortIndex
    }
    
    
    
    func item<C: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<C>) -> HostedRowItem {
        return item(initialSize: initialSize, arguments: arguments, contactEditTheme: nil)
    }

    func item<C: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<C>, contactEditTheme: PeerInfoRowTheme?) -> HostedRowItem {
        let actionStyle = contactEditTheme.map { ControlStyle(font: blueActionButton.font, foregroundColor: $0.accentColor) } ?? blueActionButton
        var actionCardTheme: PeerInfoRowTheme {
            return .init(cardLayout: PeerInfoCardAppearance.cardLayout)
        }
        let arguments = arguments as! UserInfoArguments<Context>
        var state:UserInfoState {
            return arguments.state as! UserInfoState
        }
        
        switch self {
        case let .info(_, peerView, editable, updatingPhotoState, stories, savedMusic, isAgent, mutedByDefault, viewType):
            return PeerInfoProfileHeader(initialSize, stableId:stableId.hashValue, context: arguments.context, arguments: arguments, peerView: peerView, threadData: nil, threadId: nil, stories: stories, viewType: viewType, editing: editable, updatingPhotoState: updatingPhotoState, updatePhoto: { image, control in
                arguments.updateContactPhoto(image, control: control, type: .set)
            }, giftsContext: arguments.getStarGiftsContext?(), savedMusic: savedMusic, profileSavedMusic: arguments.getSavedMusicContext?(), isAgent: isAgent, mutedByDefault: mutedByDefault)
        case let .personalChannel(_, item, viewType):
            return PersonalChannelRowItem(initialSize, stableId: stableId.hashValue, context: arguments.context, item: item, viewType: viewType, action: {
                arguments.openPersonalChannel(item)
            })
        case .setFirstName, .setLastName:
            return PeerInfoLoomEditEntry.fieldItem(initialSize, stableId: stableId.hashValue, field: editField,
                                                   arguments: arguments, editTheme: contactEditTheme)
        case let .setNotes(_, note, placeholder, viewType):
            
            let attrs = chatTextAttributes(from: TextEntitiesMessageAttribute(entities: note.entities), associatedMedia: [:])
            let inputState = ChatTextInputState(inputText: note.text, selectionRange: note.text.length ..< note.text.length, attributes: attrs)
            
            return InputTextDataRowItem(initialSize, stableId: stableIndex, context: arguments.context, state: inputState.textInputState(), viewType: viewType, inputPlaceholder: placeholder, canMakeTransformations: true, filter: { $0 }, updateState: { updated in
                let textState = updated.textInputState()
                let text = textState.inputText
                let entities = textState.messageTextEntities()
                arguments.updateEditingNames(firstName: state.editingState?.editingFirstName, lastName: state.editingState?.editingLastName, notes: .init(text: text, entities: entities))
            }, limit: 128, hasEmoji: true, allowsContentMutation: arguments.profileEditAllowsContentMutation, customTheme: contactEditTheme)
        case let .setNotesInfo(_, text, viewType):
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: .markdown(text, linkHandler: { _ in }),
                                                viewType: viewType, textColor: contactEditTheme?.grayTextColor ?? theme.colors.listGrayText)
        case let .botEditUsername(_, text, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.botEditUsername, icon: theme.icons.peerInfoBotUsername, type: .nextContext("@\(text)"), viewType: viewType, action: arguments.openEditBotUsername)
        case let .botAffiliate(_, text, starRefProgram, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.botAffiliate, icon: TelegramThemeHooks.shared.image(.iconBotAffiliate).precomposed(flipVertical: true), type: .nextContext(text), viewType: viewType, action: {
                arguments.openAffiliate(starRefProgram: starRefProgram)
            }, customTheme: state.editingState == nil ? actionCardTheme : nil)
        case let .verifyAccounts(_, verification, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.verifyAccounts, icon: TelegramThemeHooks.shared.image(.iconPeerInfoVerifyAccounts).precomposed(theme.colors.accent, flipVertical: true), type: .nextContext(""), viewType: viewType, action: {
                arguments.openVerifyAccounts(verification)
            })
        case let .botStarsBalance(_, text, viewType):
            let icon = generateStarBalanceIcon(text)
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.botEditStarsBalanceNew, icon: theme.icons.peerInfoStarsBalance, type: .nextImage(icon), viewType: viewType, action: arguments.openStarsBalance, customTheme: actionCardTheme)
        case let .botTonBalance(_, text, viewType):
            let icon = generateTonBalanceIcon(text)
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.botEditTonBalance, icon: theme.icons.peerInfoTonBalance, type: .nextImage(icon), viewType: viewType, action: arguments.openTonBalance, customTheme: actionCardTheme)
        case let .botPermissionsHeader(_, text, viewType):
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: .plain(text), viewType: viewType)
        case let .botPermissionsStatus(_, value, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.botPermissionsStatus, icon: TelegramThemeHooks.shared.image(.iconPeerInfoBotStatus).precomposed(flipVertical: true), type: .switchable(value), viewType: viewType, action: {
                arguments.togglePermissionsStatus()
            }, customTheme: state.editingState == nil ? actionCardTheme : nil)
        case let .botPermissionsGeo(_, value, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.botPermissionsGeo, icon: TelegramThemeHooks.shared.image(.iconPeerInfoBotLocation).precomposed(flipVertical: true), type: .switchable(value), viewType: viewType, action: {
                arguments.togglePermissionsGeo()
            }, customTheme: state.editingState == nil ? actionCardTheme : nil)
        case let .botEditIntro(_, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.botEditIntro, icon: TelegramThemeHooks.shared.image(.iconPeerInfoBotIntro).precomposed(theme.colors.accent, flipVertical: true), nameStyle: blueActionButton, viewType: viewType, action: {
                arguments.editBot("intro")
            })
        case let .botEditCommands(_, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.botEditCommands, icon: TelegramThemeHooks.shared.image(.iconPeerInfoBotCommands).precomposed(theme.colors.accent, flipVertical: true), nameStyle: blueActionButton, viewType: viewType, action: {
                arguments.editBot("commands")
            })
        case let .botEditSettings(_, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.botEditSettings, icon: TelegramThemeHooks.shared.image(.iconPeerInfoBotSettings).precomposed(theme.colors.accent, flipVertical: true), nameStyle: blueActionButton, viewType: viewType, action: {
                arguments.editBot(nil)
            })
        case let .botEditInfo(_, viewType):
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: .markdown(L.peerInfo.botEditInfo, linkHandler: { _ in
                arguments.openBotfather()
            }), viewType: viewType)
        case let .agent(_, _, row, viewType):
            return row.item(size: initialSize, stableId: stableId.hashValue, viewType: viewType, arguments: arguments,
                            customTheme: actionCardTheme)
        case let .about(_, text, launchApp, agentSetup, viewType):
            if text.isEmpty {
                return TextAndLabelItem(initialSize, stableId: stableId.hashValue, label: "", copyMenuText: "", text: "", context: arguments.context, viewType: viewType, profileStyle: true, canCopy: false, launchApp: agentSetup ? arguments.addAgentProvider : arguments.openApp, launchAppTitle: agentSetup ? L.userInfo.entriesAddAPIKey : nil)
            } else {
                return  TextAndLabelItem(initialSize, stableId:stableId.hashValue, label: L.peerInfo.about, copyMenuText: L.text.copyLabelAbout, text:text, context: arguments.context, viewType: viewType, profileStyle: true, detectLinks: true, openInfo: { peerId, toChat, postId, _ in
                    if toChat {
                        arguments.peerChat(peerId, postId: postId)
                    } else {
                        arguments.peerInfo(peerId)
                    }
                }, hashtag: { hashtag in
                    arguments.context.bindings.globalSearch(hashtag, arguments.peerId, nil)
                }, launchApp: agentSetup ? arguments.addAgentProvider : (launchApp ? arguments.openApp : nil), launchAppTitle: agentSetup ? L.userInfo.entriesAddAPIKey : nil, canTranslate: true)
            }
        case let .aboutInfo(_, text, viewType):
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: .markdown(text, linkHandler: { link in
                LinkHooks.shared.openExternalLink(link, false)
            }), viewType: viewType)
        case let .botInviteAttribution(_, isOwner, peer, viewType):
            let text = isOwner ? L.userInfo.entriesCurrentBotOwner : L.userInfo.entriesInvitedBy
            let attr = NSMutableAttributedString()
            _ = attr.append(string: text, color: theme.colors.grayText, font: .normal(.text))
            if let peer {
                let range = attr.append(string: peer._asPeer().displayTitle, color: theme.colors.accent, font: .normal(.text))
                attr.add(link: ChatHistoryLink.peerInfo(link: "", peerId: peer.id, action: nil, openChat: false, postId: nil, callback: { peerId, _, _, _ in
                    arguments.peerInfo(peerId)
                }), for: range)
            } else {
                _ = attr.append(string: L.userInfo.entriesUnavailable, color: theme.colors.grayText, font: .normal(.text))
            }
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: .attributed(attr), viewType: viewType)
        case let .botManager(_, peer, viewType):
            let managerName = "@\(peer.addressName ?? peer._asPeer().displayTitle)"
            let attr = NSMutableAttributedString()
            _ = attr.append(string: "</> ", color: theme.colors.grayText, font: .normal(.text))
            _ = attr.append(string: L.userInfo.managedBotCreatedBy, color: theme.colors.grayText, font: .normal(.text))
            let linkRange = attr.append(string: managerName, color: theme.colors.accent, font: .normal(.text))
            attr.add(link: ChatHistoryLink.peerInfo(link: "", peerId: peer.id, action: nil, openChat: false, postId: nil, callback: { peerId, toChat, postId, action in
                arguments.peerInfo(peerId)
            }), for: linkRange)
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: .attributed(attr), viewType: viewType)
        case let .bio(_, text, peer, viewType):
            return TextAndLabelItem(initialSize, stableId:stableId.hashValue, label: L.peerInfo.bio, copyMenuText: L.text.copyLabelBio, text:text, context: arguments.context, viewType: viewType, profileStyle: true, detectLinks: true, onlyInApp: !peer.peer.isPremium, openInfo: { peerId, toChat, postId, _ in
                if toChat {
                    arguments.peerChat(peerId, postId: postId)
                } else {
                    arguments.peerInfo(peerId)
                }
            }, hashtag: { value in
                arguments.context.bindings.globalSearch(value, nil, nil)
            }, canTranslate: true)
        case let .verifiedInfo(_, value, viewType):
            let prefix = "\(clown) "
            let prefixLength = prefix.utf16.count
            var descriptionEntities = value.descriptionEntities
            for entity in generateTextEntities(value.description, enabledTypes: [.url]) {
                let hasOverlappingLink = descriptionEntities.contains(where: { current in
                    switch current.type {
                    case .Url, .TextUrl, .Email:
                        return current.range.overlaps(entity.range)
                    default:
                        return false
                    }
                })
                if !hasOverlappingLink {
                    descriptionEntities.append(entity)
                }
            }
            let entities = [MessageTextEntity(range: 0..<2, type: .CustomEmoji(stickerPack: nil, fileId: value.iconFileId))] + descriptionEntities.map {
                MessageTextEntity(range: ($0.range.lowerBound + prefixLength) ..< ($0.range.upperBound + prefixLength), type: $0.type)
            }
            let attr = ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: entities)], for: prefix + value.description, message: nil, context: arguments.context, fontSize: FontSize.text, openInfo: { peerId, _, _, _ in
                arguments.peerInfo(peerId)
            }, textColor: theme.colors.listGrayText, linkColor: theme.colors.listGrayText, underlineLinks: true, isDark: theme.colors.isDark, bubbled: false).mutableCopy() as! NSMutableAttributedString
            InlineStickerItem.apply(to: attr, associatedMedia: [:], entities: entities, isPremium: true)

            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: .attributed(attr), viewType: viewType)
        case let .birthday(_, text, canBirth, viewType):
            return  TextAndLabelItem(initialSize, stableId:stableId.hashValue, label: L.peerInfo.birthday, copyMenuText: L.context.copy, text:text, context: arguments.context, viewType: viewType, profileStyle: true, gift: canBirth ? arguments.giftBirthday : nil, usesBirthdayTextSystem: true)
        case let .phoneNumber(_, _, value, canCopy, viewType):
            var items:[ContextMenuItem] = []
            if value.number.hasPrefix("888") {
                if canCopy {
                    items.append(ContextSeparatorItem())
                }
                items.append(ContextMenuItem(L.peerInfo.phoneAnonymousInfo, handler: {
                    LinkHooks.shared.openExternalLink("https://fragment.com", false)
                }, itemImage: MenuAnimation.menu_show_info.value, removeTail: false, overrideWidth: 200))
            }
            return TextAndLabelItem(initialSize, stableId: stableId.hashValue, label:value.label, copyMenuText: L.text.copyLabelPhoneNumber, text: AppActions.perform(.peerInfoFormatPhoneNumber, arguments.context, value.number) ?? value.number, context: arguments.context, viewType: viewType, profileStyle: true, canCopy: canCopy, _copyToClipboard: {
                
                if value.number.hasPrefix("888") {
                    arguments.openFragment(.phoneNumber(value.number))
                } else {
                    arguments.copy("+\(value.number)")
                }
            }, contextItems: items)
        case let .notes(_, _, value, viewType):
            return TextAndLabelItem(
                initialSize,
                stableId: stableId.hashValue,
                label: L.peerInfo.notesLabel,
                copyMenuText: L.peerInfo.notesCopy,
                text: value.text,
                context: arguments.context,
                viewType: viewType, profileStyle: true,
                openInfo: { peerId, toChat, postId, _ in
                    if toChat {
                        arguments.peerChat(peerId, postId: postId)
                    } else {
                        arguments.peerInfo(peerId)
                    }
                },
                description: L.peerInfo.notesDescription,
                entities: value.entities
            )
        case let .userName(_, value, viewType):
            
            let link = "@\(value[0].username)"
            
            let text: String
            if value.count > 1 {
                text = L.peerInfo.usernamesList("@\(value[0].username)", value.suffix(value.count - 1).map { "@\($0.username)" }.joined(separator: ", "))
            } else {
                text = "@\(value[0].username)"
            }
            
            let interactions = TextViewInteractions()
            interactions.processURL = { link in
                if let link = link as? ChatHistoryInAppLinkValue {
                    let found = value.first(where: {  $0.username == link.link.replacingOccurrences(of: "@", with: "") })
                    if let found {
                        arguments.openFragment(.username(found.username))
                    } else {
                        arguments.copy(link.link)
                    }
                }
            }
            interactions.localizeLinkCopy = LinkHooks.shared.globalLinkExecutor().localizeLinkCopy
            
            return TextAndLabelItem(initialSize, stableId: stableId.hashValue, label: L.peerInfo.username, copyMenuText: L.text.copyLabelUsername, labelColor: theme.colors.text, text: text, context: arguments.context, viewType: viewType, profileStyle: true, profileShowsCopyButton: false, detectLinks: true, isTextSelectable: true, _copyToClipboard: {
                arguments.copy(link)
            }, linkInteractions: interactions, qrCode: { control in
                arguments.openQrStudio(from: control)
            })
        case let .peerId(_, value, viewType):
            return  TextAndLabelItem(initialSize, stableId: stableId.hashValue, label: "PEER ID", copyMenuText: L.text.copyText, text: value, context: arguments.context, viewType: viewType, profileStyle: true, canCopy: true, _copyToClipboard: {
                arguments.copy(value)
            })
        case let .businessLocation(_, peer, location, viewType):
            if location.coordinates == nil {
                return TextAndLabelItem(initialSize, stableId: stableId.hashValue, label: L.peerInfo.businessLocation, copyMenuText: L.text.copy, text: location.address, context: arguments.context, viewType: viewType, profileStyle: true)
            }
            return PeerInfoLocationRowItem(initialSize, stableId: stableId.hashValue, context: arguments.context, location: location, viewType: viewType, open: {
                arguments.openLocation(peer._asPeer(), location)
            })
        case let .businessHours(_, _, businessHours, revealed, displayMyZone, viewType):
            return PeerInfoHoursRowItem(initialSize, stableId: stableId.hashValue, revealed: revealed, businessHours: businessHours, displayLocalTimezone: displayMyZone, viewType: viewType, open: {
                arguments.openHours()
            }, toggleDisplayZoneTime: arguments.toggleDisplayZoneTime)
        case let .reportReaction(_, value, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.reportReaction, nameStyle: redActionButton, type: .none, viewType: viewType, action: {
                arguments.reportReaction(value)
            }, customTheme: actionCardTheme)
        case let .scam(_, title, text, viewType):
            return  TextAndLabelItem(initialSize, stableId:stableId.hashValue, label: title, copyMenuText: L.text.copy, labelColor: theme.colors.redUI, text: text, context: arguments.context, viewType: viewType, profileStyle: true, detectLinks:false)
        case let .unofficialWarning(_, text, viewType):
            return UnofficialWarningItem(initialSize, stableId: stableId.hashValue, text: text, viewType: viewType, customTheme: actionCardTheme)
        case let .botProfileWidget(_, widget, viewType):
            guard let peer = arguments.peer as? TelegramUser else {
                return PeerInfoRowItem(initialSize, height: 0, stableId: stableId.hashValue, viewType: .separator, backgroundColor: .clear)
            }
            return BotProfileWidgetRowItem(initialSize, stableId: stableId.hashValue, context: arguments.context, peer: peer, widget: widget, viewType: viewType, openPeer: { peerId, toChat, postId, action in
                if toChat {
                    confirmLockdownChatNavigation(context: arguments.context, peerId: peerId) {
                        arguments.pushViewController(ChatAdditionController(context: arguments.context, chatLocation: .peer(peerId), focusTarget: .init(messageId: postId), initialAction: action))
                    }
                } else {
                    arguments.peerInfo(peerId)
                }
            })
        case let .botInvite(_, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.userInfo.entriesInviteToBot, icon: NSImage(named: "Icon_Community_AddTo")?.precomposed(theme.colors.accent, flipVertical: true), nameStyle: blueActionButton, type: .none, viewType: viewType, action: {
                if let bot = arguments.peer as? TelegramUser {
                    presentBotInvitePicker(context: arguments.context, window: arguments.context.window, bot: bot)
                }
            }, customTheme: actionCardTheme)
        case let .botAddToGroup(_, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.botAddTo, nameStyle: blueActionButton, type: .none, viewType: viewType, action: {
                arguments.botAddToGroup()
            }, customTheme: actionCardTheme)
        case let .botAddToGroupInfo(_, viewType):
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: L.peerInfo.botAddToInfo, viewType: viewType)
        case let .botAddToCommunity(_, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.userInfo.addBotToCommunity, icon: NSImage(named: "Icon_Community_AddTo")?.precomposed(theme.colors.accent, flipVertical: true), nameStyle: blueActionButton, type: .none, viewType: viewType, action: {
                arguments.addBotToCommunity()
            })
        case let .botAddToCommunityInfo(_, viewType):
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: L.userInfo.addBotToCommunityInfo,
                                                viewType: viewType)
        case let .botLinkedCommunity(_, peer, viewType):
            return PeerInfoLinkedPeerItem(initialSize, stableId: stableId.hashValue, peer: peer, viewType: viewType, action: {
                arguments.openCommunity(peer.id)
            })
        case let .botRemoveFromCommunity(_, communityId, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.userInfo.removeBotFromCommunityButton, nameStyle: redActionButton, type: .none, viewType: viewType, action: {
                arguments.removeBotFromCommunity(communityId)
            })
        case let .addContact(_, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.addContact, nameStyle: blueActionButton, type: .none, viewType: viewType, action: {
                arguments.addContact()
            }, customTheme: actionCardTheme)
        case let .encryptionKey(_, identicon, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.encryptionKey, type: identicon.map { .nextImage($0.image) } ?? .next, viewType: viewType, action: {
                arguments.encryptionKey()
            }, customTheme: actionCardTheme)
        case let .suggestBirthday(_, string, nextType, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: string, icon: TelegramThemeHooks.shared.image(.iconBirthdaySuggest).precomposed(actionStyle.foregroundColor, flipVertical: true), nameStyle: actionStyle, type: nextType, viewType: viewType, action: {
                arguments.suggestBirthday()
            }, customTheme: contactEditTheme)
        case let .setPhoto(_, string, type, nextType, viewType):
            let icon: CGImage
            if let contactEditTheme {
                icon = TelegramThemeHooks.shared.image(type == .set ? .iconPhotoCameraPlus : .iconPhotoCameraSuggest).precomposed(contactEditTheme.accentColor, flipVertical: true)
            } else {
                icon = type == .set ? theme.icons.contact_set_photo : theme.icons.contact_suggest_photo
            }
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: string, icon: icon, nameStyle: actionStyle, type: nextType, viewType: viewType, action: {
                arguments.updateContactPhoto(nil, control: nil, type: type)
            }, customTheme: contactEditTheme)
        case let .resetPhoto(_, string, image, user, viewType):
            return UserInfoResetPhotoItem(initialSize, stableId: stableId.hashValue, context: arguments.context, string: string, style: actionStyle, user: user, image: image, viewType: viewType, customTheme: contactEditTheme, action: arguments.resetPhoto)
        case let .setPhotoInfo(_, string, viewType):
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: string,
                                                viewType: viewType, textColor: contactEditTheme?.grayTextColor ?? theme.colors.listGrayText)
        case let .block(_, peer, isBlocked, isBot, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: isBot ? (!isBlocked ? L.peerInfo.stopBot : L.peerInfo.restartBot) : (!isBlocked ? L.peerInfo.blockUser : L.peerInfo.unblockUser), nameStyle:redActionButton, type: .none, viewType: viewType, action: {
                arguments.updateBlocked(peer: peer, !isBlocked, isBot)
            }, customTheme: actionCardTheme)
        case let .deleteContact(_, viewType):
            let style = contactEditTheme.map { ControlStyle(font: redActionButton.font, foregroundColor: $0.redColor) } ?? redActionButton
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.deleteContact, nameStyle: style, type: .none, viewType: viewType, action: {
                arguments.deleteContact()
            }, customTheme: contactEditTheme)
        case let .media(_, controller, isVisible, viewType):
            return PeerMediaBlockRowItem<Context>(initialSize, stableId: stableId.hashValue, controller: controller.controller, isVisible: isVisible, viewType: viewType)
        case .section(_):
            return PeerInfoRowItem(initialSize, height: PeerInfoView<Context>.profileSectionSpacing, stableId: stableId.hashValue, viewType: .separator, backgroundColor: .clear)
        }
        
    }
    
}



func userInfoEntries<Context: AccountContextProtocol>(view: PeerView, arguments: PeerInfoArguments<Context>, mediaTabsData: PeerMediaTabsData, source: PeerInfoController<Context>.Source, stories: PeerExpiringStoryListContext.State?, personalChannel: UserInfoPersonalChannel?, revenueState: StarsRevenueStatsContextState?, tonRevenueState: StarsRevenueStatsContextState?, webAppPermissionsState: WebAppPermissionsState?, savedMuicProfileState: ProfileSavedMusicContext.State?, mutedByDefault: Bool) -> [PeerInfoEntry] {
    
    if savedMuicProfileState != nil {
        var bp = 0
        bp += 1
    }
    
    let arguments = arguments as! UserInfoArguments<Context>
    let state = arguments.state as! UserInfoState
    
    var entries: [PeerInfoEntry] = []
    
    var sectionId:Int = 0
    
    let editing = state.editingState != nil

    if botProfileWidgetApiIsAvailable, !editing, !state.showsBotInfo, LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never, let botPeer = peerViewMainPeer(view) as? TelegramUser, botPeer.isBot, let widget = (view.cachedData as? CachedUserData)?.botProfileWidget {
        return [UserInfoEntry<Context>.botProfileWidget(sectionId: sectionId, widget: widget, viewType: .singleItem)]
    }

    entries.append(UserInfoEntry<Context>.info(sectionId: sectionId, peerView: view, editable: editing, updatingPhotoState: state.updatingPhotoState, stories: stories, savedMuicProfileState: savedMuicProfileState, isAgent: state.agentState != nil, mutedByDefault: mutedByDefault, viewType: .singleItem))


    
    if let personalChannel, !editing {
        entries.append(UserInfoEntry<Context>.section(sectionId: sectionId))
        sectionId += 1
        
        entries.append(UserInfoEntry<Context>.personalChannel(sectionId: sectionId, item: personalChannel, viewType: .singleItem))
    }
    
    func applyBlock(_ block:[UserInfoEntry<Context>]) {
        let block = block.sorted { (p1, p2) -> Bool in
            return p1.isOrderedBefore(p2)
        }
        
        var filtered = block.filter({
            return $0.viewType == .singleItem || $0.viewType == .firstItem || $0.viewType == .lastItem || $0.viewType == .innerItem
        })
        
        let restItems = block.filter({
            return $0.viewType != .singleItem && $0.viewType != .firstItem && $0.viewType != .lastItem && $0.viewType != .innerItem
        })
        
        for (i, item) in filtered.enumerated() {
            filtered[i] = item.withUpdatedViewType(bestPeerInfoViewType(filtered, for: i))
        }
        if filtered.count != block.count {
            filtered.append(contentsOf: restItems)
        }
        entries.append(contentsOf: filtered)
    }
    
    var headerBlock: [UserInfoEntry<Context>] = []
    
        
    
    if editing {
        headerBlock.append(.setFirstName(sectionId: sectionId, text: state.editingState?.editingFirstName ?? "", viewType: .singleItem))
        headerBlock.append(.setLastName(sectionId: sectionId, text: state.editingState?.editingLastName ?? "", placeholder: peerViewMainPeer(view)?.isBot == true ? L.peerInfo.descriptionPlaceholder : L.peerInfo.lastNamePlaceholder, viewType: .singleItem))
    }
    
    applyBlock(headerBlock)
    
    if editing, view.peerIsContact {
        
        entries.append(UserInfoEntry<Context>.section(sectionId: sectionId))
        sectionId += 1

        entries.append(
            UserInfoEntry<Context>.setNotes(
                sectionId: sectionId,
                note: state.editingState?.editingNotes ?? .init(text: "", entities: []),
                placeholder: L.peerInfo.notesPlaceholder,
                viewType: .singleItem
            )
        )

        entries.append(
            UserInfoEntry<Context>.setNotesInfo(
                sectionId: sectionId,
                text: L.peerInfo.notesDescription,
                viewType: .textBottomItem
            )
        )
    }
    
    
    
    entries.append(UserInfoEntry<Context>.section(sectionId: sectionId))
    sectionId += 1
    

    
    if let peer = view.peers[view.peerId] {
        
        if let user = peerViewMainPeer(view) as? TelegramUser {
            
            var destructBlock:[UserInfoEntry<Context>] = []
            var photoBlock:[UserInfoEntry<Context>] = []
            var firstBlock:[UserInfoEntry<Context>] = []
            var infoBlock:[UserInfoEntry<Context>] = []

            if state.editingState == nil {
                if let cachedData = view.cachedData as? CachedUserData, cachedData.flags.contains(.unofficialSecurityRisk) {
                    let name = user.compactDisplayTitle
                    firstBlock.append(UserInfoEntry<Context>.unofficialWarning(sectionId: sectionId, text: L.peerInfo.unofficialClientText(name), viewType: .singleItem))
                    
                    applyBlock(firstBlock)

                    entries.append(UserInfoEntry<Context>.section(sectionId: sectionId))
                    sectionId += 1
                }

                if user.isScam {
                    infoBlock.append(UserInfoEntry<Context>.scam(sectionId: sectionId, title: L.peerInfo.scam, text: L.peerInfo.scamWarning, viewType: .singleItem))
                } else if user.isFake {
                    infoBlock.append(UserInfoEntry<Context>.scam(sectionId: sectionId, title: L.peerInfo.fake, text: L.peerInfo.fakeWarning, viewType: .singleItem))
                }
                if let phoneNumber = user.phone, !phoneNumber.isEmpty {
                    infoBlock.append(.phoneNumber(sectionId: sectionId, index: 0, value: PhoneNumberWithLabel(label: phoneNumber.hasPrefix("888") ? L.peerInfo.anonymousPhone : L.peerInfo.phone, number: phoneNumber), canCopy: true, viewType: .singleItem))
                } else if view.peerIsContact {
                    infoBlock.append(.phoneNumber(sectionId: sectionId, index: 0, value: PhoneNumberWithLabel(label: L.peerInfo.phone, number: L.newContact.phoneHidden), canCopy: false, viewType: .singleItem))
                }

                
                
                if let agentState = state.agentState {
                    let cachedAbout = (view.cachedData as? CachedUserData)?.about
                    let about = cachedAbout.flatMap { $0.isEmpty ? nil : $0 } ?? L.userInfo.entriesChatbotSetup
                    infoBlock.append(.about(sectionId: sectionId, text: about, launchApp: false, agentSetup: agentState.needsSetup, viewType: .singleItem))
                    if agentState.needsSetup {
                        infoBlock.append(.agent(sectionId: sectionId, index: 0, row: .info(hasConnections: false), viewType: .textBottomItem))
                    }
                }

                if let cachedUserData = view.cachedData as? CachedUserData {
                    
                    if let note = cachedUserData.note {
                        infoBlock.append(.notes(sectionId: sectionId, index: 0, value: note, viewType: .singleItem))
                    }
                    
                    if state.agentState == nil {
                        if let about = cachedUserData.about, !about.isEmpty, !user.isScam && !user.isFake {
                            if let botInfo = peer.botInfo {
                                infoBlock.append(UserInfoEntry<Context>.about(sectionId: sectionId, text: about, launchApp: botInfo.flags.contains(.hasWebApp), viewType: .singleItem))
                                if botInfo.flags.contains(.canEdit) {
                                    infoBlock.append(UserInfoEntry<Context>.aboutInfo(sectionId: sectionId, text: L.botInfo.launchInfo, viewType: .textBottomItem))
                                } else if botInfo.flags.contains(.hasWebApp) {
                                    let privacyPolicyUrl = cachedUserData.botInfo?.privacyPolicyUrl ?? L.botInfo.launchInfoPrivacyUrl
                                    infoBlock.append(UserInfoEntry<Context>.aboutInfo(sectionId: sectionId, text: L.botInfo.launchInfoUser(privacyPolicyUrl), viewType: .textBottomItem))
                                }
                            } else {
                                infoBlock.append(UserInfoEntry<Context>.bio(sectionId: sectionId, text: about, PeerEquatable(peer), viewType: .singleItem))
                            }
                        } else if cachedUserData.about == nil, let botInfo = peer.botInfo, botInfo.flags.contains(.hasWebApp) {
                            infoBlock.append(UserInfoEntry<Context>.about(sectionId: sectionId, text: "", launchApp: botInfo.flags.contains(.hasWebApp), viewType: .singleItem))
                            if botInfo.flags.contains(.canEdit) {
                                infoBlock.append(UserInfoEntry<Context>.aboutInfo(sectionId: sectionId, text: L.botInfo.launchInfo, viewType: .textBottomItem))
                            } else {
                                let privacyPolicyUrl = cachedUserData.botInfo?.privacyPolicyUrl ?? L.botInfo.launchInfoPrivacyUrl
                                infoBlock.append(UserInfoEntry<Context>.aboutInfo(sectionId: sectionId, text: L.botInfo.launchInfoUser(privacyPolicyUrl), viewType: .textBottomItem))

                            }
                        }
                    }

                    if user.botInfo != nil, let settings = cachedUserData.peerStatusSettings {
                        if let inviterId = settings.botInviterId {
                            infoBlock.append(.botInviteAttribution(sectionId: sectionId, isOwner: false, peer: view.peers[inviterId].map(EnginePeer.init), viewType: .textBottomItem))
                        }
                        if let ownerId = settings.botOwnerId {
                            infoBlock.append(.botInviteAttribution(sectionId: sectionId, isOwner: true, peer: view.peers[ownerId].map(EnginePeer.init), viewType: .textBottomItem))
                        }
                    }

                    if let botManagerId = cachedUserData.botManagerId, let managerPeer = view.peers[botManagerId] {
                        infoBlock.append(UserInfoEntry<Context>.botManager(sectionId: sectionId, peer: EnginePeer(managerPeer), viewType: .textBottomItem))
                    }

                }
                

                
                var usernames:[UserInfoAddress] = user.usernames.filter { $0.isActive }.map {
                    .init(username: $0.username)
                }
                if usernames.isEmpty, let address = user.addressName {
                    usernames.append(.init(username: address))
                }
                if !usernames.isEmpty {
                    infoBlock.append(.userName(sectionId: sectionId, value: usernames, viewType: .singleItem))
                }
                
          
                
                if let cachedUserData = view.cachedData as? CachedUserData {
                    if let birthday = cachedUserData.birthday {
                        infoBlock.append(.birthday(sectionId: sectionId, text: birthday.formattedYears, birthday.isEligble, viewType: .singleItem))
                    }
                }
                if let cachedUserData = view.cachedData as? CachedUserData {
                    if let hours = cachedUserData.businessHours {
                        infoBlock.append(.businessHours(sectionId: sectionId, peer: .init(peer), businessHours: hours, revealed: state.businessHoursRevealed, displayMyZone: state.businessHoursDisplayMyTimezone, viewType: .singleItem))
                    }
                    if let location = cachedUserData.businessLocation {
                        infoBlock.append(.businessLocation(sectionId: sectionId, peer: .init(peer), businessLocation: location, viewType: .singleItem))
                    }
                }
                
                if let rows = PeerInfoLoomRowsEntry.make(infoBlock, sectionId: sectionId, arguments: arguments) {
                    entries.append(rows)
                }
                let actionSectionId = sectionId + (infoBlock.isEmpty ? 0 : 1)
                var actionBlock: [UserInfoEntry<Context>] = []
                if !user.isBot {
                    if !view.peerIsContact, user.id != arguments.context.peerId {
                        actionBlock.append(.addContact(sectionId: actionSectionId, viewType: .singleItem))
                    }
                }
                if (peer is TelegramSecretChat) {
                    actionBlock.append(.encryptionKey(sectionId: actionSectionId, identicon: state.secretKey, viewType: .singleItem))
                }
                if !user.isBot {
                    if !view.peerIsContact, user.id != arguments.context.peerId {
                        if let cachedData = view.cachedData as? CachedUserData {
                            var addBlock = true
                            switch source {
                            case let .reaction(messageId):
                                if !cachedData.isBlocked {
                                    actionBlock.append(.reportReaction(sectionId: actionSectionId, value: messageId, viewType: .singleItem))
                                    addBlock = false
                                }
                            default:
                                break
                            }
                            if addBlock {
                                actionBlock.append(.block(sectionId: actionSectionId, peer: peer, blocked: cachedData.isBlocked, isBot: peer.isBot, viewType: .singleItem))
                            }
                        }
                    }
                }
               
                let verification = (view.cachedData as? CachedUserData)?.verification
                if case .none = source, user.id != arguments.context.peerId, let verification {
                    actionBlock.append(UserInfoEntry<Context>.verifiedInfo(sectionId: actionSectionId, value: verification, viewType: .textBottomItem))
                }

                if !actionBlock.isEmpty, !infoBlock.isEmpty {
                    entries.append(UserInfoEntry<Context>.section(sectionId: sectionId))
                    sectionId = actionSectionId
                }
                if let rows = PeerInfoLoomRowsEntry.makeActions(actionBlock, sectionId: sectionId, arguments: arguments) {
                    entries.append(rows)
                }

                if canInviteUsersToBot(user) {
                    entries.append(UserInfoEntry<Context>.section(sectionId: sectionId))
                    sectionId += 1
                    entries.append(UserInfoEntry<Context>.botInvite(sectionId: sectionId, viewType: .singleItem))
                }

                if let agentState = state.agentState, !AgentProfileRow.rows(agentState).isEmpty {
                    entries.append(UserInfoEntry<Context>.section(sectionId: sectionId))
                    sectionId += 1
                    let rows = AgentProfileRow.rows(agentState)
                    let contentRows = rows.filter { if case .info = $0 { return false }; return true }
                    for (index, row) in rows.enumerated() {
                        let viewType: PeerInfoViewType
                        if case .info = row {
                            viewType = .textBottomItem
                        } else {
                            viewType = bestPeerInfoViewType(contentRows, for: index)
                        }
                        entries.append(UserInfoEntry<Context>.agent(sectionId: sectionId, index: index, row: row, viewType: viewType))
                    }
                }

                let cachedUserData = view.cachedData as? CachedUserData
                let affiliateEnabled = arguments.context.appConfiguration.getBoolValue("starref_connect_allowed", orElse: false)
                let hasAffiliate = peer.botInfo?.flags.contains(.canEdit) == false && cachedUserData?.starRefProgram != nil && affiliateEnabled
                let canAddToGroup = verification == nil && user.botInfo?.flags.contains(.worksWithGroups) == true

                if hasAffiliate || canAddToGroup {
                    entries.append(UserInfoEntry<Context>.section(sectionId: sectionId))
                    sectionId += 1

                    if hasAffiliate, let program = cachedUserData?.starRefProgram {
                        let localizedDuration: String
                        if let duration = program.durationMonths {
                            localizedDuration = duration < 12 ? L.timer.months(Int(duration)) : L.timer.years(Int(duration / 12))
                        } else {
                            localizedDuration = L.affiliateProgram.durationLifetime
                        }
                        let text = "\(program.commissionPermille.decemial)%, \(localizedDuration)"
                        entries.append(UserInfoEntry<Context>.botAffiliate(sectionId: sectionId, text: text, starRefProgram: program, viewType: canAddToGroup ? .firstItem : .singleItem))
                    }

                    if canAddToGroup {
                        entries.append(UserInfoEntry<Context>.botAddToGroup(sectionId: sectionId, viewType: hasAffiliate ? .lastItem : .singleItem))
                        entries.append(UserInfoEntry<Context>.botAddToGroupInfo(sectionId: sectionId, viewType: .textBottomItem))
                    }
                }

            }
            
            if let cachedData = view.cachedData as? CachedUserData, arguments.context.account.peerId != arguments.peerId {
                if let _ = state.editingState {
                    
                    if peer.botInfo?.flags.contains(.canEdit) == true {
                        let affiliateEnabled = arguments.context.appConfiguration.getBoolValue("starref_program_allowed", orElse: false)

                        entries.append(UserInfoEntry<Context>.botEditUsername(sectionId: sectionId, text: peer.addressName ?? "", viewType: affiliateEnabled ? .firstItem : .singleItem))
                        let text: String
                        if let program = cachedData.starRefProgram {
                            let localizedDuration: String
                            if let duration = program.durationMonths {
                                localizedDuration = duration < 12 ? L.timer.months(Int(duration)) : L.timer.years(Int(duration / 12))
                            } else {
                                localizedDuration = L.affiliateProgram.durationLifetime
                            }
                            text = "\(program.commissionPermille.decemial)%, \(localizedDuration)"
                        } else {
                            text = L.affiliateProgram.off
                        }
                        if affiliateEnabled {
                            entries.append(UserInfoEntry<Context>.botAffiliate(sectionId: sectionId, text: text, starRefProgram: cachedData.starRefProgram, viewType: .lastItem))
                        }
                        entries.append(UserInfoEntry<Context>.section(sectionId: sectionId))
                        sectionId += 1

                        if peer.isBot, let info = cachedData.botInfo, let settings = info.verifierSettings {
                            entries.append(UserInfoEntry<Context>.verifyAccounts(sectionId: sectionId, verification: settings, viewType: .singleItem))
                            entries.append(UserInfoEntry<Context>.section(sectionId: sectionId))
                            sectionId += 1
                        }

                        
                        destructBlock.append(.botEditIntro(sectionId: sectionId, viewType: .singleItem))
                        destructBlock.append(.botEditCommands(sectionId: sectionId, viewType: .singleItem))
                        destructBlock.append(.botEditSettings(sectionId: sectionId, viewType: .singleItem))

                    } else if view.peerIsContact, peer.sendPaidMessageStars == nil {
                        if cachedData.birthday == nil {
                            photoBlock.append(
                                .suggestBirthday(
                                    sectionId: sectionId,
                                    string: L.peerInfo.suggestBirthday,
                                    nextType: .none,
                                    viewType: .singleItem
                                )
                            )
                        }
                        photoBlock.append(.setPhoto(sectionId: sectionId, string: L.userInfo.suggestPhoto(user.compactDisplayTitle), type: .suggest, nextType: state.suggestingPhotoState != nil ? .loading : .none, viewType: .singleItem))
                        photoBlock.append(.setPhoto(sectionId: sectionId, string: L.userInfo.setPhoto(user.compactDisplayTitle), type: .set, nextType: .none, viewType: .singleItem))

                        if user.photo.contains(where: { $0.isPersonal }), let image = cachedData.photo {
                            photoBlock.append(.resetPhoto(sectionId: sectionId, string: L.userInfo.resetPhoto, image: image, user: user, viewType: .lastItem))
                        }
                    }
                    
                    
                   
                   
                    
                    if !photoBlock.isEmpty {
                        entries.append(UserInfoEntry<Context>.setPhotoInfo(sectionId: sectionId, string: L.userInfo.setPhotoBlockInfo(user.compactDisplayTitle), viewType: .textBottomItem))
                    }
                    
                    
                    
                    if !photoBlock.isEmpty, peer is TelegramSecretChat || view.peerIsContact {
                        entries.append(UserInfoEntry<Context>.section(sectionId: sectionId))
                        sectionId += 1
                    }


                    if peer is TelegramSecretChat || view.peerIsContact {
                        destructBlock.append(.deleteContact(sectionId: sectionId, viewType: .singleItem))
                    }
                }

            }
            applyBlock(photoBlock)
            
            
            
            
            applyBlock(destructBlock)
            
            if peer.botInfo?.flags.contains(.canEdit) == true, state.editingState != nil {
                entries.append(UserInfoEntry<Context>.botEditInfo(sectionId: sectionId, viewType: .textBottomItem))

                entries.append(UserInfoEntry<Context>.section(sectionId: sectionId))
                sectionId += 1
                if let communityId = user.linkedCommunityId {
                    if let community = view.peers[communityId] {
                        entries.append(UserInfoEntry<Context>.botLinkedCommunity(sectionId: sectionId, peer: community, viewType: .firstItem))
                        entries.append(UserInfoEntry<Context>.botRemoveFromCommunity(sectionId: sectionId, communityId: communityId, viewType: .lastItem))
                    } else {
                        entries.append(UserInfoEntry<Context>.botRemoveFromCommunity(sectionId: sectionId, communityId: communityId, viewType: .singleItem))
                    }
                } else {
                    entries.append(UserInfoEntry<Context>.botAddToCommunity(sectionId: sectionId, viewType: .singleItem))
                    entries.append(UserInfoEntry<Context>.botAddToCommunityInfo(sectionId: sectionId, viewType: .textBottomItem))
                }
            }
            
            
            if let cachedData = (view.cachedData as? CachedUserData) {
                
               
                
                let starBalance = (revenueState?.stats?.balances.currentBalance.amount.value ?? 0)
                let tonBalance = (tonRevenueState?.stats?.balances.currentBalance.amount.value ?? 0)

                let hasStars = (revenueState?.stats?.balances.overallRevenue.amount.value ?? 0) > 0
                let hasTon = (tonRevenueState?.stats?.balances.overallRevenue.amount.value ?? 0) > 0

                
                if hasStars || hasTon {
                    entries.append(UserInfoEntry<Context>.section(sectionId: sectionId))
                    sectionId += 1
                    

                    if hasStars {
                        entries.append(UserInfoEntry<Context>.botStarsBalance(sectionId: sectionId, text: starBalance == 0 ? "" : L.peerInfo.botEditStarsCount(Int(starBalance)).replacingOccurrences(of: "\(starBalance)", with: starBalance.formattedWithSeparator), viewType: hasTon ? .firstItem : .singleItem))
                    }
                    
                    if hasTon {
                        let balance = formatCurrencyAmount(tonBalance, currency: TON).prettyCurrencyNumberUsd
                        entries.append(UserInfoEntry<Context>.botTonBalance(sectionId: sectionId, text: "\(balance)", viewType: hasStars ? .lastItem : .singleItem))
                    }
                }
                
                var addHeader: Bool = true
                
                let addPermissionHeader:()->Void = {
                    entries.append(UserInfoEntry<Context>.section(sectionId: sectionId))
                    sectionId += 1
                    
                    entries.append(UserInfoEntry<Context>.botPermissionsHeader(sectionId: sectionId, text: L.peerInfo.botPermissionsHeader, viewType: .textTopItem))
                }
                if cachedData.flags.contains(.botCanManageEmojiStatus) {
                    addPermissionHeader()
                    addHeader = false
                    entries.append(UserInfoEntry<Context>.botPermissionsStatus(sectionId: sectionId, value: cachedData.flags.contains(.botCanManageEmojiStatus), viewType: webAppPermissionsState?.location == nil ? .singleItem : .firstItem))
                }
                
                if let location = webAppPermissionsState?.location {
                    if addHeader {
                        addPermissionHeader()
                    }
                    entries.append(UserInfoEntry<Context>.botPermissionsGeo(sectionId: sectionId, value: location.isAllowed, viewType: addHeader ? .singleItem : .lastItem))
                }
                
            }
            
            if FastSettings.canViewPeerId, state.editingState == nil {
                entries.append(UserInfoEntry<Context>.section(sectionId: sectionId))
                sectionId += 1
                let peerId = UserInfoEntry<Context>.peerId(sectionId: sectionId, value: "\(user.id.id._internalGetInt64Value())", viewType: .singleItem)
                if let rows = PeerInfoLoomRowsEntry.make([peerId], sectionId: sectionId, arguments: arguments) {
                    entries.append(rows)
                }
            }
            
            if mediaTabsData.loaded && !mediaTabsData.collections.isEmpty, let controller = arguments.mediaController() {
                switch entries.last as? UserInfoEntry<Context> {
                case .section?:
                    break
                default:
                    entries.append(UserInfoEntry<Context>.section(sectionId: sectionId))
                }
                sectionId += 1
                entries.append(UserInfoEntry<Context>.media(sectionId: sectionId, controller: PeerMediaControllerHandle(controller), isVisible: state.editingState == nil, viewType: .singleItem))
            } else {
                entries.append(UserInfoEntry<Context>.section(sectionId: sectionId))
                sectionId += 1
            }
        }
    }
    
    
    return PeerInfoLoomRowsEntry.replaceBotSections(in: entries.sorted { $0.isOrderedBefore($1) }, arguments: arguments)
}
