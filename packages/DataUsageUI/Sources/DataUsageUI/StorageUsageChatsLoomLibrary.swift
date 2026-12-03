import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import Localization
import TelegramContext
import InputDataUI
import ShortPeerRow
import LoomCore
import LoomTelegram

enum StorageUsageChatsLoomLibrary {
    static func make(context: any AccountContextProtocol, state: Signal<StorageUsageUIState, NoError>, updateState: @escaping StorageUsageUpdateState, refreshStorageStats: @escaping () -> Void) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)

        func peerId(_ value: Value?) -> PeerId? {
            guard let value else { return nil }
            return (value.asInt.map { Int64($0) } ?? Int64(value.text)).map { PeerId($0) }
        }

        libraries.implementSource("storageUsage.chats") { _, call, update in
            let avatars = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }.map { screen -> LoomPeerAvatars in
                if let avatars = screen.images as? LoomPeerAvatars { return avatars }
                let avatars = LoomPeerAvatars(account: context.account, fallback: screen.images)
                screen.images = avatars
                return avatars
            }
            let accountPeerId = context.peerId
            let disposable = (state |> map { chatsRecord($0, accountPeerId: accountPeerId) } |> distinctUntilChanged(isEqual: { $0.0 == $1.0 }) |> deliverOnMainQueue).start(next: { record, peers in
                avatars?.update(peers)
                update(record)
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("storageUsage.toggle") { args, _ in
            guard let peerId = peerId(args.first) else { return }
            _ = updateState { current in
                guard let peer = current.allStats?.peers[peerId]?.peer._asPeer() else { return current }
                var current = current
                current.selectedPeers = current.selectedPeers.withToggledSelected(peerId, peer: peer)
                if let stats = current.allStats?.peers[peerId] {
                    if current.selectedPeers.selected.contains(peerId) {
                        current.selectedMessages.formUnion(stats.stats.msgIds)
                    } else {
                        current.selectedMessages.subtract(stats.stats.msgIds)
                    }
                }
                current.editing = true
                return current
            }
        }
        libraries.implementAction("storageUsage.open") { args, _ in
            guard let peerId = peerId(args.first) else { return }
            guard let controller = storageUsageScreen(context, peerId: peerId, updateMainState: updateState) else { return }
            context.bindings.rootNavigation().push(controller)
        }
        libraries.implementAction("storageUsage.clear") { args, _ in
            guard let peerId = peerId(args.first) else { return }
            _ = context.engine.resources.clearStorage(peerIds: [peerId], includeMessages: [], excludeMessages: []).start(completed: refreshStorageStats)
            _ = updateState { current in
                var current = current
                current.ignorePeerIds.insert(peerId)
                return current
            }
        }
        return libraries
    }

    private static func chatsRecord(_ state: StorageUsageUIState, accountPeerId: PeerId) -> (Value, [Peer]) {
        chatsRecord(rows: state.peers.map { ($0.value.peer._asPeer(), $0.value.stats.totalCount) }, editing: state.editing, selected: state.selectedPeers.selected, accountPeerId: accountPeerId)
    }

    static func chatsRecord(rows: [(peer: Peer, bytes: Int64)], editing: Bool, selected: Set<PeerId>, accountPeerId: PeerId) -> (Value, [Peer]) {
        let sorted = rows.sorted(by: { lhs, rhs in
            if lhs.bytes == rhs.bytes {
                if lhs.peer.displayTitle == rhs.peer.displayTitle {
                    return lhs.peer.id > rhs.peer.id
                }
                return lhs.peer.displayTitle > rhs.peer.displayTitle
            } else {
                return lhs.bytes > rhs.bytes
            }
        })
        let records: [Value] = sorted.map { row in
            .record([
                "id": .string(String(row.peer.id.toInt64())),
                "title": .string(row.peer.id == accountPeerId ? L.peer.savedMessages : row.peer.displayTitle),
                "avatar": .string(LoomPeerAvatars.savedLookName(row.peer.id, accountPeerId: accountPeerId)),
                "size": .string(String.prettySized(with: row.bytes, round: true)),
                "bytes": .int(Int(row.bytes)),
                "picked": .bool(editing && selected.contains(row.peer.id)),
            ])
        }
        return (.record(["ready": .bool(true), "editing": .bool(editing), "peers": .list(records)]), sorted.map(\.peer))
    }
}
