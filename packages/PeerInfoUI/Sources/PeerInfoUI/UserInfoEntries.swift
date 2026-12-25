import ChatCore; import PlatformServices
import ImageDecodeXPC
import Foundation
import AppAnalytics
import TelegramCore
import CurrencyFormat
import SwiftSignalKit
import Postbox
import HostedRows
import FoundationUtils
import InputView
import InputTextView
import LockdownDialogs
import LockdownMode
import ChatHistoryModel
import InAppSettings
import InputDataUI; import FeatureNavigation
import LocalAnimations
import LoomCore
import LoomTelegram
import LoomUI
import TelegramContext
import TelegramMediaImages
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils
import ChatModeTypes

struct UserInfoEditingState: Equatable {
    var editingFirstName: String?
    var editingLastName: String?
    var editingNotes: CachedUserData.Note?
}

func userInfoEditingFirstName(_ user: TelegramUser, bot: Bool) -> String {
    bot ? user.compactDisplayTitle : user.firstName ?? ""
}

struct UserInfoState: PeerInfoState {
    var editingState: UserInfoEditingState?
    var savingData = false
    var updatingPhotoState: PeerInfoUpdatingPhotoState?
    var suggestingPhotoState: PeerInfoUpdatingPhotoState?
    var businessHoursRevealed = false
    var businessHoursDisplayMyTimezone = true
    var agentState: AgentSettingsContext.State?
    var isAgent = false
    var showsBotInfo = LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .allow
    var secretKey: SecretChatKeyFingerprint?
}

enum UserInfoArgumentsSetPhotoType: Int, Equatable { case suggest, set }

private enum UpdateError { case generic }

class UserInfoArguments<Context: AccountContextProtocol> : PeerInfoArguments<Context> {

    typealias SetPhotoType = UserInfoArgumentsSetPhotoType

    private let shareDisposable = MetaDisposable()
    private let blockDisposable = MetaDisposable()
    private let startSecretChatDisposable = MetaDisposable()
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
    private var agentSettings: AgentSettingsContext?
    private var configuredAgent = false
    private var agentOperationInProgress = false


    private func rowMorphSource(_ stableIndex: Int) -> (() -> PlatformHost?) {
        return { [weak self] in
            self?.getController?()?.surface.list.peerInfoEditMorphSource(stableId: stableIndex.hashValue)
        }
    }

    func configureAgent(peer: Peer) {
        guard !configuredAgent else { return }
        configuredAgent = true
        guard let service = AgentSettingsContext.forProfile(context, peer) else { return }
        agentSettings = service
        agentStateDisposable.set((service.state |> deliverOnMainQueue).start(next: { [weak self] state in
            self?.updateState {
                $0.isAgent = true
                $0.agentState = state
            }
        }))
    }

    func configureSecretChatKey() {
        guard !configuredSecretKey, peerId.namespace == Namespaces.Peer.SecretChat else { return }
        configuredSecretKey = true
        secretKeyDisposable.set((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.SecretChatKeyFingerprint(id: peerId)) |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] secretKey in
            self?.updateState { $0.secretKey = secretKey }
        }))
    }

    func addAgentProvider() {
        guard agentSettings != nil, let peer else { return }
        LoomScreens.open(
            "peerinfo.agentprovider",
            context: context,
            state: ["botName": .string(peer.addressName.map { "@\($0)" } ?? peer.displayTitle)],
            presentation: .modal,
            onResult: { [weak self] result in
                guard let self, case let .record(notice) = result else { return }
                let window = self.context.window
                DispatchQueue.main.async { [weak self] in
                    LoomAppUI.toast(notice["text"]?.text ?? "", title: notice["title"]?.text, button: notice["button"]?.text, for: window, callback: { [weak self] _ in self?.sendMessage() })
                }
            }
        )
    }

    func openAgentPicker(_ mode: String) {
        guard agentSettings != nil, !agentOperationInProgress,
              let settings = (state as? UserInfoState)?.agentState?.settings,
              let provider = settings.activeProvider, settings.keys.contains(where: { $0.provider == provider }),
              mode == "model" || (mode == "effort" && settings.effortSupported) else { return }
        LoomScreens.present("peerinfo.agentpicker", context: context, state: ["mode": .string(mode), "providerId": .string(provider)],
            native: mode == "effort" ? ["title": L.agent.pickerControllerReasoningEffort] : [:])
    }

    func reloadAgentConnections() { agentSettings?.reload() }

    func selectAgentConnection(_ id: String) {
        guard let agentSettings, let settings = (state as? UserInfoState)?.agentState?.settings,
              settings.activeProvider != id, settings.keys.contains(where: { $0.provider == id }) else { return }
        performAgentOperation(agentSettings.setActiveProvider(id))
    }

    func removeAgentConnection(_ id: String) {
        guard let agentSettings else { return }
        performAgentOperation(agentSettings.disconnect(provider: id))
    }

    private func performAgentOperation(_ signal: Signal<EngineAgentSettings, EngineAgentError>) {
        guard !agentOperationInProgress else { return }
        agentOperationInProgress = true
        agentOperationDisposable.set(peerInfoWork(signal |> deliverOnMainQueue, work: PeerInfoWork.current, window: context.window).start(error: { [weak self] error in
            guard let self else { return }
            self.agentOperationInProgress = false
            let code: String
            switch error {
            case .keyInvalid, .keyMissing: code = "invalidKey"
            case .providerUnavailable: code = "unavailable"
            case .providerInvalid: code = "invalidProvider"
            case .modelInvalid: code = "invalidModel"
            case .effortInvalid: code = "invalidEffort"
            case .notAvailable, .generic: code = "generic"
            }
            self.notice("providerFailed", [.string(code)])
        }, completed: { [weak self] in
            self?.agentOperationInProgress = false
        }))
    }

    func giftPremium(_ isBirthday: Bool) {
        if let gifting = LoomScreens.modal("stars.gifting", context: context, native: ["peerId": self.effectivePeerId, "birthday": isBirthday, "profile": getStarGiftsContext?() as Any]) {
            LoomScreens.present(gifting, for: context.window)
        }
    }
    
    func editBot(_ payload: String?, action: Bool = true) -> Void {
        let context = self.context
        if let username = peer?.addressName {
            let botFather = peerInfoWork(AppActions.perform(.chatInterfaceResolveUsername, context, "botfather") ?? .single(nil), work: PeerInfoWork.current, window: context.window)
            _ = botFather.start(next: { [weak self] peer in
                if let peer = peer {
                    let payload = payload != nil ? "-\(payload!)" : ""
                    let initialAction: ChatInitialAction?
                    if action {
                        initialAction = .start(parameter: username + payload, behavior: .automatic)
                    } else {
                        initialAction = nil
                    }
                    if let chat = (LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peer.id.toInt64())), "additional": .bool(true)], native: ["action": initialAction as Any]) as? LoomScreenController) {
                        self?.pushViewController(chat)
                    }
                }
            })
        }
    }
    
    func openApp() {
        if let peer {
            AppActions.perform(.featureOpenMainMiniApp, context, EnginePeer(peer))
        }
    }
    func openBotfather() { self.editBot(nil, action: false) }
    func openEditBotUsername() {
        if let navigation = self.pullNavigation() {
            LoomScreens.open("peer.editbotusername", context: context, state: ["peerId": .int(Int(peerId.toInt64()))], presentation: .push, navigation: navigation)
        }
    }
    
    func openAffiliate(starRefProgram: TelegramStarRefProgram?) {
        let botId = Value.string(String(peerId.toInt64()))
        if starRefProgram != nil, let peer, peer.botInfo?.flags.contains(.canEdit) == false {
            LoomScreens.present("affiliate.program", context: context, state: ["peerId": .string(String(context.peerId.toInt64())), "botId": botId])
        } else if let navigation = self.pullNavigation() {
            LoomScreens.open("affiliate.start", context: context, state: ["peerId": botId], presentation: .push, navigation: navigation)
        }
    }
    
    func openVerifyAccounts(_ verification: BotVerifierSettings) {
        let context = self.context
        let notice = self.notice
        let botId = self.peerId
        let pendingWork = PeerInfoWork.current

        _ = LoomPeerPicker.present(window: context.window, context: context, title: L.peerInfo.verifyAccounts, source: .chats(settings: [.bots, .channels, .groups, .remote], excludePeerIds: [botId]), limit: 1, confirmation: { peerIds in
            Signal { subscriber in
                guard let peerId = peerIds.first else { return EmptyDisposable }
                let peer = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId),
                                                   TelegramEngine.EngineData.Item.Peer.Verification(id: peerId)) |> deliverOnMainQueue
                _ = peer.startStandalone(next: { peer, currentVerification in
                    guard let peer else { return }
                    let limit = context.appConfiguration.getGeneralValue("bot_verification_description_length_limit", orElse: 70)
                    let removing = currentVerification?.botId == botId
                    var draft = ("", Value.list([]))
                    let labels = peerInfoVerificationLabels(peer._asPeer(), removing: removing)
                    var data = ModalAlertData(title: labels.title, info: labels.info, description: nil, ok: labels.ok,
                                              options: [], mode: .confirm(text: L.modal.cancel, isThird: false),
                                              footer: PeerInfoVerifyLoom.footer(context: context, peer: peer, fileId: verification.iconFileId))
                    if labels.hasDescriptionField {
                        data.footer1Field = ModalAlertData.Field(id: "botVerificationDescription", context: context, placeholder: "",
                            placeholderKey: "BotVerification.Verify.Placeholder", limit: Int(limit), emoji: true, transforms: false,
                            update: { draft = ($0, $1) })
                    }
                    showModalAlert(for: context.window, data: data, completion: { _ in
                        let fields = PeerInfoModerationPolicy.record("verificationDraft", ["text": .string(draft.0), "entities": draft.1])
                        let description = fields["description"]?.asString
                        let entities = ChatTextRecords.messageEntities(draft.0, fields["entities"])
                        let update = removing ? UpdateCustomVerificationValue.disabled : .enabled(description: description, descriptionEntities: entities.isEmpty ? nil : entities)
                        subscriber.putNext(true)
                        subscriber.putCompletion()
                        let request = context.engine.peers.updateCustomVerification(botId: botId, peerId: peerId, value: update)
                        _ = peerInfoWork(request, work: pendingWork, window: context.window).start(error: { _ in
                            notice("error", [])
                        }, completed: {
                            notice("verification", [.bool(removing), .string(peer._asPeer().displayTitle)])
                        })
                    }, onDeinit: {})
                })
                return EmptyDisposable
            }
        }).start()
    }

    func openStarsBalance() {
        if let revenueContext = getStarsContext?(),
           let controller = LoomScreens.controller("monetization.stars", context: context, native: ["peerId": peerId, "revenueContext": revenueContext]) as? LoomScreenHost {
            self.pushViewController(controller)
        }
    }
    
    func openTonBalance() {
        if getTonContext?() != nil {
            pushLoomScreen("monetization.revenue", native: ["revenuePeerId": peerId, "onlyTon": true])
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
                if LoomScreens.present("share.modal", context: context, native: ["contact": peer, "analyticsContext": origin, "shareJourney": journey]) == nil {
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
        let pendingWork = PeerInfoWork.current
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
        pending.set(peerInfoWork(signal, work: pendingWork, window: context.window).start(error: { [weak self] _ in
            guard let self, self.botEmojiStatusOperationId == operationId else {
                return
            }
            self.botEmojiStatusOperationId = nil
            self.notice("errorAlert", [])
        }, completed: { [weak self] in
            if self?.botEmojiStatusOperationId == operationId {
                self?.botEmojiStatusOperationId = nil
            }
        }))
    }
    func togglePermissionsGeo() { PeerInfoUIHooks.shared.toggleWebAppLocationPermission(context, peerId) }

    func toggleCopyProtection(_ enabled: Bool) {
        toggleCopyProtectionDisposable.set((context.engine.peers.toggleMessageCopyProtection(peerId: peerId, enabled: enabled) |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self else { return }
            switch result {
            case .applied:
                self.notice("copyProtection", [.bool(enabled), .bool(false)])
            case .requested:
                self.notice("copyProtection", [.bool(enabled), .bool(true)])
            }
        }))
    }
    
    func addContact() {
        let context = self.context
        let morphSource = rowMorphSource(139)
        let peerView = getPeerView(peerId: peerId, postbox: context.account.postbox) |> take(1) |> deliverOnMainQueue
        _ = peerView.start(next: { peer in
            if let peer = peer, let modal = LoomScreens.modal("chat.newcontact", context: context, state: ["peerId": .string(String(peer.id.toInt64()))]) {
                _ = LoomModalMorphContext.withSource(morphSource) { LoomScreens.present(modal, for: context.window) }
            }
        })
    }

    override func updateEditable(_ editable: Bool, peerView: PeerView, controller: PeerInfoSession<Context>) -> Bool {
        guard let current = peerViewMainPeer(peerView) as? TelegramUser else { dismissEdition(); return true }
        let contact = peer as? TelegramUser
        let bot = contact?.botInfo?.flags.contains(.canEdit) == true
        let cached = peerView.cachedData as? CachedUserData
        let lastName = bot ? cached?.about : contact?.lastName
        if editable {
            updateState {
                $0.savingData = false
                $0.editingState = .init(editingFirstName: userInfoEditingFirstName(current, bot: bot), editingLastName: lastName, editingNotes: cached?.note)
            }
            return true
        }
        guard let draft = (state as? UserInfoState)?.editingState else { return true }
        let changes = PeerInfoStructure.record("userChanges", [
            "bot": .bool(bot), "originalFirst": (bot ? current.firstName : current.firstName ?? "").map(Value.string) ?? .null,
            "contactFirst": contact?.firstName.map(Value.string) ?? .null, "originalLast": lastName.map(Value.string) ?? .null,
            "first": draft.editingFirstName.map(Value.string) ?? .null, "last": draft.editingLastName.map(Value.string) ?? .null,
            "noteChanged": .bool(draft.editingNotes != nil && draft.editingNotes != cached?.note)
        ])
        guard changes["invalid"] == .bool(false) else { return false }
        guard changes["changed"] == .bool(true) else { dismissEdition(); return true }
        let session = ownedLoomEditSession
        let restore = controller.mountedLoomEditSession(self).map { controller.loomEditSaveFailureHandler(self, session: $0) }
        let first = changes["first"]?.asString
        let last = changes["last"]?.asString
        let engine = context.engine
        var requests: [Signal<Never, UpdateError>] = []
        if bot {
            if let first { requests.append(engine.peers.updateBotName(peerId: peerId, name: first) |> mapError { _ in .generic } |> ignoreValues) }
            if let last { requests.append(engine.peers.updateBotAbout(peerId: peerId, about: last) |> mapError { _ in .generic } |> ignoreValues) }
        } else {
            requests = contactRequests(first, last, changes["note"] == .bool(true) ? draft.editingNotes : nil)
        }
        updateState { $0.savingData = true }
        submitEdits(combineLatest(requests), controller: controller, progress: !bot) { [weak self] in
            self?.updateState { $0.savingData = false }
            if let restore { restore() } else { _ = session?.finishSubmission() }
        }
        return true
    }

    private func contactRequests(_ first: String?, _ last: String?, _ note: CachedUserData.Note?) -> [Signal<Never, UpdateError>] {
        let engine = context.engine
        var requests: [Signal<Never, UpdateError>] = []
        if let note {
            requests.append(engine.contacts.updateContactNote(peerId: peerId, text: note.text, entities: note.entities) |> mapError { _ in .generic })
        }
        if let first, let last {
            requests.append(engine.contacts.updateContactName(peerId: peerId, firstName: first, lastName: last) |> mapError { _ in .generic } |> ignoreValues)
        }
        return requests
    }

    func editContact() {
        guard let controller = getController?() else { return }
        guard LoomSkinHost.token("profileContactDialog", screen: "peerinfo.root") == 1,
              let view = controller.peerView.with({ $0 }), view.peerIsContact, let user = peerViewMainPeer(view) as? TelegramUser else { return controller.update(with: .Edit) }
        let cached = view.cachedData as? CachedUserData
        guard let modal = LoomScreens.modal("peerinfo.contact", context: context, state: [
            "peerId": .string(String(user.id.toInt64())), "phone": .string(user.phone ?? ""),
            "first": .string(user.firstName ?? ""), "last": .string(user.lastName ?? ""), "note": .string(cached?.note?.text ?? ""),
            "entities": ChatTextRecords.records(cached?.note?.entities ?? []), "birthday": .bool(cached?.birthday != nil),
            "paid": .bool(user.sendPaidMessageStars != nil), "personalPhoto": .bool(user.photo.contains(where: \.isPersonal)), "profilePhoto": .bool(cached?.photo != nil)
        ]) else { return controller.update(with: .Edit) }
        modal.screen.libraries = contactLibraries
        LoomScreens.present(modal, for: context.window)
    }

    private var contactLibraries: LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.app])
        libraries.bindAction("app.contactBirthday") { [weak self] (_: LoomCall) in self?.suggestBirthday() }
        libraries.bindAction("app.contactPhoto") { [weak self] (suggest: Bool, _: LoomCall) in self?.updateContactPhoto(nil, event: nil, type: suggest ? .suggest : .set) }
        libraries.bindAction("app.contactPhotoReset") { [weak self] (_: LoomCall) in self?.resetPhoto() }
        libraries.bindAction("app.contactDelete") { [weak self] call in self?.confirmDeletion { call.send("deleted", []) } }
        libraries.bindAction("app.contactSave") { [weak self] (first: String?, last: String?, text: String?, entities: Value, call: LoomCall) in
            guard let self else { return }
            let note = text.map { CachedUserData.Note(text: $0, entities: ChatTextRecords.messageEntities($0, entities)) }
            _ = (combineLatest(self.contactRequests(first, last, note)) |> deliverOnMainQueue).startStandalone(error: { _ in call.send("failed", []) }, completed: { call.send("saved", []) })
        }
        return libraries
    }

    func sendMessage() { self.peerChat(self.effectivePeerId) }

    func openLocation(_ peer: Peer, _ location: TelegramBusinessLocation) {
        if let coordinates = location.coordinates,
           let modal = LoomScreens.modal("location.livepreview", context: context, state: [
               "coordinate": .record(["latitude": .double(coordinates.latitude), "longitude": .double(coordinates.longitude)]),
               "message": .string(""),
           ], native: ["peer": peer]) {
            _ = LoomModalMorphContext.withSource(rowMorphSource(129)) { LoomScreens.present(modal, for: context.window) }
        }
    }
    func openHours() { updateState { $0.businessHoursRevealed.toggle() } }
    
    func toggleDisplayZoneTime() {
        updateState {
            $0.businessHoursDisplayMyTimezone.toggle()
            $0.businessHoursRevealed = true
        }
    }
        
    func reportReaction(_ messageId: MessageId) {
        let block: Signal<Never, NoError> = context.blockedPeersContext.add(peerId: peerId) |> `catch` { _ in .complete() }
        let report = context.engine.peers.reportPeerReaction(authorId: self.peerId, messageId: messageId) |> ignoreValues
        let notice = self.notice
        _ = peerInfoWork(combineLatest(block, report), work: PeerInfoWork.current, window: context.window).start(completed: {
            notice("reactionReported", [])
        })
    }
    
    func call(_ isVideo: Bool) {
        let context = self.context
        let peer = getPeerView(peerId: effectivePeerId, postbox: context.account.postbox) |> take(1) |> map {
            return $0?.id
        } |> filter { $0 != nil } |> map { $0! }
        let call = peer |> mapToSignal {
            PeerInfoUIHooks.shared.startPhoneCall(context, $0, isVideo)
        } |> deliverOnMainQueue
        self.callDisposable.set(call.start())
    }
    
    func openPersonalChannel(_ item: UserInfoPersonalChannel) {
        if let chat = (LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(item.peer.id.toInt64())), "additional": .bool(true)]) as? LoomScreenController) {
            self.pushViewController(chat)
        }
    }
        
    func botAddToGroup() {
        let context = self.context
        let peerId = self.peerId
        let result = LoomPeerPicker.present(window: context.window, context: context, title: L.selectPeers.titleSelectGroupOrChannel, source: .chats(settings: [.groups, .channels]), limit: 1)
        |> mapToSignal { selection -> Signal<(dest: Peer, source: Peer), NoError> in
            guard let sourceId = selection.first else { return .complete() }
            return combineLatest(context.account.postbox.loadedPeerWithId(peerId), context.account.postbox.loadedPeerWithId(sourceId)) |> map {
                (dest: $0, source: $1)
            }
        } |> deliverOnMainQueue

        _ = result.start(next: { [weak self] values in
            let addAdmin:()->Void = {
                LoomScreens.present("channel.addbot", context: context, state: ["peerId": .string(String(values.source.id.toInt64())), "adminId": .string(String(values.dest.id.toInt64()))], onResult: { [weak self] result in
                    if let id = result.asString.flatMap(Int64.init) { self?.peerChat(PeerId(id)) }
                })
            }
            let addSimple:()->Void = {
                LoomAppUI.ask(L.confirm.addBotToGroup(values.source.displayTitle), for: context.window) { [weak self] answer in
                    guard answer.ok else { return }
                    PeerInfoUIHooks.shared.addBotAsMember(context, values.dest, values.source, { [weak self] peerId in
                        self?.peerChat(peerId, postId: nil)
                    }, { error in
                        LoomAppUI.info(error, for: context.window)
                    })
                }
            }
            guard let asAdmin = canInviteBotAsAdmin(values.source) else { return }
            if asAdmin {
                addAdmin()
            } else {
                addSimple()
            }
        })
    }

    func addBotToCommunity() {
        pushLoomScreen("community.intro", state: ["peerId": .int(Int(peerId.toInt64()))])
    }

    func openCommunity(_ communityId: PeerId) { AppActions.perform(.featureShowCommunityView, context, communityId) }

    func removeBotFromCommunity(_ communityId: PeerId) {
        let context = self.context
        let peerId = self.peerId
        LoomAppUI.ask(L.userInfo.removeBotFromCommunity, for: context.window) { answer in
            guard answer.ok else { return }
            _ = context.engine.peers.toggleCommunityPeerLink(communityId: communityId, peerId: peerId, action: .unlink).start()
        }
    }
    func botShare(_ botName: String) {
        LoomScreens.present("share.modal", context: context, state: ["link": .string(context.meUrlPrefix + "\(botName)")])
    }
    
    func giftBirthday() {
        let context = self.context
        let peerId = self.peerId
        AppActions.perform(.featureShowMultigift, context, ([peerId], nil))
        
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
        AppActions.perform(.featureReportContent, context, (.peer(peerId), L.report.complicatedPeerTitle(user.displayTitle)))
    }

    func reportBot() {
        let peerId = self.peerId
        let context = self.context
        AppActions.perform(.featureReportContent, context, (.peer(peerId), L.report.complicatedPeerTitle(self.peer?.displayTitle ?? "")))
        
    }
    
    func botSearch() {
        confirmLockdownChatNavigation(context: context, peerId: peerId) { [weak self] in
            guard let self, let controller = (LoomScreens.controller("chat.screen", context: self.context, state: ["peerId": .int(Int(self.peerId.toInt64())), "additional": .bool(true)]) as? LoomScreenController) else { return }
            self.pushViewController(controller)
            PeerInfoUIHooks.shared.openChatSearch(controller)
        }
    }

    func showBotInfo() { updateState { $0.showsBotInfo = true } }

    func showBotWidget() {
        confirmLockdownCategory(for: context.window, category: .miniApps, scope: .extended, title: L.lockdown.widgetRowItemLoadWidgetTitle, information: L.lockdown.confirmLoadWidgetBotInfo, action: L.lockdown.widgetRowItemLoadWidget, blockedInformation: L.lockdown.blockedWidgets, useLoomCaption: true) { [weak self] confirmed in
            if confirmed {
                self?.updateState { $0.showsBotInfo = false }
            }
        }
    }

    func botPrivacy() {
        _ = Sender.enqueue(input: ChatTextInputState(inputText: "/privacy"), context: context, peerId: peerId, replyId: nil, threadId: nil).start()
        pullNavigation()?.back()
    }
    
    func startSecretChat() {
        let context = self.context
        let notice = self.notice
        let peerId = self.peerId
        let pendingWork = PeerInfoWork.current
        let peer = context.account.postbox.loadedPeerWithId(peerId)
        let premiumRequired = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.IsPremiumRequiredForMessaging(id: peerId))
        let signal = combineLatest(peer, premiumRequired) |> castError(CreateSecretChatError.self) |> deliverOnMainQueue |> mapToSignal { peer, premiumRequired -> Signal<PeerId?, CreateSecretChatError> in
            if !context.isPremium && premiumRequired {
                return .single(nil)
            }
            let confirm = LoomAppUI.confirmed(L.peerInfo.confirmStartSecretChat(peer.displayTitle), title: L.peerInfo.confirmSecretChatHeader, ok: L.peerInfo.confirmSecretChatOK, for: context.window) |> castError(CreateSecretChatError.self)
            return confirm |> filter { $0 } |> mapToSignal { _ in
                return confirmLockdownChatSignal(context: context, peerId: peer.id, scope: .extended) |> castError(CreateSecretChatError.self)
            } |> filter { $0 } |> mapToSignal { _ -> Signal<PeerId?, CreateSecretChatError> in
                return peerInfoWork(context.engine.peers.createSecretChat(peerId: peer.id), work: pendingWork, window: context.window) |> map(Optional.init)
            }
        } |> deliverOnMainQueue

        startSecretChatDisposable.set(signal.start(next: { [weak self] peerId in
            if let strongSelf = self {
                if let peerId = peerId {
                    confirmLockdownChat(context: strongSelf.context, peerId: strongSelf.peerId, scope: .extended) { [weak strongSelf] in
                        guard let strongSelf else { return }
                        if let chat = LoomScreens.controller("chat.screen", context: strongSelf.context, state: ["peerId": .int(Int(peerId.toInt64()))]) as? LoomScreenController {
                            strongSelf.pushViewController(chat)
                        }
                    }
                }
            }
        }, error: { error in
            switch error {
            case .generic:
                notice("error", [])
            case .limitExceeded:
                notice("floodWait", [])
            case let .premiumRequired(peer):
                LoomAppUI.toast(L.chat.secretChatPremiumRequired(peer._asPeer().compactDisplayTitle), button: L.alert.learnMore, for: context.window, callback: { _ in
                    PeerInfoUIHooks.shared.showPremiumBoarding(context, .settings, false, nil)
                })
            }
        }))
    }
    
    override func dismissEdition() {
        updateState {
            $0.savingData = false
            $0.editingState = nil
        }
    }

    func updateState(refreshRows: Bool = true, _ update: (inout UserInfoState) -> Void) { mutateInfoState(refreshRows: refreshRows, update) }

    func updateEditingNames(firstName: String?, lastName: String?, notes: CachedUserData.Note?, refreshRows: Bool = true) {
        updateState(refreshRows: refreshRows) { state in
            guard state.editingState != nil, !isLoomEditSaving else { return }
            state.editingState = .init(editingFirstName: firstName, editingLastName: lastName, editingNotes: notes)
        }
    }

    func updateBlocked(peer: Peer,_ blocked:Bool, _ isBot: Bool) {
        let context = self.context
        let pendingWork = PeerInfoWork.current
        confirmBlocked(peer: peer, blocked) { [weak self] confirmed in
            guard let self, confirmed else { return }
            let signal = peerInfoWork(self.blockedRequest(peer: peer, blocked) |> deliverOnMainQueue, work: pendingWork, window: context.window)
            self.blockDisposable.set(signal.start(error: { [weak self] _ in
                self?.notice("errorAlert", [])
            }))
            self.openRestartedBot(peer: peer, blocked, isBot)
        }
    }

    func confirmBlocked(peer: Peer, _ blocked: Bool, _ answer: @escaping (Bool) -> Void) {
        let confirmation = PeerInfoModerationPolicy.record("block", ["blocked": .bool(blocked), "title": .string(peer.displayTitle)])
        guard case let .bool(needsDialog)? = confirmation["confirm"] else { return answer(false) }
        guard needsDialog else { return answer(true) }
        LoomAppUI.ask(confirmation["body"]?.asString ?? "", title: confirmation["title"]?.asString ?? "",
                      ok: confirmation["button"]?.asString ?? "", for: context.window) { answer($0.ok) }
    }

    func blockedRequest(peer: Peer, _ blocked: Bool) -> Signal<Never, PeerInfoHeaderActionError> {
        let peerId = (peer as? TelegramSecretChat)?.regularPeerId ?? peer.id
        return blocked
            ? context.blockedPeersContext.add(peerId: peerId) |> mapError { _ in .failed }
            : context.blockedPeersContext.remove(peerId: peerId) |> mapError { _ in .failed }
    }

    func openRestartedBot(peer: Peer, _ blocked: Bool, _ isBot: Bool) {
        if !blocked && isBot, let chat = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peer.id.toInt64()))], native: ["action": ChatInitialAction.start(parameter: "", behavior: .automatic) as Any]) as? LoomScreenController {
            pushViewController(chat)
        }
    }
    
    func deleteContact() { confirmDeletion {} }
    private func confirmDeletion(_ confirmed: @escaping () -> Void) {
        let context = self.context
        let peerId = self.peerId
        let pendingWork = PeerInfoWork.current
        LoomAppUI.ask(L.peerInfo.confirmDeleteContact, ok: L.modal.delete, destructive: true, for: context.window) { answer in
            guard answer.ok else { return }
            confirmed()
            _ = peerInfoWork(context.engine.contacts.deleteContactPeerInteractively(peerId: peerId) |> deliverOnMainQueue, work: pendingWork, window: context.window).start()
        }

    }

    func encryptionKey() {
        pushLoomScreen("peerinfo.secretkey", state: ["peerId": .string(String(peerId.toInt64()))])
    }
    
    func suggestBirthday() {
        let context = self.context, notice = self.notice, peerId = self.peerId, pendingWork = PeerInfoWork.current
        let select: (Date) -> Void = { date in
            _ = peerInfoWork(context.engine.peers.suggestBirthday(peerId: peerId, birthday: date.birthday), work: pendingWork, window: context.window).startStandalone(error: { error in
                switch error {
                case .generic:
                    notice("error", [])
                }
            }, completed: {
                notice("birthdaySuggested", [])
            })
        }
        _ = LoomModalMorphContext.withSource(rowMorphSource(145)) {
            LoomScreens.open("calendar.picker", context: context, state: ["height": 310, "lowYear": 1900, "canBeNoYear": true]) { result in
                if let seconds = result.asDouble { DispatchQueue.main.async { select(Date(timeIntervalSince1970: seconds)) } }
            }
        }
    }
    
    func updateContactPhoto(_ custom: LoomPixelImage?, event: PlatformInputEvent?, type: SetPhotoType) {
        let context = self.context
        let peerId = self.peerId
        let isEditableBot = peer?.botInfo?.flags.contains(.canEdit) == true
        let prompt = L.userInfo.setPhotoInfo(peer?.compactDisplayTitle ?? "")

        let confirm: PeerInfoAvatarConfirmation = { url, apply in
            let picked = LoomPickedImages(limit: 1), subscription = MetaDisposable()
            guard let modal = LoomScreens.modal("peerinfo.photoconfirm", context: context, state: ["setPhoto": .bool(type == .set)], native: ["peerId": peerId, "images": picked],
                onResult: { _ in apply() }, onClose: subscription.dispose) else { return }
            subscription.set((url |> distinctUntilChanged |> mapToSignal { isolatedImageSignal($0) } |> deliverOnMainQueue).start(next: { [weak modal] image in
                modal?.screen.set("proposed", .string(image.map { picked.add($0) } ?? ""))
            }))
            LoomScreens.present(modal, for: context.window)
        }
        let confirmFromMenu: PeerInfoAvatarConfirmation = { url, apply in
            if isEditableBot { apply() } else { confirm(url, apply) }
        }
        func photoEditor(confirmation: @escaping PeerInfoAvatarConfirmation) -> (Signal<LoomPixelImage, NoError>) -> Void {
            peerInfoAvatarPhotoEditor(owner: self, context: context, confirm: confirmation, removesTemporaryFile: false) { owner, url in
                DispatchQueue.main.async { [weak owner] in owner?.uploadContactAvatar(.photo(url.path), type: type) }
            }
        }
        func picker(confirmation: @escaping PeerInfoAvatarConfirmation) -> () -> Void {
            let uploadVideo: (Signal<PeerInfoVideoAvatarState, NoError>) -> Void = { signal in
                self.uploadContactAvatar(.video(signal), type: type)
            }
            return peerInfoAvatarFilePicker(context: context, photo: photoEditor(confirmation: confirmation),
                                           video: uploadVideo, prompt: { prompt }, confirm: confirmation)
        }

        if let custom {
            photoEditor(confirmation: confirmFromMenu)(.single(custom))
            return
        }
        if let event, let anchor = event.hostWindow?.contentHost {
            let select = picker(confirmation: confirmFromMenu)
            LoomMenuHost.show("peer.info.avatar.menu", bundle: .module, data: ["mode": .string("contact")], event: event, for: anchor, account: context) { id in
                if id == "select" { select() }
            }
        } else {
            picker(confirmation: confirm)()
        }
    }

    enum AvatarUpload {
        case photo(String)
        case video(Signal<PeerInfoVideoAvatarState, NoError>)

        var isVideo: Bool {
            if case .video = self { return true }
            return false
        }
    }

    func uploadContactAvatar(_ media: AvatarUpload, type: SetPhotoType) {
        let update: ((inout UserInfoState) -> Void) -> Void = { [weak self] in self?.updateState($0) }
        let clearUpload = { update { $0.updatingPhotoState = nil } }
        let cancel = { [weak self] in
            self?.updatePhotoDisposable.set(nil)
            clearUpload()
        }
        func preview(_ image: LoomPixelImage?, progress: Float) {
            update { $0.updatingPhotoState = .init(progress: progress, image: image, cancel: cancel) }
        }

        let context = self.context
        let peerId = self.peerId
        let title = peer?.compactDisplayTitle ?? ""
        let notice = self.notice
        let isVideo = media.isVideo
        let showsTooltip = isVideo || peer?.botInfo?.flags.contains(.canEdit) != true
        let mode: SetCustomPeerPhotoMode = type == .suggest ? .suggest : .custom
        func upload(_ photo: LocalFileReferenceMediaResource, video: LocalFileReferenceMediaResource? = nil,
                    keyFrame: Double? = nil) -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> {
            context.engine.contacts.updateContactPhoto(peerId: peerId, resource: EngineMediaResource(photo),
                                                      videoResource: video.map { EngineMediaResource($0) }, videoStartTimestamp: keyFrame,
                                                      markup: nil, mode: mode, mapResourceToAvatarSizes: { resource, representations in
                mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
            })
        }

        let signal: Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError>
        switch media {
        case let .photo(path):
            let ready: Signal<Void, NoError>
            if type == .set {
                ready = isolatedImageSignal(URL(fileURLWithPath: path)) |> map { preview($0, progress: 0) }
            } else {
                ready = .single(())
            }
            signal = ready |> castError(UploadPeerPhotoError.self) |> mapToSignal { _ in
                upload(LocalFileReferenceMediaResource(localFilePath: path, randomId: arc4random64()))
            }
        case let .video(source):
            signal = peerInfoUploadAvatarVideo(source, includeCompletedPreview: type == .set, preview: type == .set ? preview : nil) { thumb, video, keyFrame in
                upload(thumb, video: video, keyFrame: keyFrame) |> mapToSignal { status in
                    guard case let .progress(progress) = status else { return .complete() }
                    return progress == 1 ? .single(.complete([])) : .next(.progress(0.2 + progress * 0.8))
                }
            }
        }

        let delivered = signal |> deliverOnMainQueue
        switch type {
        case .suggest:
            let finish: () -> Void = { [weak self] in
                if showsTooltip {
                    notice("photoSuggested", [.string(title)])
                }
                update { $0.suggestingPhotoState = nil }
                self?.pullNavigation()?.back()
            }
            updatePhotoDisposable.set(delivered.start(next: { status in
                if isVideo, case .complete = status {
                    finish()
                } else {
                    update { $0.suggestingPhotoState = .init(progress: 0, cancel: {}) }
                }
            }, error: { _ in
                update { $0.suggestingPhotoState = nil }
                notice("error", [])
            }, completed: {
                if !isVideo { finish() }
            }))
        case .set:
            updatePhotoDisposable.set(delivered.start(next: { status in
                switch status {
                case let .progress(progress):
                    update { $0.updatingPhotoState = $0.updatingPhotoState?.withUpdatedProgress(progress) }
                case .complete:
                    if isVideo { clearUpload() }
                    else { update { _ in } }
                }
            }, error: { _ in clearUpload() }, completed: {
                clearUpload()
                resetPeerPhotos(peerId: peerId)
                if showsTooltip {
                    notice("photoSet", [.string(title)])
                }
            }))
        }
    }

    func resetPhoto() {
        let context = self.context
        let peerId = self.peerId
        let pendingWork = PeerInfoWork.current
        LoomAppUI.ask(L.userInfo.resetPhotoConfirm(peer?.compactDisplayTitle ?? ""), ok: L.userInfo.resetPhotoConfirmOK, for: context.window) { answer in
            guard answer.ok else { return }
            let signal = context.engine.contacts.updateContactPhoto(peerId: peerId, resource: nil, videoResource: nil, videoStartTimestamp: nil, markup: nil, mode: .custom, mapResourceToAvatarSizes: { _,_  in
                return .complete()
            })
            _ = peerInfoWork(signal, work: pendingWork, window: context.window).start()
        }
    }

    deinit {
        agentStateDisposable.dispose()
        agentOperationDisposable.dispose()
        secretKeyDisposable.dispose()
        shareDisposable.dispose()
        blockDisposable.dispose()
        startSecretChatDisposable.dispose()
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
    let text: String

    init(_ initialSize: NSSize, stableId: AnyHashable, text: String, viewType: PeerInfoViewType, customTheme: PeerInfoRowTheme?) {
        self.text = text
        super.init(initialSize, stableId: stableId, viewType: viewType, customTheme: customTheme)
    }

    override var height: CGFloat { documentHeight > 0 ? documentHeight : super.height }

    override var accessibilityLabel: String? {
        let text = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FFFC}")))
        return text.isEmpty ? nil : String.spokenLabel(text)
    }

    override var accessibilityRole: PlatformAccessibilityRole? { .staticText }

    override var accessibilityIncludesChildren: Bool { false }
}

struct UserInfoEntry<Context: AccountContextProtocol>: PeerInfoPlannedRow {
    enum Content: Equatable {
        case info(peerView: PeerInfoEntryHeader, editable:Bool, updatingPhotoState:PeerInfoUpdatingPhotoState?, stories: PeerExpiringStoryListContext.State?, savedMuicProfileState: ProfileSavedMusicContext.State?, isAgent: Bool, mutedByDefault: Bool)
        case personalChannel(item: UserInfoPersonalChannel)
        case input
        case editorFooter(PeerInfoEditFooterItem.Kind)
        case agent(index: Int, row: LoomRecord)
        case about(text: String, launchApp: Bool, agentSetup: Bool = false)
        case aboutInfo(text: String)
        case botManager(peer: EnginePeer)
        case botInviteAttribution(isOwner: Bool, peer: EnginePeer?)
        case botStarsBalance(text: String)
        case botTonBalance(text: String)
        case botPermissionsHeader(text: String)
        case botPermissionsStatus(value: Bool)
        case botPermissionsGeo(value: Bool)
        case botEditUsername
        case botAffiliate(text: String, starRefProgram: TelegramStarRefProgram?)
        case verifyAccounts(verification: BotVerifierSettings)
        case editBot
        case bio(text: String, PeerEquatable)
        case birthday(text: String, Bool)
        case scam(title: String, text: String)
        case unofficialWarning(text: String)
        case phoneNumber(index: Int, value: PhoneNumberWithLabel, canCopy: Bool)
        case notes(index: Int, value: CachedUserData.Note)
        case peerId(value: String)
        case userName(value: [UserInfoAddress])
        case verifiedInfo(value: PeerVerification)
        case businessLocation(peer: EnginePeer, businessLocation: TelegramBusinessLocation)
        case businessHours(peer: EnginePeer, businessHours: TelegramBusinessHours, revealed: Bool, displayMyZone: Bool)
        case reportReaction(value: MessageId)
        case botProfileWidget(widget: BotProfileWidget)
        case addContact, deleteContact, shareContact, editContact
        case botInvite, botAddToGroup, botAddToGroupInfo
        case botAddToCommunity, botAddToCommunityInfo
        case botLinkedCommunity(peer: PeerEquatable)
        case botRemoveFromCommunity(communityId: PeerId)
        case suggestBirthday
        case setPhoto(UserInfoArgumentsSetPhotoType)
        case resetPhoto(TelegramMediaImage, TelegramUser)
        case block(peer: PeerEquatable, blocked: Bool, isBot: Bool)
        case encryptionKey(fingerprint: SecretChatKeyFingerprint?)
        case media(PeerInfoEntryMedia)
        case section
    }

    let placement: PeerInfoPlacement
    let content: Content

    var stableId: AnyHashable {
        if case let .agent(_, row) = content, let id = row["id"]?.asString {
            return AnyHashable("agent_\(id)")
        }
        return AnyHashable(placement.id)
    }

    func item<C: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<C>) -> HostedRowItem {
        return item(initialSize: initialSize, arguments: arguments, contactEditTheme: nil)
    }

    private static func peerLinkSpan<C: AccountContextProtocol>(_ title: String, peerId: PeerId, arguments: PeerInfoArguments<C>) -> LoomCoreTextBackend.Label.Span {
        let link = ChatHistoryLink.peerInfo(link: "", peerId: peerId, action: nil, openChat: false, postId: nil, callback: { peerId, _, _, _ in arguments.peerInfo(peerId) })
        var span = LoomCoreTextBackend.Label.Span(title, font: .normal(.text), color: (link == nil ? theme.colors.accent : presentation.colors.link).cgColor)
        span.linkValue = link
        return span
    }

    func item<C: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<C>, contactEditTheme: PeerInfoRowTheme?) -> HostedRowItem {
        let actionColor = contactEditTheme?.accentColor ?? theme.colors.accent
        let role = placement.role
        let title = role["title"]?.asString ?? ""
        var actionCardTheme: PeerInfoRowTheme { .init(cardLayout: PeerInfoCardAppearance.cardLayout) }
        let arguments = arguments as! UserInfoArguments<Context>
        var state: UserInfoState { arguments.state as! UserInfoState }
        switch content {
        case let .info(peerView, editable, updatingPhotoState, stories, savedMusic, isAgent, mutedByDefault):
            return PeerInfoProfileHeader(initialSize, stableId:stableId.hashValue, context: arguments.context, arguments: arguments, peerView: peerView.view, threadData: nil, threadId: nil, stories: stories, viewType: viewType, editing: editable, updatingPhotoState: updatingPhotoState, updatePhoto: { image, event in
                arguments.updateContactPhoto(image, event: event, type: .set)
            }, giftsContext: arguments.getStarGiftsContext?(), savedMusic: savedMusic, profileSavedMusic: arguments.getSavedMusicContext?(), isAgent: isAgent, mutedByDefault: mutedByDefault)
        case let .personalChannel(item):
            return PersonalChannelRowItem(initialSize, stableId: stableId.hashValue, context: arguments.context, item: item, viewType: viewType, action: {
                arguments.openPersonalChannel(item)
            })
        case .input:
            return PeerInfoLoomEditEntry.fieldItem(initialSize, stableId: stableId.hashValue, field: editField,
                                                   arguments: arguments, editTheme: contactEditTheme)
        case let .editorFooter(kind):
            let link: ((String) -> Void)? = switch kind {
            case .botFooter: { _ in arguments.openBotfather() }
            case .notesFooter: { _ in }
            default: nil
            }
            return PeerInfoEditFooterItem(initialSize, stableId: stableId.hashValue, kind: kind, text: title, viewType: viewType,
                                          textColor: contactEditTheme?.grayTextColor ?? theme.colors.listGrayText, linkAction: link)
        case .botEditUsername:
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: title, type: .nextContext(role["detail"]?.asString ?? ""), viewType: viewType, action: arguments.openEditBotUsername)
        case let .botAffiliate(text, starRefProgram):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.botAffiliate, icon: state.editingState == nil ? TelegramThemeHooks.shared.image(.iconBotAffiliate).precomposed(flipVertical: true) : nil, type: .nextContext(text), viewType: viewType, action: {
                arguments.openAffiliate(starRefProgram: starRefProgram)
            }, customTheme: state.editingState == nil ? actionCardTheme : nil)
        case let .verifyAccounts(verification):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: title, type: .nextContext(""), viewType: viewType, action: {
                arguments.openVerifyAccounts(verification)
            })
        case let .botStarsBalance(text):
            let amount = PeerInfoBalancePart(currency: .stars, text: text)
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.botEditStarsBalanceNew, icon: theme.icons[.peerInfoStarsBalance], type: .balance([amount]), viewType: viewType, action: arguments.openStarsBalance, customTheme: actionCardTheme)
        case let .botTonBalance(text):
            let amount = PeerInfoBalancePart(currency: .ton, text: text)
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.botEditTonBalance, icon: theme.icons[.peerInfoTonBalance], type: .balance([amount]), viewType: viewType, action: arguments.openTonBalance, customTheme: actionCardTheme)
        case let .botPermissionsHeader(text):
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: .plain(text), viewType: viewType)
        case let .botPermissionsStatus(value):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.botPermissionsStatus, icon: TelegramThemeHooks.shared.image(.iconPeerInfoBotStatus).precomposed(flipVertical: true), type: .switchable(value), viewType: viewType, action: {
                arguments.togglePermissionsStatus()
            }, customTheme: state.editingState == nil ? actionCardTheme : nil)
        case let .botPermissionsGeo(value):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.botPermissionsGeo, icon: TelegramThemeHooks.shared.image(.iconPeerInfoBotLocation).precomposed(flipVertical: true), type: .switchable(value), viewType: viewType, action: {
                arguments.togglePermissionsGeo()
            }, customTheme: state.editingState == nil ? actionCardTheme : nil)
        case .editBot:
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: title, nameColor: theme.colors.accent, viewType: viewType, action: {
                arguments.editBot(role["command"]?.asString)
            })
        case let .agent(_, row):
            let title = row["title"]?.asString ?? ""
            let id = row["id"]?.asString ?? ""
            if let connection = row["connection"]?.asString {
                return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: title, provider: row,
                    type: .selectable(row["selected"] == .bool(true)), viewType: viewType, action: { arguments.selectAgentConnection(connection) },
                    menuItems: { [ContextMenuItem(L.modal.delete, handler: { arguments.removeAgentConnection(connection) },
                                                  destructive: true, itemImage: MenuAnimation.menu_delete.rawValue)] }, customTheme: actionCardTheme)
            }
            switch id {
            case "model", "effort":
                return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: title,
                    type: row["detail"]?.asString.map(PeerInfoInteractedType.nextContext) ?? .next, viewType: viewType,
                    action: { arguments.openAgentPicker(id) }, customTheme: actionCardTheme)
            case "info":
                return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: .plain(title), viewType: .textBottomItem)
            case "loading":
                return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: title, type: .loading, viewType: viewType, enabled: false, customTheme: actionCardTheme)
            default:
                return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: title, icon: id == "add" ? theme.icons[.chat_filter_add] : nil,
                    nameColor: theme.colors.accent, viewType: viewType,
                    action: id == "add" ? arguments.addAgentProvider : arguments.reloadAgentConnections, customTheme: actionCardTheme)
            }
        case let .about(text, launchApp, agentSetup):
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
        case let .aboutInfo(text):
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: .markdown(text, linkHandler: { link in
                LinkHooks.shared.openExternalLink(link, false)
            }), viewType: viewType)
        case let .botInviteAttribution(isOwner, peer):
            let text = isOwner ? L.userInfo.entriesCurrentBotOwner : L.userInfo.entriesInvitedBy
            var spans: [LoomCoreTextBackend.Label.Span] = [.init(text, font: .normal(.text), color: theme.colors.grayText.cgColor)]
            if let peer {
                spans.append(Self.peerLinkSpan(peer._asPeer().displayTitle, peerId: peer.id, arguments: arguments))
            } else {
                spans.append(.init(L.userInfo.entriesUnavailable, font: .normal(.text), color: theme.colors.grayText.cgColor))
            }
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: .spans(spans), viewType: viewType)
        case let .botManager(peer):
            let managerName = "@\(peer.addressName ?? peer._asPeer().displayTitle)"
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: .spans([
                .init("</> ", font: .normal(.text), color: theme.colors.grayText.cgColor),
                .init(L.userInfo.managedBotCreatedBy, font: .normal(.text), color: theme.colors.grayText.cgColor),
                Self.peerLinkSpan(managerName, peerId: peer.id, arguments: arguments),
            ]), viewType: viewType)
        case let .bio(text, peer):
            return TextAndLabelItem(initialSize, stableId:stableId.hashValue, label: L.peerInfo.bio, copyMenuText: L.text.copyLabelBio, text:text, context: arguments.context, viewType: viewType, profileStyle: true, detectLinks: true, onlyInApp: !peer.peer.isPremium, openInfo: { peerId, toChat, postId, _ in
                if toChat {
                    arguments.peerChat(peerId, postId: postId)
                } else {
                    arguments.peerInfo(peerId)
                }
            }, hashtag: { value in
                arguments.context.bindings.globalSearch(value, nil, nil)
            }, canTranslate: true)
        case let .verifiedInfo(value):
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
            let caption = PeerInfoRowText(entities, prefix + value.description, arguments.context, fontSize: FontSize.text, openInfo: { peerId, _, _, _ in
                arguments.peerInfo(peerId)
            }, textColor: theme.colors.listGrayText, linkColor: theme.colors.listGrayText, underlineLinks: true)

            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: .text(caption), viewType: viewType)
        case let .birthday(text, canBirth):
            return  TextAndLabelItem(initialSize, stableId:stableId.hashValue, label: L.peerInfo.birthday, copyMenuText: L.context.copy, text:text, context: arguments.context, viewType: viewType, profileStyle: true, gift: canBirth ? arguments.giftBirthday : nil, usesBirthdayTextSystem: true)
        case let .phoneNumber(_, value, canCopy):
            let plan = PeerInfoRowPolicy.record("phone", ["number": .string(value.number), "copy": .bool(canCopy)])
            var items: [ContextMenuItem] = []
            if let disclaimer = plan["disclaimer"]?.asString {
                if plan["disclaimerSeparator"] == .bool(true) {
                    items.append(ContextMenuItem.separator())
                }
                items.append(ContextMenuItem(disclaimer, handler: {
                    LinkHooks.shared.openExternalLink("https://fragment.com", false)
                }, itemImage: MenuAnimation.menu_show_info.rawValue, removeTail: false, overrideWidth: 200))
            }
            return TextAndLabelItem(initialSize, stableId: stableId.hashValue, label: value.label, copyMenuText: L.text.copyLabelPhoneNumber, text: AppActions.perform(.peerInfoFormatPhoneNumber, arguments.context, value.number) ?? value.number, context: arguments.context, viewType: viewType, profileStyle: true, canCopy: canCopy, _copyToClipboard: {
                if plan["fragment"] == .bool(true) {
                    arguments.openFragment(.phoneNumber(value.number))
                } else if let number = plan["copy"]?.asString {
                    arguments.copy(number)
                }
            }, contextItems: items)
        case let .notes(_, value):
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
        case let .userName(value):
            return PeerInfoProfileTextRow.username(initialSize, stableId: stableId.hashValue, addresses: value,
                                                   viewType: viewType, arguments: arguments)
        case let .peerId(value):
            return PeerInfoProfileTextRow.peerId(initialSize, stableId: stableId.hashValue, value: value, viewType: viewType, arguments: arguments)
        case let .businessLocation(peer, location):
            if location.coordinates == nil {
                return TextAndLabelItem(initialSize, stableId: stableId.hashValue, label: L.peerInfo.businessLocation, copyMenuText: L.text.copy, text: location.address, context: arguments.context, viewType: viewType, profileStyle: true)
            }
            return PeerInfoLocationRowItem(initialSize, stableId: stableId.hashValue, context: arguments.context, location: location, viewType: viewType, open: {
                arguments.openLocation(peer._asPeer(), location)
            })
        case let .businessHours(_, businessHours, revealed, displayMyZone):
            return PeerInfoHoursRowItem(initialSize, stableId: stableId.hashValue, revealed: revealed, businessHours: businessHours, displayLocalTimezone: displayMyZone, viewType: viewType, open: {
                arguments.openHours()
            }, toggleDisplayZoneTime: arguments.toggleDisplayZoneTime)
        case let .reportReaction(value):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.reportReaction, nameColor: theme.colors.redUI, type: .none, viewType: viewType, action: {
                arguments.reportReaction(value)
            }, customTheme: actionCardTheme)
        case let .scam(title, text):
            return  TextAndLabelItem(initialSize, stableId:stableId.hashValue, label: title, copyMenuText: L.text.copy, labelColor: theme.colors.redUI, text: text, context: arguments.context, viewType: viewType, profileStyle: true, detectLinks:false)
        case let .unofficialWarning(text):
            return UnofficialWarningItem(initialSize, stableId: stableId.hashValue, text: text, viewType: viewType, customTheme: actionCardTheme)
        case let .botProfileWidget(widget):
            guard let peer = arguments.peer as? TelegramUser,
                  let row = PeerInfoUIHooks.shared.makeBotProfileWidgetRow(initialSize, stableId.hashValue, arguments.context, peer, widget, { peerId, toChat, postId, action in
                      if toChat {
                          confirmLockdownChatNavigation(context: arguments.context, peerId: peerId) {
                              if let chat = (LoomScreens.controller("chat.screen", context: arguments.context, state: ["peerId": .int(Int(peerId.toInt64())), "additional": .bool(true)], native: ["focus": ChatFocusTarget(messageId: postId) as Any, "action": action as Any]) as? LoomScreenController) {
                                  arguments.pushViewController(chat)
                              }
                          }
                      } else {
                          arguments.peerInfo(peerId)
                      }
                  }) else {
                return PeerInfoRowItem(initialSize, height: 0, stableId: stableId.hashValue, viewType: .separator)
            }
            return row
        case .botInvite:
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.userInfo.entriesInviteToBot, icon: TelegramVectorIcons.named("Icon_Community_AddTo")?.precomposed(theme.colors.accent, flipVertical: true), nameColor: theme.colors.accent, type: .none, viewType: viewType, action: {
                if let bot = arguments.peer as? TelegramUser {
                    LoomPeerPicker.presentBotInvite(context: arguments.context, window: arguments.context.window, bot: bot)
                }
            }, customTheme: actionCardTheme)
        case .botAddToGroup:
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.botAddTo, nameColor: theme.colors.accent, type: .none, viewType: viewType, action: {
                arguments.botAddToGroup()
            }, customTheme: actionCardTheme)
        case .botAddToGroupInfo:
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: L.peerInfo.botAddToInfo, viewType: viewType)
        case .botAddToCommunity:
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.userInfo.addBotToCommunity, icon: TelegramVectorIcons.named("Icon_Community_AddTo")?.precomposed(theme.colors.accent, flipVertical: true), nameColor: theme.colors.accent, type: .none, viewType: viewType, action: {
                arguments.addBotToCommunity()
            })
        case .botAddToCommunityInfo:
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: L.userInfo.addBotToCommunityInfo,
                                                viewType: viewType)
        case let .botLinkedCommunity(peer):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: peer.peer.displayTitle, avatarPeer: peer.peer,
                                         viewType: viewType, action: { arguments.openCommunity(peer.id) })
        case let .botRemoveFromCommunity(communityId):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.userInfo.removeBotFromCommunityButton, nameColor: theme.colors.redUI, type: .none, viewType: viewType, action: {
                arguments.removeBotFromCommunity(communityId)
            })
        case .addContact:
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.addContact, nameColor: theme.colors.accent, type: .none, viewType: viewType, action: {
                arguments.addContact()
            }, customTheme: actionCardTheme)
        case .encryptionKey:
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.encryptionKey, type: .next, viewType: viewType, action: {
                arguments.encryptionKey()
            }, customTheme: actionCardTheme)
        case .suggestBirthday:
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: title, nameColor: actionColor, viewType: viewType, action: arguments.suggestBirthday, customTheme: contactEditTheme)
        case let .setPhoto(type):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: title, nameColor: actionColor, type: role["loading"] == .bool(true) ? .loading : .none, viewType: viewType, action: {
                arguments.updateContactPhoto(nil, event: nil, type: type)
            }, customTheme: contactEditTheme)
        case let .resetPhoto(image, user):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: title, avatarPeer: user.withUpdatedPhoto(image.representations),
                                         nameColor: actionColor, viewType: viewType, action: arguments.resetPhoto, customTheme: contactEditTheme)
        case let .block(peer, isBlocked, isBot):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: role["title"]?.asString ?? (isBot ? (!isBlocked ? L.peerInfo.stopBot : L.peerInfo.restartBot) : (!isBlocked ? L.peerInfo.blockUser : L.peerInfo.unblockUser)), nameColor: theme.colors.redUI, type: .none, viewType: viewType, action: {
                arguments.updateBlocked(peer: peer.peer, !isBlocked, isBot)
            }, customTheme: actionCardTheme)
        case .shareContact:
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: title, viewType: viewType, action: arguments.shareContact)
        case .editContact:
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: title, viewType: viewType, action: arguments.editContact)
        case .deleteContact:
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: title, nameColor: contactEditTheme?.redColor ?? theme.colors.redUI, viewType: viewType, action: arguments.deleteContact, customTheme: contactEditTheme)
        case let .media(media):
            return PeerInfoSharedRows.media(initialSize, stableId: stableId.hashValue, media: media, viewType: viewType, arguments: arguments)
        case .section:
            return PeerInfoRowItem(initialSize, height: PeerInfoView<Context>.profileSectionSpacing, stableId: stableId.hashValue, viewType: .separator)
        }
        
    }
    
}

func userInfoEntries<Context: AccountContextProtocol>(view: PeerView, arguments: PeerInfoArguments<Context>, mediaTabsData: PeerMediaTabsData, source: PeerInfoSession<Context>.Source, stories: PeerExpiringStoryListContext.State?, personalChannel: UserInfoPersonalChannel?, revenueState: StarsRevenueStatsContextState?, tonRevenueState: StarsRevenueStatsContextState?, webAppLocationAllowed: Bool?, savedMuicProfileState: ProfileSavedMusicContext.State?, mutedByDefault: Bool, accountPeerId: @autoclosure () -> PeerId) -> [PeerInfoEntry] {

    let arguments = arguments as! UserInfoArguments<Context>
    let state = arguments.state as! UserInfoState

    typealias Entry = UserInfoEntry<Context>
    let controller = arguments.mediaController()
    let editing = state.editingState != nil

    let peer = view.peers[view.peerId]
    let user = peerViewMainPeer(view) as? TelegramUser
    let cached = view.cachedData as? CachedUserData
    let widget = cached?.botProfileWidget
    let widgetAllowed = widget != nil && botProfileWidgetApiIsAvailable && LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never
    let settings = cached?.peerStatusSettings
    let bot = peer?.botInfo
    let usernames = user.map(peerInfoProfileUsernames) ?? []
    let agent: Value
    if let settings = state.agentState?.settings {
        agent = .record([
            "items": .list(settings.keys.map { .string($0.provider) }),
            "providers": .list((state.agentState?.providers ?? []).map { provider in
                .record(["id": .string(provider.id), "name": .string(provider.title), "vendor": .string(provider.vendor),
                         "icon": provider.iconEmojiId.map { .string(String($0)) } ?? .null])
            }),
            "selected": settings.activeProvider.map(Value.string) ?? .null, "modelName": settings.modelName.map(Value.string) ?? .null,
            "modelId": settings.model.map(Value.string) ?? .null, "supportsEffort": .bool(settings.effortSupported),
            "effort": settings.effort.map { .string($0.rawValue) } ?? .null
        ])
    } else {
        agent = .record(["failed": .bool(state.agentState?.loadFailed == true)])
    }
    let manager = cached?.botManagerId.flatMap { view.peers[$0] }
    let community = user?.linkedCommunityId.flatMap { view.peers[$0] }
    let reaction: MessageId?
    switch source {
    case .none: reaction = nil
    case let .reaction(id): reaction = id
    }
    let stars = revenueState?.stats?.balances
    let ton = tonRevenueState?.stats?.balances
    let config = arguments.context.appConfiguration
    let draft = state.editingState
    let page = PeerInfoStructure.record("page", [
        "firstName": draft?.editingFirstName.map(Value.string) ?? .null, "lastName": draft?.editingLastName.map(Value.string) ?? .null,
        "compactTitle": .string(user?.compactDisplayTitle ?? ""), "address": .string(peer?.addressName ?? ""), "suggesting": .bool(state.suggestingPhotoState != nil),
        "noteText": draft?.editingNotes.map { .string($0.text) } ?? .null, "fieldLayout": .int(LoomSkinHost.token("profileFieldLayout", screen: "peerinfo.root") ?? 0),
        "missing": .bool(peer == nil || user == nil), "widget": .bool(widgetAllowed), "showsInfo": .bool(state.showsBotInfo),
        "loaded": .bool(mediaTabsData.loaded && controller != nil), "collections": .int(mediaTabsData.collections.count),
        "editing": .bool(editing), "contact": .bool(view.peerIsContact), "secret": .bool(peer is TelegramSecretChat),
        "selfPeer": .bool(user?.id == arguments.context.peerId), "account": .bool(editing && cached != nil && accountPeerId() == arguments.peerId),
        "personalChannel": .bool(personalChannel != nil), "cached": .bool(cached != nil),
        "risk": .bool(cached?.flags.contains(.unofficialSecurityRisk) == true), "scam": .bool(user?.isScam == true), "fake": .bool(user?.isFake == true),
        "phone": user?.phone.map(Value.string) ?? .null, "usernames": .bool(!usernames.isEmpty), "birthday": .bool(cached?.birthday != nil),
        "about": cached?.about.map(Value.string) ?? .null, "note": .bool(cached?.note != nil),
        "hours": .bool(cached?.businessHours != nil), "location": .bool(cached?.businessLocation != nil),
        "agent": .bool(state.isAgent), "connections": agent,
        "bot": .bool(bot != nil), "userBot": .bool(user?.isBot == true), "editBot": .bool(bot?.flags.contains(.canEdit) == true),
        "webApp": .bool(bot?.flags.contains(.hasWebApp) == true), "groups": .bool(user?.botInfo?.flags.contains(.worksWithGroups) == true),
        "inviter": .bool(settings?.botInviterId != nil), "owner": .bool(settings?.botOwnerId != nil), "manager": .bool(manager != nil),
        "reaction": .bool(reaction != nil), "blocked": .bool(cached?.isBlocked == true), "verified": .bool(cached?.verification != nil),
        "invite": .bool(user.map { canInviteUsersToBot($0) } == true), "program": .bool(cached?.starRefProgram != nil),
        "connectAllowed": .bool(config.getBoolValue("starref_connect_allowed", orElse: false)),
        "programAllowed": .bool(config.getBoolValue("starref_program_allowed", orElse: false)),
        "verifier": .bool(peer?.isBot == true && cached?.botInfo?.verifierSettings != nil), "paid": .bool(peer?.sendPaidMessageStars != nil),
        "personalPhoto": .bool(user?.photo.contains(where: \.isPersonal) == true), "photo": .bool(cached?.photo != nil),
        "community": .bool(user?.linkedCommunityId != nil), "linked": .bool(community != nil),
        "stars": .bool((stars?.overallRevenue.amount.value ?? 0) > 0), "ton": .bool((ton?.overallRevenue.amount.value ?? 0) > 0),
        "emoji": .bool(cached?.flags.contains(.botCanManageEmojiStatus) == true), "geo": webAppLocationAllowed.map(Value.bool) ?? .null,
        "mediaList": .bool(LoomSkinHost.token("profileMediaList", screen: "peerinfo.root") == 1), "showId": .bool(FastSettings.canViewPeerId)
    ], environment: PeerInfoPresentationLocalization.shared)

    let agentRows = page["agentRows"]?.asList ?? []
    return Entry.entries(page, noteEntities: draft?.editingNotes?.entities ?? []) { key in
        if let index = Int(key), agentRows.indices.contains(index), case let .record(row) = agentRows[index] {
            return .agent(index: index, row: row)
        }
        switch key {
        case "widget": return widget.map { .botProfileWidget(widget: $0) }
        case "info": return .info(peerView: .init(view: view), editable: editing, updatingPhotoState: state.updatingPhotoState, stories: stories, savedMuicProfileState: savedMuicProfileState, isAgent: state.isAgent, mutedByDefault: mutedByDefault)
        case "gap": return .section
        case "media":
            return controller.map { .media(.init(controller: $0, isVisible: page["media"] == .bool(true), tabs: mediaTabsData, bot: user?.isBot == true)) }
        case "firstName", "lastName", "editNotes": return .input
        case "personalChannel": return personalChannel.map { .personalChannel(item: $0) }
        case "notesInfo": return .editorFooter(.notesFooter)
        default: break
        }
        guard let peer, let user else { return nil }
        switch key {
        case "warning": return .unofficialWarning(text: L.peerInfo.unofficialClientText(user.compactDisplayTitle))
        case "scam": return .scam(title: L.peerInfo.scam, text: L.peerInfo.scamWarning)
        case "fake": return .scam(title: L.peerInfo.fake, text: L.peerInfo.fakeWarning)
        case "phone":
            guard let number = user.phone else { return nil }
            return .phoneNumber(index: 0, value: PhoneNumberWithLabel(label: number.hasPrefix("888") ? L.peerInfo.anonymousPhone : L.peerInfo.phone, number: number), canCopy: true)
        case "hiddenPhone": return .phoneNumber(index: 0, value: PhoneNumberWithLabel(label: L.peerInfo.phone, number: L.newContact.phoneHidden), canCopy: false)
        case "username": return .userName(value: usernames)
        case "birthday":
            return cached?.birthday.map {
                let presentation = PeerInfoRowPolicy.birthday($0)
                return .birthday(text: presentation.text, presentation.gift)
            }
        case "agentAbout":
            let text = cached?.about.flatMap { $0.isEmpty ? nil : $0 } ?? L.userInfo.entriesChatbotSetup
            return .about(text: text, launchApp: false, agentSetup: page["setup"]?.isTruthy == true)
        case "agentSetup":
            guard case let .record(row)? = page["setup"] else { return nil }
            return .agent(index: 0, row: row)
        case "about": return .about(text: cached?.about ?? "", launchApp: bot?.flags.contains(.hasWebApp) == true)
        case "bio": return cached?.about.map { .bio(text: $0, PeerEquatable(peer)) }
        case "launch": return .aboutInfo(text: L.botInfo.launchInfo)
        case "privacy": return .aboutInfo(text: L.botInfo.launchInfoUser(cached?.botInfo?.privacyPolicyUrl ?? L.botInfo.launchInfoPrivacyUrl))
        case "notes": return cached?.note.map { .notes(index: 0, value: $0) }
        case "manager": return manager.map { .botManager(peer: EnginePeer($0)) }
        case "inviter", "owner":
            let id = key == "owner" ? settings?.botOwnerId : settings?.botInviterId
            return .botInviteAttribution(isOwner: key == "owner", peer: id.flatMap { view.peers[$0] }.map(EnginePeer.init))
        case "hours": return cached?.businessHours.map { .businessHours(peer: .init(peer), businessHours: $0, revealed: state.businessHoursRevealed, displayMyZone: state.businessHoursDisplayMyTimezone) }
        case "location": return cached?.businessLocation.map { .businessLocation(peer: .init(peer), businessLocation: $0) }
        case "addContact": return .addContact
        case "encryption": return .encryptionKey(fingerprint: state.secretKey)
        case "reportReaction": return reaction.map { .reportReaction(value: $0) }
        case "block": return .block(peer: PeerEquatable(peer), blocked: cached?.isBlocked == true, isBot: peer.isBot)
        case "verified": return cached?.verification.map { .verifiedInfo(value: $0) }
        case "invite": return .botInvite
        case "affiliate": return .botAffiliate(text: cached?.starRefProgram.map(affiliateDescription) ?? L.affiliateProgram.off, starRefProgram: cached?.starRefProgram)
        case "group": return .botAddToGroup
        case "groupInfo": return .botAddToGroupInfo
        case "botUsername": return .botEditUsername
        case "verify": return cached?.botInfo?.verifierSettings.map { .verifyAccounts(verification: $0) }
        case "intro", "commands", "settings": return .editBot
        case "botInfo": return .editorFooter(.botFooter)
        case "suggestBirthday": return .suggestBirthday
        case "suggestPhoto": return .setPhoto(.suggest)
        case "setPhoto": return .setPhoto(.set)
        case "resetPhoto": return cached?.photo.map { .resetPhoto($0, user) }
        case "photoInfo": return .editorFooter(.photoFooter)
        case "shareContact": return .shareContact
        case "editContact": return .editContact
        case "delete": return .deleteContact
        case "linkedCommunity": return community.map { .botLinkedCommunity(peer: PeerEquatable($0)) }
        case "removeCommunity": return user.linkedCommunityId.map { .botRemoveFromCommunity(communityId: $0) }
        case "addCommunity": return .botAddToCommunity
        case "communityInfo": return .botAddToCommunityInfo
        case "stars":
            let amount = stars?.currentBalance.amount.value ?? 0
            return .botStarsBalance(text: amount == 0 ? "" : L.peerInfo.botEditStarsCount(Int(amount)).replacingOccurrences(of: "\(amount)", with: amount.formattedWithSeparator))
        case "ton": return .botTonBalance(text: formatCurrencyAmount(ton?.currentBalance.amount.value ?? 0, currency: TON).prettyCurrencyNumberUsd)
        case "permissions": return .botPermissionsHeader(text: L.peerInfo.botPermissionsHeader)
        case "emoji": return .botPermissionsStatus(value: true)
        case "geo": return webAppLocationAllowed.map { .botPermissionsGeo(value: $0) }
        case "peerId": return .peerId(value: "\(user.id.id._internalGetInt64Value())")
        default: assertionFailure("Unknown profile row \(key)"); return nil
        }
    }
}

func affiliateDescription(_ program: TelegramStarRefProgram) -> String {
    let duration = program.durationMonths.map { months in
        months < 12 ? L.timer.months(Int(months)) : L.timer.years(Int(months / 12))
    } ?? L.affiliateProgram.durationLifetime
    return "\(program.commissionPermille.decemial.string)%, \(duration)"
}

func canInviteBotAsAdmin(_ peer: Peer) -> Bool? {
    if let channel = peer as? TelegramChannel {
        return channel.groupAccess.isCreator || channel.adminRights?.rights.contains(.canAddAdmins) == true
    }
    if let group = peer as? TelegramGroup {
        if case .creator = group.role { return true }
        return false
    }
    return nil
}
