import Cocoa
import AlertsUI
import ChatHistoryModel
import InputDataUI
import Localization
import LocalAnimations
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SelectPeersUI
import ShortPeerRow
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

struct ChannelMembersConfiguration {
    
    let hidden_members_group_size_min: Int32
    
    static func with(appConfiguration: AppConfiguration) -> ChannelMembersConfiguration {
        if let data = appConfiguration.data, let rawType = data["hidden_members_group_size_min"] as? String, let value = Int32(rawType) {
            return .init(hidden_members_group_size_min: value)
        } else {
            return .init(hidden_members_group_size_min: 1)
        }
    }
}

private struct AddMembersResult {
    let success: [PeerId]
    let failed: [(PeerId, AddChannelMemberError)]
}

enum ChannelMembersLoomLibrary {
    private final class Store {
        var removing: PeerId?
        var refresh: (() -> Void)?
        var loadMore: PeerChannelMemberCategoryControl?
        var participants: [PeerId: RenderedChannelParticipant] = [:]
        let remove = MetaDisposable()
        let actions = DisposableSet()
        deinit {
            remove.dispose()
            actions.dispose()
        }
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.members])
        let images = LoomPeerAvatars(account: context.account)
        let store = Store()
        let manager = context.peerChannelMemberCategoriesContextsManager

        libraries.implementSource("members.state") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.images = images
            }
            let peers = Promise<[RenderedChannelParticipant]?>(nil)
            let contacts = Promise<[RenderedChannelParticipant]?>(nil)
            let (contactsDisposable, _) = manager.contacts(peerId: peerId, updated: { state in
                contacts.set(.single(state.list))
            })
            let (recentDisposable, control) = manager.recent(peerId: peerId, updated: { state in
                peers.set(.single(state.list))
            })
            store.loadMore = control
            let removing = ValuePromise<PeerId?>(store.removing, ignoreRepeated: false)
            store.refresh = { removing.set(store.removing) }
            let disposable = (combineLatest(context.account.viewTracker.peerView(peerId), peers.get(), contacts.get(), removing.get()) |> deliverOnMainQueue).start(next: { view, participants, contacts, removingId in
                guard let participants, let contacts else {
                    update(.record(["ready": .bool(false), "isChannel": .bool(true), "canAdd": .bool(false), "hideMembers": .null, "contacts": .list([]), "others": .list([])]))
                    return
                }
                guard let channel = peerViewMainPeer(view) as? TelegramChannel else {
                    update(.record(["ready": .bool(true), "isChannel": .bool(true), "canAdd": .bool(false), "hideMembers": .null, "contacts": .list([]), "others": .list([])]))
                    return
                }
                let others = participants.filter { value in !contacts.contains(where: { $0.peer.id == value.peer.id }) }
                for participant in contacts + others {
                    store.participants[participant.peer.id] = participant
                }
                images.update((contacts + others).map { $0.peer._asPeer() })
                var hideMembers: Value = .null
                let configuration = ChannelMembersConfiguration.with(appConfiguration: context.appConfiguration)
                if channel.groupAccess.canAddMembers, !channel.isChannel, let cachedData = view.cachedData as? CachedChannelData, let value = cachedData.membersHidden.knownValue?.value {
                    if (cachedData.participantsSummary.memberCount ?? 1) >= configuration.hidden_members_group_size_min {
                        hideMembers = .bool(value)
                    }
                }
                let row: (RenderedChannelParticipant) -> Value = { participant in
                    record(participant, channel: channel, context: context, removing: removingId == participant.peer.id)
                }
                update(.record([
                    "ready": .bool(true),
                    "isChannel": .bool(channel.isChannel),
                    "canAdd": .bool(channel.hasPermission(.inviteMembers)),
                    "hideMembers": hideMembers,
                    "contacts": .list(contacts.sorted(by: <).map(row)),
                    "others": .list(others.sorted(by: <).map(row)),
                ]))
            })
            return {
                disposable.dispose()
                contactsDisposable.dispose()
                recentDisposable.dispose()
            }
        }

        let openMemberInfo: (Peer, LoomView?) -> Void = { peer, view in
            guard let view, let navigation = LoomScreenController.owner(of: view)?.navigationController else { return }
            if let controller = AppActions.perform(.peerModerationMakePeerInfoController, context, peer) {
                navigation.push(controller)
            }
        }

        libraries.implementAction("members.loadMore") { _, _ in
            if let control = store.loadMore {
                manager.loadMore(peerId: peerId, control: control)
            }
        }
        libraries.implementAction("members.toggleHideMembers") { args, _ in
            store.actions.add(context.engine.peers.updateChannelMembersHidden(peerId: peerId, value: args[0].isTruthy).start())
        }
        libraries.implementAction("members.remove") { args, _ in
            guard let id = Int64(args[0].text) else { return }
            let memberId = PeerId(id)
            store.removing = memberId
            store.refresh?()
            store.remove.set((manager.updateMemberBannedRights(peerId: peerId, memberId: memberId, bannedRights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: 0)) |> deliverOnMainQueue).start(completed: {
                store.removing = nil
                store.refresh?()
            }))
        }
        libraries.implementAction("members.openInfo") { args, call in
            guard let id = Int64(args[0].text), let participant = store.participants[PeerId(id)] else { return }
            openMemberInfo(participant.peer._asPeer(), call.origin as? LoomView)
        }
        libraries.implementAction("members.editTag") { args, _ in
            guard let id = Int64(args[0].text), let participant = store.participants[PeerId(id)] else { return }
            if let controller = ChannelParticipantController(context: context, peerId: peerId, participant: participant) {
                showModal(with: controller, for: context.window)
            }
        }
        libraries.implementAction("members.add") { _, _ in
            let actionsDisposable = store.actions

            
            
            let signal = selectModalPeers(window: context.window, context: context, title: L.channelMembers.selectTitle, settings: [.contacts, .remote, .excludeBots]) |> mapToSignal { memberIds -> Signal<AddMembersResult, NoError> in
                return showModalProgress(signal: context.peerChannelMemberCategoriesContextsManager.addMembersAllowPartial(peerId: peerId, memberIds: memberIds), for: context.window) |> map { failed -> AddMembersResult in
                    let success = memberIds.filter { memberId in
                        return !failed.contains(where: { $0.0 == memberId })
                    }
                    return .init(success: success, failed: failed)
                }
            } |> deliverOnMainQueue
            
            actionsDisposable.add(signal.start(next: { result in
                
                var forbidden: [TelegramForbiddenInvitePeer] = []
                
                for (_, failed) in result.failed {
                    switch failed {
                    case let .restricted(peer):
                        if let peer {
                            forbidden.append(peer)
                        }
                    default:
                        break
                    }
                }
                
                let failed = result.failed.filter {
                    switch $0.1 {
                    case .notMutualContact, .limitExceeded, .tooMuchJoined, .generic, .kicked, .restricted:
                        return true
                    default:
                        return false
                    }
                }
                let botFailed = result.failed.filter {
                    switch $0.1 {
                    case .bot:
                        return true
                    default:
                        return false
                    }
                }
                                
                if !failed.isEmpty {
                    LoomScreens.open("invite.privacyLimited", context: context, state: ["peerId": .int(Int(peerId.toInt64())), "ids": .list(failed.map { .int(Int($0.0.toInt64())) })], native: ["forbidden": forbidden], presentation: .modal)
                } else if let first = botFailed.first {
                    if case let .bot(memberId) = first.1 {
                        let _ = (context.account.postbox.transaction { transaction in
                            return transaction.getPeer(peerId)
                            }
                            |> deliverOnMainQueue).start(next: { peer in
                                guard let peer = peer as? TelegramChannel else {
                                    alert(for: context.window, info: L.unscoped.unknownError)
                                    return
                                }
                                if peer.hasPermission(.addAdmins) {
                                    verifyAlert_button(for: context.window, information: L.channel.addBotErrorHaveRights, ok: L.channel.addBotAsAdmin, successHandler: { _ in
                                        if let controller = LoomScreens.modal("channel.admin", context: context, native: ["peerId": peerId, "adminId": memberId]) { showModal(with: controller, for: context.window) }
                                    })
                                } else {
                                    alert(for: context.window, info: L.channel.addBotErrorHaveRights)
                                }
                            })
                    }
                }
                
            }, completed: {
            }))
        }
        libraries.implementAction("members.search") { _, call in
            weak var origin = call.origin as? LoomView
            let behavior = SelectChannelMembersBehavior(peerId: peerId, peerChannelMemberContextsManager: manager, limit: 1, settings: [])
            behavior.contextMenuItems = { [weak behavior] peer, closeSearch in
                if let participant = behavior?.participants[peer.id] {
                    return contextMenuItems(participant, context: context, peerId: peerId, beforeAction: closeSearch, store: store, openInfo: { peer in
                        openMemberInfo(peer, origin)
                    })
                }
                return .single([ContextMenuItem(L.chat.contextPeerOpenInfo, handler: {
                    closeSearch()
                    openMemberInfo(peer, origin)
                }, itemImage: MenuAnimation.menu_open_profile.value)])
            }
            _ = (selectModalPeers(window: context.window, context: context, title: L.selectPeers.titleSearchMembers, behavior: behavior) |> deliverOnMainQueue |> map { $0.first }).start(next: { selectedPeerId in
                guard let selectedPeerId else { return }
                _ = (context.account.postbox.loadedPeerWithId(selectedPeerId) |> deliverOnMainQueue).start(next: { peer in
                    openMemberInfo(peer, origin)
                })
            })
        }
        return libraries
    }

    private static func record(_ participant: RenderedChannelParticipant, channel: TelegramChannel, context: any AccountContextProtocol, removing: Bool) -> Value {
        let label: String
        var labelColor = ""
        switch participant.participant {
        case let .creator(_, _, rank):
            label = rank ?? L.chat.ownerBadge
            let owner = premiumGradient[1].usingColorSpace(.sRGB) ?? premiumGradient[1]
            labelColor = String(format: "#%02x%02x%02x", Int(owner.redComponent * 255), Int(owner.greenComponent * 255), Int(owner.blueComponent * 255))
        case let .member(_, _, adminInfo, _, rank, _):
            if adminInfo != nil {
                label = rank ?? L.chat.adminBadge
                labelColor = "green"
            } else {
                label = rank ?? ""
            }
        }
        var status = ""
        if let presence = participant.presences[participant.peer.id] as? TelegramUserPresence {
            let timestamp = CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970
            (status, _, _) = userPresenceText(presence, timeDifference: context.timeDifference, relativeTo: Int32(timestamp))
        } else if let peer = participant.peer._asPeer() as? TelegramUser, peer.botInfo != nil {
            status = L.presence.bot
        }
        let editTag = !channel.isChannel && (channel.hasPermission(.manageRanks) || (participant.peer.id == context.peerId && channel.hasPermission(.editRank)))
        return .record([
            "id": .string(String(participant.peer.id.toInt64())),
            "title": .string(participant.peer._asPeer().displayTitle),
            "avatar": .string(LoomPeerAvatars.name(participant.peer.id)),
            "status": .string(status),
            "label": .string(label),
            "labelColor": .string(labelColor),
            "removable": .bool(channel.canRemoveParticipant(participant.participant, accountId: context.peerId)),
            "editTag": .bool(editTag),
            "removing": .bool(removing),
        ])
    }

    private static func contextMenuItems(_ participant: RenderedChannelParticipant, context: any AccountContextProtocol, peerId: PeerId, beforeAction: @escaping () -> Void, store: Store, openInfo: @escaping (Peer) -> Void) -> Signal<[ContextMenuItem], NoError> {
        return context.account.postbox.loadedPeerWithId(peerId)
            |> take(1)
            |> deliverOnMainQueue
            |> map { peer in
                var items: [ContextMenuItem] = []
                let channel = peer as? TelegramChannel
                if let channel, !channel.isChannel, channel.hasPermission(.manageRanks) || (participant.peer.id == context.peerId && channel.hasPermission(.editRank)) {
                    items.append(ContextMenuItem(L.channel.memberEditTag, handler: {
                        beforeAction()
                        if let controller = ChannelParticipantController(context: context, peerId: peerId, participant: participant) {
                            showModal(with: controller, for: context.window)
                        }
                    }, itemImage: MenuAnimation.menu_tag_rename.value))
                }
                items.append(ContextMenuItem(L.chat.contextPeerOpenInfo, handler: {
                    beforeAction()
                    openInfo(participant.peer._asPeer())
                }, itemImage: MenuAnimation.menu_open_profile.value))
                if let channel, channel.canRemoveParticipant(participant.participant, accountId: context.peerId) {
                    items.append(ContextSeparatorItem())
                    items.append(ContextMenuItem(L.confirm.delete, handler: {
                        beforeAction()
                        let memberId = participant.peer.id
                        store.removing = memberId
                        store.refresh?()
                        store.remove.set((context.peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(peerId: peerId, memberId: memberId, bannedRights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: 0)) |> deliverOnMainQueue).start(completed: {
                            store.removing = nil
                            store.refresh?()
                        }))
                    }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
                }
                return items
            }
    }
}
