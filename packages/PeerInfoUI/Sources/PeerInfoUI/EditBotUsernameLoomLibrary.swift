import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

enum EditBotUsernameLoomLibrary {
    private struct Snapshot: Equatable {
        let username: String?
        let usernames: [TelegramPeerUsername]

        static func == (lhs: Snapshot, rhs: Snapshot) -> Bool {
            (lhs.username ?? "") == (rhs.username ?? "") && lhs.usernames == rhs.usernames
        }
    }

    static func record(username: String?, usernames: [TelegramPeerUsername]) -> Value {
        .record([
            "username": username.map(Value.string) ?? .null,
            "items": items(usernames),
        ])
    }

    private static func items(_ usernames: [TelegramPeerUsername]) -> Value {
        .list(usernames.map { item in
            .record([
                "username": .string(item.username),
                "active": .bool(item.flags.contains(.isActive)),
                "editable": .bool(item.flags.contains(.isEditable)),
            ])
        })
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.usernames])
        let domain = AddressNameDomain.bot(peerId)
        let current = Atomic<[TelegramPeerUsername]>(value: [])

        func rollback(_ attempted: [TelegramPeerUsername], to previous: [TelegramPeerUsername], call: LoomCall) {
            let updated = current.modify { $0 == attempted ? previous : $0 }
            if updated == previous {
                call.send("usernamesMutationFailed", [items(attempted), items(previous)])
            }
        }

        libraries.implementSource("usernames.list") { _, _, update in
            let signal = context.engine.trackedBotUsernamePeer(peerId)
            |> map { peer -> Snapshot? in
                peer.map { Snapshot(username: $0.username, usernames: $0.usernames) }
            }
            |> distinctUntilChanged
            |> deliverOnMainQueue
            let disposable = signal.start(next: { snapshot in
                guard let snapshot else { return }
                _ = current.swap(snapshot.usernames)
                update(record(username: snapshot.username, usernames: snapshot.usernames))
            })
            return { disposable.dispose() }
        }

        libraries.implementAction("usernames.setActive") { args, call in
            guard let name = args[0].asString else { return }
            let active = args[1].isTruthy
            let previous = current.with { $0 }
            guard let index = previous.firstIndex(where: { $0.username == name }) else { return }
            var flags = previous[index].flags
            if active {
                flags.insert(.isActive)
            } else {
                flags.remove(.isActive)
            }
            var attempted = previous
            attempted[index] = TelegramPeerUsername(flags: flags, username: name)
            _ = current.swap(attempted)
            _ = (context.engine.peers.toggleAddressNameActive(domain: domain, name: name, active: active)
                 |> deliverOnMainQueue).start(error: { _ in rollback(attempted, to: previous, call: call) })
        }

        libraries.implementAction("usernames.reorder") { args, call in
            guard case let .list(values)? = args.first else { return }
            let previous = current.with { $0 }
            let byName = Dictionary(previous.map { ($0.username, $0) }, uniquingKeysWith: { first, _ in first })
            let names = values.compactMap { $0.asString }
            let attempted = names.compactMap { byName[$0] }
            guard attempted.count == previous.count, Set(names).count == previous.count, attempted != previous else { return }
            _ = current.swap(attempted)
            _ = (context.engine.peers.reorderAddressNames(domain: domain, names: attempted)
                 |> deliverOnMainQueue).start(error: { _ in rollback(attempted, to: previous, call: call) })
        }

        return libraries
    }
}

private extension TelegramEngine {
    func trackedBotUsernamePeer(_ peerId: PeerId) -> Signal<Peer?, NoError> {
        account.viewTracker.peerView(peerId)
        |> map { $0.peers[peerId] }
    }
}
