import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

extension PeerInvitationImportersContext: @retroactive LoomScreenLibrary {}
extension PeerChannelMemberCategoriesContextsManager: LoomMemberRequests {}

public extension LoomAppDataAppBackend {
    convenience init(accountManager: AccountManager<TelegramAccountManagerTypes>, hooks: LoomAppDataAppHooks) {
        self.init(accountManager: accountManager, hooks: hooks) { $1.ownerScreen?.hostObject($0) }
    }
}

extension LoomPeerAvatars {
    public static func source(_ call: LoomCall, account: Account) -> (any LoomPeerAvatarSource)? {
        guard let screen = call.ownerScreen else { return nil }
        if let avatars = screen.images as? any LoomPeerAvatarSource { return avatars }
        let avatars = make(account: account, fallback: screen.images)
        screen.images = avatars
        return avatars
    }
}

extension AccountContextProtocol {
    @discardableResult
    public func openPrivacyLimited(_ peerId: PeerId, _ failures: [(PeerId, AddChannelMemberError)]) -> PeerId? {
        let limited = failures.filter { switch $0.1 { case .bot, .botDoesntSupportGroups, .tooMuchBots: false default: true } }
        guard !limited.isEmpty else { return failures.compactMap { if case let .bot(id) = $0.1 { id } else { nil } }.first }
        let ids = limited.map { Value.int(Int($0.0.toInt64())) }, forbidden = limited.compactMap { if case let .restricted(peer) = $0.1 { peer } else { nil } }
        LoomScreens.open("invite.privacyLimited", context: self, state: ["peerId": .int(Int(peerId.toInt64())), "ids": .list(ids)], native: ["forbidden": forbidden], presentation: .modal)
        return nil
    }
}

extension LoomAppDataAccountHooks {
    public mutating func setPages(present: @escaping ([Peer], LoomCall) -> Void, openPeer: @escaping (PeerId, LoomCall) -> Void, openMessage: @escaping (MessageId, LoomCall) -> Void,
                                  openURL: @escaping (String, LoomCall) -> Void, share: @escaping (String, LoomCall) -> Void, block: @escaping (PeerId, Bool, LoomCall) -> Void) {
        (self.present, self.openPeer, self.openMessage, self.openURL, self.share, self.block) = (present, openPeer, openMessage, openURL, share, block)
    }

    public init(context: any AccountContextProtocol & LoomBackendContext, visibility: Signal<LoomTelegramReadVisibility, NoError>) {
        self.init(visibility: visibility)
        (self.context, accountManager) = (context, context.sharedContext.accountManager)
        present = { [engine = context.engine] in LoomPeerAvatars.source($1, account: engine.account)?.update($0) }
        activeAccounts = context.sharedContext.activeAccountsWithInfo |> map { primary, accounts in accounts.map { ($0.account, $0.peer, $0.account.id == primary) } }
        chatLocation = context.globalPeerHandler.get() |> map { ($0?.peerId, $0?.threadId) }
        savedAvatarName = { LoomPeerAvatars.savedLookName($0, accountPeerId: $0) }
        presentStickers = { files, call in if let stickers = call.ownerScreen?.stickerFiles { files.forEach { stickers.register($0) } } }
        forumTopics = { chatListViewForLocation(chatListLocation: .forum(peerId: $1), location: .Initial(100, nil), filter: nil, account: $0) |> map { $0.list } }
        hostObject = { $1.ownerScreen?.hostObject($0) ?? $1.host() }
        secretText = { ($1.origin as? LoomView)?.secretField($0).text ?? "" }
        pendingUpgrade = { [weak context] signal in context.map { pendingToast(signal, for: $0.hostWindow) } ?? signal }
        pending = { [weak context] signal, call in (call.hostWindow ?? context?.hostWindow).map { pendingToast(signal, for: $0, shouldPresent: { !call.isCancelled }) } ?? signal }
        openPrivacyLimited = { [weak context] in context?.openPrivacyLimited($0, $1) }
        requestPassword = { [weak context] title, desc, call, check in
            guard let context else { return }
            LoomScreens.present("input.password", context: context, state: ["promptTitle": .record(["text": .string(title)]), "description": .string(desc)], native: ["check": { check($0) |> mapError { switch $0 { case .wrong: "wrong" case .generic: "" case let .custom(m): m } } } as (String) -> Signal<Never, String>], window: call.hostWindow ?? context.hostWindow)
        }
        passwordFlow = { call in
            guard let screen = call.ownerScreen, ["settings.twostep", "settings.twostep.entry", "settings.twostep.reset"].contains(screen.screenId) else { return nil }
            let passwords = screen.hostObject("twoStep.credentials") { LoomPasswordFlow.Credentials() }
            return screen.hostObject("twoStep.flow") { LoomPasswordFlow(passwords) }
        }
    }
    package func screenHostObject(_ key: String, _ call: LoomCall, _ make: () -> AnyObject) -> AnyObject? { call.ownerScreen?.hostObject(key, make: make) }
    package func screenState(_ key: String, _ call: LoomCall) -> Value? { call.ownerScreen?.currentState[key] }
    package func isModalPresented(_ call: LoomCall) -> Bool { guard let m = call.ownerScreen?.hostModal, let w = m.modal?.window else { return false }; return LoomModals.controllers(in: w).contains { $0 === m } }
}
