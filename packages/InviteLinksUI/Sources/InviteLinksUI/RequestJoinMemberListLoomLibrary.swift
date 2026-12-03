import Cocoa
import Foundation
import DateUtils
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

enum RequestJoinMemberListLoomLibrary {
    static func make(
        context: any AccountContextProtocol,
        peerId: PeerId,
        manager: PeerInvitationImportersContext,
        openInviteLinks: @escaping () -> Void
    ) -> LoomLibraries {
        let (libraries, images) = makeLibraries(context: context)
        var activeSearch: (query: String, manager: PeerInvitationImportersContext)?

        libraries.implementSource("RequestJoinMemberList.state") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.images = images
            }
            let peer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            let disposable = (combineLatest(peer, manager.state) |> deliverOnMainQueue).start(next: { peer, state in
                update(record(peer: peer?._asPeer(), state: state, images: images))
            })
            return { disposable.dispose() }
        }

        libraries.implementSource("RequestJoinMemberList.search") { args, _, update in
            guard let query = args.first?.asString, !query.isEmpty else {
                update(.null)
                return {}
            }
            let search = context.engine.peers.peerInvitationImporters(peerId: peerId, subject: .requests(query: query))
            activeSearch = (query, search)
            update(searchRecord(query: query, state: nil, images: images))
            let disposable = (search.state |> deliverOnMainQueue).start(next: { state in
                if state.hasLoadedOnce {
                    update(searchRecord(query: query, state: state, images: images))
                }
            })
            return {
                disposable.dispose()
                if activeSearch?.manager === search {
                    activeSearch = nil
                }
            }
        }

        libraries.implementAction("RequestJoinMemberList.review") { args, _ in
            guard let id = args[0].asString.flatMap(Int64.init) else { return }
            manager.update(PeerId(id), action: args[1].isTruthy ? .approve : .deny)
        }
        libraries.implementAction("RequestJoinMemberList.reviewAll") { args, _ in
            manager.updateAll(action: args[0].isTruthy ? .approve : .deny)
        }
        libraries.implementAction("RequestJoinMemberList.loadMore") { args, _ in
            if let query = args.first?.asString, !query.isEmpty {
                if activeSearch?.query == query {
                    activeSearch?.manager.loadMore()
                }
            } else {
                manager.loadMore()
            }
        }
        libraries.implementAction("RequestJoinMemberList.openInviteLinks") { _, _ in
            openInviteLinks()
        }
        libraries.implementAction("inviteDetails.openProfile") { args, _ in
            guard let id = args.first?.asString.flatMap(Int64.init) else { return }
            AppActions.perform(.inviteLinksOpenPeerInfo, context, PeerId(id))
        }
        return libraries
    }

    private static func makeLibraries(context: any AccountContextProtocol) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let libraries = LoomLibraries([LoomTelegramLibraries.RequestJoinMemberList, LoomTelegramLibraries.inviteDetails])
        libraries.implement("RequestJoinMemberList.noticeText") { args in
            .string(args[0].text.replacingOccurrences(of: "**", with: ""))
        }
        let images = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        return (libraries, images)
    }

    private static func record(peer: Peer?, state: PeerInvitationImportersState?, images: LoomPeerAvatars) -> Value {
        .record([
            "ready": .bool(true),
            "hasChat": .bool(peer != nil),
            "channel": .bool(peer?.isChannel == true),
            "loaded": .bool(state?.hasLoadedOnce == true),
            "count": .int(Int(state?.count ?? 0)),
            "requests": requests(state, images: images),
        ])
    }

    private static func searchRecord(query: String, state: PeerInvitationImportersState?, images: LoomPeerAvatars) -> Value {
        .record([
            "query": .string(query),
            "ready": .bool(state != nil),
            "count": .int(Int(state?.count ?? 0)),
            "requests": requests(state, images: images),
        ])
    }

    private static func requests(_ state: PeerInvitationImportersState?, images: LoomPeerAvatars) -> Value {
        let pending = (state?.importers ?? []).compactMap { importer -> (Peer, PeerInvitationImportersState.Importer)? in
            guard importer.approvedBy == nil, let peer = importer.peer.peer else { return nil }
            return (peer, importer)
        }
        images.update(pending.map { $0.0 })
        return .list(pending.map { peer, importer in
            .record([
                "id": .string(String(peer.id.toInt64())),
                "avatar": .string(LoomPeerAvatars.name(peer.id)),
                "title": .string(peer.displayTitle),
                "about": importer.about.map(Value.string) ?? .null,
                "date": .string(DateUtils.string(forMessageListDate: importer.date)),
            ])
        })
    }

    #if DEBUG
    static func preview(
        context: any AccountContextProtocol,
        peer: Peer?,
        state: PeerInvitationImportersState?,
        searchState: PeerInvitationImportersState?
    ) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let (libraries, images) = makeLibraries(context: context)
        libraries.implementSource("RequestJoinMemberList.state") { _, _, update in
            update(record(peer: peer, state: state, images: images))
            return {}
        }
        libraries.implementSource("RequestJoinMemberList.search") { args, _, update in
            if let query = args.first?.asString, !query.isEmpty {
                update(searchRecord(query: query, state: searchState, images: images))
            } else {
                update(.null)
            }
            return {}
        }
        return (libraries, images)
    }
    #endif
}
