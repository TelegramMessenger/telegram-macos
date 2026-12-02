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
import PremiumStatusUI
import ShortPeerRow
import StoriesUI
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
        var role: GroupInfoMemberStatus = .member
        var channelParticipant: RenderedChannelParticipant?
        var deletable = false
        var canRemove = false
        var canRestrict = false
        var canPromote = false
        var canEditTag = false
        var record: Value?

        func hasSameRecord(as other: Member) -> Bool {
            peer.isEqual(other.peer)
                && role == other.role
                && presence == other.presence
                && activity?.animation == other.activity?.animation
                && activity?.text == other.activity?.text
                && (story != nil) == (other.story != nil)
                && (channelParticipant != nil) == (other.channelParticipant != nil)
                && deletable == other.deletable
                && canRemove == other.canRemove
                && canRestrict == other.canRestrict
                && canPromote == other.canPromote
                && canEditTag == other.canEditTag
        }

        var badge: (String, AdminBadgeType) {
            switch role {
            case let .creator(rank): return (rank, .owner)
            case let .admin(rank): return (rank, .admin)
            case let .memberTag(rank): return (rank, .none)
            case .member: return ("", .none)
            }
        }

        var canShowTag: Bool { channelParticipant != nil && !badge.0.isEmpty && !canEditTag }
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
        private var recordRemoving: Set<PeerId> = []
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
            var limitPreview = false
            var showMore = false
            if let group = group as? TelegramGroup, let data = input.view.cachedData as? CachedGroupData {
                rows = basicMembers(group, data: data, input: input)
            } else if let channel = group as? TelegramChannel, let data = input.view.cachedData as? CachedChannelData {
                rows = channelMembers(channel, input: input)
                limitPreview = (data.participantsSummary.memberCount ?? 0) > 100
                showMore = limitPreview && (channel.isAdmin || !(data.membersHidden.knownValue?.value ?? false))
            }

            images.update(rows.map(\.peer))
            var nextMembers: [PeerId: Member] = [:]
            nextMembers.reserveCapacity(rows.count)
            let records = rows.map { row -> Value in
                let id = row.peer.id
                let enabled = !removing.contains(id)
                let value: Value
                if sameAppearance, (row.presence == nil || sameTime), enabled == !recordRemoving.contains(id),
                   let previous = members[id], let record = previous.record, row.hasSameRecord(as: previous) {
                    value = record
                } else {
                    value = memberRecord(row, enabled: enabled, palette: palette, timestamp: timestamp)
                }
                if nextMembers[id] == nil {
                    var member = row
                    member.record = value
                    nextMembers[id] = member
                }
                return value
            }
            members = nextMembers
            recordRemoving = removing
            storyControls = storyControls.filter { $0.value.control != nil }
            let card = palette.cardLayout
            return .record([
                "rows": .list(records),
                "editing": .bool(input.editing),
                "limitPreview": .bool(limitPreview),
                "showMore": .bool(showMore),
                "background": color(palette.backgroundColor),
                "text": color(palette.textColor),
                "secondary": color(palette.grayTextColor),
                "border": color(palette.borderColor),
                "accent": color(palette.accentColor),
                "maxWidth": card.map { .double(Double($0.maxWidth)) } ?? .null,
                "horizontalInset": .double(Double(card?.horizontalInset ?? 0)),
                "radius": .double(Double(card?.cornerRadius ?? (theme.colors.listBackground == theme.colors.background ? 0 : 20))),
            ])
        }

        private static func memberActivity(for peer: Peer, _ activity: PeerInputActivity?) -> ChatActivityPresentation? {
            activity.flatMap { ChatActivityPresentation.resolve((peer.id, [(peer, $0)])) }
        }

        private func basicMembers(_ group: TelegramGroup, data: CachedGroupData, input: Input) -> [Member] {
            let accountId = context.peerId
            return (data.participants?.participants ?? []).compactMap { participant -> (GroupParticipant, Member)? in
                guard let peer = input.view.peers[participant.peerId] else { return nil }
                var member = Member(
                    peer: peer, presence: input.view.peerPresences[peer.id] as? TelegramUserPresence,
                    activity: Self.memberActivity(for: peer, input.activities[peer.id]), story: input.stories[peer.id]
                )
                if group.groupAccess.highlightAdmins {
                    switch participant {
                    case .creator: member.role = .creator(rank: L.chat.ownerBadge)
                    case .admin: member.role = .admin(rank: L.chat.adminBadge)
                    case .member: break
                    }
                }
                member.deletable = group.canRemoveParticipant(participant) || (participant.invitedBy == accountId && peer.id != accountId)
                if peer.id != accountId {
                    switch (group.role, participant) {
                    case (.creator, _), (.admin, .member): member.canRemove = true
                    case let (.member, .member(_, invitedBy, _, _)): member.canRemove = invitedBy == accountId
                    default: break
                    }
                }
                return (participant, member)
            }.sorted { lhs, rhs in
                precedes(lhs.1, rhs.1) ?? (lhs.0 < rhs.0)
            }.map(\.1)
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
                member.canEditTag = (peer.id == accountId && channel.hasPermission(.editRank)) || channel.hasPermission(.manageRanks)
                member.deletable = channel.canRemoveParticipant(participant.participant, accountId: accountId)
                switch participant.participant {
                case let .creator(_, _, rank):
                    if channel.groupAccess.highlightAdmins { member.role = .creator(rank: rank ?? L.chat.ownerBadge) }
                case let .member(_, _, admin, _, rank, _):
                    if channel.groupAccess.highlightAdmins {
                        if admin != nil {
                            member.role = .admin(rank: rank ?? L.chat.adminBadge)
                        } else if let rank, !rank.isEmpty {
                            member.role = .memberTag(rank: rank)
                        }
                    }
                    if peer.id != accountId {
                        member.canPromote = admin == nil && channel.hasPermission(.addAdmins)
                        member.canRestrict = channel.hasPermission(.banMembers)
                            && (admin == nil || admin?.promotedBy == accountId || channel.flags.contains(.isCreator))
                        member.canRemove = member.canRestrict
                    }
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

        private func memberRecord(_ member: Member, enabled: Bool, palette: PeerInfoRowTheme, timestamp: Int32) -> Value {
            let peer = member.peer
            let id = String(peer.id.toInt64())
            let (rank, badge) = member.badge
            let rankColor: NSColor
            switch badge {
            case .owner: rankColor = premiumGradient[1]
            case .admin: rankColor = theme.colors.greenUI
            default: rankColor = palette.grayTextColor
            }

            let status: String
            let statusColor: NSColor
            if let user = peer as? TelegramUser, let bot = user.botInfo {
                let access = bot.flags.contains(.hasAccessToChatHistory) || badge != .none
                status = access ? L.peerInfo.botStatusHasAccess : L.peerInfo.botStatusHasNoAccess
                statusColor = palette.grayTextColor
            } else if let presence = member.presence {
                (status, _, statusColor) = userPresenceText(
                    presence, timeDifference: context.timeDifference, relativeTo: timestamp, customTheme: profileTheme.map { UserPresenceColors(grayTextColor: $0.grayTextColor, accentColor: $0.accentColor) }
                )
            } else {
                status = L.peer.statusRecently
                statusColor = palette.grayTextColor
            }

            return .record([
                "id": .string(id), "title": .string(peer.displayTitle), "avatar": .string(LoomPeerAvatars.name(peer.id)),
                "status": .string(status), "statusColor": color(statusColor), "enabled": .bool(enabled),
                "deletable": .bool(member.deletable), "editTag": .bool(member.canEditTag), "tagInfo": .bool(member.canShowTag),
                "rank": .string(rank), "rankColor": color(rankColor), "rankPill": .bool(badge != .none),
                "mark": .string(PremiumStatusControl.hasControl(peer, left: false) ? "peerStatus:\(id)" : ""),
                "markWidth": .double(Double(PremiumStatusControl.controlSize(peer, false, left: false)?.width ?? 16)),
                "leftMark": .string(PremiumStatusControl.hasControl(peer, left: true) ? "peerStatus:\(id):left" : ""),
                "leftMarkWidth": .double(Double(PremiumStatusControl.controlSize(peer, false, left: true)?.width ?? 16)),
                "trust": .string(PremiumStatusControl.accessibilityTrustLabel(peer) ?? ""),
                "activity": member.activity.map {
                    .record(["animation": .int($0.animation.rawValue), "text": .string($0.text)])
                } ?? .null,
                "story": .bool(member.story != nil),
                "menu": .list(menu(member)),
            ])
        }

        private func menu(_ member: Member) -> [Value] {
            func item(_ id: String, _ title: String, _ icon: String, destructive: Bool = false) -> Value {
                .record(["id": .string(id), "title": .string(title), "icon": .string(icon), "destructive": .bool(destructive)])
            }
            var items: [Value] = []
            if member.canEditTag { items.append(item("editTag", L.channel.memberEditTag, "menu_tag_rename")) }
            if member.canRestrict { items.append(item("restrict", L.channel.memberRestrict, "menu_restrict")) }
            if member.canPromote { items.append(item("promote", L.channel.memberPromote, "menu_promote")) }
            if member.canRemove {
                if member.channelParticipant != nil { items.append(.record(["separator": .bool(true)])) }
                items.append(item("remove", L.peerInfo.groupMenuDelete, "menu_delete", destructive: true))
            }
            return items
        }

        func perform(_ id: PeerId, _ action: String) {
            guard let member = members[id] else { return }
            let target = origin.restricting(peerId: id)
            let presentation = target.beginPresentation()
            defer { presentation.end() }

            switch action {
            case "profile" where !removing.contains(id) && !(editing && member.deletable):
                PeerInfoController<Context>.push(navigation: context.bindings.rootNavigation(), context: context, peerId: id, analyticsContext: target)
            case "editTag" where member.canEditTag:
                if let participant = member.channelParticipant {
                    PeerInfoAppActions.showChannelParticipantObserved(context, peerId, participant, analyticsContext: target)
                }
            case "tagInfo" where member.canShowTag:
                let (tag, badge) = member.badge
                PeerInfoAppActions.showUserTagInfoObserved(context, tag, member.peer.compactDisplayTitle, group?.compactDisplayTitle ?? "", badge, false, analyticsContext: target)
            case "promote" where member.canPromote:
                if let participant = member.channelParticipant,
                   let controller = LoomScreens.modal("channel.admin", context: context, native: [
                       "peerId": peerId,
                       "adminId": participant.participant.peerId,
                       "initialParticipant": participant.participant,
                       "analyticsContext": target,
                   ]) {
                    showModal(with: controller, for: context.window)
                }
            case "restrict" where member.canRestrict:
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
            case "remove" where !removing.contains(id) && (member.canRemove || (editing && member.deletable)):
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
            StoryModalController<Context>.ShowStories(context: context, isHidden: false, initialId: index, singlePeer: true, analyticsContext: origin)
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
