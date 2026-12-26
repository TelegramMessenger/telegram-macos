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
import InputDataUI; import FeatureNavigation; import TelegramHelpers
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

    func performAgent(_ id: String, connection: String?) {
        if let connection { return selectAgentConnection(connection) }
        switch id {
        case "model", "effort": openAgentPicker(id)
        case "add": addAgentProvider()
        case "retry": reloadAgentConnections()
        default: break
        }
    }

    override func perform(_ key: String, _ role: LoomRecord) {
        switch key {
        case "botUsername": openEditBotUsername()
        case "intro", "commands", "settings": editBot(role["command"]?.asString)
        case "stars": openStarsBalance()
        case "ton": openTonBalance()
        case "emoji": togglePermissionsStatus()
        case "geo": togglePermissionsGeo()
        case "invite": (peer as? TelegramUser).map { LoomPeerPicker.presentBotInvite(context: context, window: context.window, bot: $0) }
        case "group": botAddToGroup()
        case "addCommunity": addBotToCommunity()
        case "addContact": addContact()
        case "encryption": encryptionKey()
        case "suggestBirthday": suggestBirthday()
        case "suggestPhoto": updateContactPhoto(nil, event: nil, type: .suggest)
        case "setPhoto": updateContactPhoto(nil, event: nil, type: .set)
        case "shareContact": shareContact()
        case "editContact": editContact()
        case "delete": deleteContact()
        default: super.perform(key, role)
        }
    }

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
            let botFather = peerInfoWork(resolveUsername(username: "botfather", context: context), work: PeerInfoWork.current, window: context.window)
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
    func togglePermissionsGeo() {
        _ = updateWebAppPermissionsStateInteractively(postbox: context.account.postbox, peerId: peerId) { current in
            WebAppPermissionsState(location: .init(isRequested: true, isAllowed: !(current?.location?.isAllowed ?? false)), emojiStatus: current?.emojiStatus)
        }.start()
    }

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
        let call = peer |> deliverOnMainQueue |> mapToSignal { id in Signal<Never, NoError> { _ in ChatNavigationHooks.startPhoneCall(context, id, isVideo) } }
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
                    PeerInfoUIHooks.addBotAsMember(context, values.dest, values.source, { [weak self] peerId in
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
            openChatSearch(controller)
        }
    }

    func showBotInfo() { updateState { $0.showsBotInfo = true } }

    func showBotWidget() {
        confirmLockdownCategory(for: context.window, category: .miniApps, scope: .extended, title: L.lockdown.widgetRowItemLoadWidgetTitle, information: L.lockdown.confirmLoadWidgetBotInfo, action: L.lockdown.widgetRowItemLoadWidget, blockedInformation: L.lockdown.blockedWidgets) { [weak self] confirmed in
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
                    context.showPremium()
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

    init(_ initialSize: NSSize, stableId: AnyHashable, text: String, viewType: PeerInfoViewType) {
        self.text = text
        super.init(initialSize, stableId: stableId, viewType: viewType)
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
        case input, action, footer, caption, warning, unofficialWarning, section
        case personalChannel(item: UserInfoPersonalChannel)
        case agent(index: Int, row: LoomRecord)
        case about(text: String, launchApp: Bool, agentSetup: Bool = false)
        case botPeer(EnginePeer?)
        case botAffiliate(TelegramStarRefProgram?)
        case verifyAccounts(verification: BotVerifierSettings)
        case bio(text: String, PeerEquatable)
        case birthday(text: String, Bool)
        case phoneNumber(String, canCopy: Bool)
        case notes(CachedUserData.Note)
        case peerId(value: String)
        case userName(value: [UserInfoAddress])
        case verifiedInfo(value: PeerVerification)
        case businessLocation(peer: EnginePeer, businessLocation: TelegramBusinessLocation)
        case businessHours(peer: EnginePeer, businessHours: TelegramBusinessHours, revealed: Bool, displayMyZone: Bool)
        case reportReaction(value: MessageId)
        case botProfileWidget(widget: BotProfileWidget)
        case botLinkedCommunity(peer: PeerEquatable)
        case botRemoveFromCommunity(communityId: PeerId)
        case resetPhoto(TelegramMediaImage, TelegramUser)
        case block(peer: PeerEquatable, blocked: Bool, isBot: Bool)
        case encryptionKey(fingerprint: SecretChatKeyFingerprint?)
        case media(PeerInfoEntryMedia)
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
        let link = inAppLink.peerInfo(link: "", peerId: peerId, action: nil, openChat: false, postId: nil, callback: { peerId, _, _, _ in arguments.peerInfo(peerId) })
        var span = LoomCoreTextBackend.Label.Span(title, font: .normal(.text), color: (link == nil ? theme.colors.accent : presentation.colors.link).cgColor)
        span.linkValue = link
        return span
    }

    func item<C: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<C>, contactEditTheme: PeerInfoRowTheme?) -> HostedRowItem {
        let sid = stableId.hashValue, role = placement.role
        let copyTitle = role["copy"]?.asString ?? ""
        let arguments = arguments as! UserInfoArguments<Context>
        switch content {
        case let .info(peerView, editable, updatingPhotoState, stories, savedMusic, isAgent, mutedByDefault):
            return PeerInfoProfileHeader(initialSize, stableId:stableId.hashValue, context: arguments.context, arguments: arguments, peerView: peerView.view, threadData: nil, threadId: nil, stories: stories, viewType: viewType, editing: editable, updatingPhotoState: updatingPhotoState, updatePhoto: { image, event in
                arguments.updateContactPhoto(image, event: event, type: .set)
            }, giftsContext: arguments.getStarGiftsContext?(), savedMusic: savedMusic, profileSavedMusic: arguments.getSavedMusicContext?(), isAgent: isAgent, mutedByDefault: mutedByDefault)
        case let .personalChannel(item):
            return PersonalChannelRowItem(initialSize, stableId: stableId.hashValue, context: arguments.context, item: item, viewType: viewType, action: {
                arguments.openPersonalChannel(item)
            })
        case let .personalChannel(item):
            return PersonalChannelRowItem(initialSize, stableId: sid, context: arguments.context, item: item, viewType: viewType, action: { arguments.openPersonalChannel(item) })
        case .input:
            return PeerInfoLoomEditEntry.fieldItem(initialSize, stableId: sid, field: editField, arguments: arguments, editTheme: contactEditTheme)
        case .action: return actionItem(initialSize, arguments, palette: contactEditTheme)
        case .footer:
            let link: ((String) -> Void)? = switch placement.key {
            case "botInfo": { _ in arguments.openBotfather() }
            case "notesInfo": { _ in }
            default: nil
            }
            return footerItem(initialSize, color: contactEditTheme?.grayTextColor ?? theme.colors.listGrayText, link: link)
        case .caption:
            if let text = role["markdown"]?.asString {
                return PeerInfoSectionTextItem.make(initialSize, stableId: sid, text: .markdown(text, linkHandler: { LinkHooks.openExternalLink($0, false) }), viewType: viewType)
            }
            return viewType == .textTopItem ? PeerInfoSectionTextItem.make(initialSize, stableId: sid, text: .plain(editorTitle), viewType: viewType)
                : PeerInfoSectionTextItem.make(initialSize, stableId: sid, text: editorTitle, viewType: viewType)
        case .warning: return warningItem(initialSize, arguments)
        case .unofficialWarning: return UnofficialWarningItem(initialSize, stableId: sid, text: role["text"]?.asString ?? "", viewType: viewType)
        case let .botAffiliate(program): return actionItem(initialSize, arguments, action: { arguments.openAffiliate(starRefProgram: program) })
        case let .verifyAccounts(verification): return actionItem(initialSize, arguments, action: { arguments.openVerifyAccounts(verification) })
        case let .agent(_, row):
            let id = row["id"]?.asString ?? "", connection = row["connection"]?.asString
            if id == "info" { return PeerInfoSectionTextItem.make(initialSize, stableId: sid, text: .plain(row["title"]?.asString ?? ""), viewType: .textBottomItem) }
            return actionItem(initialSize, arguments, role: row, palette: .init(cardLayout: PeerInfoCardAppearance.cardLayout), menuItems: connection.map { connection in
                { [ContextMenuItem(L.modal.delete, handler: { arguments.removeAgentConnection(connection) }, destructive: true, itemImage: MenuAnimation.menu_delete.rawValue)] }
            }, action: { arguments.performAgent(id, connection: connection) })
        case let .about(text, launchApp, agentSetup):
            let launch = agentSetup ? arguments.addAgentProvider : launchApp || text.isEmpty ? arguments.openApp : nil
            let launchTitle = agentSetup ? role["launch"]?.asString : nil
            if text.isEmpty {
                return TextAndLabelItem(initialSize, stableId: sid, label: "", copyMenuText: "", text: "", context: arguments.context, viewType: viewType, profileStyle: true, canCopy: false, launchApp: launch, launchAppTitle: launchTitle)
            }
            return aboutItem(initialSize, arguments, text: text, launchApp: launch, launchAppTitle: launchTitle)
        case let .bio(text, peer): return aboutItem(initialSize, arguments, text: text, searchesHere: false, onlyInApp: !peer.peer.isPremium)
        case let .botPeer(peer):
            func plain(_ text: String?) -> LoomCoreTextBackend.Label.Span { .init(text ?? "", font: .normal(.text), color: theme.colors.grayText.cgColor) }
            let link = peer.map { peer in
                let title = peer._asPeer().displayTitle
                return Self.peerLinkSpan(placement.key == "manager" ? "@\(peer.addressName ?? title)" : title, peerId: peer.id, arguments: arguments)
            }
            return PeerInfoSectionTextItem.make(initialSize, stableId: sid, text: .spans([plain(editorTitle), link ?? plain(role["missing"]?.asString)]), viewType: viewType)
        case let .verifiedInfo(value):
            let prefix = "\(clown) "
            let prefixLength = prefix.utf16.count
            var descriptionEntities = value.descriptionEntities
            for entity in linkEntities(in: value.description) {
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

            return PeerInfoSectionTextItem.make(initialSize, stableId: sid, text: .text(caption), viewType: viewType)
        case let .birthday(text, canBirth):
            return TextAndLabelItem(initialSize, stableId: sid, label: editorTitle, copyMenuText: copyTitle, text: text, context: arguments.context, viewType: viewType, profileStyle: true, gift: canBirth ? arguments.giftBirthday : nil, usesBirthdayTextSystem: true)
        case let .phoneNumber(number, canCopy):
            let plan = PeerInfoRowPolicy.record("phone", ["number": .string(number), "copy": .bool(canCopy)])
            var items: [ContextMenuItem] = []
            if let disclaimer = plan["disclaimer"]?.asString {
                if plan["disclaimerSeparator"] == .bool(true) {
                    items.append(ContextMenuItem.separator())
                }
                items.append(ContextMenuItem(disclaimer, handler: {
                    LinkHooks.openExternalLink("https://fragment.com", false)
                }, itemImage: MenuAnimation.menu_show_info.rawValue, removeTail: false, overrideWidth: 200))
            }
            return TextAndLabelItem(initialSize, stableId: sid, label: editorTitle, copyMenuText: copyTitle, text: formatPhoneNumber(context: arguments.context, number: number), context: arguments.context, viewType: viewType, profileStyle: true, canCopy: canCopy, _copyToClipboard: {
                if plan["fragment"] == .bool(true) {
                    arguments.openFragment(.phoneNumber(number))
                } else if let number = plan["copy"]?.asString {
                    arguments.copy(number)
                }
            }, contextItems: items)
        case let .notes(value):
            return TextAndLabelItem(initialSize, stableId: sid, label: editorTitle, copyMenuText: copyTitle, text: value.text, context: arguments.context, viewType: viewType, profileStyle: true,
                                    openInfo: { peerId, toChat, postId, _ in arguments.openPeer(peerId, toChat: toChat, postId: postId) }, description: role["text"]?.asString, entities: value.entities)
        case let .userName(value): return PeerInfoProfileTextRow.username(initialSize, stableId: sid, addresses: value, viewType: viewType, arguments: arguments)
        case let .peerId(value): return PeerInfoProfileTextRow.peerId(initialSize, stableId: sid, value: value, viewType: viewType, arguments: arguments)
        case let .businessLocation(peer, location):
            if location.coordinates == nil {
                return TextAndLabelItem(initialSize, stableId: sid, label: editorTitle, copyMenuText: copyTitle, text: location.address, context: arguments.context, viewType: viewType, profileStyle: true)
            }
            return PeerInfoLocationRowItem(initialSize, stableId: sid, context: arguments.context, location: location, viewType: viewType, open: { arguments.openLocation(peer._asPeer(), location) })
        case let .businessHours(_, businessHours, revealed, displayMyZone):
            return PeerInfoHoursRowItem(initialSize, stableId: sid, revealed: revealed, businessHours: businessHours, displayLocalTimezone: displayMyZone, viewType: viewType, open: { arguments.openHours() }, toggleDisplayZoneTime: arguments.toggleDisplayZoneTime)
        case let .reportReaction(value): return actionItem(initialSize, arguments, action: { arguments.reportReaction(value) })
        case let .botProfileWidget(widget):
            guard let peer = arguments.peer as? TelegramUser,
                  let row = PeerInfoUIHooks.makeBotProfileWidgetRow(initialSize, sid, arguments.context, peer, widget, { peerId, toChat, postId, action in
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
                return PeerInfoRowItem(initialSize, height: 0, stableId: sid, viewType: .separator)
            }
            return row
        case let .botLinkedCommunity(peer):
            return actionItem(initialSize, arguments, role: ["title": .string(peer.peer.displayTitle), "plain": .bool(true)], avatarPeer: peer.peer, action: { arguments.openCommunity(peer.id) })
        case let .botRemoveFromCommunity(communityId): return actionItem(initialSize, arguments, action: { arguments.removeBotFromCommunity(communityId) })
        case .encryptionKey: return actionItem(initialSize, arguments)
        case let .resetPhoto(image, user):
            return actionItem(initialSize, arguments, avatarPeer: user.withUpdatedPhoto(image.representations), palette: contactEditTheme, action: arguments.resetPhoto)
        case let .block(peer, isBlocked, isBot): return actionItem(initialSize, arguments, action: { arguments.updateBlocked(peer: peer.peer, !isBlocked, isBot) })
        case let .media(media): return mediaItem(initialSize, arguments, media)
        case .section:
            return PeerInfoRowItem(initialSize, height: PeerInfoView<Context>.profileSectionSpacing, stableId: sid, viewType: .separator)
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
        "invite": .bool(user.map { canInviteUsersToBot($0) } == true), "program": .bool(cached?.starRefProgram != nil), "commission": cached?.starRefProgram.map { .int(Int($0.commissionPermille)) } ?? .null,
        "programMonths": cached?.starRefProgram?.durationMonths.map { .int(Int($0)) } ?? .null, "privacyUrl": cached?.botInfo?.privacyPolicyUrl.map(Value.string) ?? .null,
        "connectAllowed": .bool(config.getBoolValue("starref_connect_allowed", orElse: false)),
        "programAllowed": .bool(config.getBoolValue("starref_program_allowed", orElse: false)),
        "verifier": .bool(peer?.isBot == true && cached?.botInfo?.verifierSettings != nil), "paid": .bool(peer?.sendPaidMessageStars != nil),
        "personalPhoto": .bool(user?.photo.contains(where: \.isPersonal) == true), "photo": .bool(cached?.photo != nil),
        "community": .bool(user?.linkedCommunityId != nil), "linked": .bool(community != nil),
        "stars": .bool((stars?.overallRevenue.amount.value ?? 0) > 0), "ton": .bool((ton?.overallRevenue.amount.value ?? 0) > 0),
        "starsBalance": .int(Int(stars?.currentBalance.amount.value ?? 0)), "tonBalance": ton.map { .string(formatCurrencyAmount($0.currentBalance.amount.value, currency: TON).prettyCurrencyNumberUsd) } ?? .null,
        "emoji": .bool(cached?.flags.contains(.botCanManageEmojiStatus) == true), "geo": webAppLocationAllowed.map(Value.bool) ?? .null,
        "mediaList": .bool(LoomSkinHost.token("profileMediaList", screen: "peerinfo.root") == 1), "showId": .bool(FastSettings.canViewPeerId)
    ], environment: LoomStrings.shared)

    let agentRows = page["agentRows"]?.asList ?? []
    return Entry.entries(page, noteEntities: draft?.editingNotes?.entities ?? []) { key, role in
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
        case "notesInfo": return .footer
        default: break
        }
        guard let peer, let user else { return nil }
        switch key {
        case "warning": return .unofficialWarning
        case "scam", "fake": return .warning
        case "phone": return user.phone.map { .phoneNumber($0, canCopy: true) }
        case "hiddenPhone": return .phoneNumber(role["text"]?.asString ?? "", canCopy: false)
        case "username": return .userName(value: usernames)
        case "birthday":
            return cached?.birthday.map {
                let presentation = PeerInfoRowPolicy.birthday($0)
                return .birthday(text: presentation.text, presentation.gift)
            }
        case "agentAbout": return .about(text: role["text"]?.asString ?? "", launchApp: false, agentSetup: page["setup"]?.isTruthy == true)
        case "agentSetup":
            guard case let .record(row)? = page["setup"] else { return nil }
            return .agent(index: 0, row: row)
        case "about": return .about(text: cached?.about ?? "", launchApp: bot?.flags.contains(.hasWebApp) == true)
        case "bio": return cached?.about.map { .bio(text: $0, PeerEquatable(peer)) }
        case "launch", "privacy", "groupInfo", "communityInfo", "permissions": return .caption
        case "notes": return cached?.note.map { .notes($0) }
        case "manager": return manager.map { .botPeer(EnginePeer($0)) }
        case "inviter", "owner":
            return .botPeer((key == "owner" ? settings?.botOwnerId : settings?.botInviterId).flatMap { view.peers[$0] }.map(EnginePeer.init))
        case "hours": return cached?.businessHours.map { .businessHours(peer: .init(peer), businessHours: $0, revealed: state.businessHoursRevealed, displayMyZone: state.businessHoursDisplayMyTimezone) }
        case "location": return cached?.businessLocation.map { .businessLocation(peer: .init(peer), businessLocation: $0) }
        case "encryption": return .encryptionKey(fingerprint: state.secretKey)
        case "reportReaction": return reaction.map { .reportReaction(value: $0) }
        case "block": return .block(peer: PeerEquatable(peer), blocked: cached?.isBlocked == true, isBot: peer.isBot)
        case "verified": return cached?.verification.map { .verifiedInfo(value: $0) }
        case "affiliate": return .botAffiliate(cached?.starRefProgram)
        case "verify": return cached?.botInfo?.verifierSettings.map { .verifyAccounts(verification: $0) }
        case "botInfo", "photoInfo": return .footer
        case "resetPhoto": return cached?.photo.map { .resetPhoto($0, user) }
        case "linkedCommunity": return community.map { .botLinkedCommunity(peer: PeerEquatable($0)) }
        case "removeCommunity": return user.linkedCommunityId.map { .botRemoveFromCommunity(communityId: $0) }
        case "peerId": return .peerId(value: "\(user.id.id._internalGetInt64Value())")
        default: return .action
        }
    }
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
