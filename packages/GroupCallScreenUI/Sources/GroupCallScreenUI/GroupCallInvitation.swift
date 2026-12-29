import ChatPermissions
import Foundation
import HiddenChats
import InputDataUI
import LoomCore
import LoomTelegram
import SwiftSignalKit
import LoomUI; import PlatformServices
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

struct GroupCallInvitationPerson {
    let peer: EnginePeer
    var presence: EnginePeer.Presence?
}

extension GroupCallInvitationRights {
    init(peer: EngineRawPeer?, unmutedForAll: Bool) {
        self.init(hasPeer: peer != nil, canAddMembers: peer?.groupAccess.canAddMembers == true, canMakeVoiceChat: peer?.groupAccess.canMakeVoiceChat == true,
                  hasAddress: peer?.addressName != nil, isSupergroup: peer?.isSupergroup == true, unmutedForAll: unmutedForAll)
    }
}

struct GroupCallInvitationFacts {
    var audience: GroupCallAudience
    var request = ""
    var members: [GroupCallInvitationPerson] = []
    var people: [GroupCallInvitationPerson] = []
    var global: [GroupCallInvitationPerson] = []
    var inCall: Set<EnginePeer.Id> = []
    var invited: Set<EnginePeer.Id> = []
    var rights = GroupCallInvitationRights()
}

private func isUnmutedForAllSignal(_ call: PresentationGroupCall) -> Signal<Bool, NoError> {
    call.state |> take(1) |> map { $0.defaultParticipantMuteState == .unmuted }
}

private func remotePeerSearch(_ engine: TelegramEngine, query: String) -> Signal<[EnginePeer], NoError> {
    engine.contacts.searchRemotePeers(query: query.lowercased()) |> map {
        $0.0.map(\.peer) + $0.1.map(\.peer)
    }
}

extension GroupCallInvitationFacts {
    private static let memberGroup = "members"
    private static let peopleGroup = "people"
    private static let globalGroup = "global"

    private func rows(_ people: [GroupCallInvitationPerson]) -> [(peer: EngineRawPeer, presence: EngineRawPeerPresence?, flags: [String: Bool])] {
        people.map { ($0.peer._asPeer(), $0.presence?._asPresence(), ["bot": $0.peer._asPeer().isBot, "user": $0.peer._asPeer().isUser, "canSend": $0.peer._asPeer().canSendMessage(), "inCall": inCall.contains($0.peer.id), "invited": invited.contains($0.peer.id)]) }
    }

    func pickerFacts() -> (request: String, groups: [String: [(peer: EngineRawPeer, presence: EngineRawPeerPresence?, flags: [String: Bool])]], fields: [String: Value]) {
        (request: request, groups: [Self.memberGroup: rows(members), Self.peopleGroup: rows(people), Self.globalGroup: rows(global)],
         fields: ["kind": .string(audience == .group ? "add" : "invite"), "isConference": .bool(audience == .conference), "canAddMembers": .bool(rights.canAddMembers),
                  "links": .list(rights.copiedLinks(for: audience).map { .string($0.rawValue) })])
    }
}

private func people(_ peers: [EnginePeer], presences: [EnginePeer.Id: EnginePeer.Presence] = [:]) -> [GroupCallInvitationPerson] {
    peers.map { GroupCallInvitationPerson(peer: $0, presence: presences[$0.id]) }
}

private func addMembersFacts(_ data: GroupCallUIController.UIData, context: any AccountContextProtocol, request: String) -> Signal<GroupCallInvitationFacts, NoError> {
    guard let peerId = data.call.peerId else { return .complete() }
    let peerMemberContextsManager = data.peerMemberContextsManager, engine = data.call.engine, peer = data.call.peer
    let members = data.call.members |> filter { $0 != nil } |> map { $0! }
    let contacts: Signal<[GroupCallInvitationPerson], NoError> = request.isEmpty
        ? context.engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: true)) |> map { people($0.peers, presences: $0.presences) }
        : context.engine.contacts.searchContacts(query: request) |> map { people($0.0, presences: $0.1) }
    let globalSearch: Signal<[EnginePeer], NoError> = !request.isEmpty && peer?.groupAccess.canAddMembers == true ? remotePeerSearch(engine, query: request) : .single([])
    let groupMembers: Signal<[GroupCallInvitationPerson], NoError> = Signal { subscriber in
        if peerId.namespace == Namespaces.Peer.CloudChannel {
            return peerMemberContextsManager.recent(peerId: peerId, searchQuery: request.isEmpty ? nil : request) { state in
                if case .ready = state.loadingState {
                    subscriber.putNext(state.list.map { GroupCallInvitationPerson(peer: $0.peer, presence: ($0.presences[$0.peer.id] as? TelegramUserPresence).map(EnginePeer.Presence.init)) })
                    subscriber.putCompletion()
                }
            }.0
        }
        return (engine.loomProfileView(peerId: peerId) |> map { pv in
            ((pv.cachedData as? CachedGroupData)?.participants?.participants ?? []).compactMap { v in
                pv.peers[v.peerId].map { GroupCallInvitationPerson(peer: EnginePeer($0), presence: (pv.peerPresences[v.peerId] as? TelegramUserPresence).map(EnginePeer.Presence.init)) }
            }
        }).start(next: subscriber.putNext)
    }
    let chatPeer = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> map { $0?._asPeer() }
    let call = combineLatest(members, data.call.invitedPeers, chatPeer, isUnmutedForAllSignal(data.call))
    return combineLatest(queue: .mainQueue(), groupMembers, contacts, globalSearch, call) |> map { groupMembers, contacts, global, call in
        var facts = GroupCallInvitationFacts(audience: .group, request: request, members: groupMembers, people: contacts, global: people(global))
        facts.inCall = data.call.guests.inCall(call.0.peerIds)
        facts.invited = Set(call.1.map(\.id))
        facts.rights = GroupCallInvitationRights(peer: call.2, unmutedForAll: call.3)
        return facts
    }
}

private func inviteMembersFacts(_ data: GroupCallUIController.UIData, request: String) -> Signal<GroupCallInvitationFacts, NoError> {
    let account = data.call.account, engine = data.call.engine, audience = data.call.audience
    let members = data.call.members |> filter { $0 != nil } |> map { $0! }
    let dialogs: Signal<[EnginePeer], NoError> = request.isEmpty
        ? engine.messages.chatList(group: .root, count: 100) |> map { $0.items.reversed().compactMap(\.renderedPeer.chatMainPeer) }
        : .single([])
    let globalSearch: Signal<[EnginePeer], NoError> = request.isEmpty ? .single([]) : remotePeerSearch(engine, query: request)
    let chat: Signal<EngineRawPeer?, NoError> = data.call.peerId.map { account.viewTracker.peerView($0) |> map { peerViewMainPeer($0) } } ?? .single(nil)
    let call = combineLatest(members, data.call.invitedPeers, chat, isUnmutedForAllSignal(data.call))
    return combineLatest(dialogs, globalSearch, call, HiddenChatsContext.context(for: account).visibility) |> map { dialogs, global, call, visibility in
        var facts = GroupCallInvitationFacts(audience: audience, request: request)
        facts.people = people(dialogs.filter { visibility.isVisible($0.id) })
        facts.global = people(global.filter { visibility.isVisible($0.id) })
        facts.inCall = data.call.guests.inCall(call.0.peerIds)
        facts.invited = Set(call.1.map(\.id))
        facts.rights = GroupCallInvitationRights(peer: call.2, unmutedForAll: call.3)
        return facts
    }
}

private func currentRights(_ call: PresentationGroupCall) -> Signal<GroupCallInvitationRights, NoError> {
    let peer: Signal<EngineRawPeer?, NoError> = call.peerId.map { call.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: $0)) |> map { $0?._asPeer() } } ?? .single(nil)
    return combineLatest(queue: .mainQueue(), peer, isUnmutedForAllSignal(call)) |> take(1) |> map { GroupCallInvitationRights(peer: $0, unmutedForAll: $1) }
}

func GroupCallAddmembers(_ data: GroupCallUIController.UIData, window: PlatformWindow) -> Signal<([EnginePeer.Id], Bool), NoError> {
    data.call.invitationCapacity |> mapToSignal { freePlaces in
        guard let limit = data.call.audience.pickerLimit(freePlaces: freePlaces) else { GroupCallNotices.show("conferenceFull", for: window); return .complete() }
        return groupCallAddmembers(data, window: window, limit: Int32(limit))
    }
}

private func groupCallAddmembers(_ data: GroupCallUIController.UIData, window: PlatformWindow, limit: Int32) -> Signal<([EnginePeer.Id], Bool), NoError> {
    let call = data.call, audience = call.audience, account = call.account, context = call.accountContext

    func enqueueLink(_ text: String, to peerIds: [EnginePeer.Id]) {
        let message = EnqueueMessage.message(text: text, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        for peerId in peerIds { _ = enqueueMessages(account: account, peerId: peerId, messages: [message]).start() }
    }

    let admit: (EnginePeer.Id) -> Signal<Bool, NoError> = { [weak window] peerId in
        call.admit(peerId) { [weak window] user, chat in
            Signal { subscriber in
                guard let window else { subscriber.putNext(false); return EmptyDisposable }
                var accepted = false
                GroupCallNotices.show("addToGroup", [.string(user.displayTitle), .string(chat.displayTitle)], for: window, onResult: { accepted = $0.isTruthy }, onClose: { subscriber.putNext(accepted) })
                return EmptyDisposable
            }
        } |> map { [weak window] admission in
            if case let .refused(refusal) = admission, let window { GroupCallNotices.show("refused", [.string(refusal.rawValue)], for: window) }
            return admission == .admitted
        }
    }
    let sendLinks: ([EnginePeer.Id]) -> Signal<Bool, NoError> = { [weak window] peerIds in
        currentRights(call) |> mapToSignal { [weak window] rights -> Signal<GroupCallInviteLink, NoError> in
            guard rights.links.contains(.speaker) else { return .single(rights.links[0]) }
            return Signal { [weak window] subscriber in
                if let window { GroupCallNotices.show("sendLinks", for: window, onResult: { $0.asString.flatMap(GroupCallInviteLink.init).map(subscriber.putNext) }) }
                return EmptyDisposable
            }
        } |> mapToSignal { link in
            call.inviteLink(link) |> mapToSignal { $0 == nil && link == .speaker ? call.inviteLink(.listener) : .single($0) }
        } |> deliverOnMainQueue |> map { [weak window] text in
            if let text { enqueueLink(text, to: peerIds) } else if let window { GroupCallNotices.show("linkFailed", for: window) }
            return text != nil
        }
    }
    let confirmation: ([EnginePeer.Id]) -> Signal<Bool, NoError> = { peerIds in
        switch audience {
        case .group: peerIds.first.map(admit) ?? .single(false)
        case .channel: sendLinks(peerIds)
        case .conference: .single(true)
        }
    }
    let factsProvider: (String) -> Signal<(request: String, groups: [String: [(peer: EngineRawPeer, presence: EngineRawPeerPresence?, flags: [String: Bool])]], fields: [String: Value]), NoError> = { request in
        (audience == .group ? addMembersFacts(data, context: context, request: request) : inviteMembersFacts(data, request: request)) |> map { $0.pickerFacts() }
    }
    let linkInvation: (Int) -> Void = { [weak window] index in
        guard let window else { return }
        let link = currentRights(call) |> mapToSignal { rights -> Signal<String?, NoError> in
            let links = rights.copiedLinks(for: audience)
            return links.indices.contains(index) ? call.inviteLink(links[index]) : .single(nil)
        }
        _ = pendingToast(link, for: window).start(next: { [weak window] link in
            if let link { Platform.current.pasteboard.copy(link) }
            if let window { GroupCallNotices.show("linkCopied", [.bool(link != nil)], for: window) }
        })
    }
    return Signal { subscriber in
        var selected = false
        let finish: ([EnginePeer.Id], Bool) -> Void = { selected = true; subscriber.putNext(($0, $1)); subscriber.putCompletion() }
        let native: [String: Any] = [
            "facts": factsProvider, "limit": limit, "title": "", "dark": true,
            "confirmation": confirmation, "linkInvation": linkInvation,
            "performPeerAction": { (peerId: EnginePeer.Id, index: Int) in if audience == .conference { finish([peerId], index == 0) } },
            "onResult": { (ids: [EnginePeer.Id]) in finish(ids, false) },
            "onClose": { if !selected { subscriber.putCompletion() } }
        ]
        let modal = LoomScreens.present("app.peer_picker", context: context, state: ["purpose": .string(audience.pickerPurpose)], native: native, window: window)
        if modal == nil { subscriber.putCompletion(); return EmptyDisposable }
        return ActionDisposable { Queue.mainQueue().async { modal?.close() } }
    } |> runOn(Queue.mainQueue())
}
