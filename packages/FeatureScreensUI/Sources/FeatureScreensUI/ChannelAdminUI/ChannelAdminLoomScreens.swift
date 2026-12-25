import AppAnalytics
import InputDataUI
import LoomCore
import FoundationUtils
import TelegramEngineBackend
import TelegramScreenBackend
import TelegramTheme
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

final class ChannelAdminCallbacks: LoomBoundLibrary {
    let origin: AnalyticsContext
    let updated: (TelegramChatAdminRights?) -> Void
    let upgraded: (PeerId, @escaping () -> Void) -> Void
    private let participant: ChannelParticipant?, accountPeerId: PeerId

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.peer(), let adminId = arguments.peer("adminId") else { return nil }
        (participant, accountPeerId) = (arguments.native("initialParticipant"), context.account.peerId)
        origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: arguments.native("analyticsContext") ?? Analytics.shared.unresolvedContext()).restricting(peerId: adminId).restricting(peerId: participant?.peerId ?? adminId)
        updated = arguments.native("updated") ?? { _ in }
        upgraded = arguments.native("upgradedToSupergroup") ?? { _, _ in }
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let fields: [String: Value] = switch participant {
        case let .creator(_, info, _):
            ["kind": "creator", "admin": .bool(info != nil), "rights": AdminRight.value(of: info?.rights.rights), "editable": false]
        case let .member(_, _, adminInfo, _, _, _):
            ["kind": "member", "admin": .bool(adminInfo != nil), "rights": AdminRight.value(of: adminInfo?.rights.rights), "editable": .bool(adminInfo.map { $0.canBeEditedByAccountPeer || $0.promotedBy == accountPeerId } ?? false)]
        case nil: ["kind": "none", "admin": false, "rights": .null, "editable": false]
        }
        let rank: Value = participant?.rank.map(Value.string) ?? .null
        screen.state.merge(["participant": .record(fields), "rank": rank, "initialRank": rank, "rankText": .string(participant?.rank ?? "")]) { $1 }
    }

    func attach(_ screen: LoomScreenController) { origin.apply(to: screen) }
}

public enum ChannelAdminLoomScreens {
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
            bind: (LoomCall) -> () -> Void,
            page: (LoomCall, [ChannelAdminEventLogEntry], Bool, Bool) -> Value,
            messages: (LoomCall, [String], Set<String>, String, String) -> Void,
            menu: (LoomCall, Value) -> Void,
            openFilters: (LoomCall, [RenderedChannelParticipant], Value) -> Void,
            openPeer: (LoomCall, PeerId) -> Void,
            focusMessage: (LoomCall, Int) -> Void,
            playAudio: (LoomCall) -> Void,
            restoreAudio: (LoomCall) -> Void
        )
    ) {
        let log: (LoomCall) -> ChannelEventLogHost? = { $0.host() }
        return (
            openEventLog: { peer, call in
                guard let navigation = call.ownerScreen?.navigationController else { return }
                LoomScreens.open("channel.eventlog", context: context, native: ["peer": peer], presentation: .push, navigation: navigation)
            },
            openAdmin: { peerId, adminId, participant, call in
                weak var screenRef = call.ownerScreen
                let upgraded: (PeerId, @escaping () -> Void) -> Void = { upgradedPeerId, f in
                    guard let navigation = screenRef?.navigationController,
                          let chat = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(upgradedPeerId.toInt64()))]) as? LoomScreenController,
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
                let participants = Atomic<[PeerId: RenderedChannelParticipant]>(value: [:])
                let source: PeerPickerSource = peerId.namespace == Namespaces.Peer.CloudGroup
                    ? .groupMembers(peerId: peerId, participants: participants)
                    : .channelMembers(peerId: peerId, manager: context.peerChannelMemberCategoriesContextsManager, participants: participants)
                _ = LoomPeerPicker.present(window: context.window, context: context, title: L.admins.addAdmin, source: source, limit: 1).start(next: { ids in
                    if let id = ids.first { picked(id, participants.with { $0[id]?.participant }) }
                })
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
                guard let cb: ChannelAdminCallbacks = call.ownerScreen?.host() else { return }
                cb.origin.withPresentation { cb.updated(rights) }
            },
            notifyUpgraded: { peerId, call, completion in
                guard let cb: ChannelAdminCallbacks = call.ownerScreen?.host() else { return completion() }
                let target = cb.origin.restricting(peerId: peerId)
                target.withPresentation { cb.upgraded(peerId) { target.withPresentation(completion) } }
            },
            eventLog: (
                peerId: { log($0)?.peer.id },
                bind: { log($0)?.bind($0) ?? {} },
                page: { log($0)?.page($1, more: $2, complete: $3) ?? .null },
                messages: { log($0)?.messages($1, revealed: $2, query: $3, original: $4) },
                menu: { log($0)?.menu($1, $0) },
                openFilters: { log($0)?.openFilters($1, $2, $0) },
                openPeer: { log($0)?.openPeer($1, $0) },
                focusMessage: { log($0)?.focusMessage($1, $0) },
                playAudio: { log($0)?.playAudio() },
                restoreAudio: { log($0)?.restoreAudio($0) }
            )
        )
    }
}
