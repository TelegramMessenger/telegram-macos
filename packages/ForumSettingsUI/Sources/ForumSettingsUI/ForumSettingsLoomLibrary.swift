import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

enum ForumDisplayMode: Equatable {
    case sidebar
    case tabs
    case list
}

enum ForumSettingsLoomLibrary {
    static func record(isForum: Bool, mode: ForumDisplayMode) -> Value {
        let display: String
        switch mode {
        case .sidebar: display = "sidebar"
        case .tabs: display = "tabs"
        case .list: display = "list"
        }
        return .record(["ready": .bool(true), "isForum": .bool(isForum), "mode": .string(display)])
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.forumSettings])
        libraries.implementSource("forumSettings.state") { _, _, update in
            let state = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            |> map { peer -> Value in
                guard case let .channel(channel)? = peer else {
                    return record(isForum: false, mode: .tabs)
                }
                let flags = channel.flags
                let mode: ForumDisplayMode
                if flags.contains(.displayForumAsSidebar) {
                    mode = .sidebar
                } else if flags.contains(.displayForumAsTabs) {
                    mode = .tabs
                } else {
                    mode = .list
                }
                return record(isForum: flags.contains(.isForum), mode: mode)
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
            let request = context.engine.peers.setChannelForumMode(
                id: peerId,
                isForum: isForum,
                displayForumAsTabs: mode != "list",
                displayForumAsSidebar: isForum && mode == "sidebar"
            )
            let tracked = request |> afterDisposed {
                call.send(event, [])
            }
            _ = showModalProgress(signal: tracked, for: context.window).startStandalone()
        }
        return libraries
    }
}
