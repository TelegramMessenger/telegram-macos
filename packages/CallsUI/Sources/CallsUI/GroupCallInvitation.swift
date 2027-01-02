import ChatPermissions
import Foundation
import HiddenChats
import InputDataUI
import LoomApp
import LoomTelegram
import PlatformServices
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

enum GroupCallAudience {
    case group, channel, conference

    init(isConference: Bool, isChannel: Bool) {
        self = isConference ? .conference : isChannel ? .channel : .group
    }

    var pickerPurpose: String {
        switch self {
        case .group: "groupCall.add"
        case .channel: "groupCall.channel"
        case .conference: "groupCall.conference"
        }
    }

    func pickerLimit(freePlaces: Int) -> Int? {
        switch self {
        case .group: 1
        case .channel: 100
        case .conference: freePlaces > 0 ? freePlaces : nil
        }
    }
}

struct GroupCallGuests<ID: Hashable> {
    let audience: GroupCallAudience
    let account: ID

    func inCall(_ participants: [ID]) -> Set<ID> {
        Set(audience == .channel ? participants : participants + [account])
    }

    func called(among picked: [ID], isPerson: (ID) -> Bool) -> [ID] {
        picked.filter { $0 != account && isPerson($0) }
    }
}

enum GroupCallInviteLink: String { case chat, listener, speaker }

struct GroupCallInvitationRights: Equatable {
    var hasPeer = false
    var canAddMembers = false
    var canMakeVoiceChat = false
    var hasAddress = false
    var isSupergroup = false
    var unmutedForAll = false
}

extension GroupCallInvitationRights {
    init(peer: EngineRawPeer?, unmutedForAll: Bool) {
        self.init(hasPeer: peer != nil, canAddMembers: peer?.groupAccess.canAddMembers == true, canMakeVoiceChat: peer?.groupAccess.canMakeVoiceChat == true,
                  hasAddress: peer?.addressName != nil, isSupergroup: peer?.isSupergroup == true, unmutedForAll: unmutedForAll)
    }

    var links: [GroupCallInviteLink] {
        guard !hasPeer || hasAddress else { return [.chat] }
        return canMakeVoiceChat && !(isSupergroup && unmutedForAll) ? [.listener, .speaker] : [.listener]
    }

    func copiedLinks(for audience: GroupCallAudience) -> [GroupCallInviteLink] {
        switch audience {
        case .group: hasPeer && (canMakeVoiceChat || canAddMembers) ? links : []
        case .channel: canMakeVoiceChat ? links : []
        case .conference: links
        }
    }
}

enum GroupCallAdmission: Equatable {
    enum Refusal: String {
        case notAllowed, restricted, notMutualContact, limitExceeded, tooMuchJoined, kicked, generic

        init(_ error: AddChannelMemberError) {
            switch error {
            case .restricted: self = .restricted
            case .notMutualContact: self = .notMutualContact
            case .limitExceeded: self = .limitExceeded
            case .tooMuchJoined: self = .tooMuchJoined
            case .kicked: self = .kicked
            case .generic, .bot, .botDoesntSupportGroups, .tooMuchBots: self = .generic
            }
        }
    }

    case admitted, declined, refused(Refusal)

    init?(isMember: Bool, mayAdd: Bool) {
        guard isMember || !mayAdd else { return nil }
        self = isMember ? .admitted : .refused(.notAllowed)
    }
}

struct GroupCallInvitationPerson {
    let peer: EnginePeer
    var presence: EnginePeer.Presence?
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

    private func rows(_ people: [GroupCallInvitationPerson]) -> [(peer: EngineRawPeer, presence: EngineRawPeerPresence?, flags: [String: Bool])] {
        people.map { ($0.peer._asPeer(), $0.presence?._asPresence(), ["bot": $0.peer._asPeer().isBot, "user": $0.peer._asPeer().isUser, "canSend": $0.peer._asPeer().canSendMessage(), "inCall": inCall.contains($0.peer.id), "invited": invited.contains($0.peer.id)]) }
    }

    func pickerFacts() -> (request: String, groups: [String: [(peer: EngineRawPeer, presence: EngineRawPeerPresence?, flags: [String: Bool])]], fields: [String: Value]) {
        (request: request, groups: ["members": rows(members), "people": rows(people), "global": rows(global)],
         fields: ["kind": .string(audience == .group ? "add" : "invite"), "isConference": .bool(audience == .conference), "canAddMembers": .bool(rights.canAddMembers),
                  "links": .list(rights.copiedLinks(for: audience).map { .string($0.rawValue) })])
    }
}

extension GroupCallSession {
    var audience: GroupCallAudience { GroupCallAudience(isConference: isConference, isChannel: peer?.isChannel == true) }
    var guests: GroupCallGuests<EnginePeer.Id> { GroupCallGuests(audience: audience, account: account.peerId) }

    func inviteLink(_ link: GroupCallInviteLink) -> Signal<String?, NoError> {
        guard link == .chat, let peerId else { return inviteLinks |> take(1) |> map { link == .speaker ? $0?.speakerLink : $0?.listenerLink } }
        let kept = engine.data.get(TelegramEngine.EngineData.Item.Peer.ExportedInvitation(id: peerId))
        return kept |> mapToSignal { [engine] in $0.map(Signal.single) ?? engine.peers.revokePersistentPeerExportedInvitation(peerId: peerId) } |> map { $0?.link }
    }
}

private func invitationFacts(_ call: PresentationGroupCall, request: String) -> Signal<GroupCallInvitationFacts, NoError> {
    let audience = call.audience, engine = call.engine, account = call.account
    let members = call.members |> filter { $0 != nil } |> map { $0! }
    let people: ([EnginePeer], [EnginePeer.Id: EnginePeer.Presence]) -> [GroupCallInvitationPerson] = { peers, presences in
        peers.map { GroupCallInvitationPerson(peer: $0, presence: presences[$0.id]) }
    }
    let remoteSearch: () -> Signal<[EnginePeer], NoError> = {
        engine.contacts.searchRemotePeers(query: request.lowercased()) |> map { $0.0.map(\.peer) + $0.1.map(\.peer) }
    }
    let chat: Signal<EngineRawPeer?, NoError>
    let lists: Signal<(members: [GroupCallInvitationPerson], people: [GroupCallInvitationPerson], global: [GroupCallInvitationPerson]), NoError>
    if audience == .group {
        guard let peerId = call.peerId else { return .complete() }
        let contacts: Signal<[GroupCallInvitationPerson], NoError> = request.isEmpty
            ? engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: true)) |> map { people($0.peers, $0.presences) }
            : engine.contacts.searchContacts(query: request) |> map { people($0.0, $0.1) }
        let globalSearch: Signal<[EnginePeer], NoError> = !request.isEmpty && call.peer?.groupAccess.canAddMembers == true ? remoteSearch() : .single([])
        let groupMembers: Signal<[GroupCallInvitationPerson], NoError> = Signal { subscriber in
            if peerId.namespace == Namespaces.Peer.CloudChannel {
                return call.accountContext.peerChannelMemberCategoriesContextsManager.recent(peerId: peerId, searchQuery: request.isEmpty ? nil : request) { state in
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
        chat = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> map { $0?._asPeer() }
        lists = combineLatest(groupMembers, contacts, globalSearch) |> map { ($0, $1, people($2, [:])) }
    } else {
        let dialogs: Signal<[EnginePeer], NoError> = request.isEmpty
            ? engine.messages.chatList(group: .root, count: 100) |> map { $0.items.reversed().compactMap(\.renderedPeer.chatMainPeer) }
            : .single([])
        let globalSearch: Signal<[EnginePeer], NoError> = request.isEmpty ? .single([]) : remoteSearch()
        chat = call.peerId.map { account.viewTracker.peerView($0) |> map { peerViewMainPeer($0) } } ?? .single(nil)
        lists = combineLatest(dialogs, globalSearch, HiddenChatsContext.context(for: account).visibility) |> map { dialogs, global, visibility in
            ([], people(dialogs.filter { visibility.isVisible($0.id) }, [:]), people(global.filter { visibility.isVisible($0.id) }, [:]))
        }
    }
    let state = combineLatest(members, call.invitedPeers, chat, call.state |> take(1) |> map { $0.defaultParticipantMuteState == .unmuted })
    return combineLatest(queue: .mainQueue(), lists, state) |> map { lists, state in
        GroupCallInvitationFacts(audience: audience, request: request, members: lists.members, people: lists.people, global: lists.global,
                                 inCall: call.guests.inCall(state.0.peerIds), invited: Set(state.1.map(\.id)), rights: GroupCallInvitationRights(peer: state.2, unmutedForAll: state.3))
    }
}

private func admit(_ call: PresentationGroupCall, _ member: EnginePeer.Id, window: PlatformWindow?) -> Signal<Bool, NoError> {
    guard let chat = call.peerId else { return .single(true) }
    let peers = call.engine.peers, isChannel = chat.namespace == Namespaces.Peer.CloudChannel
    let isIn: Signal<Bool, NoError> = isChannel
        ? peers.fetchChannelParticipant(peerId: chat, participantId: member) |> map { if case let .member(_, _, _, ban, _, _)? = $0 { ban?.isMember != false } else { $0 != nil } }
        : call.engine.data.get(TelegramEngine.EngineData.Item.Peer.CachedData(id: chat)) |> map { ($0 as? CachedGroupData)?.participants?.participants.contains { $0.peerId == member } == true }
    let names = call.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: member), TelegramEngine.EngineData.Item.Peer.Peer(id: chat)) |> map { ($0?._asPeer(), $1?._asPeer()) }
    return combineLatest(queue: .mainQueue(), isIn, names) |> mapToSignal { [weak window] isIn, names -> Signal<GroupCallAdmission, NoError> in
        if let known = GroupCallAdmission(isMember: isIn, mayAdd: names.1?.groupAccess.canAddMembers == true) { return .single(known) }
        guard let person = names.0, let group = names.1 else { return .single(.refused(.generic)) }
        return Signal<Bool, NoError> { [weak window] subscriber in
            guard let window else { subscriber.putNext(false); return EmptyDisposable }
            var accepted = false
            CallNotices.show("addToGroup", [.string(person.displayTitle), .string(group.displayTitle)], id: "calls.groupcall.notices", for: window, onResult: { accepted = $0.isTruthy }, onClose: { subscriber.putNext(accepted) })
            return EmptyDisposable
        } |> take(1) |> mapToSignal { isSure in
            guard isSure else { return .single(.declined) }
            return isChannel ? peers.addChannelMember(peerId: chat, memberId: member) |> map { _ in .admitted } |> `catch` { .single(.refused(.init($0))) }
                : peers.addGroupMember(peerId: chat, memberId: member) |> map { .admitted } |> `catch` { .single(.refused(.init($0.channelError))) }
        } |> deliverOnMainQueue
    } |> map { [weak window] admission in
        if case let .refused(refusal) = admission, let window { CallNotices.show("refused", [.string(refusal.rawValue)], id: "calls.groupcall.notices", for: window) }
        return admission == .admitted
    }
}

func GroupCallAddmembers(_ call: PresentationGroupCall, window: PlatformWindow) -> Signal<([EnginePeer.Id], Bool), NoError> {
    let audience = call.audience, account = call.account, context = call.accountContext
    let rights: () -> Signal<GroupCallInvitationRights, NoError> = {
        let peer: Signal<EngineRawPeer?, NoError> = call.peerId.map { call.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: $0)) |> map { $0?._asPeer() } } ?? .single(nil)
        return combineLatest(queue: .mainQueue(), peer, call.state |> take(1) |> map { $0.defaultParticipantMuteState == .unmuted }) |> take(1) |> map { GroupCallInvitationRights(peer: $0, unmutedForAll: $1) }
    }
    let capacity = combineLatest(queue: .mainQueue(), call.members, call.invitedPeers) |> take(1) |> map { members, invited in
        conferenceInvitationCapacity(limit: Int(call.configuration.getGeneralValue("conference_call_size_limit", orElse: 10)), participantCount: members?.totalCount ?? 1, participantPeerIds: members?.peerIds ?? [], invitedPeerIds: invited.map(\.id))
    }
    return capacity |> mapToSignal { freePlaces in
        guard let limit = audience.pickerLimit(freePlaces: freePlaces) else { CallNotices.show("conferenceFull", id: "calls.groupcall.notices", for: window); return .complete() }
        let sendLinks: ([EnginePeer.Id]) -> Signal<Bool, NoError> = { [weak window] peerIds in
            rights() |> mapToSignal { [weak window] rights -> Signal<GroupCallInviteLink, NoError> in
                guard rights.links.contains(.speaker) else { return .single(rights.links[0]) }
                return Signal { [weak window] subscriber in
                    if let window { CallNotices.show("sendLinks", id: "calls.groupcall.notices", for: window, onResult: { $0.asString.flatMap(GroupCallInviteLink.init).map(subscriber.putNext) }) }
                    return EmptyDisposable
                }
            } |> mapToSignal { link in
                call.inviteLink(link) |> mapToSignal { $0 == nil && link == .speaker ? call.inviteLink(.listener) : .single($0) }
            } |> deliverOnMainQueue |> map { [weak window] text in
                if let text {
                    let message = EnqueueMessage.message(text: text, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                    for peerId in peerIds { _ = enqueueMessages(account: account, peerId: peerId, messages: [message]).start() }
                } else if let window { CallNotices.show("linkFailed", id: "calls.groupcall.notices", for: window) }
                return text != nil
            }
        }
        let confirmation: ([EnginePeer.Id]) -> Signal<Bool, NoError> = { [weak window] peerIds in
            switch audience {
            case .group: peerIds.first.map { admit(call, $0, window: window) } ?? .single(false)
            case .channel: sendLinks(peerIds)
            case .conference: .single(true)
            }
        }
        let linkInvation: (Int) -> Void = { [weak window] index in
            guard let window else { return }
            let link = rights() |> mapToSignal { rights -> Signal<String?, NoError> in
                let links = rights.copiedLinks(for: audience)
                return links.indices.contains(index) ? call.inviteLink(links[index]) : .single(nil)
            }
            _ = pendingToast(link, for: window).start(next: { [weak window] link in
                if let link { Platform.current.pasteboard.copy(link) }
                if let window { CallNotices.show("linkCopied", [.bool(link != nil)], id: "calls.groupcall.notices", for: window) }
            })
        }
        return Signal { subscriber in
            var selected = false
            let finish: ([EnginePeer.Id], Bool) -> Void = { selected = true; subscriber.putNext(($0, $1)); subscriber.putCompletion() }
            let factsProvider: (String) -> Signal<(request: String, groups: [String: [(peer: EngineRawPeer, presence: EngineRawPeerPresence?, flags: [String: Bool])]], fields: [String: Value]), NoError> = { invitationFacts(call, request: $0) |> map { $0.pickerFacts() } }
            let native: [String: Any] = [
                "facts": factsProvider, "limit": Int32(limit), "title": "", "dark": true,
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
}
