import Cocoa
import AlertsUI
import HiddenChats
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

enum BlockedPeersLoomLibrary {
    static func record(_ state: BlockedPeersContextState, visibility: HiddenChatsVisibility?, removing: Set<PeerId>) -> Value {
        let list = state.peers.filter { $0.peer != nil && (visibility?.allowsActivity(from: $0.peerId) ?? true) }
        return .record([
            "ready": .bool(true),
            "loading": .bool(state.isLoadingMore),
            "canLoadMore": .bool(state.canLoadMore),
            "ids": .list(list.map { .string(String($0.peerId.toInt64())) }),
            "removing": .list(removing.map { .string(String($0.toInt64())) }),
        ])
    }

    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.blockedPeers])
        let blocked = context.blockedPeersContext
        let removing = ValuePromise<Set<PeerId>>(Set(), ignoreRepeated: true)
        var removingValue = Set<PeerId>()
        var removals: [PeerId: MetaDisposable] = [:]

        func peerId(_ value: Value) -> PeerId? {
            Int64(value.text).map { PeerId($0) }
        }

        libraries.implementSource("blockedPeers.state") { _, _, update in
            let visibility = HiddenChatsContext.context(for: context.account).visibility |> map(Optional.init)
            let disposable = (combineLatest(blocked.state, visibility, removing.get()) |> deliverOnMainQueue).start(next: { state, visibility, removing in
                update(record(state, visibility: visibility, removing: removing))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("blockedPeers.loadMore") { _, _ in
            blocked.loadMore()
        }
        libraries.implementAction("blockedPeers.open") { args, call in
            guard let id = args.first.flatMap(peerId) else { return }
            let navigation = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }?.navigationController ?? context.bindings.rootNavigation()
            AppActions.perform(.blockedPeersOpenPeerInfo, context, (navigation, id))
        }
        libraries.implementAction("blockedPeers.unblock") { args, _ in
            guard let id = args.first.flatMap(peerId), removals[id] == nil else { return }
            let disposable = MetaDisposable()
            removals[id] = disposable
            removingValue.insert(id)
            removing.set(removingValue)
            let finish: () -> Void = {
                guard removals[id] === disposable else { return }
                removals.removeValue(forKey: id)
                removingValue.remove(id)
                removing.set(removingValue)
            }
            disposable.set((blocked.remove(peerId: id) |> deliverOnMainQueue).start(error: { _ in
                finish()
                alert(for: context.window, info: L.unscoped.unknownError)
            }, completed: {
                finish()
            }))
        }
        return libraries
    }
}
