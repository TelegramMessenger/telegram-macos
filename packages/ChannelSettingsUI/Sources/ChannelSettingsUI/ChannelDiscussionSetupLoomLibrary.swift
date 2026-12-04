import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import TelegramTheme
import InputDataUI
import ShortPeerRow
import ChatUI
import LoomCore
import LoomTelegram

enum ChannelDiscussionSetupLoomLibrary {
    private final class Requests {
        let link = MetaDisposable()
        let create = MetaDisposable()

        deinit {
            link.dispose()
            create.dispose()
        }
    }

    private struct LinkFailure {
        let reason: String
        let group: PeerId?

        static func update(_ error: ChannelDiscussionGroupError, group: PeerId?) -> LinkFailure {
            switch error {
            case .groupHistoryIsCurrentlyPrivate:
                return LinkFailure(reason: "privateHistory", group: group)
            case .hasNotPermissions:
                return LinkFailure(reason: "noPermission", group: group)
            default:
                return LinkFailure(reason: "error", group: group)
            }
        }
    }

    static func linkedRecord(_ peer: Peer?, canUnlink: Bool) -> Value {
        .record([
            "id": .string(peer.map { String($0.id.toInt64()) } ?? ""),
            "channel": .bool(peer?.isChannel == true),
            "canUnlink": .bool(canUnlink)
        ])
    }

    static func wordPrefix(title: String, query: String) -> Bool {
        let title = title.lowercased()
        let query = query.lowercased()
        return title.hasPrefix(query) || title.components(separatedBy: " ").contains { $0.hasPrefix(query) }
    }

    static func make(context: any AccountContextProtocol, peer: Peer) -> (LoomLibraries, LoomPeerAvatars) {
        let libraries = LoomLibraries([LoomTelegramLibraries.discussion])
        let avatars = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let requests = Requests()

        libraries.implementSource("discussion.available") { [weak context] _, _, update in
            guard let context, peer.isChannel else {
                update(.list([]))
                return {}
            }
            let disposable = (context.engine.peers.availableGroupsForChannelDiscussion() |> deliverOnMainQueue).start(next: { groups in
                let peers = groups.map { $0._asPeer() }
                avatars.update(peers)
                update(.list(peers.map { .string(String($0.id.toInt64())) }))
            })
            return { disposable.dispose() }
        }

        libraries.implementSource("discussion.linked") { [weak context] _, _, update in
            guard let context else { return {} }
            let disposable = (context.account.postbox.peerView(id: peer.id) |> deliverOnMainQueue).start(next: { view in
                let linkedId = (view.cachedData as? CachedChannelData)?.linkedDiscussionPeerId.peerId
                let linked = linkedId.flatMap { view.peers[$0] }
                if let linked {
                    avatars.update([linked])
                }
                let permissionPeer = (linked as? TelegramChannel).flatMap { $0.isChannel ? $0 : nil } ?? (peerViewMainPeer(view) as? TelegramChannel)
                update(linkedRecord(linked, canUnlink: permissionPeer?.hasPermission(.pinMessages) ?? false))
            })
            return { disposable.dispose() }
        }

        libraries.implement("discussion.wordPrefix") { args in
            .bool(wordPrefix(title: args[0].text, query: args[1].text))
        }

        libraries.implementAction("discussion.confirmLink") { [weak context] args, call in
            guard let context, let id = Int64(args[0].text), let group = avatars.peer(PeerId(id)) else { return }
            guard let modal = DiscussionSetModalController(context: context, channel: peer, group: group, onResult: { result in
                guard result == .bool(true) else { return }
                call.send("linkAccepted", [.string(String(id))])
            }) else { return }
            showModal(with: modal, for: context.window)
        }

        libraries.implementAction("discussion.createGroup") { [weak context] args, call in
            guard let context else { return }
            let navigation = context.bindings.rootNavigation()
            let discussion = navigation.controller
            let created = AppActions.perform(.featureCreateSupergroup, context, args[0].text) ?? .single(nil)
            let result = created |> filter { $0 != nil } |> take(1) |> deliverOnMainQueue
            requests.create.set(result.start(next: { [weak discussion, weak navigation] id in
                guard let id, let discussion, navigation?.previousController === discussion else { return }
                call.send("groupCreated", [.string(String(id.toInt64()))])
            }))
        }

        libraries.implementAction("discussion.setLink") { [weak context] args, call in
            guard let context, let rawChannelId = Int64(args[0].text) else { return }
            let channel = PeerId(rawChannelId)
            let group = Int64(args[1].text).map { PeerId($0) }
            let signal = setLink(context: context, channel: channel, group: group, makeHistoryVisible: args[2].isTruthy)
            requests.link.set(showModalProgress(signal: signal |> deliverOnMainQueue, for: context.window).start(next: { applied in
                call.send("linkFinished", [.string(applied ? "applied" : "unchanged"), args[0], args[1]])
            }, error: { failure in
                call.send("linkFinished", [.string(failure.reason), args[0], .string(failure.group.map { String($0.toInt64()) } ?? "")])
            }))
        }

        libraries.implementAction("discussion.inactiveChannels") { [weak context] _, _ in
            guard let context else { return }
            AppActions.perform(.featureShowInactiveChannels, context, (.upgrade, nil))
        }

        libraries.implementAction("discussion.openLinkedChat") { [weak context] args, _ in
            guard let context, let id = Int64(args[0].text) else { return }
            pushChat(context, peerId: PeerId(id))
        }

        return (libraries, avatars)
    }

    private static func pushChat<Context: AccountContextProtocol>(_ context: Context, peerId: PeerId) {
        context.bindings.rootNavigation().push(ChatAdditionController(context: context, chatLocation: .peer(peerId)))
    }

    private static func setLink(context: any AccountContextProtocol, channel: PeerId, group: PeerId?, makeHistoryVisible: Bool) -> Signal<Bool, LinkFailure> {
        func update(_ group: PeerId?) -> Signal<Bool, LinkFailure> {
            context.engine.peers.updateGroupDiscussionForChannel(channelId: channel, groupId: group)
                |> mapError { LinkFailure.update($0, group: group) }
        }

        if let group, group.namespace == Namespaces.Peer.CloudGroup {
            return context.engine.peers.convertGroupToSupergroup(peerId: group)
                |> mapError { error -> LinkFailure in
                    switch error {
                    case .tooManyChannels:
                        return LinkFailure(reason: "channelLimit", group: group)
                    case .generic:
                        return LinkFailure(reason: "error", group: group)
                    }
                }
                |> mapToSignal { update($0) }
        }
        if makeHistoryVisible, let group {
            return context.engine.peers.updateChannelHistoryAvailabilitySettingsInteractively(peerId: group, historyAvailableForNewMembers: true)
                |> mapError { error -> LinkFailure in
                    switch error {
                    case .generic:
                        return LinkFailure(reason: "error", group: group)
                    case .hasNotPermissions:
                        return LinkFailure(reason: "noPermission", group: group)
                    }
                }
                |> mapToSignal { _ in update(group) }
        }
        return update(group)
    }
}
