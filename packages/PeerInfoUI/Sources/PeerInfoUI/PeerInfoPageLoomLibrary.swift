import Cocoa
import CoreMedia
import HostedRows
import TGUIKit
import LoomCore
import LoomUI
import InputDataUI
import TelegramContext
import ShortPeerRow
import LoomTelegram
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import InputTextView
import Localization

final class PeerInfoLoomPage: View, PeerInfoScrollHost, HostedRowOwner {
    static let source = LoomScreenSource.bundled(id: "peer.info.page", bundle: .module)
    static let rowPrefix = "peerinfo-row:"
    static let mediaPaneTopInset: CGFloat = 64

    private(set) var screen: LoomScreenController?
    private var profileVisible = false

    private var items: [HostedRowItem] = []
    private var keys: [AnyHashable: Int] = [:]
    private var stableIds: [Int: AnyHashable] = [:]
    private var nextKey = 0
    private var tops: [CGFloat] = []
    private let rowViews = NSMapTable<NSString, HostedRowView>.strongToWeakObjects()
    private var listeners: [TableScrollListener] = []
    private var loadMore: (() -> Void)?
    private var liveObservers: [Int: (PeerInfoLiveScrollPhase) -> Void] = [:]
    private var viewportObservers: [Int: () -> Void] = [:]
    private var nextObserver = 0
    private var loomObservers: (live: Int, scroll: Int)?
    private var lastOffset: CGFloat?
    private var publishedWidth: CGFloat = 0
    fileprivate weak var mediaPane: PeerInfoPageMediaPaneControl?
    private(set) var liveScrolling = false
    private var cards: [Int: PeerInfoPageCard] = [:]
    private let cardText = LoomHostText(limit: .max, costLimit: .max, keepsTextForRegistration: true)
    lazy var headerIdentity = PeerInfoPageHeaderIdentity(registry: cardText)
    private var pendingInlineHeaderIdentity: Value = .null
    private var inlineHeaderIdentityRow: Value = .null
    private var pendingPinnedHeaderIdentity: Value = .null
    private var pinnedHeaderIdentityVisible = true
    private var subtitleSlideSerial: Int?
    private var headerAvatar: Value = .null
    private var headerAvatarKey: PeerInfoHeaderAvatarKey?
    private let headerPhotoImages = PeerInfoLoomActionImages()
    private var headerPhoto: (() -> Void)?
    private lazy var headerPillPresentation = PeerInfoPageHeaderPills(registry: cardText)
    private var headerPills: Value = .list([])
    private var headerTooltip: Value = .null
    private let headerTooltipImages = PeerInfoLoomActionImages()
    private var headerCover: Value = .null
    private var headerTopicCover: Value = .null
    private var headerNavigationCover: Value = .null
    private var coverPattern: PeerInfoPageCoverPattern?
    private var navigationCover: PeerInfoHeaderNavigationControl?
    private var headerUpload: (image: CGImage, key: String)?
    private var headerUploadSerial = 0
    private lazy var headerActions = PeerInfoPageHeaderActions(text: cardText)
    private let cardImages = PeerInfoPageCardImages()
    private var cardAvatars: LoomPeerAvatars?
    private var cardAppearance: PeerInfoCardAppearance?
    private var cardColor: ((CGFloat) -> CGColor)?
    private let cardMenu = MetaDisposable()
    fileprivate var editCards: [Int: PeerInfoPageEditCard] = [:]
    fileprivate var editPush: ((Value) -> Void)?
    fileprivate var editAppearance: PeerInfoCardAppearance?
    fileprivate var editBackdrop: ((CGFloat) -> NSColor)?
    fileprivate var editSpaces: Set<String> = []
    fileprivate var editPalette: PeerInfoRowTheme?
    fileprivate var editRendered: (() -> Void)?
    fileprivate var measuringEdit = false
    fileprivate let noteSuggestions = PeerInfoNoteSuggestions()

    var verticalScrollElasticity: NSScrollView.Elasticity = .none {
        didSet {
            screen?.scrollElasticity = verticalScrollElasticity
        }
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        cardMenu.dispose()
        noteSuggestions.reset()
        if let loomObservers, let view = screen?.loomView {
            view.removeLiveScrollObserver(loomObservers.live)
            view.removeScrollObserver(loomObservers.scroll)
        }
        for item in items where item.owner === self {
            item.owner = nil
        }
    }

    func setProfileVisible(_ visible: Bool) {
        guard profileVisible != visible else { return }
        profileVisible = visible
        guard let screen else { return }
        if visible {
            LoomScreenOverlayHooks.didAppear?(screen)
        } else {
            LoomScreenOverlayHooks.didDisappear?(screen)
        }
    }

    func attach(environment: LoomUIEnvironment, account: AnyObject) {
        guard screen == nil else { return }
        cardImages.cards = { [weak self] in self?.orderedCards ?? [] }
        let media: LoomNativeControlFactory = { [weak self] element, changed in
            guard let self else { return nil }
            return self.makeControl(element, changed: changed)
        }
        let images: PeerInfoPageImages
        if let context = account as? any AccountContextProtocol {
            let avatars = LoomPeerAvatars(account: context.account, fallback: cardImages, placeholderFont: { size in .avatar(size.width == 36 ? 14 : 22) })
            cardAvatars = avatars
            images = PeerInfoPageImages(base: avatars)
        } else {
            images = PeerInfoPageImages(base: cardImages)
        }
        images.header = headerActions.images
        images.headerBadges = headerIdentity.badgeImages
        images.headerSubtitle = headerIdentity.subtitleImages
        images.headerPhoto = headerPhotoImages
        images.headerPills = headerPillPresentation.images
        images.headerTooltip = headerTooltipImages
        images.edit = { [weak self] in self?.orderedEditCards ?? [] }
        let layers: LoomHostedLayerFactory = { [weak self] element in
            guard let self else { return nil }
            if element.style.image == "peerHeader:profilePattern" { return self.coverPattern }
            return self.cardImages.warningLayer(element)
        }
        _ = refreshCards()
        guard let screen = LoomScreens.make(Self.source, environment: cardsEnvironment(environment), account: account, state: ["rows": rowsValue(), "header": headerValue(),
                                                   "inlineHeaderIdentity": pendingInlineHeaderIdentity, "pinnedHeaderIdentity": pendingPinnedHeaderIdentity,
                                                   "pinnedHeaderVisible": .bool(pinnedHeaderIdentityVisible), "headerAvatar": headerAvatar, "headerPills": headerPills, "headerTooltip": headerTooltip,
                                                   "profileBackdrop": headerCover, "navigationBackdrop": headerNavigationCover, "topicBackdrop": headerTopicCover], libraries: cardLibraries(), media: media,
                                            layers: layers, images: images, hostTextRegistry: cardText, aboveNativesInScrolls: true) as? LoomScreenController else {
            NSLog("PeerInfoLoomPage: failed to make peer.info.page")
            return
        }
        screen.isEmbeddedPage = true
        screen.scrollElasticity = verticalScrollElasticity
        screen._frameRect = bounds
        let previousEvent = screen.onEvent
        screen.onEvent = { [weak self] name, args in
            if name == "loadMore" {
                self?.loadMore?()
            } else if name == "headerPill", let key = args.first?.asString {
                self?.headerPillPresentation.tap(key)
            } else if name == "headerPhoto" {
                self?.headerPhoto?()
            } else {
                previousEvent?(name, args)
            }
        }
        screen.onScroll = { [weak self] _, _ in
            self?.didScroll()
        }
        screen.onStateUpdate = { [weak self] in
            self?.editLayoutDidUpdate()
        }
        screen.loadViewIfNeeded()
        screen.view.frame = bounds
        screen.view.autoresizingMask = [.width, .height]
        addSubview(screen.view)
        self.screen = screen
        if profileVisible { LoomScreenOverlayHooks.didAppear?(screen) }
        if let view = screen.loomView {
            view.mediaFollowsScroll = true
            view.liftsContentOverMedia = true
            installCardHooks(view)
            let live = view.addLiveScrollObserver { [weak self] _, started in
                self?.setLiveScrolling(started)
            }
            let scroll = view.addScrollObserver { [weak self, weak view] element in
                guard element === view?.firstScroll() else { return }
                self?.didScroll()
            }
            loomObservers = (live, scroll)
        }
        publish()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        let wasPinned = mediaPane?.isPinned == true
        super.setFrameSize(newSize)
        guard changed else { return }
        if let screenView = screen?.view, screenView.frame != bounds {
            screenView.frame = bounds
        }
        if newSize.width != publishedWidth {
            remeasure(width: newSize.width)
        }
        publish()
        if wasPinned {
            mediaPane?.pin()
        }
        notifyViewport()
    }

    private func remeasure(width: CGFloat) {
        guard width > 0 else { return }
        for item in items {
            _ = item.makeSize(width, oldWidth: item.oldWidth)
        }
        for card in cards.values {
            card.stale = true
        }
        for card in editCards.values {
            card.stale = true
        }
    }

    private func rowsValue() -> Value {
        let viewportWidth = Value.double(Double(bounds.width))
        let backingScale = Value.double(Double(window?.backingScaleFactor ?? System.backingScale))
        return .list(items.map { item in
            let key = key(for: item.stableId)
            var fields: [String: Value] = ["id": .int(key), "media": .string(Self.media(key)), "height": .double(Double(item.height))]
            if let card = cards[key], card.item === item {
                fields["card"] = card.record
                fields["viewportWidth"] = viewportWidth
                fields["backingScale"] = backingScale
                fields["ax"] = card.accessibility
            } else if let card = editCards[key], card.item === item {
                fields["edit"] = card.record
                fields["viewportWidth"] = viewportWidth
                fields["backingScale"] = backingScale
                fields["ax"] = card.accessibility
            } else if type(of: item) == PeerInfoRowItem.self, let spacer = item as? PeerInfoRowItem, spacer.viewType == .separator {
                fields["separator"] = .bool(true)
                fields["clearBackground"] = .bool(spacer.backgroundColor == .clear)
            }
            return .record(fields)
        })
    }

    private func headerValue() -> Value {
        guard let row = items.first, let header = row as? PeerInfoPageHeaderRow else {
            headerActions.clear()
            clearHeaderAvatar()
            publishHeaderPills([])
            setHeaderTooltip(.null, images: [:])
            if headerTopicCover != .null {
                headerTopicCover = .null
                screen?.set("topicBackdrop", .null)
            }
            clearPinnedHeaderIdentity()
            inlineHeaderIdentityRow = .null
            publishInlineHeaderIdentity()
            return .null
        }
        let input = header.headerActions
        let scale = window?.backingScaleFactor ?? System.backingScale
        return .record([
            "media": .string(Self.media(key(for: row.stableId))),
            "height": .double(Double(row.height)),
            "width": .double(Double(bounds.width)),
            "viewportH": .double(Double(bounds.height)),
            "blockWidth": .double(Double(input.width)),
            "scale": .double(Double(scale)),
            "top": .double(Double(input.top)),
            "bodyHeight": .double(Double(input.bodyHeight)),
            "profile": .bool(input.profile),
            "editing": .bool(header.editing),
            "actionsY": .double(Double(input.actionsY)),
            "topicBottom": .double(Double(input.topicBottom)),
            "actions": headerActions.record(input),
        ])
    }

    func setHeaderOverlaysVisible(_ visible: Bool) {
        screen?.set("headerOverlays", .bool(visible))
    }

    func setHeaderTooltip(_ value: Value, images: [String: CGImage]) {
        guard headerTooltip != value else { return }
        headerTooltip = value
        headerTooltipImages.set(images)
        screen?.set("headerTooltip", value)
    }

    func installCover(pattern: CALayer, navigation: View) {
        coverPattern = PeerInfoPageCoverPattern(pattern)
        navigationCover = PeerInfoHeaderNavigationControl(navigation)
    }

    func setProfileCover(gradient: [NSColor]?, outerSize: CGSize, pattern: Bool, nativeLighting: Bool) {
        let next: Value
        if let gradient {
            let colors = PeerInfoHeaderPalette(gradient: gradient).stops
            next = .record([
                "colors": .list([colors.top, colors.middle, colors.edge].map { .string(PeerInfoLoomRowsItem.hex($0)) }),
                "x": .double(Double(frame.minX)), "y": .double(Double(frame.minY)),
                "w": .double(Double(outerSize.width)), "h": .double(Double(outerSize.height)),
                "viewportW": .double(Double(bounds.width)), "viewportH": .double(Double(bounds.height)),
                "pattern": .bool(pattern), "hasPatternLayer": .bool(coverPattern != nil), "nativeLighting": .bool(nativeLighting),
            ])
        } else {
            next = .null
        }
        if next != headerCover {
            headerCover = next
            screen?.set("profileBackdrop", next)
        }
    }

    func setNavigationCover(frame: CGRect) {
        let value = headerCoverFrame(frame, colors: nil)
        if value != headerNavigationCover {
            headerNavigationCover = value
            screen?.set("navigationBackdrop", value)
        }
    }

    func setTopicCover(_ item: HostedRowItem, colors: [NSColor]?, frame: CGRect) {
        guard items.first === item else { return }
        let value = colors.map { headerCoverFrame(frame, colors: $0) } ?? .null
        if value != headerTopicCover {
            headerTopicCover = value
            screen?.set("topicBackdrop", value)
        }
    }

    private func headerCoverFrame(_ frame: CGRect, colors: [NSColor]?) -> Value {
        .record([
            "x": .double(Double(frame.minX)), "y": .double(Double(frame.minY)),
            "w": .double(Double(frame.width)), "h": .double(Double(frame.height)),
            "colors": colors.map { .list($0.map { .string(PeerInfoLoomRowsItem.hex($0)) }) } ?? .null,
        ])
    }

    func setHeaderPills(_ item: HostedRowItem, pills: [PeerInfoPageHeaderPill]) {
        guard items.first === item else { return }
        publishHeaderPills(pills)
    }

    private func publishHeaderPills(_ pills: [PeerInfoPageHeaderPill]) {
        let value = headerPillPresentation.value(pills)
        if headerPills != value {
            headerPills = value
            screen?.set("headerPills", value)
        }
    }

    func clearHeaderAvatar() {
        guard headerAvatar != .null else { return }
        headerAvatar = .null
        headerAvatarKey = nil
        headerPhoto = nil
        headerUpload = nil
        headerPhotoImages.set([:])
        screen?.set("headerAvatar", .null)
    }

    func setHeaderAvatar(_ item: HostedRowItem, frame: CGRect, scale: CGFloat, ring: PeerInfoHeadRingInput,
                         photoDimension: CGFloat, photoRadius: CGFloat, upload: PeerInfoUpdatingPhotoState?, open: @escaping () -> Void) {
        guard items.first === item else { return }
        headerPhoto = photoDimension > 0 ? open : nil
        let key = PeerInfoHeaderAvatarKey(frame: frame, scale: scale, ring: ring, photoDimension: photoDimension, photoRadius: photoRadius,
                                          progress: upload?.progress, image: upload?.image.map(ObjectIdentifier.init))
        guard key != headerAvatarKey else { return }
        headerAvatarKey = key
        if let image = upload?.image {
            if headerUpload?.image !== image {
                headerUploadSerial &+= 1
                let key = PeerInfoLoomActionImages.prefix + "photo:upload:\(headerUploadSerial)"
                headerUpload = (image, key)
                headerPhotoImages.set([key: image])
            }
        } else if headerUpload != nil {
            headerUpload = nil
            headerPhotoImages.set([:])
        }
        func number(_ x: CGFloat) -> Value { .double(Double(x)) }
        let value: Value = .record([
            "x": number(frame.minX), "y": number(frame.minY), "w": number(frame.width), "h": number(frame.height), "scale": number(scale),
            "ring": PeerInfoHeadRingLoomLibrary.record(ring),
            "photo": PeerInfoPhotoEditLoomLibrary.record(dimension: photoDimension, radius: photoRadius, progress: upload?.progress, upload: headerUpload?.key),
        ])
        if headerAvatar != value {
            headerAvatar = value
            screen?.set("headerAvatar", value)
        }
    }

    private var headerBackingScale: CGFloat {
        window?.backingScaleFactor ?? System.backingScale
    }

    func placeInlineHeaderIdentity(_ item: HostedRowItem, top: CGFloat, centerX: CGFloat, nameY: CGFloat, statusY: CGFloat, visible: Bool) {
        guard items.first === item else { return }
        inlineHeaderIdentityRow = visible ? headerIdentity.place(top: top, centerX: centerX, nameY: nameY, statusY: statusY, scale: headerBackingScale).record : .null
        publishInlineHeaderIdentity()
    }

    private func publishInlineHeaderIdentity() {
        var value: Value = .null
        if case var .record(fields) = inlineHeaderIdentityRow, let item = items.first, let top = fields["top"]?.asDouble {
            fields["top"] = .double(top + Double(rectOf(item: item).minY - liveDocumentOffset.y))
            value = .record(fields)
        }
        guard value != pendingInlineHeaderIdentity else { return }
        pendingInlineHeaderIdentity = value
        screen?.set("inlineHeaderIdentity", value)
    }

    func placePinnedHeaderIdentity(_ item: HostedRowItem, top: CGFloat, nameY: CGFloat, statusY: CGFloat, navigation: CGRect, availableWidth: CGFloat,
                                   colored: Bool, visible: Bool, mediaSubtitle: ProfileMediaSubtitle?, subtitleOpacity: CGFloat,
                                   subtitleOffset: CGFloat, animateSubtitle: Bool) -> Bool {
        guard items.first === item else { return false }
        if inlineHeaderIdentityRow != .null {
            inlineHeaderIdentityRow = .null
            publishInlineHeaderIdentity()
        }
        let result = headerIdentity.place(top: top, centerX: bounds.midX, nameY: nameY, statusY: statusY, nav: navigation,
                                          availableWidth: availableWidth, colored: colored, scale: headerBackingScale, media: mediaSubtitle,
                                          subtitleOpacity: subtitleOpacity, subtitleOffset: subtitleOffset, animateSubtitle: animateSubtitle) { [weak self] in
            self?.selectedHeaderSubtitleSnapshot()
        }
        pendingPinnedHeaderIdentity = result.record
        retireHeaderSubtitleSlide(in: result.record)
        screen?.set("pinnedHeaderIdentity", result.record)
        setPinnedHeaderIdentityVisible(visible)
        return result.pinned
    }

    private func selectedHeaderSubtitleSnapshot() -> CGImage? {
        guard let view = screen?.loomView,
              let element = view.element(id: PeerInfoPageHeaderIdentity.statusID), view.hasTextSelection(in: element) else { return nil }
        let id = PeerInfoPageHeaderIdentity.statusID
        let snapshot = (view.interactionView(id: id) as? LoomInteractionView)?.elementSnapshot
        view.clearTextSelection(in: element)
        view.setInteractionHidden(false, id: id)
        return snapshot
    }

    private func retireHeaderSubtitleSlide(in record: Value) {
        guard case let .record(fields) = record, case let .record(slide)? = fields["slide"],
              let serial = slide["serial"]?.asInt else {
            subtitleSlideSerial = nil
            return
        }
        guard serial != subtitleSlideSerial else { return }
        subtitleSlideSerial = serial
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.subtitleSlideSerial == serial, case var .record(fields) = self.pendingPinnedHeaderIdentity else { return }
            self.subtitleSlideSerial = nil
            self.headerIdentity.clearSubtitleSlide()
            fields["slide"] = .null
            self.pendingPinnedHeaderIdentity = .record(fields)
            self.screen?.set("pinnedHeaderIdentity", self.pendingPinnedHeaderIdentity)
        }
    }

    func clearPinnedHeaderIdentity() {
        guard pendingPinnedHeaderIdentity != .null else { return }
        pendingPinnedHeaderIdentity = .null
        subtitleSlideSerial = nil
        headerIdentity.clearSubtitleSlide()
        screen?.set("pinnedHeaderIdentity", .null)
    }

    func setPinnedHeaderIdentityVisible(_ visible: Bool) {
        pinnedHeaderIdentityVisible = visible
        screen?.set("pinnedHeaderVisible", .bool(visible))
    }

    static func media(_ key: Int) -> String {
        rowPrefix + "\(key)"
    }

    private static func key(media: String) -> Int? {
        guard media.hasPrefix(rowPrefix) else { return nil }
        return Int(media.dropFirst(rowPrefix.count))
    }

    private func key(for stableId: AnyHashable) -> Int {
        if let key = keys[stableId] {
            return key
        }
        nextKey += 1
        keys[stableId] = nextKey
        stableIds[nextKey] = stableId
        return nextKey
    }

    private func publish(invalidating changed: Set<String> = []) {
        var top: CGFloat = 0
        tops = items.map { item in
            defer { top += item.height }
            return top
        }
        publishedWidth = bounds.width
        let refreshed = refreshCards()
        let editRefreshed = refreshEditCards()
        guard let screen else { return }
        editPush?(editValue())
        let rows = rowsValue()
        let header = headerValue()
        if screen.loomView?.runtime.handle("updatePage", [rows, header]) != true {
            screen.set("rows", rows)
            screen.set("header", header)
        }
        publishInlineHeaderIdentity()
        if let view = screen.loomView {
            if !changed.isEmpty {
                view.invalidateMedia { changed.contains($0) }
            }
            if editRefreshed {
                applyEditPalette(screen)
            }
            if view.window != nil, view.hasPendingUpdate {
                view.updateNow()
            }
            if !refreshed.isEmpty {
                cardsRendered(refreshed, in: view)
            }
            if !editCards.isEmpty || !editSpaces.isEmpty {
                editCardsRendered(in: view)
            }
            if editCards.isEmpty {
                noteSuggestions.reset()
            }
        }
    }

    private func adopt(_ item: HostedRowItem, at index: Int) {
        item.owner = self
        item._index = index
        let width = bounds.width
        if width > 0 {
            if item.premeasuredWidth != width {
                _ = item.makeSize(width, oldWidth: item.oldWidth)
            }
            item.premeasuredWidth = nil
        }
    }

    func peerInfoMerge(_ transition: PeerInfoTransition) {
        var changed = Set<String>()
        for index in transition.deleted.sorted(by: >) where items.indices.contains(index) {
            let removed = items.remove(at: index)
            if removed.owner === self {
                removed.owner = nil
            }
            if let key = keys.removeValue(forKey: removed.stableId) {
                stableIds[key] = nil
                cards[key] = nil
                editCards[key] = nil
            }
        }
        for (index, item) in transition.inserted {
            let at = min(index, items.count)
            items.insert(item, at: at)
            adopt(item, at: at)
            let key = key(for: item.stableId)
            changed.insert(Self.media(key))
            setCard(item, key: key, animated: false)
        }
        for (index, item) in transition.updated where items.indices.contains(index) {
            let previous = items[index]
            if previous !== item, previous.owner === self {
                previous.owner = nil
            }
            items[index] = item
            adopt(item, at: index)
            let key = key(for: item.stableId)
            changed.insert(Self.media(key))
            setCard(item, key: key, animated: transition.animated)
        }
        for (index, item) in items.enumerated() {
            item._index = index
        }
        let live = Set(items.map(\.stableId))
        keys = keys.filter { live.contains($0.key) }
        stableIds = Dictionary(uniqueKeysWithValues: keys.map { ($0.value, $0.key) })
        let liveKeys = Set(keys.values)
        cards = cards.filter { liveKeys.contains($0.key) }
        editCards = editCards.filter { liveKeys.contains($0.key) }
        publish(invalidating: changed)
        fireScrollListeners()
    }

    func peerInfoSetLoadMore(_ handler: @escaping () -> Void) {
        loadMore = handler
    }

    func peerInfoHostsMediaPane(_ view: NSView) -> Bool {
        return mediaPane?.hosts(view) == true
    }

    func peerInfoUpdateFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: self, frame: frame)
    }

    func peerInfoCancelScrollAnimation() {
        if let view = screen?.loomView, let scroll = view.firstScroll() {
            view.scroll(scroll, toOffset: scroll.scrollOffset.y, animated: false)
        }
    }

    fileprivate func item(media: String) -> HostedRowItem? {
        guard let key = Self.key(media: media), let stableId = stableIds[key] else { return nil }
        return item(stableId: stableId)
    }

    func register(_ row: HostedRowView, media: String) {
        rowViews.setObject(row, forKey: media as NSString)
    }

    private func makeControl(_ element: Element, changed: @escaping (Value) -> Void) -> LoomNativeControl? {
        if element.style.image == "peerHeader:navigationBackdrop" { return navigationCover }
        if let control = headerIdentity.native(element.style.image) {
            return control
        }
        if let control = makeCardControl(element, changed: changed) {
            return control
        }
        guard let item = item(media: element.style.image), !(item is PeerInfoLoomRowsItem), !(item is PeerInfoLoomEditItem) else { return nil }
        if let pane = item as? PeerInfoMediaPaneRow {
            let control = PeerInfoPageMediaPaneControl(page: self, block: pane.controller, size: element.frame.size)
            mediaPane = control
            return control
        }
        return PeerInfoPageRowControl(page: self)
    }

    private func setLiveScrolling(_ started: Bool) {
        liveScrolling = started
        if started {
            mediaPane?.outerLiveScrollStarted()
        }
        let phase: PeerInfoLiveScrollPhase = started ? .began : .ended
        for observer in liveObservers.values {
            observer(phase)
        }
    }

    private func didScroll() {
        let offset = liveDocumentOffset.y
        guard offset != lastOffset else { return }
        lastOffset = offset
        if liveScrolling {
            for observer in liveObservers.values {
                observer(.changed)
            }
        }
        mediaPane?.outerScrolled()
        if inlineHeaderIdentityRow != .null {
            publishInlineHeaderIdentity()
        }
        fireScrollListeners()
        notifyViewport()
        editScrolled()
        enumerateVisibleViews(with: { $0.updateAnimatableContent() }, force: false)
    }

    private func fireScrollListeners() {
        let position = ScrollPosition(NSMakeRect(0, liveDocumentOffset.y + bounds.height, bounds.width, contentHeight), .none)
        for listener in listeners {
            listener.handler(position)
        }
    }

    private func notifyViewport() {
        for observer in viewportObservers.values {
            observer()
        }
    }

    private var scrollElement: Element? {
        screen?.loomView?.firstScroll()
    }

    private var contentHeight: CGFloat {
        tops.last.map { $0 + (items.last?.height ?? 0) } ?? 0
    }

    var peerInfoHostView: NSView { self }
    var peerInfoViewportHeight: CGFloat { bounds.height }
    var peerInfoScrollTop: CGFloat { liveDocumentOffset.y }

    var documentOffset: NSPoint {
        liveDocumentOffset
    }

    var liveDocumentOffset: NSPoint {
        guard let scroll = scrollElement else { return .zero }
        return NSPoint(x: 0, y: scroll.scrollOffset.y - scroll.contentInsetTop)
    }

    var lastItem: HostedRowItem? { items.last }

    override func hitTest(_ point: NSPoint) -> NSView? {
        cardHitTest(super.hitTest(point))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            noteSuggestions.reset()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        var changed = false
        for card in cards.values where card.item.containsCommunity {
            card.stale = true
            changed = true
        }
        for card in editCards.values where card.item.peerRowModels.contains(where: { $0 is PeerInfoLinkedPeerItem }) {
            card.stale = true
            changed = true
        }
        if changed {
            publish()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if !showCardMenu(event, control: false) {
            super.rightMouseDown(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if !showCardMenu(event, control: true) {
            super.mouseDown(with: event)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if let screen {
            screen.pageScrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }

    func addScroll(listener: TableScrollListener) {
        guard !listeners.contains(where: { $0 === listener }) else { return }
        listeners.append(listener)
    }

    func removeScroll(listener: TableScrollListener) {
        listeners.removeAll { $0 === listener }
    }

    func rectOf(item: HostedRowItem) -> NSRect {
        guard let index = items.firstIndex(where: { $0 === item }) else { return .zero }
        return rectOf(index: index)
    }

    func rectOf(index: Int) -> NSRect {
        guard tops.indices.contains(index), items.indices.contains(index) else { return .zero }
        return NSMakeRect(0, tops[index], bounds.width, items[index].height)
    }

    func item(stableId: AnyHashable) -> HostedRowItem? {
        items.first { $0.stableId == stableId }
    }

    func optionalItem(at index: Int) -> HostedRowItem? {
        items.indices.contains(index) ? items[index] : nil
    }

    func enumerateItems(with callback: (HostedRowItem) -> Bool) {
        for item in items {
            if !callback(item) {
                break
            }
        }
    }

    func enumerateVisibleViews(with callback: (HostedRowView) -> Void, force: Bool) {
        for item in items {
            if let key = keys[item.stableId], let view = rowViews.object(forKey: Self.media(key) as NSString), view.window != nil {
                callback(view)
            }
        }
    }

    func peerInfoReload(row: Int, animated: Bool) {
        guard let item = optionalItem(at: row) else { return }
        rowOwnerReload(item, animated: animated, options: .effectFade, presentAsNew: false)
    }

    func peerInfoScroll(to state: TableScrollState, toVisible: Bool, completion: @escaping (Bool) -> Void) {
        guard let view = screen?.loomView else {
            completion(false)
            return
        }
        if view.hasPendingUpdate {
            view.updateNow()
        }
        guard let scroll = scrollElement else {
            completion(false)
            return
        }
        let viewport = bounds.height
        var animated = false
        var target: CGFloat?
        switch state {
        case let .up(value):
            animated = value
            target = 0
        case let .upOffset(value, _):
            animated = value
            target = 0
        case let .down(value):
            animated = value
            target = .greatestFiniteMagnitude
        case let .top(id, _, value, _, inset):
            animated = value
            target = item(stableId: id).map { rectOf(item: $0).minY + inset }
        case let .bottom(id, _, value, _, inset):
            animated = value
            target = item(stableId: id).map { rectOf(item: $0).maxY - viewport + inset }
        case let .center(id, _, value, _, inset):
            animated = value
            target = item(stableId: id).map { rectOf(item: $0).midY - viewport / 2 + inset }
        default:
            target = nil
        }
        guard var y = target else {
            completion(false)
            return
        }
        let maxY = max(0, contentHeight - viewport)
        y = min(max(0, y), maxY)
        if toVisible, case let .top(id, _, _, _, _) = state, let item = item(stableId: id) {
            let rect = rectOf(item: item)
            let current = documentOffset.y
            if rect.minY >= current, rect.maxY <= current + viewport {
                completion(true)
                return
            }
        }
        view.scroll(scroll, toOffset: y + scroll.contentInsetTop, animated: animated, completion: { [weak self] finished in
            self?.didScroll()
            completion(finished)
        })
        didScroll()
    }

    func peerInfoScroll(toY y: CGFloat, animated: Bool) {
        guard animated, let view = screen?.loomView else {
            peerInfoScroll(toY: y)
            return
        }
        if view.hasPendingUpdate {
            view.updateNow()
        }
        guard let scroll = scrollElement else { return }
        let target = min(max(0, y), max(0, contentHeight - bounds.height))
        view.scroll(scroll, toOffset: target + scroll.contentInsetTop, animated: true, completion: { [weak self] _ in
            self?.didScroll()
        })
    }

    func peerInfoScroll(toY y: CGFloat) {
        if let view = screen?.loomView, view.hasPendingUpdate {
            view.updateNow()
        }
        screen?.pageScroll(toY: y)
        didScroll()
    }

    func peerInfoObserveLiveScroll(_ handler: @escaping (PeerInfoLiveScrollPhase) -> Void) -> () -> Void {
        nextObserver += 1
        let id = nextObserver
        liveObservers[id] = handler
        return { [weak self] in self?.liveObservers[id] = nil }
    }

    func peerInfoObserveViewport(_ handler: @escaping () -> Void) -> () -> Void {
        nextObserver += 1
        let id = nextObserver
        viewportObservers[id] = handler
        return { [weak self] in self?.viewportObservers[id] = nil }
    }

    var rowOwnerWidth: CGFloat { bounds.width }

    func rowOwnerVisibleRows() -> NSRange {
        let top = liveDocumentOffset.y
        let bottom = top + bounds.height
        var first = NSNotFound
        var last = -1
        for (index, rowTop) in tops.enumerated() where index < items.count {
            let rowBottom = rowTop + items[index].height
            if rowBottom > top, rowTop < bottom {
                if first == NSNotFound { first = index }
                last = index
            }
        }
        return first == NSNotFound ? NSMakeRange(NSNotFound, 0) : NSMakeRange(first, last - first + 1)
    }

    func rowOwnerRect(of item: HostedRowItem) -> NSRect {
        rectOf(item: item)
    }

    func rowOwnerReload(_ item: HostedRowItem, animated: Bool, options: NSTableView.AnimationOptions, presentAsNew: Bool) {
        guard let key = keys[item.stableId] else { return }
        if item is PeerInfoLoomRowsItem || item is PeerInfoLoomEditItem {
            setCard(item, key: key, animated: animated)
        }
        let media = Self.media(key)
        if let view = rowViews.object(forKey: media as NSString), view.item === item {
            view.set(item: item, animated: animated)
        }
        publish(invalidating: [media])
        fireScrollListeners()
    }

    func rowOwnerNoteHeight(of item: HostedRowItem, animated: Bool) {
        guard let key = keys[item.stableId] else { return }
        cards[key]?.stale = true
        if let card = editCards[key] {
            card.stale = true
            card.needsMeasure = true
        }
        let media = Self.media(key)
        if let view = rowViews.object(forKey: media as NSString), view.item === item {
            view.set(item: item, animated: animated)
        }
        publish(invalidating: [media])
        fireScrollListeners()
        if let view = screen?.loomView, view.window != nil, view.hasPendingUpdate {
            view.updateNow()
        }
    }

    func rowOwnerView(for item: HostedRowItem, makeIfNecessary: Bool) -> HostedRowView? {
        guard let key = keys[item.stableId] else { return nil }
        return rowViews.object(forKey: Self.media(key) as NSString)
    }

    private func rowView(for stableId: AnyHashable) -> HostedRowView? {
        guard let item = item(stableId: stableId), let key = keys[item.stableId],
              let view = rowViews.object(forKey: Self.media(key) as NSString), !NSIsEmptyRect(view.visibleRect) else { return nil }
        return view
    }

    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView? {
        rowView(for: stableId)?.interactionContentView(for: stableId, animateIn: animateIn)
    }

    func interactionControllerDidFinishAnimation(interactive: Bool, for stableId: AnyHashable) {
        rowView(for: stableId)?.interactionControllerDidFinishAnimation(interactive: interactive, innerId: stableId)
    }

    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView) {
        rowView(for: stableId)?.addAccesoryOnCopiedView(innerId: stableId, view: view)
    }

    func videoTimebase(for stableId: AnyHashable) -> CMTimebase? {
        rowView(for: stableId)?.videoTimebase(for: stableId)
    }

    func applyTimebase(for stableId: AnyHashable, timebase: CMTimebase?) {
        rowView(for: stableId)?.applyTimebase(for: stableId, timebase: timebase)
    }
}

extension PeerInfoLoomPage {
    private static let moreGradientSpace = "profileMore"

    fileprivate var orderedCards: [PeerInfoPageCard] {
        items.compactMap { item in keys[item.stableId].flatMap { cards[$0] } }
    }

    private func setCard(_ item: HostedRowItem, key: Int, animated: Bool) {
        if let item = item as? PeerInfoLoomEditItem {
            cards[key] = nil
            if let card = editCards[key] {
                card.set(item)
            } else {
                editCards[key] = PeerInfoPageEditCard(key: key, item: item, registry: cardText)
            }
            return
        }
        editCards[key] = nil
        guard let item = item as? PeerInfoLoomRowsItem else {
            cards[key] = nil
            return
        }
        if let card = cards[key] {
            card.set(item, animated: animated, appearance: cardAppearance, view: screen?.loomView)
        } else {
            let card = PeerInfoPageCard(key: key, item: item, registry: cardText)
            _ = item.setAppearance(cardAppearance)
            cards[key] = card
        }
    }

    private func refreshCards() -> [PeerInfoPageCard] {
        let scale = window?.backingScaleFactor ?? System.backingScale
        let view = screen?.loomView
        var refreshed: [PeerInfoPageCard] = []
        for card in orderedCards where card.stale || card.width != card.item.blockWidth {
            card.refresh(scale: scale, view: view)
            refreshed.append(card)
        }
        if !refreshed.isEmpty {
            cardAvatars?.update(orderedCards.compactMap(\.item.avatarPeer))
        }
        return refreshed
    }

    private func cardsRendered(_ refreshed: [PeerInfoPageCard], in view: LoomView) {
        for card in refreshed {
            if let row = card.item.addressOnlyRow, let address = card.addressOnlyView(in: view) {
                address.update(row, appearance: card.item.appearance)
            }
            if let exit = card.takeZoneExit() {
                if let layer = view.element(id: "zone-exit:\(exit.rowID):\(exit.id)")?.renderObject as? CALayer {
                    layer.animateAlpha(from: 1, to: 0, duration: 0.2, timingFunction: .easeOut, removeOnCompletion: false) { [weak self, weak card] _ in
                        guard let self, let card, card.finishZoneExit(exit.id) else { return }
                        self.publish()
                    }
                } else if card.finishZoneExit(exit.id) {
                    DispatchQueue.main.async { [weak self] in self?.publish() }
                }
            }
        }
        applyCardGradients()
    }

    func peerInfoUpdateCards(appearance: PeerInfoCardAppearance?, color: @escaping (CGFloat) -> CGColor) {
        let changed = cardAppearance != appearance
        cardAppearance = appearance
        cardColor = appearance == nil ? nil : color
        if changed {
            var any = false
            for card in cards.values where card.setAppearance(appearance) {
                any = true
            }
            if any {
                publish()
                return
            }
        }
        applyCardGradients()
    }

    private func cardElement(_ card: PeerInfoPageCard, in view: LoomView) -> Element? {
        view.element(id: Self.media(card.key))
    }

    private func applyCardGradients() {
        guard let view = screen?.loomView else { return }
        guard let color = cardColor, cardAppearance != nil else {
            view.removeGradientSpace(PeerInfoRowsLoomLibrary.gradientSpace)
            view.removeGradientSpace(Self.moreGradientSpace)
            return
        }
        let visible = orderedCards.compactMap { card in cardElement(card, in: view).map { (card, $0) } }
        guard let offset = visible.lazy.compactMap({ self.gradientOffset($0.0, in: view) }).first else { return }
        view.setGradientSpace(PeerInfoRowsLoomLibrary.gradientSpace, offset: offset, color: color)
        var samples: [(y: CGFloat, color: CGColor)] = []
        for (card, _) in visible {
            if card.item.addressOnlyRow != nil, let address = card.addressOnlyView(in: view) {
                address.updateGradient(spaceY: frame.minY + address.convert(address.bounds, to: self).minY, color: color)
            }
            guard card.item.appearance != nil, card.item.containsInfoText else { continue }
            for index in card.item.rows.indices {
                guard let more = view.element(id: card.item.moreID(index)) else { continue }
                let y = offset + view.rect(of: more).midY
                samples.append((y, color(y)))
            }
        }
        if samples.isEmpty {
            view.removeGradientSpace(Self.moreGradientSpace)
        } else {
            view.setGradientSpace(Self.moreGradientSpace, offset: offset) { y in
                samples.min(by: { abs($0.y - y) < abs($1.y - y) })?.color ?? color(y)
            }
        }
    }

    private func gradientOffset(_ card: PeerInfoPageCard, in view: LoomView) -> CGFloat? {
        guard case let .record(fields) = card.record, let rows = fields["rows"]?.asList else { return nil }
        for row in rows {
            guard case let .record(values) = row, let id = values["id"]?.asString, let element = view.element(id: id),
                  let layer = element.renderObject as? CALayer, layer.superlayer != nil else { continue }
            return frame.minY + view.absoluteFrame(element).minY - view.rect(of: element).minY
        }
        return nil
    }

    private func card(key value: Value?) -> PeerInfoPageCard? {
        guard let ns = value?.text, ns.hasPrefix("c"), let slash = ns.firstIndex(of: "/"),
              let key = Int(ns[ns.index(after: ns.startIndex)..<slash]) else { return nil }
        return cards[key]
    }

    private func card(link: String) -> PeerInfoPageCard? {
        guard link.hasPrefix("c"), let slash = link.firstIndex(of: "/"),
              let key = Int(link[link.index(after: link.startIndex)..<slash]) else { return nil }
        return cards[key]
    }

    private func cardLibraries() -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.peerRows, LoomTelegramLibraries.peerEdit, LoomTelegramLibraries.peerActions, LoomTelegramLibraries.peerIdentity])
        headerActions.install(in: libraries)
        libraries.implementAction("peerIdentity.perform") { [weak self] args, _ in
            guard let action = args.first?.asString else { return }
            let origin = action == "badge" ? self?.screen?.loomView?.interactionView(id: "peerHeader:identity:right") : nil
            self?.headerIdentity.perform(action, source: origin)
        }
        libraries.linkValue = { [weak self] value in
            guard let self else { return nil }
            if let card = self.card(link: value) {
                return card.item.linkValue(value)
            }
            return self.orderedEditCards.lazy.compactMap { $0.item.linkValue(value) }.first
        }
        installEditLibrary(libraries)
        libraries.implementAction("peerRows.link") { [weak self] args, call in
            guard let value = args.first?.text, let card = self?.card(link: value) else { return }
            card.item.link(value, control: call.origin as? NSView)
        }
        libraries.implementAction("peerRows.button") { [weak self] args, call in
            guard let index = args.first?.asInt, let kind = args.dropFirst().first?.text,
                  let card = self?.card(key: args.dropFirst(2).first) else { return }
            if kind == "accessibilityPress" {
                _ = card.item.accessibilityPerformPress()
            } else {
                card.item.button(index, kind: kind, control: call.origin as? NSView)
            }
        }
        return libraries
    }

    private func cardsEnvironment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
        var language = ObjectIdentifier(appAppearance.language)
        return base.derived { [weak self] in
            let currentLanguage = ObjectIdentifier(appAppearance.language)
            var context = language == currentLanguage ? base.refreshTheme() : base.refresh()
            language = currentLanguage
            PeerInfoPageHeaderActions.registerFonts(in: &context)
            let image = context.theme.images
            context.theme.images = { PeerInfoActionText.valueBackgroundImage($0) ?? image?($0) }
            let textMenu = context.textMenu
            context.textMenu = { [weak self] view, request in
                if self?.openHeaderIdentityMenu(request, in: view) != true, self?.openSectionMenu(request, in: view) != true, self?.openEditFooterMenu(request, in: view) != true {
                    textMenu?(view, request)
                }
            }
            self?.editEnvironment(&context)
            let copyAttributedText = context.copyAttributedText
            context.copyAttributedText = { [weak self] text in
                if let self, let loom = self.screen?.loomView {
                    if let name = loom.element(id: PeerInfoPageHeaderIdentity.nameID), loom.hasTextSelection(in: name),
                       let interactions = self.headerIdentity.nameInteractions {
                        return interactions.copy?() == true || interactions.copyAttributedString(text)
                    }
                    for card in self.orderedCards {
                        if let row = card.item.selectedInfoRow(in: loom), row.copySelection(text) { return true }
                    }
                }
                return copyAttributedText?(text) ?? false
            }
            return context
        }
    }

    private func installCardHooks(_ view: LoomView) {
        view.originalTextForCopy = { [weak self] element in
            guard let self else { return nil }
            if let text = self.headerIdentity.text(for: element.style.id) { return text }
            for card in self.orderedCards {
                if let row = card.item.infoRow(forTextID: element.style.id) { return row.displayedValueText }
            }
            return nil
        }
        view.textSelectionColor = { element in
            element.style.id.hasPrefix(PeerInfoPageHeaderIdentity.prefix) ? presentation.colors.selectText.cgColor : nil
        }
        view.preservesTextSelectionOnPress = { selection, target in
            selection.style.id == PeerInfoPageCard.birthdayTextID && target.style.id == PeerInfoPageCard.birthdayGiftID
        }
        view.usesWindowPointerForPressTarget = { $0.style.id == PeerInfoPageCard.birthdayGiftID }
        view.preservesPointerFocus = { [weak self, weak view] point in
            guard let view else { return false }
            if let gift = view.element(id: PeerInfoPageCard.birthdayGiftID), view.rect(of: gift).contains(point) {
                return true
            }
            return self?.keepsFocus(at: point, in: view) == true
        }
        view.selectionOnlyTextMenu = { [weak self] element in
            guard let self else { return false }
            let id = element.style.id
            return id.hasPrefix("section-text:") || id.contains(PeerInfoLoomPage.editFooterTextID) || self.orderedCards.contains { $0.item.locationAddressID == id }
        }
    }

    private func cardHit(at windowPoint: NSPoint) -> (card: PeerInfoPageCard, local: NSPoint)? {
        guard let view = screen?.loomView else { return nil }
        let point = view.convert(windowPoint, from: nil)
        for card in orderedCards {
            guard let element = cardElement(card, in: view) else { continue }
            let frame = view.absoluteFrame(element)
            guard frame.contains(point) else { continue }
            let x = floorToScreenPixels(window?.backingScaleFactor ?? System.backingScale, (frame.width - card.width) / 2)
            return (card, NSPoint(x: point.x - frame.minX - x, y: point.y - frame.minY))
        }
        return nil
    }

    private func openHeaderIdentityMenu(_ request: LoomTextMenu, in view: LoomView) -> Bool {
        let point = view.convert(request.event.locationInWindow, from: nil)
        let name = view.element(id: PeerInfoPageHeaderIdentity.nameID)
        let onName = name.map { view.rect(of: $0).contains(point) } == true
        let onStatus = view.element(id: PeerInfoPageHeaderIdentity.statusID).map { view.rect(of: $0).contains(point) } == true
        guard onName || onStatus else { return false }
        let interactions = onName ? headerIdentity.nameInteractions : nil
        let selected = view.selectedText
        guard onName || selected != nil else { return false }
        let attributed = view.selectedAttributedText
        let menu = ContextMenu()
        menu.addItem(ContextMenuItem(L.text.copy, handler: { [weak view] in
            guard interactions?.copy?() != true, let selected else { return }
            if let attributed, interactions?.copyAttributedString(attributed) == true { return }
            if view?.copyText?(selected) != true {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(selected, forType: .string)
            }
        }, itemImage: TextView.context_copy_animation))
        if let text = selected ?? headerIdentity.text(for: PeerInfoPageHeaderIdentity.nameID)?.string,
           let window = window as? Window, let translate = interactions?.translate?(text, window) {
            menu.addItem(translate)
        }
        AppMenu.show(menu: menu, event: request.event, for: view)
        return true
    }

    private func openSectionMenu(_ request: LoomTextMenu, in view: LoomView) -> Bool {
        guard request.selectionOnly, let hit = cardHit(at: request.event.locationInWindow) else { return false }
        let item = hit.card.item
        guard let index = item.rowIndex(atY: hit.local.y), let row = item.rows[index] as? PeerInfoSectionTextItem else { return false }
        let selection = hit.card.text.selectedSectionText(row, index: index, proposed: request.selectionRange)
        let executor = LinkHooks.shared.globalLinkExecutor()
        let linkValue = request.link.flatMap(item.linkValue).flatMap { $0 is TextViewFormattedDateData ? nil : $0 }
        let resolved = linkValue.flatMap(executor.resolveLink)
        let copy = LoomTextMenu(event: request.event, text: selection?.text.string ?? "", link: linkValue == nil ? nil : request.link,
                                attributedText: selection?.text, linkValue: linkValue, linkText: request.linkText,
                                selectionRange: selection?.range, selectionOnly: resolved == nil)
        var items = view.textMenuItems(copy)
        if resolved == nil, let window = view.window as? Window,
           let translate = executor.translate?(selection?.text.string ?? row.source.string, window) {
            items.append(translate)
        }
        view.showMenu(items)
        return true
    }

    private func hasBirthdaySelectionMenu(at windowPoint: NSPoint) -> Bool {
        guard let loom = screen?.loomView, let element = loom.element(id: PeerInfoPageCard.birthdayTextID),
              loom.hasTextSelection(in: element) else { return false }
        return loom.rect(of: element).contains(loom.convert(windowPoint, from: nil))
    }

    fileprivate func cardHitTest(_ hit: NSView?) -> NSView? {
        guard let event = NSApp.currentEvent, let hit, hit !== self, let screenView = screen?.view, hit.isDescendant(of: screenView) else { return hit }
        if hit is PeerInfoAddressOnlyView { return hit }
        guard event.type == .leftMouseDown || event.type == .rightMouseDown else { return hit }
        if hit === screen?.loomView, hitsEditFooterPadding(event.locationInWindow) { return self }
        guard let target = cardHit(at: event.locationInWindow) else { return hit }
        let item = target.card.item
        if event.type == .leftMouseDown, let index = item.rowIndex(atY: target.local.y), item.addressOnlyRow(at: index) != nil {
            return self
        }
        let controlClick = event.type == .leftMouseDown && event.clickCount == 1 && event.modifierFlags.contains(.control)
        if event.type == .rightMouseDown || controlClick {
            if item.isBirthdayRow(atY: target.local.y) {
                if !hasBirthdaySelectionMenu(at: event.locationInWindow) { return self }
            } else if (event.type == .rightMouseDown || item.warningRow != nil), !item.usesInlineMenu(atY: target.local.y) {
                return self
            }
        }
        return hit
    }

    fileprivate func showCardMenu(_ event: NSEvent, control: Bool) -> Bool {
        guard !control || (event.clickCount == 1 && event.modifierFlags.contains(.control)),
              let target = cardHit(at: event.locationInWindow) else { return false }
        peerInfoShowMenu(for: target.card.item, event: event)
        return true
    }

    func peerInfoShowMenu(for item: HostedRowItem, event: NSEvent) {
        guard let target = cardHit(at: event.locationInWindow), target.card.item === item else {
            rowView(for: item.stableId)?.showContextMenu(event)
            return
        }
        cardMenu.set((item.menuItems(in: target.local) |> deliverOnMainQueue |> take(1)).start(next: { [weak self, weak item] items in
            guard let self, let item, !items.isEmpty else { return }
            let menu = ContextMenu(presentation: item.menuPresentation)
            for entry in items {
                menu.addItem(entry)
            }
            AppMenu.show(menu: menu, event: event, for: self)
        }))
    }

    private func makeCardControl(_ element: Element, changed: @escaping (Value) -> Void) -> LoomNativeControl? {
        let name = element.style.image
        let addressPrefix = "peerRows:addressOnly:"
        let owner: PeerInfoPageCard?
        if name.hasPrefix(addressPrefix), let index = Int(name.dropFirst(addressPrefix.count)) {
            owner = orderedCards.first { $0.item.addressOnlyRow(at: index) != nil }
        } else if name.hasPrefix(PeerInfoLoomRowsImages.personalChannelStatusPrefix) {
            owner = orderedCards.first { card in
                card.item.personalChannelRow.map { PeerInfoLoomRowsImages.personalChannelStatus($0.peer.id) == name } ?? false
            }
        } else {
            return nil
        }
        guard let owner else { return nil }
        return PeerInfoRowsLoomLibrary.media(item: { [weak owner] in owner?.item })(element, changed)
    }
}

extension PeerInfoLoomPage {
    static let editFooterTextID = "footerText:a"
    private static let editSpacePrefix = "peerEdit:"

    fileprivate var orderedEditCards: [PeerInfoPageEditCard] {
        items.compactMap { item in keys[item.stableId].flatMap { editCards[$0] } }
    }

    private var fieldEditCard: PeerInfoPageEditCard? {
        orderedEditCards.first { !$0.item.isStandaloneFooter && !$0.item.expectedFields.isEmpty }
    }

    private var editSession: PeerInfoEditSession? {
        orderedEditCards.lazy.compactMap(\.item.editSession).first
    }

    fileprivate func refreshEditCards() -> Bool {
        let scale = window?.backingScaleFactor ?? System.backingScale
        let coloured = editAppearance != nil
        var refreshed = false
        for card in orderedEditCards where card.stale || card.width != card.blockWidth || card.coloured != coloured || card.themeChanged() {
            card.refresh(scale: scale, coloured: coloured)
            card.needsMeasure = true
            refreshed = true
        }
        return refreshed
    }

    fileprivate func editValue() -> Value {
        let cards = orderedEditCards
        guard !cards.isEmpty else { return .null }
        return .record(["cards": .list(cards.map { card in
            .record(["session": .int(card.item.session), "fieldGroups": .list(card.fieldGroups)])
        })])
    }

    fileprivate func applyEditPalette(_ screen: LoomScreenController) {
        let palette = fieldEditCard?.item.contactEditPalette(theme)
        guard palette != editPalette else { return }
        editPalette = palette
        screen.loomView?.update(theme: screen.environment.refreshTheme())
    }

    fileprivate func editEnvironment(_ context: inout LoomUIContext) {
        if let palette = editPalette {
            context.theme.colors["fieldPlaceholder"] = palette.grayTextColor.cgColor
            context.theme.colors["fieldCaret"] = palette.indicatorColor.cgColor
            context.theme.colors["fieldLink"] = palette.accentColor.cgColor
            context.theme.colors["fieldSurface"] = palette.backgroundColor.cgColor
        }
        guard let factory = context.makeNativeControl else { return }
        context.makeNativeControl = { [weak self] element, changed in
            let control = factory(element, changed)
            self?.configureEditInput(control, element: element)
            return control
        }
    }

    private func configureEditInput(_ control: LoomNativeControl?, element: Element) {
        guard let card = fieldEditCard, let editSession = card.item.editSession else { return }
        if let input = control as? LoomMutableTextInput {
            input.allowsTextMutation = { [weak editSession] in
                editSession?.acceptsInput(savingData: false) == true
            }
        } else if element.style.id == card.ns + PeerInfoEditFieldId.note.rawValue, let input = control as? LoomRichInputControl {
            let editing = card.item.editing
            input.allowsContentMutation = { [weak self, weak input] in
                guard let self, let input, let window = self.window,
                      input.view.window === window, let loomView = self.screen?.loomView,
                      input.view.isDescendant(of: loomView) else { return false }
                return editing?.draft() != nil
            }
            input.onInputStateChange = { [weak self] editor, state in
                self?.noteSuggestions.update(editor: editor, state: state) { [weak self, weak editor] in
                    guard let editor else { return nil }
                    return self?.noteSuggestionContext(for: editor)
                }
            }
            input.onResponderChange = { [weak self] editor in
                self?.noteSuggestions.responderDidChange(editor)
            }
        }
    }

    private func noteSuggestionContext(for editor: UITextView) -> PeerInfoNoteSuggestions.Context? {
        guard let card = fieldEditCard, let window, let loomView = screen?.loomView, editor.isDescendant(of: loomView),
              editor.window === window, let content = superview?.superview, content.window === window else { return nil }
        return .init(account: card.item.context, viewport: self, content: content)
    }

    fileprivate func installEditLibrary(_ libraries: LoomLibraries) {
        libraries.implementSource("peerEdit.state") { [weak self] _, _, push in
            self?.editPush = push
            push(self?.editValue() ?? .null)
            return { [weak self] in self?.editPush = nil }
        }
        libraries.implementAction("peerEdit.input") { [weak self] args, _ in
            guard let self, let rawId = args.first?.asString, let id = PeerInfoEditFieldId(rawValue: rawId),
                  let text = args.dropFirst().first?.asString else { return }
            let card = self.orderedEditCards.first { $0.field(id) != nil }
            card?.needsMeasure = true
            card?.item.editing?.input(id: id, text: text, entities: args.dropFirst(2).first)
        }
        libraries.implementAction("peerEdit.tap") { [weak self] args, _ in
            guard let index = args.first?.asInt, let card = self?.editCard(key: args.dropFirst().first) else { return }
            if index < 0 {
                _ = card.item.accessibilityPerformPress()
            } else {
                card.item.tapAction(index)
            }
        }
        libraries.implementAction("peerEdit.link") { [weak self] args, _ in
            guard let value = args.first?.text, let card = self?.editCard(key: args.dropFirst().first) else { return }
            card.item.openLink(value)
        }
    }

    private func editCard(key value: Value?) -> PeerInfoPageEditCard? {
        guard let ns = value?.text else { return nil }
        return editCards.values.first { $0.ns == ns }
    }

    private func elements(_ ids: Set<String>, in view: LoomView) -> [String: Element] {
        guard !ids.isEmpty else { return [:] }
        var found: [String: Element] = [:]
        view.runtime.root.forEachDescendant { element in
            let id = element.style.id
            if !id.isEmpty, ids.contains(id), found[id] == nil {
                found[id] = element
            }
        }
        return found
    }

    private func editBody(_ card: PeerInfoPageEditCard, in view: LoomView) -> Element? {
        if let body = card.body, body.style.id == card.ns + "body", body.parent != nil {
            return body
        }
        card.body = view.element(id: card.ns + "body")
        return card.body
    }

    fileprivate func editCardsRendered(in view: LoomView) {
        measureEditCards(in: view, force: true)
        validateEditCards(in: view)
        applyEditGradients()
        noteSuggestions.updateLayout()
        peerInfoApplyValidationShake()
        editRendered?()
    }

    fileprivate func editLayoutDidUpdate() {
        guard !measuringEdit, let view = screen?.loomView, !editCards.isEmpty else { return }
        if measureEditCards(in: view, force: false) {
            validateEditCards(in: view)
            applyEditGradients()
            noteSuggestions.updateLayout()
            peerInfoApplyValidationShake()
            editRendered?()
        }
    }

    @discardableResult
    private func measureEditCards(in view: LoomView, force: Bool) -> Bool {
        guard !measuringEdit else { return false }
        var changed = false
        var measured = false
        for card in orderedEditCards where force || card.needsMeasure {
            guard let body = editBody(card, in: view) else { continue }
            measured = true
            card.needsMeasure = false
            let height = body.frame.height
            guard height > 0, card.item.contentHeight != height else { continue }
            let previous = card.item.height
            card.item.contentHeight = height
            if previous != height {
                changed = true
            }
        }
        guard changed else { return measured }
        measuringEdit = true
        defer { measuringEdit = false }
        publish()
        fireScrollListeners()
        return true
    }

    private func validateEditCards(in view: LoomView) {
        for card in orderedEditCards where card.validatedItem !== card.item && !card.item.isStandaloneFooter {
            let fields = card.item.expectedFields
            guard !fields.isEmpty else {
                card.validatedItem = card.item
                continue
            }
            let found = elements(Set(fields.map { card.ns + $0.rawValue }), in: view)
            guard fields.allSatisfy({ found[card.ns + $0.rawValue]?.kind == .textField }) else { continue }
            card.validatedItem = card.item
            card.item.editSession?.hasMountedLoom = true
            _ = view.firstTextInputResponder()
        }
    }

    fileprivate func editScrolled() {
        guard !editCards.isEmpty else { return }
        if let view = screen?.loomView, orderedEditCards.contains(where: { $0.needsMeasure }) {
            measureEditCards(in: view, force: false)
        }
        guard editAppearance != nil else { return }
        if editSpaces.count != orderedEditCards.reduce(0, { $0 + $1.backgroundIDs.count }) {
            applyEditGradients()
            return
        }
        guard let session = editSession, !session.usesFullContactGradient else { return }
        session.recordProfileOffset(liveDocumentOffset.y)
        if session.usesFullContactGradient {
            applyEditGradients()
        }
    }

    func peerInfoUpdateEditCards(appearance: PeerInfoCardAppearance?, backdrop: @escaping (CGFloat) -> NSColor) {
        let changed = (editAppearance == nil) != (appearance == nil)
        editAppearance = appearance
        editBackdrop = appearance == nil ? nil : backdrop
        if changed, !editCards.isEmpty {
            publish()
        } else {
            applyEditGradients()
        }
    }

    private func applyEditGradients() {
        guard let view = screen?.loomView else { return }
        guard let appearance = editAppearance, let backdrop = editBackdrop, !editCards.isEmpty else {
            for name in editSpaces {
                view.removeGradientSpace(name)
            }
            editSpaces.removeAll()
            return
        }
        let names = orderedEditCards.flatMap { card in card.backgroundIDs.map { (card.ns + $0, Self.editSpacePrefix + card.ns + $0) } }
        let found = elements(Set(names.map(\.0)), in: view)
        let session = editSession
        if let session, !session.usesFullContactGradient {
            session.recordProfileOffset(liveDocumentOffset.y)
        }
        let full = session?.usesFullContactGradient != false
        var offset: CGFloat?
        for (id, _) in names {
            guard let element = found[id], let layer = element.renderObject as? CALayer, layer.superlayer != nil else { continue }
            offset = frame.minY + view.absoluteFrame(element).minY - view.rect(of: element).minY
            break
        }
        guard let offset else { return }
        var live = Set<String>()
        for (id, name) in names {
            live.insert(name)
            if !full, let element = found[id] {
                let color = appearance.fill(over: backdrop(frame.minY + view.absoluteFrame(element).minY)).cgColor
                view.setGradientSpace(name, offset: 0) { _ in color }
            } else {
                view.setGradientSpace(name, offset: offset) { y in
                    appearance.fill(over: backdrop(y)).cgColor
                }
            }
        }
        for name in editSpaces.subtracting(live) {
            view.removeGradientSpace(name)
        }
        editSpaces = live
    }

    fileprivate func openEditFooterMenu(_ request: LoomTextMenu, in view: LoomView) -> Bool {
        guard request.selectionOnly else { return false }
        let point = view.convert(request.event.locationInWindow, from: nil)
        for card in orderedEditCards where !card.item.footers.isEmpty {
            let ids = Dictionary(uniqueKeysWithValues: card.item.footers.keys.map { (card.ns + Self.editFooterTextID + "\($0)", $0) })
            let found = elements(Set(ids.keys), in: view)
            guard let entry = found.first(where: { view.absoluteFrame($0.value).contains(point) }), let index = ids[entry.key],
                  let footer = card.item.footers[index] else { continue }
            let selection = card.peerText.selectedFooterText(footer, proposed: request.selectionRange)
            let executor = LinkHooks.shared.globalLinkExecutor()
            let linkValue = request.link.flatMap(card.item.linkValue)
            let resolved = linkValue.flatMap(executor.resolveLink)
            let copy = LoomTextMenu(event: request.event, text: selection?.text.string ?? "", link: linkValue == nil ? nil : request.link,
                                    attributedText: selection?.text, linkValue: linkValue, linkText: request.linkText,
                                    selectionRange: selection?.range, selectionOnly: resolved == nil)
            var items = view.textMenuItems(copy)
            if resolved == nil, let window = view.window as? Window,
               let translate = executor.translate?(selection?.text.string ?? footer.source.string, window) {
                items.append(translate)
            }
            view.showMenu(items)
            return true
        }
        return false
    }

    fileprivate func hitsEditFooterPadding(_ windowPoint: NSPoint) -> Bool {
        guard let view = screen?.loomView else { return false }
        let footers = orderedEditCards.flatMap { card in card.item.footers.keys.map { (card.ns + "a\($0)", card.ns + Self.editFooterTextID + "\($0)") } }
        guard !footers.isEmpty else { return false }
        let point = view.convert(windowPoint, from: nil)
        let found = elements(Set(footers.flatMap { [$0.0, $0.1] }), in: view)
        return footers.contains { row, label in
            guard let row = found[row], let label = found[label] else { return false }
            return view.absoluteFrame(row).contains(point) && !view.absoluteFrame(label).contains(point)
        }
    }

    fileprivate func keepsFocus(at point: CGPoint, in view: LoomView) -> Bool {
        orderedCards.contains { card in
            guard !card.item.acceptsLoomFocus, let element = view.element(id: Self.media(card.key)) else { return false }
            return view.absoluteFrame(element).contains(point)
        }
    }

    var peerInfoFocusedEditField: PeerInfoEditFieldId? {
        guard let id = screen?.loomView?.focusedFieldId else { return nil }
        for card in orderedEditCards where id.hasPrefix(card.ns) {
            return PeerInfoEditFieldId(rawValue: String(id.dropFirst(card.ns.count)))
        }
        return nil
    }

    func peerInfoFocusEditField(_ field: PeerInfoEditFieldId, in item: PeerInfoLoomEditItem) -> Bool {
        guard let view = screen?.loomView, let card = orderedEditCards.first(where: { $0.item === item }), let id = card.field(field) else { return false }
        if view.hasPendingUpdate {
            view.updateNow()
        }
        guard let element = view.element(id: id) else { return false }
        var rect = convert(view.absoluteFrame(element), from: view)
        if !bounds.contains(rect) {
            peerInfoReveal(rect, from: self)
            if view.hasPendingUpdate {
                view.updateNow()
            }
            rect = convert(view.absoluteFrame(element), from: view)
        }
        return bounds.intersects(rect) && view.focusField(id: id)
    }

    func peerInfoApplyValidationShake() {
        guard let screen, let view = screen.loomView, window != nil,
              let card = fieldEditCard, card.validatedItem === card.item,
              let editSession = card.item.editSession, editSession.needsValidationShake,
              let field = card.item.requiredField, let id = card.field(field),
              let element = view.element(id: id) else { return }
        guard bounds.intersects(convert(view.absoluteFrame(element), from: view)) else { return }
        editSession.needsValidationShake = false
        if !screen.handle("shake", [.string(id)]) {
            editSession.needsValidationShake = true
        }
    }

    func peerInfoSetEditRendered(_ handler: @escaping () -> Void) {
        editRendered = handler
    }

    var peerInfoEditInputViews: [NSView] {
        guard let view = screen?.loomView else { return [] }
        let ids = Set(orderedEditCards.filter { !$0.item.isStandaloneFooter }.flatMap { card in card.fieldIDs.map { card.ns + $0 } })
        return elements(ids, in: view).values.compactMap { view.nativeView(for: $0) }
    }

    func peerInfoIsEditInput(_ hit: NSView, at windowPoint: NSPoint?) -> Bool {
        guard let view = screen?.loomView, hit.isDescendant(of: view) else { return false }
        if peerInfoEditInputViews.contains(where: { hit.isDescendant(of: $0) }) {
            return true
        }
        guard hit === view, let windowPoint else { return false }
        let point = view.convert(windowPoint, from: nil)
        return orderedEditCards.contains { card in
            guard !card.item.isStandaloneFooter, let body = editBody(card, in: view) else { return false }
            return view.absoluteFrame(body).contains(point)
        }
    }

    func peerInfoEditMorphSource(stableId: AnyHashable) -> NSView? {
        guard let view = screen?.loomView else { return nil }
        for card in orderedEditCards {
            if let id = card.item.actionRowId(stableId: stableId) {
                return view.interactionView(id: card.ns + id)
            }
        }
        return nil
    }
}

private final class PeerInfoPageRowContainer: View {
    override func layout() {
        super.layout()
        for subview in subviews where subview.frame.size != bounds.size {
            subview.frame = bounds
        }
    }
}

private final class PeerInfoPageRowControl: LoomNativeControl {
    private let container = PeerInfoPageRowContainer(frame: .zero)
    private weak var page: PeerInfoLoomPage?
    private var row: HostedRowView?

    var view: NSView { container }

    init(page: PeerInfoLoomPage) {
        self.page = page
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let page, let item = page.item(media: element.style.image) else { return }
        let size = NSMakeSize(element.frame.width, item.height)
        if let row, row.item === item {
            if row.frame.size != size {
                row.frame = size.bounds
            }
            return
        }
        let current: HostedRowView
        if let row, type(of: row) == item.viewClass() {
            current = row
        } else {
            row?.removeFromSuperview()
            guard let cls = item.viewClass() as? HostedRowView.Type else { return }
            current = cls.init(frame: size.bounds)
            container.addSubview(current)
            row = current
        }
        current.frame = size.bounds
        page.register(current, media: element.style.image)
        current.set(item: item, animated: animated && current.item != nil)
        current.needsLayout = true
    }
}

final class PeerInfoPageMediaPaneControl: LoomNativeControl {
    private let paneView: PeerMediaLoomProfileView
    private let paneClipped: Bool
    private weak var page: PeerInfoLoomPage?
    private weak var block: (any PeerMediaProfileBlock)?
    private var appeared = false
    private var attachedPage = false
    private var scrollingInner = false
    private weak var paneItem: HostedRowItem?

    var view: NSView { paneView }

    fileprivate init?(page: PeerInfoLoomPage, block: any PeerMediaProfileBlock, size: NSSize) {
        block.bar = .init(height: 0)
        block._frameRect = NSRect(origin: .zero, size: size)
        block.headerOverflow = PeerInfoLoomPage.mediaPaneTopInset
        guard let view = block.profileBlockView as? PeerMediaLoomProfileView else { return nil }
        self.paneView = view
        self.paneClipped = view.layer?.masksToBounds ?? false
        self.page = page
        self.block = block
        view.autoresizingMask = []
        view.layer?.masksToBounds = true
        block.currentMainPage = { [weak self] table, animated, updated in
            self?.attachPage(table, animated: animated, updated: updated)
        }
        view.paneWindowObserver = (ObjectIdentifier(self), { [weak self] visible in
            guard let self, self.attachedPage else { return }
            self.setAppeared(visible)
        })
    }

    deinit {
        guard paneView.paneWindowObserver?.owner == ObjectIdentifier(self) else { return }
        paneView.paneWindowObserver = nil
        paneView.layer?.masksToBounds = paneClipped
        guard let block else { return }
        block.setAccessibilityHost(nil)
        block.currentMainPage = nil
        block.mainTable?.pageExternalScroll = nil
        if block.isProfileBlockVisible {
            block.setProfileBlockVisible(false)
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let page, let item = page.item(media: element.style.image), let pane = item as? PeerInfoMediaPaneRow,
              let block, block === pane.controller else { return }
        paneItem = item
        paneView.isHidden = !pane.isMediaVisible
        if !attachedPage {
            attachedPage = true
            block.setAccessibilityHost(page)
            block.mainTable?.pageReload()
        }
        setAppeared(paneView.window != nil)
    }

    func hosts(_ view: NSView) -> Bool {
        attachedPage && view === paneView && view.superview != nil
    }

    var isPinned: Bool {
        guard let page, let paneItem, hosts(paneView) else { return false }
        return PeerInfoCardAppearance.tabsArePinned(paneTop: page.rectOf(item: paneItem).minY, scroll: page.liveDocumentOffset.y, navigationBottom: PeerInfoLoomPage.mediaPaneTopInset + 0.5)
    }

    func outerLiveScrollStarted() {
        scrollingInner = false
    }

    private func setAppeared(_ visible: Bool) {
        guard let block, visible != appeared else { return }
        appeared = visible
        if visible {
            block.viewWillAppear(false)
            block.viewDidAppear(false)
        } else {
            block.viewWillDisappear(false)
            block.viewDidDisappear(false)
        }
    }

    func pin(animated: Bool = false) {
        guard let page, let paneItem else { return }
        page.peerInfoScroll(toY: page.rectOf(item: paneItem).minY - PeerInfoLoomPage.mediaPaneTopInset, animated: animated)
    }

    func outerScrolled() {
        guard let table = block?.mainTable else { return }
        if !isPinned, !scrollingInner, table.pageOffset.y != -table.pageInsets.top {
            table.pageScroll(toY: -table.pageInsets.top)
        }
        table.notifyPageScrolled()
    }

    private func attachPage(_ table: PageScrollable?, animated: Bool, updated: Bool) {
        table?.pageElasticity = .none
        if animated {
            if isPinned {
                if !updated {
                    table?.pageScrollToTop(animated: true, completion: { _ in })
                }
            } else if updated {
                DispatchQueue.main.async { [weak self] in
                    self?.pin(animated: true)
                }
            }
        }
        table?.pageExternalScroll = { [weak self, weak table] event in
            guard let self, let page = self.page, let block = self.block else { return false }
            let inner = table.map { $0.pageOffset.y + $0.pageInsets.top } ?? 0
            if self.isPinned || inner > 0 {
                if event.scrollingDeltaY > 0, inner <= 0, !block.unableToHide {
                    self.scrollingInner = false
                    self.pin()
                    page.scrollWheel(with: event)
                    return true
                }
                self.scrollingInner = true
                return false
            }
            self.scrollingInner = false
            page.scrollWheel(with: event)
            return true
        }
    }
}
