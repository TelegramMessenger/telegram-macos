import Cocoa
import AlertsUI
import AppAnalytics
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
import TelegramUtils

enum ChannelBlocklistLoomLibrary {
    private final class Store {
        var removing: PeerId?
        var loadMore: PeerChannelMemberCategoryControl?
        var refresh: (() -> Void)?
        let update = MetaDisposable()
        deinit {
            update.dispose()
        }
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.blocklist])
        let images = LoomPeerAvatars(account: context.account)
        let store = Store()
        let manager = context.peerChannelMemberCategoriesContextsManager

        libraries.implementSource("blocklist.state") { args, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.images = images
            }
            let query = args.first?.text ?? ""
            let list = Promise<[RenderedChannelParticipant]?>(nil)
            let (listDisposable, control): (Disposable, PeerChannelMemberCategoryControl?)
            if query.isEmpty {
                (listDisposable, control) = manager.banned(peerId: peerId, updated: { state in
                    if case .loading(true) = state.loadingState, state.list.isEmpty {
                        list.set(.single(nil))
                    } else {
                        list.set(.single(state.list))
                    }
                })
            } else {
                (listDisposable, control) = manager.restrictedAndBanned(peerId: peerId, searchQuery: query, updated: { state in
                    list.set(.single(state.list))
                })
            }
            store.loadMore = control
            let removing = ValuePromise<PeerId?>(store.removing, ignoreRepeated: false)
            store.refresh = { removing.set(store.removing) }
            weak var screen = (call.origin as? LoomView).flatMap { LoomScreenController.owner(of: $0) }
            let disposable = (combineLatest(context.account.viewTracker.peerView(peerId), list.get(), removing.get()) |> deliverOnMainQueue).start(next: { view, participants, removingId in
                let main = peerViewMainPeer(view)
                screen?.analyticsScreen = main?.isCommunity == true ? .communityRemovedUsers : .peerInfoRemovedUsers
                guard let channel = main as? TelegramChannel else {
                    update(.record(["ready": .bool(true), "channel": .bool(false), "loading": .bool(participants == nil), "isCommunity": .bool(main?.isCommunity == true), "peers": .list([])]))
                    return
                }
                let sorted = (participants ?? []).sorted(by: <)
                images.update(sorted.map { $0.peer._asPeer() })
                update(.record([
                    "ready": .bool(true),
                    "channel": .bool(true),
                    "loading": .bool(participants == nil),
                    "canBan": .bool(channel.hasPermission(.banMembers)),
                    "isGroup": .bool(channel.isGroup || channel.isSupergroup),
                    "isChannel": .bool(channel.isChannel),
                    "isCommunity": .bool(channel.isCommunity),
                    "peers": .list(sorted.map { participant in
                        var editable = true
                        if case .creator = participant.participant {
                            editable = false
                        }
                        return .record([
                            "id": .string(String(participant.peer.id.toInt64())),
                            "title": .string(participant.peer._asPeer().displayTitle),
                            "avatar": .string(LoomPeerAvatars.name(participant.peer.id)),
                            "status": .string(status(participant, context: context)),
                            "editable": .bool(editable),
                            "removing": .bool(removingId == participant.peer.id),
                        ])
                    }),
                ]))
            })
            return {
                disposable.dispose()
                listDisposable.dispose()
            }
        }

        let setRemoving: (PeerId?) -> Void = { id in
            store.removing = id
            store.refresh?()
        }

        let restrict: (PeerId, Bool) -> Void = { memberId, unban in
            let signal = manager.updateMemberBannedRights(peerId: peerId, memberId: memberId, bannedRights: unban ? nil : TelegramChatBannedRights(flags: [.banReadMessages], untilDate: Int32.max)) |> ignoreValues
            store.update.set(showModalProgress(signal: signal, for: context.window).start(completed: {
                setRemoving(nil)
            }))
        }

        libraries.implementAction("blocklist.loadMore") { _, _ in
            if let control = store.loadMore {
                manager.loadMore(peerId: peerId, control: control)
            }
        }
        libraries.implementAction("blocklist.unban") { args, _ in
            guard let id = Int64(args[0].text) else { return }
            let memberId = PeerId(id)
            setRemoving(memberId)
            restrict(memberId, true)
        }
        libraries.implementAction("blocklist.returnToGroup") { args, _ in
            guard let id = Int64(args[0].text) else { return }
            let memberId = PeerId(id)
            setRemoving(memberId)
            let signal = manager.addMember(peerId: peerId, memberId: memberId) |> ignoreValues
            store.update.set(showModalProgress(signal: signal, for: context.window).start(completed: {
                setRemoving(nil)
            }))
        }
        libraries.implementAction("blocklist.openInfo") { args, call in
            guard let id = Int64(args[0].text), let view = call.origin as? LoomView, let navigation = LoomScreenController.owner(of: view)?.navigationController else { return }
            AppActions.perform(.peerModerationPushPeerInfo, context, (navigation, PeerId(id)))
        }
        libraries.implementAction("blocklist.add") { _, _ in
            let behavior = SelectChannelMembersBehavior(peerId: peerId, peerChannelMemberContextsManager: manager, limit: 1)
            _ = (selectModalPeers(window: context.window, context: context, title: L.channel.blacklistSelectNewUserTitle, limit: 1, behavior: behavior, confirmation: { peerIds in
                if let selected = peerIds.first, let participant = behavior.participants[selected] {
                    var adminError = false
                    if case let .member(_, _, adminInfo, _, _, _) = participant.participant {
                        if let adminInfo, !adminInfo.canBeEditedByAccountPeer && adminInfo.promotedBy != context.account.peerId {
                            adminError = true
                        }
                    } else {
                        adminError = true
                    }
                    if adminError {
                        alert(for: context.window, info: L.channel.blacklistDemoteAdminError)
                        return .single(false)
                    }
                }
                return .single(true)
            }) |> map { $0.first } |> filter { $0 != nil } |> map { $0! }).start(next: { memberId in
                restrict(memberId, false)
            })
        }
        return libraries
    }

    private static func status(_ participant: RenderedChannelParticipant, context: any AccountContextProtocol) -> String {
        var string = L.peer.statusRecently
        if case let .member(_, _, _, banInfo, _, _) = participant.participant {
            if let banInfo, let peer = participant.peers[banInfo.restrictedBy] {
                if banInfo.rights.flags.contains(.banReadMessages) {
                    string = L.channel.blacklistBlockedBy(peer._asPeer().displayTitle)
                } else {
                    string = L.channel.blacklistRestrictedBy(peer._asPeer().displayTitle)
                }
            } else if let peer = participant.peer._asPeer() as? TelegramUser, let botInfo = peer.botInfo {
                string = botInfo.flags.contains(.hasAccessToChatHistory) ? L.peerInfo.botStatusHasAccess : L.peerInfo.botStatusHasNoAccess
            } else if let presence = participant.presences[participant.peer.id] as? TelegramUserPresence {
                let timestamp = CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970
                (string, _, _) = userPresenceText(presence, timeDifference: context.timeDifference, relativeTo: Int32(timestamp))
            }
        }
        return string
    }
}
