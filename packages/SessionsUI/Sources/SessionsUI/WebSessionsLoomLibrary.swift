import Cocoa
import ModalAlerts
import DateUtils
import HiddenChatHooks
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

enum WebSessionsLoomLibrary {
    static func record(_ state: WebSessionsContextState, visibility: FeatureHiddenChatsVisibility?, removed: Set<Int64>) -> Value {
        let sessions = state.sessions.filter { !removed.contains($0.hash) && (visibility?.allowsActivity(from: $0.botId) ?? true) }
        let items: [Value] = sessions.compactMap { auth in
            guard let peer = state.peers[auth.botId]?._asPeer() else { return nil }
            return .record([
                "id": .string(String(auth.hash)),
                "title": .string(peer.displayTitle),
                "avatar": .string(LoomPeerAvatars.name(peer.id)),
                "domain": .string(auth.domain),
                "browser": .string(auth.browser),
                "platform": .string(auth.platform),
                "ip": .string(auth.ip),
                "region": .string(auth.region),
                "date": .string(DateUtils.string(forMessageListDate: auth.dateActive)),
            ])
        }
        return .record([
            "ready": .bool(true),
            "loading": .bool(state.isLoadingMore),
            "count": .int(state.sessions.count),
            "items": .list(items),
        ])
    }

    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.webSessions, LoomTelegramLibraries.navigate])
        libraries.useFullHeaderConfirmations(fallbackWindow: context.window)
        let removed = ValuePromise<Set<Int64>>(Set(), ignoreRepeated: true)
        var removedValue = Set<Int64>()

        libraries.implementSource("webSessions.state") { _, call, update in
            let avatars = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }.map { screen -> LoomPeerAvatars in
                if let avatars = screen.images as? LoomPeerAvatars { return avatars }
                let avatars = LoomPeerAvatars(account: context.account, fallback: screen.images)
                screen.images = avatars
                return avatars
            }
            let visibility = FeatureHiddenChatsHooks.context(for: context.account).visibility |> map(Optional.init)
            let disposable = (combineLatest(context.webSessions.state, visibility, removed.get()) |> deliverOnMainQueue).start(next: { state, visibility, removed in
                avatars?.update(state.peers.values.map { $0._asPeer() })
                update(record(state, visibility: visibility, removed: removed))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("navigate.back") { _, call in
            guard let view = call.origin as? NSView,
                  let screen = LoomScreenController.owner(of: view),
                  screen.navigationController?.controller === screen else { return }
            screen.leave()
        }
        libraries.implementAction("webSessions.remove") { args, _ in
            guard let hash = Int64(args.first?.text ?? "") else { return }
            _ = showModalProgress(signal: context.webSessions.remove(hash: hash), for: context.window).start(next: { success in
                if success {
                    removedValue.insert(hash)
                    removed.set(removedValue)
                } else {
                    alert(for: context.window, info: L.unscoped.unknownError)
                }
            })
        }
        libraries.implementAction("webSessions.removeAll") { _, _ in
            _ = showModalProgress(signal: context.webSessions.removeAll(), for: context.window).start(next: { success in
                if !success {
                    alert(for: context.window, info: L.unscoped.unknownError)
                }
            })
        }
        return libraries
    }
}
