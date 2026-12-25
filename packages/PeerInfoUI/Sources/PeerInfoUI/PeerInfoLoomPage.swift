import Foundation
import HostedRows
import FoundationUtils
import LoomCore
import LoomSignalBridge
import LoomUI
import InputDataUI
import TelegramContext
import Postbox
import LoomTelegram
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import InlineStickerLayer
import InputTextView
import InputView
import Localization
import TelegramMediaImages
import PlatformServices

final class PeerInfoLoomPage: InteractionContentViewProtocol, HostedRowOwner {
    weak var profileOwner: AnyObject?
    static let source = LoomScreenSource.bundled(id: "peer.info.page", bundle: .module)
    static let rowPrefix = "peerinfo-row:"
    private(set) var screen: LoomScreenController?
    private var items: [HostedRowItem] = []
    private var keys: [AnyHashable: Int] = [:]
    private var stableIds: [Int: AnyHashable] = [:]
    private var nextKey = 0
    private var tops: [CGFloat] = []
    private var listeners: [TableScrollListener] = []
    private var viewportObservers: [Int: () -> Void] = [:]
    private var nextObserver = 0
    private var loomObservers: (live: Int, scroll: Int)?
    private var lastOffset: CGFloat?
    private var publishedWidth: CGFloat = 0
    fileprivate weak var mediaPane: PeerInfoPageMediaPaneControl?
    private(set) var liveScrolling = false
    private var cardTexts: [Int: PeerInfoProfileRowText] = [:]
    private var cardRecords: [Int: (width: CGFloat, record: Value)] = [:]
    private var cardResize: [Int: (hours: Bool, resize: Value)] = [:]
    private var cardTextValues: [Int: [String: String]] = [:]
    private var staleCards: Set<Int> = []
    private let cardText = LoomHostText(limit: .max, costLimit: .max, keepsTextForRegistration: true)
    static let headerIdentityNameID = "peerHeader:identity:name"
    static let headerIdentityStatusID = "peerHeader:identity:status"
    private var headerSubtitleImages: [String: LoomPixelImage] = [:]
    private var inlineHeaderIdentityRow: Value = .null
    private var pendingPinnedHeaderIdentity: Value = .null
    private var pinnedHeaderIdentityVisible = true
    private(set) var navigationBackdropAlpha: CGFloat = 0
    private var headerFacts: Value = .null
    private var headerPhoto: (() -> Void)?
    var headerGiftEvent: ((String, [Value]) -> Void)?
    var headerAvatarEvent: ((String, [Value]) -> Void)?
    let giftOrbitPlanes = ProfileGiftOrbitPlanes()
    private(set) var headerBinding: PeerInfoHeaderBindingHost?
    private var giftOrbitShown: Value = .bool(false)
    private var headerCover: Value = .null, headerNavigationCover: Value = .null
    private var headerNavigationEdge: Value = .null, headerNavigationBackground: Value = .null, headerNavigationShade: Value = .null
    let coverPattern = PeerInfoPatternMount(source: "peerHeader:profilePattern")
    private var fadingProfilePattern = false
    private var avatarLight: Value = .null, cardRadius: Value = .double(0)
    private var headerUpload: (image: LoomPixelImage, key: String)?
    private var headerUploadSerial = 0
    private lazy var headerActions = PeerInfoPageHeaderActions()
    private let cardImages = PeerInfoLoomRowsImages()
    private var cardAvatars: (any LoomPeerAvatarSource)?
    private var cardAppearance: PeerInfoCardAppearance?
    private var cardColor: ((CGFloat) -> LoomColor)?
    private let cardMenu = MetaDisposable()
    private let rowWorks = PeerInfoWorks()
    fileprivate var editRecords: [Int: (width: CGFloat, coloured: Bool, record: Value)] = [:]
    fileprivate var editSeedKeys: Set<Int> = []
    fileprivate var editNeedsMeasure: Set<Int> = []
    fileprivate var editValidated: [Int: ObjectIdentifier] = [:]
    fileprivate var editThemeKey: ObjectIdentifier?
    fileprivate var editAppearance: PeerInfoCardAppearance?
    fileprivate var editFill: ((CGFloat) -> LoomColor)?
    fileprivate var editSpaces: Set<String> = []
    fileprivate var measuringEdit = false
    private var measuringInfo = false
    fileprivate let noteSuggestions = PeerInfoNoteSuggestions()
    private let initialFrame: NSRect
    private var claimedPointer: (kind: PlatformEventKind, timestamp: TimeInterval)?
    private var swallowsPress = false

    var frame: NSRect { screen?.view.frame ?? initialFrame }
    var bounds: NSRect { NSRect(origin: .zero, size: frame.size) }
    var window: (HandlerWindow & LoomHostWindow)? { screen?.view.hostWindow as? HandlerWindow & LoomHostWindow }
    var visibleRect: NSRect { screen?.view.visibleRect ?? .zero }
    var backingScaleFactor: CGFloat { screen?.view.window?.backingScaleFactor ?? System.backingScale }
    var isDynamicContentLocked = false

    func convert(_ rect: NSRect, from view: LoomView?) -> NSRect {
        screen?.view.convert(rect, from: view) ?? rect
    }

    func convert(_ point: NSPoint, from view: LoomView?) -> NSPoint {
        screen?.view.convert(point, from: view) ?? point
    }

    init(frame frameRect: NSRect) {
        initialFrame = frameRect
        giftOrbitPlanes.onAttach = { [weak self] attached in
            self?.publishState("giftOrbit", .bool(attached), retaining: \.giftOrbitShown)
        }
        giftOrbitPlanes.onAvatarLight = { [weak self] light in
            let rim = light.rim.map { Value.list([$0.minX, $0.minY, $0.width, $0.height].map { .double($0) }) } ?? .null
            self?.publishState("avatarLight", .record(["scale": .double(light.scale), "rim": rim]), retaining: \.avatarLight)
        }
    }

    deinit {
        rowWorks.cancelAll()
        headerActions.cancelPending()
        cardMenu.dispose()
        cardTexts.values.forEach { $0.reset() }
        noteSuggestions.reset()
        headerBinding?.detach()
        if let loomObservers, let view = screen?.loomView {
            view.removeLiveScrollObserver(loomObservers.live)
            view.removeScrollObserver(loomObservers.scroll)
        }
        for item in items where item.owner === self {
            item.owner = nil
        }
    }

    var sidebarMembers: (key: String, bind: (any LoomPeerAvatarSource) -> Void, present: (Value, LoomScreenController?) -> Void)?
    private var directoryImages: PeerMediaTabsImages?
    func attach(environment: LoomUIEnvironment, account: AnyObject) {
        guard screen == nil else { return }
        let media: LoomNativeControlFactory = { [weak self] element, _ in
            self?.rowControl(media: element.style.image, size: element.frame.size)
        }
        var images: LoomImageSource
        if let context = account as? any AccountContextProtocol {
            let avatars = LoomPeerAvatars.make(account: context.account, fallback: cardImages, placeholderFont: { size in .avatar(size.width == 36 ? 14 : 22) })
            sidebarMembers?.bind(avatars)
            cardAvatars = avatars
            images = avatars
        } else {
            images = cardImages
        }
        images = LoomChainedImageSource(.matching { $0.hasPrefix("peerActions:subtitle:") || $0.hasPrefix("peerActions:photo:upload:") }, fallback: images) { [weak self] name, _, _, _, update in
            let image = name.hasPrefix("peerActions:subtitle:") ? self?.headerSubtitleImages[name] : (self?.headerUpload?.key == name ? self?.headerUpload?.image : nil)
            update(image, false)
            return nil
        }
        if let account = (account as? any AccountContextProtocol)?.account, LoomSkinHost.token("profileMediaList", screen: "peerinfo.root") == 1 {
            let source = PeerMediaTabsImages(account: account)
            directoryImages = source
            images = LoomChainedImageSource(.matching { source.handles($0) }, fallback: images, localTransforms: { source.appliesTransforms($0) }) { name, size, scale, _, update in
                source.loadImage(name, size: size, scale: scale, update: update)
            }
        }
        let layers: LoomHostedLayerFactory = { [weak self] element in
            guard let self else { return nil }
            if element.style.image == self.coverPattern.source { return self.coverPattern }
            if let layer = self.headerBinding?.hostedLayer(element) { return layer }
            return self.giftOrbitPlanes.layer(element)
        }
        guard let screen = LoomScreens.make(Self.source, environment: cardsEnvironment(environment), account: account, state: ["memberKey": .string(sidebarMembers?.key ?? ""),
                                                   "inlineHeaderIdentity": inlineHeaderIdentityRow,
                                                   "pinnedHeaderVisible": .bool(pinnedHeaderIdentityVisible),
                                                   "giftOrbit": giftOrbitShown, "avatarLight": avatarLight, "cardRadius": cardRadius, "profileBackdrop": headerCover, "navigationBackdrop": headerNavigationCover,
                                                   "navigationEdge": headerNavigationEdge, "navigationBackground": headerNavigationBackground, "navigationShade": headerNavigationShade], libraries: cardLibraries(), media: media,
                                            layers: layers, images: images, hostTextRegistry: cardText, aboveNativesInScrolls: true) as? LoomScreenController else {
            NSLog("PeerInfoLoomPage: failed to make peer.info.page")
            return
        }
        screen.onPublish = { [weak self] in self?.publish($0) }
        cardImages.agentIcons.screen = screen
        screen.isEmbeddedPage = true
        screen.scrollElasticity = .automatic
        screen._frameRect = initialFrame.size.bounds
        let previousEvent = screen.onEvent
        screen.onEvent = { [weak self] name, args in
            if name == "headerPhoto" {
                self?.headerPhoto?()
            } else if name.hasPrefix("headerAvatar") || name == "headerPill" {
                self?.headerAvatarEvent?(name, args)
            } else if name.hasPrefix("headerGift") {
                self?.headerGiftEvent?(name, args)
            } else if name.hasPrefix("giftOrbit") {
                self?.giftOrbitPlanes.handle(name, args)
            } else if name == "headerOnlineCounts" {
                self?.headerBinding?.applyOnlineCounts(recent: args.first?.asInt.map(Int32.init), total: args.dropFirst().first?.asInt.map(Int32.init))
            } else if name == "profilePatternFaded" {
                self?.removeFadedProfilePattern()
            } else if name == "pinnedSubtitleSlideFinished", let serial = args.first?.asInt {
                self?.releasePinnedSubtitle(serial)
            } else {
                previousEvent?(name, args)
            }
        }
        screen.onScroll = { [weak self] _, _ in
            self?.didScroll()
        }
        screen.onStateUpdate = { [weak self] in
            guard let self, let view = self.screen?.loomView else { return }
            self.measureInfoCards(in: view)
            guard !self.measuringEdit, !self.orderedEditCards.isEmpty else { return }
            self.editCardsRendered(in: view, force: false)
        }
        screen.loadViewIfNeeded()
        screen.view.frame = initialFrame
        screen.view.autoresizingMask = []
        self.screen = screen
        _ = screen.loomView?.runtime.handle("updatePinnedHeader", [pendingPinnedHeaderIdentity])
        if let view = screen.loomView {
            view.mediaFollowsScroll = true
            view.liftsContentOverMedia = true
            installCardHooks(view)
            installHostHooks(view)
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
        if let binding = headerBinding, let item = binding.boundItem {
            binding.update(item, animated: false)
        }
    }

    private var pinsMedia: Bool { mediaPane?.isPinned == true }

    private func frameSizeChanged(_ newSize: NSSize) {
        let wasPinned = pinsMedia
        let widthChanged = newSize.width != publishedWidth
        if widthChanged {
            remeasure(width: newSize.width)
        }
        publish()
        headerBinding?.layout()
        if wasPinned {
            mediaPane?.pin()
        }
        notifyViewport()
    }

    private func remeasure(width: CGFloat) {
        guard width > 0 else { return }
        for item in items {
            _ = item.makeSize(width, oldWidth: item.oldWidth)
            if let key = keys[item.stableId] { staleCards.insert(key) }
        }
    }

    func rowsValue() -> Value {
        return .list(items.map { item in
            let key = key(for: item.stableId)
            var fields: [String: Value] = ["id": .int(key), "height": .double(Double(item.height))]
            if let rows = item as? PeerInfoLoomRowsItem, let entry = cardRecords[key] {
                fields["card"] = entry.record
                fields["ax"] = Self.cardAccessibility(rows)
            } else if let edit = item as? PeerInfoLoomEditItem, let entry = editRecords[key] {
                fields["edit"] = entry.record
                fields["ax"] = Self.editAccessibility(edit)
            } else if let media = item as? PeerMediaBlockRowItem, let directory = media.directory {
                directoryImages?.files = Dictionary(media.previews.map { ($0.file.fileId.id, $0.file) }, uniquingKeysWith: { first, _ in first })
                fields["previews"] = .list(media.previews.map { .string("peerMediaTabs.gift:\($0.file.fileId.id):\($0.id)") })
                fields["directory"] = .record(directory)
            } else if type(of: item) == PeerInfoRowItem.self {
                fields["separator"] = .bool(true)
            } else if item is PeerInfoBotProfileWidgetRow, let label = item.accessibilityLabel {
                fields["label"] = .string(label)
            }
            return .record(fields)
        })
    }

    private func headerValue() -> Value {
        guard let row = items.first, let header = row as? PeerInfoPageHeaderRow else {
            headerActions.clear()
            clearHeaderFacts()
            clearPinnedHeaderIdentity()
            setInlineHeaderIdentity(.null)
            return .null
        }
        let scale = window?.backingScaleFactor ?? System.backingScale
        return .record([
            "media": .string(Self.media(key(for: row.stableId))),
            "height": .double(Double(row.height)),
            "width": .double(Double(bounds.width)),
            "viewportH": .double(Double(bounds.height)),
            "scale": .double(Double(scale)),
            "editing": .bool(header.editing),
            "layout": .record(header.layout),
            "actions": headerActions.record(header),
        ])
    }

    private func publishState(_ slot: String, _ value: Value,
                              retaining cache: ReferenceWritableKeyPath<PeerInfoLoomPage, Value>) {
        guard self[keyPath: cache] != value else { return }
        self[keyPath: cache] = value
        screen?.set(slot, value)
    }

    func updateHeaderPhotoMorph(for item: HostedRowItem, started: Bool) {
        guard items.first === item, let key = keys[item.stableId] else { return }
        _ = screen?.loomView?.runtime.handle("headerPhotoMorph", [.string(Self.media(key)), .bool(started)])
    }

    func showProfilePattern(_ pattern: PeerInfoSpawnEmojiPattern, animated: Bool) {
        guard coverPattern.show(pattern) || fadingProfilePattern else { return }
        fadingProfilePattern = false
        _ = screen?.loomView?.runtime.handle("profilePattern", [.bool(true), animated ? .double(PlatformClock.now) : .null])
    }

    func hideProfilePattern(_ pattern: PeerInfoSpawnEmojiPattern, animated: Bool) {
        guard coverPattern.pattern === pattern else { return }
        fadingProfilePattern = animated && screen?.loomView?.runtime.handle("profilePattern", [.bool(false), .double(PlatformClock.now)]) == true
        if !fadingProfilePattern { coverPattern.show(nil) }
    }

    private func removeFadedProfilePattern() {
        guard fadingProfilePattern else { return }
        fadingProfilePattern = false
        coverPattern.show(nil)
    }

    func setCardRadius(_ radius: CGFloat) { publishState("cardRadius", .double(radius), retaining: \.cardRadius) }

    func setProfileCover(stops: [String]?, outerSize: CGSize, pattern: Bool, nativeLighting: Bool) {
        let next: Value
        if let stops {
            next = .record([
                "colors": .list(stops.map(Value.string)),
                "x": .double(Double(frame.minX)), "y": .double(Double(frame.minY)),
                "w": .double(Double(outerSize.width)), "h": .double(Double(outerSize.height)),
                "viewportW": .double(Double(bounds.width)), "viewportH": .double(Double(bounds.height)),
                "pattern": .bool(pattern), "nativeLighting": .bool(nativeLighting),
            ])
        } else {
            next = .null
        }
        publishState("profileBackdrop", next, retaining: \.headerCover)
    }

    func setNavigationCover(_ value: Value, edge: LoomRecord? = nil, background: Value = .null) {
        publishState("navigationBackdrop", value, retaining: \.headerNavigationCover); publishState("navigationBackground", background, retaining: \.headerNavigationBackground)
        publishState("navigationEdge", edge.map(Value.record) ?? .null, retaining: \.headerNavigationEdge)
    }

    func setNavigationShade(_ value: Value) { publishState("navigationShade", value, retaining: \.headerNavigationShade) }

    static let headerAvatarPictureID = "peerHeader:avatar:picture"
    static let headerExpandedPhotoID = "peerHeader:expandedPhoto"

    func clearHeaderFacts() {
        headerPhoto = nil
        headerUpload = nil
        guard headerFacts != .null else { return }
        headerFacts = .null
        _ = screen?.loomView?.runtime.handle("headerFacts", [.null])
    }

    func setHeaderAvatarPeers(_ item: HostedRowItem, peers: [Peer]) {
        guard items.first === item else { return }
        cardAvatars?.update(peers)
    }

    func setHeaderDropFacts(_ facts: Value) {
        _ = screen?.loomView?.handle("headerDropFacts", [facts])
    }

    var headerAvatarEditable: Bool {
        guard case let .record(avatar)? = screen?.loomView?.runtime.value(of: "headerAvatar") else { return false }
        return avatar["edit"]?.isTruthy == true
    }

    func setHeaderFacts(_ item: HostedRowItem, _ facts: LoomRecord, upload: PeerInfoUpdatingPhotoState?, open: @escaping () -> Void) -> LoomRecord {
        guard items.first === item, let runtime = screen?.loomView?.runtime else { return [:] }
        headerPhoto = open
        if let image = upload?.image {
            if headerUpload?.image !== image {
                headerUploadSerial &+= 1
                headerUpload = (image, "peerActions:photo:upload:\(headerUploadSerial)")
            }
        } else {
            headerUpload = nil
        }
        var fields = facts
        if case var .record(avatar)? = facts["avatar"] {
            avatar["photo"] = .record(["progress": upload.map { .double(Double($0.progress)) } ?? .null,
                                       "upload": headerUpload.map { .string($0.key) } ?? .null])
            fields["avatar"] = .record(avatar)
        }
        let next = Value.record(fields)
        if next != headerFacts {
            headerFacts = next
            _ = runtime.handle("headerFacts", [next])
        }
        guard case let .record(geometry)? = runtime.value(of: "headerGeometry") else { return [:] }
        return geometry
    }

    private var headerBackingScale: CGFloat {
        window?.backingScaleFactor ?? System.backingScale
    }

    private func placeHeaderIdentity(top: CGFloat, centerX: CGFloat, nameTop: CGFloat? = nil, nav: CGRect? = nil, availableWidth: CGFloat? = nil, colored: Bool = false, media: ProfileMediaSubtitle? = nil, fadeSubtitle: Bool = false, animateSubtitle: Bool = false, captureSelection: () -> LoomPixelImage? = { nil }) -> (record: Value, pinned: Bool) {
        guard let runtime = screen?.loomView?.runtime else { return (.null, false) }
        func num(_ x: CGFloat?) -> Value { x.map { .double(Double($0)) } ?? .null }
        let input: LoomRecord = [
            "top": num(top), "cx": num(centerX), "nameTop": num(nameTop), "scale": num(headerBackingScale),
            "nav": nav.map { .record(["y": num($0.minY), "w": num($0.width), "h": num($0.height)]) } ?? .null,
            "availableWidth": num(availableWidth), "colored": .bool(colored),
            "media": media.map { .record(["text": .string($0.text), "size": num($0.size), "tab": $0.tabId.map { .int(Int($0)) } ?? .null, "index": $0.tabIndex.map { .int($0) } ?? .null]) } ?? .null,
            "animate": .bool(animateSubtitle), "fades": .bool(fadeSubtitle), "now": .double(PlatformClock.now),
        ]
        _ = runtime.handle("placeHeaderIdentity", [.record(input)])
        func placed() -> LoomRecord? { if case let .record(result)? = runtime.value(of: "headerIdentityPlaced") { return result }; return nil }
        if let serial = placed()?["capture"]?.asInt {
            let snapshot = captureSelection()
            headerSubtitleImages = snapshot.map { ["peerActions:subtitle:\(serial)": $0] } ?? [:]
            _ = runtime.handle("headerIdentitySnapshot", [.int(serial), .bool(snapshot != nil)])
        }
        guard let result = placed(), let record = result["record"] else { return (.null, false) }
        if let backdrop = result["backdrop"]?.asDouble { navigationBackdropAlpha = CGFloat(backdrop) }
        if result["slideKey"]?.asInt == nil { headerSubtitleImages = [:] }
        return (record, result["pinned"]?.isTruthy == true)
    }

    func placeInlineHeaderIdentity(_ item: HostedRowItem, top: CGFloat, centerX: CGFloat, nameTop: CGFloat, visible: Bool) {
        guard items.first === item else { return }
        let value: Value = visible ? placeHeaderIdentity(top: top, centerX: centerX, nameTop: nameTop).record : .null
        setInlineHeaderIdentity(value)
    }

    private func setInlineHeaderIdentity(_ value: Value) {
        publishState("inlineHeaderIdentity", value, retaining: \.inlineHeaderIdentityRow)
    }

    func placePinnedHeaderIdentity(_ item: HostedRowItem, top: CGFloat, navigation: CGRect, availableWidth: CGFloat,
                                   colored: Bool, visible: Bool, mediaSubtitle: ProfileMediaSubtitle?, fadeSubtitle: Bool, animateSubtitle: Bool) -> Bool {
        guard items.first === item else { return false }
        setInlineHeaderIdentity(.null)
        let result = placeHeaderIdentity(top: top, centerX: bounds.midX, nav: navigation,
                                         availableWidth: availableWidth, colored: colored, media: mediaSubtitle,
                                         fadeSubtitle: fadeSubtitle, animateSubtitle: animateSubtitle) { [weak self] in
            self?.selectedHeaderSubtitleSnapshot()
        }
        pendingPinnedHeaderIdentity = result.record
        _ = screen?.loomView?.runtime.handle("updatePinnedHeader", [result.record])
        setPinnedHeaderIdentityVisible(visible)
        return result.pinned
    }

    private func selectedHeaderSubtitleSnapshot() -> LoomPixelImage? {
        guard let view = screen?.loomView,
              let element = view.element(id: Self.headerIdentityStatusID), view.hasTextSelection(in: element) else { return nil }
        let id = Self.headerIdentityStatusID
        let snapshot = (view.interactionView(id: id) as? LoomInteractionView)?.elementSnapshot
        view.clearTextSelection(in: element)
        view.setInteractionHidden(false, id: id)
        return snapshot
    }

    private func releasePinnedSubtitle(_ serial: Int) {
        guard case var .record(fields) = pendingPinnedHeaderIdentity, case let .record(slide)? = fields["slide"],
              slide["serial"]?.asInt == serial else { return }
        headerSubtitleImages = [:]
        fields["slide"] = .null
        pendingPinnedHeaderIdentity = .record(fields)
    }

    func clearPinnedHeaderIdentity() {
        guard pendingPinnedHeaderIdentity != .null else { return }
        pendingPinnedHeaderIdentity = .null
        headerSubtitleImages = [:]
        _ = screen?.loomView?.runtime.handle("updatePinnedHeader", [.null])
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
        if let key = keys[stableId] { return key }
        nextKey += 1
        keys[stableId] = nextKey
        stableIds[nextKey] = stableId
        return nextKey
    }

    private func publish(invalidating changed: Set<String> = [], pinning: Bool = false) {
        defer { if pinning { mediaPane?.pin() } }
        var top: CGFloat = 0
        tops = items.map { item in
            defer { top += item.height }
            return top
        }
        publishedWidth = bounds.width
        let refreshed = refreshCards()
        guard let screen else { return }
        updateEdit(in: screen)
        _ = screen.loomView?.runtime.handle("updatePage", [rowsValue(), headerValue(), .double(bounds.width), .double(backingScaleFactor)])
        if let view = screen.loomView {
            if !changed.isEmpty {
                view.invalidateMedia { changed.contains($0) }
            }
            if view.window != nil, view.hasPendingUpdate {
                view.updateNow()
            }
            if refreshed { applyCardGradients() }
            measureInfoCards(in: view)
            if !orderedEditCards.isEmpty || !editSpaces.isEmpty {
                editCardsRendered(in: view, force: true)
            }
            if orderedEditCards.isEmpty {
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
        let wasPinned = pinsMedia
        for index in transition.deleted.sorted(by: >) where items.indices.contains(index) {
            let removed = items.remove(at: index)
            if removed.owner === self {
                removed.owner = nil
            }
            if let key = keys.removeValue(forKey: removed.stableId) {
                stableIds[key] = nil
                removeCardState(key)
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
            if previous !== item, let widget = item as? PeerInfoBotProfileWidgetRow, let mounted = previous as? PeerInfoBotProfileWidgetRow {
                widget.adoptWidget(from: mounted)
            }
            let key = key(for: item.stableId)
            changed.insert(Self.media(key))
            setCard(item, previous: previous, key: key, animated: transition.animated)
        }
        for (index, item) in items.enumerated() {
            item._index = index
        }
        let live = Set(items.map(\.stableId))
        keys = keys.filter { live.contains($0.key) }
        stableIds = Dictionary(uniqueKeysWithValues: keys.map { ($0.value, $0.key) })
        let liveKeys = Set(keys.values)
        for key in Set(cardTexts.keys).union(cardRecords.keys).union(editRecords.keys).subtracting(liveKeys) {
            removeCardState(key)
        }
        publish(invalidating: changed, pinning: wasPinned)
        syncHeaderBinding(animated: transition.animated)
        fireScrollListeners()
    }

    private func syncHeaderBinding(animated: Bool) {
        guard let item = items.first, let header = item as? PeerInfoPageHeaderRow else {
            headerBinding?.detach()
            headerBinding = nil
            return
        }
        if let binding = headerBinding, binding.accepts(item) {
            if binding.boundItem !== item {
                binding.update(item, animated: animated && binding.boundItem != nil)
            }
            return
        }
        headerBinding?.detach()
        let binding = header.makeHeaderBinding(page: self)
        headerBinding = binding
        binding.update(item, animated: false)
    }

    private func updateHeaderBinding(_ item: HostedRowItem, animated: Bool) {
        guard let binding = headerBinding, binding.boundItem === item else { return }
        binding.update(item, animated: animated)
    }

    func peerInfoHostsMediaPane(_ view: PlatformHost) -> Bool { mediaPane?.hosts(view) == true }

    func peerInfoCancelScrollAnimation() {
        if let view = screen?.loomView, let scroll = view.firstScroll() {
            view.scroll(scroll, toOffset: scroll.scrollOffset.y, animated: false)
        }
    }

    func item(media: String) -> HostedRowItem? {
        guard let key = Self.key(media: media), let stableId = stableIds[key] else { return nil }
        return item(stableId: stableId)
    }

    func rowControl(media: String, size: NSSize) -> LoomNativeControl? {
        guard let item = item(media: media), !(item is PeerInfoLoomRowsItem), !(item is PeerInfoLoomEditItem) else { return nil }
        if let pane = item as? PeerMediaBlockRowItem {
            let control = PeerInfoPageMediaPaneControl(page: self, block: pane.controller, size: size)
            mediaPane = control
            return control
        }
        return (item as? PeerInfoBotProfileWidgetRow)?.mountWidget()
    }

    private func setLiveScrolling(_ started: Bool) {
        liveScrolling = started
        if started {
            mediaPane?.outerLiveScrollStarted()
        }
    }

    private func didScroll() {
        let offset = liveDocumentOffset.y
        guard offset != lastOffset else { return }
        lastOffset = offset
        mediaPane?.outerScrolled()
        fireScrollListeners()
        notifyViewport()
        editScrolled()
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

    var liveDocumentOffset: NSPoint {
        guard let scroll = scrollElement else { return .zero }
        return NSPoint(x: 0, y: scroll.scrollOffset.y - scroll.contentInsetTop)
    }

    private func installHostHooks(_ view: LoomView) {
        view.onFrameSizeChange = { [weak self] previous, current in
            guard previous != current else { return }
            self?.frameSizeChanged(current)
        }
        view.hostHitTest = { [weak self, weak view] _, resolve in
            let hit = resolve()
            guard let self, let view, let event = Platform.current.input.currentEvent, let hit, hit.isDescendant(of: view), self.claimsPointer(event, onRoot: hit === view) else { return hit }
            self.claimedPointer = (event.kind, event.timestamp)
            return view
        }
        view.onHostSecondaryPointer = { [weak self] event, _ in
            guard let self, let event = event.platformEvent, self.takesClaim(event) else { return false }
            _ = self.showCardMenu(event, control: false)
            return true
        }
        view.onHostPrimaryPointer = { [weak self] event, _ in
            guard let self, let event = event.platformEvent else { return false }
            if event.kind == .mouseDown {
                guard self.takesClaim(event) else { return false }
                self.swallowsPress = true
                _ = self.showCardMenu(event, control: true)
                return true
            }
            guard self.swallowsPress else { return false }
            if event.kind == .mouseUp { self.swallowsPress = false }
            return true
        }
        view.onUnconsumedScrollWheel = { [weak self] event in
            guard let screen = self?.screen, let event = event.platformEvent else { return false }
            screen.pageScrollWheel(with: event)
            return true
        }
        view.onWindowChange = { [weak self] change in
            guard let self else { return }
            switch change {
            case let .attachment(window):
                self.headerBinding?.windowChanged()
                if window == nil {
                    self.noteSuggestions.reset()
                }
            case .backingProperties:
                self.backingPropertiesChanged()
            }
        }
    }

    private func takesClaim(_ event: PlatformInputEvent) -> Bool {
        guard let claim = claimedPointer, claim.kind == event.kind, claim.timestamp == event.timestamp else { return false }
        claimedPointer = nil
        return true
    }

    private func claimsPointer(_ event: PlatformInputEvent, onRoot: Bool) -> Bool {
        guard event.kind == .mouseDown || event.kind == .rightMouseDown else { return false }
        if onRoot, hitsEditFooterPadding(event.locationInWindow) { return true }
        guard let target = cardHit(at: event.locationInWindow) else { return false }
        let item = target.item
        let controlClick = event.kind == .mouseDown && event.clickCount == 1 && event.modifiers.contains(.control)
        guard event.kind == .rightMouseDown || controlClick else { return false }
        if item.isBirthdayRow(atY: target.local.y) {
            return !hasBirthdaySelectionMenu(at: event.locationInWindow)
        }
        return (event.kind == .rightMouseDown || item.warningRow != nil) && !item.usesInlineMenu(atY: target.local.y)
    }

    private func backingPropertiesChanged() {
        headerBinding?.windowChanged()
        var changed = false
        for card in orderedCards where card.item.containsCommunity {
            staleCards.insert(card.key)
            changed = true
        }
        if changed {
            publish()
        }
    }

    func peerInfoScrollWheel(_ event: PlatformInputEvent) {
        screen?.pageScrollWheel(with: event)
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

    func firstRow<Row: HostedRowItem>(of type: Row.Type) -> Row? {
        firstRowValue { $0 as? Row }
    }

    func firstRowValue<Result>(_ transform: (HostedRowItem) -> Result?) -> Result? {
        for item in items {
            if let value = transform(item) { return value }
        }
        return nil
    }

    func enumerateItems(with callback: (HostedRowItem) -> Bool) {
        for item in items {
            if !callback(item) {
                break
            }
        }
    }

    func peerInfoReload(row: Int, animated: Bool) {
        guard items.indices.contains(row) else { return }
        rowOwnerReload(items[row], animated: animated, presentAsNew: false)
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
        case let .top(id, _, value, _, inset):
            animated = value
            target = item(stableId: id).map { rectOf(item: $0).minY + inset }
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
            let current = liveDocumentOffset.y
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

    func rowOwnerReload(_ item: HostedRowItem, animated: Bool, presentAsNew: Bool) {
        guard let key = keys[item.stableId] else { return }
        if item is PeerInfoLoomRowsItem || item is PeerInfoLoomEditItem {
            setCard(item, previous: item, key: key, animated: animated)
        }
        let media = Self.media(key)
        (item as? PeerInfoBotProfileWidgetRow)?.refreshWidget()
        updateHeaderBinding(item, animated: animated)
        publish(invalidating: [media], pinning: pinsMedia)
        fireScrollListeners()
    }

    func rowOwnerNoteHeight(of item: HostedRowItem, animated: Bool) {
        guard let key = keys[item.stableId] else { return }
        staleCards.insert(key)
        if item is PeerInfoLoomEditItem { editNeedsMeasure.insert(key) }
        let media = Self.media(key)
        (item as? PeerInfoBotProfileWidgetRow)?.refreshWidget()
        updateHeaderBinding(item, animated: animated)
        publish(invalidating: [media], pinning: pinsMedia)
        fireScrollListeners()
        if let view = screen?.loomView, view.window != nil, view.hasPendingUpdate {
            view.updateNow()
        }
    }

    func rowOwnerView(for item: HostedRowItem, makeIfNecessary _: Bool) -> HostedRowView? {
        return nil
    }

    private func boundHeader(_ stableId: AnyHashable) -> PeerInfoHeaderBindingHost? {
        guard let binding = headerBinding, let item = binding.boundItem, item.stableId == stableId else { return nil }
        let row = NSRect(x: 0, y: -liveDocumentOffset.y, width: bounds.width, height: item.height)
        return visibleRect.intersection(row).isEmpty ? nil : binding
    }

    func contentInteractionAnchor(for stableId: AnyHashable, animateIn: Bool) -> InteractionContentAnchor? {
        guard let header = boundHeader(stableId) else { return nil }
        return screen?.loomView?.interactionView(id: header.interactionPhoto(animateIn: animateIn)).map(InteractionContentAnchor.init(view:))
    }

    func interactionControllerDidFinishAnimation(interactive _: Bool, for stableId: AnyHashable) {
        boundHeader(stableId)?.interactionFinished()
    }

}

extension PeerInfoLoomPage {
    static func cardNS(_ key: Int) -> String { "c\(key)/" }
    private static let birthdayTextID = "birthday:value"
    private static let birthdayGiftID = "birthday:gift"

    private static func rowAccessibility(_ row: PeerInfoRowItem?) -> Value {
        guard let row else { return .null }
        return .record(["label": row.accessibilityLabel.map(Value.string) ?? .null,
                        "nativeRole": row.accessibilityRole.map { .string($0.rawValue) } ?? .null,
                        "value": row.accessibilityValue.map(Value.string) ?? .null])
    }

    private static func cardAccessibility(_ item: PeerInfoLoomRowsItem) -> Value {
        let warning = item.warningRow, channel = item.personalChannelRow
        return warning == nil && channel == nil ? .null : .record(["warning": rowAccessibility(warning), "personalChannel": rowAccessibility(channel)])
    }

    private static func editAccessibility(_ item: PeerInfoLoomEditItem) -> Value {
        guard let footer = item.footers[0] else { return .null }
        return .record(["rowCount": .int(item.rowCount), "includesChildren": .bool(footer.accessibilityIncludesChildren), "footer": rowAccessibility(footer)])
    }

    private func rowText(for key: Int) -> PeerInfoProfileRowText {
        cardTexts[key] ?? {
            let text = PeerInfoProfileRowText(registry: cardText, prefix: Self.cardNS(key))
            cardTexts[key] = text
            return text
        }()
    }

    private func removeCardState(_ key: Int) {
        cardTexts.removeValue(forKey: key)?.reset()
        cardRecords[key] = nil; cardResize[key] = nil; cardTextValues[key] = nil; staleCards.remove(key)
        editRecords[key] = nil; editSeedKeys.remove(key); editNeedsMeasure.remove(key); editValidated[key] = nil
    }

    fileprivate var orderedCards: [(key: Int, item: PeerInfoLoomRowsItem)] {
        items.compactMap { item in
            guard let rows = item as? PeerInfoLoomRowsItem, let key = keys[item.stableId] else { return nil }
            return (key, rows)
        }
    }

    private func setCard(_ item: HostedRowItem, previous: HostedRowItem? = nil, key: Int, animated: Bool) {
        if let item = item as? PeerInfoLoomEditItem {
            cardRecords[key] = nil
            if let old = previous as? PeerInfoLoomEditItem {
                if old.session != item.session || old.environment !== item.environment || (old.editTheme == nil) != (item.editTheme == nil) {
                    editSeedKeys.insert(key); editValidated[key] = nil
                }
            } else {
                editSeedKeys.insert(key)
            }
            staleCards.insert(key); editNeedsMeasure.insert(key)
            return
        }
        editRecords[key] = nil
        guard let item = item as? PeerInfoLoomRowsItem else { cardRecords[key] = nil; return }
        let ns = Self.cardNS(key)
        if let old = previous as? PeerInfoLoomRowsItem {
            let resize: Value = old.stableId == item.stableId && item.resizeAnchor(previous: old) != nil
                ? .record(["requested": .bool(animated), "duration": .double(HostedRowResizeAnchor.duration)]) : .null
            let animateHours = animated && screen?.loomView?.window != nil && old.stableId == item.stableId && old.hoursRow?.stableId == item.hoursRow?.stableId
            cardResize[key] = (animateHours, resize)
            if old !== item {
                if old.pageKey == ns { old.pageKey = nil }
                item.adoptDocumentHeights(from: old)
            }
        }
        item.pageKey = ns
        _ = item.setAppearance(cardAppearance)
        staleCards.insert(key)
    }

    private func refreshCards() -> Bool {
        let scale = window?.backingScaleFactor ?? System.backingScale
        let view = screen?.loomView
        var refreshed = false
        let all = orderedCards
        for card in all where staleCards.contains(card.key) || cardRecords[card.key]?.width != card.item.blockWidth {
            let text = rowText(for: card.key)
            var value = card.item.record(profileText: text, scale: scale)
            if case var .record(fields) = value {
                let meta = cardResize[card.key]
                if card.item.containsHours { fields["animateHours"] = .bool(meta?.hours == true) }
                if let resize = meta?.resize, resize != .null { fields["resizeAnimation"] = resize }
                value = .record(fields)
            }
            cardRecords[card.key] = (card.item.blockWidth, value)
            staleCards.remove(card.key)
            let next = Dictionary(card.item.rows.enumerated().compactMap { i, m -> (String, String)? in
                guard let row = m as? TextAndLabelItem else { return nil }
                return (card.item.textID(row, index: i), "\(row.stableId.hashValue)|\(row.displayedValue.string)|\(row.isTextSelectable && row.canCopy)")
            }, uniquingKeysWith: { first, _ in first })
            if let view {
                for (id, old) in cardTextValues[card.key] ?? [:] where next[id] != old {
                    if let element = view.element(id: id) { view.clearTextSelection(in: element) }
                }
            }
            cardTextValues[card.key] = next
            refreshed = true
        }
        if refreshed {
            cardImages.update(all.map(\.item))
            cardAvatars?.update(all.compactMap(\.item.avatarPeer))
        }
        return refreshed
    }

    func peerInfoUpdateCards(appearance: PeerInfoCardAppearance?, color: @escaping (CGFloat) -> LoomColor) {
        let changed = cardAppearance != appearance
        cardAppearance = appearance
        cardColor = appearance == nil ? nil : color
        if changed {
            var any = false
            for card in orderedCards where card.item.setAppearance(appearance) {
                staleCards.insert(card.key)
                any = true
            }
            if any { publish(); return }
        }
        applyCardGradients()
    }

    private func applyCardGradients() {
        let space = "profileCard"
        guard let view = screen?.loomView else { return }
        guard let color = cardColor, cardAppearance != nil else { view.removeGradientSpace(space); return }
        let visible = orderedCards.filter { view.element(id: Self.media($0.key)) != nil }
        guard let offset = visible.lazy.compactMap({ self.gradientOffset($0.key, in: view) }).first else { return }
        view.setGradientSpace(space, offset: offset, color: color)
    }

    private func gradientOffset(_ key: Int, in view: LoomView) -> CGFloat? {
        guard case let .record(fields)? = cardRecords[key]?.record, let rows = fields["rows"]?.asList else { return nil }
        for row in rows {
            guard case let .record(values) = row, let id = values["id"]?.asString, let element = view.element(id: id),
                  view.isRendered(element) else { continue }
            return frame.minY + view.absoluteFrame(element).minY - view.rect(of: element).minY
        }
        return nil
    }

    private func card(link: String) -> PeerInfoLoomRowsItem? {
        guard link.hasPrefix("c"), let slash = link.firstIndex(of: "/"),
              let key = Int(link[link.index(after: link.startIndex)..<slash]) else { return nil }
        return orderedCards.first { $0.key == key }?.item
    }

    private func cardLibraries() -> LoomLibraries {
        let libraries = LoomTelegramLibraries.requests { [weak self] name, args, call in
            guard let self else { return call.reply(.null) }
            switch name {
            case "rowPress":
                guard args.count == 3, let index = args[0].asInt, let item = self.card(link: args[2].text) else { return call.reply(.null) }
                self.rowWorks.perform(call) {
                    if args[1].text == "accessibilityPress" {
                        _ = item.accessibilityPerformPress()
                    } else {
                        item.button(index, kind: args[1].text, control: self.screen?.loomView)
                    }
                }
            case "rowWait": self.rowWorks.wait(call, args.first?.asInt)
            default: self.headerActions.request(name, args, call)
            }
        }
        libraries.linkValue = { [weak self] value in
            guard let self else { return nil }
            if let item = self.card(link: value) {
                return item.linkValue(value)
            }
            return self.orderedEditCards.lazy.compactMap { $0.item.linkValue(value) }.first
        }
        return libraries
    }

    private func cardsEnvironment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
        var language = ObjectIdentifier(appAppearance.language)
        return base.derived { [weak self] in
            let currentLanguage = ObjectIdentifier(appAppearance.language)
            var context = language == currentLanguage ? base.refreshTheme() : base.refresh()
            language = currentLanguage
            let textMenu = context.textMenu
            context.textMenu = { [weak self] view, request in
                if self?.openHeaderIdentityMenu(request, in: view) != true, self?.openSectionMenu(request, in: view) != true, self?.openEditFooterMenu(request, in: view) != true {
                    textMenu?(view, request)
                }
            }
            self?.editEnvironment(&context)
            context.copyAttributedText = nil
            context.copyText = { [weak self] text in
                if let self, let view = self.screen?.loomView, let range = view.selectedTextRange {
                    if let name = view.element(id: Self.headerIdentityNameID), view.hasTextSelection(in: name),
                       self.headerBinding?.nameInteractions?.copy?() == true { return true }
                    for card in self.orderedCards {
                        if card.item.copySelection(in: view, range: range, text: text) { return true }
                    }
                    for card in self.orderedEditCards {
                        for (index, footer) in card.item.footers {
                            if let element = view.element(id: card.ns + Self.editFooterTextID + "\(index)"), view.hasTextSelection(in: element),
                               let copy = footer.selectionText(range), copy.text == text {
                                copyToClipboard(copy.state)
                                return true
                            }
                        }
                    }
                }
                Platform.current.pasteboard.copy(text)
                return true
            }
            return context
        }
    }

    private func installCardHooks(_ view: LoomView) {
        view.preservesTextSelectionOnPress = { selection, target in
            selection.style.id == Self.birthdayTextID && target.style.id == Self.birthdayGiftID
        }
        view.usesWindowPointerForPressTarget = { $0.style.id == Self.birthdayGiftID }
        view.preservesPointerFocus = { [weak self, weak view] point in
            guard let view else { return false }
            if let gift = view.element(id: Self.birthdayGiftID), view.rect(of: gift).contains(point) { return true }
            return self?.keepsFocus(at: point, in: view) == true
        }
        view.selectionOnlyTextMenu = { [weak self] element in
            guard let self else { return false }
            let id = element.style.id
            return id.hasPrefix("section-text:") || id.contains(PeerInfoLoomPage.editFooterTextID) || self.orderedCards.contains { $0.item.locationAddressID == id }
        }
    }

    private func cardHit(at windowPoint: NSPoint) -> (key: Int, item: PeerInfoLoomRowsItem, local: NSPoint)? {
        guard let view = screen?.loomView else { return nil }
        let point = view.convert(windowPoint, from: nil)
        for card in orderedCards {
            guard let element = view.element(id: Self.media(card.key)), let body = view.element(id: Self.media(card.key) + "/card") else { continue }
            let frame = view.absoluteFrame(element)
            guard frame.contains(point) else { continue }
            return (card.key, card.item, NSPoint(x: point.x - view.absoluteFrame(body).minX, y: point.y - frame.minY))
        }
        return nil
    }

    private func openHeaderIdentityMenu(_ request: LoomTextMenu, in view: LoomView) -> Bool {
        let point = view.convert(request.event.locationInWindow, from: nil)
        let name = view.element(id: Self.headerIdentityNameID)
        let onName = name.map { view.rect(of: $0).contains(point) } == true
        let onStatus = view.element(id: Self.headerIdentityStatusID).map { view.rect(of: $0).contains(point) } == true
        guard onName || onStatus else { return false }
        let interactions = onName ? headerBinding?.nameInteractions : nil
        let selected = view.selectedText
        guard onName || selected != nil else { return false }
        let text = selected ?? {
            guard case let .record(source)? = view.runtime.value(of: "headerIdentitySource"),
                  case let .record(fields)? = source["text"] else { return nil }
            return fields["title"]?.asString
        }()
        let translation = window.flatMap { window in
            text.flatMap { interactions?.translate?($0, window) }
        }
        let items = LoomMenuHost.copyItems(linkTitle: nil, resolved: false, translation: translation) {
            if let selected, interactions?.copy?() != true { Platform.current.pasteboard.copy(selected) }
        }
        guard let event = request.event.platformEvent else { return false }
        LoomMenuHost.present(items, event: event, for: view)
        return true
    }

    private func openSectionMenu(_ request: LoomTextMenu, in view: LoomView) -> Bool {
        guard let hit = cardHit(at: request.event.locationInWindow), let index = hit.item.rowIndex(atY: hit.local.y) else { return false }
        let item = hit.item
        if let row = item.rows[index] as? TextAndLabelItem { return row.openSelectionMenu(request, in: view) }
        guard request.selectionOnly, let row = item.rows[index] as? PeerInfoSectionTextItem else { return false }
        showSelectionMenu(request, in: view, linkValue: request.link.flatMap(item.linkValue).flatMap { $0 is TextViewFormattedDateData ? nil : $0 },
                          selection: rowText(for: hit.key).selectedText(row, index: index, proposed: request.selectionRange), sourceText: row.text.string)
        return true
    }

    private func showSelectionMenu(_ request: LoomTextMenu, in view: LoomView, linkValue: Any?,
                                   selection: ChatTextCopy?, sourceText: String) {
        let executor: TextViewInteractions = LinkHooks.shared.globalLinkExecutor()
        let resolved = linkValue.flatMap(executor.resolveLink)
        let title = linkValue.map { executor.localizeLinkCopy(executor.makeLinkType(($0, request.linkText ?? ""))) }
        let translation = resolved == nil ? view.hostWindow.flatMap { executor.translate?(selection?.text ?? sourceText, $0) } : nil
        let items = LoomMenuHost.copyItems(linkTitle: title, resolved: resolved != nil, translation: translation) {
            if let resolved { Platform.current.pasteboard.copy(resolved) }
            else if let selection { copyToClipboard(selection.state) }
        }
        view.showMenu(items)
    }

    private func hasBirthdaySelectionMenu(at windowPoint: NSPoint) -> Bool {
        guard let loom = screen?.loomView, let element = loom.element(id: Self.birthdayTextID),
              loom.hasTextSelection(in: element) else { return false }
        return loom.rect(of: element).contains(loom.convert(windowPoint, from: nil))
    }

    fileprivate func showCardMenu(_ event: PlatformInputEvent, control: Bool) -> Bool {
        guard !control || (event.clickCount == 1 && event.modifiers.contains(.control)),
              let target = cardHit(at: event.locationInWindow) else { return false }
        peerInfoShowMenu(for: target.item, event: event)
        return true
    }

    func peerInfoShowMenu(for item: HostedRowItem, event: PlatformInputEvent) {
        guard let target = cardHit(at: event.locationInWindow), target.item === item else { return }
        cardMenu.set((item.menuItems(in: target.local) |> deliverOnMainQueue |> take(1)).start(next: { [weak self, weak item] items in
            guard let self, let item, !items.isEmpty else { return }
            guard let view = self.screen?.loomView else { return }
            LoomMenuHost.present(items, event: event, for: view, presentation: item.menuPresentation)
        }))
    }
}

extension PeerInfoLoomPage {
    static let editFooterTextID = "footerText:a"

    fileprivate var orderedEditCards: [(key: Int, ns: String, item: PeerInfoLoomEditItem)] {
        items.compactMap { item in
            guard let edit = item as? PeerInfoLoomEditItem, let key = keys[item.stableId] else { return nil }
            return (key, Self.cardNS(key), edit)
        }
    }

    private var fieldEditCard: (key: Int, ns: String, item: PeerInfoLoomEditItem)? {
        orderedEditCards.first { !$0.item.isStandaloneFooter && !$0.item.expectedFields.isEmpty }
    }

    private func editFieldID(_ field: PeerInfoEditFieldId, in card: (key: Int, ns: String, item: PeerInfoLoomEditItem)) -> String? {
        card.item.expectedFields.contains(field) ? card.ns + field.rawValue : nil
    }

    private func updateEdit(in screen: LoomScreenController) {
        let cards = orderedEditCards
        let coloured = editAppearance != nil
        let currentTheme = ObjectIdentifier(theme)
        let themeChanged = editThemeKey != nil && editThemeKey != currentTheme
        if !cards.isEmpty { editThemeKey = currentTheme }
        var records: [Value] = []
        for card in cards {
            let width = PeerInfoCardAppearance.cardWidth(for: card.item.width)
            let cached = editRecords[card.key]
            if staleCards.contains(card.key) || cached == nil || cached?.width != width || cached?.coloured != coloured || themeChanged {
                cardAvatars?.update(card.item.avatarPeers)
                var value = card.item.record(peerText: rowText(for: card.key), seedFromDraft: editSeedKeys.remove(card.key) != nil)
                if case var .record(fields) = value {
                    fields["key"] = .string(card.ns); fields["width"] = .double(Double(width)); fields["coloured"] = .bool(coloured)
                    value = .record(fields)
                }
                editRecords[card.key] = (width, coloured, value)
                staleCards.remove(card.key)
                editNeedsMeasure.insert(card.key)
            }
            records.append(editRecords[card.key]?.record ?? .null)
        }
        let session = cards.lazy.compactMap(\.item.editSession).first
        _ = screen.loomView?.runtime.handle("updateEdit", [cards.isEmpty ? .null : .record([
            "session": session.map { .int($0.id) } ?? .null, "saving": .bool(session?.hasPendingLoomSubmission == true),
            "themeChanged": .bool(themeChanged), "cards": .list(records)
        ])])
    }

    fileprivate func editEnvironment(_ context: inout LoomUIContext) {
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

    private func noteSuggestionContext(for editor: InputEditingSession) -> PeerInfoNoteSuggestions.Context? {
        guard let card = fieldEditCard, let window, let loomView = screen?.loomView, editor.scrollView.isDescendant(of: loomView),
              editor.scrollView.window === window, let content = screen?.view.superview?.superview, content.window === window else { return nil }
        return .init(account: card.item.context, viewport: self, content: content)
    }

    private func publish(_ value: Value) {
        guard case let .list(command) = value, let name = command.first?.asString else { return }
        let args = Array(command.dropFirst())
        switch name {
        case "sidebarMember": sidebarMembers?.present(.list(args), screen)
        case "openMediaDirectory":
            if args.count == 2, let mode = args[1].asInt { (item(media: args[0].text) as? PeerMediaBlockRowItem)?.openDirectory?(mode) }
        case "moreOpened": headerActions.menuOpened(args)
        case "sharing": headerActions.sharing(args)
        case "identity":
            if let action = args.first?.asString { headerBinding?.performIdentityAction(action) }
        case "openLink":
            if let link = args.first?.text { card(link: link)?.link(link, control: screen?.loomView) }
        case "editInput":
            guard let rawId = args.first?.asString, let id = PeerInfoEditFieldId(rawValue: rawId),
                  let text = args.dropFirst().first?.asString else { return }
            if let card = self.orderedEditCards.first(where: { self.editFieldID(id, in: $0) != nil }) {
                editNeedsMeasure.insert(card.key)
                card.item.editing?.input(id: id, text: text, entities: args.dropFirst(2).first)
            }
        case "editTap":
            guard let index = args.first?.asInt, args.count > 1, let card = editCard(key: args[1].text) else { return }
            if index < 0 { _ = card.item.accessibilityPerformPress() } else { card.item.tapAction(index) }
        case "editLink":
            guard let value = args.first?.text, args.count > 1, let card = editCard(key: args[1].text) else { return }
            card.item.openLink(value)
        default: break
        }
    }

    private func editCard(key ns: String) -> (key: Int, ns: String, item: PeerInfoLoomEditItem)? {
        orderedEditCards.first { $0.ns == ns }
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

    private func measureInfoCards(in view: LoomView) {
        guard !measuringInfo else { return }
        var changed = false
        for card in orderedCards where card.item.containsInfoText { changed = card.item.readDocumentHeights { view.element(id: $0) } || changed }
        guard changed else { return }
        measuringInfo = true; defer { measuringInfo = false }
        publish(); fireScrollListeners()
    }

    private func editCardsRendered(in view: LoomView, force: Bool) {
        guard measureEditCards(in: view, force: force) || force else { return }
        validateEditCards(in: view); applyEditGradients(); noteSuggestions.updateLayout(); peerInfoApplyValidationShake()
    }

    @discardableResult
    private func measureEditCards(in view: LoomView, force: Bool) -> Bool {
        guard !measuringEdit else { return false }
        var changed = false, measured = false
        for card in orderedEditCards where force || editNeedsMeasure.contains(card.key) {
            guard let body = view.element(id: card.ns + "body") else { continue }
            measured = true
            editNeedsMeasure.remove(card.key)
            let height = body.frame.height
            guard height > 0, card.item.contentHeight != height else { continue }
            let previous = card.item.height
            card.item.contentHeight = height
            if previous != height { changed = true }
        }
        guard changed else { return measured }
        measuringEdit = true
        defer { measuringEdit = false }
        publish()
        fireScrollListeners()
        return true
    }

    private func validateEditCards(in view: LoomView) {
        let pending = orderedEditCards.filter { editValidated[$0.key] != ObjectIdentifier($0.item) && !$0.item.isStandaloneFooter }.map { card in
            (card, card.item.expectedFields.map { card.ns + $0.rawValue })
        }
        guard !pending.isEmpty else { return }
        let found = elements(Set(pending.flatMap { $0.1 }), in: view)
        for (card, ids) in pending {
            guard ids.allSatisfy({ found[$0]?.kind == .textField }) else { continue }
            editValidated[card.key] = ObjectIdentifier(card.item)
            guard !ids.isEmpty else { continue }
            card.item.editSession?.hasMountedLoom = true
            _ = view.firstTextInputResponder()
        }
    }

    fileprivate func editScrolled() {
        guard !orderedEditCards.isEmpty else { return }
        if let view = screen?.loomView, !editNeedsMeasure.isEmpty {
            measureEditCards(in: view, force: false)
        }
        guard editAppearance != nil, let runtime = screen?.loomView?.runtime else { return }
        if editSpaces.isEmpty || runtime.value(of: "editGradientFull") == .bool(false) {
            applyEditGradients(force: false)
        }
    }

    func peerInfoUpdateEditCards(appearance: PeerInfoCardAppearance?, fill: @escaping (CGFloat) -> LoomColor) {
        let changed = (editAppearance == nil) != (appearance == nil)
        editAppearance = appearance
        editFill = appearance == nil ? nil : fill
        if changed, !orderedEditCards.isEmpty { publish() } else { applyEditGradients() }
    }

    private func applyEditGradients(force: Bool = true) {
        guard let view = screen?.loomView else { return }
        guard editAppearance != nil, let fill = editFill, !orderedEditCards.isEmpty else {
            for name in editSpaces {
                view.removeGradientSpace(name)
            }
            editSpaces.removeAll()
            return
        }
        let runtime = view.runtime
        if runtime.value(of: "editGradientFull") == .bool(false) {
            _ = runtime.handle("editViewport", [.double(liveDocumentOffset.y)])
            if runtime.value(of: "editGradientFull") == .bool(false), !editSpaces.isEmpty, !force { return }
        }
        let full = runtime.value(of: "editGradientFull") == .bool(true)
        let names = (runtime.value(of: "editGradientRows")?.asList ?? []).compactMap { value -> (String, String)? in
            guard case let .record(row) = value, let id = row["id"]?.asString, let name = row["space"]?.asString else { return nil }
            return (id, name)
        }
        let found = elements(Set(names.map(\.0)), in: view)
        var offset: CGFloat?
        for (id, _) in names {
            guard let element = found[id], view.isRendered(element) else { continue }
            offset = frame.minY + view.absoluteFrame(element).minY - view.rect(of: element).minY
            break
        }
        guard let offset else { return }
        var live = Set<String>()
        for (id, name) in names {
            live.insert(name)
            if !full, let element = found[id] {
                let color = fill(frame.minY + view.absoluteFrame(element).minY)
                view.setGradientSpace(name, offset: 0) { _ in color }
            } else {
                view.setGradientSpace(name, offset: offset, color: fill)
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
            showSelectionMenu(request, in: view, linkValue: request.link.flatMap(card.item.linkValue),
                              selection: rowText(for: card.key).selectedText(footer, proposed: request.selectionRange), sourceText: footer.text.string)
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
        guard let view = screen?.loomView, let card = orderedEditCards.first(where: { $0.item === item }), let id = editFieldID(field, in: card) else { return false }
        if view.hasPendingUpdate {
            view.updateNow()
        }
        guard let element = view.element(id: id) else { return false }
        var rect = convert(view.absoluteFrame(element), from: view)
        if !bounds.contains(rect) {
            peerInfoReveal(rect)
            if view.hasPendingUpdate {
                view.updateNow()
            }
            rect = convert(view.absoluteFrame(element), from: view)
        }
        return bounds.intersects(rect) && view.focusField(id: id)
    }

    func peerInfoApplyValidationShake() {
        guard let screen, let view = screen.loomView, window != nil,
              let card = fieldEditCard, editValidated[card.key] == ObjectIdentifier(card.item),
              let editSession = card.item.editSession, editSession.needsValidationShake,
              let field = card.item.requiredField, let id = editFieldID(field, in: card),
              let element = view.element(id: id) else { return }
        guard bounds.intersects(convert(view.absoluteFrame(element), from: view)) else { return }
        editSession.needsValidationShake = false
        if !screen.handle("shake", [.string(id)]) {
            editSession.needsValidationShake = true
        }
    }

    var peerInfoEditInputViews: [PlatformHost] {
        guard let view = screen?.loomView else { return [] }
        let ids = Set(orderedEditCards.filter { !$0.item.isStandaloneFooter }.flatMap { card in card.item.expectedFields.map { card.ns + $0.rawValue } })
        return elements(ids, in: view).values.compactMap { view.nativeView(for: $0) }
    }

    func peerInfoEditMorphSource(stableId: AnyHashable) -> PlatformHost? {
        guard let view = screen?.loomView else { return nil }
        for card in orderedEditCards {
            if let id = card.item.actionRowId(stableId: stableId) {
                return view.interactionView(id: card.ns + id)
            }
        }
        return nil
    }
}
