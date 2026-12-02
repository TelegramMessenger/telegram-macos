import Cocoa
import AppAnalytics
import AlertsUI
import ChatUI
import InputDataUI
import Localization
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

enum ChannelPermissionsLoomLibrary {
    final class Store {
        struct State {
            var modifiedRightsFlags: TelegramChatBannedRightsFlags?
            var removingPeerId: PeerId?
        }
        var state = State()
        var peer: Peer?
        var cachedData: CachedPeerData?
        var participants: [PeerId: RenderedChannelParticipant] = [:]
        var refresh: (() -> Void)?
        var stopMerging = false
        weak var navigation: NavigationViewController?
        let updateBanned = MetaDisposable()
        let updateDefaultRights = MetaDisposable()
        let paidMessages = MetaDisposable()

        func mutate(_ f: (State) -> State) {
            state = f(state)
            refresh?()
        }

        deinit {
            updateBanned.dispose()
            updateDefaultRights.dispose()
            paidMessages.dispose()
        }
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.permissions])
        let images = LoomPeerAvatars(account: context.account)
        let store = Store()
        let updateBannedDisposable = store.updateBanned
        let updateDefaultRightsDisposable = store.updateDefaultRights
        let maximumStars = context.appConfiguration.getGeneralValue("stars_paid_message_amount_max", orElse: 10000)
        let commission = context.appConfiguration.getGeneralValue("stars_paid_message_commission_permille", orElse: 850).decemial

        var upgradedToSupergroupImpl: ((PeerId, @escaping () -> Void) -> Void)?
        let upgradedToSupergroup: (PeerId, @escaping () -> Void) -> Void = { upgradedPeerId, f in
            upgradedToSupergroupImpl?(upgradedPeerId, f)
        }
        upgradedToSupergroupImpl = { upgradedPeerId, f in
            guard let navigationController = store.navigation else { return }
            let chat = makeChat(context, peerId: upgradedPeerId)
            chat.navigationController = navigationController
            chat.loadViewIfNeeded(navigationController.bounds)
            guard let controller = LoomScreens.controller("peer.permissions", context: context, native: ["peerId": upgradedPeerId]) else { return }
            controller.navigationController = navigationController
            controller.loadViewIfNeeded(navigationController.bounds)
            let signal = combineLatest(queue: .mainQueue(), chat.ready.get() |> filter { $0 } |> take(1), controller.ready.get() |> filter { $0 } |> take(1)) |> ignoreValues
            _ = signal.start(completed: { [weak navigationController] in
                navigationController?.removeAll()
                navigationController?.push(chat, false, style: ViewControllerStyle.none)
                navigationController?.push(controller, false, style: ViewControllerStyle.none)
            })
        }

        let restrict:(ChannelParticipant, Bool) -> Void = { participant, unban in
            let updated: (TelegramChatBannedRights) -> Void = { updatedRights in
                switch participant {
                case let .member(memberId, _, _, _, _, _):
                    
                    
                    let signal: Signal<PeerId?, ConvertGroupToSupergroupError>
                    
                    if peerId.namespace == Namespaces.Peer.CloudGroup {
                        store.stopMerging = true
                        signal = context.engine.peers.convertGroupToSupergroup(peerId: peerId)
                            |> map(Optional.init)
                            |> mapToSignal { upgradedPeerId -> Signal<PeerId?, ConvertGroupToSupergroupError> in
                                guard let upgradedPeerId = upgradedPeerId else {
                                    return .single(nil)
                                }
                                return context.peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(peerId: upgradedPeerId, memberId: memberId, bannedRights: updatedRights)
                                    |> castError(ConvertGroupToSupergroupError.self)
                                    |> mapToSignal { _ -> Signal<PeerId?, ConvertGroupToSupergroupError> in
                                        return .complete()
                                    }
                                    |> then(.single(upgradedPeerId) |> castError(ConvertGroupToSupergroupError.self))
                            }
                            |> deliverOnMainQueue
                    } else {
                        signal = context.peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(peerId: peerId, memberId: memberId, bannedRights: updatedRights)
                            |> map {_ in return nil}
                            |> castError(ConvertGroupToSupergroupError.self)
                            |> deliverOnMainQueue
                    }
                    
                    updateBannedDisposable.set(showModalProgress(signal: signal, for: context.window).start(next: { upgradedPeerId in
                        if let upgradedPeerId = upgradedPeerId {
                            upgradedToSupergroup(upgradedPeerId, {
                                
                            })
                        }
                    }, error: { error in
                        switch error {
                        case .tooManyChannels:
                            AppActions.perform(.featureShowInactiveChannels, context, (.upgrade, nil))
                        case .generic:
                            alert(for: context.window, info: L.unscoped.unknownError)
                        }
                    }))
                default:
                    break
                }
                
                
            }
            guard let controller = LoomScreens.modal("peer.restricted", context: context, native: [
                "peerId": peerId,
                "memberId": participant.peerId,
                "initialParticipant": participant,
                "updated": updated,
            ]) else { return }
            showModal(with: controller, for: context.window)
        }
        

        libraries.implementSource("permissions.state") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.images = images
                store.navigation = screen.navigationController
            }
            let peers = Promise<[RenderedChannelParticipant]?>(nil)
            let (listDisposable, _) = context.peerChannelMemberCategoriesContextsManager.restricted(peerId: peerId, updated: { state in
                peers.set(.single(state.list))
            })
            let refresh = ValuePromise<Int>(0, ignoreRepeated: false)
            var tick = 0
            store.refresh = {
                tick += 1
                refresh.set(tick)
            }
            let disposable = (combineLatest(context.account.viewTracker.peerView(peerId), peers.get(), refresh.get()) |> deliverOnMainQueue).start(next: { peerView, participants, _ in
                guard !store.stopMerging else { return }
                store.peer = peerView.peers[peerId]
                store.cachedData = peerView.cachedData
                update(record(store: store, participants: participants ?? [], context: context, images: images, maximumStars: Int(maximumStars), commission: commission.string))
            })
            return {
                disposable.dispose()
                listDisposable.dispose()
            }
        }

        let updatePermission: (TelegramChatBannedRightsFlags, Bool) -> Void = { rights, value in
            
            let peer = store.peer
            let cachedData = store.cachedData

            if let channel = peer as? TelegramChannel, let _ = cachedData as? CachedChannelData {
                store.mutate { state in
                    var state = state
                    var effectiveRightsFlags: TelegramChatBannedRightsFlags
                    if let modifiedRightsFlags = state.modifiedRightsFlags {
                        effectiveRightsFlags = modifiedRightsFlags
                    } else if let defaultBannedRightsFlags = channel.defaultBannedRights?.flags {
                        effectiveRightsFlags = defaultBannedRightsFlags
                    } else {
                        effectiveRightsFlags = TelegramChatBannedRightsFlags()
                    }
                    
                    if rights == .banSendMedia {
                        if value {
                            effectiveRightsFlags.remove(rights)
                            for item in banSendMediaSubList() {
                                effectiveRightsFlags.remove(item.0)
                            }
                        } else {
                            effectiveRightsFlags.insert(rights)
                            for (right, _) in allGroupPermissionList(peer: channel) {
                                if groupPermissionDependencies(right).contains(rights) {
                                    effectiveRightsFlags.insert(right)
                                }
                            }
                            
                            for item in banSendMediaSubList() {
                                effectiveRightsFlags.insert(item.0)
                                for (right, _) in allGroupPermissionList(peer: channel) {
                                    if groupPermissionDependencies(right).contains(item.0) {
                                        effectiveRightsFlags.insert(right)
                                    }
                                }
                            }
                        }
                    } else {
                        if value {
                            effectiveRightsFlags.remove(rights)
                            effectiveRightsFlags = effectiveRightsFlags.subtracting(groupPermissionDependencies(rights))
                        } else {
                            effectiveRightsFlags.insert(rights)
                            for (right, _) in allGroupPermissionList(peer: channel) {
                                if groupPermissionDependencies(right).contains(rights) {
                                    effectiveRightsFlags.insert(right)
                                }
                            }
                            for (right, _) in banSendMediaSubList() {
                                if groupPermissionDependencies(right).contains(rights) {
                                    effectiveRightsFlags.insert(right)
                                }
                            }
                        }
                    }
                    if banSendMediaSubList().allSatisfy({ !effectiveRightsFlags.contains($0.0) }) {
                        effectiveRightsFlags.remove(.banSendMedia)
                    } else {
                        effectiveRightsFlags.insert(.banSendMedia)
                    }
                    state.modifiedRightsFlags = effectiveRightsFlags
                    return state

                }
                let state = store.state
                if let modifiedRightsFlags = state.modifiedRightsFlags {
                    updateDefaultRightsDisposable.set((context.engine.peers.updateDefaultChannelMemberBannedRights(peerId: peerId, rights: TelegramChatBannedRights(flags: completeRights(modifiedRightsFlags), untilDate: Int32.max))
                    |> deliverOnMainQueue).start())
                }
            } else if let group = peer as? TelegramGroup, let _ = cachedData as? CachedGroupData {
                store.mutate { state in
                    var state = state
                    var effectiveRightsFlags: TelegramChatBannedRightsFlags
                    if let modifiedRightsFlags = state.modifiedRightsFlags {
                        effectiveRightsFlags = modifiedRightsFlags
                    } else if let defaultBannedRightsFlags = group.defaultBannedRights?.flags {
                        effectiveRightsFlags = defaultBannedRightsFlags
                    } else {
                        effectiveRightsFlags = TelegramChatBannedRightsFlags()
                    }
                    
                    if rights == .banSendMedia {
                        if value {
                            effectiveRightsFlags.remove(rights)
                            for item in banSendMediaSubList() {
                                effectiveRightsFlags.remove(item.0)
                            }
                        } else {
                            effectiveRightsFlags.insert(rights)
                            for (right, _) in allGroupPermissionList(peer: group) {
                                if groupPermissionDependencies(right).contains(rights) {
                                    effectiveRightsFlags.insert(right)
                                }
                            }
                            
                            for item in banSendMediaSubList() {
                                effectiveRightsFlags.insert(item.0)
                                for (right, _) in allGroupPermissionList(peer: group) {
                                    if groupPermissionDependencies(right).contains(item.0) {
                                        effectiveRightsFlags.insert(right)
                                    }
                                }
                            }
                        }
                    } else if value {
                        effectiveRightsFlags.remove(rights)
                        effectiveRightsFlags = effectiveRightsFlags.subtracting(groupPermissionDependencies(rights))
                    } else {
                        effectiveRightsFlags.insert(rights)
                        for (right, _) in allGroupPermissionList(peer: group) {
                            if groupPermissionDependencies(right).contains(rights) {
                                effectiveRightsFlags.insert(right)
                            }
                        }
                    }
                    state.modifiedRightsFlags = effectiveRightsFlags
                    return state
                }
                let state = store.state
                if let modifiedRightsFlags = state.modifiedRightsFlags {
                    updateDefaultRightsDisposable.set((context.engine.peers.updateDefaultChannelMemberBannedRights(peerId: peerId, rights: TelegramChatBannedRights(flags: completeRights(modifiedRightsFlags), untilDate: Int32.max))
                        |> deliverOnMainQueue).start())
                }

            }
        }

        libraries.implementAction("permissions.toggle") { args, _ in
            guard let raw = Int32(args[0].text.replacingOccurrences(of: "perm.", with: "")) else { return }
            let right = TelegramChatBannedRightsFlags(rawValue: raw)
            let effective = effectiveFlags(store)
            let selected: Bool
            if right == .banSendMedia {
                selected = banSendMediaSubList().allSatisfy { !effective.contains($0.0) }
            } else {
                selected = !effective.contains(right)
            }
            updatePermission(right, !selected)
        }
        libraries.implementAction("permissions.setSlowMode") { args, _ in
            let value = Int32(args[0].asInt ?? 0)
            let signal: Signal<PeerId?, ConvertGroupToSupergroupError>
            
            if peerId.namespace == Namespaces.Peer.CloudGroup {
                store.stopMerging = true
                signal = context.engine.peers.convertGroupToSupergroup(peerId: peerId)
                    |> map(Optional.init)
                    |> mapToSignal { upgradedPeerId -> Signal<PeerId?, ConvertGroupToSupergroupError> in
                        guard let upgradedPeerId = upgradedPeerId else {
                            return .fail(.generic)
                        }
                        return context.engine.peers.updateChannelSlowModeInteractively(peerId: upgradedPeerId, timeout: value)
                            |> map { _ in return Optional(upgradedPeerId) }
                            |> mapError { _ in
                                return ConvertGroupToSupergroupError.generic
                            }
                    }
                
            } else {
                signal = context.engine.peers.updateChannelSlowModeInteractively(peerId: peerId, timeout: value)
                    |> mapError { _ in return ConvertGroupToSupergroupError.generic }
                    |> map { _ in return nil }
            }
            
            _ = showModalProgress(signal: signal |> deliverOnMainQueue, for: context.window).start(next: { upgradedPeerId in
                if let upgradedPeerId = upgradedPeerId {
                    upgradedToSupergroup(upgradedPeerId, {
                        
                    })
                }
            }, error: { error in
                switch error {
                case .tooManyChannels:
                    AppActions.perform(.featureShowInactiveChannels, context, (.upgrade, nil))
                case .generic:
                    alert(for: context.window, info: L.unscoped.unknownError)
                }
            })
        }
        libraries.implementAction("permissions.setBoosters") { args, _ in
            let value = args.first?.asInt.map { Int32($0) }
            _ = context.engine.peers.updateChannelBoostsToUnlockRestrictions(peerId: peerId, boosts: value ?? 0).start()
        }
        libraries.implementAction("permissions.setPrice") { args, _ in
            let starsAmount = args.first?.asInt.map { StarsAmount(value: Int64($0), nanos: 0) }
            store.paidMessages.set((context.engine.peers.updateChannelPaidMessagesStars(peerId: peerId, stars: starsAmount, broadcastMessagesAllowed: false) |> delay(2.0, queue: .mainQueue())).start())
        }
        libraries.implement("permissions.usd") { args in
            .string("\(Double(args[0].asInt ?? 0) * 0.013 * commission)".prettyCurrencyNumberUsd)
        }
        libraries.implementAction("permissions.openKicked") { _, _ in
            if let controller = LoomScreens.controller("peer.blocklist", context: context, native: ["peerId": peerId]) { store.navigation?.push(controller) }
        }
        libraries.implementAction("permissions.convert") { _, _ in
            LoomScreens.open("gigagroup.landing", context: context, state: ["peerId": .int(Int(peerId.toInt64()))], presentation: .modal)
        }
        libraries.implementAction("permissions.openException") { args, _ in
            guard let id = Int64(args[0].text), let participant = store.participants[PeerId(id)] else { return }
            restrict(participant.participant, true)
        }
        libraries.implementAction("permissions.addException") { _, _ in
            let behavior = peerId.namespace == Namespaces.Peer.CloudGroup ? SelectGroupMembersBehavior(peerId: peerId, limit: 1) : SelectChannelMembersBehavior(peerId: peerId, peerChannelMemberContextsManager: context.peerChannelMemberCategoriesContextsManager, limit: 1)
            
            _ = (selectModalPeers(window: context.window, context: context, title: L.channel.blacklistSelectNewUserTitle, limit: 1, behavior: behavior, confirmation: { peerIds in
                if let peerId = peerIds.first {
                    var adminError:Bool = false
                    if let participant = behavior.participants[peerId] {
                        if case let .member(_, _, adminInfo, _, _, _) = participant.participant {
                            if let adminInfo = adminInfo {
                                if !adminInfo.canBeEditedByAccountPeer && adminInfo.promotedBy != context.account.peerId {
                                    adminError = true
                                }
                            }
                        } else {
                            adminError = true
                        }
                    }
                    if adminError {
                        alert(for: context.window, info: L.channel.blacklistDemoteAdminError)
                        return .single(false)
                    }
                }
                return .single(true)
            }) |> map {$0.first} |> filter {$0 != nil} |> map {$0!}).start(next: { memberId in
                
                var participant:RenderedChannelParticipant?
                if let p = behavior.participants[memberId] {
                    participant = p
                } else if let temporary = behavior.result[memberId] {
                    participant = RenderedChannelParticipant(participant: .member(id: memberId, invitedAt: 0, adminInfo: nil, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: .init(temporary.peer), peers: [memberId: .init(temporary.peer)], presences: temporary.presence != nil ? [memberId: temporary.presence!] : [:])
                }
                if let participant = participant {
                    restrict(participant.participant, false)
                }
            })
        }
        return libraries
    }

    private static func makeChat<C: AccountContextProtocol>(_ context: C, peerId: PeerId) -> ViewController {
        ChatController(context: context, chatLocation: .peer(peerId))
    }

    static func effectiveFlags(_ store: Store) -> TelegramChatBannedRightsFlags {
        if let modified = store.state.modifiedRightsFlags {
            return modified
        }
        if let channel = store.peer as? TelegramChannel {
            return channel.defaultBannedRights?.flags ?? []
        }
        if let group = store.peer as? TelegramGroup {
            return group.defaultBannedRights?.flags ?? []
        }
        return []
    }

    private static func record(store: Store, participants: [RenderedChannelParticipant], context: any AccountContextProtocol, images: LoomPeerAvatars, maximumStars: Int, commission: String) -> Value {
        let peer = store.peer
        let channel = peer as? TelegramChannel
        let group = peer as? TelegramGroup
        let defaultRights: TelegramChatBannedRights?
        if let channel, store.cachedData is CachedChannelData {
            defaultRights = channel.defaultBannedRights
        } else if let group, store.cachedData is CachedGroupData {
            defaultRights = group.defaultBannedRights
        } else {
            defaultRights = nil
        }
        guard let peer, let defaultRights else {
            return .record(["ready": .bool(false)])
        }
        let effective = effectiveFlags(store)
        let list = allGroupPermissionList(peer: peer)
        let permissions: [Value] = list.map { right, _ in
            var enabled = true
            if peer.addressName != nil && publicGroupRestrictedPermissions.contains(right) {
                enabled = false
            }
            var selected = !effective.contains(right)
            var count = ""
            if right == .banSendMedia {
                selected = banSendMediaSubList().allSatisfy { !effective.contains($0.0) }
                count = "\(banSendMediaSubList().filter { !effective.contains($0.0) }.count)/\(banSendMediaSubList().count)"
            }
            return .record([
                "id": .string("perm.\(right.rawValue)"),
                "title": .string(stringForGroupPermission(right: right, channel: channel)),
                "selected": .bool(selected),
                "enabled": .bool(enabled),
                "reveal": .bool(right == .banSendMedia),
                "count": .string(count),
            ])
        }
        let mediaSub: [Value] = banSendMediaSubList().map { right, _ in
            .record([
                "id": .string("perm.\(right.rawValue)"),
                "title": .string(stringForGroupPermission(right: right, channel: channel)),
                "selected": .bool(!effective.contains(right)),
            ])
        }
        var fields: [String: Value] = [
            "ready": .bool(true),
            "kind": .string(channel != nil ? "channel" : "group"),
            "permissions": .list(permissions),
            "mediaSub": .list(mediaSub),
            "maxStars": .int(maximumStars),
            "commission": .string(commission),
        ]
        if let channel, let cachedData = store.cachedData as? CachedChannelData {
            let limits = context.limitConfiguration
            let gigagroup = channel.flags.contains(.isGigagroup)
            var canConvert = false
            if let members = cachedData.participantsSummary.memberCount, limits.maxSupergroupMemberCount - members < 1000, channel.groupAccess.isCreator, !gigagroup {
                canConvert = true
            }
            fields["gigagroup"] = .bool(gigagroup)
            fields["canConvert"] = .bool(canConvert)
            fields["maxMembers"] = .string(Formatter.withSeparator.string(from: .init(value: limits.maxSupergroupMemberCount)) ?? "")
            fields["paidAvailable"] = .bool(!gigagroup && cachedData.flags.contains(.paidMessagesAvailable))
            fields["price"] = channel.sendPaidMessageStars.map { .int(Int($0.value)) } ?? .null
            fields["slowMode"] = .int(Int(cachedData.slowModeTimeout ?? 0))
            if let timeout = cachedData.slowModeTimeout, timeout > 0 {
                fields["slowModeText"] = .string(L.channel.permissionsSlowModeTextSelected(autoremoveLocalized(Int(timeout))))
            } else {
                fields["slowModeText"] = .string(L.channel.permissionsSlowModeTextOff)
            }
            fields["boosters"] = cachedData.boostsToUnrestrict.map { .int(Int($0)) } ?? .null
            fields["boostsVisible"] = .bool(effective.contains(.banSendMedia) || effective.contains(.banSendText) || (cachedData.slowModeTimeout ?? 0) > 0)
            fields["kicked"] = .string(cachedData.participantsSummary.kickedCount.flatMap { $0 > 0 ? "\($0)" : "" } ?? "")
            for participant in participants {
                store.participants[participant.peer.id] = participant
            }
            images.update(participants.map { $0.peer._asPeer() })
            fields["exceptions"] = .list(participants.map { participant in
                var text = ""
                if case let .member(_, _, _, banInfo, _, _) = participant.participant, let banInfo {
                    for (rights, _) in internal_allPossibleGroupPermissionList {
                        if !defaultRights.flags.contains(rights) && banInfo.rights.flags.contains(rights) {
                            if !text.isEmpty {
                                text.append(", ")
                            }
                            text.append(compactStringForGroupPermission(right: rights, channel: channel))
                        }
                    }
                }
                return .record([
                    "id": .string(String(participant.peer.id.toInt64())),
                    "title": .string(participant.peer._asPeer().displayTitle),
                    "avatar": .string(LoomPeerAvatars.name(participant.peer.id)),
                    "status": .string(text),
                    "removing": .bool(store.state.removingPeerId == participant.peer.id),
                ])
            })
        } else {
            fields["gigagroup"] = .bool(false)
            fields["canConvert"] = .bool(false)
            fields["paidAvailable"] = .bool(false)
            fields["boosters"] = .null
            fields["boostsVisible"] = .bool(effective.contains(.banSendMedia) || effective.contains(.banSendText))
            fields["exceptions"] = .list([])
        }
        return .record(fields)
    }
}
