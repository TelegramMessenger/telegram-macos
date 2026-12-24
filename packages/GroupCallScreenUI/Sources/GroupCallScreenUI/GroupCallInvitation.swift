import ChatPermissions
import Foundation
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import LoomUI; import PlatformServices
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

struct GroupCallInvitationPerson {
    let peer: Peer
    var presence: PeerPresence?
}

struct GroupCallInvitationRights: Equatable {
    var hasPeer = false
    var canAddMembers = false
    var canMakeVoiceChat = false
    var hasAddress = false
    var isSupergroup = false
    var unmutedForAll = false
    var managesLinks = false

    init() {}

    init(peer: Peer?, unmutedForAll: Bool, managesLinks: Bool) {
        hasPeer = peer != nil
        canAddMembers = peer?.groupAccess.canAddMembers == true
        canMakeVoiceChat = peer?.groupAccess.canMakeVoiceChat == true
        hasAddress = peer?.addressName != nil
        isSupergroup = peer?.isSupergroup == true
        self.unmutedForAll = unmutedForAll
        self.managesLinks = managesLinks
    }

    private var hasSpeakerLink: Bool { canMakeVoiceChat && !(isSupergroup && unmutedForAll) }

    func linkCount(_ kind: GroupCallInvitationFacts.Kind) -> Int {
        switch kind {
        case .add: return hasPeer && (canMakeVoiceChat || canAddMembers) ? (hasSpeakerLink ? 2 : 1) : 0
        case .invite: return managesLinks ? (hasAddress && hasSpeakerLink ? 2 : 1) : 0
        }
    }
}

struct GroupCallInvitationFacts {
    enum Kind {
        case add
        case invite
    }

    var kind: Kind
    var isConference = false
    var request = ""
    var members: [GroupCallInvitationPerson] = []
    var people: [GroupCallInvitationPerson] = []
    var global: [GroupCallInvitationPerson] = []
    var inCall: Set<PeerId> = []
    var invited: Set<PeerId> = []
    var canAddMembers = false
    var rights = GroupCallInvitationRights()
}

private func isUnmutedForAllSignal(_ call: PresentationGroupCall) -> Signal<Bool, NoError> {
    call.state |> take(1) |> map { $0.defaultParticipantMuteState == .unmuted }
}

private func remotePeerSearch(_ engine: TelegramEngine, query: String) -> Signal<[Peer], NoError> {
    engine.contacts.searchRemotePeers(query: query.lowercased()) |> map {
        $0.0.map { $0.peer._asPeer() } + $0.1.map { $0.peer._asPeer() }
    }
}

extension GroupCallInvitationFacts {
    private static let memberGroup = "members"
    private static let peopleGroup = "people"
    private static let globalGroup = "global"

    private func rows(_ people: [GroupCallInvitationPerson]) -> [(peer: Peer, presence: PeerPresence?, flags: [String: Bool])] {
        people.map { ($0.peer, $0.presence, ["bot": $0.peer.isBot, "user": $0.peer.isUser, "canSend": $0.peer.canSendMessage(), "inCall": inCall.contains($0.peer.id), "invited": invited.contains($0.peer.id)]) }
    }

    func pickerFacts() -> (request: String, groups: [String: [(peer: Peer, presence: PeerPresence?, flags: [String: Bool])]], fields: [String: Value], icons: [String: LoomPixelImage]) {
        (request: request, groups: [Self.memberGroup: rows(members), Self.peopleGroup: rows(people), Self.globalGroup: rows(global)],
         fields: ["kind": .string(kind == .add ? "add" : "invite"), "isConference": .bool(isConference), "canAddMembers": .bool(canAddMembers),
                  "hasPeer": .bool(rights.hasPeer), "mayAdd": .bool(rights.canAddMembers), "canMakeVoiceChat": .bool(rights.canMakeVoiceChat),
                  "hasAddress": .bool(rights.hasAddress), "isSupergroup": .bool(rights.isSupergroup), "unmutedForAll": .bool(rights.unmutedForAll),
                  "managesLinks": .bool(rights.managesLinks), "linkColor": .string(LoomColorHex.clampedSRGB(theme.colors.accent, omittingOpaqueAlpha: true))],
         icons: ["link": GroupCallTheme.invite_link, "listener": GroupCallTheme.invite_listener, "speaker": GroupCallTheme.invite_speaker])
    }

    func mustJoinChat(_ peerId: PeerId) -> Bool {
        if inCall.contains(peerId) { return false }
        if members.contains(where: { $0.peer.id == peerId && !$0.peer.isBot }) { return false }
        return (canAddMembers && people.contains { $0.peer.id == peerId }) || global.contains { $0.peer.id == peerId && $0.peer.isUser && !$0.peer.isBot }
    }
}

private func people(_ peers: [Peer], presences: [PeerId: PeerPresence] = [:]) -> [GroupCallInvitationPerson] {
    peers.map { GroupCallInvitationPerson(peer: $0, presence: presences[$0.id]) }
}

private func addMembersFacts(_ data: GroupCallUIController.UIData, context: any AccountContextProtocol, request: String, latest: Atomic<GroupCallInvitationFacts?>) -> Signal<GroupCallInvitationFacts, NoError> {
    guard let peerId = data.call.peerId else { return .complete() }
    let peerMemberContextsManager = data.peerMemberContextsManager, account = data.call.account, peer = data.call.peer
    let members = data.call.members |> filter { $0 != nil } |> map { $0! }
    let contacts: Signal<[GroupCallInvitationPerson], NoError> = request.isEmpty
        ? context.engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: true)) |> map { people($0.peers.map { $0._asPeer() }, presences: $0.presences.mapValues { $0._asPresence() }) }
        : context.engine.contacts.searchContacts(query: request) |> map { people($0.0.map { $0._asPeer() }, presences: $0.1.mapValues { $0._asPresence() }) }
    let globalSearch: Signal<[Peer], NoError> = !request.isEmpty && peer?.groupAccess.canAddMembers == true ? remotePeerSearch(data.call.engine, query: request) : .single([])
    let groupMembers: Signal<[GroupCallInvitationPerson], NoError> = Signal { subscriber in
        if peerId.namespace == Namespaces.Peer.CloudChannel {
            return peerMemberContextsManager.recent(peerId: peerId, searchQuery: request.isEmpty ? nil : request) { state in
                if case .ready = state.loadingState {
                    subscriber.putNext(state.list.map { GroupCallInvitationPerson(peer: $0.peer._asPeer(), presence: $0.presences[$0.peer.id]) })
                    subscriber.putCompletion()
                }
            }.0
        }
        return (account.postbox.peerView(id: peerId) |> map { pv in
            ((pv.cachedData as? CachedGroupData)?.participants?.participants ?? []).compactMap { v in
                pv.peers[v.peerId].map { GroupCallInvitationPerson(peer: $0, presence: pv.peerPresences[v.peerId]) }
            }
        }).start(next: subscriber.putNext)
    }
    let call = combineLatest(members, data.call.invitedPeers, getPeerView(peerId: peerId, postbox: account.postbox), isUnmutedForAllSignal(data.call))
    return combineLatest(queue: .mainQueue(), groupMembers, contacts, globalSearch, call) |> map { groupMembers, contacts, global, call in
        var facts = GroupCallInvitationFacts(kind: .add, request: request, members: groupMembers, people: contacts, global: people(global))
        facts.inCall = Set(call.0.participants.compactMap { if case let .peer(id) = $0.id { return id }; return nil })
        facts.invited = Set(call.1.map(\.id))
        facts.canAddMembers = call.2?.groupAccess.canAddMembers == true
        facts.rights = GroupCallInvitationRights(peer: peer, unmutedForAll: call.3, managesLinks: true)
        _ = latest.swap(facts)
        return facts
    }
}

private func inviteMembersFacts(_ data: GroupCallUIController.UIData, isConference: Bool, request: String) -> Signal<GroupCallInvitationFacts, NoError> {
    let account = data.call.account, peer = data.call.peer
    let members = data.call.members |> filter { $0 != nil } |> map { $0! }
    let dialogs: Signal<[Peer], NoError> = request.isEmpty
        ? account.viewTracker.tailChatListView(groupId: .root, count: 100) |> map { value in
            value.0.entries.reversed().compactMap { if case let .MessageEntry(d) = $0 { return d.renderedPeer.chatMainPeer }; return nil }
        }
        : .single([])
    let globalSearch: Signal<[Peer], NoError> = request.isEmpty ? .single([]) : remotePeerSearch(data.call.engine, query: request)
    let managesLinks: Signal<Bool, NoError> = data.call.peerId.map { account.viewTracker.peerView($0) |> map { peerViewMainPeer($0)?.groupAccess.canMakeVoiceChat ?? false } } ?? .single(true)
    let call = combineLatest(members, data.call.invitedPeers, managesLinks, isUnmutedForAllSignal(data.call))
    return combineLatest(dialogs, globalSearch, call, FeatureHiddenChatsHooks.context(for: account).visibility) |> map { dialogs, global, call, visibility in
        var facts = GroupCallInvitationFacts(kind: .invite, isConference: isConference, request: request)
        facts.people = people(dialogs.filter { visibility.isVisible($0.id) })
        facts.global = people(global.filter { visibility.isVisible($0.id) })
        facts.inCall = Set(call.0.participants.compactMap { $0.peer?.id })
        facts.invited = Set(call.1.map(\.id))
        facts.rights = GroupCallInvitationRights(peer: peer, unmutedForAll: call.3, managesLinks: call.2)
        return facts
    }
}

private func currentRights(_ call: PresentationGroupCall) -> Signal<GroupCallInvitationRights, NoError> {
    let peer: Signal<Peer?, NoError> = call.peerId.map { peerId in call.account.postbox.transaction { $0.getPeer(peerId) } } ?? .single(nil)
    return combineLatest(queue: .mainQueue(), peer, isUnmutedForAllSignal(call)) |> take(1) |> map { peer, unmutedForAll in
        GroupCallInvitationRights(peer: peer, unmutedForAll: unmutedForAll, managesLinks: call.peerId == nil || peer?.groupAccess.canMakeVoiceChat == true)
    }
}

func GroupCallAddmembers(_ data: GroupCallUIController.UIData, window: PlatformWindow) -> Signal<([PeerId], Bool), NoError> {
    guard data.call.isConference else { return groupCallAddmembers(data, window: window, conferenceLimit: nil) }
    return (combineLatest(data.call.members, data.call.invitedPeers) |> take(1) |> deliverOnMainQueue) |> mapToSignal { members, invited in
        let limit: Int32 = data.call.accountContext.appConfiguration.getGeneralValue("conference_call_size_limit", orElse: 10)
        let participants: [PeerId] = members?.participants.compactMap { if case let .peer(id) = $0.id { return id }; return nil } ?? []
        let remaining = conferenceInvitationCapacity(limit: Int(limit), participantCount: members?.totalCount ?? 1, participantPeerIds: participants, invitedPeerIds: invited.map(\.id))
        guard remaining > 0 else { GroupCallNotices.show("conferenceFull", for: window); return .complete() }
        return groupCallAddmembers(data, window: window, conferenceLimit: Int32(remaining))
    }
}

private func groupCallAddmembers(_ data: GroupCallUIController.UIData, window: PlatformWindow, conferenceLimit: Int32?) -> Signal<([PeerId], Bool), NoError> {
    let latestAdd = Atomic<GroupCallInvitationFacts?>(value: nil)
    let isAdd = !data.call.isConference && data.call.peer?.isChannel != true
    let purpose = data.call.isConference ? "groupCall.conference" : (data.call.peer?.isChannel == true ? "groupCall.channel" : "groupCall.add")
    let limit: Int32 = data.call.isConference ? (conferenceLimit ?? 1) : (data.call.peer?.isChannel == true ? 100 : 1)
    let call = data.call, kind: GroupCallInvitationFacts.Kind = isAdd ? .add : .invite
    let account = call.account, context = call.accountContext, peerMemberContextsManager = data.peerMemberContextsManager
    let callPeerId = data.call.peerId, isConference = data.call.isConference, peer = data.call.peer, links = data.call.inviteLinks |> take(1)

    func enqueueLink(_ text: String, to peerIds: [PeerId]) {
        let message = EnqueueMessage.message(text: text, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        for peerId in peerIds { _ = enqueueMessages(account: account, peerId: peerId, messages: [message]).start() }
    }

    func copyLink(_ index: Int, for window: PlatformWindow) {
        if let peer, peer.addressName == nil {
            guard let callPeerId else { return }
            _ = pendingToast(permanentExportedInvitation(context: context, peerId: callPeerId), for: window).start(next: { [weak window] link in
                if let window, case let .link(url, _, _, _, _, _, _, _, _, _, _, _, _)? = link {
                    Platform.current.pasteboard.copy(url)
                    GroupCallNotices.show("linkCopied", for: window)
                }
            })
        } else {
            _ = pendingToast(links, for: window).start(next: { [weak window] links in
                guard let links, let window else { return }
                if index == 0 { Platform.current.pasteboard.copy(links.listenerLink) }
                else if let speakerLink = links.speakerLink { Platform.current.pasteboard.copy(speakerLink) }
                GroupCallNotices.show("linkCopied", for: window)
            })
        }
    }

    let confirmation: ([PeerId]) -> Signal<Bool, NoError> = { [weak window, weak data] peerIds in
        if isAdd, let callPeerId {
            guard let peerId = peerIds.first else { return .single(false) }
            guard latestAdd.with({ $0?.mustJoinChat(peerId) == true }) else { return .single(true) }
            return account.postbox.transaction { (user: $0.getPeer(peerId), chat: $0.getPeer(callPeerId)) }
                |> deliverOnMainQueue
                |> mapToSignal { [weak window] values in
                    guard let window, values.chat?.groupAccess.canAddMembers == true else { return .single(false) }
                    let confirmed = Signal<Bool, NoError> { subscriber in
                        var accepted = false
                        GroupCallNotices.show("addToGroup", [.string(values.user?.displayTitle ?? ""), .string(values.chat?.displayTitle ?? "")], for: window, onResult: { accepted = $0.isTruthy }, onClose: {
                            subscriber.putNext(accepted)
                            subscriber.putCompletion()
                        })
                        return EmptyDisposable
                    }
                    return confirmed
                        |> filter { $0 }
                        |> take(1)
                        |> mapToSignal { _ in
                            peerId.namespace == Namespaces.Peer.CloudChannel
                                ? peerMemberContextsManager.addMember(peerId: callPeerId, memberId: peerId) |> map { _ in true }
                                : context.engine.peers.addGroupMember(peerId: callPeerId, memberId: peerId) |> map { true } |> `catch` { _ in .single(false) }
                        }
                        |> deliverOnMainQueue
                }
        }
        if isConference { return .single(true) }
        guard let call = data?.call else { return .single(false) }
        return combineLatest(queue: .mainQueue(), links, isUnmutedForAllSignal(call)) |> mapToSignal { [weak window] links, isUnmutedForAll in
            Signal { [weak window] subscriber in
                guard let links else { subscriber.putNext(false); subscriber.putCompletion(); return EmptyDisposable }
                if let window, let peer {
                    let facts: Value = .record(["canManage": .bool(peer.groupAccess.canMakeVoiceChat), "public": .bool(peer.addressName != nil), "supergroup": .bool(peer.isSupergroup), "unmutedForAll": .bool(isUnmutedForAll)])
                    GroupCallNotices.show("sendLinks", [facts], for: window, onResult: { answer in
                        guard answer != .null else { return }
                        enqueueLink(answer == "speaker" ? (links.speakerLink ?? links.listenerLink) : links.listenerLink, to: peerIds)
                        subscriber.putNext(true)
                        subscriber.putCompletion()
                    })
                } else {
                    enqueueLink(links.listenerLink, to: peerIds)
                    subscriber.putNext(true)
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        }
    }
    let factsProvider: (String) -> Signal<(request: String, groups: [String: [(peer: Peer, presence: PeerPresence?, flags: [String: Bool])]], fields: [String: Value], icons: [String: LoomPixelImage]), NoError> = { request in
        (isAdd ? addMembersFacts(data, context: context, request: request, latest: latestAdd) : inviteMembersFacts(data, isConference: isConference, request: request)) |> map { $0.pickerFacts() }
    }
    let linkInvation: (Int) -> Void = { [weak window] index in
        _ = currentRights(call).start(next: { rights in
            guard let window, index < rights.linkCount(kind) else { return }
            copyLink(index, for: window)
        })
    }
    let performPeerAction: (PeerId, Int) -> Void = { [weak window] peerId, index in
        guard isConference, call.isConference, (0...1).contains(index), let window else { return }
        _ = call.invitePeer(peerId, isVideo: index == 0)
        LoomModals.closeAll(in: window)
    }
    return Signal { subscriber in
        var selected = false
        let native: [String: Any] = [
            "facts": factsProvider, "limit": limit, "title": "", "dark": true,
            "confirmation": confirmation, "linkInvation": linkInvation, "performPeerAction": performPeerAction,
            "onResult": { (ids: [PeerId]) in selected = true; subscriber.putNext((ids, false)); subscriber.putCompletion() },
            "onClose": { if !selected { subscriber.putCompletion() } }
        ]
        let modal = LoomScreens.present("app.peer_picker", context: context, state: ["purpose": .string(purpose)], native: native, window: window)
        if modal == nil { subscriber.putCompletion(); return EmptyDisposable }
        return ActionDisposable { Queue.mainQueue().async { modal?.close() } }
    } |> runOn(Queue.mainQueue())
}
