import ChatCore
import Strings
import Cocoa
import FoundationUtils
import HostedRows
import LoomAppKit; import ColorEquality; import Colors
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomUI
import TelegramCore

import SwiftSignalKit
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramLinks
import TelegramMediaImages
import InAppSettings
import ChatHistoryModel
import InlineStickerLayer
import AppAnalytics
struct UserInfoPersonalChannel : Equatable {
    let peer: EnginePeer
    let message: EngineMessage?
    let subscribers: Int32?
    let isLoading: Bool
}


class PeerInfoArguments<Context: AccountContextProtocol> {
    let peerId: PeerId
    let context: Context
    var getController: (() -> PeerInfoSession<Context>?)? = nil
    var openedFromChat = false, sidebar = false
    var pageNotice: ((String, [Value]) -> Void)?
    var notice: (String, [Value]) -> Void {
        { [weak self] kind, values in self?.pageNotice?(kind, values) }
    }
    let pushViewController: (LoomScreenHost) -> Void
    private let avatarExpanded = Atomic<Bool>(value: false)
    var isAvatarExpanded: Bool {
        get { avatarExpanded.with { $0 } }
        set { _ = avatarExpanded.swap(newValue) }
    }
    var avatarExpandedDidChange: (() -> Void)?
    private let editSession = Atomic<PeerInfoEditSession?>(value: nil)
    var loomEditSession: Int { editSession.with { $0?.id ?? 0 } }
    func beginLoomEditSession() { _ = editSession.modify { PeerInfoEditSession(id: ($0?.id ?? 0) + 1) } }
    func loomEditSession(matching id: Int) -> PeerInfoEditSession? { editSession.with { $0?.id == id ? $0 : nil } }
    var ownedLoomEditSession: PeerInfoEditSession? { editSession.with { $0 } }
    var isLoomEditSaving: Bool { ownedLoomEditSession?.hasPendingLoomSubmission == true }
    func acceptsLoomEditInput(session id: Int, savingData: Bool) -> Bool { loomEditSession(matching: id)?.acceptsInput(savingData: savingData) == true }
    func clearSubmittedLoomDraft(session id: Int) { if loomEditSession(matching: id)?.finishSubmission() == true { dismissEdition() } }

    private let expandedTextRows = Atomic<Set<AnyHashable>>(value: [])
    func expandTextRow(_ stableId: AnyHashable) { _ = expandedTextRows.modify { $0.union([stableId]) } }
    func isTextRowExpanded(_ stableId: AnyHashable) -> Bool { expandedTextRows.with { $0.contains(stableId) } }

    var peer: Peer?
    var effectivePeerId: PeerId { (peer as? TelegramSecretChat)?.associatedPeerId ?? peer?.id ?? peerId }

    let pullNavigation: () -> LoomNavigationHost?
    let mediaController: () -> (any PeerMediaProfileBlock)?
    let getStarsContext: (() -> StarsRevenueStatsContext?)?
    let getTonContext: (() -> StarsRevenueStatsContext?)?
    let getStarGiftsContext: (() -> ProfileGiftsContext?)?
    let getSavedMusicContext: (() -> ProfileSavedMusicContext?)?

    let toggleNotificationsDisposable = MetaDisposable()
    private let deleteDisposable = MetaDisposable()
    var manageStep: ((AnalyticsFlows.PeerInfoManage.Step) -> Void)?
    var getAnalyticsContext: () -> AnalyticsContext = { Analytics.shared.unresolvedContext() }

    func captureAnalyticsContext() -> AnalyticsContext { Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: getAnalyticsContext()) }

    func openQrStudio(from control: NSView) {
        PeerInfoAppActions.openQrStudioObserved(context, peerId, { [weak control] in control }, analyticsContext: captureAnalyticsContext())
    }

    private let _statePromise = Promise<PeerInfoState>()
    var statePromise: Signal<PeerInfoState, NoError> { _statePromise.get() }
    private let value: Atomic<PeerInfoState>
    var state: PeerInfoState { value.modify { $0 } }

    func updateInfoState(refreshRows: Bool = true, _ f: (PeerInfoState) -> PeerInfoState) {
        let updated = value.modify(f)
        if refreshRows { _statePromise.set(.single(updated)) }
    }

    func mutateInfoState<State: PeerInfoState>(refreshRows: Bool = true, _ update: (inout State) -> Void) {
        updateInfoState(refreshRows: refreshRows) { state in
            var snapshot = state as! State
            update(&snapshot)
            return snapshot
        }
    }

    func copy(_ string: String) {
        Platform.current.pasteboard.copy(string)
        notice("linkCopied", [])
    }

    func showShareLink(_ link: String) {
        LoomScreens.present("share.modal", context: context, state: ["link": .string(link)])
    }

    @discardableResult
    func pushLoomScreen(_ id: String, state: [String: Value] = [:], native: [String: Any] = [:], onResult: ((Value) -> Void)? = nil) -> LoomScreenHost? {
        guard let navigation = pullNavigation() else { return nil }
        return LoomScreens.open(id, context: context, state: state, native: native, presentation: .push, navigation: navigation, onResult: onResult) as? LoomScreenHost
    }

    func showBoostModal(infoOnly: Bool = false, autotranslationLevel: Int32? = nil) {
        let context = self.context
        let signal: Signal<(Peer, ChannelBoostStatus?, MyBoostStatus?)?, NoError> = context.engine.profileLoadedPeer(peerId) |> mapToSignal { value in
            combineLatest(context.engine.peers.getChannelBoostStatus(peerId: value.id), context.engine.peers.getMyBoostStatus()) |> map { (value, $0, $1) }
        }
        let notice = self.notice
        _ = peerInfoWork(signal, work: PeerInfoWork.current, window: context.window).start(next: { value in
            if let value, let boosts = value.1 {
                let source = autotranslationLevel.map(BoostChannelSource.autotranslation) ?? .basic
                LoomScreens.present("boosts.overview", context: context, native: ["peer": value.0, "boosts": boosts, "myStatus": value.2 as Any, "infoOnly": infoOnly, "source": source])
            } else {
                notice("errorAlert", [])
            }
        })
    }

    func archiveStories() {
        if let controller = PeerInfoUIHooks.shared.makeStandaloneArchivedStoriesController(context, peerId, PeerStoryListContext(account: context.account, peerId: peerId, isArchived: true, folderId: nil)) {
            pushViewController(controller)
        }
    }

    func blocked() { pushLoomScreen("peer.blocklist", native: ["peerId": peerId]) }

    func boosts(_ access: GroupAccess) {
        if access.isCreator || peer?.isAdmin == true {
            pushLoomScreen("channel.booststats", native: ["peerId": peerId, "isGroup": true])
        } else {
            showBoostModal()
        }
    }

    func enableTranslate() {
        let navigation = pullNavigation()
        let previousChat = PeerInfoUIHooks.shared.isChatControllerForPeer(navigation?.previousController, peerId, false) ? navigation?.previousController : nil
        if FeatureHiddenChatsHooks.context(for: context.account).current.opensWithoutHistory(peerId) {
            if let previousChat { PeerInfoUIHooks.shared.triggerChatTranslation(previousChat) }
        } else {
            _ = updateChatTranslationStateInteractively(engine: context.engine, peerId: peerId) {
                var current = $0
                current.isEnabled = true
                return current
            }.startStandalone()
        }
        _ = context.engine.messages.togglePeerMessagesTranslationHidden(peerId: peerId, hidden: false).startStandalone()
        if let navigation, previousChat != nil { navigation.back() } else { peerChat(peerId) }
    }

    func eventLog() {
        let context = self.context
        _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let peer, let navigation = self?.pullNavigation(),
                  let controller = LoomScreens.controller("channel.eventlog", context: context, native: ["peer": peer]) as? LoomScreenHost else { return }
            LoomScreens.open(controller, in: navigation)
        })
    }

    func makeVoiceChat(_ current: CachedChannelData.ActiveCall?, callJoinPeerId: PeerId?) {
        let context = self.context
        let notice = self.notice
        PeerInfoUIHooks.shared.makeVoiceChat(context, peerId, current, callJoinPeerId) { notice("anError", []) }
    }

    func openNameColor(peer: Peer) {
        manageStep?(.openColor)
        pushLoomScreen("settings.selectcolor", native: ["peer": peer])
    }

    func openStats(canSeeTon: Bool, canSeeStars: Bool) {
        pushLoomScreen("stats.sections", native: [
            "peerId": peerId, "isChannel": true, "monetization": canSeeTon, "stars": canSeeStars && !canSeeTon,
            "onlyMonetization": true, "analyticsContext": captureAnalyticsContext(),
        ])
    }

    func openWelcomeMessages() {
        AppActions.perform(.peerInfoMakeWelcomeMessageController, context, peerId).map(pushViewController)
    }

    func setupDiscussion() {
        manageStep?(.openLinkedChat)
        _ = (context.engine.profileLoadedPeer(peerId) |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self else { return }
            AppActions.perform(.peerInfoMakeChannelDiscussionSetupController, self.context, peer).map(self.pushViewController)
        })
    }

    func updateEditable(_ editable: Bool, peerView: PeerView, controller: PeerInfoSession<Context>) -> Bool { true }
    func dismissEdition() {}

    private let editRequest = MetaDisposable()

    func submitEdits<T, E>(_ signal: Signal<T, E>, controller: PeerInfoSession<Context>, progress: Bool = true, failure: (() -> Void)? = nil) {
        let session = ownedLoomEditSession
        let id = session?.id
        if let session {
            session.hasPendingLoomSubmission = true
            controller.releaseLoomEditFocus(for: session)
        }
        let done: () -> Void = { [weak self, weak controller] in
            if controller?.pushedManagement == true { controller?.state = .Normal }
            if let id { self?.clearSubmittedLoomDraft(session: id) }
            else { self?.dismissEdition() }
        }
        let observed = session?.observeCancellation(signal, cancelled: done) ?? (signal |> deliverOnMainQueue)
        let request = progress ? peerInfoWork(observed, work: PeerInfoWork.current, window: context.window) : observed
        editRequest.set(request.start(error: { [weak self] _ in
            if let id, self?.loomEditSession(matching: id)?.hasPendingLoomSubmission != true { return }
            failure?()
        }, completed: done))
    }

    func peerInfo(_ peerId: PeerId) {
        pullNavigation().map { PeerInfoSession<Context>.push(navigation: $0, context: context, peerId: peerId) }
    }

    func peerChat(_ peerId: PeerId, postId: MessageId? = nil) {
        PeerInfoUIHooks.shared.makeChatAdditionController(context, peerId, postId, nil).map(pushViewController)
    }

    func openPeer(_ peerId: PeerId, toChat: Bool, postId: MessageId? = nil) { if toChat { peerChat(peerId, postId: postId) } else { peerInfo(peerId) } }

    func searchChat() {
        if let navigation = pullNavigation(), PeerInfoUIHooks.shared.isChatControllerForPeer(navigation.previousController, peerId, true) {
            let previous = navigation.previousController
            navigation.back()
            PeerInfoUIHooks.shared.openChatSearch(previous)
        } else if let chat = PeerInfoUIHooks.shared.makeChatAdditionController(context, peerId, nil, nil) {
            PeerInfoUIHooks.shared.openChatSearch(chat)
            pushViewController(chat)
        }
    }

    func openStory(_ initialId: StoryInitialIndex?) { PeerInfoUIHooks.shared.showStories(context, initialId, captureAnalyticsContext()) }

    func openFragment(_ subject: PeerInfoFragmentSubject) {
        AppActions.perform(.peerInfoOpenFragment, context, (peerId, subject, { [weak self] in self?.copy($0) }))
    }

    func toggleNotifications(_ currentlyMuted: Bool) {
        toggleNotificationsDisposable.set(context.engine.peers.togglePeerMuted(peerId: effectivePeerId, threadId: nil).start())
        notice("muted", [.bool(!currentlyMuted)])
    }

    func delete() { delete(force: false) }

    func delete(force: Bool) {
        let context = self.context
        let peerId = self.peerId
        let isEditing = (state as? PeerInfoManagedState)?.editingState != nil || force
        let signal = context.engine.profilePeerView(peerId) |> take(1) |> mapToSignal { view -> Signal<Bool, NoError> in
            let mainPeer = peerViewMainPeer(view)
            let isCreatorDelete = isEditing && mainPeer?.groupAccess.isCreator == true
            return PeerInfoUIHooks.shared.removeChatInteractively(context, peerId, mainPeer?.id, isCreatorDelete, isCreatorDelete)
        } |> deliverOnMainQueue
        deleteDisposable.set(signal.start(next: { [weak self] result in
            guard result else { return }
            self?.manageStep?(.delete)
            self?.pullNavigation()?.close()
        }))
    }

    init(context: Context, peerId: PeerId, state: PeerInfoState, pushViewController: @escaping (LoomScreenHost) -> Void, pullNavigation: @escaping () -> LoomNavigationHost?, mediaController: @escaping () -> (any PeerMediaProfileBlock)?, getStarsContext: (() -> StarsRevenueStatsContext?)? = nil, getTonContext: (() -> StarsRevenueStatsContext?)? = nil, getStarGiftsContext: (() -> ProfileGiftsContext?)? = nil, getSavedMusicContext: (() -> ProfileSavedMusicContext?)? = nil) {
        self.value = Atomic(value: state)
        _statePromise.set(.single(state))
        self.context = context
        self.peerId = peerId
        self.pushViewController = pushViewController
        self.pullNavigation = pullNavigation
        self.mediaController = mediaController
        self.getStarsContext = getStarsContext
        self.getTonContext = getTonContext
        self.getStarGiftsContext = getStarGiftsContext
        self.getSavedMusicContext = getSavedMusicContext
    }

    deinit {
        editRequest.dispose()
        toggleNotificationsDisposable.dispose()
        deleteDisposable.dispose()
    }
}

private struct PeerInfoSortableEntry: ValueComparable, ValueEquatable {
    let entry: PeerInfoEntry
    let contactEditTheme: PeerInfoRowTheme?
    let isEditing: Bool

    func item<Context: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<Context>) -> HostedRowItem {
        let item = (entry as? UserInfoEntry<Context>)?.item(initialSize: initialSize, arguments: arguments, contactEditTheme: contactEditTheme)
            ?? entry.item(initialSize: initialSize, arguments: arguments)
        if !(item is PeerInfoProfileHeader<Context>), !(item is PeerMediaBlockRowItem) {
            PeerInfoCardAppearance.applyCardLayout(to: item)
        }
        return item
    }

    var stableId: AnyHashable { entry.stableId }

    func isValueEqual(to rhs: PeerInfoSortableEntry) -> Bool {
        contactEditTheme == rhs.contactEditTheme && isEditing == rhs.isEditing && entry.isEqual(to: rhs.entry)
    }

    func isValueLess(than rhs: PeerInfoSortableEntry) -> Bool {
        entry.isOrderedBefore((rhs.entry as? PeerInfoLoomEditEntry)?.rows.first ?? rhs.entry)
    }
}

struct PeerMediaTabsData: Equatable {
    let collections: [PeerMediaCollectionMode]
    let loaded: Bool
    var counts: [Int32: Int32]? = nil
    var previews: [PeerMediaTabsGift] = []
}

func peerInfoNormalizedMediaTabs(_ tabs: PeerMediaTabsData) -> PeerMediaTabsData {
    guard tabs.loaded else { return PeerMediaTabsData(collections: [], loaded: false) }
    if tabs.counts != nil { return tabs }
    return PeerMediaTabsData(collections: tabs.collections.first.map { [$0] } ?? [], loaded: true)
}

func peerInfoMediaSignals(
    mediaMode: PeerMediaCollectionMode?,
    tabs: Signal<PeerMediaTabsData, NoError>,
    ready: Signal<Bool, NoError>
) -> (tabs: Signal<PeerMediaTabsData, NoError>, ready: Signal<Bool, NoError>) {
    let mediaReady = ready |> filter { $0 } |> take(1)
    let mountedTabs = combineLatest(tabs, mediaReady) |> map { tabs, _ in peerInfoNormalizedMediaTabs(tabs) } |> distinctUntilChanged
    if mediaMode != nil { return (tabs: mountedTabs, ready: mediaReady) }
    let deferredTabs = (Signal<PeerMediaTabsData, NoError>.single(PeerMediaTabsData(collections: [], loaded: false)) |> then(mountedTabs)) |> distinctUntilChanged
    return (tabs: deferredTabs, ready: .single(true))
}

fileprivate func prepareEntries<Context: AccountContextProtocol>(from: [AppearanceWrapperEntry<PeerInfoSortableEntry>]?, to: [AppearanceWrapperEntry<PeerInfoSortableEntry>], initialSize: NSSize, arguments: PeerInfoArguments<Context>, animated: Bool) -> Signal<PeerInfoTransition, NoError> {
    Signal { subscriber in
        var cancelled = false
        if Thread.isMainThread {
            var height: CGFloat = 0
            var firstInsertion: [(Int, HostedRowItem)] = []
            for (i, entry) in to.enumerated() {
                let item = entry.entry.item(initialSize: initialSize, arguments: arguments)
                height += item.height
                firstInsertion.append((i, item))
                if initialSize.height < height { break }
            }
            subscriber.putNext(PeerInfoTransition(deleted: [], inserted: firstInsertion, updated: []))
            prepareQueue.async {
                guard !cancelled else { return }
                let insertions = (firstInsertion.count ..< to.count).map { ($0, to[$0].entry.item(initialSize: initialSize, arguments: arguments)) }
                subscriber.putNext(PeerInfoTransition(deleted: [], inserted: insertions, updated: []))
                subscriber.putCompletion()
            }
        } else {
            let (deleted, inserted, updated) = entryChanges(from, right: to, id: \.entry.stableId) {
                $0.entry.item(initialSize: initialSize, arguments: arguments)
            }
            subscriber.putNext(PeerInfoTransition(deleted: deleted, inserted: inserted, updated: updated, animated: animated))
            subscriber.putCompletion()
        }
        return ActionDisposable { cancelled = true }
    }
}

final class PeerInfoView<Context: AccountContextProtocol> {
    weak var page: LoomScreenController?
    private let initialFrame: NSRect
    private var frame: NSRect { page?.bounds ?? initialFrame }
    private var bounds: NSRect { frame.size.bounds }
    var window: Window? { page?.window }
    private var barSlots = NavigationBarSlots()

    static var navigationHeight: CGFloat { ContainerLayout.metric("bar") }
    static var profileSectionSpacing: CGFloat { LoomSkinHost.token("profileFieldLayout", screen: "peerinfo.root") == 1 ? 9 : 16 }
    let list: PeerInfoLoomPage
    private(set) lazy var navigationBar = NavigationBarStyle.make { [weak self] in self?.barSlots }
    private weak var profileIdentityItem: PeerInfoProfileHeader<Context>?
    weak var profileMediaPane: PeerMediaBlockRowItem?
    private var profileOwnsNavigationTitle = true
    var onProfileIdentityChange: (() -> Void)?
    let profileBackdrop: PeerInfoBackdrop
    private var profileClub: ProfileGiftDropLayer?
    private var sharedClub: SimpleLayer?
    private var hasProfileLighting = false
    let pushBackdrop: PeerInfoBackdrop
    let profilePatternLayer = SimpleLayer()
    private(set) var profileCardAppearance: PeerInfoCardAppearance?
    var bodyCardAppearance: PeerInfoCardAppearance? { PeerInfoCardAppearance.colorsBody ? profileCardAppearance : nil }
    private(set) var isEditingContact = false
    private var navigationHeaderHeight: CGFloat = 0
    private var navigationOverflow: CGFloat = 0
    init(frame frameRect: NSRect, environment: LoomUIEnvironment? = nil) {
        initialFrame = frameRect
        profileBackdrop = PeerInfoBackdrop(frame: frameRect.size.bounds, environment: environment)
        pushBackdrop = PeerInfoBackdrop(frame: .zero, environment: environment)
        list = PeerInfoLoomPage(frame: frameRect.size.bounds)
        list.profileOwner = self
        profileBackdrop.screen?.view.layer?.masksToBounds = true
        pushBackdrop.screen?.view.alphaValue = 0
        profilePatternLayer.isHidden = true
        list.installCover(pattern: profilePatternLayer)
        navigationBar.runtime.set("surface", .bool(false))
    }

    func attach(to page: LoomScreenController) {
        self.page = page
        page.loomView?.onWindowChange = { [weak self] _ in
            guard let self else { return }
            self.updateLayout(size: self.bounds.size)
        }
        page.set("barKey", .string("profile:bar"))
        updateLayout(size: bounds.size)
    }

    func slot(_ key: String) -> LoomNativeControl? {
        switch key {
        case "profile:backdrop": return profileBackdrop.screen.map { LoomDocumentModalView.HostedControl(view: $0.view) }
        case "profile:list": return list.screen.map { LoomDocumentModalView.HostedControl(view: $0.view) }
        default: return LoomDocumentModalView.HostedControl(view: navigationBar)
        }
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
            }
            if gradientChanged || !hadColor {
                profileCardAppearance = PeerInfoCardAppearance(edge: edge)
            }
        } else {
            profileCardAppearance = nil
        }
        let hasColor = profileCardAppearance != nil
        guard let runtime = profileBackdrop.screen?.view.runtime, runtime.handle("cover", [.bool(hasColor), .bool(editingContact)]),
              case let .record(decor)? = runtime.value(of: "decor") else { return }
        page?.set("backdrop", .bool(hasColor))
        profilePatternLayer.isHidden = decor["pattern"]?.isTruthy != true
        updateProfileCover()
        if hadColor != hasColor { pushBackdrop.screen?.view.alphaValue = decor.dimension("opacity") }
        if profilePatternLayer.isHidden { setProfileMusicLighting(night: 0, avatar: .zero, pulse: .silence, lights: []) }
        if gradientChanged || hadColor != hasColor {
            updateNavigationBackdrop()
            layoutProfileIdentity()
        }
        if hadColor || hasColor || wasEditingContact != editingContact { updateProfileCards() }
    }

    private func ensureProfileClub() -> (ProfileGiftDropLayer, SimpleLayer)? {
        if let profileClub, let sharedClub { return (profileClub, sharedClub) }
        guard ProfileGiftDropLayer.supportsClubLighting else { return nil }
        let club = ProfileGiftDropLayer(pass: .club)
        let mirror = SimpleLayer()
        club.isHidden = true
        club.cloneLayers = [mirror]
        profileBackdrop.screen?.view.layer?.addSublayer(club)
        pushBackdrop.screen?.view.layer?.addSublayer(mirror)
        profileClub = club
        sharedClub = mirror
        return (club, mirror)
    }

    func setProfileMusicLighting(night: CGFloat, avatar: CGRect, pulse: ProfileOrbitPulse, lights: [Float]) {
        let available = night > 0 && !profilePatternLayer.isHidden && ProfileGiftDropLayer.supportsClubLighting
        guard let local = profileBackdrop.screen?.view, local.runtime.handle("music", [.double(night), .bool(available)]),
              case let .record(light)? = local.runtime.value(of: "light") else { return }
        hasProfileLighting = light["active"]?.isTruthy == true
        if hasProfileLighting, let (profileClub, sharedClub) = ensureProfileClub(), let shared = pushBackdrop.screen?.view {
            let color = profileBackdrop.profileGradientColor(at: avatar.midY, sample: "sampleLight")
            profileClub.updateClub(in: local, extendingTo: shared, mirror: sharedClub, avatar: avatar, night: light.dimension("amount"), pulse: pulse,
                                   fallback: color, lights: lights)
        } else {
            profileClub?.hideClub()
        }
        if light["updateCover"]?.isTruthy == true { updateProfileCover() }
        if light["updateCards"]?.isTruthy == true { updateProfileCards() }
    }

    private func updateProfileCards() {
        let fill: (CGFloat) -> CGColor = { [weak self] y in
            (self?.profileBackdrop.profileGradientColor(at: y, sample: "sampleCard") ?? .clear).cgColor
        }
        list.peerInfoUpdateEditCards(appearance: isEditingContact ? bodyCardAppearance : nil, fill: fill)
        list.peerInfoUpdateCards(appearance: bodyCardAppearance, color: fill)
    }

    func profileColor(at y: CGFloat) -> NSColor? { profileCardAppearance.map { _ in profileBackdrop.profileGradientColor(at: y) } }

    private func updateProfileCover() {
        list.setProfileCover(stops: profileCardAppearance.map { _ in profileBackdrop.hexStops }, outerSize: bounds.size,
                             pattern: !profilePatternLayer.isHidden, nativeLighting: hasProfileLighting)
    }

    func updateLayout(size: NSSize) {
        guard let page else { return }
        let reserved = PeerInfoUIHooks.shared.detachedWindowReservedWidth(window) - 12
        page.handle("layout", [cardInset, navigationHeaderHeight, navigationOverflow, reserved, Self.navigationHeight].map { .double(Double($0)) })
        guard case let .record(geometry)? = page.loomView?.runtime.value(of: "geometry") else { return }
        func number(_ key: String) -> CGFloat { CGFloat(geometry[key]?.asDouble ?? 0) }
        let navigationFrame = NSMakeRect(number("x"), number("y"), number("w"), number("h"))
        navigationBar.frame = navigationFrame
        for key in ["w", "barW"] { navigationBar.runtime.set(key, .double(navigationFrame.width)) }
        for key in ["h", "barH"] { navigationBar.runtime.set(key, .double(navigationFrame.height)) }
        profilePatternLayer.frame = size.bounds
        updateProfileCover()
        updateNavigationBackdrop()
        updateBotProfileWidgetViewport(height: number("contentH"))
        layoutProfileIdentity()
        if bodyCardAppearance != nil { updateProfileCards() }
    }

    @discardableResult
    func updateProfileIdentity(_ item: PeerInfoProfileHeader<Context>?) -> Bool {
        profileIdentityItem = item.flatMap { $0.canPinProfileIdentity ? $0 : nil }
        onProfileIdentityChange?()
        return layoutProfileIdentity()
    }

    func refreshProfileIdentity(for item: PeerInfoProfileHeader<Context>) { if profileIdentityItem === item { layoutProfileIdentity() } }

    @discardableResult
    fileprivate func layoutProfileIdentity() -> Bool {
        guard let item = profileIdentityItem, item.scrollHost === list else {
            _ = page?.loomView?.runtime.handle("clearIdentity", [])
            list.clearPinnedHeaderIdentity()
            return false
        }
        let listFrame = list.frame
        let rowTop = list.rectOf(item: item).minY + item.inset.top - list.liveDocumentOffset.y
        let navigation = navigationBar.frame
        let pane = profileMediaPane.flatMap {
            profileOwnsNavigationTitle && $0.scrollHost === list && list.peerInfoHostsMediaPane($0.controller.profileBlockScreen.view) ? $0 : nil
        }
        let paneTop = pane.map { list.rectOf(item: $0).minY - list.liveDocumentOffset.y }
        let animated = window != nil && !Platform.current.accessibility.reduceMotion
        guard let runtime = page?.loomView?.runtime, runtime.handle("placeIdentity", [
            .double(listFrame.midX), .double(navigation.minX), navigationBar.frame(ofElement: "navigation.back").map { .double($0.maxX) } ?? .null,
            .double(navigationBar.actionsLeadingEdge ?? navigation.width), paneTop.map { .double($0) } ?? .null, .bool(animated)
        ]), case let .record(identity)? = runtime.value(of: "identity") else { return false }
        return list.placePinnedHeaderIdentity(
            item, top: rowTop,
            navigation: navigation.offsetBy(dx: -listFrame.minX, dy: -listFrame.minY),
            availableWidth: identity.dimension("available"), colored: profileCardAppearance != nil, visible: profileOwnsNavigationTitle,
            mediaSubtitle: identity["media"]?.isTruthy == true ? pane?.controller.profileSubtitle : nil,
            fadeSubtitle: identity["fade"]?.isTruthy == true, animateSubtitle: animated
        )
    }

    private func updateNavigationBackdrop() {
        guard let runtime = page?.loomView?.runtime, case let .record(geometry)? = runtime.value(of: "geometry"), let cover = geometry["cover"] else { return }
        guard cover.isTruthy, runtime.handle("navigationEffect", [cover, .bool(System.blurEnabled)]),
              case let .record(edge)? = runtime.value(of: "edge") else { return list.setNavigationCover(cover) }
        let background = Value.string(PeerInfoLoomRowsItem.hex(profileColor(at: geometry.dimension("sampleY")) ?? theme.colors.listBackground))
        list.setNavigationCover(cover, edge: edge, background: background)
    }

    private(set) var cardInset: CGFloat = 0

    func setCard(inset: CGFloat, cornerRadius: CGFloat, transition: ContainedViewLayoutTransition = .immediate) {
        guard cardInset != inset || list.layer?.cornerRadius != cornerRadius else { return }
        cardInset = inset
        if let layer = list.layer {
            let previous = layer.cornerRadius
            layer.cornerRadius = cornerRadius
            if #available(macOS 10.15, *) { layer.cornerCurve = .continuous }
            if case let .animated(duration, _) = transition, previous != cornerRadius,
               let listView = list.screen?.view, let motion = list.screen?.loomView, motion.handle("cardCorner", [.double(Double(previous)), .double(Double(cornerRadius)), .double(duration)]) {
                motion.mirrorKeyframes(of: "page.card-corner", onto: listView)
            }
        }
        updateLayout(size: frame.size)
    }

    func updateBotProfileWidgetViewport(height: CGFloat) {
        guard cardInset > 0, height > 0 else { return }
        list.enumerateItems { item in
            if let item = item as? PeerInfoBotProfileWidgetRow {
                item.updateViewport(height: height)
                return false
            }
            return true
        }
    }

    func updateNavigationOverflow(_ overflow: CGFloat, headerHeight: CGFloat) {
        guard navigationOverflow != overflow || navigationHeaderHeight != headerHeight else { return }
        navigationHeaderHeight = headerHeight
        navigationOverflow = overflow
        updateLayout(size: frame.size)
    }

    var hasProfileIdentity: Bool { profileIdentityItem != nil }

    func setNavigationBar(_ bar: Value, slots: NavigationBarSlots, profileOwnsTitle: Bool) {
        if profileOwnsNavigationTitle != profileOwnsTitle {
            profileOwnsNavigationTitle = profileOwnsTitle
            list.setPinnedHeaderIdentityVisible(profileIdentityItem != nil && profileOwnsTitle)
        }
        let previous = barSlots
        barSlots = slots
        navigationBar.setNavigationBar(bar, slots: slots, previous: previous)
        layoutProfileIdentity()
    }

    fileprivate func updateScrollState(_ state: PeerInfoSession<Context>.ScrollState, expandedPhotoScroll: CGFloat = 0, animated: Bool) {
        let alpha: Value = profileIdentityItem == nil ? .null : .double(list.navigationBackdropAlpha)
        guard let runtime = page?.loomView?.runtime, runtime.handle("scrollBackdrop", [
            alpha, .bool(state == .pageIn), .double(expandedPhotoScroll), .bool(animated)
        ]), case let .record(shade)? = runtime.value(of: "shade") else { return }
        if shade["refresh"]?.isTruthy == true { updateNavigationBackdrop() }
        list.setNavigationShade(.record(shade))
    }
}

public final class PeerInfoSession<Context: AccountContextProtocol>: NSObject {
    let context: Context
    public private(set) weak var page: LoomScreenController?
    let surface: PeerInfoView<Context>
    private var window: Window? { page?.window }
    private var bounds: NSRect { page?.bounds ?? .zero }
    var navigationController: LoomNavigationHost? { sidebarClose == nil ? page?.navigationController : page?.navigationController?.navigationController }
    private var analyticsContext: AnalyticsContext?
    let sidebarClose: (() -> Void)?
    private var attached = false, editable = false
    func isLoaded() -> Bool { page?.isLoaded() == true }

    public static func binding(_ controller: LoomScreenHost?) -> PeerInfoSession<Context>? {
        (controller as? LoomScreenController)?.hostObject("peerinfo.root")
    }

    public func makePage() -> LoomScreenHost {
        if let page { return page }
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else {
            NSLog("PeerInfoSession: missing Loom environment for peer.info.page")
            return LoomScreenHost()
        }
        surface.list.attach(environment: environment, account: context)
        PeerInfoNavigationFade.install(in: surface.list.screen?.loomView, context: environment.context)
        guard let page = LoomScreens.make(.bundled(id: "peerinfo.root", bundle: .module), environment: environment, account: context, state: ["pushedManagement": .bool(pushedManagement)],
                                         media: { [weak self] element, _ in self?.surface.slot(element.style.image) }) as? LoomScreenController else { return LoomScreenHost() }
        self.page = page
        page.sizingSection = surface.list.screen
        _ = page.hostObject("peerinfo.root") { self }
        page.isEmbeddedPage = true
        page.analyticsContext = analyticsContext
        page.analyticsScreen = threadInfo != nil ? .peerInfoTopic : (initialState == .Edit ? .peerInfoManage : .peerInfo)
        page.analyticsPeer = AnalyticsValues.PeerType(peer: peer, accountPeerId: context.peerId)
        page.hostedAgentPeerID = peerId.toInt64()
        page.hostedNavigationBackdrop = surface.pushBackdrop.screen.map { LoomDocumentModalView.HostedControl(view: $0.view) }
        page.hostedTransitionLock = { [weak list = surface.list] in list?.isDynamicContentLocked = $0 }
        page.hostedNavigation = { [weak self] _ in self?.mediaController?.navigationController = self?.navigationController }
        page.hostedHeaderOverflow = { [weak self] overflow, _ in
            guard let self else { return }
            let header = self.navigationController?.barInset ?? overflow
            self.surface.updateNavigationOverflow(overflow - header, headerHeight: header)
        }
        page.hostedReturn = { [weak self] in self?.returnKeyAction() ?? .rejected }
        page.hostedEscape = { [weak self] in self?.escapeKeyAction() ?? .rejected }
        page.onEvent = { [weak self, weak page] event, args in
            guard let self, let page else { return }
            switch event {
            case "attach":
                guard !self.attached else { return }
                self.attached = true
                page.set("sidePanel", .bool(self.sidebarClose != nil))
                self.surface.attach(to: page)
                self.attach()
            case "resize":
                guard self.attached else { return }
                self.surface.updateLayout(size: page.bounds.size)
                self.updateProfileAppearance()
            case "closeSidebar": self.sidebarClose?()
            case "prepare": self.viewWillAppear()
            case "activate": self.viewDidAppear()
            case "hide": self.viewWillDisappear()
            case "suspend": self.isAnalyticsVisible = false
            case "accept": self.update(with: .Normal)
            case "cancel": _ = self.escapeKeyAction()
            case "edit": self.update(with: args.first?.isTruthy == true ? .Edit : .Normal)
            case "more":
                guard let event = Platform.current.input.nativeEvent else { return }
                _ = self.showBotProfileWidgetMenu(event)
            default: break
            }
        }
        return page
    }

    public enum Source {
        case none
        case reaction(MessageId)
    }
    
    public let peerId:PeerId
    public let peer: Peer

    private let arguments:Promise<PeerInfoArguments<Context>> = Promise()
    
    let peerView:Atomic<PeerView?> = Atomic(value: nil)
    private var _groupArguments:GroupInfoArguments<Context>!
    var _userArguments:UserInfoArguments<Context>!
    private var _channelArguments:ChannelInfoArguments<Context>!
    private var _topicArguments:TopicInfoArguments<Context>!

    var botProfileWidgetTitle: (title: String, status: String?)?
    var botProfileWidgetTitleBar: BotProfileWidgetTitleBar?
    var botProfileWidgetShowsInfo: Bool?
    
    private var argumentsAction: DisposableSet = DisposableSet()
    var disposable:MetaDisposable = MetaDisposable()

    private var mediaController: PeerMediaLoomProfileBlock<Context>?
    private let mediaPeerId: PeerId
    private var didCreateMediaController = false, didStartMediaLoad = false, didScheduleMediaLoad = false
    private var isProfileActive = false
    private let mediaTabsPromise = Promise<PeerMediaTabsData>()
    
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
        if shown { surface.updateProfileIdentity(nil) }
        updateScrollState(shown ? .pageIn : .pageUp, animated: false)
        surface.updateScrollState(shown || !colorfulProfile ? .pageIn : scrollState, animated: false)
    }

    private func updateScrollState(_ state: ScrollState, expandedPhotoScroll: CGFloat = 0, animated: Bool) {
        if state != self.scrollState {
            self.scrollState = state
            requestUpdateBars()
        }
        surface.updateScrollState(state, expandedPhotoScroll: expandedPhotoScroll, animated: animated)
    }

    private func requestUpdateBars() {
        requestUpdateCenterBar()
        syncProfileNavigationBar()
    }

    func requestUpdateCenterBar() {
        page?.barTitle = botProfileWidgetTitle?.title ?? ""
        page?.barStatus = botProfileWidgetTitle?.status
    }

    var colorfulProfile: Bool { PeerInfoProfileHeader<Context>.colorful(peer) }

    func set(editable: Bool) {
        guard self.editable != editable else { return }
        self.editable = editable
        syncProfileNavigationBar()
    }

    private weak var navigationBarSource: LoomScreenHost?
    private var botProfileWidgetCenterShown = false
    private var navigationSample: NSColor?
    private var navigationPhoto = false

    func showNavigationBar(of source: LoomScreenHost?) {
        if navigationBarSource !== source {
            navigationBarSource?.onNavigationBarContentChange = nil
            navigationBarSource = source
            source?.onNavigationBarContentChange = { [weak self] in self?.syncProfileNavigationBar() }
        }
        syncProfileNavigationBar()
    }

    var botProfileHasWidget = false {
        didSet { if botProfileHasWidget != oldValue { syncProfileNavigationBar() } }
    }

    func syncProfileNavigationBar() {
        guard let page, isLoaded(), let runtime = page.loomView?.runtime else { return }
        let source = navigationBarSource
        let child = source.map { controller in
            Value.record([
                "title": .string(controller.barTitle ?? ""), "status": .string(controller.barStatus ?? ""),
                "hidden": .bool(false), "slot": .bool(controller.barSlots.center != nil),
                "actions": controller.navigationBarActions.map { .list($0) } ?? .null
            ])
        }
        let pill = botProfileWidgetCenterShown ? botProfileWidgetTitleBar?.slot : nil
        let compact = LoomSkinHost.token("profileMediaList", screen: "peerinfo.root") == 1
        let chat = threadInfo == nil && ((peer as? TelegramChannel)?.isMonoForum == false || peer is TelegramGroup)
        let headerActions = compact && chat && state != .Edit && sidebarClose == nil
        guard runtime.handle("controls", [.bool(state == .Edit), .bool(editable && !headerActions), .bool(botProfileHasWidget), compact && chat ? .string(peer.isChannel ? "channel" : "group") : .null]),
              runtime.handle("navigationBar", [
                .string(page.navigationBackKind), .string(page.navigationBackLabel), .string(page.barTitle ?? ""), .string(page.barStatus ?? ""),
                child ?? .null, .bool(pill != nil), .bool(mediaController?.isProfileBlockVisible == true), .bool(surface.hasProfileIdentity)
              ]), case let .record(navigation)? = runtime.value(of: "navigation"), let bar = navigation["bar"] else { return }
        var slots = NavigationBarSlots()
        slots.trailing = source?.barSlots.trailing
        switch navigation["center"]?.asString {
        case "widget": slots.center = pill
        case "child": slots.center = source?.barSlots.center
        default: break
        }
        surface.setNavigationBar(bar, slots: slots, profileOwnsTitle: navigation["owns"]?.isTruthy == true)
    }

    public static func push(navigation: LoomNavigationHost, context: Context, peerId: PeerId, threadInfo: ThreadInfo? = nil, stories: PeerExpiringStoryListContext? = nil, source: Source = .none, animated: Bool = true, mediaMode: PeerMediaCollectionMode? = nil, shake: Bool = true, starGiftsProfile: ProfileGiftsContext? = nil, albumId: Int32? = nil, initialState: ViewControllerState = .Normal, analyticsContext: AnalyticsContext? = nil) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let lifetime = origin.beginPresentation()
        defer { lifetime.end() }

        guard !context.isFrozen else { AppActions.perform(.chatInterfaceFreezeAlert, context); return }
        let directory = LoomSkinHost.token("profileMediaList", screen: "peerinfo.root") == 1
        func profileThread(for peer: Peer) -> ThreadInfo? {
            !directory || (peer.isForumOrMonoForum && threadInfo?.message.peerId == peer.id) ? threadInfo : nil
        }
        if let controller = binding(navigation.controller), controller.peerId == peerId,
           !directory || controller.threadInfo?.message.threadId == profileThread(for: controller.peer)?.message.threadId {
            controller.inheritAnalyticsContext(origin)
            if shake { navigation.controller.view.shake(beep: true) }
            if let mediaMode {
                controller.ensureMediaController()?.library.setMode(mediaMode)
                controller.startMediaControllerLoadIfNeeded()
            }
            if initialState == .Edit { controller.state = .Edit }
            return
        }
        _ = origin.preservingPresentation(context.engine.profilePeerView(peerId) |> take(1) |> deliverOnMainQueue).start(next: { view in
            guard let mainPeer = peerViewMainPeer(view) else { return }
            let peer: Peer
            if let channel = mainPeer as? TelegramChannel, channel.isMonoForum, !channel.groupAccess.canManageDirect {
                guard let broadcast = peerViewMonoforumMainPeer(view) else { return }
                peer = broadcast
            } else { peer = (view.peers[view.peerId] as? TelegramSecretChat) ?? mainPeer }
            guard peer.restrictionText(context.contentSettings) == nil else { return }
            let resolvedOrigin = origin.restricting(peerId: peer.id)
            let lifetime = resolvedOrigin.beginPresentation()
            defer { lifetime.end() }
            let controller = PeerInfoSession(context: context, peer: peer, threadInfo: profileThread(for: peer), stories: stories, source: source, mediaMode: mediaMode, starGiftsProfile: starGiftsProfile, albumId: albumId, initialState: initialState, analyticsContext: resolvedOrigin)
            controller.inheritAnalyticsContext(resolvedOrigin)
            let page = controller.makePage()
            if navigation === context.bindings.rootNavigation(), initialState == .Normal,
               LoomSkinHost.present("peerinfo.root", controller: page, in: context.window) { return }
            LoomScreens.open(page, in: navigation, animated: animated, style: animated ? .push : Optional.none)
        })
    }

    private func inheritAnalyticsContext(_ inherited: AnalyticsContext) {
        let source = analyticsContext.flatMap { $0.isExcluded || !inherited.isExcluded ? $0 : nil } ?? inherited
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: source)
        if origin.isExcluded { analyticsContext?.scope?.exclude() }
        analyticsContext = origin
        page?.analyticsContext = origin
        mediaController?.library.inheritAnalyticsContext(origin)
    }

    private let mediaMode: PeerMediaCollectionMode?
    private let albumId: Int32?
    private let initialState: ViewControllerState
    fileprivate var pushedManagement = false
    private var manageFlow: AnalyticsFlow<AnalyticsFlows.PeerInfoManage>?
    private var isAnalyticsVisible = false, canEditProfile = false
    private var loomEditFocusToRestore: (session: Int, field: PeerInfoEditFieldId, origin: PeerInfoEditFocusOrigin)?

    public var state: ViewControllerState = .Normal {
        didSet {
            guard state != oldValue else { return }
            if pushedManagement && state == .Normal && navigationController?.controller === page { navigationController?.back(checkHandler: false); return }
            updateAnalyticsState(from: oldValue)
            requestUpdateBars()
        }
    }

    private func updateAnalyticsState(from oldValue: ViewControllerState) {
        guard threadInfo == nil else { return }
        if state == .Edit {
            page?.analyticsScreen = .peerInfoManage
            if peer.isGroup || peer.isSupergroup || peer.isChannel { manageFlow = AnalyticsFlow(engine: context.engine) }
        } else {
            page?.analyticsScreen = .peerInfo
            if oldValue == .Edit {
                manageFlow?.finish(.success)
                manageFlow = nil
            }
        }
        if isAnalyticsVisible, let page, let screen = page.analyticsScreen {
            Analytics.shared.screens.show(ObjectIdentifier(page), screen: screen, peerType: page.analyticsPeer)
        }
    }

    public init(context: Context, peer: Peer, threadInfo: ThreadInfo? = nil, stories: PeerExpiringStoryListContext? = nil, source: Source = .none, mediaMode: PeerMediaCollectionMode? = nil, starGiftsProfile: ProfileGiftsContext? = nil, albumId: Int32? = nil, linkedBotChannelId: PeerId? = nil, initialState: ViewControllerState = .Normal, analyticsContext: AnalyticsContext? = nil, sidebarClose: (() -> Void)? = nil) {
        self.sidebarClose = sidebarClose
        let peerId = peer.id
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext()).restricting(peerId: linkedBotChannelId ?? peerId)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        self.peerId = peerId
        self.albumId = albumId
        self.peer = peer
        self.source = source
        self.threadInfo = threadInfo
        self.mediaMode = mediaMode
        self.initialState = initialState
        self.starGiftsProfile = starGiftsProfile ?? ProfileGiftsContext(account: context.account, peerId: peerId)
        self.stories = (peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudChannel) ? (stories ?? .init(account: context.account, peerId: peerId)) : nil

        let revenue = peerInfoRevenueAccess(peer)
        self.revenueContext = revenue.stars ? StarsRevenueStatsContext(account: context.account, peerId: peerId, ton: false) : nil
        self.tonRevenueContext = revenue.ton ? StarsRevenueStatsContext(account: context.account, peerId: peerId, ton: true) : nil
        self.savedMuicProfile = (peer.isUser && !peer.isBot) ? .init(account: context.account, peerId: peerId) : nil
        self.mediaPeerId = linkedBotChannelId ?? peerId
        self.context = context
        surface = PeerInfoView(frame: .zero, environment: (context as? LoomUIContextProviding)?.loomUI)
        super.init()
        self.analyticsContext = origin
        if (peer.isGroup || peer.isSupergroup), threadInfo == nil, mediaMode == nil, LoomSkinHost.token("profileMediaList", screen: "peerinfo.root") == 1 {
            let list = ProfileMemberList(context: context, peerId: peerId, origin: origin, editing: .single(false), colors: .single(nil))
            if let registration = PeerInfoUIHooks.shared.members?(context, list) {
                list.close = registration.close
                surface.list.sidebarMembers = (registration.key, { list.images = $0 }, list.present)
            }
        }
        if mediaMode != nil { _ = ensureMediaController() }
        let pushViewController: (LoomScreenHost) -> Void = { [weak self] page in
            if let navigation = self?.navigationController { LoomScreens.open(page, in: navigation) }
        }
        let pullNavigation: () -> LoomNavigationHost? = { [weak self] in self?.navigationController }
        let getMedia: () -> (any PeerMediaProfileBlock)? = { [weak self] in self?.mediaController }
        let getGifts: () -> ProfileGiftsContext? = { [weak self] in self?.starGiftsProfile }
        _groupArguments = GroupInfoArguments(context: context, peerId: peerId, state: PeerInfoManagedState(),
                                             pushViewController: pushViewController, pullNavigation: pullNavigation, mediaController: getMedia)
        _userArguments = UserInfoArguments(context: context, peerId: peerId, state: UserInfoState(),
                                           pushViewController: pushViewController, pullNavigation: pullNavigation, mediaController: getMedia,
                                           getStarsContext: { [weak self] in self?.revenueContext },
                                           getTonContext: { [weak self] in self?.tonRevenueContext }, getStarGiftsContext: getGifts,
                                           getSavedMusicContext: { [weak self] in self?.savedMuicProfile })
        _channelArguments = ChannelInfoArguments(context: context, peerId: peerId, state: PeerInfoManagedState(),
                                                 pushViewController: pushViewController, pullNavigation: pullNavigation,
                                                 mediaController: getMedia, getStarGiftsContext: getGifts)
        let manageStep: (AnalyticsFlows.PeerInfoManage.Step) -> Void = { [weak self] in self?.manageFlow?.step($0) }
        _groupArguments.manageStep = manageStep
        _channelArguments.manageStep = manageStep
        let getAnalyticsContext: () -> AnalyticsContext = { [weak self] in self?.analyticsContext ?? Analytics.shared.unresolvedContext() }
        let pageNotice: (String, [Value]) -> Void = { [weak self] kind, values in
            guard let self, self.isLoaded() else { return }
            _ = self.surface.list.screen?.handle("notice", [.string(kind), .list(values)])
        }
        for arguments: PeerInfoArguments<Context> in [_groupArguments, _channelArguments, _userArguments] {
            arguments.getController = { [weak self] in self }
            arguments.sidebar = sidebarClose != nil
            arguments.getAnalyticsContext = getAnalyticsContext
            arguments.pageNotice = pageNotice
        }
        if let threadInfo {
            _topicArguments = TopicInfoArguments(context: context, peerId: peerId, state: TopicInfoState(threadId: threadInfo.message.threadId),
                                                 pushViewController: pushViewController, pullNavigation: pullNavigation, mediaController: getMedia)
            _topicArguments?.pageNotice = pageNotice
        }
    }

    deinit {
        disposable.dispose()
        argumentsAction.dispose()
        window?.removeAllHandlers(for: self)
    }

    private var isBirthdayPlayable = true

    private func viewDidAppear() {
        isProfileActive = true
        mediaController?.library.setProfileActive(true)
        isAnalyticsVisible = true
        let submit: (NSEvent) -> KeyHandlerResult = { [weak self] _ in self?.returnKeyAction() ?? .rejected }
        window?.set(handler: submit, with: self, for: .Return, priority: .high)
        window?.set(handler: submit, with: self, for: .Return, priority: .high, modifierFlags: [.command])

        if isBirthdayPlayable {
            let birthday = peerView.with { ($0?.cachedData as? CachedUserData)?.birthday }
            if let item = surface.list.item(stableId: 125.hashValue), let birthday, birthday.isToday {
                playBirthdayAnimations(item, birthday: birthday)
            }
            isBirthdayPlayable = false
        }
    }

    private func playBirthdayAnimations(_ item: HostedRowItem, birthday: TelegramBirthday) {
        let context = self.context
        guard let emoji = ["🎉", "🎆", "🎈"].randomElement() else { return }
        let yearStickers: Signal<[TelegramMediaFile], NoError> = birthday.yearsSince().map { year in
            context.engine.stickers.loadedStickerPack(reference: .name("FestiveFontEmoji"), forceActualized: false) |> mapToSignal { loaded in
                guard case let .result(_, items, _) = loaded else { return .never() }
                let files = items.map { $0.file._parse() }
                return .single(peerInfoBirthdayCaptions(Int(year)).flatMap { digit in files.filter { $0.customEmojiText == digit } })
            } |> take(1) |> deliverOnMainQueue
        } ?? .single([])

        _ = (combineLatest(PeerInfoUIHooks.shared.diceAnimationEffect(context, emoji) |> take(1), yearStickers) |> deliverOnMainQueue).startStandalone(next: { [weak item, weak self] values, yearStickers in
            guard let file = values.first, let itemView = item?.view?.view else { return }
            let effect = InlineStickerItemLayer(account: context.account, file: file.2, size: NSMakeSize(300, 300), playPolicy: .onceEnd)
            effect.superview = self?.page?.view
            effect.isPlayable = true
            effect.frame = CGRect(origin: itemView.convert(.zero, to: self?.page?.view).offsetBy(dx: 0, dy: -effect.size.height / 2), size: effect.size)
            self?.page?.view.layer?.addSublayer(effect)
            effect.triggerOnState = (.finished, { [weak effect] _ in effect?.removeFromSuperlayer() })

            if let presenter = self?.surface.list.screen?.loomView {
                PeerInfoBirthdayFlight.present(digits: yearStickers, account: context.account, from: itemView, over: presenter)
            }
            FeatureSceneEffectsHooks.playConfetti(for: context.window)
        })
    }

    private func viewWillDisappear() {
        isProfileActive = false
        mediaController?.library.setProfileActive(false)
        loomEditFocusToRestore = nil
        _userArguments?.setEmojiPermissionRequestsActive(false)
        window?.removeAllHandlers(for: self)
    }

    private func viewWillAppear() {
        _userArguments?.setEmojiPermissionRequestsActive(true)
        AppActions.perform(.peerInfoPrefetchQrStudio, context, peer)
        if !pushedManagement && initialState == .Edit && state != .Edit { update(with: initialState) }
    }


    public func returnKeyAction() -> KeyHandlerResult {
        if let currentEvent = Platform.current.input.nativeEvent, state == .Edit, FastSettings.checkSendingAbility(keyCode: currentEvent.keyCode, modifierFlags: currentEvent.modifierFlags.rawValue, isKeyEvent: currentEvent.type == .keyDown || currentEvent.type == .keyUp) {
            page?.handle("action", [.string("edit")])
            return .invoked
        }
        return .invokeNext
    }

    private func updateProfileScrollState(animated: Bool) {
        if botProfileWidgetTitle != nil {
            surface.updateProfileIdentity(nil)
            return
        }
        let table = surface.list
        let header = table.firstRow(of: PeerInfoProfileHeader<Context>.self)
        let pinned = surface.updateProfileIdentity(header)
        let expandedPhotoScroll = header?.usesProfileLayout == true && header?.isAvatarExpanded == true ? max(0, table.liveDocumentOffset.y) : 0
        updateScrollState(pinned ? .pageIn : .pageUp, expandedPhotoScroll: expandedPhotoScroll, animated: animated)
    }

    private func updateProfileAppearance() {
        let view = surface
        let table = view.list
        var gradient: [NSColor]?
        var mediaPane: PeerMediaBlockRowItem?
        var editingContact = false
        table.enumerateItems { item in
            if let header = item as? PeerInfoProfileHeader<Context> {
                editingContact = header.usesProfileEditLayout
                if header.usesProfileCover, header.colorfulProfile { gradient = PeerInfoHeaderInk.colors(header.palette["gradient"]) }
            }
            if let pane = item as? PeerMediaBlockRowItem, pane.isMediaVisible {
                mediaPane = pane
                return false
            }
            return true
        }
        let isPinned = mediaPane.map {
            PeerInfoMediaLayout.pane(top: table.rectOf(item: $0).minY, offset: table.liveDocumentOffset.y, navigation: PeerInfoView<Context>.navigationHeight)["pinned"]?.isTruthy == true
        } ?? false
        let mediaIsEmbedded = mediaController.map { $0.isLoaded && table.peerInfoHostsMediaPane($0.profileBlockScreen.view) && $0.mainTable != nil } ?? false
        view.profileMediaPane = mediaIsEmbedded ? mediaPane : nil

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.setProfileGradient(gradient, editingContact: editingContact)
        mediaController?.library.setProfileAppearance(view.bodyCardAppearance)
        updateNavigationGlassTint()
        if mediaIsEmbedded { mediaController?.setProfileBlockVisible(isPinned) }
        CATransaction.commit()
    }

    private func updateNavigationGlassTint() {
        let view = surface
        let expandedPhoto = view.list.firstRow(of: PeerInfoProfileHeader<Context>.self)?.isAvatarExpanded == true
        let sample = view.profileColor(at: view.navigationBar.frame.midY)?.usingColorSpace(.sRGB)
        guard expandedPhoto != navigationPhoto || sample != navigationSample else { return }
        guard page?.loomView?.runtime.handle("glassTint", [.bool(expandedPhoto), sample.map(PeerInfoHeaderInk.rgba) ?? .null]) == true else { return }
        navigationSample = sample
        navigationPhoto = expandedPhoto
        syncProfileNavigationBar()
    }

    func showBotProfileWidgetCenterBar(_ shown: Bool) {
        botProfileWidgetCenterShown = shown
        syncProfileNavigationBar()
    }

    func detachProfileMediaBlock() {
        guard let mediaController, mediaController.isLoaded, surface.list.peerInfoHostsMediaPane(mediaController.profileBlockScreen.view) else { return }
        surface.profileMediaPane = nil
        mediaController.setProfileBlockVisible(false)
        mediaController.profileBlockScreen.view.removeFromSuperview()
    }


    private func ensureMediaController() -> PeerMediaLoomProfileBlock<Context>? {
        if didCreateMediaController { return mediaController }
        didCreateMediaController = true
        let block = makePeerMediaLoomPage(context: context, peerId: mediaPeerId, threadInfo: threadInfo, isBot: peer.isBot, mode: mediaMode,
                                          analyticsContext: analyticsContext, isProfileIntended: true, starGiftsProfile: starGiftsProfile).map { PeerMediaLoomProfileBlock(screen: $0.screen, library: $0.library) }
        mediaController = block
        if let block {
            block.library.accountDirectory = sidebarClose == nil && mediaPeerId == context.peerId && mediaMode == nil && threadInfo == nil && LoomSkinHost.token("profileMediaList", screen: "peerinfo.root") == 1
            block.navigationController = navigationController
            block.library.setProfileActive(isProfileActive)
            block.library.embeddedSubtitleChanged = { [weak self] in self?.surface.layoutProfileIdentity() }
            if isLoaded() { block.library.setProfileAppearance(surface.bodyCardAppearance) }
        }
        return block
    }

    private func startMediaControllerLoadIfNeeded() {
        guard !didStartMediaLoad else { return }
        didStartMediaLoad = true
        guard let mediaController = ensureMediaController() else {
            mediaTabsPromise.set(.single(PeerMediaTabsData(collections: [], loaded: true)))
            return
        }
        mediaController.navigationController = navigationController
        mediaController.profileBlockFrame = NSMakeRect(0, 0, bounds.width, CGFloat(page?.currentState["mediaHeight"]?.asDouble ?? 0))
        mediaController.headerOverflow = CGFloat(page?.currentState["mediaInset"]?.asDouble ?? 0)
        mediaController.loadProfile()
        mediaTabsPromise.set(peerInfoMediaSignals(mediaMode: mediaMode, tabs: mediaController.library.tabsValue, ready: mediaController.ready.get()).tabs)
    }

    private func attach() {
        page?.onNavigationBarContentChange = { [weak self] in self?.syncProfileNavigationBar() }
        surface.onProfileIdentityChange = { [weak self] in self?.syncProfileNavigationBar() }
        surface.navigationBar.onEmit = { [weak self] name, args in
            if name == "navigationBack" { self?.page?.executeReturn() }
            guard let self, name == "navigationAction", let id = args.first?.asString else { return }
            if let source = self.navigationBarSource { source.performNavigationBarAction(id) } else { self.page?.handle("action", [.string(id)]) }
        }
        argumentsAction.add(appearanceSignal.start(next: { [weak self] _ in
            self?.surface.navigationBar.update(context: NavigationBarStyle.context())
            self?.requestUpdateBars()
        }))
        syncProfileNavigationBar()

        _userArguments.openedFromChat = PeerInfoUIHooks.shared.isChatControllerForPeer(navigationController?.controller, peerId, true)
        surface.updateScrollState(scrollState, animated: false)
        if threadInfo == nil, state == .Normal { requestUpdateCenterBar() }
        page?.view.layer?.masksToBounds = false
        surface.list.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false) { [weak self] _ in
            self?.updateProfileAppearance()
            self?.updateProfileScrollState(animated: true)
        })

        if peer.isChannel {
            _ = context.engine.peers.requestRecommendedChannels(peerId: peerId, forceUpdate: true).startStandalone()
        } else if peer.isBot {
            _ = context.engine.peers.requestRecommendedBots(peerId: peerId, forceUpdate: true).startStandalone()
        }

        let previousEntries = Atomic<[AppearanceWrapperEntry<PeerInfoSortableEntry>]?>(value: nil)
        let context = self.context
        let peerId = self.peerId
        guard let initialSize = page?.atomicSize else { return }
        let onMainQueue = Atomic<Bool>(value: true)
        let threadId = threadInfo?.message.threadId
        if mediaMode != nil { startMediaControllerLoadIfNeeded() } else { mediaTabsPromise.set(.single(PeerMediaTabsData(collections: [], loaded: false))) }

        arguments.set(context.engine.profileLoadedPeer(peerId) |> deliverOnMainQueue |> mapToSignal { [weak self] peer in
            guard let self else { return .never() }
            let avatarExpandedDidChange: () -> Void = { [weak self] in
                self?.updateProfileScrollState(animated: true)
                self?.updateNavigationGlassTint()
            }
            for arguments: PeerInfoArguments<Context>? in [self._topicArguments, self._groupArguments, self._channelArguments, self._userArguments] {
                arguments?.peer = peer
                arguments?.avatarExpandedDidChange = avatarExpandedDidChange
            }
            if peer.isForumOrMonoForum && threadId != nil { return .single(self._topicArguments) }
            if peer.isGroup || peer.isSupergroup {
                return .single(self._groupArguments)
            }
            return .single(peer.isChannel ? self._channelArguments : self._userArguments)
        })

        let mediaTabsData = mediaTabsPromise.get()
        let mediaReady: Signal<Bool, NoError> = mediaMode == nil ? .single(true) : mediaController.map { $0.ready.get() |> filter { $0 } |> take(1) } ?? .single(true)
        let source = self.source

        func optionalState<T>(_ signal: Signal<T, NoError>?) -> Signal<T?, NoError> {
            signal.map { $0 |> map(Optional.init) } ?? .single(nil)
        }
        let storiesSignal = optionalState(stories?.state)
        let revenueState = optionalState(revenueContext?.state)
        let tonRevenueState = optionalState(tonRevenueContext?.state)
        let savedMuicProfileState = optionalState(savedMuicProfile?.state)

        let personalChannelSignal: Signal<UserInfoPersonalChannel?, NoError> = peerId.namespace == Namespaces.Peer.CloudUser
            ? context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.PersonalChannel(id: peerId)) |> mapToSignal { value in
                guard case let .known(channel?) = value else { return .single(nil) }
                let history = context.account.viewTracker.aroundMessageHistoryViewForLocation(
                    .peer(peerId: channel.peerId, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: 10, fixedCombinedReadStates: nil
                ) |> map { ($0.0.entries.last?.message, $0.0.isLoading) }
                return combineLatest(context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: channel.peerId)), history) |> map { peer, history in
                    peer.map { UserInfoPersonalChannel(peer: $0, message: history.0.flatMap(EngineMessage.init), subscribers: channel.subscriberCount, isLoading: history.1) }
                }
            }
            : .single(nil)

        let transition: Signal<(PeerView, PeerInfoTransition, MessageHistoryThreadData?, EnginePeer?), NoError> = arguments.get() |> mapToSignal { arguments in
            let managed = (arguments.peer as? TelegramChannel)?.groupAccess.canCreateInviteLink == true ? arguments as? PeerInfoManagedArguments<Context> : nil
            let inviteLinksCount = managed?.linksManager.effectiveCount ?? .single(0)
            let joinRequestsCount = managed.map { $0.requestManager.state |> map { Int32($0.waitingCount) } } ?? .single(0)

            let availableReactions: Signal<AvailableReactions?, NoError> = context.reactions.stateValue
            let globalNotificationSettings = context.engine.profileNotificationSettings()
            let threadData: Signal<MessageHistoryThreadData?, NoError>
            let threadPeer: Signal<EnginePeer?, NoError>
            if let threadId {
                threadData = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.ThreadData(id: peerId, threadId: threadId))
                threadPeer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: PeerId(threadId)))
            } else {
                threadData = .single(nil)
                threadPeer = .single(nil)
            }

            return combineLatest(queue: prepareQueue, context.account.viewTracker.peerView(peerId, updateData: true), arguments.statePromise, appearanceSignal, mediaTabsData, mediaReady, inviteLinksCount, joinRequestsCount, availableReactions, threadData, threadPeer, storiesSignal, personalChannelSignal, revenueState, tonRevenueState, PeerInfoUIHooks.shared.webAppLocationPermission(context, peerId), savedMuicProfileState, globalNotificationSettings)
            |> mapToQueue { view, state, appearance, mediaTabsData, _, inviteLinksCount, joinRequestsCount, availableReactions, threadData, threadPeer, stories, personalChannel, revenueState, tonRevenueState, webAppLocationAllowed, savedMuicProfileState, globalNotificationSettings -> Signal<(PeerView, PeerInfoTransition, MessageHistoryThreadData?, EnginePeer?), NoError> in
                let contactEditTheme = (state as? UserInfoState)?.editingState != nil && PeerInfoProfileHeader<Context>.usesContactEditor(for: view)
                    ? PeerInfoProfileHeader<Context>.contactEditTheme(for: peerViewMainPeer(view), context: context) : nil
                let isEditing = (state as? UserInfoState)?.editingState != nil || (state as? PeerInfoManagedState)?.editingState != nil
                let entries = peerInfoEntries(view: view, threadData: threadData, threadPeer: threadPeer, arguments: arguments, mediaTabsData: mediaTabsData, inviteLinksCount: inviteLinksCount, joinRequestsCount: joinRequestsCount, availableReactions: availableReactions, source: source, stories: stories, personalChannel: personalChannel, revenueState: revenueState, tonRevenueState: tonRevenueState, webAppLocationAllowed: webAppLocationAllowed, savedMuicProfileState: savedMuicProfileState, globalNotificationSettings: globalNotificationSettings)
                    .map { AppearanceWrapperEntry(entry: PeerInfoSortableEntry(entry: $0, contactEditTheme: contactEditTheme, isEditing: isEditing), appearance: appearance) }
                let previous = previousEntries.swap(entries)
                return prepareEntries(from: previous, to: entries, initialSize: initialSize.modify { $0 }, arguments: arguments, animated: previous != nil)
                    |> runOn(onMainQueue.swap(false) ? .mainQueue() : prepareQueue)
                    |> map { (view, $0, threadData, threadPeer) }
            } |> deliverOnMainQueue
        }

        var scrollToMedia = false
        disposable.set(transition.start(next: { [weak self] peerView, transition, threadData, threadPeer in
            guard let self else { return }
            if self.peerView.swap(peerView) == nil && self.pushedManagement { self.update(with: .Edit) }
            if let peer = peerViewMainPeer(peerView), peer is TelegramUser {
                self._userArguments.configureAgent(peer: peer)
                self._userArguments.configureSecretChatKey()
            }
            let editable = profileMayEdit(peerViewMainPeer(peerView), isContact: peerView.peerIsContact, peerId: peerId,
                                          accountId: context.peerId, threadOwned: threadData?.isOwnedByMe, hasThreadPeer: threadPeer != nil)
            self.canEditProfile = editable
            self.set(editable: editable)
            self.refreshBotProfileWidgetChrome()
            self.surface.list.peerInfoMerge(transition)
            if self.loomEditFocusToRestore != nil {
                DispatchQueue.main.async { [weak self] in self?.restoreLoomEditFocus() }
            }
            if self.botProfileWidgetTitle != nil {
                self.surface.updateBotProfileWidgetViewport(height: self.surface.list.bounds.height)
                self.detachProfileMediaBlock()
            }
            self.updateProfileAppearance()
            self.updateProfileScrollState(animated: false)
            if self.scrollState == .pageIn { self.requestUpdateCenterBar() }
            self.page?.set("ready", .bool(true))
            if self.mediaMode == nil, !self.didScheduleMediaLoad {
                self.didScheduleMediaLoad = true
                DispatchQueue.main.async { [weak self] in self?.startMediaControllerLoadIfNeeded() }
            }
            if let peer = peerViewMainPeer(peerView),
               (peer as? TelegramChannel)?.participationStatus == .kicked || (peer as? TelegramGroup)?.membership == .Removed {
                self.navigationController?.close()
            }
            if let mediaMode = self.mediaMode, !scrollToMedia,
               let stableId = self.surface.list.firstRow(of: PeerMediaBlockRowItem.self)?.stableId {
                scrollToMedia = true
                self.surface.list.peerInfoScroll(to: .top(id: stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: 0))
                if let albumId = self.albumId {
                    if mediaMode == .stories { self.mediaController?.library.selectStoryAlbum(albumId) }
                    else if mediaMode == .gifts { self.mediaController?.library.selectGiftsAlbum(albumId) }
                }
            }
        }))
    }


    func updateArguments(_ f: @escaping (PeerInfoArguments<Context>) -> Void) { argumentsAction.add((arguments.get() |> take(1)).start(next: f)) }

    public func update(with state: ViewControllerState) {
        if state == .Edit, !pushedManagement, initialState != .Edit, threadInfo == nil, peer is TelegramChannel || peer is TelegramGroup,
           let navigation = navigationController, navigation.chromePlacement != nil, LoomSkinHost.token("profileMediaList", screen: "peerinfo.root") == 1 {
            let editor = PeerInfoSession(context: context, peer: peer, initialState: .Edit, analyticsContext: analyticsContext)
            editor.pushedManagement = true
            LoomScreens.open(editor.makePage(), in: navigation, style: .push)
            return
        }
        guard let peerView = peerView.with({ $0 }) else { return }
        updateArguments { [weak self] arguments in
            guard let self else { return }
            if self.peerId == self.context.peerId {
                LoomScreens.open("settings.editAccountInfo", context: arguments.context, presentation: .push, navigation: self.navigationController)
                return
            }
            if state == .Edit {
                guard !arguments.isLoomEditSaving else { return }
                arguments.beginLoomEditSession()
            }
            let updateState = arguments.updateEditable(state == .Edit, peerView: peerView, controller: self)
            let table = self.surface.list
            if !updateState, state == .Normal, let item = self.loomEditItem(session: arguments.loomEditSession), item.requiredField != nil {
                item.editSession?.needsValidationShake = true
                table.peerInfoApplyValidationShake()
                table.peerInfoScroll(to: .top(id: item.stableId, innerId: nil, animated: true, focus: .init(focus: false), inset: 0), toVisible: true) { [weak table] completed in
                    if completed { DispatchQueue.main.async { [weak table] in table?.peerInfoApplyValidationShake() } }
                }
            } else {
                table.peerInfoScroll(to: .up(true))
            }
            if updateState && !(self.pushedManagement && arguments.isLoomEditSaving) { self.state = state }
        }
    }

    private func loomEditItem(session: Int) -> PeerInfoLoomEditItem? {
        var result: PeerInfoLoomEditItem?
        surface.list.enumerateItems { item in
            guard let item = item as? PeerInfoLoomEditItem, item.session == session, !item.isStandaloneFooter else { return true }
            result = item
            return false
        }
        return result
    }

    func mountedLoomEditSession(_ arguments: PeerInfoArguments<Context>) -> PeerInfoEditSession? {
        guard state == .Edit, let session = loomEditItem(session: arguments.loomEditSession)?.editSession, session.hasMountedLoom else { return nil }
        return session
    }

    func loomEditSaveFailureHandler(_ arguments: UserInfoArguments<Context>, session: PeerInfoEditSession) -> () -> Void {
        let id = session.id
        let focusedField = loomEditItem(session: id) == nil ? nil : surface.list.peerInfoFocusedEditField
        return { [weak self, weak arguments] in
            DispatchQueue.main.async { [weak self, weak arguments] in
                guard let self, let arguments, let submission = arguments.loomEditSession(matching: id),
                      submission.hasPendingLoomSubmission else { return }
                guard self.canEditProfile, self.isAnalyticsVisible, self.state == .Normal,
                      let userState = arguments.state as? UserInfoState, userState.editingState != nil, !userState.savingData else {
                    _ = submission.finishSubmission()
                    return
                }
                arguments.beginLoomEditSession()
                if let focusedField, let origin = submission.focusOriginAfterRelease {
                    self.loomEditFocusToRestore = (arguments.loomEditSession, focusedField, origin)
                }
                self.state = .Edit
                arguments.updateInfoState { $0 }
            }
        }
    }

    private func restoreLoomEditFocus() {
        guard let target = loomEditFocusToRestore else { return }
        guard state == .Edit, _userArguments?.loomEditSession == target.session else { loomEditFocusToRestore = nil; return }
        let table = surface.list
        guard let window = table.window else { return }
        guard target.origin.matches(window) else { loomEditFocusToRestore = nil; return }
        guard let item = loomEditItem(session: target.session), item.expectedFields.contains(target.field) else { return }
        table.peerInfoCancelScrollAnimation()
        if table.peerInfoFocusEditField(target.field, in: item) { loomEditFocusToRestore = nil; return }
        table.peerInfoScroll(to: .top(id: item.stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: 0))
        table.screen?.view.layoutSubtreeIfNeeded()
        if table.peerInfoFocusEditField(target.field, in: item) { loomEditFocusToRestore = nil }
    }

    func releaseLoomEditFocus(for session: PeerInfoEditSession) {
        defer { surface.list.screen?.set("editSaving", .bool(session.hasPendingLoomSubmission)) }
        guard let window = surface.list.window, let editor = window.firstResponder,
              surface.list.peerInfoEditInputViews.contains(where: { $0 === editor || window.fieldEditor(false, for: $0) === editor }), window.makeFirstResponder(nil) else { return }
        session.focusOriginAfterRelease = PeerInfoEditFocusOrigin(window)
    }


    public func escapeKeyAction() -> KeyHandlerResult {
        if state == .Edit {
            updateArguments { $0.dismissEdition() }
            manageFlow?.finish(.cancelled)
            state = .Normal
            return .invoked
        }
        if let sidebarClose { sidebarClose(); return .invoked }
        return mediaController?.isProfileBlockVisible == true ? mediaController!.library.escapeSelection() : .rejected
    }
}

func peerInfoBirthdayCaptions(_ age: Int) -> [String] {
    let digits = ["0️⃣", "1️⃣", "2️⃣", "3️⃣", "4️⃣", "5️⃣", "6️⃣", "7️⃣", "8️⃣", "9️⃣"]
    return String(age).compactMap { Int(String($0)) }.map { digits[$0] }
}

enum PeerInfoBirthdayFlight {
    static let source = LoomScreenSource.bundled(id: "peer.info.birthday", bundle: .module)
    private static let digitSize: CGFloat = 80

    private final class Digit: LoomHostedLayer {
        let sticker: InlineStickerItemLayer
        var layer: CALayer { sticker }

        init(account: Account, file: TelegramMediaFile) {
            sticker = InlineStickerItemLayer(account: account, file: file, size: NSMakeSize(PeerInfoBirthdayFlight.digitSize, PeerInfoBirthdayFlight.digitSize))
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
    }

    static func present(digits files: [TelegramMediaFile], account: Account, from row: LoomView, over presenter: LoomView) {
        guard !files.isEmpty, let window = presenter.window, let document = try? source.bundledDocument() else { return }
        let ids = files.indices.map { "birthday:digit:\($0)" }
        let digits = Dictionary(uniqueKeysWithValues: zip(ids, files.map { Digit(account: account, file: $0) }))
        guard let overlay = presenter.presentWindowOverlay(document, layers: { digits[$0.style.image] }) else { return }
        for digit in digits.values {
            digit.sticker.superview = overlay.view
            digit.sticker.isPlayable = true
        }
        let origin = overlay.view.convert(NSPoint.zero, from: row)
        overlay.view.onEmit = { [weak overlay] name, _ in
            if name == "finished" { overlay?.close() }
        }
        _ = overlay.view.handle("fly", [
            .record(["x": .double(origin.x), "y": .double(origin.y)]),
            .record(["w": .double(window.frame.width), "h": .double(window.frame.height)]),
            .double(overlay.view.bounds.height), .list(ids.map(Value.string)), .double(digitSize),
        ])
    }
}
