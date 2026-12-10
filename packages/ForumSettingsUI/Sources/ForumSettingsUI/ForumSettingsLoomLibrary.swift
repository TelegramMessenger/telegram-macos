import BasicAlerts
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

enum ForumSettingsLoomLibrary {
    static func make(context: any AccountContextProtocol, peerId: PeerId, upgraded: ((PeerId) -> Void)?) -> LoomLibraries {
        let activePeerId = ValuePromise(peerId, ignoreRepeated: true)
        let peer = activePeerId.get()
        |> mapToSignal { id in
            context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: id))
        }
        let libraries = LoomLibraries([LoomTelegramLibraries.forumSettings])
        libraries.implementSource("forumSettings.state") { _, _, update in
            let state = peer
            |> map { peer -> Value in
                guard case let .channel(channel)? = peer else {
                    return .record(["ready": .bool(true), "channel": .null])
                }
                let flags = channel.flags
                return .record([
                    "ready": .bool(true),
                    "channel": .record([
                        "isForum": .bool(flags.contains(.isForum)),
                        "displayForumAsSidebar": .bool(flags.contains(.displayForumAsSidebar)),
                        "displayForumAsTabs": .bool(flags.contains(.displayForumAsTabs)),
                    ]),
                ])
            }
            |> distinctUntilChanged
            |> deliverOnMainQueue
            let subscription = state.start(next: update)
            return { subscription.dispose() }
        }
        libraries.implementAction("forumSettings.save") { args, call in
            guard args.count == 3, let mode = args[2].asString, ["sidebar", "tabs", "list"].contains(mode) else { return }
            let event = args[0].text
            let isForum = args[1].isTruthy
            let request = peer |> take(1) |> castError(ConvertGroupToSupergroupError.self)
            |> mapToSignal { peer -> Signal<PeerId?, ConvertGroupToSupergroupError> in
                guard let peer else { return .fail(.generic) }
                let target: Signal<PeerId, ConvertGroupToSupergroupError>
                switch peer {
                case let .legacyGroup(group):
                    guard isForum else { return .fail(.generic) }
                    if let migrated = group.migrationReference {
                        target = .single(migrated.peerId)
                    } else {
                        target = context.engine.peers.convertGroupToSupergroup(peerId: group.id)
                    }
                case let .channel(channel):
                    target = .single(channel.id)
                default:
                    return .fail(.generic)
                }
                return target |> mapToSignal { id in
                    activePeerId.set(id)
                    return context.engine.peers.setChannelForumMode(
                        id: id,
                        isForum: isForum,
                        displayForumAsTabs: isForum && mode != "list",
                        displayForumAsSidebar: isForum && mode == "sidebar"
                    )
                    |> map { _ -> PeerId? in }
                    |> then(.single(id == peer.id ? nil : id))
                    |> castError(ConvertGroupToSupergroupError.self)
                }
            }
            let tracked = request |> afterDisposed {
                call.send(event, [])
            }
            _ = showModalProgress(signal: tracked, for: context.window).startStandalone(next: { id in
                if let id {
                    upgraded?(id)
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
        return libraries
    }
}
