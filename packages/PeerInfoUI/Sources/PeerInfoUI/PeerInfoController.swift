import ChatModeTypes
import ChatMessageContent
import ChatCore
import Strings
import Foundation
import FoundationUtils
import HostedRows
import Colors
import FeatureNavigation
import HiddenChats
import InAppSettings
import InputDataUI
import PlatformServices
import Localization
import LoomCore
import LoomUI
import TelegramCore
import TelegramEngineBackend

import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramLinks
import TelegramMediaImages
import LoomTelegramAPI
import ChatHistoryModel
import InlineStickerLayer
import AppAnalytics
struct UserInfoPersonalChannel : Equatable {
    let peer: EnginePeer
    let message: EngineMessage?
    let subscribers: Int32?
    let isLoading: Bool
}

protocol PeerInfoPhotoState: PeerInfoState { var updatingPhotoState: PeerInfoUpdatingPhotoState? { get set } }

class PeerInfoArguments<Context: AccountContextProtocol> {
    let peerId: EnginePeer.Id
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
    var opened: LoomRecord = [:]
    var loomEditSession: Int { editSession.with { $0?.id ?? 0 } }
    func beginLoomEditSession() { _ = editSession.modify { PeerInfoEditSession(id: ($0?.id ?? 0) + 1) } }
    func loomEditSession(matching id: Int) -> PeerInfoEditSession? { editSession.with { $0?.id == id ? $0 : nil } }
    var ownedLoomEditSession: PeerInfoEditSession? { editSession.with { $0 } }
    func refuseEdit(_ field: PeerInfoEditFieldId?) -> Bool {
        ownedLoomEditSession?.refusedField = field
        return false
    }
    var isLoomEditSaving: Bool { ownedLoomEditSession?.hasPendingLoomSubmission == true }
    func acceptsLoomEditInput(session id: Int, savingData: Bool) -> Bool { loomEditSession(matching: id)?.acceptsInput(savingData: savingData) == true }
    func clearSubmittedLoomDraft(session id: Int) { if loomEditSession(matching: id)?.finishSubmission() == true { dismissEdition() } }

    private let expandedTextRows = Atomic<Set<AnyHashable>>(value: [])
    func expandTextRow(_ stableId: AnyHashable) { _ = expandedTextRows.modify { $0.union([stableId]) } }
    func isTextRowExpanded(_ stableId: AnyHashable) -> Bool { expandedTextRows.with { $0.contains(stableId) } }

    var peer: EngineRawPeer?
    var effectivePeerId: EnginePeer.Id { (peer as? TelegramSecretChat)?.associatedPeerId ?? peer?.id ?? peerId }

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

    func openQrStudio(from control: LoomHost) {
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

    private let photoWatch = MetaDisposable()
    var avatarSizes: (EngineMediaResource, [TelegramMediaImageRepresentation]) -> Signal<[Int: Data], NoError> {
        let engine = context.engine
        return { mapResourceToAvatarSizes(engine: engine, resource: $0, representations: $1) }
    }
    private(set) lazy var photoUpload = PeerInfoPhotoUpload.of(context.account.id.int64, peerId)
    private(set) lazy var suggestedPhotoUpload = PeerInfoPhotoUpload.of(context.account.id.int64, peerId, suggested: true)
    var photoFailed: () -> Void {
        let notice = self.notice, context = self.context
        return { [weak self] in
            guard self == nil else { return notice("error", []) }
            _ = LoomAppUI.toast(translate(key: "UnknownError", []), for: context.window)
        }
    }

    func followPhotoUpload() {
        photoWatch.set(combineLatest(photoUpload.state.get(), suggestedPhotoUpload.state.get()).start(next: { [weak self] photo, suggested in
            self?.updateInfoState { state in
                var shown = state as? PeerInfoPhotoState
                shown?.updatingPhotoState = photo
                var user = shown as? UserInfoState
                user?.suggestingPhotoState = suggested
                return user ?? shown ?? state
            }
        }))
    }

    func copy(_ string: String) {
        Platform.current.pasteboard.copy(string)
        notice("linkCopied", [])
    }

    func showShareLink(_ link: String) {
        LoomScreens.present("share.modal", context: context, state: ["link": .string(link)])
    }

    @discardableResult
    func pushLoomScreen(_ id: String, state: [String: Value] = [:], native: [String: Any] = [:], onResult: ((Value) -> Void)? = nil) -> LoomPresentable? {
        guard let navigation = pullNavigation() else { return nil }
        return LoomScreens.open(id, context: context, state: state, native: native, presentation: .push, navigation: navigation, onResult: onResult)
    }

    func showBoostModal(infoOnly: Bool = false, autotranslationLevel: Int32? = nil) {
        let context = self.context
        let signal: Signal<(EngineRawPeer, ChannelBoostStatus?, MyBoostStatus?)?, NoError> = context.engine.profileLoadedPeer(peerId) |> mapToSignal { value in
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
        pushLoomScreen("stories.media.grid", state: ["archived": true], native: ["peerId": peerId, "standalone": true])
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
        let previousChat = chatSession(navigation?.previousController).flatMap { $0.chatInteraction.peerId == peerId ? $0.chatInteraction : nil }
        if HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(peerId) {
            if let previousChat, let to = previousChat.presentation.translateState?.to { previousChat.translateTo(to) }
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

    func makeVoiceChat(_ current: CachedChannelData.ActiveCall?, callJoinPeerId: EnginePeer.Id?) {
        ChatNavigationHooks.openVoiceChat(context, peerId, current, callJoinPeerId)
    }

    func openNameColor(peer: EngineRawPeer) {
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
        guard let contents = AppActions.perform(.chatWelcomeContents, context, peerId) else { return }
        pushLoomScreen("chat.screen", state: ["peerId": .int(Int(peerId.toInt64()))], native: ["contents": contents])
    }

    func setupDiscussion() {
        manageStep?(.openLinkedChat)
        pushLoomScreen("channel.discussion", state: ["peerId": .string(String(peerId.toInt64()))])
    }

    func updateEditable(_ editable: Bool, mainPeer: EngineRawPeer?, cachedData: EngineCachedPeerData?, controller: PeerInfoSession<Context>) -> Bool { true }
    func hasEdits(mainPeer: EngineRawPeer?, cachedData: EngineCachedPeerData?) -> Bool { false }
    func dismissEdition() {}

    private let editRequest = MetaDisposable()

    func submitEdits(_ requests: [Signal<Never, UpdateError>], of draft: LoomRecord, controller: PeerInfoSession<Context>, progress: Bool = true, failure: @escaping () -> Void) {
        opened = LoomRecord(opened.dictionary.filter { $0.value == draft[$0.key] })
        let signal = PeerInfoEditSession.saving(requests), session = ownedLoomEditSession
        let restore = controller.loomEditSaveFailureHandler(self)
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
        let failed: (Bool) -> Void = { [weak self] refused in
            if let id, self?.loomEditSession(matching: id)?.hasPendingLoomSubmission != true { return }
            failure()
            if let restore { restore() } else { _ = session?.finishSubmission() }
            if refused { self?.notice("error", []) }
        }
        let observed = session?.observeCancellation(signal, cancelled: { failed(false) }) ?? (signal |> deliverOnMainQueue)
        let request = progress ? peerInfoWork(observed, work: PeerInfoWork.current, window: context.window) : observed
        editRequest.set(request.start(error: { _ in failed(true) }, completed: done))
    }

    func peerInfo(_ peerId: EnginePeer.Id) {
        pullNavigation().map { PeerInfoSession<Context>.push(navigation: $0, context: context, peerId: peerId) }
    }

    func peerChat(_ peerId: EnginePeer.Id, postId: EngineMessage.Id? = nil, action: ChatInitialAction? = nil) {
        (LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64())), "additional": .bool(true)], native: ["focus": ChatFocusTarget(messageId: postId) as Any, "action": action as Any]) as? LoomScreenController).map(pushViewController)
    }

    func openPeer(_ peerId: EnginePeer.Id, toChat: Bool, postId: EngineMessage.Id? = nil, action: ChatInitialAction? = nil) { if toChat { peerChat(peerId, postId: postId, action: action) } else { peerInfo(peerId) } }

    func searchChat() {
        if let navigation = pullNavigation(), isChat(navigation.previousController, with: peerId) {
            let previous = navigation.previousController
            navigation.back()
            openChatSearch(previous)
        } else if let chat = (LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64())), "additional": .bool(true)]) as? LoomScreenController) {
            openChatSearch(chat)
            pushViewController(chat)
        }
    }

    func openStory(_ initialId: StoryInitialIndex?) { context.showStories(initialId, analyticsContext: captureAnalyticsContext()) }

    func openFragment(_ subject: PeerInfoFragmentSubject) {
        AppActions.perform(.peerInfoOpenFragment, context, (peerId, subject, { [weak self] in self?.copy($0) }))
    }

    func toggleNotifications(_ currentlyMuted: Bool) {
        toggleNotificationsDisposable.set(PeerMuteRules.toggle(context.engine, peerId: effectivePeerId, threadId: (state as? TopicInfoState)?.threadId).start())
        notice("muted", [.bool(!currentlyMuted)])
    }

    func perform(_ key: String, _ role: LoomRecord) { assertionFailure("Unknown profile row \(key)") }

    func delete() { delete(force: false) }

    func delete(force: Bool) {
        let context = self.context
        let peerId = self.peerId
        let isEditing = (state as? PeerInfoManagedState)?.editingState != nil || force
        let signal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.MainPeer(id: peerId)) |> mapToSignal { mainPeer -> Signal<Bool, NoError> in
            let isCreatorDelete = isEditing && mainPeer?._asPeer().groupAccess.isCreator == true
            return removeChatInteractively(context: context, peerId: peerId, deleteGroup: isCreatorDelete, forceRemoveGlobally: isCreatorDelete)
        } |> deliverOnMainQueue
        deleteDisposable.set(signal.start(next: { [weak self] result in
            guard result else { return }
            self?.manageStep?(.delete)
            self?.pullNavigation()?.close()
        }))
    }

    init(context: Context, peerId: EnginePeer.Id, state: PeerInfoState, pushViewController: @escaping (LoomScreenHost) -> Void, pullNavigation: @escaping () -> LoomNavigationHost?, mediaController: @escaping () -> (any PeerMediaProfileBlock)?, getStarsContext: (() -> StarsRevenueStatsContext?)? = nil, getTonContext: (() -> StarsRevenueStatsContext?)? = nil, getStarGiftsContext: (() -> ProfileGiftsContext?)? = nil, getSavedMusicContext: (() -> ProfileSavedMusicContext?)? = nil) {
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

    deinit { [editRequest, toggleNotificationsDisposable, deleteDisposable, photoWatch].forEach { $0.dispose() } }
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

fileprivate func prepareEntries(from: [AppearanceWrapperEntry<PeerInfoEntry>]?, to: [AppearanceWrapperEntry<PeerInfoEntry>], initialSize: NSSize, animated: Bool) -> Signal<PeerInfoTransition, NoError> {
    Signal { subscriber in
        var cancelled = false
        if Thread.isMainThread {
            var height: CGFloat = 0
            var firstInsertion: [(Int, HostedRowItem)] = []
            for (i, entry) in to.enumerated() {
                let item = entry.entry.item(initialSize)
                height += item.height
                firstInsertion.append((i, item))
                if initialSize.height < height { break }
            }
            subscriber.putNext(PeerInfoTransition(deleted: [], inserted: firstInsertion, updated: []))
            prepareQueue.async {
                guard !cancelled else { return }
                let insertions = (firstInsertion.count ..< to.count).map { ($0, to[$0].entry.item(initialSize)) }
                subscriber.putNext(PeerInfoTransition(deleted: [], inserted: insertions, updated: []))
                subscriber.putCompletion()
            }
        } else {
            let (deleted, inserted, updated) = entryChanges(from, right: to, id: \.entry.stableId) {
                $0.entry.item(initialSize)
            }
            subscriber.putNext(PeerInfoTransition(deleted: deleted, inserted: inserted, updated: updated, animated: animated))
            subscriber.putCompletion()
        }
        return ActionDisposable { cancelled = true }
    }
}

final class PeerInfoView<Context: AccountContextProtocol> {
    weak var page: LoomScreenController?
    private let initialSize: NSSize
    var window: PlatformWindow? { page?.window }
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
    private var hasProfileLighting = false
    let pushBackdrop: PeerInfoBackdrop
    private var showsProfilePattern = false
    private(set) var profileCardAppearance: PeerInfoCardAppearance?
    var bodyCardAppearance: PeerInfoCardAppearance? { PeerInfoCardAppearance.colorsBody ? profileCardAppearance : nil }
    private(set) var isEditingContact = false
    private var navigationHeaderHeight: CGFloat = 0
    private var navigationOverflow: CGFloat = 0
    init(frame frameRect: NSRect, environment: LoomUIEnvironment? = nil) {
        initialSize = frameRect.size
        profileBackdrop = PeerInfoBackdrop(frame: frameRect.size.bounds, environment: environment)
        pushBackdrop = PeerInfoBackdrop(frame: .zero, environment: environment)
        list = PeerInfoLoomPage(frame: frameRect.size.bounds)
        list.profileOwner = self
        profileBackdrop.screen?.view.layer?.masksToBounds = true
        pushBackdrop.screen?.view.alphaValue = 0
        navigationBar.set("surface", .bool(false))
    }

    func attach(to page: LoomScreenController) {
        self.page = page
        page.loomView?.onWindowChange = { [weak self] _ in self?.updateLayout() }
        page.set("barKey", .string("profile:bar"))
        updateLayout()
    }

    func slot(_ key: String) -> LoomNativeControl? {
        switch key {
        case "profile:backdrop": return profileBackdrop.screen.map { LoomDocumentModalView.HostedControl(view: $0.view) }
        case "profile:list": return list.screen.map { LoomDocumentModalView.HostedControl(view: $0.view) }
        default: return LoomDocumentModalView.HostedControl(view: navigationBar)
        }
    }

    func setProfileGradient(_ colors: [PlatformColor]?, editingContact: Bool) {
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
        guard let pageClient = profileBackdrop.screen?.view, pageClient.dispatch("cover", [.bool(hasColor), .bool(editingContact)]),
              case let .record(decor)? = pageClient.value(of: "decor") else { return }
        page?.set("backdrop", .bool(hasColor))
        showsProfilePattern = decor["pattern"]?.isTruthy == true
        updateProfileCover()
        if hadColor != hasColor { pushBackdrop.screen?.view.alphaValue = decor.dimension("opacity") }
        if !showsProfilePattern { setProfileMusicLighting(night: 0, scene: [:]) }
        if gradientChanged || hadColor != hasColor {
            updateNavigationBackdrop()
            layoutProfileIdentity()
        }
        if hadColor || hasColor || wasEditingContact != editingContact { updateProfileCards() }
    }

    func setProfileMusicLighting(night: Double, scene: LoomRecord) {
        let available = night > 0 && showsProfilePattern && LoomShaders.isAvailable
        guard let local = profileBackdrop.screen?.view, local.dispatch("music", [.double(night), .bool(available)]),
              case let .record(light)? = local.value(of: "light") else { return }
        hasProfileLighting = light["active"]?.isTruthy == true
        let amount = Value.double(hasProfileLighting ? Double(light.dimension("amount")) : 0)
        local.handle("club", [.record(scene), amount, .double(0), .double(0)])
        if let shared = pushBackdrop.screen?.view {
            let covers = shared.window != nil && shared.window === local.window && shared.bounds.width > local.bounds.width
            let offset = shared.convert(NSPoint.zero, from: local)
            shared.handle("club", [.record(scene), covers ? amount : .double(0), .double(Double(offset.x)), .double(Double(offset.y))])
        }
        if light["updateCover"]?.isTruthy == true { updateProfileCover() }
        if light["updateCards"]?.isTruthy == true { updateProfileCards() }
    }

    private func updateProfileCards() {
        let fill: (CGFloat) -> LoomColor = { [weak self] y in
            (self?.profileBackdrop.profileGradientColor(at: y, sample: "sampleCard") ?? .clear).cgColor
        }
        list.peerInfoUpdateEditCards(contact: isEditingContact, appearance: isEditingContact ? bodyCardAppearance : nil, fill: fill)
        list.peerInfoUpdateCards(appearance: bodyCardAppearance, color: fill)
    }

    func profileColor(at y: CGFloat) -> PlatformColor? { profileCardAppearance.map { _ in profileBackdrop.profileGradientColor(at: y) } }

    private func updateProfileCover() {
        list.setProfileCover(stops: profileCardAppearance.map { _ in profileBackdrop.hexStops }, outerSize: page?.bounds.size ?? initialSize,
                             pattern: showsProfilePattern, nativeLighting: hasProfileLighting)
    }

    func updateLayout() {
        guard let page else { return }
        let reserved = ChatComponentsHooks.detachedWindowReservedWidth(window) - 12
        page.handle("layout", [cardInset, navigationHeaderHeight, navigationOverflow, reserved, Self.navigationHeight].map { .double(Double($0)) } + [.bool(page.navigationController?.hidesBarChrome(of: page) == true)])
        guard case let .record(geometry)? = page.loomView?.value(of: "geometry"), geometry["w"] != nil else { return }
        navigationBar.frame = NSMakeRect(geometry.dimension("x"), geometry.dimension("y"), geometry.dimension("w"), geometry.dimension("h"))
        for key in ["w", "barW"] { navigationBar.set(key, .double(navigationBar.frame.width)) }
        for key in ["h", "barH"] { navigationBar.set(key, .double(navigationBar.frame.height)) }
        navigationBar.updateNow()
        updateProfileCover()
        updateNavigationBackdrop()
        updateBotProfileWidgetViewport(height: geometry.dimension("contentH"))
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
        guard let item = profileIdentityItem, item.scrollHost === list, item.canPinProfileIdentity else {
            page?.loomView?.dispatch("clearIdentity", [])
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
        guard let pageClient = page?.loomView, pageClient.dispatch("placeIdentity", [
            .double(listFrame.midX), .double(navigation.minX), navigationBar.frame(ofElement: "navigation.back").map { .double($0.maxX) } ?? .null,
            .double(navigationBar.actionsLeadingEdge ?? navigation.width), paneTop.map { .double($0) } ?? .null, .bool(animated), .double(listFrame.minX)
        ]), case let .record(identity)? = pageClient.value(of: "identity") else { return false }
        return list.placePinnedHeaderIdentity(
            item, top: rowTop,
            navigation: navigation.offsetBy(dx: -listFrame.minX, dy: -listFrame.minY),
            availableWidth: identity.dimension("available"), titleX: identity["titleX"]?.asDouble.map { CGFloat($0) }, colored: profileCardAppearance != nil, visible: profileOwnsNavigationTitle,
            mediaSubtitle: identity["media"]?.isTruthy == true ? pane?.controller.profileSubtitle : nil,
            fadeSubtitle: identity["fade"]?.isTruthy == true, animateSubtitle: animated
        )
    }

    private func updateNavigationBackdrop() {
        guard let pageClient = page?.loomView, case let .record(geometry)? = pageClient.value(of: "geometry"), let cover = geometry["cover"] else { return }
        guard cover.isTruthy, pageClient.dispatch("navigationEffect", [cover, .bool(Platform.current.glass.blurEnabled)]),
              case let .record(edge)? = pageClient.value(of: "edge") else { return list.setNavigationCover(cover) }
        let background = Value.string(PeerInfoLoomRowsItem.hex(profileColor(at: geometry.dimension("sampleY")) ?? theme.colors.listBackground))
        list.setNavigationCover(cover, edge: edge, background: background)
    }

    private(set) var cardInset: CGFloat = 0

    func setCard(inset: CGFloat, cornerRadius: CGFloat, animated: Bool) {
        guard cardInset != inset || list.screen?.view.layer?.cornerRadius != cornerRadius else { return }
        cardInset = inset
        list.setCardRadius(cornerRadius)
        if let listView = list.screen?.view, let layer = listView.layer {
            let previous = layer.cornerRadius
            layer.cornerRadius = cornerRadius
            if #available(macOS 10.15, *) { layer.cornerCurve = .continuous }
            if animated, previous != cornerRadius,
               let motion = list.screen?.loomView, motion.handle("cardCorner", [.double(Double(previous)), .double(Double(cornerRadius))]) {
                motion.mirrorKeyframes(of: "page.card-corner", onto: listView)
            }
        }
        updateLayout()
    }

    func updateBotProfileWidgetViewport(height: CGFloat) {
        guard cardInset > 0, height > 0 else { return }
        list.firstRowValue { $0 as? PeerInfoBotProfileWidgetRow }?.updateViewport(height: height)
    }

    func updateNavigationOverflow(_ overflow: CGFloat, headerHeight: CGFloat) {
        guard navigationOverflow != overflow || navigationHeaderHeight != headerHeight else { return }
        navigationHeaderHeight = headerHeight
        navigationOverflow = overflow
        updateLayout()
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
        guard let pageClient = page?.loomView, pageClient.dispatch("scrollBackdrop", [
            alpha, .bool(state == .pageIn), .double(expandedPhotoScroll), .bool(animated)
        ]), case let .record(shade)? = pageClient.value(of: "shade") else { return }
        if shade["refresh"]?.isTruthy == true { updateNavigationBackdrop() }
        list.setNavigationShade(.record(shade))
    }
}

public final class PeerInfoSession<Context: AccountContextProtocol>: LoomPageBackend {
    let context: Context
    public private(set) weak var page: LoomScreenController?
    let surface: PeerInfoView<Context>
    private var window: HandlerWindow? { page?.window }
    private var bounds: NSRect { page?.bounds ?? .zero }
    var navigationController: LoomNavigationHost? { sidebarClose == nil ? page?.navigationController : page?.navigationController?.navigationController }
    private var analyticsContext: AnalyticsContext?
    let sidebarClose: (() -> Void)?
    private var attached = false, editable = false
    func isLoaded() -> Bool { page?.isLoaded() == true }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _: LoomAppDataAccountBackend) -> Bool {
        guard case let .pickAvatar(kind, videoTitle) = action.fields else { return false }
        AppActions.perform(.featurePickAccountAvatar, context, (call, kind, videoTitle ?? ""))
        return true
    }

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
        let media: LoomNativeControlFactory = { [weak self] element, _ in self?.surface.slot(element.style.image) }
        guard let page = LoomScreens.controller("peerinfo.root", context: context, state: ["pushedManagement": .bool(pushedManagement)], native: ["media": media]) as? LoomScreenController else { return LoomScreenHost() }
        self.page = page
        page.sizingSection = surface.list.screen
        _ = page.hostObject("peerinfo.root") { self }
        _ = page.hostObject("page") { self }
        page.isEmbeddedPage = true
        page.analyticsContext = analyticsContext
        page.analyticsScreen = threadInfo != nil ? .peerInfoTopic : (initialState == .Edit ? .peerInfoManage : .peerInfo)
        page.analyticsPeer = AnalyticsValues.PeerType(peer: peer, accountPeerId: context.peerId)
        page.hostedAgentPeerID = peerId.toInt64()
        page.hostedNavigationBackdrop = surface.pushBackdrop.screen.map { LoomDocumentModalView.HostedControl(view: $0.view) }
        page.hostedTransitionLock = { [weak list = surface.list] in list?.isDynamicContentLocked = $0 }
        page.hostedNavigation = { [weak self] _ in self?.mediaController?.navigationController = self?.navigationController }
        page.hostedHeaderOffset = { [weak self] overflow, _ in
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
                self.surface.updateLayout()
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
                guard let event = Platform.current.input.currentEvent else { return }
                _ = self.showBotProfileWidgetMenu(event)
            default: break
            }
        }
        return page
    }

    public enum Source {
        case none
        case reaction(EngineMessage.Id)
    }
    
    public let peerId:EnginePeer.Id
    public let peer: EngineRawPeer

    private let arguments:Promise<PeerInfoArguments<Context>> = Promise()
    
    let peerView:Atomic<EngineRawPeerView?> = Atomic(value: nil)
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
    private let mediaPeerId: EnginePeer.Id
    private var didCreateMediaController = false, didStartMediaLoad = false, didScheduleMediaLoad = false
    private var isProfileActive = false
    private let mediaTabsPromise = Promise<PeerMediaTabsData>()
    
    private let revenueContext: StarsRevenueStatsContext?
    private let tonRevenueContext: StarsRevenueStatsContext?
    
    private let starGiftsProfile: ProfileGiftsContext?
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
    private var navigationSample: PlatformColor?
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
        guard let page, isLoaded(), let pageClient = page.loomView else { return }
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
        guard pageClient.dispatch("controls", [.bool(state == .Edit), .bool(editable && !headerActions), .bool(botProfileHasWidget), compact && chat ? .string(peer.isChannel ? "channel" : "group") : .null]),
              pageClient.dispatch("navigationBar", [
                .string(page.navigationBackKind), .string(page.navigationBackLabel), .string(page.barTitle ?? ""), .string(page.barStatus ?? ""),
                child ?? .null, .bool(pill != nil), .bool(mediaController?.isProfileBlockVisible == true), .bool(surface.hasProfileIdentity)
              ]), case let .record(navigation)? = pageClient.value(of: "navigation"), let bar = navigation["bar"] else { return }
        var slots = NavigationBarSlots()
        slots.trailing = source?.barSlots.trailing
        switch navigation["center"]?.asString {
        case "widget": slots.center = pill
        case "child": slots.center = source?.barSlots.center
        default: break
        }
        surface.setNavigationBar(bar, slots: slots, profileOwnsTitle: navigation["owns"]?.isTruthy == true)
    }

    public static func push(navigation: LoomNavigationHost, context: Context, peerId: EnginePeer.Id, threadInfo: ThreadInfo? = nil, stories: PeerExpiringStoryListContext? = nil, source: Source = .none, animated: Bool = true, mediaMode: PeerMediaCollectionMode? = nil, shake: Bool = true, starGiftsProfile: ProfileGiftsContext? = nil, albumId: Int32? = nil, initialState: ViewControllerState = .Normal, analyticsContext: AnalyticsContext? = nil) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let lifetime = origin.beginPresentation()
        defer { lifetime.end() }

        guard !context.isFrozen else { context.freezeAlert(); return }
        let directory = LoomSkinHost.token("profileMediaList", screen: "peerinfo.root") == 1
        func profileThread(for peer: EngineRawPeer) -> ThreadInfo? {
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
        let opened = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId), TelegramEngine.EngineData.Item.Peer.MainPeer(id: peerId)) |> mapToSignal { own, main -> Signal<EngineRawPeer?, NoError> in
            guard let mainPeer = main?._asPeer() else { return .single(nil) }
            guard let channel = mainPeer as? TelegramChannel, channel.isMonoForum, !channel.groupAccess.canManageDirect else { return .single((own?._asPeer() as? TelegramSecretChat) ?? mainPeer) }
            guard let broadcastId = channel.linkedMonoforumId else { return .single(nil) }
            return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: broadcastId)) |> map { $0?._asPeer() }
        }
        _ = origin.preservingPresentation(opened |> deliverOnMainQueue).start(next: { peer in
            guard let peer, peer.restrictionText(context.contentSettings) == nil else { return }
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
    private var loomEditFocusToRestore: (arguments: PeerInfoArguments<Context>, session: Int, field: PeerInfoEditFieldId, origin: PeerInfoEditFocusOrigin)?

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

    public init(context: Context, peer: EngineRawPeer, threadInfo: ThreadInfo? = nil, stories: PeerExpiringStoryListContext? = nil, source: Source = .none, mediaMode: PeerMediaCollectionMode? = nil, starGiftsProfile: ProfileGiftsContext? = nil, albumId: Int32? = nil, linkedBotChannelId: EnginePeer.Id? = nil, initialState: ViewControllerState = .Normal, analyticsContext: AnalyticsContext? = nil, sidebarClose: (() -> Void)? = nil) {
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
        self.starGiftsProfile = starGiftsProfile ?? (peerId.namespace == Namespaces.Peer.CloudGroup && linkedBotChannelId == nil ? nil : ProfileGiftsContext(account: context.account, peerId: peerId))
        self.stories = (peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudChannel) ? (stories ?? .init(account: context.account, peerId: peerId)) : nil

        let revenue = peerInfoRevenueAccess(peer)
        self.revenueContext = revenue.stars ? StarsRevenueStatsContext(account: context.account, peerId: peerId, ton: false) : nil
        self.tonRevenueContext = revenue.ton ? StarsRevenueStatsContext(account: context.account, peerId: peerId, ton: true) : nil
        self.savedMuicProfile = (peer.isUser && !peer.isBot) ? .init(account: context.account, peerId: peerId) : nil
        self.mediaPeerId = linkedBotChannelId ?? peerId
        self.context = context
        surface = PeerInfoView(frame: .zero, environment: (context as? LoomUIContextProviding)?.loomUI)
        self.analyticsContext = origin
        if (peer.isGroup || peer.isSupergroup), threadInfo == nil, mediaMode == nil, LoomSkinHost.token("profileMediaList", screen: "peerinfo.root") == 1 {
            let list = ProfileMemberList(context: context, peerId: peerId, origin: origin, editing: .single(false), colors: .single(nil))
            surface.list.sidebarMembers = (list, { list.images = $0 }, list.present)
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
            arguments.followPhotoUpload()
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
        let submit: (PlatformInputEvent) -> KeyHandlerResult = { [weak self] _ in self?.returnKeyAction() ?? .rejected }
        window?.set(.Return, nil, with: self, priority: .high, submit)
        window?.set(.Return, [.command], with: self, priority: .high, submit)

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

        _ = (combineLatest(context.diceCache.animationEffect(for: emoji) |> take(1), yearStickers) |> deliverOnMainQueue).startStandalone(next: { [weak item, weak self] values, yearStickers in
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
        LoomShareArtwork.preload(context.engine, peer: EnginePeer(peer))
        if !pushedManagement && initialState == .Edit && state != .Edit { update(with: initialState) }
    }


    public func returnKeyAction() -> KeyHandlerResult {
        if let currentEvent = Platform.current.input.currentEvent, state == .Edit, InterfaceRules.checkSendingAbility(for: currentEvent) {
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
        var gradient: [PlatformColor]?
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

        withoutLayerActions {
            view.setProfileGradient(gradient, editingContact: editingContact)
            mediaController?.library.setProfileAppearance(view.bodyCardAppearance)
            updateNavigationGlassTint()
            if mediaIsEmbedded { mediaController?.setProfileBlockVisible(isPinned) }
        }
    }

    private func updateNavigationGlassTint() {
        let view = surface
        let expandedPhoto = view.list.firstRow(of: PeerInfoProfileHeader<Context>.self)?.isAvatarExpanded == true
        let sample = view.profileColor(at: view.navigationBar.frame.midY)?.sRGB
        guard expandedPhoto != navigationPhoto || sample != navigationSample else { return }
        guard page?.loomView?.dispatch("glassTint", [.bool(expandedPhoto), sample.map(PeerInfoHeaderInk.rgba) ?? .null]) == true else { return }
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
        guard let screen = LoomScreens.controller("peerinfo.media", context: context,
            state: ["peerId": .int(Int(mediaPeerId.toInt64())), "isBot": .bool(peer.isBot), "profile": true],
            native: ["thread": threadInfo as Any, "mode": mediaMode as Any, "analytics": analyticsContext as Any, "gifts": starGiftsProfile as Any]) as? LoomScreenController,
              let library: PeerMediaPages<Context> = screen.hostObject("peerinfo.media") else { return nil }
        let block: PeerMediaLoomProfileBlock<Context>? = PeerMediaLoomProfileBlock(screen: screen, library: library)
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
            if let source = self.navigationBarSource { self.surface.navigationBar.performHeaderAction(id, navigation: true) { source.performNavigationBarAction(id) } } else { self.page?.handle("action", [.string(id)]) }
        }
        argumentsAction.add(appearanceSignal.start(next: { [weak self] _ in
            self?.surface.navigationBar.update(context: NavigationBarStyle.context())
            self?.requestUpdateBars()
        }))
        syncProfileNavigationBar()

        _userArguments.openedFromChat = isChat(navigationController?.controller, with: peerId)
        argumentsAction.add((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.BusinessHours(id: peerId)) |> map { $0 != nil }
            |> distinctUntilChanged |> mapToSignal { $0 ? clockMinutes() : .complete() } |> deliverOnMainQueue).start(next: { [weak self] minute in
                self?._userArguments.updateState { $0.businessHoursMinute = minute }
            }))
        surface.updateScrollState(scrollState, animated: false)
        if threadInfo == nil, state == .Normal { requestUpdateCenterBar() }
        page?.clipsContent = false
        surface.list.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false) { [weak self] _ in
            self?.updateProfileAppearance()
            self?.updateProfileScrollState(animated: true)
        })

        if peer.isChannel {
            _ = context.engine.peers.requestRecommendedChannels(peerId: peerId, forceUpdate: true).startStandalone()
        } else if peer.isBot {
            _ = context.engine.peers.requestRecommendedBots(peerId: peerId, forceUpdate: true).startStandalone()
        }

        let previousEntries = Atomic<[AppearanceWrapperEntry<PeerInfoEntry>]?>(value: nil)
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

        let transition: Signal<(EngineRawPeerView, PeerInfoTransition, MessageHistoryThreadData?, EnginePeer?), NoError> = arguments.get() |> mapToSignal { arguments in
            let managed = (arguments.peer as? TelegramChannel)?.groupAccess.canCreateInviteLink == true ? arguments as? PeerInfoManagedArguments<Context> : nil
            let inviteLinksCount = managed?.linksManager.effectiveCount ?? .single(0)
            let joinRequestsCount = managed.map { $0.requestManager.state |> map { Int32($0.waitingCount) } } ?? .single(0)

            let availableReactions: Signal<AvailableReactions?, NoError> = context.reactions.stateValue
            let globalNotificationSettings = context.engine.profileNotificationSettings()
            let threadData: Signal<MessageHistoryThreadData?, NoError>
            let threadPeer: Signal<EnginePeer?, NoError>
            if let threadId {
                threadData = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.ThreadData(id: peerId, threadId: threadId))
                threadPeer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: EnginePeer.Id(threadId)))
            } else {
                threadData = .single(nil)
                threadPeer = .single(nil)
            }

            return combineLatest(queue: prepareQueue, context.account.viewTracker.peerView(peerId, updateData: true), arguments.statePromise, appearanceSignal, mediaTabsData, mediaReady, inviteLinksCount, joinRequestsCount, availableReactions, threadData, threadPeer, storiesSignal, personalChannelSignal, revenueState, tonRevenueState, webAppPermissionsState(engine: context.engine, peerId: peerId) |> map { $0?.location?.isAllowed }, savedMuicProfileState, globalNotificationSettings)
            |> mapToQueue { view, state, appearance, mediaTabsData, _, inviteLinksCount, joinRequestsCount, availableReactions, threadData, threadPeer, stories, personalChannel, revenueState, tonRevenueState, webAppLocationAllowed, savedMuicProfileState, globalNotificationSettings -> Signal<(EngineRawPeerView, PeerInfoTransition, MessageHistoryThreadData?, EnginePeer?), NoError> in
                let isEditing = (state as? UserInfoState)?.editingState != nil || (state as? PeerInfoManagedState)?.editingState != nil
                let entries = peerInfoEntries(view: view, threadData: threadData, threadPeer: threadPeer, arguments: arguments, mediaTabsData: mediaTabsData, inviteLinksCount: inviteLinksCount, joinRequestsCount: joinRequestsCount, availableReactions: availableReactions, source: source, stories: stories, personalChannel: personalChannel, revenueState: revenueState, tonRevenueState: tonRevenueState, webAppLocationAllowed: webAppLocationAllowed, savedMuicProfileState: savedMuicProfileState, globalNotificationSettings: globalNotificationSettings)
                    .map { entry in
                        var entry = entry
                        entry.isEditing = isEditing
                        return AppearanceWrapperEntry(entry: entry, appearance: appearance)
                    }
                let previous = previousEntries.swap(entries)
                return prepareEntries(from: previous, to: entries, initialSize: initialSize.modify { $0 }, animated: previous != nil)
                    |> runOn(onMainQueue.swap(false) ? .mainQueue() : prepareQueue)
                    |> map { (view, $0, threadData, threadPeer) }
            } |> deliverOnMainQueue
        }

        var scrollToMedia = false
        disposable.set(transition.start(next: { [weak self] peerView, transition, threadData, threadPeer in
            guard let self else { return }
            if self.peerView.swap(peerView)?.cachedData == nil, self.state != .Edit, self.pushedManagement || self.initialState == .Edit && !(self.peer is TelegramUser) { self.update(with: .Edit) }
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
                self.page?.unsavedInput = { [weak self, weak arguments] in self?.peerView.with { $0 }.flatMap { arguments?.hasEdits(mainPeer: peerViewMainPeer($0), cachedData: $0.cachedData) } == true }
            }
            let updateState = arguments.updateEditable(state == .Edit, mainPeer: peerViewMainPeer(peerView), cachedData: peerView.cachedData, controller: self)
            let table = self.surface.list
            if !updateState, state == .Normal, let item = self.loomEditItem(session: arguments.loomEditSession), item.editSession?.refusedField != nil {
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

    func loomEditSaveFailureHandler(_ arguments: PeerInfoArguments<Context>) -> (() -> Void)? {
        guard state == .Edit, let session = loomEditItem(session: arguments.loomEditSession)?.editSession, session.hasMountedLoom else { return nil }
        let id = session.id, focusedField = surface.list.peerInfoFocusedEditField
        return { [weak self, weak arguments] in
            DispatchQueue.main.async { [weak self, weak arguments] in
                guard let self, let arguments, let submission = arguments.loomEditSession(matching: id),
                      submission.finishSubmission() else { return }
                guard self.canEditProfile, self.pushedManagement || self.state == .Normal, self.peerView.with({ $0 }).map({ arguments.hasEdits(mainPeer: peerViewMainPeer($0), cachedData: $0.cachedData) }) == true else { return arguments.updateInfoState { $0 } }
                arguments.beginLoomEditSession()
                if let focusedField, let origin = submission.focusOriginAfterRelease {
                    self.loomEditFocusToRestore = (arguments, arguments.loomEditSession, focusedField, origin)
                }
                self.state = .Edit
                arguments.updateInfoState { $0 }
            }
        }
    }

    private func restoreLoomEditFocus() {
        guard let target = loomEditFocusToRestore else { return }
        guard state == .Edit, target.arguments.loomEditSession == target.session else { loomEditFocusToRestore = nil; return }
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
        guard let window = surface.list.window,
              surface.list.peerInfoEditInputViews.contains(where: window.hasFocus(in:)), window.makeFirstResponder(nil) else { return }
        session.focusOriginAfterRelease = PeerInfoEditFocusOrigin(window)
    }


    public func escapeKeyAction() -> KeyHandlerResult {
        if state == .Edit {
            if page?.asksBeforeLeaving(then: { [weak self] in if self?.state == .Edit { _ = self?.escapeKeyAction() } }) == true { return .invoked }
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

    static func present(digits files: [TelegramMediaFile], account: Account, from row: LoomView, over presenter: LoomView) {
        guard !files.isEmpty, let window = presenter.window, let document = try? source.bundledDocument() else { return }
        let ids = files.indices.map { "birthday:digit:\($0)" }
        let digits = Dictionary(uniqueKeysWithValues: zip(ids, files.map { file in
            let sticker = InlineStickerItemLayer(account: account, file: file, size: NSMakeSize(digitSize, digitSize))
            return (sticker: sticker, layer: LoomHostedArtwork(sticker, playsMedia: false))
        }))
        guard let overlay = presenter.presentWindowOverlay(document, layers: { digits[$0.style.image]?.layer }) else { return }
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

func isChat(_ screen: LoomScreenHost?, with peerId: EnginePeer.Id) -> Bool { chatSession(screen).map { $0.chatLocation.peerId == peerId && $0.chatLocation.threadId == nil } ?? false }
func openChatSearch(_ screen: LoomScreenHost?) {
    let chat = chatSession(screen)?.chatInteraction
    chat?.update { $0.updatedSearchMode(.init(inSearch: true)) }
    chat?.focusSearch()
}

func clockMinutes(every interval: Double = 5, now: @escaping () -> Date = Date.init) -> Signal<Int, NoError> {
    return Signal<Int, NoError> { subscriber in
        let tick = { subscriber.putNext(Int(now().timeIntervalSince1970 / 60)) }
        tick()
        let timer = SwiftSignalKit.Timer(timeout: interval, repeat: true, completion: tick, queue: .mainQueue())
        timer.start()
        return ActionDisposable { timer.invalidate() }
    } |> distinctUntilChanged
}
