import Cocoa
import HiddenChats
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import QuickSwitcher
import ShortPeerRow
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

enum WidgetRecentPeersLoomLibrary {
    static func make(context: any AccountContextProtocol) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let account = context.account
        let recent = context.recentlyUserPeerIds |> mapToSignal { ids in
            account.postbox.transaction { transaction in
                Array(ids.lazy.compactMap { transaction.getPeer($0) }.prefix(8))
            }
        }
        let favorite = combineLatest(context.engine.peers.recentPeers(), HiddenChatsContext.context(for: account).visibility) |> map { recent, visibility -> [Peer] in
            switch recent {
            case .disabled:
                return []
            case let .peers(peers):
                return Array(peers.lazy.filter { visibility.isVisible($0.id) }.prefix(8))
            }
        }
        return make(context: context, peers: combineLatest(recent, favorite))
    }

    static func make(context: any AccountContextProtocol, peers: Signal<([Peer], [Peer]), NoError>) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let libraries = LoomLibraries([LoomTelegramLibraries.widgetRecentPeers])
        let images = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(20) })
        libraries.implementSource("widgetRecentPeers.data") { _, _, update in
            let disposable = combineLatest(queue: .mainQueue(), peers, appearanceSignal).start(next: { peers, appearance in
                let (recent, favorite) = peers
                images.update(favorite)
                images.update(recent)
                update(.record([
                    "favorite": .list(favorite.map(record)),
                    "recent": .list(recent.map(record)),
                    "monochrome": .bool(appearance.presentation.colors.parent.isMonochrome),
                    "bubbled": .bool(appearance.presentation.bubbled),
                ]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("widgetRecentPeers.openSearch") { [weak context] _, _ in
            guard let context else { return }
            let controller: ModalViewController? = QuickSwitcherModalController(context)
            if let controller {
                showModal(with: controller, for: context.window)
            }
        }
        return (libraries, images)
    }

    private static func record(_ peer: Peer) -> Value {
        .record([
            "id": .string(String(peer.id.toInt64())),
            "title": .string(peer.compactDisplayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
        ])
    }
}
