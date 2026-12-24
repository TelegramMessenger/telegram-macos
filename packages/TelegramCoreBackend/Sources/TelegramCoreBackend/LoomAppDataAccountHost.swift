import Foundation
import FoundationUtils
import InputDataUI
import LocalAgent
import Localization
import LoomCore; import LoomUI
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore; import TelegramTheme; import TelegramUtils
@_exported import TelegramEngineBackend
import WalletContext

extension LoomAppDataAuthBackend: LoomScreenLibrary {}
extension PeerInvitationImportersContext: @retroactive LoomScreenLibrary {}
extension PeerChannelMemberCategoriesContextsManager: LoomMemberRequests {}
extension LoomBackendContext {
    @available(macOS 10.15, *) var walletContext: WalletContext? { (self as? any LoomWalletAccount)?.walletContext }
}

public extension LoomAppDataAppBackend {
    convenience init(accountManager: AccountManager<TelegramAccountManagerTypes>, hooks: LoomAppDataAppHooks) {
        self.init(accountManager: accountManager, hooks: hooks) { $1.ownerScreen?.hostObject($0) }
    }
}

extension LoomAppDataAccountHooks {
    public typealias WalletIcons = (update: ([Int64: WalletTonConnectIcon]) -> Void, loaded: Signal<Set<String>, NoError>, operation: MetaDisposable)
    public typealias AIShortcuts = (store: AIShortcutStore, changes: Signal<Int, NoError>, changed: () -> Void, hasContents: () -> Bool, hasChat: () -> Bool, edit: (AIShortcut?, String, LoomCall) -> Void, run: (AIShortcut) -> Void)
    public typealias AIProfile = (store: AIAssistantConversations, changes: Signal<Void, NoError>, taskChanges: Signal<Void, NoError>, chatAgents: (Int64) -> [Int], chatAgentHooks: (Int, Int64) -> [LocalAgentHook], agentName: (Int) -> String?, addAgent: (Int, Int64, Int32, @escaping (String?) -> Void) -> Void, removeAgent: (Int, Int64, @escaping (String?) -> Void) -> Void, chatAction: (String, Int32, Value, LoomCall) -> Void, agentAction: (String, LocalAgentCustomAgent?, LocalAgentGroup?, [Int], String?, LoomCall) -> Void, askName: (String, String, LoomCall, @escaping (String) -> Void) -> Void, deleteGroup: (Int32, @escaping (Bool) -> Void) -> Bool, openNav: (String, [String: Value], [String: Any], ((Value) -> Void)?) -> Bool, openAccess: (String, String, @escaping () -> Void) -> Void, close: () -> Void, showError: (LocalAgentError) -> Void, setAnimation: (TelegramMediaFile?, @escaping () -> Void) -> Bool, agent: LocalAgentCustomAgent?, group: LocalAgentGroup?, missingGroupError: (Int) -> String)
    public typealias AISidebar = (store: AIAssistantConversations, changes: Signal<Void, NoError>, taskChanges: Signal<Void, NoError>, groupsSupported: Bool, groupsFeature: String, hooks: () -> [LocalAgentHook], isBlank: (Int32) -> Bool, isBusy: (Int32) -> Bool, group: (AIAssistantConversation) -> LocalAgentGroup?, groupPeer: (AIAssistantConversation) -> Peer?, agentPeers: ([LocalAgentCustomAgent]) -> [Int: Peer], settle: () -> Void, updatePeers: ([Peer]) -> Void, setAnimatedAvatars: ([String: (LocalAgentAvatar, TelegramMediaFile)], @escaping (String) -> Void) -> Void, dragSection: (String, CGFloat, Bool, [String], LoomCall) -> Void, observeTab: (Bool, Bool, LoomCall, @escaping (Value) -> Void) -> () -> Void, setTab: (Bool, Bool) -> Void, uiAction: (String, Value, Value, Any?, LoomCall, @escaping (String, Int) -> Void) -> Void)
    public typealias AIUI = (openAgentCreator: (LoomCall, String) -> Void, createGroup: (LoomCall, String, String, [Int]) -> Void, pickChat: (LoomCall, @escaping (PeerId) -> Void) -> Void, pickEmoji: (LoomCall, String, @escaping (String, Int64?) -> Void) -> Void, openDictatorRelease: (String) -> Void, clearHistory: () -> Void, openHarness: (Bool) -> Void, shortcuts: (LoomCall) -> AIShortcuts?, profile: (LoomCall) -> AIProfile?, animatedEmojies: (Set<String>) -> Signal<[String: StickerPackItem], NoError>, saveAgentEditor: (LoomCall, String, String, Bool, @escaping (LocalAgentError?) -> Void) -> Void, sidebar: (LoomCall) -> AISidebar?)
    private var additions: LoomWalletAndAssistant? { features as? LoomWalletAndAssistant }
    public var walletIcons: (LoomCall) -> WalletIcons? { get { additions?.walletIcons ?? { _ in nil } } nonmutating set { additions?.walletIcons = newValue } }
    public var aiUI: AIUI? { get { additions?.aiUI } nonmutating set { additions?.aiUI = newValue } }
    public init(context: any AccountContextProtocol & LoomWalletAccount, present: @escaping ([Peer], LoomCall) -> Void,
                visibility: Signal<LoomTelegramReadVisibility, NoError>, openPeer: @escaping (PeerId, LoomCall) -> Void,
                openMessage: @escaping (MessageId, LoomCall) -> Void, openURL: @escaping (String, LoomCall) -> Void,
                share: @escaping (String, LoomCall) -> Void, block: @escaping (PeerId, Bool, LoomCall) -> Void) {
        self.init(visibility: visibility)
        (self.present, self.openPeer, self.openMessage, self.openURL, self.share, self.block) = (present, openPeer, openMessage, openURL, share, block)
        (self.context, features, accountManager) = (context, LoomWalletAndAssistant(), context.sharedContext.accountManager)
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
    func screenHostObject(_ key: String, _ call: LoomCall, _ make: () -> AnyObject) -> AnyObject? { call.ownerScreen?.hostObject(key, make: make) }
    func screenState(_ key: String, _ call: LoomCall) -> Value? { call.ownerScreen?.currentState[key] }
    func isModalPresented(_ call: LoomCall) -> Bool { guard let m = call.ownerScreen?.hostModal, let w = m.modal?.window else { return false }; return LoomModals.controllers(in: w).contains { $0 === m } }
}

final class LoomWalletAndAssistant: LoomBackendFeatures {
    var aiUI: LoomAppDataAccountHooks.AIUI?, walletIcons: (LoomCall) -> LoomAppDataAccountHooks.WalletIcons? = { _ in nil }
    private var destinations: [ObjectIdentifier: AnyObject] = [:]

    func observe(_ requestRead: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        let read = requestRead.operation, engine = backend.engine, hooks = backend.hooks
        if read == .walletRecipients, #available(macOS 10.15, *), let target = hooks.hostObject("walletDestination", call) as? any LoomWalletDestination {
            let key = ObjectIdentifier(target)
            let lookup = WalletLookup(engine, hooks, target, emit)
            destinations[key] = lookup
            lookup.start()
            return { [weak self] in
                lookup.cancel()
                if self?.destinations[key] === lookup { self?.destinations[key] = nil }
            }
        }
        if read == .collectible, #available(macOS 10.15, *), let slot = backend.collectibleSlot(call) { return backend.watchCollectible(slot, emit) }
        if read == .walletKeys, #available(macOS 10.15, *), let keys = backend.walletKeys(call) { return backend.observeKeys(keys, emit) }
        if read == .secretWords, let words = backend.protectedWords(call) { return backend.observeWords(words, call, emit) }
        if read == .walletDashboard, #available(macOS 10.15, *), let slot = backend.dashboard(call) {
            slot.attach(call)
            return backend.observeDashboard(slot, emit)
        }
        if read == .transferDraft, #available(macOS 10.15, *), let slot = backend.transferDraft(call) { return backend.observeTransfer(slot, emit) }
        if read == .transferReview, #available(macOS 10.15, *), let review = backend.transferReview(call) { return backend.observeReview(review, emit) }
        if read == .walletRequest, #available(macOS 10.15, *), let approval = hooks.hostObject("walletApproval", call) as? any LoomWalletApproval {
            return backend.walletRequest(approval, call: call, emit: emit)
        }
        if read == .walletApps, #available(macOS 10.15, *), let wallet = hooks.context?.walletContext {
            return backend.walletApps(wallet, icons: walletIcons(call), emit: emit)
        }
        if read == .walletCard, let source = hooks.walletCard(call) {
            source.attach(call)
            let cards = engine.data.subscribe(EngineItem.Peer.CachedData(id: PeerId(source.id)))
            |> map { ($0 as? CachedUserData)?.walletCard } |> distinctUntilChanged
            let accountId = engine.account.peerId.toInt64()
            return combineLatest(queue: .mainQueue(), cards, source.state).start(next: { card, wallet in
                let staked = wallet.2 ?? card?.stakedBalance
                let balance = card?.totalBalance(staked: staked)
                source.render(card, wallet.1, balance)
                emit(LoomAppDataUpdate(["peerId": .integer(source.id), "accountPeerId": .integer(accountId), "name": .string(source.name),
                    "walletAddress": .optionalString(wallet.0), "balance": .optionalInt(balance), "staked": .optionalInt(staked), "reward": .optionalInt(wallet.3 ?? card?.monthlyProfit), "address": .optionalString(card?.address)]))
            }).dispose
        }
        return [.collectible, .walletDashboard, .transferDraft, .transferReview].contains(read) ? {} : nil
    }

    func observe(_ requestRead: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (Value) -> Void) -> (() -> Void)? {
        backend.aiAssistantObserve(requestRead, call, emit)
    }

    func signal(_ requestRead: LoomReadRequest, _ backend: LoomAppDataAccountBackend) -> AppDataSignal? {
        switch requestRead.fields {
        case .staking(let inputMode, let inputActive):
            guard #available(macOS 10.15, *), let wallet = backend.hooks.context?.walletContext, !inputMode.isEmpty else { return .single(.emptyUpdate) }
            return backend.staking(wallet, history: inputMode == "history", active: inputActive) |> map { LoomAppDataUpdate($0) }
        case .walletRate:
            guard #available(macOS 10.15, *), let wallet = backend.hooks.context?.walletContext else { return .single(LoomAppDataUpdate(["unitsPerGram": .null, "currencySymbol": ""])) }
            return wallet.state |> map { state in
                let units = state.fiat.selectedRate?.unitsPerGram, symbol = state.fiat.selectedCurrency.symbol
                return LoomAppDataUpdate(["unitsPerGram": units.flatMap { $0.isFinite ? .double($0) : nil } ?? .null, "currencySymbol": .string(symbol)])
            } |> distinctUntilChanged(isEqual: { $0.value == $1.value })
        default: return nil
        }
    }

    func perform(_ requestAction: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        if backend.aiAssistantPerform(requestAction, call) { return true }
        let action = requestAction.operation, hooks = backend.hooks
        switch requestAction.fields {
        case .searchRecipients, .walletPeer, .walletRecipient, .walletReceive, .moveToGifts:
            if #available(macOS 10.15, *), case let .walletReceive(anchor) = requestAction.fields, let slot = backend.transferDraft(call) { slot.deposit(anchor: anchor, call: call); return true }
            if #available(macOS 10.15, *), action == .walletReceive, let slot = backend.dashboard(call) { slot.receiveFunds(call); return true }
            if #available(macOS 10.15, *), case let .walletReceive(address) = requestAction.fields, let slot = backend.collectibleSlot(call) {
                slot.openTopUp(walletAddress: address ?? "")
                return true
            }
            if #available(macOS 10.15, *), let target = hooks.hostObject("walletDestination", call) {
                (destinations[ObjectIdentifier(target)] as? WalletLookup)?.perform(requestAction, call)
            }
        case .craftCollectible(let address):
            if #available(macOS 10.15, *) { backend.collectibleSlot(call)?.craftCollectible(address, call) }
        case .selectCollectible, .collectiblesNext, .transferCollectible, .ownListing, .giftTrait, .giftValue, .displayOnProfile, .placeCollectible, .cardCollection:
            if #available(macOS 10.15, *) { backend.collectibleAction(requestAction, call) }
        case .showPhrase, .enterPhrase, .enableBackup, .disableBackup, .deleteWallet, .walletAnswer, .openPrevious:
            if #available(macOS 10.15, *), action == .enterPhrase, let slot = backend.dashboard(call) { slot.restoreSend(call); return true }
            if #available(macOS 10.15, *) { backend.keyAction(requestAction, call) }
        case .wordCount, .editWord, .applySuggestion, .pasteWords, .submitWords, .wordSuggestions, .clearWords, .pasteIntoWord, .wordClipboard, .cancelWords:
            backend.protectedWords(call)?.perform(requestAction, call)
        case .walletSend, .hideCollectibles, .staking, .walletTransaction, .walletNext, .showWalletCard, .refreshWalletMedia, .endTransfer, .accountProtection, .walletNotice, .walletFunds, .setFiatCurrency, .openPasscode, .walletSettings, .tonEarnings:
            if #available(macOS 10.15, *), let slot = backend.dashboard(call) { backend.dashboardAction(slot, requestAction, call) }
        case .setTransferAmount, .submitTransfer, .transferComment, .transferDetails, .transferPeer, .cancelTransfer, .dismissTransfer, .prepareTransfer, .launchTransfer, .refractDiamond:
            if #available(macOS 10.15, *), let slot = backend.transferDraft(call) { backend.transferAction(slot, requestAction) }
        case .checkFirstTransfer, .confirmTransfer, .openWallet, .setTransferComment, .toggleEncryption, .decryptComment, .returnTransfer, .sendToCounterparty, .gramInfo:
            if #available(macOS 10.15, *), let review = backend.transferReview(call) { backend.reviewAction(review, requestAction, call) }
        case .prepareOnramp, .openOnramp:
            guard let slot = hooks.hostObject("onramp", call) as? LoomOnramp else { call.send("buyResult", ["failed"]); return true }
            if action == .openOnramp { slot.open() } else { backend.prepareOnramp(slot, call) }
        case .approveWalletRequest, .rejectWalletRequest:
            guard #available(macOS 10.15, *), let approval = hooks.hostObject("walletApproval", call) as? any LoomWalletApproval else { return true }
            if action == .rejectWalletRequest { approval.reject() }
            else if case let .approveWalletRequest(notices) = requestAction.fields { approval.approve(notices) }
        case .disconnectWallet(let inputId):
            guard #available(macOS 10.15, *), let wallet = hooks.context?.walletContext, let icons = walletIcons(call) else { call.send("disconnected", [false]); return true }
            backend.disconnect(wallet, id: Optional((inputId.map(Value.string) ?? .null)).flatMap { Int64($0.text) }, operation: icons.operation, call: call)
        case .refreshStaking:
            if #available(macOS 10.15, *) { hooks.context?.walletContext?.staking.refresh() }
        case .resetWalletTooltip:
            let reset = hooks.accountManager.map { ApplicationSpecificNotice.resetWalletGramTooltip(accountManager: $0) } ?? .single(())
            _ = (reset |> deliverOnMainQueue).startStandalone(next: { call.send("walletTooltipReset", []) })
        case .submitStake(let inputWithdraw, let inputAmount, let inputAll):
            guard #available(macOS 10.15, *), let wallet = hooks.context?.walletContext, let signing = hooks.signing(call), let amount = Value.double(inputAmount).asInt else {
                call.send("stakingResult", ["cancelled", .null])
                return true
            }
            backend.submitStake(wallet, signing, call, withdraw: inputWithdraw, amount: Int64(amount), all: inputAll)
        default: return false
        }
        return true
    }

    func write(_ requestWrite: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        if backend.aiAssistantWrite(requestWrite, call) { return true }
        switch requestWrite.fields {
        case .usernameTargets(let username):
            guard #available(macOS 10.15, *), let slot = backend.collectibleSlot(call) else { call.reply(.null); return true }
            slot.usernameTargets(username, call)
        case .assignUsername(let username, let target):
            guard #available(macOS 10.15, *), let slot = backend.collectibleSlot(call) else { call.reply(.null); return true }
            slot.assignUsername(username, target, call)
        case .cardCollections:
            guard #available(macOS 10.15, *), let slot = backend.collectibleSlot(call) else { call.reply(.list([])); return true }
            backend.cardCollections(slot, call)
        default: return false
        }
        return true
    }
}
