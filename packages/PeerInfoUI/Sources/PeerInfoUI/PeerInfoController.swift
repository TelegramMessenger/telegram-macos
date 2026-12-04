import Cocoa
import FoundationUtils
import HostedRows
import TGUIKit
import InputDataUI
import LoomUI
import TelegramCore

import SwiftSignalKit
import Postbox
import TelegramContext
import DiceCache
import Reactions
import TelegramTheme
import TelegramUtils
import TelegramLinks
import TelegramMediaUtils
import Localization
import InAppSettings
import AlertsUI
import SceneEffects
import ChatHistoryModel
import ChatUI
import StoriesUI
import BoostUI
import ChannelAdminUI
import CallsUI
import GroupCallScreenUI
import WebAppUI
import InlineStickerLayer
import AppAnalytics
import ComponentsUI
import HiddenChats

struct UserInfoPersonalChannel : Equatable {
    let peer: EnginePeer
    let message: EngineMessage?
    let subscribers: Int32?
    let isLoading: Bool
}


class PeerInfoArguments<Context: AccountContextProtocol> {
    let peerId:PeerId
    let context: Context
    let isAd: Bool
    var openedFromChat = false
    let pushViewController:(ViewController) -> Void
    private let avatarExpandedLock = NSLock()
    private var avatarExpandedValue: Bool = false
    var isAvatarExpanded: Bool {
        get {
            avatarExpandedLock.lock()
            defer { avatarExpandedLock.unlock() }
            return avatarExpandedValue
        }
        set {
            avatarExpandedLock.lock()
            avatarExpandedValue = newValue
            avatarExpandedLock.unlock()
        }
    }
    var avatarExpandedDidChange: (() -> Void)?
    private let editSession = Atomic<PeerInfoEditSession?>(value: nil)
    var loomEditSession: Int {
        editSession.with { $0?.id ?? 0 }
    }

    func beginLoomEditSession() {
        _ = editSession.modify { PeerInfoEditSession(id: ($0?.id ?? 0) + 1) }
    }

    func loomEditSession(matching id: Int) -> PeerInfoEditSession? {
        editSession.with { $0?.id == id ? $0 : nil }
    }
    var ownedLoomEditSession: PeerInfoEditSession? {
        return editSession.with { $0 }
    }

    var isLoomEditSaving: Bool {
        ownedLoomEditSession?.hasPendingLoomSubmission == true
    }

    var profileEditAllowsContentMutation: (() -> Bool)? {
        return { [weak self] in self?.isLoomEditSaving == false }
    }

    func acceptsLoomEditInput(session id: Int, savingData: Bool) -> Bool {
        guard let session = loomEditSession(matching: id) else { return false }
        return session.acceptsInput(savingData: savingData)
    }

    func clearSubmittedLoomDraft(session id: Int) {
        guard loomEditSession(matching: id)?.finishSubmission() == true else { return }
        dismissEdition()
    }

    private let expandedTextRows = Atomic<Set<AnyHashable>>(value: [])

    func expandTextRow(_ stableId: AnyHashable) {
        _ = expandedTextRows.modify { $0.union([stableId]) }
    }

    func isTextRowExpanded(_ stableId: AnyHashable) -> Bool {
        expandedTextRows.with { $0.contains(stableId) }
    }
    
    var peer: Peer? {
        didSet {
            var bp = 0
            bp += 1
        }
    }
    
    var effectivePeerId: PeerId {
        if let peer = peer as? TelegramSecretChat {
            return peer.associatedPeerId ?? peerId
        } else {
            return peer?.id ?? peerId
        }
    }
    
    let pullNavigation:()->NavigationViewController?
    let mediaController: ()->(any PeerMediaProfileBlock)?
    
    let getStarsContext:(()->StarsRevenueStatsContext?)?
    let getTonContext:(()->StarsRevenueStatsContext?)?
    let getStarGiftsContext:(()->ProfileGiftsContext?)?
    let getSavedMusicContext:(()->ProfileSavedMusicContext?)?

    
    let toggleNotificationsDisposable = MetaDisposable()
    private let deleteDisposable = MetaDisposable()
    var manageStep: ((AnalyticsFlows.PeerInfoManage.Step) -> Void)?
    var getAnalyticsContext: () -> AnalyticsContext = { Analytics.shared.unresolvedContext() }

    func captureAnalyticsContext() -> AnalyticsContext {
        return Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: getAnalyticsContext())
    }

    func openQrStudio(from control: NSView) {
        PeerInfoAppActions.openQrStudioObserved(context, peerId, { [weak control] in control }, analyticsContext: captureAnalyticsContext())
    }
    private let _statePromise = Promise<PeerInfoState>()
    
    var statePromise:Signal<PeerInfoState, NoError> {
        return _statePromise.get()
    }
    
    private let value:Atomic<PeerInfoState>
    
    var state:PeerInfoState {
        return value.modify {$0}
    }
    
    func updateInfoState(refreshRows: Bool = true, _ f: (PeerInfoState) -> PeerInfoState) -> Void {
        let updated = value.modify(f)
        if refreshRows {
            _statePromise.set(.single(updated))
        }
    }
    
    func copy(_ string: String) {
        copyToClipboard(string)
        showModalText(for: context.window, text: L.share.linkCopied)
    }
    
    func archiveStories() {
        self.pushViewController(StoryMediaController(context: context, peerId: peerId, listContext: PeerStoryListContext(account: context.account, peerId: peerId, isArchived: true, folderId: nil), standalone: true, isArchived: true))
    }
    
    func blocked() -> Void {
        if let controller = LoomScreens.controller("peer.blocklist", context: context, native: ["peerId": peerId]) { pushViewController(controller) }
    }
    
    func boosts(_ access: GroupAccess) {
        let context = self.context
        
        if access.isCreator || self.peer?.isAdmin == true {
            if let controller = LoomScreens.controller("channel.booststats", context: context, native: ["peerId": peerId, "isGroup": true]) {
                self.pushViewController(controller)
            }
        } else {
            let signal: Signal<(Peer, ChannelBoostStatus?, MyBoostStatus?)?, NoError> = context.account.postbox.loadedPeerWithId(peerId) |> mapToSignal { value in
                return combineLatest(context.engine.peers.getChannelBoostStatus(peerId: value.id), context.engine.peers.getMyBoostStatus()) |> map {
                    (value, $0, $1)
                }
            }
            _ = showModalProgress(signal: signal, for: context.window).start(next: { value in
                if let value = value, let boosts = value.1 {
                    if let controller = BoostChannelModalController(context: context, peer: value.0, boosts: boosts, myStatus: value.2) {
                        showModal(with: controller, for: context.window)
                    }
                } else {
                    alert(for: context.window, info: L.unscoped.unknownError)
                }
            })
        }
    }
    
    func enableTranslate() {
        let navigation = pullNavigation()
        let previousChat = (navigation?.previousController as? ChatController<Context>).flatMap { $0.chatInteraction.peerId == peerId ? $0 : nil }
        if HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(peerId) {
            if let chatInteraction = previousChat?.chatInteraction, let to = chatInteraction.presentation.translateState?.to {
                chatInteraction.translateTo(to)
            }
        } else {
            _ = updateChatTranslationStateInteractively(engine: context.engine, peerId: peerId, { current in
                var current = current
                current.isEnabled = true
                return current
            }).startStandalone()
        }
        _ = context.engine.messages.togglePeerMessagesTranslationHidden(peerId: peerId, hidden: false).startStandalone()

        if let navigation = navigation, previousChat != nil {
            navigation.back()
        } else {
            peerChat(peerId)
        }
    }

    func eventLog() {
        let context = self.context
        let signal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue
        _ = signal.startStandalone(next: { [weak self] peer in
            guard let peer, let navigation = self?.pullNavigation(),
                  let controller = ChannelEventLogLoomController(context, peer: peer) else { return }
            navigation.push(controller)
        })
    }
    
    func makeVoiceChat(_ current: CachedChannelData.ActiveCall?, callJoinPeerId: PeerId?) {
        let context = self.context
        let peerId = self.peerId
        if let activeCall = current {
            let join:(PeerId, Date?, Bool)->Void = { joinAs, _, _ in
                _ = requestOrJoinGroupCall(context: context, peerId: peerId, joinAs: joinAs, initialCall: activeCall, initialInfo: nil, joinHash: nil, reference: nil).start(next: { result in
                    switch result {
                    case let .samePeer(callContext), let .success(callContext):
                        applyGroupCallResult(context.sharedContext, callContext)
                    default:
                        alert(for: context.window, info: L.error.anError)
                    }
                })
            }
            if let callJoinPeerId = callJoinPeerId {
                join(callJoinPeerId, nil, false)
            } else {
                selectGroupCallJoiner(context: context, peerId: peerId, completion: join)
            }
        } else {
            createVoiceChat(context: context, peerId: peerId, canBeScheduled: true)
        }
    }
    
    func openNameColor(peer: Peer) {
        manageStep?(.openColor)
        if let controller = AppActions.perform(.peerInfoMakeSelectColorController, context, peer) ?? nil {
            pushViewController(controller)
        }
    }
    
    func openStats(canSeeTon: Bool, canSeeStars: Bool) {
        if let controller = LoomScreens.controller(
            "stats.sections",
            context: context,
            native: [
                "peerId": peerId,
                "isChannel": true,
                "monetization": canSeeTon,
                "stars": canSeeStars && !canSeeTon,
                "onlyMonetization": true,
                "analyticsContext": captureAnalyticsContext(),
            ]
        ) {
            self.pushViewController(controller)
        }
    }
    
    func openWelcomeMessages() {
        if let controller = AppActions.perform(.peerInfoMakeWelcomeMessageController, context, peerId) {
            pushViewController(controller)
        }
    }
    
    func setupDiscussion() {
        manageStep?(.openLinkedChat)
        _ = (self.context.account.postbox.loadedPeerWithId(self.peerId) |> deliverOnMainQueue).start(next: { [weak self] peer in
            if let `self` = self, let controller = AppActions.perform(.peerInfoMakeChannelDiscussionSetupController, self.context, peer) {
                self.pushViewController(controller)
            }
        })
    }
    
    func updateEditable(_ editable:Bool, peerView:PeerView, controller: PeerInfoController<Context>) -> Bool {
        return true
    }
    
    func dismissEdition() {
        
    }
    
    func peerInfo(_ peerId:PeerId) {
        if let navigation = pullNavigation() {
            PeerInfoController<Context>.push(navigation: navigation, context: context, peerId: peerId)
        }
    }
    
    func peerChat(_ peerId:PeerId, postId: MessageId? = nil) {
        pushViewController(ChatAdditionController(context: context, chatLocation: .peer(peerId), focusTarget: .init(messageId: postId)))
    }
    
    func searchChat() {
        if let navigation = pullNavigation(), let chat = navigation.previousController as? ChatController<Context>,
           chat.chatLocation.peerId == peerId, chat.chatLocation.threadId == nil {
            navigation.back()
            chat.chatInteraction.update { $0.updatedSearchMode(.init(inSearch: true)) }
        } else {
            let chat = ChatAdditionController(context: context, chatLocation: .peer(peerId))
            chat.chatInteraction.update { $0.updatedSearchMode(.init(inSearch: true)) }
            pushViewController(chat)
        }
    }

    func openStory(_ initialId: StoryInitialIndex?) {
        StoryModalController<Context>.ShowStories(context: context, isHidden: false, initialId: initialId, singlePeer: true, analyticsContext: captureAnalyticsContext())
    }
    
    func openFragment(_ subject: PeerInfoFragmentSubject) {
        AppActions.perform(.peerInfoOpenFragment, context, (peerId, subject, { [weak self] text in
            self?.copy(text)
        }))
    }
    
    func toggleNotifications(_ currentlyMuted: Bool) {
        
        toggleNotificationsDisposable.set(context.engine.peers.togglePeerMuted(peerId: effectivePeerId, threadId: nil).start())
        
        showModalText(for: context.window, text: currentlyMuted ? L.toast.unmuted : L.toast.muted)
    }
    
    func delete() {
        self.delete(force: false)
    }
    
    func delete(force: Bool) {
        let context = self.context
        let peerId = self.peerId
        
        let isEditing = (state as? GroupInfoState)?.editingState != nil || (state as? ChannelInfoState)?.editingState != nil || force
        
        let signal = context.account.postbox.peerView(id: peerId) |> take(1) |> mapToSignal { view -> Signal<Bool, NoError> in
            return removeChatInteractively(context: context, peerId: peerId, userId: peerViewMainPeer(view)?.id, deleteGroup: isEditing && peerViewMainPeer(view)?.groupAccess.isCreator == true, forceRemoveGlobally: isEditing && peerViewMainPeer(view)?.groupAccess.isCreator == true)
        } |> deliverOnMainQueue
        
        deleteDisposable.set(signal.start(next: { [weak self] result in
            if result {
                self?.manageStep?(.delete)
                self?.pullNavigation()?.close()
            }
        }))
    }
    
    func sharedMedia() {
        if let controller = self.mediaController() {
            pushViewController(controller)
        }
    }
    
    init(context: Context, peerId:PeerId, state:PeerInfoState, isAd: Bool, pushViewController:@escaping(ViewController)->Void, pullNavigation:@escaping()->NavigationViewController?, mediaController: @escaping()->(any PeerMediaProfileBlock)?, getStarsContext: (()->StarsRevenueStatsContext?)? = nil, getTonContext: (()->StarsRevenueStatsContext?)? = nil, getStarGiftsContext: (()->ProfileGiftsContext?)? = nil, getSavedMusicContext: (()->ProfileSavedMusicContext?)? = nil) {
        self.value = Atomic(value: state)
        _statePromise.set(.single(state))
        self.context = context
        self.peerId = peerId
        self.isAd = isAd
        self.pushViewController = pushViewController
        self.pullNavigation = pullNavigation
        self.mediaController = mediaController
        self.getStarsContext = getStarsContext
        self.getTonContext = getTonContext
        self.getStarGiftsContext = getStarGiftsContext
        self.getSavedMusicContext = getSavedMusicContext
    }

    
    deinit {
        toggleNotificationsDisposable.dispose()
        deleteDisposable.dispose()
    }
}


struct TemporaryParticipant: Equatable {
    let peer: Peer
    let presence: PeerPresence?
    let timestamp: Int32
    
    static func ==(lhs: TemporaryParticipant, rhs: TemporaryParticipant) -> Bool {
        if !lhs.peer.isEqual(rhs.peer) {
            return false
        }
        if let lhsPresence = lhs.presence, let rhsPresence = rhs.presence {
            if !lhsPresence.isEqual(to: rhsPresence) {
                return false
            }
        } else if (lhs.presence != nil) != (rhs.presence != nil) {
            return false
        }
        return true
    }
}

private struct PeerInfoSortableStableId: Hashable {
    let id: PeerInfoEntryStableId
    
    static func ==(lhs: PeerInfoSortableStableId, rhs: PeerInfoSortableStableId) -> Bool {
        return lhs.id.isEqual(to: rhs.id)
    }
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(self.id.hashValue)
    }
    
}

private struct PeerInfoSortableEntry: Identifiable, Comparable {
    let entry: PeerInfoEntry
    let contactEditTheme: PeerInfoRowTheme?
    let isEditing: Bool
    
    func item<Context: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<Context>) -> HostedRowItem {
        let item: HostedRowItem
        if let entry = entry as? UserInfoEntry<Context> {
            item = entry.item(initialSize: initialSize, arguments: arguments, contactEditTheme: contactEditTheme)
        } else {
            item = entry.item(initialSize: initialSize, arguments: arguments)
        }
        if !(item is PeerInfoProfileHeader<Context>), !(item is PeerMediaBlockRowItem<Context>) {
            let ownProfile = arguments.peerId == arguments.context.peerId
            PeerInfoCardAppearance.applyCardLayout(
                to: item,
                layout: ownProfile ? PeerInfoCardAppearance.ownProfileCardLayout : PeerInfoCardAppearance.cardLayout,
                force: ownProfile
            )
        }
        return item
    }

    var stableId: PeerInfoSortableStableId {
        return PeerInfoSortableStableId(id: self.entry.stableId)
    }
    
    static func ==(lhs: PeerInfoSortableEntry, rhs: PeerInfoSortableEntry) -> Bool {
        return lhs.contactEditTheme == rhs.contactEditTheme && lhs.isEditing == rhs.isEditing && lhs.entry.isEqual(to: rhs.entry)
    }
    
    static func <(lhs: PeerInfoSortableEntry, rhs: PeerInfoSortableEntry) -> Bool {
        return lhs.entry.isOrderedBefore((rhs.entry as? PeerInfoLoomEditEntry)?.rows.first ?? rhs.entry)
    }
}

struct PeerMediaTabsData : Equatable {
    let collections:[PeerMediaCollectionMode]
    let loaded: Bool
}


fileprivate func prepareEntries<Context: AccountContextProtocol>(from:[AppearanceWrapperEntry<PeerInfoSortableEntry>]?, to:[AppearanceWrapperEntry<PeerInfoSortableEntry>], account:Account, initialSize:NSSize, peerId:PeerId, arguments: PeerInfoArguments<Context>, animated:Bool) -> Signal<PeerInfoTransition, NoError> {
    
    return Signal { subscriber in
        
        var cancelled = false
        
        if Thread.isMainThread {
            var initialIndex:Int = 0
            var height:CGFloat = 0
            var firstInsertion:[(Int, HostedRowItem)] = []
            let entries = Array(to)
            
            let index:Int = 0
            
            for i in index ..< entries.count {
                let item = entries[i].entry.item(initialSize: initialSize, arguments: arguments)
                height += item.height
                firstInsertion.append((i, item))
                if initialSize.height < height {
                    break
                }
            }
            
            
            initialIndex = firstInsertion.count
            subscriber.putNext(PeerInfoTransition(deleted: [], inserted: firstInsertion, updated: []))
            
            prepareQueue.async {
                if !cancelled {
                    var insertions:[(Int, HostedRowItem)] = []
                    let updates:[(Int, HostedRowItem)] = []
                    
                    for i in initialIndex ..< entries.count {
                        let item:HostedRowItem
                        item = entries[i].entry.item(initialSize: initialSize, arguments: arguments)
                        insertions.append((i, item))
                    }
                    subscriber.putNext(PeerInfoTransition(deleted: [], inserted: insertions, updated: updates))
                    subscriber.putCompletion()
                }
            }
        } else {
            let (deleted,inserted, updated) = proccessEntriesWithoutReverse(from, right: to, { (peerInfoSortableEntry) -> HostedRowItem in
                return peerInfoSortableEntry.entry.item(initialSize: initialSize, arguments: arguments)
            })
            
            subscriber.putNext(PeerInfoTransition(deleted: deleted, inserted: inserted, updated: updated, animated: animated))
            subscriber.putCompletion()
        }
        
        return ActionDisposable {
            cancelled = true
        }
    }
    
    
}

public final class PeerInfoView<Context: AccountContextProtocol> : View {
    static var navigationHeight: CGFloat { NavigationBarStyle.defaultHeight }
    static var profileSectionSpacing: CGFloat { 16 }
    let list: PeerInfoLoomPage
    let navigationBarView = NavigationBarView(frame: .zero)
    private weak var profileIdentityItem: PeerInfoProfileHeader<Context>?
    weak var profileMediaPane: PeerMediaBlockRowItem<Context>?
    private var profileSubtitleTransition = ProfileSubtitleTransition()
    private var profileSubtitleLink: SharedDisplayLinkDriver.Link?
    private var profileOwnsNavigationTitle = true
    private weak var embeddedMediaCenter: TitledBarView?
    private weak var profileCenterForMedia: BarView?
    private weak var leftBar: BarView?
    private weak var rightBar: BarView?
    private let navBgView = EdgeEffectView()
    private let profileBackdrop = PeerInfoBackgroundView(frame: .zero)
    private let profileClub: ProfileGiftDropLayer? = ProfileGiftDropLayer.isAvailable ? ProfileGiftDropLayer(pass: .club) : nil
    private let sharedClub = SimpleLayer()
    private var profileNight: CGFloat = 0
    private var hasProfileLighting = false
    let pushBackdrop: PeerInfoBackgroundView = {
        let view = PeerInfoBackgroundView(frame: .zero)
        view.usesProfileGradient = true
        view.isEventLess = true
        view.alphaValue = 0
        return view
    }()
    let profilePatternLayer = SimpleLayer()
    private(set) var profileCardAppearance: PeerInfoCardAppearance?
    private(set) var isEditingContact = false
    var isLoomEditSaving: (() -> Bool)?
    private var pausedProfileEditors: NSHashTable<NSTextView>?

    func attachLoomPage(environment: LoomUIEnvironment, account: AnyObject) {
        list.attach(environment: environment, account: account)
    }

    func updateProfileEditorSaveGate() {
        guard let isLoomEditSaving else { return }
        if isLoomEditSaving() {
            pauseProfileEditors()
        } else if let pausedProfileEditors {
            pausedProfileEditors.allObjects.forEach { $0.isEditable = true }
            self.pausedProfileEditors = nil
        }
    }

    private func pauseProfileEditors() {
        guard isLoomEditSaving?() == true else { return }
        func pause(_ view: NSView) {
            if let editor = view as? NSTextView {
                let editors = pausedProfileEditors ?? NSHashTable<NSTextView>.weakObjects()
                editors.add(editor)
                pausedProfileEditors = editors
                editor.isEditable = false
            } else {
                view.subviews.forEach { pause($0) }
            }
        }
        list.peerInfoEditInputViews.forEach { pause($0) }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if let hit, isLoomEditSaving?() == true, list.peerInfoIsEditInput(hit, at: NSApp.currentEvent?.locationInWindow) {
            return self
        }
        return hit
    }

    func isProfileEditInput(_ view: NSView) -> Bool {
        list.peerInfoIsEditInput(view, at: nil)
    }
    private var navigationHeaderHeight: CGFloat = 0
    private var navigationOverflow: CGFloat = 0
    private var navigationBackdropOverPhoto = false
    public required init(frame frameRect: NSRect) {
        list = PeerInfoLoomPage(frame: frameRect.size.bounds)
        super.init(frame: frameRect)
        profileBackdrop.usesProfileGradient = true
        profileBackdrop.layer?.masksToBounds = true
        profileBackdrop.isEventLess = true
        profileBackdrop.alphaValue = 0
        if let profileClub {
            profileClub.isHidden = true
            profileClub.cloneLayers = [sharedClub]
            profileBackdrop.layer?.addSublayer(profileClub)
        }
        pushBackdrop.layer?.addSublayer(sharedClub)
        profilePatternLayer.isHidden = true
        addSubview(profileBackdrop)
        addSubview(list.peerInfoHostView)
        list.installCover(pattern: profilePatternLayer, navigation: navBgView)
        navBgView.isEventLess = true
        navBgView.alphaValue = 0
        list.peerInfoSetEditRendered { [weak self] in
            self?.pauseProfileEditors()
        }
        backgroundColor = theme.colors.listBackground
        navigationBarView.isEventLess = true
        addSubview(navigationBarView)
        updateEdgeShadowOpacity(0)
                
    }
    
    
    public override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        
        list.enumerateItems(with: { item in
            if let item = item as? PeerInfoProfileHeader<Context> {
                item.view?.mouseDown(with: event)
                return false
            }
            return true
        })
        
    }
    public override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        
        list.enumerateItems(with: { item in
            if let item = item as? PeerInfoProfileHeader<Context> {
                item.view?.mouseUp(with: event)
                return false
            }
            return true
        })
    }
    
    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        backgroundColor = theme.colors.listBackground
        updateNavigationBackdrop()
    }

    func setProfileGradient(_ colors: [NSColor]?, editingContact: Bool) {
        let wasEditingContact = isEditingContact
        isEditingContact = editingContact
        let hadColor = profileCardAppearance != nil
        let gradientChanged = colors.map { $0 != profileBackdrop.gradient } ?? false
        if let colors, let edge = colors.last {
            if gradientChanged {
                profileBackdrop.gradient = colors
                pushBackdrop.gradient = colors
                profileCardAppearance = PeerInfoCardAppearance(edge: edge)
            } else if !hadColor {
                profileCardAppearance = PeerInfoCardAppearance(edge: edge)
            }
        } else {
            profileCardAppearance = nil
        }
        let hasColor = profileCardAppearance != nil
        profileBackdrop.alphaValue = hasColor ? 1 : 0
        updateProfileCover()
        if hadColor != hasColor {
            pushBackdrop.alphaValue = hasColor ? 1 : 0
        }
        if !hasColor || editingContact {
            setProfileMusicLighting(night: 0, avatar: .zero, pulse: .silence, lights: [])
        }
        if gradientChanged || hadColor != hasColor {
            updateNavigationBackdrop()
            layoutProfileIdentity()
        }
        if hadColor || hasColor || wasEditingContact != editingContact {
            updateProfileCards()
        }
    }

    func setProfileMusicLighting(night: CGFloat, avatar: CGRect, pulse: ProfileOrbitPulse, lights: [Float]) {
        let night = profileCardAppearance != nil && !isEditingContact && ProfileGiftDropLayer.supportsClubLighting ? night : 0
        if night > 0.001 {
            let color = profileBackdrop.profileGradientColor(at: avatar.midY).usingColorSpace(.sRGB) ?? .white
            let fallback = color.blended(withFraction: 0.3, of: .white) ?? color
            profileClub?.updateClub(in: profileBackdrop, extendingTo: pushBackdrop, mirror: sharedClub, avatar: avatar, night: night, pulse: pulse, fallback: fallback, lights: lights)
        } else {
            profileClub?.hideClub()
        }
        let lighting = night > 0.001
        if hasProfileLighting != lighting {
            hasProfileLighting = lighting
            updateProfileCover()
        }
        if abs(profileNight - night) >= 0.01 || (night == 0 && profileNight != 0) {
            profileNight = night
            updateProfileCards()
        }
    }

    private func profileCardBackdrop(at y: CGFloat) -> NSColor {
        let color = profileBackdrop.profileGradientColor(at: y)
        guard profileNight > 0 else { return color }
        return color.blended(withFraction: 0.5 * profileNight, of: .black) ?? color
    }

    private func updateProfileCards() {
        let appearance = profileCardAppearance
        list.peerInfoUpdateEditCards(appearance: isEditingContact ? appearance : nil) { [weak self] y in
            self?.profileCardBackdrop(at: y) ?? .clear
        }
        list.peerInfoUpdateCards(appearance: appearance) { [weak self] y in
            (appearance?.fill(over: self?.profileCardBackdrop(at: y) ?? .clear) ?? .clear).cgColor
        }
    }

    func profileColor(at y: CGFloat) -> NSColor? {
        return profileCardAppearance.map { _ in profileBackdrop.profileGradientColor(at: y) }
    }

    private func updateProfileCover() {
        profilePatternLayer.isHidden = profileCardAppearance == nil || isEditingContact
        list.setProfileCover(gradient: profileCardAppearance.map { _ in profileBackdrop.gradient }, outerSize: bounds.size,
                             pattern: !profilePatternLayer.isHidden, nativeLighting: hasProfileLighting)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        profileSubtitleLink?.invalidate()
    }
    
    public override func layout() {
        super.layout()
        self.updateLayout(size: self.frame.size, transition: .immediate)
    }
    
    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
    }
    
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateLayout(size: frame.size, transition: .immediate)
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        let layout = PeerInfoCardAppearance.viewportLayout(size: size, cardInset: cardInset, headerHeight: navigationHeaderHeight, navigationOverflow: navigationOverflow, navigationHeight: Self.navigationHeight)
        let reservedWidth = DetachedWindowControls.reservedWidth(in: window)
        let leading = max(0, reservedWidth - DetachedWindowHeaderLayout.sideInset - layout.navigation.minX)
        let navigationFrame = CGRect(x: layout.navigation.minX + leading, y: layout.navigation.minY,
                                     width: max(0, layout.navigation.width - leading), height: layout.navigation.height)
        let navigationResized = navigationBarView.frame.size != navigationFrame.size
        transition.updateFrame(view: navigationBarView, frame: navigationFrame)
        if navigationResized {
            navigationBarView.needsLayout = true
            navigationBarView.layoutSubtreeIfNeeded()
        }
        transition.updateFrame(view: profileBackdrop, frame: layout.background)
        profilePatternLayer.frame = layout.background
        list.peerInfoUpdateFrame(layout.content, transition: transition)
        updateProfileCover()
        updateNavigationBackdrop(transition: transition)
        updateBotProfileWidgetViewport(height: layout.content.height)
        layoutProfileIdentity()
        if profileCardAppearance != nil {
            updateProfileCards()
        }
    }

    @discardableResult
    func updateProfileIdentity(_ item: PeerInfoProfileHeader<Context>?) -> Bool {
        profileIdentityItem = item.flatMap { $0.canPinProfileIdentity ? $0 : nil }
        if profileOwnsNavigationTitle != (profileIdentityItem != nil) {
            updateEmbeddedMediaCenter(animated: false)
        }
        return layoutProfileIdentity()
    }

    func refreshProfileIdentity(for item: PeerInfoProfileHeader<Context>) {
        if profileIdentityItem === item {
            layoutProfileIdentity()
        }
    }

    @discardableResult
    fileprivate func layoutProfileIdentity() -> Bool {
        guard let item = profileIdentityItem, item.scrollHost === list else {
            profileSubtitleTransition = ProfileSubtitleTransition()
            profileSubtitleLink?.invalidate()
            profileSubtitleLink = nil
            list.clearPinnedHeaderIdentity()
            return false
        }
        let profileIdentity = list.headerIdentity
        profileIdentity.update(item, animated: false)
        let stack = item.profileHeaderStack
        let listFrame = list.peerInfoHostView.frame
        let rowTop = list.rectOf(item: item).minY + item.inset.top - list.liveDocumentOffset.y
        let navigation = navigationBarView.frame
        let centerX = listFrame.midX
        let leftOccupied: CGFloat = leftBar?.isHidden == true ? 88 : (leftBar?.frame.maxX ?? 0)
        let leading = navigation.minX + leftOccupied
        let trailing = rightBar.flatMap { $0.frame.width > 0 ? navigation.minX + $0.frame.minX : nil } ?? navigation.maxX
        let availableWidth = max(1, 2 * (min(centerX - leading, trailing - centerX) - 8))
        let pane = profileMediaPane.flatMap { pane in
            profileOwnsNavigationTitle && pane.scrollHost === list && list.peerInfoHostsMediaPane(pane.controller.view) ? pane : nil
        }
        let subtitle = pane?.controller.profileSubtitle
        let distanceToPin = pane.map { list.rectOf(item: $0).minY - list.liveDocumentOffset.y - Self.navigationHeight }
        let now = CACurrentMediaTime()
        let animated = window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        profileSubtitleTransition.update(distanceToPin: distanceToPin, at: now, animated: animated)
        if profileSubtitleTransition.isAnimating(at: now) {
            if profileSubtitleLink == nil {
                profileSubtitleLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max) { [weak self] _ in
                    self?.layoutProfileIdentity()
                }
            }
        } else {
            profileSubtitleLink?.invalidate()
            profileSubtitleLink = nil
        }
        let subtitleFrame = profileSubtitleTransition.frame(at: now, sameText: profileIdentity.matchesProfileSubtitle(subtitle))
        return list.placePinnedHeaderIdentity(
            item, top: rowTop, nameY: stack.nameCenterY, statusY: stack.statusCenterY,
            navigation: navigation.offsetBy(dx: -listFrame.minX, dy: -listFrame.minY),
            availableWidth: availableWidth, colored: profileCardAppearance != nil, visible: profileOwnsNavigationTitle,
            mediaSubtitle: subtitleFrame.showsPane ? subtitle : nil, subtitleOpacity: subtitleFrame.opacity,
            subtitleOffset: subtitleFrame.offsetY, animateSubtitle: animated && !profileSubtitleTransition.isAnimating(at: now)
        )
    }

    private func updateNavigationBackdrop(transition: ContainedViewLayoutTransition = .immediate) {
        guard !navBgView.isHidden else { return }
        let barFrame = CGRect(x: cardInset, y: navigationBarView.frame.minY,
                              width: max(0, bounds.width - cardInset * 2), height: navigationBarView.frame.height)
        guard !barFrame.isEmpty else { return }
        let color = profileColor(at: barFrame.midY) ?? theme.colors.listBackground
        let frame = barFrame.offsetBy(dx: -list.frame.minX, dy: -list.frame.minY)
        navBgView.updateProfileNavigation(barFrame: frame, color: color, overPhoto: navigationBackdropOverPhoto, blurEnabled: System.blurEnabled, transition: transition)
        list.setNavigationCover(frame: NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height / 2 + 58))
    }

    private(set) var cardInset: CGFloat = 0

    func setCard(inset: CGFloat, cornerRadius: CGFloat, transition: ContainedViewLayoutTransition = .immediate) {
        guard cardInset != inset || list.peerInfoHostView.layer?.cornerRadius != cornerRadius else {
            return
        }
        cardInset = inset
        navBgView.isHidden = inset > 0
        if let layer = list.peerInfoHostView.layer {
            let previous = layer.cornerRadius
            layer.cornerRadius = cornerRadius
            if #available(macOS 10.15, *) {
                layer.cornerCurve = .continuous
            }
            if case let .animated(duration, _) = transition, previous != cornerRadius {
                layer.masksToBounds = true
                layer.animate(from: NSNumber(value: Float(previous)), to: NSNumber(value: Float(cornerRadius)), keyPath: "cornerRadius", timingFunction: .easeInEaseOut, duration: duration, completion: { [weak layer] _ in
                    if let layer, layer.cornerRadius == 0 {
                        layer.masksToBounds = false
                    }
                })
            } else {
                layer.masksToBounds = cornerRadius > 0
            }
        }
        updateLayout(size: frame.size, transition: transition)
    }

    func updateBotProfileWidgetViewport(height: CGFloat) {
        guard cardInset > 0, height > 0 else {
            return
        }
        list.enumerateItems { item in
            if let item = item as? BotProfileWidgetRowItem {
                item.updateViewport(height: height)
                return false
            }
            return true
        }
    }

    func updateNavigationOverflow(_ overflow: CGFloat, headerHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        guard navigationOverflow != overflow || navigationHeaderHeight != headerHeight else {
            return
        }
        navigationHeaderHeight = headerHeight
        navigationOverflow = overflow
        updateLayout(size: frame.size, transition: transition)
    }
    
    @discardableResult
    private func updateEmbeddedMediaCenter(animated: Bool) -> Bool {
        guard let embeddedMediaCenter, let profileCenterForMedia else { return false }
        let usesIdentity = profileIdentityItem != nil
        installCenterView(usesIdentity ? profileCenterForMedia : embeddedMediaCenter, profileOwnsTitle: usesIdentity, animated: animated)
        return true
    }

    func setCenterView(_ centerView: BarView, profileOwnsTitle: Bool, animated: Bool, profileCenterForMedia: BarView? = nil) {
        embeddedMediaCenter = profileCenterForMedia == nil ? nil : centerView as? TitledBarView
        self.profileCenterForMedia = profileCenterForMedia
        if !updateEmbeddedMediaCenter(animated: animated) {
            installCenterView(centerView, profileOwnsTitle: profileOwnsTitle, animated: animated)
        }
    }

    private func installCenterView(_ centerView: BarView, profileOwnsTitle: Bool, animated: Bool) {
        let ownerChanged = profileOwnsNavigationTitle != profileOwnsTitle
        profileOwnsNavigationTitle = profileOwnsTitle
        list.setPinnedHeaderIdentityVisible(profileIdentityItem != nil && profileOwnsTitle)
        navigationBarView.switchCenterView(centerView, animation: animated && !ownerChanged ? .crossfade : .none)
    }

    func set(leftBar: BarView, centerView: BarView, rightView: BarView, controller: ViewController, animated: Bool,
             profileOwnsTitle: Bool = true, profileCenterForMedia: BarView? = nil) {
        self.leftBar = leftBar
        self.rightBar = rightView
        let transition: ContainedViewLayoutTransition = .immediate
        navigationBarView.switchLeftView(leftBar, animation: animated ? .crossfade : .none)
        setCenterView(centerView, profileOwnsTitle: profileOwnsTitle, animated: animated, profileCenterForMedia: profileCenterForMedia)
        navigationBarView.switchRightView(rightView, animation: animated ? .crossfade : .none)
        
        self.updateLayout(size: self.frame.size, transition: transition)
    }
    
    fileprivate func updateScrollState(_ state: PeerInfoController<Context>.ScrollState, expandedPhotoScroll: CGFloat = 0, animated: Bool) {
        let overPhoto = expandedPhotoScroll > 0
        if navigationBackdropOverPhoto != overPhoto {
            navigationBackdropOverPhoto = overPhoto
            updateNavigationBackdrop()
        }
        let tracksTitle = profileIdentityItem != nil
        let collapse = tracksTitle ? list.headerIdentity.navigationBackdropAlpha : (state == .pageIn ? 1 : 0)
        let opacity = max(collapse, min(1, expandedPhotoScroll / 24))
        navBgView.change(opacity: opacity, animated: animated && !overPhoto && !tracksTitle)
    }

    fileprivate func updateEdgeShadowOpacity(_ opacity: CGFloat) {
        let boosted = max(0, min(1, sqrt(opacity)))
        navigationBarView.setEdgeEffectOpacity(boosted, animated: false)
    }
}

public class PeerInfoController<Context: AccountContextProtocol>: EditableViewController<PeerInfoView<Context>, Context> {
    public enum Source {
        case none
        case reaction(MessageId)
    }
    
    public let peerId:PeerId
    public let peer: Peer

    public override var agentScreen: AgentScreen {
        var screen = super.agentScreen
        screen.kind = "profile"
        screen.peerId = peerId.toInt64()
        return screen
    }
    
    private let arguments:Promise<PeerInfoArguments<Context>> = Promise()
    
    let peerView:Atomic<PeerView?> = Atomic(value: nil)
    private var _groupArguments:GroupInfoArguments<Context>!
    var _userArguments:UserInfoArguments<Context>!
    private var _channelArguments:ChannelInfoArguments<Context>!
    private var _topicArguments:TopicInfoArguments<Context>!

    var botProfileWidgetTitle: (title: String, status: String?)?
    weak var botProfileMoreButton: ImageButton?
    var botProfileWidgetTitleBar: BotProfileWidgetTitleBar?
    var botProfileWidgetShowsInfo: Bool?
    
    private var argumentsAction: DisposableSet = DisposableSet()
    var disposable:MetaDisposable = MetaDisposable()

    private let mediaController: PeerMediaLoomProfileBlock<Context>?
    
    private let revenueContext: StarsRevenueStatsContext?
    private let tonRevenueContext: StarsRevenueStatsContext?
    
    private let starGiftsProfile: ProfileGiftsContext
    private let savedMuicProfile: ProfileSavedMusicContext?

    public let threadInfo: ThreadInfo?
    
    let source: Source
    let stories: PeerExpiringStoryListContext?

    fileprivate enum ScrollState : Equatable {
        case pageUp
        case pageIn
    }
    
    private var scrollState: ScrollState = .pageUp
    
    func applyBotProfileWidgetScrollState(_ shown: Bool) {
        if shown { genericView.updateProfileIdentity(nil) }
        updateScrollState(shown ? .pageIn : .pageUp, animated: false)
        genericView.updateScrollState(shown || nameColor == nil ? .pageIn : scrollState, animated: false)
    }

    private func updateScrollState(_ state: ScrollState, expandedPhotoScroll: CGFloat = 0, animated: Bool) {
        if state != self.scrollState {
            self.scrollState = state
            self.requestUpdateBackBar()
            self.requestUpdateCenterBar()
            self.requestUpdateRightBar()
        }
        genericView.updateScrollState(state, expandedPhotoScroll: expandedPhotoScroll, animated: animated)
    }
    
    public override func requestUpdateBackBar() {
        if let leftBarView = _leftBar as? BackNavigationBar {
            leftBarView.requestUpdate()
        }
        _leftBar?.style = barPresentation
        _leftBar?.isHidden = isOwnSettingsProfile
    }
    
    public override func requestUpdateCenterBar() {
        setCenterTitle(botProfileWidgetTitle?.title ?? "")
        setCenterStatus(botProfileWidgetTitle?.status)
        _centerBar.style = barPresentation
    }
    public override func requestUpdateRightBar() {
        _rightBar?.style = barPresentation
    }
    
    public override var defaultBarTitle: String {
        if let botProfileWidgetTitle {
            return botProfileWidgetTitle.title
        }
        if threadInfo == nil, state == .Normal {
            return peerView.with { value in
                value.flatMap(peerViewMainPeer)?.displayTitle ?? peer.displayTitle
            }
        }
        return localizedString("Telegram.PeerInfoController")
    }

    public override var defaultBarStatus: String? {
        if let botProfileWidgetTitle {
            return botProfileWidgetTitle.status
        }
        return super.defaultBarStatus
    }
    
    public override func setCenterTitle(_ text:String) {
        _centerBar.text = .initialize(string: text, color: barPresentation.textColor, font: .medium(.title))
    }
    public override func setCenterStatus(_ text: String?) {
        if let text = text {
            _centerBar.status = .initialize(string: text, color: barPresentation.grayTextColor, font: .normal(.text))
        } else {
            _centerBar.status = nil
        }
    }
    
    var nameColor:  PeerNameColor? {
        return PeerInfoProfileHeader<Context>.nameColor(peer)
    }
    
    public override var extendsBehindNavigationHeaders: Bool { true }
    public override var containerCornerRadius: CGFloat { 0 }
    public override var navigationBackdrop: NSView? { genericView.pushBackdrop }
    public override var prefersImmediateStackReplacement: Bool {
        return (navigationController?.slotLeadingInset ?? 0) > 0
    }

    private var isOwnSettingsProfile: Bool {
        peerId == context.peerId && threadInfo == nil && navigationController?.toolbarHistoryProvider != nil
    }

    public override var usesPersistentToolbar: Bool {
        isOwnSettingsProfile
    }

    public override var persistentToolbarShowsOnlyHistoryControls: Bool {
        isOwnSettingsProfile
    }

    public override func setTransitionBackgroundHidden(_ hidden: Bool) {
        guard isLoaded() else { return }
        genericView.backgroundColor = hidden ? .clear : theme.colors.listBackground
    }

    public override var barHeight: CGFloat {
        return 0
    }

    public override func updateNavigation(_ navigation: NavigationViewController?) {
        super.updateNavigation(navigation)
        mediaController?.navigationController = navigation
    }

    public override func updateNavigationHeaderOverflow(_ overflow: CGFloat, transition: ContainedViewLayoutTransition) {
        super.updateNavigationHeaderOverflow(overflow, transition: transition)
        if isLoaded() {
            let headerHeight = navigationController?.barInset ?? overflow
            genericView.updateNavigationOverflow(overflow - headerHeight, headerHeight: headerHeight, transition: transition)
        }
    }
    
    public override var barPresentation: ControlStyle {
        let color: NSColor = profileNavigationIsColored ? .white : theme.colors.text
        let secondary = profileNavigationIsColored ? color.withAlphaComponent(0.7) : theme.colors.grayText
        return .init(foregroundColor: color, backgroundColor: .clear, highlightColor: .clear, borderColor: .clear, grayTextColor: secondary, textColor: color)

    }
    
    public override func swapNavigationBar(leftView: BarView?, centerView: BarView?, rightView: BarView?, animation: NavigationBarSwapAnimation) {
        let restoringProfile = leftView == leftBarView
        let center: BarView = restoringProfile ? _centerBar : centerView ?? _centerBar
        let right: BarView = restoringProfile ? _rightBar : rightView ?? _rightBar
        let embeddedProfileCenter: BarView? = mediaController?.isProfileBlockVisible == true && center === mediaController?.profileCenterBarView ? _centerBar : nil
        genericView.set(leftBar: _leftBar, centerView: center, rightView: right, controller: self,
                        animated: animation == .crossfade, profileOwnsTitle: center === _centerBar,
                        profileCenterForMedia: embeddedProfileCenter)
    }
    
    public static func push(navigation: NavigationViewController, context: Context, peerId: PeerId, threadInfo: ThreadInfo? = nil, stories: PeerExpiringStoryListContext? = nil, isAd: Bool = false, source: Source = .none, animated: Bool = true, clearStack: Bool = false, mediaMode: PeerMediaCollectionMode? = nil, shake: Bool = true, starGiftsProfile: ProfileGiftsContext? = nil, albumId: Int32? = nil, initialState: ViewControllerState = .Normal, analyticsContext: AnalyticsContext? = nil) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let lifetime = origin.beginPresentation()
        defer { lifetime.end() }


        guard !context.isFrozen else {
            AppActions.perform(.peerInfoFreezeAlert, context)
            return
        }

        if let controller = navigation.controller as? PeerInfoController, controller.peerId == peerId {
            controller.inheritAnalyticsContext(origin)
            if shake {
                controller.view.shake(beep: true)
            }
            if let mediaMode {
                controller.mediaController?.setMode(mediaMode)
            }
            if initialState == .Edit {
                controller.state = .Edit
            }
            return
        }
        let signal = context.account.postbox.peerView(id:peerId) |> take(1) |> deliverOnMainQueue
        _ = origin.preservingPresentation(signal).start(next: { view in
            let mainPeer = peerViewMainPeer(view)
            let monoforumPeer = peerViewMonoforumMainPeer(view)

            var effectivePeer: Peer? = mainPeer

            if let secretChat = view.peers[view.peerId] as? TelegramSecretChat, mainPeer != nil {
                effectivePeer = secretChat
            } else if let mainPeer = mainPeer as? TelegramChannel, mainPeer.isMonoForum {
                if !mainPeer.groupAccess.canManageDirect {
                    effectivePeer = monoforumPeer
                }
            }


            if let peer = effectivePeer {
                if peer.restrictionText(context.contentSettings) == nil {
                    let resolvedOrigin = origin.restricting(peerId: peer.id)
                    let lifetime = resolvedOrigin.beginPresentation()
                    defer { lifetime.end() }
                    let controller = PeerInfoController(context: context, peer: peer, threadInfo: threadInfo, stories: stories, isAd: isAd, source: source, mediaMode: mediaMode, starGiftsProfile: starGiftsProfile, albumId: albumId, initialState: initialState, analyticsContext: resolvedOrigin)
                    controller.inheritAnalyticsContext(resolvedOrigin)
                    navigation.push(controller, animated, style: animated ? .push : Optional.none, clearStack: clearStack)
                }
            }
        })
    }
    
    private func inheritAnalyticsContext(_ inherited: AnalyticsContext) {
        let source: AnalyticsContext
        if let current = self.analyticsContext, current.isExcluded || !inherited.isExcluded {
            source = current
        } else {
            source = inherited
        }
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: source)
        if origin.isExcluded { self.analyticsContext?.scope?.exclude() }
        self.analyticsContext = origin
        self.mediaController?.inheritAnalyticsContext(origin)
    }

    private let mediaMode: PeerMediaCollectionMode?
    private let albumId: Int32?
    private let initialState: ViewControllerState
    private var manageFlow: AnalyticsFlow<AnalyticsFlows.PeerInfoManage>?
    private var isAnalyticsVisible = false
    private var canEditProfile = false
    private var loomEditFocusToRestore: (session: Int, field: PeerInfoEditFieldId, origin: PeerInfoEditFocusOrigin)?

    public override var state: ViewControllerState {
        didSet {
            if state != oldValue {
                updateAnalyticsState(from: oldValue)
            }
        }
    }

    private func updateAnalyticsState(from oldValue: ViewControllerState) {
        guard threadInfo == nil else {
            return
        }
        if state == .Edit {
            analyticsScreen = .peerInfoManage
            if peer.isGroup || peer.isSupergroup || peer.isChannel {
                manageFlow = AnalyticsFlow(engine: context.engine)
            }
        } else {
            analyticsScreen = .peerInfo
            if oldValue == .Edit {
                manageFlow?.finish(.success)
                manageFlow = nil
            }
        }
        if isAnalyticsVisible, let screen = analyticsScreen {
            Analytics.shared.screens.show(ObjectIdentifier(self), screen: screen, peerType: analyticsPeer)
        }
    }
    
    public init(context: Context, peer:Peer, threadInfo: ThreadInfo? = nil, stories: PeerExpiringStoryListContext? = nil, isAd: Bool = false, source: Source = .none, mediaMode: PeerMediaCollectionMode? = nil, starGiftsProfile: ProfileGiftsContext? = nil, albumId: Int32? = nil, linkedBotChannelId: PeerId? = nil, initialState: ViewControllerState = .Normal, analyticsContext: AnalyticsContext? = nil) {
        let peerId = peer.id
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext()).restricting(peerId: linkedBotChannelId ?? peerId)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        self.peerId = peer.id
        self.albumId = albumId
        self.peer = peer
        self.source = source
        self.threadInfo = threadInfo
        self.mediaMode = mediaMode
        self.initialState = initialState
        self.starGiftsProfile = starGiftsProfile ?? ProfileGiftsContext(account: context.account, peerId: peerId)
        
        if peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudChannel {
            self.stories = stories ?? .init(account: context.account, peerId: peerId)
        } else {
            self.stories = nil
        }
        
        var test: Bool = false
        #if DEBUG
        test = true
        #endif
        
        if peer.isBot, let botInfo = peer.botInfo, botInfo.flags.contains(.canEdit) || test {
            self.revenueContext = StarsRevenueStatsContext(account: context.account, peerId: peerId, ton: false)
            self.tonRevenueContext = StarsRevenueStatsContext(account: context.account, peerId: peerId, ton: true)
        } else if peer.isChannel || peer.isSupergroup {
            if peer.isAdmin {
                self.revenueContext = StarsRevenueStatsContext(account: context.account, peerId: peerId, ton: false)
                if peer.isChannel {
                    self.tonRevenueContext = StarsRevenueStatsContext(account: context.account, peerId: peerId, ton: true)
                } else {
                    self.tonRevenueContext = nil
                }
            } else {
                self.revenueContext = nil
                self.tonRevenueContext = nil
            }
        } else {
            self.revenueContext = nil
            self.tonRevenueContext = nil
        }
        
        if peer.isUser, !peer.isBot {
            self.savedMuicProfile = .init(account: context.account, peerId: peerId)
        } else {
            self.savedMuicProfile = nil
        }
        
        
        self.mediaController = makePeerMediaProfileBlock(context: context, peerId: linkedBotChannelId ?? peerId, threadInfo: threadInfo, isBot: peer.isBot, mode: mediaMode, starGiftsProfile: self.starGiftsProfile, analyticsContext: origin)
        super.init(context)
        self.analyticsContext = origin
        
        bar = .init(height: 0)
        
        if threadInfo != nil {
            analyticsScreen = .peerInfoTopic
        } else if initialState == .Edit {
            analyticsScreen = .peerInfoManage
        } else {
            analyticsScreen = .peerInfo
        }
        analyticsPeer = AnalyticsValues.PeerType(peer: peer, accountPeerId: context.peerId)
        
        let pushViewController:(ViewController) -> Void = { [weak self] controller in
            self?.navigationController?.push(controller)
        }
        
        _groupArguments = GroupInfoArguments(context: context, peerId: peerId, state: GroupInfoState(), isAd: isAd, pushViewController: pushViewController, pullNavigation:{ [weak self] () -> NavigationViewController? in
            return self?.navigationController
        }, mediaController: { [weak self] in
            return self?.mediaController
        })
        
        _userArguments = UserInfoArguments(context: context, peerId: peerId, state: UserInfoState(), isAd: isAd, pushViewController: pushViewController, pullNavigation:{ [weak self] () -> NavigationViewController? in
             return self?.navigationController
        }, mediaController: { [weak self] in
             return self?.mediaController
        }, getStarsContext: { [weak self] in
            return self?.revenueContext
        }, getTonContext: { [weak self] in
            return self?.tonRevenueContext
        }, getStarGiftsContext: { [weak self] in
            return self?.starGiftsProfile
        }, getSavedMusicContext: { [weak self] in
            return self?.savedMuicProfile
        })
        _userArguments.getController = { [weak self] in self }


        _channelArguments = ChannelInfoArguments(context: context, peerId: peerId, state: ChannelInfoState(), isAd: isAd, pushViewController: pushViewController, pullNavigation:{ [weak self] () -> NavigationViewController? in
            return self?.navigationController
        }, mediaController: { [weak self] in
              return self?.mediaController
        }, getStarGiftsContext: { [weak self] in
            return self?.starGiftsProfile
        })
        let manageStep: (AnalyticsFlows.PeerInfoManage.Step) -> Void = { [weak self] step in
            self?.manageFlow?.step(step)
        }
        _groupArguments.manageStep = manageStep
        _channelArguments.manageStep = manageStep
        let getAnalyticsContext: () -> AnalyticsContext = { [weak self] in
            return self?.analyticsContext ?? Analytics.shared.unresolvedContext()
        }
        _groupArguments.getAnalyticsContext = getAnalyticsContext
        _channelArguments.getAnalyticsContext = getAnalyticsContext
        _userArguments.getAnalyticsContext = getAnalyticsContext
        if let threadInfo = threadInfo {
            _topicArguments = TopicInfoArguments(context: context, peerId: peerId, state: TopicInfoState(threadId: threadInfo.message.threadId), isAd: isAd, pushViewController: pushViewController, pullNavigation:{ [weak self] () -> NavigationViewController? in
                return self?.navigationController
            }, mediaController: { [weak self] in
                  return self?.mediaController
            })
        }
        
     
        
    }
    
    deinit {
        disposable.dispose()
        argumentsAction.dispose()
        window?.removeAllHandlers(for: self)
    }
    
    public override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
        updateProfileAppearance()
    }
    
    private var isBirthdayPlayable = true
    
    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        mediaController?.setProfileActive(true)
        isAnalyticsVisible = true
        window?.set(handler: { [weak self] _ -> KeyHandlerResult in
            if let strongSelf = self {
                return strongSelf.returnKeyAction()
            }
            return .rejected
        }, with: self, for: .Return, priority: .high)
        
        window?.set(handler: { [weak self] _ -> KeyHandlerResult in
            if let strongSelf = self {
                return strongSelf.returnKeyAction()
            }
            return .rejected
        }, with: self, for: .Return, priority: .high, modifierFlags: [.command])
     
        
        if isBirthdayPlayable {
            let birthday = self.peerView.with({ ($0?.cachedData as? CachedUserData)?.birthday })
            
            if let item = genericView.list.item(stableId: UserInfoEntry<Context>.birthday(sectionId: 0, text: "", false, viewType: .legacy).stableId.hashValue), let birthday, birthday.isToday {
                playBirthdayAnimations(item, birthday: birthday)
            }
            isBirthdayPlayable = false
        }
        
       
        
    }
    
    private func playBirthdayAnimations(_ item: HostedRowItem, birthday: TelegramBirthday) {
        let context = self.context
        if let emoji = ["🎉", "🎆", "🎈"].randomElement() {
            
            let numbers:[Int: String] = [0: "0️⃣",
                          1: "1️⃣",
                          2: "2️⃣",
                          3: "3️⃣",
                          4: "4️⃣",
                          5: "5️⃣",
                          6: "6️⃣",
                          7: "7️⃣",
                          8: "8️⃣",
                          9: "9️⃣"]
            
            func separateNumbers(_ number: Int) -> [Int] {
                let numberString = String(number)
                var separatedNumbers = [Int]()
                
                for char in numberString {
                    if let digit = Int(String(char)) {
                        separatedNumbers.append(digit)
                    }
                }
                
                return separatedNumbers
            }

            
            let yearStickers: Signal<[TelegramMediaFile], NoError>
            if let year = birthday.yearsSince() {
                yearStickers = context.engine.stickers.loadedStickerPack(reference: .name("FestiveFontEmoji"), forceActualized: false) |> mapToSignal { loaded in
                    switch loaded {
                    case let .result(_, items, _):
                        var list: [TelegramMediaFile] = []
                        for number in separateNumbers(Int(year)) {
                            for item in items {
                                if item.file._parse().customEmojiText == numbers[number] {
                                    list.append(item.file._parse())
                                }
                            }
                        }
                        return .single(list)
                    default:
                        return .never()
                    }
                } |> take(1) |> deliverOnMainQueue
            } else {
                yearStickers = .single([])
            }
            
                
            _ = (combineLatest(context.diceCache.animationEffect(for: emoji) |> take(1), yearStickers) |> deliverOnMainQueue).startStandalone(next: { [weak item, weak self] values, yearStickers in
                if let file = values.first, let itemView = item?.view {
                    
                    let layer = InlineStickerView(account: context.account, file: file.2, size: NSMakeSize(300, 300), playPolicy: .onceEnd)
                    
                    layer.isEventLess = true
                    layer.userInteractionEnabled = false
                    
                    let point: NSPoint = itemView.convert(.zero, to: self?.genericView)

                    layer.setFrameOrigin(point.offsetBy(dx: 0, dy: -layer.frame.height / 2))
                    
                    self?.genericView.addSubview(layer)
                    
                    layer.animateLayer.triggerOnState = (.stoped, { [weak layer] state in
                        layer?.removeFromSuperview()
                    })
                    
                    layer.animateLayer.triggerOnState = (.finished, { [weak layer] state in
                        layer?.removeFromSuperview()
                    })
                    
                    for (i, number) in yearStickers.enumerated() {
                        
                        let layer = InlineStickerItemLayer(account: context.account, file: number, size: NSMakeSize(80, 80))
                        
                        layer.superview = self?.genericView
                        layer.isPlayable = true
                        
                        let point: NSPoint = itemView.convert(.zero, to: nil)

                        layer.frame = CGRect.init(origin: point.offsetBy(dx: CGFloat(i) * layer.size.width, dy: -layer.size.height / 2), size: layer.size)
                        
                        layer.animateScale(from: 0.01, to: 1.0, duration: 0.2)
                        layer.animateAlpha(from: 0, to: 1.0, duration: 0.2)

                        let windowSize = context.window.frame
                        
                        parabollicReactionAnimation(layer, fromPoint: layer.frame.origin, toPoint: NSMakePoint(windowSize.width / 2 + CGFloat(i) * layer.size.width, windowSize.height), window: context.window, completion: { _ in
                            
                        }, duration: 3.0)
                    }
                    
                    PlayConfetti(for: context.window)
                }
            })
        }
    }
    
    
    public override func viewWillDisappear(_ animated: Bool) {
        mediaController?.setProfileActive(false)
        loomEditFocusToRestore = nil
        _userArguments?.setEmojiPermissionRequestsActive(false)
        super.viewWillDisappear(animated)
        window?.removeAllHandlers(for: self)
    }
    
    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isAnalyticsVisible = false
    }
    
    public override func viewWillAppear(_ animated: Bool) {
        _userArguments?.setEmojiPermissionRequestsActive(true)
        super.viewWillAppear(animated)
        _leftBar?.isHidden = isOwnSettingsProfile
        if isOwnSettingsProfile {
            updateProfileAppearance()
        }
        AppActions.perform(.peerInfoPrefetchQrStudio, context, peer)
        if initialState == .Edit {
            update(with: initialState)
        }
    }
    
    public override func getLeftBarViewOnce() -> BarView {
        return BarView(controller: self)
    }
    public override func getRightBarViewOnce() -> BarView {
        return BarView(controller: self)
    }
    
    public override func returnKeyAction() -> KeyHandlerResult {
        if let currentEvent = NSApp.currentEvent, state == .Edit {
            if FastSettings.checkSendingAbility(for: currentEvent) {
                changeState()
                return .invoked
            }
        }
        
        return .invokeNext
    }
    
    private func updateProfileScrollState(animated: Bool) {
        if botProfileWidgetTitle != nil {
            genericView.updateProfileIdentity(nil)
            return
        }
        let table = genericView.list
        var header: PeerInfoProfileHeader<Context>?
        table.enumerateItems(with: { item in
            if let item = item as? PeerInfoProfileHeader<Context> {
                header = item
                return false
            }
            return true
        })
        let pinned = genericView.updateProfileIdentity(header)
        let expandedPhotoScroll = header?.usesProfileLayout == true && header?.isAvatarExpanded == true
            ? max(0, table.liveDocumentOffset.y) : 0
        updateScrollState(pinned ? .pageIn : .pageUp, expandedPhotoScroll: expandedPhotoScroll, animated: animated)
    }

    private func updateProfileAppearance() {
        let view = genericView
        let table = view.list
        var gradient: [NSColor]?
        var mediaPane: PeerMediaBlockRowItem<Context>?
        var editingContact = false
        table.enumerateItems { item in
            if let header = item as? PeerInfoProfileHeader<Context> {
                editingContact = header.usesProfileEditLayout
                if header.usesProfileCover, header.colorfulProfile {
                    gradient = header.backgroundGradient
                }
            }
            if let pane = item as? PeerMediaBlockRowItem<Context>, pane.isMediaVisible {
                mediaPane = pane
                return false
            }
            return true
        }
        let isPinned = mediaPane.map {
            PeerInfoCardAppearance.tabsArePinned(paneTop: table.rectOf(item: $0).minY, scroll: table.liveDocumentOffset.y, navigationBottom: PeerInfoView<Context>.navigationHeight)
        } ?? false
        let mediaIsEmbedded = mediaController.map { $0.isLoaded() && table.peerInfoHostsMediaPane($0.profileBlockView) && $0.mainTable != nil } ?? false
        view.profileMediaPane = mediaIsEmbedded ? mediaPane : nil

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.setProfileGradient(gradient, editingContact: editingContact)
        mediaController?.setProfileAppearance(view.profileCardAppearance)
        updateNavigationGlassTint()
        if mediaIsEmbedded {
            mediaController?.setProfileBlockVisible(isPinned)
        }
        CATransaction.commit()
    }

    private func updateNavigationGlassTint() {
        let view = genericView
        var expandedPhoto = false
        view.list.enumerateItems { item in
            if let header = item as? PeerInfoProfileHeader<Context> {
                expandedPhoto = header.isAvatarExpanded
                return false
            }
            return true
        }
        let tint = expandedPhoto ? NSColor.black.withAlphaComponent(0.3) :
            view.profileColor(at: view.navigationBarView.frame.midY).map(PeerInfoCardAppearance.controlTint)
        let colored = tint != nil
        if colored != profileNavigationIsColored {
            profileNavigationIsColored = colored
            requestUpdateBackBar()
            requestUpdateCenterBar()
            requestUpdateRightBar()
        }
        (_leftBar as? BackNavigationBar)?.button.glassTintColor = tint
        if isOwnSettingsProfile {
            navigationController?.updatePersistentToolbarAppearance(tint: tint, colored: colored)
        }
        let mediaButtons = mediaController.map { $0.isLoaded() ? $0.stackedBarButtons : [] } ?? []
        for button in stackedBar.buttons + mediaButtons {
            (button as? TextButton)?.set(color: colored ? .white : theme.colors.text, for: .Normal)
            button.glassTintColor = tint
            (button.additionalGlassEffectView as? LiquidGlassView)?.customTint = tint
        }
    }
    
    func showBotProfileWidgetCenterBar(_ bar: BarView?) {
        genericView.setCenterView(bar ?? _centerBar, profileOwnsTitle: bar == nil, animated: true)
    }

    func botProfileWidgetPillLimits() -> (minX: CGFloat, maxX: CGFloat) {
        let bar = genericView.navigationBarView
        let spacing = BotProfileWidgetTitleBar.backSpacing
        var minX: CGFloat = 12
        if let back = (_leftBar as? BackNavigationBar)?.button, back.superview != nil, !back.isHidden {
            minX = bar.convert(back.bounds, from: back).maxX + spacing
        }
        var maxX = bar.frame.width - 12
        if let right = _rightBar, right.superview === bar, right.frame.width > 0 {
            maxX = right.frame.minX - spacing
        }
        return (minX: minX, maxX: max(minX, maxX))
    }

    func detachProfileMediaBlock() {
        guard let mediaController, mediaController.isLoaded(), genericView.list.peerInfoHostsMediaPane(mediaController.view) else {
            return
        }
        genericView.profileMediaPane = nil
        mediaController.setProfileBlockVisible(false)
        mediaController.view.removeFromSuperview()
    }


    private var profileNavigationIsColored = false
    private var _leftBar: BarView!
    private var _centerBar: TitledBarView!
    private var _rightBar: BarView!

    public override func viewDidLoad() -> Void {

        if let environment = (context as? LoomUIContextProviding)?.loomUI {
            genericView.attachLoomPage(environment: environment, account: context)
        } else {
            NSLog("PeerInfoController: missing Loom environment for peer.info.page")
        }

        _leftBar = super.getLeftBarViewOnce()
        _leftBar.isHidden = isOwnSettingsProfile
        _centerBar = super.getCenterBarViewOnce()
        _rightBar = super.getRightBarViewOnce()

        _centerBar.userInteractionEnabled = false
        _centerBar.isEventLess = true
        _centerBar.containerView.isEventLess = true
        
        genericView.set(leftBar: _leftBar, centerView: _centerBar, rightView: _rightBar , controller: self, animated: false)

        mediaController?.embeddedSubtitleChanged = { [weak self] in
            self?.genericView.layoutProfileIdentity()
        }

        super.viewDidLoad()

        genericView.isLoomEditSaving = { [weak self] in
            guard let self else { return false }
            return self._userArguments?.isLoomEditSaving == true
                || self._groupArguments?.isLoomEditSaving == true
                || self._channelArguments?.isLoomEditSaving == true
        }

        if let chat = navigationController?.controller as? ChatController<Context>,
           chat.chatLocation.peerId == peerId, chat.chatLocation.threadId == nil {
            _userArguments.openedFromChat = true
        }

        genericView.updateScrollState(scrollState, animated: false)
        if threadInfo == nil, state == .Normal {
            requestUpdateCenterBar()
        }
        if nameColor != nil {
            genericView.updateEdgeShadowOpacity(0)
        }
        

        genericView.layer?.masksToBounds = false
        
        genericView.list.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self] _ in
            self?.updateProfileAppearance()
            self?.updateProfileScrollState(animated: true)
        }))
        
        self.genericView.list.verticalScrollElasticity = .none
        
        if peer.isChannel {
            _ = context.engine.peers.requestRecommendedChannels(peerId: peerId, forceUpdate: true).startStandalone()
        } else if peer.isBot {
            _ = context.engine.peers.requestRecommendedBots(peerId: peerId, forceUpdate: true).startStandalone()
        }
        
        
        let previousEntries = Atomic<[AppearanceWrapperEntry<PeerInfoSortableEntry>]?>(value: nil)
        let context = self.context
        let peerId = self.peerId
        let initialSize = atomicSize
        let onMainQueue: Atomic<Bool> = Atomic(value: true)
        let threadId = threadInfo?.message.threadId
                        
        if let mediaController {
            mediaController.navigationController = self.navigationController
            mediaController._frameRect = NSMakeRect(0, 0, bounds.width, max(0, bounds.height - 64))
            mediaController.bar = .init(height: 0)
            mediaController.headerOverflow = 64
            mediaController.loadViewIfNeeded()
        }
        
        let inputActivity = context.account.peerInputActivities(peerId: .init(peerId: peerId, category: .global))
            |> map { activities -> [PeerId : PeerInputActivity] in
                return activities.reduce(into: [:], { current, activity in
                    current[activity.0] = activity.1
                })
        }
        |> distinctUntilChanged
        
        let inputActivityState: Promise<[PeerId : PeerInputActivity]> = Promise([:])
        

        arguments.set(context.account.postbox.loadedPeerWithId(peerId) |> deliverOnMainQueue |> mapToSignal { [weak self] peer in
            guard let `self` = self else {return .never()}
            
            self._topicArguments?.peer = peer
            self._groupArguments?.peer = peer
            self._channelArguments?.peer = peer
            self._userArguments?.peer = peer

            let avatarExpandedDidChange: () -> Void = { [weak self] in
                self?.updateProfileScrollState(animated: true)
                self?.updateNavigationGlassTint()
            }
            self._topicArguments?.avatarExpandedDidChange = avatarExpandedDidChange
            self._groupArguments?.avatarExpandedDidChange = avatarExpandedDidChange
            self._channelArguments?.avatarExpandedDidChange = avatarExpandedDidChange
            self._userArguments?.avatarExpandedDidChange = avatarExpandedDidChange

            if peer.isForumOrMonoForum && threadId != nil {
                return .single(self._topicArguments)
            }
            if peer.isGroup || peer.isSupergroup {
                inputActivityState.set(inputActivity)
            }
            
            if peer.isGroup || peer.isSupergroup {
                return .single(self._groupArguments)
            } else if peer.isChannel {
                return .single(self._channelArguments)
            } else {
                return .single(self._userArguments)
            }
        })
        
        let actionsDisposable = DisposableSet()
        
        var loadMoreControl: PeerChannelMemberCategoryControl?
        
        
        
        let mediaTabsData: Signal<PeerMediaTabsData, NoError> = mediaController?.tabsValue ?? .single(PeerMediaTabsData(collections: [], loaded: true))
        let mediaReady: Signal<Bool, NoError>
        if let mediaController {
            if mediaMode != nil {
                mediaReady = mediaController.ready.get() |> filter { $0 } |> take(1)
            } else {
                mediaReady = mediaController.ready.get() |> take(1)
            }
        } else {
            mediaReady = .single(true)
        }
        
        
        let source = self.source
        
        let storiesSignal: Signal<PeerExpiringStoryListContext.State?, NoError>
        if let stories = self.stories {
            storiesSignal = stories.state |> map(Optional.init)
        } else {
            storiesSignal = .single(nil)
        }
        
        let revenueState: Signal<StarsRevenueStatsContextState?, NoError>
        if let revenueContext {
            revenueState = revenueContext.state |> map(Optional.init)
        } else {
            revenueState = .single(nil)
        }
        
        let tonRevenueState: Signal<StarsRevenueStatsContextState?, NoError>
        if let tonRevenueContext {
            tonRevenueState = tonRevenueContext.state |> map(Optional.init)
        } else {
            tonRevenueState = .single(nil)
        }
        
        let savedMuicProfileState: Signal<ProfileSavedMusicContext.State?, NoError>
        if let savedMuicProfile {
            savedMuicProfileState = savedMuicProfile.state |> map(Optional.init)
        } else {
            savedMuicProfileState = .single(nil)
        }
        
        let personalChannelSignal: Signal<UserInfoPersonalChannel?, NoError>
        if peerId.namespace == Namespaces.Peer.CloudUser {
            personalChannelSignal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.PersonalChannel(id: peerId)) |> mapToSignal { value in
                switch value {
                case let .known(channel):
                    if let channel = channel {
                        let history = context.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: channel.peerId, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: 10, fixedCombinedReadStates: nil) |> map {
                            ($0.0.entries.last?.message, $0.0.isLoading)
                        }
                        return combineLatest(context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: channel.peerId)), history) |> map { peer, history in
                            if let peer {
                                return UserInfoPersonalChannel(peer: peer, message: history.0.flatMap(EngineMessage.init), subscribers: channel.subscriberCount, isLoading: history.1)
                            } else {
                                return nil
                            }
                        }
                    } else {
                        return .single(nil)
                    }
                case .unknown:
                    return .single(nil)
                }
            }
        } else {
            personalChannelSignal = .single(nil)
        }
        
        let transition: Signal<(PeerView, PeerInfoTransition, MessageHistoryThreadData?, EnginePeer?), NoError> = arguments.get() |> mapToSignal { arguments in
            
            let inviteLinksCount: Signal<Int32, NoError>
            if let peer = arguments.peer as? TelegramChannel, peer.groupAccess.canCreateInviteLink {
                if let arguments = arguments as? GroupInfoArguments<Context> {
                    inviteLinksCount = arguments.linksManager.state |> map {
                        $0.effectiveCount
                    }
                } else if let arguments = arguments as? ChannelInfoArguments<Context> {
                    inviteLinksCount = arguments.linksManager.state |> map {
                        $0.effectiveCount
                    }
                } else {
                    inviteLinksCount = .single(0)
                }
            } else {
                inviteLinksCount = .single(0)
            }
            
            
            let channelMembersPromise = Promise<[RenderedChannelParticipant]>()
            if peerId.namespace == Namespaces.Peer.CloudChannel {
                if let peer = arguments.peer as? TelegramChannel, peer.isSupergroup || peer.isGigagroup {
                    let (disposable, control) = context.peerChannelMemberCategoriesContextsManager.recent(peerId: peerId, updated: { state in
                        channelMembersPromise.set(.single(state.list))
                    })
                    actionsDisposable.add(disposable)

                    let (contactsDisposable, _) = context.peerChannelMemberCategoriesContextsManager.contacts(peerId: peerId, updated: { _ in
                        
                    })
                    actionsDisposable.add(contactsDisposable)
                    
                    loadMoreControl = control
                } else {
                    channelMembersPromise.set(.single([]))
                }
            } else {
                channelMembersPromise.set(.single([]))
            }
            
            let joinRequestsCount: Signal<Int32, NoError>
            if let peer = arguments.peer as? TelegramChannel, peer.groupAccess.canCreateInviteLink {
                if let arguments = arguments as? GroupInfoArguments<Context> {
                    joinRequestsCount = arguments.requestManager.state |> map {
                        Int32($0.waitingCount)
                    }
                } else if let arguments = arguments as? ChannelInfoArguments<Context> {
                    joinRequestsCount = arguments.requestManager.state |> map {
                        Int32($0.waitingCount)
                    }
                } else {
                    joinRequestsCount = .single(0)
                }
            } else {
                joinRequestsCount = .single(0)
            }
            
            
            let availableReactions: Signal<AvailableReactions?, NoError> = context.reactions.stateValue

            let globalNotificationSettings: Signal<GlobalNotificationSettings, NoError> = context.account.postbox.preferencesView(keys: [PreferencesKeys.globalNotifications]) |> map { view in
                return view.values[PreferencesKeys.globalNotifications]?.get(GlobalNotificationSettings.self) ?? GlobalNotificationSettings.defaultSettings
            }
            
            
            let threadData: Signal<MessageHistoryThreadData?, NoError>
            let threadPeer: Signal<EnginePeer?, NoError>
            if let threadId = threadId {
                let key: PostboxViewKey = .messageHistoryThreadInfo(peerId: peerId, threadId: threadId)
                threadData = context.account.postbox.combinedView(keys: [key]) |> map { views in
                    let view = views.views[key] as? MessageHistoryThreadInfoView
                    let data = view?.info?.data.get(MessageHistoryThreadData.self)
                    return data
                }
                threadPeer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: PeerId(threadId)))
            } else {
                threadData = .single(nil)
                threadPeer = .single(nil)
            }
            
            
            
            return combineLatest(queue: prepareQueue, context.account.viewTracker.peerView(peerId, updateData: true), arguments.statePromise, appearanceSignal, inputActivityState.get(), channelMembersPromise.get(), mediaTabsData, mediaReady, inviteLinksCount, joinRequestsCount, availableReactions, threadData, threadPeer, storiesSignal, personalChannelSignal, revenueState, tonRevenueState, webAppPermissionsState(context: context, peerId: peerId), savedMuicProfileState, globalNotificationSettings)
            |> mapToQueue { view, state, appearance, inputActivities, channelMembers, mediaTabsData, _, inviteLinksCount, joinRequestsCount, availableReactions, threadData, threadPeer, stories, personalChannel, revenueState, tonRevenueState, webAppPermissionsState, savedMuicProfileState, globalNotificationSettings -> Signal<(PeerView, PeerInfoTransition, MessageHistoryThreadData?, EnginePeer?), NoError> in
                    
                    
                let contactEditTheme: PeerInfoRowTheme?
                if (state as? UserInfoState)?.editingState != nil, PeerInfoProfileHeader<Context>.usesContactEditor(for: view) {
                    let peer = peerViewMainPeer(view)
                    let edge = PeerInfoProfileHeader<Context>.nameColor(peer) == nil ? nil : PeerInfoProfileHeader<Context>.profileGradient(for: peer, context: context, dark: theme.colors.isDark).last
                    contactEditTheme = PeerInfoCardAppearance.contactEditTheme(edge: edge)
                } else {
                    contactEditTheme = nil
                }
                let isEditing = (state as? UserInfoState)?.editingState != nil || (state as? GroupInfoState)?.editingState != nil || (state as? ChannelInfoState)?.editingState != nil
                let entries:[AppearanceWrapperEntry<PeerInfoSortableEntry>] = peerInfoEntries(view: view, threadData: threadData, threadPeer: threadPeer, arguments: arguments, inputActivities: inputActivities, channelMembers: channelMembers, mediaTabsData: mediaTabsData, inviteLinksCount: inviteLinksCount, joinRequestsCount: joinRequestsCount, availableReactions: availableReactions, source: source, stories: stories, personalChannel: personalChannel, revenueState: revenueState, tonRevenueState: tonRevenueState, webAppPermissionsState: webAppPermissionsState, savedMuicProfileState: savedMuicProfileState, globalNotificationSettings: globalNotificationSettings).map({PeerInfoSortableEntry(entry: $0, contactEditTheme: contactEditTheme, isEditing: isEditing)}).map({AppearanceWrapperEntry(entry: $0, appearance: appearance)})
                    let previous = previousEntries.swap(entries)
                    return prepareEntries(from: previous, to: entries, account: context.account, initialSize: initialSize.modify({$0}), peerId: peerId, arguments:arguments, animated: previous != nil) |> runOn(onMainQueue.swap(false) ? .mainQueue() : prepareQueue) |> map { (view, $0, threadData, threadPeer) }
                    
            } |> deliverOnMainQueue
            } |> afterDisposed {
                actionsDisposable.dispose()
            }
                
        
        var scrollToMedia = false
        
        disposable.set(transition.start(next: { [weak self] (peerView, transition, threadData, threadPeer) in
            
            _ = self?.peerView.swap(peerView)
            if let peer = peerViewMainPeer(peerView), peer is TelegramUser {
                self?._userArguments.configureAgent(peer: peer)
                self?._userArguments.configureSecretChatKey()
            }

            let editable:Bool
            if let peer = peerViewMainPeer(peerView) {
                if let peer = peer as? TelegramChannel {
                    switch peer.info {
                    case .broadcast:
                        editable = peer.adminRights != nil || peer.flags.contains(.isCreator)
                    case .group:
                        if let threadData = threadData {
                            let right = peer.adminRights?.rights.contains(.canManageTopics) ?? false
                            editable = ((peer.isAdmin && right) || threadData.isOwnedByMe) && threadPeer == nil
                        } else {
                            editable = peer.adminRights != nil || peer.flags.contains(.isCreator)
                        }
                    }
                } else if let group = peer as? TelegramGroup {
                    switch group.role {
                    case .admin, .creator:
                        editable = true
                    default:
                        editable = group.groupAccess.canEditGroupInfo || group.groupAccess.canEditMembers
                    }
                } else if peer is TelegramUser, !peer.isBot, peerView.peerIsContact {
                    if peerId.namespace == Namespaces.Peer.SecretChat {
                        editable = false
                    } else {
                        editable = true
                    }
                } else if let botInfo = peer.botInfo, botInfo.flags.contains(.canEdit) {
                    editable = true
                } else {
                    editable = context.peerId == peerId
                }
            } else {
                editable = false
            }
            self?.canEditProfile = editable
            self?.set(editable: editable)
            self?.refreshBotProfileWidgetChrome()
            
            self?.genericView.list.peerInfoMerge(transition)
            self?.genericView.updateProfileEditorSaveGate()
            if self?.loomEditFocusToRestore != nil {
                DispatchQueue.main.async { [weak self] in self?.restoreLoomEditFocus() }
            }
            if let self, self.botProfileWidgetTitle != nil {
                self.genericView.updateBotProfileWidgetViewport(height: self.genericView.list.peerInfoViewportHeight)
                self.detachProfileMediaBlock()
            }
            self?.updateProfileAppearance()
            self?.updateProfileScrollState(animated: false)
            if self?.scrollState == .pageIn {
                self?.requestUpdateCenterBar()
            }
            self?.readyOnce()
            
            if let peer = peerViewMainPeer(peerView) {
                if let channel = peer as? TelegramChannel {
                    switch channel.participationStatus {
                    case .member, .left:
                        break
                    case .kicked:
                        self?.navigationController?.close()
                    }
                } else if let group = peer as? TelegramGroup {
                    switch group.membership {
                    case .Member, .Left:
                        break
                    case .Removed:
                        self?.navigationController?.close()
                    }
                }
            }
            
            if let mediaMode = self?.mediaMode, !scrollToMedia {
                var stableId: AnyHashable?
                self?.genericView.list.enumerateItems(with: { item in
                    if let item = item as? PeerMediaBlockRowItem<Context> {
                        stableId = item.stableId
                        return false
                    } else {
                        return true
                    }
                })
                
                if let stableId {
                    scrollToMedia = true
                    self?.genericView.list.peerInfoScroll(to: .top(id: stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: 0))
                    if let albumId = self?.albumId {
                        switch mediaMode {
                        case .stories:
                            self?.mediaController?.selectStoryAlbum(albumId)
                        case .gifts:
                            self?.mediaController?.selectGiftsAlbum(albumId)
                        default:
                            break
                        }
                    }
                }
            }

        }))
        
     
        genericView.list.peerInfoSetLoadMore {
            if let loadMoreControl = loadMoreControl {
                context.peerChannelMemberCategoriesContextsManager.loadMore(peerId: peerId, control: loadMoreControl)
            }
        }
       
        
    }
    
    public override func backKeyAction() -> KeyHandlerResult {
        if state == .Edit {
            return .invokeNext
        }
        return .rejected
    }
    
    func updateArguments(_ f:@escaping(PeerInfoArguments<Context>) -> Void) {
        argumentsAction.add((arguments.get() |> take(1)).start(next: { arguments in
            f(arguments)
        }))
    }
    
    public override func update(with state: ViewControllerState) {
        
        if let peerView = peerView.with ({$0}) {
            updateArguments({ [weak self] arguments in
                guard let `self` = self else {
                    return
                }
                if self.peerId == self.context.peerId {
                    let push: (ViewController) -> Void = { [weak self] controller in
                        self?.navigationController?.push(controller)
                    }
                    if let controller = LoomScreens.controller("settings.editAccountInfo", context: arguments.context, native: ["push": push]) {
                        push(controller)
                    }
                } else {
                    if state == .Edit {
                        guard !arguments.isLoomEditSaving else { return }
                        arguments.beginLoomEditSession()
                    }
                    let updateState = arguments.updateEditable(state == .Edit, peerView: peerView, controller: self)
                    let table = self.genericView.list
                    if !updateState, state == .Normal,
                       let item = self.loomEditItem(session: arguments.loomEditSession), item.requiredField != nil {
                        item.editSession?.needsValidationShake = true
                        table.peerInfoApplyValidationShake()
                        table.peerInfoScroll(to: .top(id: item.stableId, innerId: nil, animated: true, focus: .init(focus: false), inset: 0), toVisible: true) { [weak table] completed in
                            guard completed else { return }
                            DispatchQueue.main.async { [weak table] in
                                table?.peerInfoApplyValidationShake()
                            }
                        }
                    } else {
                        table.peerInfoScroll(to: .up(true))
                    }
                    if updateState {
                        self.applyState(state)
                    }
                }
            })
        }
    }
    
    private func loomEditItem(session: Int) -> PeerInfoLoomEditItem? {
        var result: PeerInfoLoomEditItem?
        genericView.list.enumerateItems { item in
            guard let item = item as? PeerInfoLoomEditItem, item.session == session, !item.isStandaloneFooter else { return true }
            result = item
            return false
        }
        return result
    }

    func mountedLoomEditSession(_ arguments: PeerInfoArguments<Context>) -> PeerInfoEditSession? {
        guard state == .Edit,
              let session = loomEditItem(session: arguments.loomEditSession)?.editSession,
              session.hasMountedLoom else { return nil }
        return session
    }

    func loomEditSaveFailureHandler(_ arguments: UserInfoArguments<Context>, session: PeerInfoEditSession) -> () -> Void {
        let item = loomEditItem(session: session.id)
        let id = session.id
        let focusedField = item == nil ? nil : genericView.list.peerInfoFocusedEditField
        return { [weak self, weak arguments] in
            DispatchQueue.main.async { [weak self, weak arguments] in
                guard let self, let arguments, let submission = arguments.loomEditSession(matching: id),
                      submission.hasPendingLoomSubmission else { return }
                guard self.canEditProfile, self.isAnalyticsVisible, self.state == .Normal,
                      let userState = arguments.state as? UserInfoState,
                      userState.editingState != nil, !userState.savingData else {
                    _ = submission.finishSubmission()
                    return
                }
                arguments.beginLoomEditSession()
                if let focusedField, let origin = submission.focusOriginAfterRelease {
                    self.loomEditFocusToRestore = (arguments.loomEditSession, focusedField, origin)
                }
                self.applyState(.Edit)
                arguments.updateInfoState { $0 }
            }
        }
    }

    private func restoreLoomEditFocus() {
        guard let target = loomEditFocusToRestore else { return }
        guard state == .Edit, _userArguments?.loomEditSession == target.session else {
            loomEditFocusToRestore = nil
            return
        }
        let table = genericView.list
        guard let window = table.peerInfoHostView.window else { return }
        guard target.origin.matches(window) else {
            loomEditFocusToRestore = nil
            return
        }
        guard let item = loomEditItem(session: target.session), item.expectedFields.contains(target.field) else { return }
        func focus() -> Bool {
            table.peerInfoFocusEditField(target.field, in: item)
        }
        table.peerInfoCancelScrollAnimation()
        if focus() {
            loomEditFocusToRestore = nil
            return
        }
        table.peerInfoScroll(to: .top(id: item.stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: 0))
        table.peerInfoHostView.layoutSubtreeIfNeeded()
        if focus() {
            loomEditFocusToRestore = nil
        }
    }

    func releaseLoomEditFocus(for session: PeerInfoEditSession) {
        defer { genericView.updateProfileEditorSaveGate() }
        let table = genericView.list
        guard let window = table.peerInfoHostView.window, let editor = window.firstResponder as? NSView,
              genericView.isProfileEditInput(editor), window.makeFirstResponder(nil) else { return }
        session.focusOriginAfterRelease = PeerInfoEditFocusOrigin(window)
    }

    private func applyState(_ state: ViewControllerState) {
        super.update(with: state)
    }
    
    public override func escapeKeyAction() -> KeyHandlerResult {
        if state == .Edit {
            updateArguments({ arguments in
                arguments.dismissEdition()
            })
            manageFlow?.finish(.cancelled)
            state = .Normal
            return .invoked
        }
        if let mediaController, mediaController.isProfileBlockVisible {
            return mediaController.escapeSelection()
        }
        return .rejected
    }
    
}



extension PeerInfoController: EditableNavigationTitleProviding {
    public func makeEditTitleButton() -> TextButton {
        let caption = LoomAttributedText(frame: NSMakeRect(0, 0, 16, 14), alignment: .center, usesNativeFontSmoothing: true)
        var renderedTitle: (text: NSAttributedString, scale: CGFloat)?
        return TextButton(titleView: caption, updateTitle: { text in
            let scale = System.backingScale
            guard renderedTitle?.text != text || renderedTitle?.scale != scale else { return }
            renderedTitle = (text, scale)
            let filter = PresentationTheme.current.contentFilter
            caption.setContentFilter(filter.isIdentity ? nil : LoomHostTextContentFilter(id: filter, applyBGRA: filter.applyBGRA))
            caption.update(text, width: .greatestFiniteMagnitude, lineLimit: 1)
        })
    }
}
