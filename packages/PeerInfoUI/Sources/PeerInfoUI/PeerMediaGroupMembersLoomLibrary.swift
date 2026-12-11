import AppAnalytics
import AlertsUI
import AvatarUI
import ChatHistoryModel
import Cocoa
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import PremiumStatusViews
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

enum PeerMediaGroupMembersLoomLibrary {
    struct Input {
        let view: PeerView
        let stories: [PeerId: PeerStoryStats]
        let channelMembers: ChannelMemberListState
        let activities: [PeerId: PeerInputActivity]
        let editing: Bool
        let profileTheme: PeerInfoRowTheme?
    }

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
                && (story != nil) == (other.story != nil)
                && basicParticipant?.invitedBy == other.basicParticipant?.invitedBy
                && (channelParticipant != nil) == (other.channelParticipant != nil)
                && promotedBy == other.promotedBy
                && deletable == other.deletable
        }

        var tagTitle: String {
            if let rank { return rank }
            switch badge {
            case .owner: return L.chat.ownerBadge
            case .admin: return L.chat.adminBadge
            case .none: return ""
            }
        }
    }

    private final class Session<Context: AccountContextProtocol> {
        let context: Context
        let peerId: PeerId
        let origin: AnalyticsContext
        let images: LoomPeerAvatars
        let removal = ValuePromise<Set<PeerId>>([], ignoreRepeated: true)
        let actions = DisposableSet()
        var removing: Set<PeerId> = []
        var control: PeerChannelMemberCategoryControl?
        var members: [PeerId: Member] = [:]
        private var recordAppearance: Appearance?
        private var recordTimestamp: Int32?
        var editing = false
        var group: Peer?
        var profileTheme: PeerInfoRowTheme?
        var storyControls: [PeerId: WeakStoryControl] = [:]
        var refreshing: [PeerId] = []

        init(context: Context, peerId: PeerId, origin: AnalyticsContext) {
            self.context = context
            self.peerId = peerId
            self.origin = origin
            self.images = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        }

        deinit { actions.dispose() }

        func watch(editing: Signal<Bool, NoError>, profileTheme: Signal<PeerInfoRowTheme?, NoError>) -> Signal<Input, NoError> {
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

            let peerView = origin.preservingPresentation(context.account.postbox.peerView(id: peerId))
                |> mapToSignal { [context, origin] view -> Signal<(PeerView, [PeerId: PeerStoryStats]), NoError> in
                    if let peer = peerViewMainPeer(view), origin.restricting(peerId: peer.id).isExcluded {
                        origin.scope?.exclude()
                    }
                    let presentation = origin.beginPresentation()
                    defer { presentation.end() }
                    guard let cached = view.cachedData as? CachedGroupData, let participants = cached.participants else {
                        return .single((view, [:]))
                    }
                    let key: PostboxViewKey = .peerStoryStats(peerIds: Set(participants.participants.map(\.peerId)))
                    return context.account.postbox.combinedView(keys: [key]) |> map {
                        (view, ($0.views[key] as? PeerStoryStatsView)?.storyStats ?? [:])
                    }
                }

            let activity = context.account.peerInputActivities(peerId: .init(peerId: peerId, category: .global))
                |> map { Dictionary($0.map { ($0.0, $0.1) }, uniquingKeysWith: { _, latest in latest }) }
            return origin.preservingPresentation(combineLatest(queue: .mainQueue(), peerView, channelMembers, activity, editing, profileTheme))
                |> map { peers, channel, activities, editing, profileTheme in
                    Input(view: peers.0, stories: peers.1, channelMembers: channel, activities: activities, editing: editing, profileTheme: profileTheme)
                }
        }

        func record(_ input: Input, removing: Set<PeerId>, appearance: Appearance) -> Value {
            let palette = input.profileTheme ?? .initialize(theme)
            let group = peerViewMainPeer(input.view)
            self.group = group
            self.editing = input.editing
            let timestamp = Int32(Date().timeIntervalSince1970)
            let sameAppearance = recordAppearance == appearance && self.profileTheme == input.profileTheme
            let sameTime = recordTimestamp == timestamp
            self.profileTheme = input.profileTheme
            recordAppearance = appearance
            recordTimestamp = timestamp

            var rows: [Member] = []
            var memberCount: Int32?
            var membersHidden: Bool?
            if let group = group as? TelegramGroup, let data = input.view.cachedData as? CachedGroupData {
                rows = basicMembers(group, data: data, input: input)
            } else if let channel = group as? TelegramChannel, let data = input.view.cachedData as? CachedChannelData {
                rows = channelMembers(channel, input: input)
                memberCount = data.participantsSummary.memberCount
                membersHidden = data.membersHidden.knownValue?.value
            }

            images.update(rows.map(\.peer))
            var nextMembers: [PeerId: Member] = [:]
            nextMembers.reserveCapacity(rows.count)
            let records = rows.map { row -> Value in
                let id = row.peer.id
                let value: Value
                if sameAppearance, (row.presence == nil || sameTime),
                   let previous = members[id], let record = previous.record, row.hasSameRecord(as: previous) {
                    value = record
                } else {
                    value = memberRecord(row, timestamp: timestamp)
                }
                if nextMembers[id] == nil {
                    var member = row
                    member.record = value
                    nextMembers[id] = member
                }
                return value
            }
            members = nextMembers
            storyControls = storyControls.filter { $0.value.control != nil }
            let card = palette.cardLayout
            return .record([
                "rows": .list(records),
                "editing": .bool(input.editing),
                "basicGroup": .bool(group is TelegramGroup),
                "basicRole": Self.basicRole(group as? TelegramGroup),
                "channelRights": Self.channelRights(group as? TelegramChannel),
                "accountId": .string(String(context.peerId.toInt64())),
                "memberCount": memberCount.map { .int(Int($0)) } ?? .null,
                "membersHidden": membersHidden.map(Value.bool) ?? .null,
                "isAdmin": .bool((group as? TelegramChannel)?.isAdmin == true),
                "highlightAdmins": .bool(group?.groupAccess.highlightAdmins == true),
                "removing": .record(removing.reduce(into: [:]) { $0[String($1.toInt64())] = .bool(true) }),
                "ownerColor": color(premiumGradient[1]),
                "adminColor": color(theme.colors.greenUI),
                "background": color(palette.backgroundColor),
                "text": color(palette.textColor),
                "secondary": color(palette.grayTextColor),
                "border": color(palette.borderColor),
                "accent": color(palette.accentColor),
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

        private func basicMembers(_ group: TelegramGroup, data: CachedGroupData, input: Input) -> [Member] {
            let accountId = context.peerId
            let participants = (data.participants?.participants ?? []).compactMap { participant -> (GroupParticipant, Member)? in
                guard let peer = input.view.peers[participant.peerId] else { return nil }
                var member = Member(
                    peer: peer, presence: input.view.peerPresences[peer.id] as? TelegramUserPresence,
                    activity: Self.memberActivity(for: peer, input.activities[peer.id]), story: input.stories[peer.id],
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
                return (participant, member)
            }
            if Set(participants.lazy.map { $0.0.peerId }).count != participants.count {
                return participants.sorted { lhs, rhs in
                    precedes(lhs.1, rhs.1) ?? (lhs.0 < rhs.0)
                }.map(\.1)
            }
            return participants.map(\.1)
        }

        private func channelMembers(_ channel: TelegramChannel, input: Input) -> [Member] {
            let accountId = context.peerId
            return input.channelMembers.list.compactMap { participant -> (RenderedChannelParticipant, Member)? in
                let peer = participant.peer._asPeer()
                guard !peer.rawDisplayTitle.isEmpty else { return nil }
                var member = Member(
                    peer: peer, presence: participant.presences[peer.id] as? TelegramUserPresence,
                    activity: Self.memberActivity(for: peer, input.activities[peer.id]), story: input.channelMembers.peerStoryStats[peer.id],
                    channelParticipant: participant
                )
                member.deletable = channel.canRemoveParticipant(participant.participant, accountId: accountId)
                switch participant.participant {
                case let .creator(_, _, rank):
                    member.badge = .owner
                    member.rank = rank
                case let .member(_, _, admin, _, rank, _):
                    member.badge = admin == nil ? .none : .admin
                    member.rank = rank
                    member.promotedBy = admin?.promotedBy
                }
                return (participant, member)
            }.sorted { lhs, rhs in
                precedes(lhs.1, rhs.1) ?? (lhs.0 < rhs.0)
            }.map(\.1)
        }

        private func precedes(_ lhs: Member, _ rhs: Member) -> Bool? {
            if (lhs.activity != nil) != (rhs.activity != nil) { return lhs.activity != nil }
            if let lhsPresence = lhs.presence, let rhsPresence = rhs.presence { return lhsPresence.status > rhsPresence.status }
            if (lhs.presence != nil) != (rhs.presence != nil) { return lhs.presence != nil }
            return nil
        }

        private func memberRecord(_ member: Member, timestamp: Int32) -> Value {
            let peer = member.peer
            let id = String(peer.id.toInt64())
            let role: String
            switch member.badge {
            case .owner: role = "owner"
            case .admin: role = "admin"
            case .none: role = "member"
            }
            let bot = (peer as? TelegramUser)?.botInfo
            let presence = bot == nil ? member.presence.map {
                userPresenceText($0, timeDifference: context.timeDifference, relativeTo: timestamp,
                                 customTheme: profileTheme.map { UserPresenceColors(grayTextColor: $0.grayTextColor, accentColor: $0.accentColor) })
            } : nil
            var fields: LoomRecord = [
                "id": .string(id), "title": .string(peer.displayTitle), "avatar": .string(LoomPeerAvatars.name(peer.id)),
                "presenceText": presence.map { .string($0.0) } ?? .null,
                "presenceColor": presence.map { color($0.2) } ?? .null,
                "botAccess": bot.map { .bool($0.flags.contains(.hasAccessToChatHistory)) } ?? .null,
                "role": .string(role), "rank": member.rank.map(Value.string) ?? .null,
                "channelParticipant": .bool(member.channelParticipant != nil),
                "deletable": .bool(member.deletable),
                "invitedBy": member.basicParticipant.map { .string(String($0.invitedBy.toInt64())) } ?? .null,
                "promotedBy": member.promotedBy.map { .string(String($0.toInt64())) } ?? .null,
                "markWidth": PremiumStatusControl.controlSize(peer, false, left: false).map { .double(Double($0.width)) } ?? .null,
                "leftMarkWidth": PremiumStatusControl.controlSize(peer, false, left: true).map { .double(Double($0.width)) } ?? .null,
                "scam": .bool(peer.isScam), "fake": .bool(peer.isFake), "verified": .bool(peer.isVerified),
                "activity": member.activity.map {
                    .record(["animation": .int($0.animation.rawValue), "text": .string($0.text)])
                } ?? .null,
                "story": .bool(member.story != nil),
            ]
            if member.channelParticipant == nil {
                fields["peerNumber"] = .int(Int(peer.id.id._internalGetInt64Value()))
                fields["joinedAt"] = member.joinedAt.map { .int(Int($0)) } ?? .null
                if let status = member.presence?.status {
                    switch status {
                    case let .present(until):
                        fields["presence"] = .string("present")
                        fields["until"] = .int(Int(until))
                    case .recently: fields["presence"] = .string("recently")
                    case .lastWeek: fields["presence"] = .string("lastWeek")
                    case .lastMonth: fields["presence"] = .string("lastMonth")
                    case .none: fields["presence"] = .string("none")
                    }
                }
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

        func perform(_ id: PeerId, _ action: String) {
            guard let member = members[id] else { return }
            let target = origin.restricting(peerId: id)
            let presentation = target.beginPresentation()
            defer { presentation.end() }

            switch action {
            case "profile" where !removing.contains(id) && !(editing && member.deletable):
                PeerInfoController<Context>.push(navigation: context.bindings.rootNavigation(), context: context, peerId: id, analyticsContext: target)
            case "editTag" where canEditTag(member):
                if let participant = member.channelParticipant {
                    PeerInfoAppActions.showChannelParticipantObserved(context, peerId, participant, analyticsContext: target)
                }
            case "tagInfo" where member.channelParticipant != nil && group?.groupAccess.highlightAdmins == true && !canEditTag(member):
                let tag = member.tagTitle
                guard !tag.isEmpty else { return }
                PeerInfoAppActions.showUserTagInfoObserved(context, tag, member.peer.compactDisplayTitle, group?.compactDisplayTitle ?? "", member.badge, false, analyticsContext: target)
            case "promote" where canPromote(member):
                if let participant = member.channelParticipant,
                   let controller = LoomScreens.modal("channel.admin", context: context, native: [
                       "peerId": peerId,
                       "adminId": participant.participant.peerId,
                       "initialParticipant": participant.participant,
                       "analyticsContext": target,
                   ]) {
                    showModal(with: controller, for: context.window)
                }
            case "restrict" where canRestrict(member):
                if let participant = member.channelParticipant {
                    let updated: (TelegramChatBannedRights) -> Void = { [context, peerId] rights in
                        _ = target.preservingPresentation(context.peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(
                            peerId: peerId, memberId: participant.participant.peerId, bannedRights: rights
                        )).start()
                    }
                    if let controller = LoomScreens.modal("peer.restricted", context: context, native: [
                        "peerId": peerId,
                        "memberId": participant.participant.peerId,
                        "initialParticipant": participant.participant,
                        "analyticsContext": target,
                        "updated": updated,
                    ]) {
                        showModal(with: controller, for: context.window)
                    }
                }
            case "remove" where !removing.contains(id) && (canRemove(member) || (editing && member.deletable)):
                remove(id, origin: target)
            case "story" where member.story != nil:
                openStory(id)
            default:
                break
            }
        }

        private func remove(_ id: PeerId, origin: AnalyticsContext) {
            removing.insert(id)
            removal.set(removing)
            let request = peerId.namespace == Namespaces.Peer.CloudChannel
                ? context.peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(
                    peerId: peerId, memberId: id, bannedRights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: Int32.max)
                )
                : context.engine.peers.removePeerMember(peerId: peerId, memberId: id)
                    |> deliverOnMainQueue
                    |> `catch` { [weak window = context.window] _ -> Signal<Void, NoError> in
                        if let window {
                            alert(for: window, info: L.unscoped.unknownError)
                        }
                        return .complete()
                    }
            let excluding = context.account.postbox.loadedPeerWithId(id)
                |> deliverOnMainQueue
                |> mapToSignal { peer -> Signal<Void, NoError> in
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

        private func openStory(_ id: PeerId) {
            let index = StoryInitialIndex(peerId: id, id: nil, messageId: nil, takeControl: { [weak self] id, _, _ in
                self?.storyControls[id]?.control
            }, setProgress: { [weak self] status in
                self?.storyControls[id]?.media?.setProgress(status)
            })
            PeerInfoUIHooks.shared.showStories(context, index, origin)
        }

        func refreshStories(_ value: Value) {
            guard case let .list(rows) = value else { return }
            let ids = rows.compactMap { row -> PeerId? in
                guard let rawId = Int64(row.text) else { return nil }
                let id = PeerId(rawId)
                return members[id]?.peer is TelegramUser ? id : nil
            }
            guard ids != refreshing else { return }
            refreshing = ids
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            context.account.viewTracker.refreshStoryStatsForPeerIds(peerIds: ids)
        }

        func makeMedia(_ element: Element, changed: @escaping (Value) -> Void) -> LoomNativeControl? {
            let parts = element.style.image.split(separator: ":")
            guard parts.count == 2, let packed = Int64(parts[1]) else { return nil }
            let id = PeerId(packed)
            switch parts[0] {
            case "groupMemberStory":
                let media = StoryMedia(account: context.account, member: { [weak self] in self?.members[id] }, changed: changed)
                storyControls[id] = WeakStoryControl(media)
                return media
            case "groupMemberActivity":
                return ActivityMedia { [weak self] in
                    guard let self, let member = self.members[id], let activity = member.activity else { return nil }
                    let colors = self.profileTheme ?? .initialize(theme)
                    return (activity, colors.accentColor, colors.backgroundColor)
                }
            default:
                return nil
            }
        }
    }

    private final class WeakStoryControl {
        weak var media: StoryMedia?
        var control: AvatarStoryControl? { media?.avatar }

        init(_ media: StoryMedia) { self.media = media }
    }

    private final class StoryMedia: LoomNativeControl {
        let avatar = AvatarStoryControl(font: .avatar(.text), size: NSMakeSize(36, 36))
        var view: NSView { avatar }
        private let account: Account
        private let member: () -> Member?
        private var peer: Peer?
        private var story: PeerStoryStats?
        private var appearance: Appearance?
        private let progress = MetaDisposable()

        init(account: Account, member: @escaping () -> Member?, changed: @escaping (Value) -> Void) {
            self.account = account
            self.member = member
            avatar.set(handler: { _ in changed(.bool(true)) }, for: .Click)
            avatar.scaleOnClick = true
        }

        func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
            guard let member = member(), let story = member.story else { return }
            avatar.alphaValue = CGFloat(element.style.opacity)
            let updatedPeer = peer?.isEqual(member.peer) != true
            if updatedPeer || self.story != story || appearance != appAppearance {
                peer = member.peer
                self.story = story
                appearance = appAppearance
                let size = NSMakeSize(36, 36)
                avatar.update(
                    component: .init(story: story.subscriptionItem(member.peer), presentation: theme),
                    availableSize: size.bounds.insetBy(dx: 3, dy: 3).size,
                    transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
                )
                if updatedPeer {
                    avatar.setPeer(account: account, peer: member.peer, size: size)
                }
            }
        }

        func setProgress(_ signal: Signal<Never, NoError>) { progress.set(avatar.pushLoadingStatus(signal: signal)) }

        deinit { progress.dispose() }
    }

    private final class ActivityMedia: LoomNativeControl {
        private struct Caption: Equatable {
            let animation: ChatActivityAnimation
            let text: String
            let theme: ActivitiesTheme
            let appearance: ObjectIdentifier
            let width: CGFloat
            let font: NSFont
        }

        private let activityView = GroupMemberActivityView()
        private let activity: () -> (ChatActivityPresentation, NSColor, NSColor)?
        private var current: Caption?
        var view: NSView { activityView }

        init(activity: @escaping () -> (ChatActivityPresentation, NSColor, NSColor)?) {
            self.activity = activity
            activityView.isEventLess = true
        }

        func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
            guard let (activity, foreground, background) = activity() else { return }
            let caption = Caption(animation: activity.animation, text: activity.text,
                                  theme: theme.activity(key: 4, foregroundColor: foreground, backgroundColor: background),
                                  appearance: ObjectIdentifier(theme),
                                  width: max(element.frame.width, 1), font: .normal(.text))
            guard current != caption else { return }
            current = caption
            activityView.update(activity: activity, width: caption.width, font: caption.font, theme: caption.theme)
        }
    }

    private static func color(_ color: NSColor) -> Value {
        let argb = color.argb
        return .string(String(format: "#%08x", (argb << 8) | (argb >> 24)))
    }

    static func make<Context: AccountContextProtocol>(
        context: Context, peerId: PeerId, editing: Signal<Bool, NoError>,
        profileTheme: Signal<PeerInfoRowTheme?, NoError>, analyticsContext: AnalyticsContext,
        fixture: Signal<Input, NoError>? = nil, fixtureRemoving: Set<PeerId> = []
    ) -> (libraries: LoomLibraries, images: LoomPeerAvatars, media: LoomNativeControlFactory, observeVisible: (Value) -> Void) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext)
        let session = Session(context: context, peerId: peerId, origin: origin)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("groupMembers.state") { _, _, update in
            let input = fixture ?? session.watch(editing: editing, profileTheme: profileTheme)
            let disposable = (combineLatest(input, session.removal.get(), appearanceSignal) |> deliverOnMainQueue).start(next: { input, removing, appearance in
                update(session.record(input, removing: removing.union(fixtureRemoving), appearance: appearance))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("groupMembers.perform") { args, _ in
            guard fixture == nil, args.count == 2, let id = Int64(args[0].text) else { return }
            session.perform(PeerId(id), args[1].text)
        }
        libraries.implementAction("groupMembers.loadMore") { _, _ in
            guard let control = session.control else { return }
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            context.peerChannelMemberCategoriesContextsManager.loadMore(peerId: peerId, control: control)
        }
        return (libraries, session.images, session.makeMedia, { value in
            if fixture == nil { session.refreshStories(value) }
        })
    }
}
