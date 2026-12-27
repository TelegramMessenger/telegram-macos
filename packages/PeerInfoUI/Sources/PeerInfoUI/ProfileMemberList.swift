import TelegramEngineBackend
import AppAnalytics
import ChatCore
import ChatHistoryModel
import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import Colors

final class ProfileMemberList<Context: AccountContextProtocol>: LoomScreenLibrary, LoomAppDataHost {
    private struct Member {
        var peer: Peer
        var presence: TelegramUserPresence?
        var activity: ChatActivityPresentation?
        var story: PeerStoryStats?
        var badge: AdminBadgeType = .none
        var rank: String?
        var joinedAt: Int32?
        var basicParticipant: GroupParticipant?
        var channelParticipant: RenderedChannelParticipant?
        var promotedBy: PeerId?
        var deletable = false
        var record: Value?

        func hasSameRecord(as other: Member) -> Bool {
            peer.isEqual(other.peer)
                && badge == other.badge
                && rank == other.rank
                && joinedAt == other.joinedAt
                && presence == other.presence
                && activity?.animation == other.activity?.animation
                && activity?.text == other.activity?.text
                && story == other.story
                && basicParticipant?.invitedBy == other.basicParticipant?.invitedBy
                && (channelParticipant != nil) == (other.channelParticipant != nil)
                && promotedBy == other.promotedBy
                && deletable == other.deletable
        }

    }

    let context: Context
    let editMode: Signal<Bool, NoError>
    let colors: Signal<PeerInfoRowTheme?, NoError>
    let peerId: PeerId
    let origin: AnalyticsContext
    var images: any LoomPeerAvatarSource
    let removal = ValuePromise<Set<PeerId>>([], ignoreRepeated: true)
    let actions = DisposableSet()
    var removing: Set<PeerId> = []
    var control: PeerChannelMemberCategoryControl?
    private var members: [PeerId: Member] = [:]
    private var recordAppearance: Appearance?
    var editing = false
    var group: Peer?
    var profileTheme: PeerInfoRowTheme?
    let storyProgress = MetaDisposable()
    var refreshing: [PeerId] = []

    init(context: Context, peerId: PeerId, origin: AnalyticsContext, editing: Signal<Bool, NoError>, colors: Signal<PeerInfoRowTheme?, NoError>) {
        editMode = editing
        self.colors = colors
        self.context = context
        self.peerId = peerId
        self.origin = origin
        self.images = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["source"] = .string("members")
        screen.images = images
    }

    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("memberList") { self }
        screen.onPublish = { [weak self, weak screen] in self?.present($0, screen: screen) }
        screen.onScroll = { [weak screen] offset, height in
            guard let screen else { return }
            screen.handle("viewportChanged", [.double(offset), .double(height), .double(screen.pageInsets.top)])
        }
    }

    func observe(_ request: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        guard case .memberList = request.fields else { return {} }
        let engine = context.engine
        return rows(engine.loomProfileView(peerId: peerId), stories: engine.peerStoryStats, activities: engine.peerInputActivitiesMap(peerId: peerId)).start(next: update).dispose
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        let engine = context.engine
        switch request.fields {
        case .loadMoreMembers:
            loadMore()
        case .refreshMemberStories(_, let inputPeerIds):
            refresh(inputPeerIds.compactMap { Int64($0.text).map(PeerId.init) }, run: engine.refreshStoryStats)
        case .removeMember(_, let inputPeerId, let inputFailed):
            guard let id = Int64(inputPeerId).map(PeerId.init) else { return }
            let failed = { call.send(inputFailed, []) }
            let peer = engine.data.get(EngineItem.Peer.Peer(id: id))
            let request: Signal<Void, NoError> = peerId.namespace == Namespaces.Peer.CloudChannel
                ? context.peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(peerId: peerId, memberId: id, bannedRights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: Int32.max))
                : engine.peers.removePeerMember(peerId: peerId, memberId: id) |> deliverOnMainQueue |> `catch` { _ -> Signal<Void, NoError> in
                    failed()
                    return .complete()
                }
            remove(id, peer: peer, request: request, failed: failed)
        default:
            break
        }
    }

    deinit {
        actions.dispose()
        storyProgress.dispose()
    }

    func rows(_ views: Signal<PeerView, NoError>, stories: @escaping (Set<PeerId>) -> Signal<[PeerId: PeerStoryStats], NoError>, activities: Signal<[PeerId: PeerInputActivity], NoError>) -> Signal<Value, NoError> {
        let channelMembers = Signal<ChannelMemberListState, NoError> { [weak self] subscriber in
            guard let self, self.peerId.namespace == Namespaces.Peer.CloudChannel else {
                subscriber.putNext(.init(list: [], peerStoryStats: [:], loadingState: .ready(hasMore: false)))
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let origin = self.origin
            let presentation = origin.beginPresentation()
            let (disposable, control) = self.context.peerChannelMemberCategoriesContextsManager.recent(peerId: self.peerId, updated: { state in
                let update = origin.beginPresentation()
                defer { update.end() }
                subscriber.putNext(state)
            })
            self.control = control
            return ActionDisposable { [weak self] in
                let cleanup = origin.beginPresentation()
                defer { cleanup.end() }
                self?.control = nil
                disposable.dispose()
                presentation.end()
            }
        }

        let peerView = origin.preservingPresentation(views)
            |> mapToSignal { [origin] view -> Signal<(PeerView, [PeerId: PeerStoryStats]), NoError> in
                if let peer = peerViewMainPeer(view), origin.restricting(peerId: peer.id).isExcluded {
                    origin.scope?.exclude()
                }
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                guard let cached = view.cachedData as? CachedGroupData, let participants = cached.participants else {
                    return .single((view, [:]))
                }
                return stories(Set(participants.participants.map(\.peerId))) |> map { (view, $0) }
            }

        let inputs = origin.preservingPresentation(combineLatest(queue: .mainQueue(), peerView, channelMembers, activities, editMode, colors))
        return combineLatest(inputs, removal.get(), appearanceSignal)
            |> deliverOnMainQueue
            |> map { [weak self] input, removing, appearance in
                let ((view, stories), channel, activities, editing, colors) = input
                return self?.record(view, stories, channel, activities, editing, colors, removing, appearance) ?? .null
            }
    }

    private func record(_ view: PeerView, _ stories: [PeerId: PeerStoryStats], _ channelMembers: ChannelMemberListState,
                        _ activities: [PeerId: PeerInputActivity], _ editing: Bool, _ colors: PeerInfoRowTheme?,
                        _ removing: Set<PeerId>, _ appearance: Appearance) -> Value {
        let palette = colors ?? .init()
        let group = peerViewMainPeer(view)
        self.group = group
        self.editing = editing
        let sameAppearance = recordAppearance == appearance && self.profileTheme == colors
        self.profileTheme = colors
        recordAppearance = appearance

        var rows: [Member] = []
        var memberCount: Int32?
        var membersHidden: Bool?
        if let group = group as? TelegramGroup, let data = view.cachedData as? CachedGroupData {
            rows = basicMembers(group, data: data, view: view, stories: stories, activities: activities)
        } else if let channel = group as? TelegramChannel, let data = view.cachedData as? CachedChannelData {
            rows = self.channelMembers(channel, channelMembers, activities)
            memberCount = data.participantsSummary.memberCount
            membersHidden = data.membersHidden.knownValue?.value
        }

        images.update(rows.map(\.peer))
        var nextMembers: [PeerId: Member] = [:]
        nextMembers.reserveCapacity(rows.count)
        let records = rows.map { member -> Value in
            let id = member.peer.id
            var row = member
            if sameAppearance, let previous = members[id], member.hasSameRecord(as: previous) { row.record = previous.record }
            let record = row.record ?? memberRecord(member)
            if nextMembers[id].map({ actionMemberPrecedes(member, $0) }) ?? true {
                row.record = record
                nextMembers[id] = row
            }
            return record
        }
        members = nextMembers
        let card = palette.cardLayout
        return .record([
            "rows": .list(records),
            "now": .int(Int(Date().timeIntervalSince1970)),
            "timeDifference": .double(context.timeDifference),
            "editing": .bool(editing),
            "basicGroup": .bool(group is TelegramGroup),
            "basicRole": Self.basicRole(group as? TelegramGroup),
            "channelRights": Self.channelRights(group as? TelegramChannel),
            "accountId": .string(String(context.peerId.toInt64())),
            "memberCount": memberCount.map { .int(Int($0)) } ?? .null,
            "membersHidden": membersHidden.map(Value.bool) ?? .null,
            "isAdmin": .bool((group as? TelegramChannel)?.isAdmin == true),
            "highlightAdmins": .bool(group?.groupAccess.highlightAdmins == true),
            "removing": .record(removing.reduce(into: [:]) { $0[String($1.toInt64())] = .bool(true) }),
            "background": .string(palette.documentHex(\.backgroundColor)),
            "text": .string(palette.documentHex(\.textColor)),
            "secondary": .string(palette.documentHex(\.grayTextColor)),
            "border": .string(palette.documentHex(\.borderColor)),
            "accent": .string(palette.documentHex(\.accentColor)),
            "maxWidth": card.map { .double(Double($0.maxWidth)) } ?? .null,
            "horizontalInset": card.map { .double(Double($0.horizontalInset)) } ?? .null,
            "radius": card.map { .double(Double($0.cornerRadius)) } ?? .null,
            "plainBackground": .bool(theme.colors.listBackground == theme.colors.background),
        ])
    }

    private static func basicRole(_ group: TelegramGroup?) -> Value {
        guard let group else { return .null }
        switch group.role {
        case .creator: return .string("owner")
        case .admin: return .string("admin")
        case .member: return .string("member")
        }
    }

    private static func channelRights(_ channel: TelegramChannel?) -> Value {
        guard let channel else { return .null }
        return .record([
            "isCreator": .bool(channel.flags.contains(.isCreator)),
            "banMembers": .bool(channel.hasPermission(.banMembers)),
            "addAdmins": .bool(channel.hasPermission(.addAdmins)),
            "editRank": .bool(channel.hasPermission(.editRank)),
            "manageRanks": .bool(channel.hasPermission(.manageRanks)),
        ])
    }

    private static func memberActivity(for peer: Peer, _ activity: PeerInputActivity?) -> ChatActivityPresentation? {
        activity.flatMap { ChatActivityPresentation.resolve((peer.id, [(peer, $0)])) }
    }

    private func basicMembers(_ group: TelegramGroup, data: CachedGroupData, view: PeerView, stories: [PeerId: PeerStoryStats], activities: [PeerId: PeerInputActivity]) -> [Member] {
        let accountId = context.peerId
        return (data.participants?.participants ?? []).compactMap { participant -> Member? in
            guard let peer = view.peers[participant.peerId] else { return nil }
            var member = Member(
                peer: peer, presence: view.peerPresences[peer.id] as? TelegramUserPresence,
                activity: Self.memberActivity(for: peer, activities[peer.id]), story: stories[peer.id],
                basicParticipant: participant
            )
            switch participant {
            case .creator:
                member.badge = .owner
            case let .admin(_, _, joinedAt, _):
                member.badge = .admin
                member.joinedAt = joinedAt
            case let .member(_, _, joinedAt, _):
                member.joinedAt = joinedAt
            }
            member.deletable = group.canRemoveParticipant(participant) || (participant.invitedBy == accountId && peer.id != accountId)
            return member
        }
    }

    private func channelMembers(_ channel: TelegramChannel, _ channelMembers: ChannelMemberListState, _ activities: [PeerId: PeerInputActivity]) -> [Member] {
        let accountId = context.peerId
        return channelMembers.list.compactMap { participant -> Member? in
            let peer = participant.peer._asPeer()
            guard !peer.rawDisplayTitle.isEmpty else { return nil }
            var member = Member(
                peer: peer, presence: participant.presences[peer.id] as? TelegramUserPresence,
                activity: Self.memberActivity(for: peer, activities[peer.id]), story: channelMembers.peerStoryStats[peer.id],
                channelParticipant: participant
            )
            member.deletable = channel.canRemoveParticipant(participant.participant, accountId: accountId)
            switch participant.participant {
            case let .creator(_, _, rank):
                member.badge = .owner
                member.rank = rank
            case let .member(_, invitedAt, admin, _, rank, _):
                member.badge = admin == nil ? .none : .admin
                member.rank = rank
                member.joinedAt = invitedAt
                member.promotedBy = admin?.promotedBy
            }
            return member
        }
    }

    private func actionMemberPrecedes(_ lhs: Member, _ rhs: Member) -> Bool {
        if (lhs.activity != nil) != (rhs.activity != nil) { return lhs.activity != nil }
        if let lhsPresence = lhs.presence, let rhsPresence = rhs.presence { return lhsPresence.status > rhsPresence.status }
        if (lhs.presence != nil) != (rhs.presence != nil) { return lhs.presence != nil }
        if let lhsParticipant = lhs.basicParticipant, let rhsParticipant = rhs.basicParticipant {
            return lhsParticipant < rhsParticipant
        }
        if let lhsParticipant = lhs.channelParticipant, let rhsParticipant = rhs.channelParticipant {
            return lhsParticipant < rhsParticipant
        }
        return false
    }

    private func memberRecord(_ member: Member) -> Value {
        let peer = member.peer
        let id = String(peer.id.toInt64())
        let role: String
        switch member.badge {
        case .owner: role = "owner"
        case .admin: role = "admin"
        case .none: role = "member"
        }
        let bot = (peer as? TelegramUser)?.botInfo
        var fields: LoomRecord = [
            "id": .string(id), "title": .string(peer.displayTitle), "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "botAccess": bot.map { .bool($0.flags.contains(.hasAccessToChatHistory)) } ?? .null,
            "role": .string(role), "rank": member.rank.map(Value.string) ?? .null,
            "channelParticipant": .bool(member.channelParticipant != nil),
            "deletable": .bool(member.deletable),
            "invitedBy": member.basicParticipant.map { .string(String($0.invitedBy.toInt64())) } ?? .null,
            "promotedBy": member.promotedBy.map { .string(String($0.toInt64())) } ?? .null,
            "scam": .bool(peer.isScam), "fake": .bool(peer.isFake), "verified": .bool(peer.isVerified), "premium": .bool(peer.isPremium),
            "emojiStatus": .bool(peer.emojiStatus != nil), "verificationIcon": .bool(peer.verificationIconFileId != nil),
            "activity": member.activity.map {
                .record(["animation": .int($0.animation.rawValue), "text": .string($0.text)])
            } ?? .null,
            "story": member.story.map { .record(["count": .int($0.totalCount), "unseen": .int($0.unseenCount), "active": .bool($0.unseenCount > 0 || $0.hasUnseenCloseFriends), "close": .bool($0.hasUnseenCloseFriends), "live": .bool($0.hasLiveItems), "rounded": .bool((peer as? TelegramChannel)?.flags.contains(.isForum) == true)]) } ?? .null,
        ]
        if member.channelParticipant == nil {
            fields["peerNumber"] = .int(Int(peer.id.id._internalGetInt64Value()))
        }
        fields["joinedAt"] = member.joinedAt.map { .int(Int($0)) } ?? .null
        if let presence = member.presence {
            fields["lastActivity"] = .int(Int(presence.lastActivity))
            fields["presence"] = .string(UserPresenceFacts.word(presence))
            if case let .present(until) = presence.status { fields["until"] = .int(Int(until)) }
        }
        return .record(fields)
    }

    private func canEditTag(_ member: Member) -> Bool {
        guard let channel = group as? TelegramChannel, member.channelParticipant != nil else { return false }
        return (member.peer.id == context.peerId && channel.hasPermission(.editRank)) || channel.hasPermission(.manageRanks)
    }

    private func canPromote(_ member: Member) -> Bool {
        guard let channel = group as? TelegramChannel, member.channelParticipant != nil else { return false }
        return member.peer.id != context.peerId && member.badge == .none && channel.hasPermission(.addAdmins)
    }

    private func canRestrict(_ member: Member) -> Bool {
        guard let channel = group as? TelegramChannel, member.channelParticipant != nil,
              member.peer.id != context.peerId, member.badge != .owner else { return false }
        return channel.hasPermission(.banMembers)
            && (member.badge == .none || member.promotedBy == context.peerId || channel.flags.contains(.isCreator))
    }

    private func canRemove(_ member: Member) -> Bool {
        guard member.peer.id != context.peerId else { return false }
        if let group = group as? TelegramGroup, let participant = member.basicParticipant {
            switch (group.role, participant) {
            case (.creator, _), (.admin, .member): return true
            case let (.member, .member(_, invitedBy, _, _)): return invitedBy == context.peerId
            default: return false
            }
        }
        return canRestrict(member)
    }

    func present(_ value: Value, screen: LoomScreenController?) {
        guard let fields = value.asList else { return }
        if fields.first?.text == "members" {
            _ = LoomScreens.open("peer.members", context: context, native: ["peerId": peerId], presentation: .push, navigation: context.bindings.rootNavigation())
            return
        }
        guard fields.count >= 2, let raw = Int64(fields[0].text) else { return }
        let id = PeerId(raw)
        guard let member = members[id], !removing.contains(id) else { return }
        let target = origin.restricting(peerId: id)
        let presentation = target.beginPresentation()
        defer { presentation.end() }

        switch fields[1].text {
        case "profile" where !(editing && member.deletable):
            PeerInfoSession<Context>.push(navigation: context.bindings.rootNavigation(), context: context, peerId: id, analyticsContext: target)
        case "editTag" where canEditTag(member):
            if let participant = member.channelParticipant {
                showChannelParticipant(context, peerId, participant, analyticsContext: target)
            }
        case "tagInfo" where member.channelParticipant != nil && group?.groupAccess.highlightAdmins == true && !canEditTag(member):
            let tag = fields.count == 3 ? fields[2].text : ""
            guard !tag.isEmpty else { return }
            ChatNavigationHooks.showUserTagInfoObserved(context, tag, member.peer.compactDisplayTitle, group?.compactDisplayTitle ?? "", member.badge, analyticsContext: target)
        case "promote" where canPromote(member), "restrict" where canRestrict(member):
            guard let participant = member.channelParticipant else { return }
            let promote = fields[1].text == "promote"
            var native: [String: Any] = ["peerId": peerId, "initialParticipant": participant.participant, "analyticsContext": target]
            native[promote ? "adminId" : "memberId"] = id
            if !promote {
                native["updated"] = { [context, peerId] (rights: TelegramChatBannedRights) in
                    _ = target.preservingPresentation(context.peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(
                        peerId: peerId, memberId: id, bannedRights: rights
                    )).start()
                }
            }
            if let controller = LoomScreens.modal(promote ? "channel.admin" : "peer.restricted", context: context, native: native) {
                LoomScreens.present(controller, for: context.window)
            }
        case "story" where member.story != nil:
            openStory(id, screen: screen)
        default:
            break
        }
    }

    func remove(_ id: PeerId, peer: Signal<EnginePeer?, NoError>, request: Signal<Void, NoError>, failed: @escaping () -> Void) {
        guard let member = members[id], canRemove(member) || (editing && member.deletable), removing.insert(id).inserted else { return }
        let origin = origin.restricting(peerId: id)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        removal.set(removing)
        let excluding = peer
            |> deliverOnMainQueue
            |> mapToSignal { peer -> Signal<Void, NoError> in
                guard let peer else {
                    failed()
                    return .complete()
                }
                if origin.restricting(peerId: peer.id).isExcluded {
                    origin.scope?.exclude()
                }
                return request
            }
        actions.add((origin.preservingPresentation(excluding) |> deliverOnMainQueue).start(completed: { [weak self] in
            guard let self else { return }
            self.removing.remove(id)
            self.removal.set(self.removing)
        }))
    }

    private func openStory(_ id: PeerId, screen: LoomScreenController?) {
        let view = screen?.loomView
        let key: Value = .string(String(id.toInt64()))
        let index = StoryInitialIndex(peerId: id, id: nil, messageId: nil, transitionSlot: { [weak view] id, _, _ in
            view?.interactionView(id: "storyAvatar:\(id.toInt64())").map(ObjectIdentifier.init)
        }, setProgress: { [weak self, weak screen] status in
            _ = screen?.handle("storyLoading", [key, .bool(true)])
            self?.storyProgress.set(status.start(completed: { [weak screen] in
                Queue.mainQueue().async { _ = screen?.handle("storyLoading", [key, .bool(false)]) }
            }))
        })
        context.showStories(index, analyticsContext: origin)
    }

    func loadMore() {
        guard let control else { return }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        context.peerChannelMemberCategoriesContextsManager.loadMore(peerId: peerId, control: control)
    }

    func refresh(_ visible: [PeerId], run: ([PeerId]) -> Void) {
        let ids = visible.filter { members[$0]?.peer is TelegramUser }
        guard ids != refreshing else { return }
        refreshing = ids
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        run(ids)
    }
}
