import Cocoa
import TGUIKit
import GeneralRows
import InputDataUI
import TelegramCore

import SwiftSignalKit
import Postbox
import TelegramContext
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
import StatisticsUI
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
    let mediaController: ()->PeerMediaController<Context>?
    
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
        PeerInfoNavigationHooks.shared.openQrStudioObserved(context, peerId, { [weak control] in control }, analyticsContext: captureAnalyticsContext())
    }
    private let _statePromise = Promise<PeerInfoState>()
    
    var statePromise:Signal<PeerInfoState, NoError> {
        return _statePromise.get()
    }
    
    private let value:Atomic<PeerInfoState>
    
    var state:PeerInfoState {
        return value.modify {$0}
    }
    
    func updateInfoState(_ f: (PeerInfoState) -> PeerInfoState) -> Void {
        _statePromise.set(.single(value.modify(f)))
    }
    
    func copy(_ string: String) {
        copyToClipboard(string)
        showModalText(for: context.window, text: strings().shareLinkCopied)
    }
    
    func archiveStories() {
        self.pushViewController(StoryMediaController(context: context, peerId: peerId, listContext: PeerStoryListContext(account: context.account, peerId: peerId, isArchived: true, folderId: nil), standalone: true, isArchived: true))
    }
    
    func blocked() -> Void {
        pushViewController(PeerInfoNavigationHooks.shared.makeChannelBlacklistController(context, peerId))
    }
    
    func boosts(_ access: GroupAccess) {
        let context = self.context
        
        if access.isCreator || self.peer?.isAdmin == true {
            self.pushViewController(ChannelBoostStatsController(context: context, peerId: peerId, isGroup: true))
        } else {
            let signal: Signal<(Peer, ChannelBoostStatus?, MyBoostStatus?)?, NoError> = context.account.postbox.loadedPeerWithId(peerId) |> mapToSignal { value in
                return combineLatest(context.engine.peers.getChannelBoostStatus(peerId: value.id), context.engine.peers.getMyBoostStatus()) |> map {
                    (value, $0, $1)
                }
            }
            _ = showModalProgress(signal: signal, for: context.window).start(next: { value in
                if let value = value, let boosts = value.1 {
                    showModal(with: BoostChannelModalController(context: context, peer: value.0, boosts: boosts, myStatus: value.2), for: context.window)
                } else {
                    alert(for: context.window, info: strings().unknownError)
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
            if let peer {
                self?.pullNavigation()?.push(ChannelEventLogController(context, peer: peer))
            }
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
                        alert(for: context.window, info: strings().errorAnError)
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
        pushViewController(PeerInfoNavigationHooks.shared.makeSelectColorController(context, peer))
    }
    
    func openStats(canSeeTon: Bool, canSeeStars: Bool) {
        self.pushViewController(ChannelStatsSegmentController(context, peerId: peerId, isChannel: true, monetization: canSeeTon, stars: canSeeStars && !canSeeTon, onlyMonetization: true, analyticsContext: captureAnalyticsContext()))
    }
    
    func openWelcomeMessages() {
        pushViewController(PeerInfoNavigationHooks.shared.makeWelcomeMessageController(context, peerId))
    }
    
    func setupDiscussion() {
        manageStep?(.openLinkedChat)
        _ = (self.context.account.postbox.loadedPeerWithId(self.peerId) |> deliverOnMainQueue).start(next: { [weak self] peer in
            if let `self` = self {
                self.pushViewController(PeerInfoNavigationHooks.shared.makeChannelDiscussionSetupController(self.context, peer))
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
        PeerInfoNavigationHooks.shared.openFragment(context, peerId, subject, { [weak self] text in
            self?.copy(text)
        })
    }
    
    func toggleNotifications(_ currentlyMuted: Bool) {
        
        toggleNotificationsDisposable.set(context.engine.peers.togglePeerMuted(peerId: effectivePeerId, threadId: nil).start())
        
        showModalText(for: context.window, text: currentlyMuted ? strings().toastUnmuted : strings().toastMuted)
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
    
    init(context: Context, peerId:PeerId, state:PeerInfoState, isAd: Bool, pushViewController:@escaping(ViewController)->Void, pullNavigation:@escaping()->NavigationViewController?, mediaController: @escaping()->PeerMediaController<Context>?, getStarsContext: (()->StarsRevenueStatsContext?)? = nil, getTonContext: (()->StarsRevenueStatsContext?)? = nil, getStarGiftsContext: (()->ProfileGiftsContext?)? = nil, getSavedMusicContext: (()->ProfileSavedMusicContext?)? = nil) {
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
    let contactEditTheme: GeneralRowItem.Theme?
    let isEditing: Bool
    
    func item<Context: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<Context>) -> TableRowItem {
        let item: TableRowItem
        if let entry = entry as? UserInfoEntry<Context> {
            item = entry.item(initialSize: initialSize, arguments: arguments, contactEditTheme: contactEditTheme)
        } else {
            item = entry.item(initialSize: initialSize, arguments: arguments)
        }
        if !(item is PeerInfoHeadItem<Context>), !(item is PeerMediaBlockRowItem<Context>) {
            PeerInfoCardAppearance.applyCardLayout(to: item)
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
        return lhs.entry.isOrderedBefore(rhs.entry)
    }
}

struct PeerMediaTabsData : Equatable {
    let collections:[PeerMediaCollectionMode]
    let loaded: Bool
}


fileprivate func prepareEntries<Context: AccountContextProtocol>(from:[AppearanceWrapperEntry<PeerInfoSortableEntry>]?, to:[AppearanceWrapperEntry<PeerInfoSortableEntry>], account:Account, initialSize:NSSize, peerId:PeerId, arguments: PeerInfoArguments<Context>, animated:Bool) -> Signal<TableUpdateTransition, NoError> {
    
    return Signal { subscriber in
        
        var cancelled = false
        
        if Thread.isMainThread {
            var initialIndex:Int = 0
            var height:CGFloat = 0
            var firstInsertion:[(Int, TableRowItem)] = []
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
            subscriber.putNext(TableUpdateTransition(deleted: [], inserted: firstInsertion, updated: [], state: .none(nil)))
            
            prepareQueue.async {
                if !cancelled {
                    var insertions:[(Int, TableRowItem)] = []
                    let updates:[(Int, TableRowItem)] = []
                    
                    for i in initialIndex ..< entries.count {
                        let item:TableRowItem
                        item = entries[i].entry.item(initialSize: initialSize, arguments: arguments)
                        insertions.append((i, item))
                    }
                    subscriber.putNext(TableUpdateTransition(deleted: [], inserted: insertions, updated: updates, state: .none(nil)))
                    subscriber.putCompletion()
                }
            }
        } else {
            let (deleted,inserted, updated) = proccessEntriesWithoutReverse(from, right: to, { (peerInfoSortableEntry) -> TableRowItem in
                return peerInfoSortableEntry.entry.item(initialSize: initialSize, arguments: arguments)
            })
            
            subscriber.putNext(TableUpdateTransition(deleted: deleted, inserted: inserted, updated: updated, animated: animated, state: animated ? .none(nil) : .saveVisible(.lower, false), grouping: true, animateVisibleOnly: false))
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
    let tableView: TableView
    let navigationBarView = NavigationBarView(frame: .zero)
    let profileIdentity = PeerInfoHeaderIdentityView(frame: .zero)
    private weak var profileIdentityItem: PeerInfoHeadItem<Context>?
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
    let pushBackdrop: PeerInfoBackgroundView = {
        let view = PeerInfoBackgroundView(frame: .zero)
        view.usesProfileGradient = true
        view.isEventLess = true
        view.alphaValue = 0
        return view
    }()
    let profilePatternView = View(frame: .zero)
    private(set) var profileCardAppearance: PeerInfoCardAppearance?
    private(set) var isEditingContact = false
    private var navigationHeaderHeight: CGFloat = 0
    private var navigationOverflow: CGFloat = 0
    private var navigationBackdropOverPhoto = false
    public required init(frame frameRect: NSRect) {
        tableView = .init(frame: frameRect.size.bounds)
        super.init(frame: frameRect)
        profileBackdrop.usesProfileGradient = true
        profileBackdrop.layer?.masksToBounds = true
        profileBackdrop.isEventLess = true
        profileBackdrop.alphaValue = 0
        addSubview(profileBackdrop)
        if let profileClub {
            profileClub.isHidden = true
            profileClub.cloneLayers = [sharedClub]
            profileBackdrop.layer?.addSublayer(profileClub)
        }
        pushBackdrop.layer?.addSublayer(sharedClub)
        profilePatternView.isEventLess = true
        profilePatternView.isHidden = true
        addSubview(profilePatternView)
        addSubview(tableView)
        navBgView.isEventLess = true
        navBgView.alphaValue = 0
        addSubview(navBgView)
        profileIdentity.isHidden = true
        profileIdentity.forwardScroll = { [weak tableView] event in tableView?.scrollWheel(with: event) }
        addSubview(profileIdentity)
        tableView.getBackgroundColor = { .clear }
        tableView.afterSetupItem = { [weak self] row, _ in
            self?.updateProfileCard(row)
        }
        backgroundColor = theme.colors.listBackground
        navigationBarView.isEventLess = true
        addSubview(navigationBarView)
        updateEdgeShadowOpacity(0)
                
    }
    
    
    public override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        
        tableView.enumerateItems(with: { item in
            if let item = item as? PeerInfoHeadItem<Context> {
                item.view?.mouseDown(with: event)
                return false
            }
            return true
        })
        
    }
    public override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        
        tableView.enumerateItems(with: { item in
            if let item = item as? PeerInfoHeadItem<Context> {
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
        profilePatternView.isHidden = !hasColor || editingContact
        if hadColor != hasColor {
            profileBackdrop.alphaValue = hasColor ? 1 : 0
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
        tableView.enumerateVisibleViews { updateProfileCard($0) }
    }

    private func updateProfileCard(_ row: TableRowView) {
        guard let item = row.item as? GeneralRowItem else { return }

        let card: GeneralRowContainerView?
        let appearance: PeerInfoCardAppearance?
        if let details = row as? PeerInfoColoredRow {
            appearance = profileCardAppearance
            details.setProfileAppearance(appearance)
            card = details.profileCardContainer
        } else {
            appearance = isEditingContact && item.customTheme?.cardLayout == PeerInfoCardAppearance.cardLayout ? profileCardAppearance : nil
            card = (row as? GeneralContainableRowView)?.containerView ?? (row as? InputDataRowView)?.containerView
        }

        guard let card else { return }
        guard let appearance else {
            card.setBackgroundGradient(nil)
            return
        }

        let rowY = tableView.rectOf(index: item.index).minY
        let cardY = row.convert(card.bounds, from: card).minY
        let screenY = tableView.frame.minY + rowY + cardY - tableView.liveDocumentOffset.y
        appearance.updateCard(card, screenY: screenY, backdropAt: profileCardBackdrop(at:))
        (row as? TextAndLabelRowView)?.updateProfileMoreBackground { y in
            appearance.fill(over: profileCardBackdrop(at: screenY + y))
        }
    }

    func profileColor(at y: CGFloat) -> NSColor? {
        return profileCardAppearance.map { _ in profileBackdrop.profileGradientColor(at: y) }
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
        updateNavigationBackdrop(transition: transition)
        transition.updateFrame(view: profileBackdrop, frame: layout.background)
        transition.updateFrame(view: profilePatternView, frame: layout.background)
        let previousSize = tableView.frame.size
        let previousScrollOrigin = tableView.clipView.bounds.origin
        transition.updateFrame(view: tableView, frame: layout.content)
        if previousSize.height != tableView.frame.height,
           let media = tableView.lastItem as? PeerMediaBlockRowItem<Context>, media.isMediaVisible {
            tableView.tile()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                tableView.view.noteHeightOfRows(withIndexesChanged: IndexSet(integer: media.index))
            }
            if previousSize.width == tableView.frame.width, tableView.clipView.bounds.origin != previousScrollOrigin {
                var bounds = tableView.clipView.bounds
                bounds.origin = previousScrollOrigin
                tableView.clipView.scroll(to: tableView.clipView.constrainBoundsRect(bounds).origin)
                tableView.reflectScrolledClipView(tableView.clipView)
            }
        }
        updateBotProfileWidgetViewport(height: layout.content.height)
        layoutProfileIdentity()
        if profileCardAppearance != nil {
            updateProfileCards()
        }
    }

    @discardableResult
    func updateProfileIdentity(_ item: PeerInfoHeadItem<Context>?) -> Bool {
        profileIdentityItem = item.flatMap { $0.canPinProfileIdentity ? $0 : nil }
        if profileOwnsNavigationTitle != (profileIdentityItem != nil) {
            updateEmbeddedMediaCenter(animated: false)
        }
        profileIdentity.isHidden = profileIdentityItem == nil || !profileOwnsNavigationTitle
        return layoutProfileIdentity()
    }

    func refreshProfileIdentity(for item: PeerInfoHeadItem<Context>) {
        if profileIdentityItem === item {
            layoutProfileIdentity()
        }
    }

    @discardableResult
    fileprivate func layoutProfileIdentity() -> Bool {
        guard let item = profileIdentityItem, item.table === tableView else {
            profileSubtitleTransition = ProfileSubtitleTransition()
            profileSubtitleLink?.invalidate()
            profileSubtitleLink = nil
            profileIdentity.cancelSubtitleSlide()
            return false
        }
        profileIdentity.update(item, animated: false)
        let stack = item.profileHeaderStack
        let rowTop = tableView.frame.minY + tableView.rectOf(item: item).minY + item.inset.top - tableView.liveDocumentOffset.y
        let navigation = navigationBarView.frame
        let centerX = tableView.frame.midX
        let leading = navigation.minX + (leftBar?.frame.maxX ?? 0)
        let trailing = rightBar.flatMap { $0.frame.width > 0 ? navigation.minX + $0.frame.minX : nil } ?? navigation.maxX
        let availableWidth = max(1, 2 * (min(centerX - leading, trailing - centerX) - 8))
        let pane = profileMediaPane.flatMap { pane in
            profileOwnsNavigationTitle && pane.table === tableView && pane.controller.view.superview === tableView.documentView ? pane : nil
        }
        let subtitle = pane?.controller.profileSubtitle
        let distanceToPin = pane.map { tableView.rectOf(item: $0).minY - tableView.liveDocumentOffset.y - Self.navigationHeight }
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
        let pinned = profileIdentity.place(centerX: centerX, nameCenterY: rowTop + stack.nameCenterY,
                                           statusCenterY: rowTop + stack.statusCenterY, navigation: navigation,
                                           availableWidth: availableWidth, colored: profileCardAppearance != nil,
                                           mediaSubtitle: subtitleFrame.showsPane ? subtitle : nil,
                                           subtitleOpacity: subtitleFrame.opacity, subtitleOffsetY: subtitleFrame.offsetY,
                                           animateSubtitleSlide: animated && !profileSubtitleTransition.isAnimating(at: now),
                                           transition: .immediate)
        return pinned
    }

    private func updateNavigationBackdrop(transition: ContainedViewLayoutTransition = .immediate) {
        guard !navBgView.isHidden else { return }
        let barFrame = CGRect(x: cardInset, y: navigationBarView.frame.minY,
                              width: max(0, bounds.width - cardInset * 2), height: navigationBarView.frame.height)
        guard !barFrame.isEmpty else { return }
        let color = profileColor(at: barFrame.midY) ?? theme.colors.listBackground
        navBgView.updateProfileNavigation(barFrame: barFrame, color: color, overPhoto: navigationBackdropOverPhoto, blurEnabled: System.blurEnabled, transition: transition)
    }

    private(set) var cardInset: CGFloat = 0

    func setCard(inset: CGFloat, cornerRadius: CGFloat, transition: ContainedViewLayoutTransition = .immediate) {
        guard cardInset != inset || tableView.layer?.cornerRadius != cornerRadius else {
            return
        }
        cardInset = inset
        navBgView.isHidden = inset > 0
        if let layer = tableView.layer {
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

    var botProfileWidgetActionBar: BotProfileWidgetActionBar? {
        didSet {
            guard oldValue !== botProfileWidgetActionBar else {
                return
            }
            oldValue?.removeFromSuperview()
            if let bar = botProfileWidgetActionBar {
                tableView.addSubview(bar, positioned: .above, relativeTo: tableView.contentView)
                bar.frame = BotProfileWidgetPolicy.actionBarFrame(in: tableView.frame.size)
            }
        }
    }

    func updateBotProfileWidgetViewport(height: CGFloat) {
        botProfileWidgetActionBar?.frame = BotProfileWidgetPolicy.actionBarFrame(in: tableView.frame.size)
        guard cardInset > 0, height > 0 else {
            return
        }
        tableView.enumerateItems { item in
            if let item = item as? BotProfileWidgetRowItem {
                item.updateViewport(height: height, navigationOverflow: navigationOverflow)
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
        profileIdentity.isHidden = profileIdentityItem == nil || !profileOwnsTitle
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
        let opacity = state == .pageIn ? CGFloat(1) : min(1, expandedPhotoScroll / 24)
        navBgView.change(opacity: opacity, animated: animated && !overPhoto)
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
    
    private let updatedChannelParticipants:MetaDisposable = MetaDisposable()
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

    private let peerInputActivitiesDisposable = MetaDisposable()

    var botProfileWidgetTitle: (title: String, status: String?)?
    weak var botProfileMoreButton: ImageButton?
    var botProfileWidgetTitleBar: BotProfileWidgetTitleBar?
    var botProfileWidgetShowsInfo: Bool?
    var botProfileWidgetChatDisposable: MetaDisposable?
    var botProfileWidgetChatIsEmpty: Bool?
    var botProfileWidgetIsStarting = false
    
    private var argumentsAction: DisposableSet = DisposableSet()
    var disposable:MetaDisposable = MetaDisposable()

    private let mediaController: PeerMediaController<Context>
    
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
        return PeerInfoHeadItem<Context>.nameColor(peer)
    }
    
    public override var extendsBehindNavigationHeaders: Bool { true }
    public override var containerCornerRadius: CGFloat { 0 }
    public override var navigationBackdrop: NSView? { genericView.pushBackdrop }
    public override var prefersImmediateStackReplacement: Bool {
        return (navigationController?.slotLeadingInset ?? 0) > 0
    }

    public override var barHeight: CGFloat {
        return 0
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
        let embeddedProfileCenter: BarView? = mediaController.isProfileBlockVisible && center === mediaController.centerBarView ? _centerBar : nil
        genericView.set(leftBar: _leftBar, centerView: center, rightView: right, controller: self,
                        animated: animation == .crossfade, profileOwnsTitle: center === _centerBar,
                        profileCenterForMedia: embeddedProfileCenter)
    }
    
    public static func push(navigation: NavigationViewController, context: Context, peerId: PeerId, threadInfo: ThreadInfo? = nil, stories: PeerExpiringStoryListContext? = nil, isAd: Bool = false, source: Source = .none, animated: Bool = true, mediaMode: PeerMediaCollectionMode? = nil, shake: Bool = true, starGiftsProfile: ProfileGiftsContext? = nil, albumId: Int32? = nil, initialState: ViewControllerState = .Normal, analyticsContext: AnalyticsContext? = nil) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let lifetime = origin.beginPresentation()
        defer { lifetime.end() }


        guard !context.isFrozen else {
            PeerInfoUIHooks.shared.freezeAlert(context)
            return
        }

        if let controller = navigation.controller as? PeerInfoController, controller.peerId == peerId {
            controller.inheritAnalyticsContext(origin)
            if shake {
                controller.view.shake(beep: true)
            }
            if let mediaMode {
                controller.mediaController.setMode(mediaMode)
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

            if let mainPeer = mainPeer as? TelegramChannel, mainPeer.isMonoForum {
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
                    navigation.push(controller, animated, style: animated ? .push : Optional.none)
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
        self.mediaController.inheritAnalyticsContext(origin)
    }

    private let mediaMode: PeerMediaCollectionMode?
    private let albumId: Int32?
    private let initialState: ViewControllerState
    private var manageFlow: AnalyticsFlow<AnalyticsFlows.PeerInfoManage>?
    private var isAnalyticsVisible = false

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
        
        
        self.mediaController = PeerMediaController(context: context, peerId: linkedBotChannelId ?? peerId, threadInfo: threadInfo, isProfileIntended: true, isBot: peer.isBot, mode: mediaMode, starGiftsProfile: self.starGiftsProfile, analyticsContext: origin)
        super.init(context)
        self.analyticsContext = origin
        
        bar = .init(height: 0, enableBorder: false)
        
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
        updatedChannelParticipants.dispose()
        peerInputActivitiesDisposable.dispose()
        argumentsAction.dispose()
        botProfileWidgetChatDisposable?.dispose()
        window?.removeAllHandlers(for: self)
        profileAvatarMorph?.cancel()
    }
    
    public override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
        updateProfileAppearance()
    }
    
    private var isBirthdayPlayable = true
    private weak var profileMorphChat: ChatController<Context>?
    private var profileMorphPending = true
    private var profileLeavesStack = false
    private var profileAvatarMorph: ProfileAvatarMorph?
    
    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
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
            
            if let item = genericView.tableView.item(stableId: UserInfoEntry<Context>.birthday(sectionId: 0, text: "", false, viewType: .legacy).stableId.hashValue), let birthday, birthday.isToday {
                playBirthdayAnimations(item, birthday: birthday)
            }
            isBirthdayPlayable = false
        }
        
       
        
    }
    
    private func playBirthdayAnimations(_ item: TableRowItem, birthday: TelegramBirthday) {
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
        _userArguments?.setEmojiPermissionRequestsActive(false)
        super.viewWillDisappear(animated)
        window?.removeAllHandlers(for: self)
        profileAvatarMorph?.cancel()
        profileAvatarMorph = nil
        if animated, profileLeavesStack {
            keepRowsWhileSlidingOut()
            morphProfileAvatar(opening: false)
        }
    }

    private func keepRowsWhileSlidingOut() {
        let tables = [genericView.tableView, mediaController.isLoaded() ? mediaController.genericView.mainTable : nil]
        for table in tables.compactMap({ $0 }) {
            table.preserveRowsDuringPresentationTransition(rows: table.visibleRows(), duration: animationStyle.duration * 2)
        }
    }
    
    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isAnalyticsVisible = false
    }
    
    public override func viewWillAppear(_ animated: Bool) {
        _userArguments?.setEmojiPermissionRequestsActive(true)
        super.viewWillAppear(animated)
        PeerInfoNavigationHooks.shared.prefetchQrStudio(context, peer)
        if initialState == .Edit {
            update(with: initialState)
        }
        if profileMorphPending {
            profileMorphPending = false
            if animated, let chat = navigationController?.controller as? ChatController<Context>,
               chat.chatLocation.peerId == peerId, chat.chatLocation.threadId == nil, chat.consumeProfileOpenedFromHeader() {
                profileMorphChat = chat
                morphProfileAvatar(opening: true)
            }
        }
    }

    public override func didRemovedFromStack() {
        super.didRemovedFromStack()
        profileLeavesStack = true
    }

    private var profileMorphAvatar: (view: NSView, cornerRadius: CGFloat)? {
        var avatar: (view: NSView, cornerRadius: CGFloat)?
        genericView.tableView.enumerateItems { item in
            if let header = item as? PeerInfoHeadItem<Context> {
                avatar = header.profileMorphAvatar
                return false
            }
            return true
        }
        return avatar
    }

    private func morphProfileAvatar(opening: Bool) {
        ProfileAvatarMorph.cancelActive()
        guard let chat = profileMorphChat, threadInfo == nil, state == .Normal, !ModalMorphTransition.reduceMotion(),
              let window = opening ? chat.window : self.window, !window.inLiveSwiping,
              abs(genericView.tableView.liveDocumentOffset.y) <= 8, let avatar = profileMorphAvatar,
              let resting = opening ? chat.headerAvatarView : avatar.view, resting.window === window,
              let restingImage = ModalMorphTransition.snapshotImage(resting) else {
            return
        }
        let restingRect = resting.convert(resting.bounds, to: nil)
        DispatchQueue.main.async { [weak self, weak chat] in
            guard let self, let chat, let navigation = chat.navigationController else {
                return
            }
            let destination: ViewController = opening ? self : chat
            guard navigation.controller === destination, let chatAvatar = opening ? resting : chat.headerAvatarView,
                  chatAvatar.window === window, !opening || avatar.view.window === window else {
                return
            }
            let chatEnd = ProfileAvatarMorph.End(view: chatAvatar,
                                                 rect: opening ? restingRect : chatAvatar.convert(chatAvatar.bounds, to: nil),
                                                 image: opening ? restingImage : ModalMorphTransition.snapshotImage(chatAvatar),
                                                 cornerRadius: chatAvatar.frame.height / 2)
            let profileEnd = ProfileAvatarMorph.End(view: avatar.view,
                                                    rect: opening ? avatar.view.convert(avatar.view.bounds, to: nil) : restingRect,
                                                    image: opening ? ModalMorphTransition.snapshotImage(avatar.view) : restingImage,
                                                    cornerRadius: avatar.cornerRadius)
            let morph = ProfileAvatarMorph.start(host: navigation.view, opening: opening, chat: chatEnd, profile: profileEnd,
                                                 isCurrent: { [weak navigation, weak destination] in
                guard let navigation, let destination else {
                    return false
                }
                return navigation.controller === destination
            })
            if opening {
                self.profileAvatarMorph = morph
            }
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
        let table = genericView.tableView
        var header: PeerInfoHeadItem<Context>?
        table.enumerateItems(with: { item in
            if let item = item as? PeerInfoHeadItem<Context> {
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
        let table = view.tableView
        var gradient: [NSColor]?
        var mediaPane: PeerMediaBlockRowItem<Context>?
        var editingContact = false
        table.enumerateItems { item in
            if let header = item as? PeerInfoHeadItem<Context> {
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
        let mediaIsEmbedded = mediaController.isLoaded() && mediaController.genericView.superview === table.documentView
            && mediaController.genericView.mainTable != nil
        view.profileMediaPane = mediaIsEmbedded ? mediaPane : nil

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.setProfileGradient(gradient, editingContact: editingContact)
        mediaController.setProfileAppearance(view.profileCardAppearance)
        updateNavigationGlassTint()
        if mediaIsEmbedded {
            mediaController.setProfileBlockVisible(isPinned)
        }
        CATransaction.commit()
    }

    private func updateNavigationGlassTint() {
        let view = genericView
        var expandedPhoto = false
        view.tableView.enumerateItems { item in
            if let header = item as? PeerInfoHeadItem<Context> {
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
        let mediaButtons = mediaController.isLoaded() ? mediaController.stackedBar.buttons : []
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
        guard mediaController.isLoaded(), mediaController.view.superview === genericView.tableView.documentView else {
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


        _leftBar = super.getLeftBarViewOnce()
        _centerBar = super.getCenterBarViewOnce()
        _rightBar = super.getRightBarViewOnce()

        _centerBar.userInteractionEnabled = false
        _centerBar.isEventLess = true
        _centerBar.containerView.isEventLess = true
        
        genericView.set(leftBar: _leftBar, centerView: _centerBar, rightView: _rightBar , controller: self, animated: false)

        mediaController.embeddedSubtitleChanged = { [weak self] in
            self?.genericView.layoutProfileIdentity()
        }

        super.viewDidLoad()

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
        
        genericView.tableView.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self] _ in
            self?.updateProfileAppearance()
            self?.updateProfileScrollState(animated: true)
        }))
        
        self.genericView.tableView.hasVerticalScroller = false
        self.genericView.tableView.verticalScrollElasticity = .none
        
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
                        
        mediaController.navigationController = self.navigationController
        mediaController._frameRect = NSMakeRect(0, 0, bounds.width, bounds.height)
        mediaController.bar = .init(height: 0)
        
        mediaController.loadViewIfNeeded()
        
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
        
        
        
        let mediaTabsData: Signal<PeerMediaTabsData, NoError> = mediaController.tabsValue
        let mediaReady = mediaController.ready.get() |> take(1)
        
        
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
        
        let transition: Signal<(PeerView, TableUpdateTransition, MessageHistoryThreadData?, EnginePeer?), NoError> = arguments.get() |> mapToSignal { arguments in
            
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
            |> mapToQueue { view, state, appearance, inputActivities, channelMembers, mediaTabsData, _, inviteLinksCount, joinRequestsCount, availableReactions, threadData, threadPeer, stories, personalChannel, revenueState, tonRevenueState, webAppPermissionsState, savedMuicProfileState, globalNotificationSettings -> Signal<(PeerView, TableUpdateTransition, MessageHistoryThreadData?, EnginePeer?), NoError> in
                    
                    
                let contactEditTheme: GeneralRowItem.Theme?
                if (state as? UserInfoState)?.editingState != nil, PeerInfoHeadItem<Context>.usesContactEditor(for: view) {
                    let peer = peerViewMainPeer(view)
                    let edge = PeerInfoHeadItem<Context>.nameColor(peer) == nil ? nil : PeerInfoHeadItem<Context>.profileGradient(for: peer, context: context, dark: theme.colors.isDark).last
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
            self?.set(editable: editable)
            self?.refreshBotProfileWidgetChrome()
            
            self?.genericView.tableView.merge(with:transition)
            if let self, self.botProfileWidgetTitle != nil {
                self.genericView.updateBotProfileWidgetViewport(height: self.genericView.tableView.endFrame.height)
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
                self?.genericView.tableView.enumerateItems(with: { item in
                    if let item = item as? PeerMediaBlockRowItem<Context> {
                        stableId = item.stableId
                        return false
                    } else {
                        return true
                    }
                })
                
                if let stableId {
                    scrollToMedia = true
                    self?.genericView.tableView.scroll(to: .top(id: stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: 0))
                    if let albumId = self?.albumId {
                        switch mediaMode {
                        case .stories:
                            self?.mediaController.selectStoryAlbum(albumId)
                        case .gifts:
                            self?.mediaController.selectGiftsAlbum(albumId)
                        default:
                            break
                        }
                    }
                }
            }

        }))
        
     
        genericView.tableView.setScrollHandler { position in
            if let loadMoreControl = loadMoreControl {
                switch position.direction {
                case .bottom:
                    context.peerChannelMemberCategoriesContextsManager.loadMore(peerId: peerId, control: loadMoreControl)
                default:
                    break
                }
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
                    PeerInfoNavigationHooks.shared.editAccountInfo(arguments.context, { [weak self] controller in
                        self?.navigationController?.push(controller)
                    })
                } else {
                    let updateState = arguments.updateEditable(state == .Edit, peerView: peerView, controller: self)
                    self.genericView.tableView.scroll(to: .up(true))
                    
                    if updateState {
                        self.applyState(state)
                    }
                }
            })
        }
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
        if mediaController.isProfileBlockVisible {
            return mediaController.escapeSelection()
        }
        return .rejected
    }
    
}

