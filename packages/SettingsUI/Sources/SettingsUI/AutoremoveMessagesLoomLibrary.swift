import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import AlertsUI
import LockdownDialogs
import LoomCore
import LoomTelegram

public enum AutoremoveMessagesLoomLibrary {
    static func make(context: any AccountContextProtocol, peer: Peer) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.autoremove])
        let id = peer.id
        let isSelf = id == context.peerId
        let canManageDestructTimer = peer.canManageDestructTimer
        let canClearHistory = peer.canClearHistory

        func canClearForEveryone(_ limits: LimitsConfiguration) -> Bool {
            id.namespace == Namespaces.Peer.CloudUser && id != context.account.peerId && !peer.isBot
                && limits.maxMessageRevokeIntervalInPrivateChats == LimitsConfiguration.timeIntervalForever
        }

        libraries.implementSource("autoremove.chat") { _, _, update in
            let timeout = context.engine.chatAutoremoveTimeout(peerId: id)
            let limits = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.Limits())
            let user = peer as? TelegramUser
            let name: Value = user.map { user in
                .record([
                    "firstName": user.firstName.map(Value.string) ?? .null,
                    "lastName": user.lastName.map(Value.string) ?? .null,
                    "phone": user.phone.map(Value.string) ?? .null,
                    "isAnonymousSavedMessages": .bool(user.id.isAnonymousSavedMessages),
                ])
            } ?? .null
            let disposable = (combineLatest(timeout, limits) |> deliverOnMainQueue).start(next: { timeout, limits in
                update(.record([
                    "ready": .bool(true),
                    "timeout": timeout.map { .int(Int($0)) } ?? .null,
                    "canManageDestructTimer": .bool(canManageDestructTimer),
                    "canClearHistory": .bool(canClearHistory),
                    "isSelf": .bool(isSelf),
                    "isSecretChat": .bool(peer is TelegramSecretChat),
                    "isCloudUser": .bool(id.namespace == Namespaces.Peer.CloudUser),
                    "isAccountPeer": .bool(id == context.account.peerId),
                    "isBot": .bool(peer.isBot),
                    "revokeInterval": .int(Int(limits.maxMessageRevokeIntervalInPrivateChats)),
                    "user": name,
                    "title": user == nil ? .string(peer.displayTitle) : .null,
                ]))
            })
            return { disposable.dispose() }
        }

        libraries.implementAction("autoremove.saveTimer") { args, call in
            guard args.count == 2 else { return }
            let event = args[0].text
            guard canManageDestructTimer, !isSelf, let timeout = args[1].asInt.flatMap(Int32.init(exactly:)), timeout >= 0 else {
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

extension TelegramEngine {
    fileprivate func chatAutoremoveTimeout(peerId: PeerId) -> Signal<Int32?, NoError> {
        account.viewTracker.peerView(peerId)
        |> map { view in
            let cachedData = view.cachedData
            let cachedTimeout = (cachedData as? CachedGroupData)?.autoremoveTimeout
                ?? (cachedData as? CachedChannelData)?.autoremoveTimeout
                ?? (cachedData as? CachedUserData)?.autoremoveTimeout
            return cachedTimeout?.timeout?.peerValue
        }
    }
}
