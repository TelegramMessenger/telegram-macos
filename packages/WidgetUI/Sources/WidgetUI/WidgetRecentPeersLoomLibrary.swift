import Cocoa
import HiddenChatHooks
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

enum WidgetRecentPeersLoomLibrary {
    private static let avatarLimit = 8

    static func make(context: any AccountContextProtocol) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let account = context.account
        let engine = context.engine
        let recent = context.recentlyUserPeerIds |> mapToSignal { ids in
            engine.localPeers(ids: ids, limit: avatarLimit)
        }
        let favorite = combineLatest(engine.peers.recentPeers(), FeatureHiddenChatsHooks.context(for: account).visibility) |> map { recent, visibility -> [Peer] in
            switch recent {
            case .disabled:
                return []
            case let .peers(peers):
                return peers.filter { visibility.isVisible($0.id) }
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
                images.update(Array(favorite.prefix(avatarLimit)))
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
            AppActions.perform(.widgetOpenQuickSwitcher, context)
        }
        return (libraries, images)
    }

    private static func record(_ peer: Peer) -> Value {
        var fields: [String: Value] = ["id": .string(String(peer.id.toInt64()))]
        switch peer {
        case let user as TelegramUser:
            fields["kind"] = .string("user")
            fields["anonymous"] = .bool(user.id.isAnonymousSavedMessages)
            fields["firstName"] = user.firstName.map(Value.string)
            fields["lastName"] = user.lastName.map(Value.string)
            fields["phone"] = user.phone.map(Value.string)
        case let group as TelegramGroup:
            fields["title"] = .string(group.title)
        case let channel as TelegramChannel:
            fields["title"] = .string(channel.title)
        case let community as TelegramCommunity:
            fields["title"] = .string(community.title)
        case let filter as TelegramFilterCategory:
            fields["kind"] = .string("filter")
            fields["category"] = .int(Int(filter.category.rawValue))
        case is TelegramStoryRepostPeerObject:
            fields["kind"] = .string("storyRepost")
        default:
            break
        }
        return .record(fields)
    }
}

private extension TelegramEngine {
    func localPeers(ids: [PeerId], limit: Int) -> Signal<[Peer], NoError> {
        account.postbox.transaction { transaction in
            Array(ids.lazy.compactMap { transaction.getPeer($0) }.prefix(limit))
        }
    }
}
