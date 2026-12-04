import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import Localization
import AlertsUI
import InputDataUI
import LoomCore
import LoomTelegram

public enum AutoremoveMessagesLoomLibrary {
    static func make(context: any AccountContextProtocol, peer: Peer) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.autoremove])
        let id = peer.id
        let isSelf = id == context.peerId
        let canSetTimer = peer.canManageDestructTimer && !isSelf
        let canClearHistory = peer.canClearHistory

        func canClearForEveryone(_ limits: LimitsConfiguration) -> Bool {
            id.namespace == Namespaces.Peer.CloudUser && id != context.account.peerId && !peer.isBot
                && limits.maxMessageRevokeIntervalInPrivateChats == LimitsConfiguration.timeIntervalForever
        }

        libraries.implementSource("autoremove.chat") { _, _, update in
            let peerView = context.account.viewTracker.peerView(id)
            let limits = context.account.postbox.preferencesView(keys: [PreferencesKeys.limitsConfiguration])
            let disposable = (combineLatest(peerView, limits) |> deliverOnMainQueue).start(next: { view, preferences in
                let cachedData = view.cachedData
                let cachedTimeout = (cachedData as? CachedGroupData)?.autoremoveTimeout
                    ?? (cachedData as? CachedChannelData)?.autoremoveTimeout
                    ?? (cachedData as? CachedUserData)?.autoremoveTimeout
                let limits = preferences.values[PreferencesKeys.limitsConfiguration]?.get(LimitsConfiguration.self) ?? .defaultValue
                update(.record([
                    "ready": .bool(true),
                    "timeout": .int(Int(cachedTimeout?.timeout?.peerValue ?? 0)),
                    "canSetTimer": .bool(canSetTimer),
                    "canClearHistory": .bool(canClearHistory),
                    "canClearForEveryone": .bool(canClearForEveryone(limits)),
                    "kind": .string(isSelf ? "saved" : peer is TelegramSecretChat ? "secret" : peer is TelegramUser ? "user" : "group"),
                    "title": .string(peer.displayTitle),
                ]))
            })
            return { disposable.dispose() }
        }

        libraries.implementAction("autoremove.saveTimer") { args, call in
            guard args.count == 2 else { return }
            let event = args[0].text
            guard canSetTimer, let timeout = args[1].asInt.flatMap(Int32.init(exactly:)), timeout >= 0 else {
                call.send(event, [.string("failed")])
                return
            }
            let finished = Atomic(value: false)
            let signal = context.engine.peers.setChatMessageAutoremoveTimeoutInteractively(peerId: id, timeout: timeout == 0 ? nil : timeout)
            |> deliverOnMainQueue
            |> afterDisposed {
                DispatchQueue.main.async {
                    if !finished.swap(true) {
                        call.send(event, [.string("cancelled")])
                    }
                }
            }
            _ = showModalProgress(signal: signal, for: context.window).start(error: { _ in
                if !finished.swap(true) {
                    call.send(event, [.string("failed")])
                }
            }, completed: {
                if !finished.swap(true) {
                    call.send(event, [.string("saved")])
                }
            })
        }

        libraries.implementAction("autoremove.clearHistory") { args, call in
            guard canClearHistory, let view = call.origin as? NSView else { return }
            let forEveryone = args[1].isTruthy
            let clear = args[2].text
            confirmLockdownDestructiveAction(for: context.window, title: clear, information: peer.compactDisplayTitle, action: clear) { [weak view] authorized in
                guard view?.window != nil else { return }
                guard authorized, !forEveryone || canClearForEveryone(context.limitConfiguration) else {
                    call.send(args[0].text, [.bool(false)])
                    return
                }
                _ = context.engine.messages.clearHistoryInteractively(peerId: id, threadId: nil, type: forEveryone ? .forEveryone : .forLocalPeer).start()
                call.send(args[0].text, [.bool(true)])
            }
        }

        return libraries
    }
}
