import Foundation
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit
import FeatureNavigation
import InputDataUI
import ShortPeerRow

enum ChannelBotAdminLoomLibrary {
    static let rights: [(String, TelegramChatAdminRightsFlags)] = [
        ("changeInfo", .canChangeInfo),
        ("postMessages", .canPostMessages),
        ("editMessages", .canEditMessages),
        ("deleteMessages", .canDeleteMessages),
        ("banUsers", .canBanUsers),
        ("inviteUsers", .canInviteUsers),
        ("pinMessages", .canPinMessages),
        ("addAdmins", .canAddAdmins),
        ("manageCalls", .canManageCalls),
        ("anonymous", .canBeAnonymous),
        ("postStories", .canPostStories),
        ("editStories", .canEditStories),
        ("deleteStories", .canDeleteStories),
        ("manageTopics", .canManageTopics),
        ("welcome", .canManageWelcomeMessages),
        ("manageDirect", .canManageDirect),
    ]

    static func names(_ flags: TelegramChatAdminRightsFlags) -> Value {
        .list(rights.filter { flags.contains($0.1) }.map { .string($0.0) })
    }

    static func flags(_ value: Value) -> TelegramChatAdminRightsFlags {
        let names = Set((value.asList ?? []).map(\.text))
        var flags = TelegramChatAdminRightsFlags()
        for (name, flag) in rights where names.contains(name) {
            flags.insert(flag)
        }
        return flags
    }

    static func setup(peer: Peer, admin: Peer, initial: TelegramChatAdminRightsFlags) -> Value {
        let kind: String
        if let channel = peer as? TelegramChannel {
            switch channel.info {
            case .broadcast:
                kind = "channel"
            case .group:
                kind = channel.flags.contains(.isForum) ? "forum" : "supergroup"
            }
        } else {
            kind = "group"
        }
        let allowed = (peer as? TelegramChannel)?.adminRights?.rights ?? []
        return .record([
            "ready": .bool(true),
            "kind": .string(kind),
            "isGroup": .bool(peer.isGroup || peer.isSupergroup),
            "creator": .bool(peer.groupAccess.isCreator),
            "allowed": names(allowed),
            "rights": names(initial),
            "adminId": .string(String(admin.id.toInt64())),
            "adminTitle": .string(admin.displayTitle),
            "chatTitle": .string(peer.displayTitle),
            "bot": .record(["avatar": .string(LoomPeerAvatars.name(admin.id)), "title": .string(admin.displayTitle)]),
        ])
    }

    static func make(context: any AccountContextProtocol, peer: Peer, admin: Peer, rights: String?) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let initial = ResolvedBotAdminRights(rights ?? "")?.chatAdminRights ?? [.canChangeInfo, .canDeleteMessages, .canBanUsers, .canInviteUsers, .canPinMessages]
        let request = Request(context: context, peerId: peer.id, admin: admin)
        let setup = setup(peer: peer, admin: admin, initial: initial)
        let avatars = LoomPeerAvatars(account: context.account)
        avatars.update([admin])
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("botAdmin.setup") { _, _, update in
            update(setup)
            return {}
        }
        libraries.implementAction("botAdmin.add") { args, call in
            guard args.count >= 3 else { return }
            let rank: String? = args.count > 3 && args[3] != .null ? args[3].text : nil
            request.start(event: args[0].text, isAdmin: args[1].isTruthy, rights: flags(args[2]), rank: rank, call: call)
        }
        libraries.implementAction("channelAdmin.inactiveChannels") { _, _ in
            AppActions.perform(.featureShowInactiveChannels, context, (.upgrade, nil))
        }
        return (libraries, avatars)
    }

    private typealias AddError = (AddGroupMemberError?, AddChannelMemberError?, ConvertGroupToSupergroupError?, UpdateChannelAdminRightsError?)

    private final class Request {
        let context: any AccountContextProtocol
        let admin: Peer
        var peerId: PeerId
        let disposable = MetaDisposable()

        init(context: any AccountContextProtocol, peerId: PeerId, admin: Peer) {
            self.context = context
            self.admin = admin
            self.peerId = peerId
        }

        deinit {
            disposable.dispose()
        }

        func start(event: String, isAdmin: Bool, rights: TelegramChatAdminRightsFlags, rank: String?, call: LoomCall) {
            let context = self.context
            let peerId = self.peerId
            let admin = self.admin
            let signal: Signal<PeerId, AddError>
            if isAdmin {
                let add: (PeerId) -> Signal<PeerId, AddError> = { peerId in
                    context.peerChannelMemberCategoriesContextsManager.updateMemberAdminRights(peerId: peerId, memberId: admin.id, adminRights: .init(rights: rights), rank: rank)
                    |> map { _ in peerId }
                    |> mapError { (nil, nil, nil, $0) }
                }
                if peerId.namespace == Namespaces.Peer.CloudGroup {
                    signal = context.engine.peers.convertGroupToSupergroup(peerId: peerId)
                    |> mapError { (nil, nil, $0, nil) }
                    |> deliverOnMainQueue
                    |> mapToSignal { [weak self] upgradedPeerId in
                        self?.peerId = upgradedPeerId
                        return add(upgradedPeerId)
                    }
                } else {
                    signal = add(peerId)
                }
            } else if peerId.namespace == Namespaces.Peer.CloudGroup {
                signal = context.engine.peers.addGroupMember(peerId: peerId, memberId: admin.id)
                |> mapError { ($0, nil, nil, nil) }
                |> map { peerId }
            } else {
                signal = context.peerChannelMemberCategoriesContextsManager.addMembers(peerId: peerId, memberIds: [admin.id])
                |> map { _ in peerId }
                |> mapError { (nil, $0, nil, nil) }
            }

            var replied = false
            func reply(_ result: [String: Value]) {
                guard !replied else { return }
                replied = true
                call.send(event, [.record(result)])
            }
            let tracked = signal |> afterDisposed {
                DispatchQueue.main.async { reply(["ok": .bool(false)]) }
            }
            disposable.set(showModalProgress(signal: tracked, for: context.window).start(next: { peerId in
                reply(["ok": .bool(true), "peerId": .string(String(peerId.toInt64()))])
            }, error: { error in
                if case .tooManyChannels? = error.2 {
                    reply(["ok": .bool(false), "inactive": .bool(true)])
                    return
                }
                if let error = error.3 {
                    reply(["ok": .bool(false), "rightsError": .string(ChannelAdminLoomLibrary.code(error))])
                } else {
                    reply(["ok": .bool(false), "memberError": .string(ChannelAdminLoomLibrary.code(error.1 ?? .generic))])
                }
            }, completed: {
                if !replied {
                    reply(["ok": .bool(false), "memberError": .string("generic")])
                }
            }))
        }
    }
}
