import InputDataUI
import Localization
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

extension PeerInvitationImportersContext: @retroactive LoomScreenLibrary {}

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
    public func openPrivacyLimited(_ peerId: EnginePeer.Id, _ failures: [(EnginePeer.Id, AddChannelMemberError)]) -> EnginePeer.Id? {
        let bot = failures.compactMap { if case let .bot(id) = $0.1 { id } else { nil } }.first
        let limited = failures.filter {
            switch $0.1 {
            case .bot: false
            case .botDoesntSupportGroups, .tooMuchBots: bot == nil
            default: true
            }
        }
        guard !limited.isEmpty else { return bot }
        let restricted = limited.compactMap { if case let .restricted(peer) = $0.1 { (id: $0.0, peer: peer) } else { nil } }
        let ids = restricted.map { Value.int(Int($0.id.toInt64())) }, forbidden = restricted.compactMap(\.peer)
        if !ids.isEmpty { LoomScreens.open("invite.privacyLimited", context: self, state: ["peerId": .int(Int(peerId.toInt64())), "ids": .list(ids)], native: ["forbidden": forbidden], presentation: .modal) }
        guard let refusal = limited.first(where: { if case .restricted = $0.1 { false } else { true } })?.1 else { return nil }
        _ = (engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).startStandalone(next: { [hostWindow] peer in
            let isChannel = if case let .channel(channel)? = peer, case .broadcast = channel.info { true } else { false }
            let key = switch refusal {
            case .notMutualContact: isChannel ? "ChannelInfo.AddUserLeftError" : "GroupInfo.AddUserLeftError"
            case .limitExceeded: isChannel ? "Channel.ErrorAddTooMuch" : "Group.UsersTooMuchError"
            case .tooMuchJoined: "Invite.ChannelsTooMuch"
            case .kicked: "Channel.AddUserKickedError"
            case .botDoesntSupportGroups: "Channel.BotDoesntSupportGroups"
            case .tooMuchBots: "Channel.TooMuchBots"
            default: "UnknownError"
            }
            LoomAppUI.infoAbove(translate(key: key, []), for: hostWindow)
        })
        return nil
    }
}

extension LoomAppDataAccountHooks {
    public mutating func setPages(present: @escaping ([EngineRawPeer], LoomCall) -> Void, openPeer: @escaping (EnginePeer.Id, LoomCall) -> Void, openMessage: @escaping (EngineMessage.Id, LoomCall) -> Void,
                                  openURL: @escaping (String, LoomCall) -> Void) {
        (self.present, self.openPeer, self.openMessage, self.openURL) = (present, openPeer, openMessage, openURL)
    }

    public init(context: any AccountContextProtocol, visibility: Signal<LoomTelegramReadVisibility, NoError>) {
        self.init(visibility: visibility)
        self.context = context
        present = { [engine = context.engine] in LoomPeerAvatars.source($1, account: engine.account)?.update($0) }
        chatLocation = context.openChatLocations |> map { ($0?.peerId, $0?.threadId) }
        presentStickers = { files, call in if let stickers = call.ownerScreen?.stickerFiles { files.forEach { stickers.register($0) } } }
        hostObject = { $1.ownerScreen?.hostObject($0) ?? $1.host() }
        secretText = { ($1.origin as? LoomView)?.secretField($0).text ?? "" }
        openPrivacyLimited = { [weak context] in context?.openPrivacyLimited($0, $1) }
        share = { [weak context] url, call in
            guard let context, let modal = LoomScreens.modal("share.modal", context: context, state: ["link": .string(url)]) else { return }
            LoomScreens.present(modal, for: call.hostWindow ?? context.hostWindow)
        }
        requestPassword = { [weak context] title, desc, call, check in
            guard let context else { return }
            LoomScreens.present("input.password", context: context, state: ["promptTitle": .record(["text": .string(title)]), "description": .string(desc)], native: ["check": { check($0) |> mapError { switch $0 { case .wrong: "wrong" case .generic: "" case let .custom(m): m } } } as (String) -> Signal<Never, String>], window: call.hostWindow ?? context.hostWindow)
        }
    }
    package func screenHostObject(_ key: String, _ call: LoomCall, _ make: () -> AnyObject) -> AnyObject? { call.ownerScreen?.hostObject(key, make: make) }
    package func screenState(_ key: String, _ call: LoomCall) -> Value? { call.ownerScreen?.currentState[key] }
    package func isModalPresented(_ call: LoomCall) -> Bool { guard let m = call.ownerScreen?.hostModal, let w = m.modal?.window else { return false }; return LoomModals.controllers(in: w).contains { $0 === m } }
}
