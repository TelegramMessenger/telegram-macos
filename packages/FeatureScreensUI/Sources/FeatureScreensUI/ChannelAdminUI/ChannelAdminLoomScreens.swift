import AppAnalytics
import InputDataUI
import LoomCore
import LoomAppKit; import FoundationUtils; import TelegramTheme
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

private final class ChannelAdminCallbacks {
    let origin: AnalyticsContext
    let updated: (TelegramChatAdminRights?) -> Void
    let upgraded: (PeerId, @escaping () -> Void) -> Void
    init(origin: AnalyticsContext, updated: @escaping (TelegramChatAdminRights?) -> Void, upgraded: @escaping (PeerId, @escaping () -> Void) -> Void) {
        (self.origin, self.updated, self.upgraded) = (origin, updated, upgraded)
    }
}

public enum ChannelAdminLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("channel.addbot", bundle: .module)
        LoomScreenRegistry.registerScreen("channel.eventfilter", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context, let admins = arguments.native("admins", as: [RenderedChannelParticipant].self) else { return nil }
            let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
            avatars.update(admins.map { $0.peer._asPeer() })
            let records = admins.map { item -> Value in
                var fields = LoomPeerRecord.name(item.peer)
                fields["id"] = .string(String(item.peer.id.toInt64()))
                if case .creator = item.participant { fields["creator"] = .bool(true) }
                return .record(fields)
            }
            var state: [String: Value] = ["model": ["ready": true, "channel": .bool(arguments.native("isChannel") ?? false), "admins": .list(records)]]
            if case let .record(selection)? = arguments.native("selection", as: Value.self) {
                for key in ["events", "expanded", "excludedAdmins"] { state[key] = selection[key] }
            }
            return LoomScreenConfiguration(state: state, images: avatars)
        }
        LoomScreenRegistry.registerScreen("channel.eventlog", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context, let peer = arguments.native("peer", as: EnginePeer.self) else { return nil }
            let host = ChannelEventLogHost(context: context, peer: peer)
            return LoomScreenConfiguration(state: ["isGroup": .bool(host.isGroup)], media: host.media, configure: {
                guard let screen = $0 as? LoomScreenController else { return }
                screen.centerBarFactory = { ChannelEventLogHost.titleBar($0, context: context, peer: peer) }
                _ = screen.hostObject("eventLog") { host }
            })
        }
        LoomScreenRegistry.registerScreen("channel.admins", bundle: .module, requiresAccount: true) { _, arguments in
            guard let peerId = peerId("peerId", in: arguments) else { return nil }
            return LoomScreenConfiguration(state: ["peerId": .string(String(peerId.toInt64()))])
        }
        LoomScreenRegistry.registerScreen("channel.admin", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context, let peerId = Self.peerId("peerId", in: arguments), let adminId = Self.peerId("adminId", in: arguments) else { return nil }
            let initialParticipant = arguments.native("initialParticipant", as: ChannelParticipant.self)
            let inherited = arguments.native("analyticsContext", as: AnalyticsContext.self) ?? Analytics.shared.unresolvedContext()
            let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: inherited).restricting(peerId: adminId).restricting(peerId: initialParticipant?.peerId ?? adminId)
            let updated = arguments.native("updated", as: ((TelegramChatAdminRights?) -> Void).self) ?? { _ in }
            let upgraded = arguments.native("upgradedToSupergroup", as: ((PeerId, @escaping () -> Void) -> Void).self) ?? { _, _ in }
            let callbacks = ChannelAdminCallbacks(origin: origin, updated: updated, upgraded: upgraded)
            var state = participantState(context: context, initialParticipant: initialParticipant)
            state["peerId"] = .string(String(peerId.toInt64()))
            state["adminId"] = .string(String(adminId.toInt64()))
            return LoomScreenConfiguration(state: state, configure: { host in
                guard let screen = host as? LoomScreenController else { return }
                screen.analyticsContext = origin
                screen.hostModal?.analyticsContext = origin
                _ = screen.hostObject("channelAdminCallbacks") { callbacks }
            })
        }
    }

    public static func host(_ context: any AccountContextProtocol) -> (
        openEventLog: (EnginePeer, LoomCall) -> Void,
        openAdmin: (PeerId, PeerId, ChannelParticipant?, LoomCall) -> Void,
        pickCandidate: (PeerId, LoomCall, @escaping (PeerId, ChannelParticipant?) -> Void) -> Void,
        openPrivacyLimited: (PeerId, PeerId, TelegramForbiddenInvitePeer?) -> Void,
        openTwoStep: () -> Void,
        notifyUpdated: (TelegramChatAdminRights?, LoomCall) -> Void,
        notifyUpgraded: (PeerId, LoomCall, @escaping () -> Void) -> Void,
        eventLog: (
            peerId: (LoomCall) -> PeerId?,
            bind: (LoomCall, @escaping () -> Void, @escaping (String) -> Void) -> () -> Void,
            push: (LoomCall, [ChannelAdminEventLogEntry], Bool, Bool, Bool) -> Void,
            setQuery: (LoomCall, String) -> Void,
            latest: (LoomCall) -> Void,
            reveal: (LoomCall, [String], [String]) -> Void,
            openFilters: (LoomCall, [RenderedChannelParticipant], Value) -> Void,
            openPeer: (LoomCall, PeerId) -> Void,
            focusMessage: (LoomCall, Int) -> Void,
            playAudio: (LoomCall) -> Void,
            restoreAudio: (LoomCall) -> Void
        )
    ) {
        let log: (LoomCall) -> ChannelEventLogHost? = { $0.ownerScreen?.hostObject("eventLog") }
        return (
            openEventLog: { peer, call in
                guard let navigation = call.ownerScreen?.navigationController else { return }
                LoomScreens.open("channel.eventlog", context: context, native: ["peer": peer], presentation: .push, navigation: navigation)
            },
            openAdmin: { peerId, adminId, participant, call in
                weak var screenRef = call.ownerScreen
                let upgraded: (PeerId, @escaping () -> Void) -> Void = { upgradedPeerId, f in
                    guard let navigation = screenRef?.navigationController,
                          let chat = AppActions.perform(.chatMakePage, context, (upgradedPeerId, nil)),
                          let admins = LoomScreens.controller("channel.admins", context: context, native: ["peerId": upgradedPeerId]) as? LoomScreenHost else { return }
                    for page in [chat, admins] { page.navigationController = navigation; page.loadViewIfNeeded(navigation.bounds) }
                    _ = (combineLatest(queue: .mainQueue(), chat.ready.get(), admins.ready.get()) |> filter { $0 && $1 } |> take(1)).start(next: { [weak navigation] _ in
                        guard let navigation else { return }
                        navigation.removeUntil(type(of: navigation.empty))
                        for page in [chat, admins] { navigation.stackInsert(page, at: navigation.stack.count) }
                        navigation.to(index: navigation.stack.count - 1)
                        f()
                    })
                }
                var native: [String: Any] = ["peerId": peerId, "adminId": adminId, "upgradedToSupergroup": upgraded]
                if let participant { native["initialParticipant"] = participant }
                LoomScreens.present("channel.admin", context: context, native: native)
            },
            pickCandidate: { peerId, _, picked in
                _ = AppActions.perform(.channelAdminCandidate, context, (peerId, L.admins.addAdmin))?.start(next: { if let (id, p) = $0 { picked(id, p) } })
            },
            openPrivacyLimited: { peerId, adminId, forbidden in
                let state: [String: Value] = ["peerId": .int(Int(peerId.toInt64())), "ids": .list([.int(Int(adminId.toInt64()))])]
                let native: [String: Any] = forbidden.map { ["forbidden": [$0]] } ?? [:]
                LoomScreens.open("invite.privacyLimited", context: context, state: state, native: native, presentation: .modal)
            },
            openTwoStep: {
                let navigation = context.bindings.rootNavigation()
                let reset: () -> Void = { [weak navigation] in navigation?.removeUntil(LoomScreenHost.self) }
                reset()
                LoomScreens.open("settings.twostep", context: context, presentation: .push, navigation: navigation, onResult: { if $0.asString == "resetStack" { reset() } })
            },
            notifyUpdated: { rights, call in
                guard let cb: ChannelAdminCallbacks = call.ownerScreen?.hostObject("channelAdminCallbacks") else { return }
                cb.origin.withPresentation { cb.updated(rights) }
            },
            notifyUpgraded: { peerId, call, completion in
                guard let cb: ChannelAdminCallbacks = call.ownerScreen?.hostObject("channelAdminCallbacks") else { return completion() }
                let target = cb.origin.restricting(peerId: peerId)
                target.withPresentation { cb.upgraded(peerId) { target.withPresentation(completion) } }
            },
            eventLog: (
                peerId: { log($0)?.peer.id },
                bind: { log($0)?.bind(call: $0, loadMore: $1, onStatus: $2) ?? {} },
                push: { log($0)?.push($1, hasMore: $2, initial: $3, complete: $4) },
                setQuery: { log($0)?.setQuery($1) },
                latest: { log($0)?.latest() },
                reveal: { log($0)?.reveal($1, $2) },
                openFilters: { log($0)?.openFilters($1, $2, $0) },
                openPeer: { log($0)?.openPeer($1, $0) },
                focusMessage: { log($0)?.focusMessage($1, $0) },
                playAudio: { log($0)?.playAudio() },
                restoreAudio: { log($0)?.restoreAudio($0) }
            )
        )
    }

    private static func participantState(context: any AccountContextProtocol, initialParticipant: ChannelParticipant?) -> [String: Value] {
        let participant: [String: Value] = switch initialParticipant {
        case let .creator(_, info, _):
            ["kind": "creator", "admin": .bool(info != nil), "rights": adminRightNames(info?.rights.rights), "editable": false]
        case let .member(_, _, adminInfo, _, _, _):
            ["kind": "member", "admin": .bool(adminInfo != nil), "rights": adminRightNames(adminInfo?.rights.rights), "editable": .bool(adminInfo.map { $0.canBeEditedByAccountPeer || $0.promotedBy == context.account.peerId } ?? false)]
        case nil: ["kind": "none", "admin": false, "rights": .null, "editable": false]
        }
        let rank: Value = initialParticipant?.rank.map(Value.string) ?? .null
        return ["participant": .record(participant), "rank": rank, "initialRank": rank, "rankText": .string(initialParticipant?.rank ?? "")]
    }

    private static func peerId(_ key: String, in arguments: LoomScreenArguments) -> PeerId? {
        arguments.native(key, as: PeerId.self)
            ?? arguments.state[key]?.asInt.map { PeerId(Int64($0)) }
            ?? arguments.state[key]?.asString.flatMap(Int64.init).map(PeerId.init)
    }
}
