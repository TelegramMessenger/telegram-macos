import Foundation
import FoundationUtils
import InputDataUI
import Localization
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

extension LoomAppDataAccountHooks {
    public mutating func setPages(present: @escaping ([Peer], LoomCall) -> Void, openPeer: @escaping (PeerId, LoomCall) -> Void, openMessage: @escaping (MessageId, LoomCall) -> Void,
                                  openURL: @escaping (String, LoomCall) -> Void, share: @escaping (String, LoomCall) -> Void, block: @escaping (PeerId, Bool, LoomCall) -> Void) {
        (self.present, self.openPeer, self.openMessage, self.openURL, self.share, self.block) = (present, openPeer, openMessage, openURL, share, block)
    }

    public init(context: any AccountContextProtocol & LoomBackendContext, visibility: Signal<LoomTelegramReadVisibility, NoError>) {
        self.init(visibility: visibility)
        (self.context, accountManager) = (context, context.sharedContext.accountManager)
        present = { [engine = context.engine] in LoomPeerAvatars.source($1, account: engine.account)?.update($0) }
        languageCode = appearanceSignal |> map { Optional($0.language.baseLanguageCode) }
        activeAccounts = context.sharedContext.activeAccountsWithInfo |> map { primary, accounts in accounts.map { ($0.account, $0.peer, $0.account.id == primary) } }
        chatLocation = context.globalPeerHandler.get() |> map { ($0?.peerId, $0?.threadId) }
        (avatarName, stickerName) = (LoomPeerAvatars.name, LoomStickerFiles.name)
        savedAvatarName = { LoomPeerAvatars.savedLookName($0, accountPeerId: $0) }
        isCopyProtected = { $0.isCopyProtected(cachedData: $1) }
        presentStickers = { files, call in if let stickers = call.ownerScreen?.stickerFiles { files.forEach { stickers.register($0) } } }
        stickerFile = { $1.ownerScreen?.stickerFiles.file($0) }
        listDate = { DateUtils.string(forMessageListDate: $0) ?? "" }
        localizationRevision = { ObjectIdentifier(appCurrentLanguage).hashValue }
        forumTopics = { chatListViewForLocation(chatListLocation: .forum(peerId: $1), location: .Initial(100, nil), filter: nil, account: $0) |> map { $0.list } }
        hostObject = { $1.ownerScreen?.hostObject($0) ?? $1.ownerScreen?.host() }
        joinRequests = { $0.host() }
        workspace = { ($0.ownerScreen?.hostObject("developer.workspace") as AnyObject?) as? any LoomWorkspaceEditing }
        secretText = { ($1.origin as? LoomView)?.secretField($0).text ?? "" }
        pendingUpgrade = { [weak context] signal in context.map { pendingToast(signal, for: $0.hostWindow) } ?? signal }
        pending = { [weak context] signal, call in (call.hostWindow ?? context?.hostWindow).map { pendingToast(signal, for: $0, shouldPresent: { !call.isCancelled }) } ?? signal }
        moreChannelMembers = { [weak context] id, call in if let context, let h = (call.ownerScreen?.hostObject("peers.channelMembers.ctrl") as Atomic<PeerChannelMemberCategoryControl?>?)?.with({ $0 }) { context.peerChannelMemberCategoriesContextsManager.loadMore(peerId: id, control: h) } }
        updateMemberRank = { [weak context] id, member, rank, call in (call.ownerScreen?.hostObject("peers.memberRankParticipant") as Atomic<RenderedChannelParticipant>?).flatMap { p in context?.peerChannelMemberCategoriesContextsManager.updateChatRank(peerId: id, memberId: member, rank: rank, participant: p.with { $0 }) } }
        onlineCounts = { [weak context] id, recentOnly in
            guard let manager = context?.peerChannelMemberCategoriesContextsManager else { return .single(nil) }
            return recentOnly ? manager.recentOnline(peerId: id) |> map { (total: nil, recent: $0) } : manager.recentOnlineSmallCounts(peerId: id) |> map { (total: $0.total, recent: $0.recent) }
        }
        openPrivacyLimited = { [weak context] id, ids, forbidden in if let context { LoomScreens.open("invite.privacyLimited", context: context, state: ["peerId": .int(Int(id.toInt64())), "ids": .list(ids.map { .int(Int($0.toInt64())) })], native: ["forbidden": forbidden], presentation: .modal) } }
        requestPassword = { [weak context] title, desc, call, check in
            guard let context else { return }
            LoomScreens.present("input.password", context: context, state: ["promptTitle": .record(["text": .string(title)]), "description": .string(desc)], native: ["check": { check($0) |> mapError { switch $0 { case .wrong: "wrong" case .generic: "" case let .custom(m): m } } } as (String) -> Signal<Never, String>], window: call.hostWindow ?? context.hostWindow)
        }
        pickCommunityChat = { [weak context] title, excluded, event, call in
            guard let context else { return EmptyDisposable }
            return (LoomPeerPicker.present(window: context.hostWindow, context: context, title: title, source: .communityChats(excludePeerIds: excluded), limit: 1) |> take(1) |> deliverOnMainQueue).start(next: { if let id = $0.first { call.send(event, [.string(String(id.toInt64()))]) } })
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
