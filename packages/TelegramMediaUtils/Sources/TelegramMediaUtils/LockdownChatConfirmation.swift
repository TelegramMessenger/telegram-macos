import Localization
import AlertsUI
import LockdownMode
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public enum LockdownChatNavigationHooks {
    public static var isOpen: (any AccountContextProtocol, PeerId) -> Bool = { _, _ in false }
}

public func confirmLockdownChatNavigation(context: any AccountContextProtocol, peerId: PeerId, open: @escaping () -> Void) {
    if LockdownChatNavigationHooks.isOpen(context, peerId) {
        open()
    } else {
        confirmLockdownChat(context: context, peerId: peerId, scope: .extended, open: open)
    }
}

public func confirmLockdownChat(context: any AccountContextProtocol, peerId: PeerId, scope: LockdownMode.Scope = .baseline, open: @escaping () -> Void) {
    authorizeLockdownChat(context: context, peerId: peerId, scope: scope) { confirmed in
        if confirmed { open() }
    }
}

public func confirmLockdownChatSignal(context: any AccountContextProtocol, peerId: PeerId, scope: LockdownMode.Scope = .baseline) -> Signal<Bool, NoError> {
    return Signal { subscriber in
        let cancelled = Atomic(value: false)
        authorizeLockdownChat(context: context, peerId: peerId, scope: scope) { confirmed in
            if !cancelled.with({ $0 }) {
                subscriber.putNext(confirmed)
                subscriber.putCompletion()
            }
        }
        return ActionDisposable { _ = cancelled.swap(true) }
    } |> runOn(.mainQueue())
}

public func authorizeLockdownChat(context: any AccountContextProtocol, peerId: PeerId, scope: LockdownMode.Scope = .baseline, completion: @escaping (Bool) -> Void) {
    let scope: LockdownMode.Scope = peerId.namespace == Namespaces.Peer.SecretChat ? .extended : scope
    guard peerId != context.peerId, LockdownMode.requiresChatAuthorization(scope: scope) else {
        completion(true)
        return
    }
    if peerId.namespace == Namespaces.Peer.SecretChat {
        _ = (context.account.postbox.transaction { transaction -> PeerId? in
            (transaction.getPeer(peerId) as? TelegramSecretChat)?.regularPeerId
        } |> deliverOnMainQueue).startStandalone(next: { regularPeerId in
            guard let regularPeerId else {
                completion(false)
                return
            }
            authorizeLockdownChat(context: context, peerId: regularPeerId, scope: scope, completion: completion)
        })
        return
    }
    guard peerId.namespace == Namespaces.Peer.CloudUser else {
        completion(true)
        return
    }

    let peer = TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
    let contact = TelegramEngine.EngineData.Item.Peer.IsContact(id: peerId)
    _ = (context.engine.data.get(peer, contact) |> deliverOnMainQueue).startStandalone(next: { peer, isContact in
        var isBot = false
        if case let .user(user) = peer, user.botInfo != nil {
            isBot = true
        }
        let category: LockdownMode.Category = isBot ? .bots : .nonContactChats
        if isContact && !isBot {
            completion(true)
            return
        }
        let name = peer?._asPeer().displayTitle ?? strings().lockdownChatConfirmationThisPerson
        let title = isBot ? "Open Bot Chat?" : strings().lockdownChatConfirmationOpenNonContactChatTitle //TODOLANG
        let information = isBot ? "\(name) is a bot." : strings().lockdownChatConfirmationNonContactInfo(name) //TODOLANG
        let blockedInformation = isBot ? "Bot chats are blocked by your Lockdown Mode settings." : "Chats with people outside your contacts are blocked by your Lockdown Mode settings." //TODOLANG
        confirmLockdownCategory(for: context.window, category: category, scope: isBot ? .extended : scope, title: title, information: information, action: strings().lockdownChatConfirmationOpenChat, blockedInformation: blockedInformation, completion: completion)
    })
}
