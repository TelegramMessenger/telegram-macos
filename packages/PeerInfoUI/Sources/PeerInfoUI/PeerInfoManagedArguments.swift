import InputDataUI
import LoomApp
import SwiftSignalKit
import TelegramContext
import TelegramCore

struct PeerInfoManagedEditingState: Equatable {
    var editingName: String? = nil
    var editingDescriptionText = ""
    var signatureFlags: TelegramChannelBroadcastFlags?
    var autoTranslate: Bool?
    var welcomeText: String?
    var texts: LoomRecord { ["title": editingName.map(Value.string) ?? .null, "about": .string(editingDescriptionText)] }
}

struct PeerInfoManagedState: PeerInfoPhotoState {
    var editingState: PeerInfoManagedEditingState?
    var savingData = false
    var updatingPhotoState: PeerInfoUpdatingPhotoState?
}

extension PeerInfoArguments {
    func openChat(_ peerId: EnginePeer.Id, native: [String: Any] = [:]) {
        (LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64()))], native: native) as? LoomScreenController).map(pushViewController)
    }
}

class PeerInfoManagedArguments<Context: AccountContextProtocol>: PeerInfoArguments<Context> {
    private let welcome = MetaDisposable()
    let visibilitySetupDisposable = MetaDisposable()
    deinit { [welcome, visibilitySetupDisposable].forEach { $0.dispose() } }

    var isBroadcastInfo: Bool { false }

    private(set) lazy var linksManager: (raw: AnyObject?, effectiveCount: Signal<Int32, NoError>) = {
        let created = AppActions.perform(.peerInfoMakeInviteLinksManager, context, peerId) ?? nil
        return (created?.raw, created?.effectiveCount ?? .single(0))
    }()

    private(set) lazy var requestManager: PeerInvitationImportersContext = {
        let manager = context.engine.peers.peerInvitationImporters(peerId: peerId, subject: .requests(query: nil))
        manager.loadMore()
        return manager
    }()

    func removeFromCommunity(_ communityId: EnginePeer.Id) {
        let context = self.context, peerId = self.peerId, notice = self.notice
        LoomAppUI.ask(isBroadcastInfo ? L.peerInfo.removeChannelConfirm : L.groupInfo.removeGroupFromCommunityConfirm, title: isBroadcastInfo ? L.peerInfo.removeChannelCommunity : L.groupInfo.removeGroupFromCommunity, ok: L.groupInfo.remove, for: context.window) { answer in
            guard answer.ok else { return }
            _ = (context.engine.peers.toggleCommunityPeerLink(communityId: communityId, peerId: peerId, action: .unlink) |> deliverOnMainQueue).start(error: { _ in
                notice("somethingWentWrong", [])
            }, completed: {
                context.account.viewTracker.forceUpdateCachedPeerData(peerId: peerId)
                context.account.viewTracker.forceUpdateCachedPeerData(peerId: communityId)
            })
        }
    }

    func openInviteLinks() {
        manageStep?(.openInviteLinks)
        showInviteLinks()
    }

    func showInviteLinks() {
        var native: [String: Any] = ["peerId": peerId, "isChannel": isBroadcastInfo]
        native["manager"] = linksManager.raw
        pushLoomScreen("invite.links", native: native)
    }

    func openReactions(_ allowed: PeerAllowedReactions?, available: AvailableReactions?, maximum: Int32?, paid: Bool?) {}

    func shareAddress(_ link: String) { showShareLink(link) }

    override func perform(_ key: String, _ role: LoomRecord) {
        switch key {
        case "inviteLinks": openInviteLinks()
        case "requests": openRequests()
        case "welcomeMessages": openWelcomeMessages()
        case "administrators": admins()
        case "members": members()
        case "blocked": blocked()
        case "recentActions": eventLog()
        case "discussion", "linkedChannel": setupDiscussion()
        case "addToCommunity": pushLoomScreen("community.intro", state: ["peerId": .int(Int(peerId.toInt64()))])
        case "balance": openStats(canSeeTon: role["ton"] == .bool(true), canSeeStars: role["stars"] == .bool(true))
        case "leave", "leaveChannel": delete()
        default: super.perform(key, role)
        }
    }

    func report() {
        guard let peer else { return }
        AppActions.perform(.featureReportContent, context, (.peer(peerId), L.report.complicatedPeerTitle(peer.displayTitle)))
    }

    func openRequests() {
        pushLoomScreen("invitelinks.joinrequests", native: ["peerId": peerId, "manager": requestManager as Any], onResult: { [weak self] in if $0 == "inviteLinks" { self?.openInviteLinks() } })
    }

    func admins() {
        manageStep?(.openAdmins)
        pushLoomScreen("channel.admins", state: ["peerId": .int(Int(peerId.toInt64()))])
    }

    func members() {
        manageStep?(.openMembers)
        pushLoomScreen("peer.members", native: ["peerId": peerId])
    }

    func updateState(refreshRows: Bool = true, _ update: (inout PeerInfoManagedState) -> Void) { mutateInfoState(refreshRows: refreshRows, update) }

    override func hasEdits(mainPeer: EngineRawPeer?, cachedData: EngineCachedPeerData?) -> Bool {
        peerInfoManagedChanges((state as? PeerInfoManagedState)?.editingState, opened: opened, peer: mainPeer, cachedData: cachedData, includesBasicGroups: !isBroadcastInfo).changed
    }

    override func dismissEdition() {
        welcome.set(nil)
        updateState { ($0.savingData, $0.editingState) = (false, nil) }
    }

    func updateEditingName(_ name: String, refreshRows: Bool = true) {
        guard !isLoomEditSaving else { return }
        manageStep?(.changeTitle)
        updateDraft(refreshRows: refreshRows) { $0.editingName = name }
    }

    func updateEditingDescriptionText(_ text: String, refreshRows: Bool = true) {
        guard !isLoomEditSaving else { return }
        manageStep?(.changeDescription)
        updateDraft(refreshRows: refreshRows) { $0.editingDescriptionText = text }
    }

    func updateDraft(refreshRows: Bool = true, _ update: (inout PeerInfoManagedEditingState) -> Void) {
        updateState(refreshRows: refreshRows) { state in
            if state.editingState != nil { update(&state.editingState!) }
        }
    }

    override func updateEditable(_ editable: Bool, mainPeer: EngineRawPeer?, cachedData: EngineCachedPeerData?, controller: PeerInfoSession<Context>) -> Bool {
        if editable {
            guard let peer = mainPeer else { return true }
            let channel = isBroadcastInfo || peer.isSupergroup ? cachedData as? CachedChannelData : nil
            let group = isBroadcastInfo ? nil : cachedData as? CachedGroupData
            guard channel != nil || group != nil else { return false }
            let draft = PeerInfoManagedEditingState(editingName: peer.displayTitle, editingDescriptionText: channel?.about ?? group?.about ?? "")
            opened = draft.texts
            updateState { ($0.savingData, $0.editingState) = (false, draft) }
            if LoomSkinHost.token("profileFieldLayout", screen: "peerinfo.root") == 1,
               (peer as? TelegramChannel)?.hasPermission(.manageWelcomeMessages) ?? (peer as? TelegramGroup)?.hasPermission(.manageWelcomeMessages) ?? false {
                let history = context.account.viewTracker.welcomeMessagesViewForLocation(peerId: peerId) |> map { $0.0.entries.first?.message.text }
                let refresh = Signal<Void, NoError>.single(()) |> then(context.engine.messages.refreshWelcomeMessages(peerId: peerId))
                welcome.set((combineLatest(history, refresh) |> map { $0.0 } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] text in
                    self?.updateDraft { $0.welcomeText = text }
                }))
            }
            return true
        }
        let draft = (state as? PeerInfoManagedState)?.editingState
        let changes = peerInfoManagedChanges(draft, opened: opened, peer: mainPeer, cachedData: cachedData, includesBasicGroups: !isBroadcastInfo)
        guard !changes.invalid else { return refuseEdit(.title) }
        guard changes.changed else { dismissEdition(); return true }
        let engine = context.engine.peers
        var requests: [Signal<Never, UpdateError>] = []
        if let title = changes.title { requests.append(engine.updatePeerTitle(peerId: peerId, title: title) |> mapError { _ in .generic } |> ignoreValues) }
        if let about = changes.description { requests.append(engine.updatePeerDescription(peerId: peerId, description: about.isEmpty ? nil : about) |> mapError { _ in .generic } |> ignoreValues) }
        if let flags = draft?.signatureFlags {
            requests.append(context.engine.setSignatures(flags.contains(.messagesShouldHaveSignatures), profiles: flags.contains(.messagesShouldHaveProfiles), in: peerId) |> castError(UpdateError.self) |> mapToSignal { $0 ? .complete() : .fail(.generic) })
        }
        if let enabled = draft?.autoTranslate { requests.append(autoTranslation(enabled)) }
        updateState { $0.savingData = true }
        submitEdits(requests, of: draft?.texts ?? [:], controller: controller) { [weak self] in self?.updateState { $0.savingData = false } }
        return true
    }

    func autoTranslation(_ enabled: Bool) -> Signal<Never, UpdateError> {
        context.engine.confirmed(context.engine.peers.toggleAutoTranslation(peerId: peerId, enabled: enabled), in: peerId) { peer, _ in
            (peer as? TelegramChannel)?.flags.contains(.autoTranslateEnabled) == enabled
        } |> castError(UpdateError.self) |> mapToSignal { $0 ? .complete() : .fail(.generic) }
    }
}

func peerInfoManagedChanges(_ draft: PeerInfoManagedEditingState?, opened: LoomRecord = [:], peer: EngineRawPeer?, cachedData: EngineCachedPeerData?, includesBasicGroups: Bool) -> (title: String?, description: String?, invalid: Bool, changed: Bool) {
    guard let draft, let peer, peer is TelegramChannel || (includesBasicGroups && peer is TelegramGroup) else { return (nil, nil, false, false) }
    let currentDescription = (cachedData as? CachedChannelData)?.about ?? (cachedData as? CachedGroupData)?.about
    let changes = PeerInfoStructure.record("managedChanges", [
        "title": draft.editingName.map(Value.string) ?? .null,
        "description": .string(draft.editingDescriptionText),
        "originalTitle": .string(peer.displayTitle), "opened": .record(opened),
        "originalDescription": currentDescription.map(Value.string) ?? .null,
        "cached": .bool(cachedData is CachedChannelData || cachedData is CachedGroupData),
    ])
    return (changes["title"]?.asString, changes["description"]?.asString, changes["invalid"] != .bool(false), changes["changed"] == .bool(true) || draft.signatureFlags != nil || draft.autoTranslate != nil)
}
