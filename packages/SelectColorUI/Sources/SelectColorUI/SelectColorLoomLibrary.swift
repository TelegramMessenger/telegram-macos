import ModalAlerts
import AppAnalytics
import Cocoa
import ColorPalette
import InAppSettings
import InlineStickerLayer
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import HostedRows
import TGUIKit
import TelegramContext
import InlineStickers
import TelegramCore
import TelegramTheme
import TelegramUtils
import ThemeSettings

public func generateRingImage(nameColor: PeerNameColors.Colors) -> CGImage {
    return generateImage(CGSize(width: 35, height: 35), rotatedContext: { size, context in
        let bounds = CGRect(origin: CGPoint(), size: size)
        context.clear(bounds)
        context.setStrokeColor(nameColor.main.cgColor)
        context.setLineWidth(2.0)
        context.strokeEllipse(in: bounds.insetBy(dx: 1.0, dy: 1.0))
    })!
}

public func generateFillImage(nameColor: PeerNameColors.Colors) -> CGImage {
    return generateImage(CGSize(width: 35, height: 35), rotatedContext: { size, context in
        let bounds = CGRect(origin: CGPoint(), size: size)
        context.clear(bounds)
        let circleBounds = bounds
        context.addEllipse(in: circleBounds)
        context.clip()
        if let secondColor = nameColor.secondary {
            context.setFillColor(secondColor.cgColor)
            context.fill(circleBounds)
            context.move(to: .zero)
            context.addLine(to: CGPoint(x: size.width, y: 0.0))
            context.addLine(to: CGPoint(x: 0.0, y: size.height))
            context.closePath()
            context.setFillColor(nameColor.main.cgColor)
            context.fillPath()
            if let thirdColor = nameColor.tertiary {
                context.setFillColor(thirdColor.cgColor)
                context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
                context.rotate(by: .pi / 4.0)
                let path = CGMutablePath()
                path.addRoundedRect(in: CGRect(origin: CGPoint(x: -8, y: -8), size: CGSize(width: 16, height: 16)), cornerWidth: 4, cornerHeight: 4)
                context.addPath(path)
                context.fillPath()
            }
        } else {
            context.setFillColor(nameColor.main.cgColor)
            context.fill(circleBounds)
        }
    })!
}

enum SelectColorType {
    case name
    case profile
}

enum SelectColorSource {
    case account(Peer)
    case channel(Peer)
    case group(Peer)

    init(peer: Peer) {
        if peer.isGroup || peer.isSupergroup {
            self = .group(peer)
        } else if peer.isChannel {
            self = .channel(peer)
        } else {
            self = .account(peer)
        }
    }

    var key: String {
        switch self {
        case .account: return "account"
        case .channel: return "channel"
        case .group: return "group"
        }
    }

    var isGroup: Bool {
        switch self {
        case .group: return true
        default: return false
        }
    }

    var peerId: PeerId {
        switch self {
        case .account(let peer), .channel(let peer), .group(let peer): return peer.id
        }
    }

    var peer: Peer {
        switch self {
        case .account(let peer), .channel(let peer), .group(let peer): return peer
        }
    }

    func nameColor(_ type: SelectColorType) -> PeerColor? {
        switch type {
        case .name: return peer.nameColor
        case .profile: return peer.profileColor.flatMap { .preset($0) }
        }
    }

    func backgroundIcon(_ type: SelectColorType) -> Int64? {
        switch type {
        case .name: return peer.backgroundEmojiId
        case .profile: return peer.profileBackgroundEmojiId
        }
    }
}

private extension SelectColorControllerDestination {
    var key: String {
        switch self {
        case .all: return "all"
        case .profile: return "profile"
        case .name: return "name"
        }
    }
}

struct SelectColorState: Equatable {
    enum Collection: Equatable {
        case all
        case collection(value: StarGift.Gift)

        var gift: StarGift.Gift? {
            switch self {
            case let .collection(value): return value
            case .all: return nil
            }
        }

        var stableId: Int64? {
            switch self {
            case .all: return nil
            case let .collection(value): return value.id
            }
        }

        var tabId: Int64 {
            return stableId ?? -1
        }
    }

    var boostLevel: Int32 {
        if let status = status {
            return Int32(status.level)
        } else if let channel = peer._asPeer() as? TelegramChannel {
            return channel.approximateBoostLevel ?? 0
        } else {
            return 0
        }
    }

    var wearable: [StarGift.UniqueGift] = []

    func filterWearable(_ dest: SelectColorControllerDestination) -> [StarGift.UniqueGift] {
        var values: [StarGift.UniqueGift] = []
        if let id = selectedCollection.stableId {
            if let state = resaleState[id] {
                return state.gifts.compactMap { gift in
                    guard let unique = gift.unique, SelectColorHooks.shared.allowsGiftResaleListing(unique) else { return nil }
                    return unique
                }
            } else {
                return []
            }
        }
        if dest == .all || dest == .profile {
            values = wearable
        } else {
            values = wearable.filter { $0.peerColor != nil }
        }
        return values.filter { value in
            if selectedCollection != .all {
                return value.giftId == selectedCollection.stableId
            } else {
                return true
            }
        }
    }

    var collections: [Collection] = []
    var selectedCollection: Collection = .all
    var resaleState: [Int64: ResaleGiftsContext.State] = [:]

    func getCollections(dest: SelectColorControllerDestination) -> [Collection] {
        var collections: [Collection] = [.all]
        for collection in self.collections {
            switch collection {
            case let .collection(value: value):
                if dest == .name, value.flags.contains(.peerColorAvailable) {
                    collections.append(collection)
                } else if dest == .profile || dest == .all {
                    collections.append(collection)
                }
            default:
                continue
            }
        }
        return collections
    }

    var peer: EnginePeer
    var status: ChannelBoostStatus?
    var myStatus: MyBoostStatus?
    var selected: PeerColor?
    var selected_profile: PeerColor?
    var selected_Gift: StarGift.UniqueGift?
    var backgroundEmojiId: Int64? = nil
    var backgroundEmojiId_profile: Int64? = nil
    var emojiStatus: PeerEmojiStatus?
    var emojiStatusGift: StarGift.UniqueGift?

    struct GiftSelectionRestore: Equatable {
        var selected: PeerColor?
        var selected_profile: PeerColor?
        var backgroundEmojiId_profile: Int64?
        var emojiStatus: PeerEmojiStatus?
    }
    var giftSelectionRestore: GiftSelectionRestore?

    mutating func rememberSelectionBeforeGift() {
        if selected_Gift == nil, emojiStatusGift == nil {
            giftSelectionRestore = .init(selected: selected, selected_profile: selected_profile, backgroundEmojiId_profile: backgroundEmojiId_profile, emojiStatus: emojiStatus)
        }
    }

    mutating func deselectGift() {
        guard selected_Gift != nil || emojiStatusGift != nil else {
            return
        }
        if let restore = giftSelectionRestore {
            selected = restore.selected
            selected_profile = restore.selected_profile
            backgroundEmojiId_profile = restore.backgroundEmojiId_profile
            emojiStatus = restore.emojiStatus
        }
        selected_Gift = nil
        emojiStatusGift = nil
        giftSelectionRestore = nil
    }

    var saving: Bool = false
    var subscribers: Int?
    var icon: CGImage?
    var icon_profile: CGImage?
    var theme: TelegramPresentationTheme
    var wallpaper: TelegramWallpaper?
    var actualWallpaper: TelegramWallpaper?
    var emojiPack: StickerPackCollectionInfo?
    var actualEmojiPack: StickerPackCollectionInfo?
    var icon_emojiPack: CGImage?
    var myBalance: StarsAmount?
    var myTonBalance: StarsAmount?

    func isSame(to peer: Peer) -> Bool {
        if peer.profileColor != selected_profile?.nameColor {
            return false
        }
        if peer.nameColor != selected {
            return false
        }
        if peer.backgroundEmojiId != backgroundEmojiId {
            return false
        }
        if peer.profileBackgroundEmojiId != backgroundEmojiId_profile {
            return false
        }
        if peer.emojiStatus != emojiStatus {
            return false
        }
        if wallpaper != actualWallpaper {
            return false
        }
        if emojiPack != actualEmojiPack {
            return false
        }
        return true
    }

    func previewProfilePeer() -> Peer {
        var peer = self.peer
        switch peer {
        case let .channel(channel):
            peer = .channel(channel.withUpdatedEmojiStatus(emojiStatus))
        case let .user(user):
            peer = .user(user.withUpdatedEmojiStatus(emojiStatus))
        default:
            break
        }
        return peer._asPeer()
    }
}

enum SelectColorLoomLibrary {
    struct Screen {
        let environment: LoomUIEnvironment
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let mediaMeasure: LoomNativeControlMeasure
        let layers: LoomHostedLayerFactory
        let images: LoomImageSource
        let hostTextRegistry: LoomHostText
        let meta: [String: Value]
    }

    static func make(context: any AccountContextProtocol, environment: LoomUIEnvironment, peer: Peer, callback: SelectColorCallback?, destination: SelectColorControllerDestination, dataCollector: SelectColorControllerCollectData?) -> Screen {
        let source = SelectColorSource(peer: peer)
        let session = SelectColorSession(context: context, source: source, destination: destination, callback: callback, dataCollector: dataCollector)
        return session.makeScreen(environment: environment)
    }

    fileprivate static func flippedVertically(_ image: CGImage) -> CGImage? {
        generateImage(NSMakeSize(CGFloat(image.width), CGFloat(image.height)), contextGenerator: { size, context in
            context.clear(size.bounds)
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: size.bounds)
        }, scale: 1)
    }

    fileprivate static func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        func b(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        let v = b(c.redComponent) << 24 | b(c.greenComponent) << 16 | b(c.blueComponent) << 8 | b(c.alphaComponent)
        return "#" + String(format: "%08x", v)
    }
}

private final class SelectColorSession {
    private weak var context: (any AccountContextProtocol)?
    private let source: SelectColorSource
    private let destination: SelectColorControllerDestination
    private let premiumConfiguration: any SelectColorPremiumConfiguration
    private let peerId: PeerId
    private var state: SelectColorState
    private let giftCards: any SelectColorGiftCards
    private let avatars: LoomPeerAvatars
    private let saveAction = SelectColorSaveAction()
    private let actionsDisposable = DisposableSet()
    private var signals = DisposableSet()
    private let resaleContextDisposable = MetaDisposable()
    private var nameGiftsContext: ProfileGiftsContext?
    private var profileGiftsContext: ProfileGiftsContext?
    private var resaleContexts: [Int64: ResaleGiftsContext] = [:]
    private var nameEmojiLayer: InlineStickerItemLayer?
    private var profileEmojiLayer: InlineStickerItemLayer?
    private var emojiPackLayer: InlineStickerItemLayer?
    private var trackedNameEmoji: (Int64?, PeerColor?) = (nil, nil)
    private var trackedProfileEmoji: (Int64?, PeerColor?) = (nil, nil)
    private var trackedEmojiPack: StickerPackCollectionInfo?
    private var emojiPackLoadDisposable = MetaDisposable()
    private var currentGiftsByKey: [String: StarGift.UniqueGift] = [:]
    private var currentBoostBadges: [String: CGImage] = [:]
    private var revision = 0
    private var previewCache: (rev: Int, width: CGFloat, themePtr: ObjectIdentifier, item: HostedRowItem)?
    private var previewThemeCache: (source: TelegramPresentationTheme, preview: TelegramPresentationTheme)?
    private var wallpaperModeCache: (theme: TelegramPresentationTheme, mode: LoomWallpaperMode?)?
    private var loomEnvironment: LoomUIEnvironment?
    private var updateStateCallback: ((Value) -> Void)?
    private weak var hostView: NSView?
    private var liveStarted = false

    init(context: any AccountContextProtocol, source: SelectColorSource, destination: SelectColorControllerDestination, callback: SelectColorCallback?, dataCollector: SelectColorControllerCollectData?) {
        self.context = context
        self.source = source
        self.destination = destination
        self.premiumConfiguration = AppActions.perform(.selectColorPremiumConfiguration, context) ?? SelectColorPlaceholderPremiumConfiguration()
        self.peerId = source.peerId
        self.state = SelectColorState(
            peer: .init(source.peer),
            selected: source.nameColor(.name),
            selected_profile: source.nameColor(.profile),
            backgroundEmojiId: source.backgroundIcon(.name),
            backgroundEmojiId_profile: source.backgroundIcon(.profile),
            emojiStatus: source.peer.emojiStatus,
            theme: theme.withUpdatedEmoticonThemes(accountEmoticonThemes(for: context))
        )
        let baseImages = (context as? LoomUIContextProviding)?.loomImages
        self.avatars = LoomPeerAvatars(account: context.account, fallback: baseImages, placeholderFont: { _ in .avatar(18) })
        self.avatars.update([source.peer])
        self.giftCards = SelectColorHooks.shared.makeGiftCards(context, self.avatars)
        self.actionsDisposable.add(self.resaleContextDisposable)
        self.actionsDisposable.add(self.emojiPackLoadDisposable)

        callback?.getState = { [weak self] in
            guard let self else { return (nil, nil) }
            return (self.state.selected, self.state.backgroundEmojiId)
        }
        dataCollector?.connector = { [weak self] in
            guard let self else {
                return SelectColorState(peer: .init(source.peer), theme: theme)
            }
            return self.state
        }
        dataCollector?._buyAndApply = { [weak self] gift in
            self?.buyAndApplyGift(gift, needClose: false, call: nil, closedEvent: nil)
        }
    }

    deinit {
        saveAction.setActive(false)
        signals.dispose()
        actionsDisposable.dispose()
    }

    func makeScreen(environment base: LoomUIEnvironment) -> SelectColorLoomLibrary.Screen {
        var language = ObjectIdentifier(appAppearance.language)
        let environment = base.derived { [weak self] () -> LoomUIContext in
            let currentLanguage = ObjectIdentifier(appAppearance.language)
            var ui: LoomUIContext = language == currentLanguage ? base.refreshTheme() : base.refresh()
            language = currentLanguage
            let inherited = ui.theme.wallpaperProvider
            ui.theme.wallpaperProvider = { [weak self] () -> (mode: LoomWallpaperMode?, phase: Int) in
                guard let self else { return (nil, 0) }
                return self.previewWallpaper(inherited: inherited)
            }
            return ui
        }
        loomEnvironment = environment
        let libraries = LoomLibraries([LoomTelegramLibraries.selectColor])
        let analytics: AnalyticsScreen
        if case .account = source {
            analytics = .settingsAccountColor
        } else {
            analytics = .peerInfoColor
        }

        libraries.implementSource("selectColor.state") { [self] _, call, update in
            if let view = call.origin as? NSView { self.hostView = view }
            self.updateStateCallback = update
            update(self.record())
            self.startSignals()
            return { [weak self] in
                self?.stopSignals()
            }
        }

        libraries.implementAction("selectColor.toggleColor") { [weak self] args, _ in
            guard let self, args.count >= 2, let raw = Int32(args[0].text) else { return }
            let value = PeerColor.preset(PeerNameColor(rawValue: raw))
            let type: SelectColorType = args[1].text == "name" ? .name : .profile
            self.mutateState { current in
                switch type {
                case .name:
                    current.selected = value
                    current.selected_Gift = nil
                case .profile:
                    current.selected_profile = value
                    if case .starGift = current.emojiStatus?.content {
                        current.emojiStatus = nil
                        current.emojiStatusGift = nil
                    }
                }
            }
        }

        libraries.implementAction("selectColor.showEmojiPanel") { [weak self] args, call in
            guard let self, args.count >= 2 else { return }
            let type: SelectColorType = args[0].text == "name" ? .name : .profile
            self.showEmojiPanel(type: type, anchorId: args[1].text, call: call)
        }

        libraries.implementAction("selectColor.resetColor") { [weak self] args, _ in
            guard let self, let scope = args.first?.text else { return }
            let type: SelectColorType = scope == "name" ? .name : .profile
            self.mutateState { current in
                switch type {
                case .name:
                    current.selected = current.peer.nameColor
                    current.backgroundEmojiId = nil
                    current.selected_Gift = nil
                case .profile:
                    current.selected_profile = nil
                    current.backgroundEmojiId_profile = nil
                    current.emojiStatusGift = nil
                }
            }
        }

        libraries.implementAction("selectColor.showChannelWallpaper") { [weak self] _, _ in
            self?.showChannelWallpaper()
        }

        libraries.implementAction("selectColor.showEmojiPack") { [weak self] _, _ in
            self?.showEmojiPack()
        }

        libraries.implementAction("selectColor.boost") { [weak self] _, _ in
            self?.openBoost()
        }

        libraries.implementAction("selectColor.selectCollection") { [weak self] args, _ in
            guard let self, let id = args.first?.asInt else { return }
            self.selectCollection(tabId: Int64(id))
        }

        libraries.implementAction("selectColor.browseGifts") { [weak self] _, _ in
            guard let self else { return }
            let collections = self.state.getCollections(dest: self.destination)
            if collections.count > 1 {
                self.selectCollection(tabId: collections[1].tabId)
            }
        }

        libraries.implementAction("selectColor.wearCollectible") { [weak self] args, _ in
            guard let self, let key = args.first?.text, let unique = self.currentGiftsByKey[key] else { return }
            self.wearCollectible(unique)
        }

        libraries.implementAction("selectColor.buyAndApply") { [weak self] args, call in
            guard let self else { return }
            let closeOnDone = args.first?.isTruthy == true
            let closedEvent = args.count > 1 ? args[1].text : "closed"
            guard let gift = self.state.selected_Gift ?? self.state.emojiStatusGift else { return }
            self.buyAndApplyGift(gift, needClose: closeOnDone, call: call, closedEvent: closedEvent)
        }

        libraries.implementAction("selectColor.loadMore") { [weak self] _, _ in
            self?.loadMore()
        }

        libraries.implementAction("selectColor.apply") { [weak self] args, call in
            guard let self, args.count >= 3 else { return }
            self.apply(call: call, savedEvent: args[0].text, failedEvent: args[1].text, closedEvent: args[2].text)
        }

        libraries.implementAction("selectColor.cancel") { [weak self] _, _ in
            self?.saveAction.setActive(false)
        }

        let giftLayers = giftCards.layers
        let layers: LoomHostedLayerFactory = { [weak self] element in
            guard let self else { return nil }
            let name = element.style.image
            if name.hasPrefix("selectColorProfileBg:") {
                return SelectColorProfileBgHost(session: self)
            }
            if name.hasPrefix("selectColorStatus:") {
                return self.makeProfileStatusLayer()
            }
            return giftLayers(element)
        }

        let media: LoomNativeControlFactory = { [weak self] element, changed in
            guard let self else { return nil }
            let name = element.style.image
            if name.hasPrefix("selectColorPreview:") {
                return SelectColorPreviewControl(session: self)
            }
            return nil
        }

        let mediaMeasure: LoomNativeControlMeasure = { [weak self] element, width in
            guard let self, element.style.image.hasPrefix("selectColorPreview:") else { return nil }
            return self.measurePreview(width: width)
        }

        let images = SelectColorImages(session: self, fallback: giftCards.images)
        return SelectColorLoomLibrary.Screen(
            environment: environment,
            libraries: libraries,
            media: media,
            mediaMeasure: mediaMeasure,
            layers: layers,
            images: images,
            hostTextRegistry: giftCards.hostTextRegistry,
            meta: ["analytics": .string(analytics.rawValue)]
        )
    }

    private func getColor(_ color: PeerColor, _ type: SelectColorType) -> PeerNameColors.Colors {
        guard let context else { return PeerNameColors.Colors(main: theme.colors.accent) }
        switch type {
        case .name: return color.nameColors(context)
        case .profile: return color.profileColors(context)
        }
    }

    private func backgroundIcon(_ type: SelectColorType) -> Int64? {
        switch type {
        case .name: return state.backgroundEmojiId
        case .profile: return state.backgroundEmojiId_profile
        }
    }

    private func currentGiftsContext() -> ProfileGiftsContext? {
        nameGiftsContext ?? profileGiftsContext
    }

    private func startSignals() {
        guard !liveStarted, let context else { return }
        liveStarted = true
        signals = DisposableSet()
        saveAction.setActive(true)

        let giftsSignal = context.engine.payments.cachedStarGifts()
        let peerSignal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        signals.add((combineLatest(peerSignal, giftsSignal) |> deliverOnMainQueue).start(next: { [weak self] peer, gifts in
            guard let self else { return }
            self.mutateState { current in
                if let peer {
                    current.peer = peer
                    current.emojiStatus = peer.emojiStatus
                    switch peer.emojiStatus?.content {
                    case let .starGift(_, _, _, _, _, innerColor, _, _, _):
                        current.selected_profile = .preset(.other(innerColor))
                    default:
                        current.selected_profile = peer.profileColor.flatMap { .preset($0) }
                    }
                    current.selected = peer.nameColor
                    current.backgroundEmojiId_profile = peer.profileBackgroundEmojiId
                    current.backgroundEmojiId = peer.backgroundEmojiId
                    current.collections = gifts?.compactMap { $0.generic }.filter { $0.title != nil }.map { .collection(value: $0) } ?? []
                }
            }
        }))

        let cachedData = getCachedDataView(peerId: peerId, postbox: context.account.postbox)
            |> map { $0 as? CachedChannelData }
            |> take(1)
            |> deliverOnMainQueue
        signals.add(cachedData.start(next: { [weak self] cachedData in
            guard let self else { return }
            let wallpaper = cachedData?.wallpaper
            let emojiPack = cachedData?.emojiPack
            self.mutateState { current in
                if let wallpaper = wallpaper {
                    current.theme = current.theme.withUpdatedWallpaper(.init(wallpaper: .init(wallpaper), associated: nil))
                } else {
                    current.theme = current.theme.withUpdatedWallpaper(theme.wallpaper)
                }
                current.wallpaper = wallpaper
                current.actualWallpaper = wallpaper
                current.emojiPack = emojiPack
                current.actualEmojiPack = emojiPack
            }
        }))

        signals.add((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] appearance in
            guard let self, let context = self.context else { return }
            self.mutateState { current in
                var updated = appearance.presentation.withUpdatedEmoticonThemes(accountEmoticonThemes(for: context))
                if let wallpaper = current.wallpaper {
                    updated = updated.withUpdatedWallpaper(.init(wallpaper: .init(wallpaper), associated: nil))
                }
                current.theme = updated
            }
        }))

        switch source {
        case let .account(peer):
            if destination == .all || destination == .profile {
                if destination == .profile, peer.id == context.peerId, !peer.isPremium {
                    profileGiftsContext = nil
                } else {
                    profileGiftsContext = ProfileGiftsContext(account: context.account, peerId: context.account.peerId, filter: [.All, .unique], limit: 100)
                }
            } else if destination == .name {
                nameGiftsContext = ProfileGiftsContext(account: context.account, peerId: context.account.peerId, filter: .peerColor, limit: 100)
            }
            if let giftsContext = currentGiftsContext() {
                signals.add((giftsContext.state |> deliverOnMainQueue).start(next: { [weak self] giftsState in
                    self?.mutateState { current in
                        current.wearable = giftsState.filteredGifts.compactMap { $0.gift.unique }
                    }
                }))
            }
        default:
            break
        }

        signals.add((context.engine.data.get(TelegramEngine.EngineData.Item.Peer.ParticipantCount(id: peerId)) |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.mutateState { current in
                current.subscribers = value
            }
        }))

        signals.add((combineLatest(context.engine.peers.getChannelBoostStatus(peerId: peerId), context.engine.peers.getMyBoostStatus()) |> deliverOnMainQueue).startStandalone(next: { [weak self] stats, myStatus in
            self?.mutateState { current in
                current.status = stats
                current.myStatus = myStatus
            }
        }))

        signals.add((combineLatest(context.starsContext.state, context.tonContext.state) |> deliverOnMainQueue).startStrict(next: { [weak self] starsState, tonState in
            self?.mutateState { current in
                current.myBalance = starsState?.balance
                current.myTonBalance = tonState?.balance
            }
        }))

        syncIconLoaders()
    }

    private func stopSignals() {
        updateStateCallback = nil
        saveAction.setActive(false)
        signals.dispose()
        resaleContextDisposable.set(nil)
        emojiPackLoadDisposable.set(nil)
        nameEmojiLayer = nil
        profileEmojiLayer = nil
        emojiPackLayer = nil
        liveStarted = false
    }

    private func mutateState(_ transform: (inout SelectColorState) -> Void) {
        let old = state
        transform(&state)
        guard state != old else { return }
        avatars.update([state.peer._asPeer()])
        syncIconLoaders()
        revision += 1
        previewCache = nil
        updateStateCallback?(record())
        if old.wallpaper != state.wallpaper || (state.wallpaper != nil && old.theme !== state.theme) {
            refreshPreviewWallpaper()
        }
    }

    private func refreshPreviewWallpaper() {
        guard let loomEnvironment, let view = hostView as? LoomView else { return }
        view.update(theme: loomEnvironment.refreshTheme())
    }

    private func sizedPreviewTheme() -> TelegramPresentationTheme {
        if let cached = previewThemeCache, cached.source === state.theme {
            return cached.preview
        }
        let preview = state.theme.withUpdatedBackgroundSize(WallpaperDimensions.aspectFilled(NSMakeSize(200, 200)))
        previewThemeCache = (state.theme, preview)
        return preview
    }

    private func previewWallpaper(inherited: (() -> (mode: LoomWallpaperMode?, phase: Int))?) -> (mode: LoomWallpaperMode?, phase: Int) {
        guard state.wallpaper != nil else {
            return inherited?() ?? (nil, 0)
        }
        let presentation = sizedPreviewTheme()
        if let cached = wallpaperModeCache, cached.theme === presentation {
            return (cached.mode, 0)
        }
        let mode: LoomWallpaperMode?
        switch presentation.backgroundMode {
        case let .color(color):
            mode = .color(color.cgColor)
        case let .gradient(colors, rotation):
            let gradientColors: [CGColor] = colors.map { $0.cgColor }
            mode = .gradient(gradientColors, rotation: CGFloat(rotation ?? 0))
        case let .background(image, intensity, colors, rotation, _):
            if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let patternColors: [CGColor] = (colors ?? []).map { $0.cgColor }
                mode = .pattern(cgImage, size: image.size, colors: patternColors, intensity: CGFloat(intensity ?? 50), rotation: CGFloat(rotation ?? 0))
            } else {
                mode = nil
            }
        case .plain:
            mode = .color(presentation.colors.background.cgColor)
        case .tiled:
            mode = nil
        }
        wallpaperModeCache = (presentation, mode)
        return (mode, 0)
    }

    private func syncIconLoaders() {
        guard let context else { return }

        if state.backgroundEmojiId != trackedNameEmoji.0 || state.selected != trackedNameEmoji.1 {
            trackedNameEmoji = (state.backgroundEmojiId, state.selected)
            if let emojiId = state.backgroundEmojiId {
                let tint = state.selected.map { getColor($0, .name).main } ?? theme.colors.text
                let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: emojiId, file: nil, emoji: clown), size: NSMakeSize(25, 25), playPolicy: .framesCount(1), textColor: tint)
                layer.isPlayable = true
                layer.contentDidUpdate = { [weak self] image in
                    self?.mutateState { $0.icon = image }
                }
                nameEmojiLayer = layer
            } else {
                nameEmojiLayer = nil
                state.icon = nil
            }
        }

        if state.backgroundEmojiId_profile != trackedProfileEmoji.0 || state.selected_profile != trackedProfileEmoji.1 {
            trackedProfileEmoji = (state.backgroundEmojiId_profile, state.selected_profile)
            if let emojiId = state.backgroundEmojiId_profile {
                let tint = state.selected_profile.map { getColor($0, .profile).main } ?? theme.colors.text
                let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: emojiId, file: nil, emoji: clown), size: NSMakeSize(25, 25), playPolicy: .framesCount(1), textColor: tint)
                layer.isPlayable = true
                layer.contentDidUpdate = { [weak self] image in
                    self?.mutateState { $0.icon_profile = image }
                }
                profileEmojiLayer = layer
            } else {
                profileEmojiLayer = nil
                state.icon_profile = nil
            }
        }

        if state.emojiPack != trackedEmojiPack {
            trackedEmojiPack = state.emojiPack
            if let info = state.emojiPack {
                let signal = context.engine.stickers.loadedStickerPack(reference: .id(id: info.id.id, accessHash: info.accessHash), forceActualized: false)
                    |> mapToSignal { result -> Signal<StickerPackItem?, NoError> in
                        switch result {
                        case let .result(_, items, _): return .single(items.first)
                        default: return .complete()
                        }
                    }
                    |> deliverOnMainQueue
                emojiPackLoadDisposable.set(signal.start(next: { [weak self] item in
                    guard let self, let context = self.context else { return }
                    if let item {
                        let layer = InlineStickerItemLayer(account: context.account, file: item.file._parse(), size: NSMakeSize(25, 25), playPolicy: .framesCount(1), textColor: theme.colors.accent)
                        layer.isPlayable = true
                        layer.contentDidUpdate = { [weak self] image in
                            self?.mutateState { $0.icon_emojiPack = image }
                        }
                        self.emojiPackLayer = layer
                    } else {
                        self.emojiPackLayer = nil
                        self.mutateState { $0.icon_emojiPack = nil }
                    }
                }))
            } else {
                emojiPackLoadDisposable.set(nil)
                emojiPackLayer = nil
                state.icon_emojiPack = nil
            }
        }
    }

    private func swatchRecords(order: [Int32], type: SelectColorType) -> [Value] {
        let scope = type == .name ? "name" : "profile"
        return order.map { raw in
            let colors = getColor(.preset(PeerNameColor(rawValue: raw)), type)
            let hueKeys = [colors.main, colors.secondary, colors.tertiary].compactMap { $0 }.map { Value.string($0.accessibilityHueKey) }
            return .record([
                "id": .string(String(raw)),
                "fill": .string("selectColorFill:\(scope):\(raw)"),
                "ring": .string("selectColorRing:\(scope):\(raw)"),
                "hueKeys": .list(hueKeys),
            ])
        }
    }

    private func boostBadgeName(level: Int32) -> String {
        let key = "selectColorBoost:\(level)"
        if currentBoostBadges[key] == nil {
            let image = SelectColorHooks.shared.boostLevelBadgeImage(L.boost.badgeLevel(Int(level)))
            currentBoostBadges[key] = SelectColorLoomLibrary.flippedVertically(image) ?? image
        }
        return key
    }

    private func boostBadgeWidth(_ name: String) -> Value {
        guard let image = currentBoostBadges[name] else { return .int(0) }
        return .int(Int((CGFloat(image.width) / System.backingScale).rounded(.up)))
    }

    func record() -> Value {
        guard let context else { return .record(["ready": .bool(false)]) }

        var nameIconBadge = ""
        var profileIconBadge = ""
        var wallpaperBadge = ""
        var emojiPackBadge = ""

        switch source {
        case .channel:
            if state.boostLevel < premiumConfiguration.minChannelNameIconLevel {
                nameIconBadge = boostBadgeName(level: premiumConfiguration.minChannelNameIconLevel)
            }
            if state.boostLevel < premiumConfiguration.minChannelProfileIconLevel {
                profileIconBadge = boostBadgeName(level: premiumConfiguration.minChannelProfileIconLevel)
            }
            if state.boostLevel < premiumConfiguration.minChannelWallpaperLevel {
                wallpaperBadge = boostBadgeName(level: premiumConfiguration.minChannelWallpaperLevel)
            }
        case .group:
            if state.boostLevel < premiumConfiguration.minGroupProfileIconLevel {
                profileIconBadge = boostBadgeName(level: premiumConfiguration.minGroupProfileIconLevel)
            }
            if state.boostLevel < premiumConfiguration.minGroupWallpaperLevel {
                wallpaperBadge = boostBadgeName(level: premiumConfiguration.minGroupWallpaperLevel)
            }
            if state.boostLevel < premiumConfiguration.minGroupEmojiPackLevel {
                emojiPackBadge = boostBadgeName(level: premiumConfiguration.minGroupEmojiPackLevel)
            }
        case .account:
            break
        }

        let nameColors = swatchRecords(order: context.peerNameColors.displayOrder, type: .name)
        let profileColors = swatchRecords(order: context.peerNameColors.profileDisplayOrder, type: .profile)

        let selectedNameColor: String
        if case let .preset(value)? = state.selected {
            selectedNameColor = String(value.rawValue)
        } else {
            selectedNameColor = ""
        }

        var selectedProfile = state.selected_profile
        if case .starGift = state.emojiStatus?.content {
            selectedProfile = nil
        }
        let selectedProfileColor: String
        if case let .preset(value)? = selectedProfile {
            selectedProfileColor = String(value.rawValue)
        } else {
            selectedProfileColor = ""
        }

        let profileTextColor: String
        let profileSubtextColor: String
        if let color = state.selected_profile {
            let fg = getColor(color, .profile).main.lightness > 0.8 ? NSColor(0x000000) : NSColor(0xffffff)
            profileTextColor = SelectColorLoomLibrary.hex(fg)
            profileSubtextColor = SelectColorLoomLibrary.hex(fg.withAlphaComponent(0.4))
        } else {
            profileTextColor = "text"
            profileSubtextColor = "listGray"
        }

        let previewProfilePeer = state.previewProfilePeer()
        let statusSize = Self.peerStatusControlSize(previewProfilePeer, isBig: true, left: false)
        let profileStatusMedia = statusSize != nil ? profileStatusName(previewProfilePeer, accent: profileStatusAccent(context)) : ""

        let wearable = state.filterWearable(destination)
        let showGifts: Bool
        switch source {
        case .account:
            showGifts = !wearable.isEmpty || destination != .all
        default:
            showGifts = false
        }

        let collections = state.getCollections(dest: destination)
        var collectionRecords: [Value] = []
        for collection in collections {
            let icon: String = collection.gift.map { "selectColorCollectionIcon:\($0.file.fileId.id)" } ?? ""
            collectionRecords.append(.record([
                "id": .string(String(collection.tabId)),
                "title": collection.gift.map { .string($0.title ?? "") } ?? .null,
                "icon": .string(icon),
                "tab": .int(Int(collection.tabId)),
            ]))
        }
        let selectedCollectionIndex: Int = collections.firstIndex(where: { $0.tabId == state.selectedCollection.tabId }) ?? 0
        let selectedGift: StarGift.UniqueGift?
        if destination == .all || destination == .profile {
            selectedGift = wearable.first(where: { $0.modelFile?.fileId.id == state.emojiStatus?.fileId })
        } else {
            selectedGift = wearable.first(where: { $0.id == state.selected?.collectibleId })
        }

        giftCards.reset()
        currentGiftsByKey = [:]
        var giftRows: [Value] = []
        if showGifts {
            let chunks = wearable.chunks(3)
            for (rowIndex, chunk) in chunks.enumerated() {
                var items: [Value] = []
                for (colIndex, unique) in chunk.enumerated() {
                    let key = "\(state.selectedCollection.tabId)_\(unique.id)_\(rowIndex)_\(colIndex)"
                    currentGiftsByKey[key] = unique
                    items.append(giftCards.uniqueRecord(unique, context: context, showNumber: state.selectedCollection != .all, key: key))
                }
                giftRows.append(.record([
                    "id": .string("gifts_\(state.selectedCollection.tabId)_\(rowIndex)"),
                    "items": .list(items),
                ]))
            }
        }

        var resaleLoading = false
        var resaleEmpty = false
        if showGifts, !collections.isEmpty, let stableId = state.selectedCollection.stableId, giftRows.isEmpty, let resaleState = state.resaleState[stableId] {
            if case .loading = resaleState.dataState {
                resaleLoading = true
            } else {
                resaleEmpty = true
            }
        }

        let activeBuyGift = state.selected_Gift ?? state.emojiStatusGift
        let buyPrice: String
        if let activeBuyGift, activeBuyGift.owner != .peerId(peerId), let resell = SelectColorHooks.shared.giftResellAmount(activeBuyGift) {
            buyPrice = resell.fullyFormatted
        } else {
            buyPrice = ""
        }

        return .record([
            "ready": .bool(true),
            "source": .string(source.key),
            "destination": .string(destination.key),
            "isPremium": .bool(context.isPremium),
            "changed": .bool(!state.isSame(to: source.peer)),
            "saving": .bool(state.saving),
            "peerTitle": .string(previewProfilePeer.displayTitle),
            "subscribers": state.subscribers.map { .int($0) } ?? .null,
            "bubbled": .bool(state.theme.bubbled),
            "chatBackground": .string(SelectColorLoomLibrary.hex(state.theme.colors.chatBackground)),
            "previewChatMedia": .string("selectColorPreview:\(revision)"),
            "nameColors": .list(nameColors),
            "selectedNameColor": .string(selectedNameColor),
            "nameIconImage": .string(state.icon != nil ? "selectColorIcon:name:\(revision)" : ""),
            "nameIconBadge": .string(nameIconBadge),
            "nameIconBadgeWidth": boostBadgeWidth(nameIconBadge),
            "canResetName": .bool(state.selected != state.peer.nameColor),
            "profileAvatar": .string(LoomPeerAvatars.name(previewProfilePeer.id)),
            "profileBgMedia": .string("selectColorProfileBg:\(revision)"),
            "profileTextColor": .string(profileTextColor),
            "profileSubtextColor": .string(profileSubtextColor),
            "profileStatusMedia": .string(profileStatusMedia),
            "profileStatusWidth": .int(Int(statusSize?.width ?? 0)),
            "profileStatusHeight": .int(Int(statusSize?.height ?? 0)),
            "profileColors": .list(profileColors),
            "selectedProfileColor": .string(selectedProfileColor),
            "profileIconImage": .string(state.icon_profile != nil ? "selectColorIcon:profile:\(revision)" : ""),
            "profileIconBadge": .string(profileIconBadge),
            "profileIconBadgeWidth": boostBadgeWidth(profileIconBadge),
            "canResetProfile": .bool(state.selected_profile != nil),
            "wallpaperBadge": .string(wallpaperBadge),
            "wallpaperBadgeWidth": boostBadgeWidth(wallpaperBadge),
            "emojiPackIconImage": .string(state.icon_emojiPack != nil ? "selectColorIcon:emojiPack:\(revision)" : ""),
            "emojiPackBadge": .string(emojiPackBadge),
            "emojiPackBadgeWidth": boostBadgeWidth(emojiPackBadge),
            "showGifts": .bool(showGifts),
            "hasCollections": .bool(!collections.isEmpty),
            "collections": .list(collectionRecords),
            "selectedCollection": .int(selectedCollectionIndex),
            "selectedCollectionId": .int(Int(state.selectedCollection.tabId)),
            "resaleLoading": .bool(resaleLoading),
            "resaleEmpty": .bool(resaleEmpty),
            "giftRows": .list(giftRows),
            "selectedGiftId": .string(selectedGift.map { String($0.id) } ?? ""),
            "buyPrice": .string(buyPrice),
        ])
    }

    fileprivate func swatchImage(_ name: String) -> CGImage? {
        guard let context else { return nil }
        let parts = name.split(separator: ":")
        guard parts.count == 3, let raw = Int32(parts[2]) else { return nil }
        let type: SelectColorType = parts[1] == "name" ? .name : .profile
        let colors = getColor(.preset(PeerNameColor(rawValue: raw)), type)
        if parts[0] == "selectColorFill" {
            return generateFillImage(nameColor: colors)
        } else if parts[0] == "selectColorRing" {
            return generateRingImage(nameColor: colors)
        }
        return nil
    }

    fileprivate func boostBadgeImage(_ name: String) -> CGImage? {
        return currentBoostBadges[name]
    }

    fileprivate func iconImage(_ name: String) -> CGImage? {
        let parts = name.split(separator: ":")
        guard parts.count >= 2 else { return nil }
        switch parts[1] {
        case "name": return state.icon
        case "profile": return state.icon_profile
        case "emojiPack": return state.icon_emojiPack
        default: return nil
        }
    }

    fileprivate func profileBackdropData() -> (context: any AccountContextProtocol, nameColor: PeerNameColors.Colors?, emojiId: Int64?, uniqueEmojiStatus: PeerEmojiStatus?)? {
        guard let context else { return nil }
        let peer = state.previewProfilePeer()
        let uniqueEmojiStatus = peer.emojiStatus.flatMap { SelectColorHooks.shared.hasUniqueProfileBackdrop($0) ? $0 : nil }
        let colors = state.selected_profile.map { getColor($0, .profile) }
        return (context, colors, state.backgroundEmojiId_profile, uniqueEmojiStatus)
    }

    private func profileStatusAccent(_ context: any AccountContextProtocol) -> NSColor {
        if let nameColor = state.selected_profile?.nameColor {
            return context.peerNameColors.getProfile(nameColor).main.lightness > 0.8 ? NSColor(0x000000) : NSColor(0xffffff)
        }
        return theme.colors.accent
    }

    private func profileStatusName(_ peer: Peer, accent: NSColor) -> String {
        "selectColorStatus:\(peer.id.toInt64()):\(peer.isPremium):\(peer.isVerified):\(peer.isScam):\(peer.isFake):\(String(describing: peer.emojiStatus)):\(SelectColorLoomLibrary.hex(accent)):\(ObjectIdentifier(theme).hashValue)"
    }

    private static func peerStatusControlSize(_ peer: Peer, isBig: Bool, left: Bool) -> NSSize? {
        let has = (peer.isVerified || peer.isScam || peer.isFake || peer.isPremium || peer.emojiStatus != nil) && !left || (left && peer.verificationIconFileId != nil)
        guard has else { return nil }
        var addition: NSSize = .zero
        if peer.isScam || peer.isFake {
            addition.width += 20
        }
        if peer.isVerified && peer.emojiStatus != nil, !left {
            addition.width += 18
        }
        return isBig ? NSMakeSize(20 + addition.width, 20 + addition.height) : NSMakeSize(16 + addition.width, 16 + addition.height)
    }

    fileprivate func makeProfileStatusLayer() -> LoomHostedLayer? {
        guard let context else { return nil }
        let peer = state.previewProfilePeer()
        return SelectColorHooks.shared.makeProfileStatusLayer(peer, context, profileStatusAccent(context))
    }

    fileprivate func collectionIcon(fileId: Int64, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let context, let file = state.getCollections(dest: destination).lazy.compactMap({ $0.gift?.file }).first(where: { $0.fileId.id == fileId }) else {
            update(nil, false)
            return nil
        }
        let size = NSMakeSize(18, 18)
        let holder: InlineStickerItemLayer? = InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: context.isLite(.emoji) ? .framesCount(1) : .playCount(1), shimmerColor: .init(color: .clear, circle: false), contentDidUpdate: { image in
            update(image, false)
        })
        holder?.superview = hostView
        holder?.isPlayable = true
        return LoomImageRequest {
            holder?.superview = nil
            holder?.isPlayable = false
        }
    }

    fileprivate func previewItem(width: CGFloat) -> HostedRowItem? {
        guard let context, width > 0 else { return nil }
        let previewTheme = sizedPreviewTheme()
        let themePtr = ObjectIdentifier(previewTheme)
        if let cached = previewCache, cached.rev == revision, cached.width == width, cached.themePtr == themePtr {
            return cached.item
        }
        let fakePeerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(0))
        let chatInteraction = SelectColorHooks.shared.makeSelectColorPreviewContext(context, .peer(fakePeerId), true, true, true)
        let previewPeer: Peer?
        if let user = source.peer as? TelegramUser {
            previewPeer = TelegramUser(id: fakePeerId, accessHash: user.accessHash, firstName: user.firstName, lastName: user.lastName, username: user.username, phone: user.phone, photo: user.photo, botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: state.emojiStatus, usernames: [], storiesHidden: nil, nameColor: state.selected, backgroundEmojiId: state.backgroundEmojiId, profileColor: state.selected?.nameColor, profileBackgroundEmojiId: state.backgroundEmojiId, subscriberCount: nil, verificationIconFileId: nil)
        } else if let channel = source.peer as? TelegramChannel {
            previewPeer = TelegramChannel(id: fakePeerId, accessHash: channel.accessHash, title: channel.title, username: channel.username, photo: channel.profileImageRepresentations, creationDate: channel.creationDate, version: channel.version, participationStatus: channel.participationStatus, info: channel.info, flags: channel.flags, restrictionInfo: channel.restrictionInfo, adminRights: channel.adminRights, bannedRights: channel.bannedRights, defaultBannedRights: channel.defaultBannedRights, usernames: channel.usernames, storiesHidden: channel.storiesHidden, nameColor: state.selected?.nameColor, backgroundEmojiId: state.backgroundEmojiId, profileColor: state.selected?.nameColor, profileBackgroundEmojiId: state.backgroundEmojiId, emojiStatus: state.emojiStatus, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        } else {
            previewPeer = nil
        }
        guard let previewPeer else { return nil }
        let firstMessage = Message(stableId: 0, stableVersion: 0, id: MessageId(peerId: previewPeer.id, namespace: 0, id: 0), globallyUniqueId: 0, groupingKey: 0, groupInfo: nil, threadId: nil, timestamp: 60 * 18 + 60 * 60 * 18, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: previewPeer, text: L.selectColor.message1, attributes: [], media: [], peers: SimpleDictionary([previewPeer.id: previewPeer]), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let timestamp1: Int32 = 60 * 20 + 60 * 60 * 18
        let media = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: "photo", websiteName: appName, title: L.selectColor.message2PreviewTitle, text: L.selectColor.message2PreviewText, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: nil)))
        let secondMessage = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: previewPeer.id, namespace: 0, id: 1), globallyUniqueId: 0, groupingKey: 0, groupInfo: nil, threadId: nil, timestamp: timestamp1, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: previewPeer, text: L.selectColor.message2, attributes: [ReplyMessageAttribute(messageId: firstMessage.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)], media: [media], peers: SimpleDictionary([previewPeer.id: previewPeer]), associatedMessages: SimpleDictionary([firstMessage.id: firstMessage]), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let item = SelectColorHooks.shared.makeChatPreviewItem(NSMakeSize(width, 0), chatInteraction, secondMessage, previewTheme)
        _ = item.makeSize(max(1, width - 28), oldWidth: 0)
        let rowHeight = item.height + 24
        chatInteraction.getGradientOffsetRect = {
            CGRect(origin: NSMakePoint(0, rowHeight), size: NSMakeSize(width, rowHeight))
        }
        previewCache = (revision, width, themePtr, item)
        return item
    }

    private func measurePreview(width: CGFloat) -> CGSize? {
        guard let item = previewItem(width: width) else { return nil }
        return CGSize(width: width, height: item.height)
    }

    private func showEmojiPanel(type: SelectColorType, anchorId: String, call: LoomCall) {
        guard let context, let view = call.origin as? LoomView, let anchor = view.popoverAnchor(id: anchorId) else { return }
        let selectedBg: SelectColorEmojiSelectedItem? = backgroundIcon(type).flatMap { .init(source: .custom($0), type: .normal) }
        let nameColor: PeerColor? = type == .name ? state.selected : state.selected_profile
        let colors = nameColor.map { getColor($0, type) }
        let interactions = SelectColorHooks.shared.makeEntertainmentInteractions(.emoji, peerId)
        weak var picker: ViewController?
        interactions.selectColorSendAnimatedEmoji = { [weak self] sticker, _, _, _, _ in
            guard let self else { return }
            let fileId: Int64? = sticker.file._parse().mimeType.hasPrefix("bundle") ? nil : sticker.file.fileId.id
            self.mutateState { current in
                switch type {
                case .name: current.backgroundEmojiId = fileId
                case .profile: current.backgroundEmojiId_profile = fileId
                }
            }
            picker?.closePopover()
        }
        guard let emojis = AppActions.perform(.selectColorMakeEmojisController, context, (.backgroundIcon, selectedBg.map { [$0] } ?? [], colors?.main ?? theme.colors.text, interactions, .peer(peerId))) ?? nil else { return }
        emojis._frameRect = NSMakeRect(0, 0, 350, 300)
        picker = emojis
        showPopover(for: anchor, with: emojis, static: true)
    }

    private func showEmojiPack() {
        guard let context else { return }
        let updated: (StickerPackCollectionInfo?) -> Void = { [weak self] info in
            self?.mutateState { current in
                current.emojiPack = info
            }
        }
        var native: [String: Any] = ["updated": updated]
        if let selected = state.emojiPack {
            native["selected"] = selected
        }
        LoomScreens.open("channel.groupemojipack", context: context, native: native, presentation: .push)
    }

    private func showChannelWallpaper() {
        guard let context else { return }
        let actual = state.actualWallpaper
        let current = state.wallpaper
        if let controller = SelectColorHooks.shared.makeChannelWallpapersController(context, peerId, source.isGroup, state.boostLevel, (actual != current, current), { [weak self] value in
                self?.mutateState { current in
                    if let value = value {
                        current.theme = current.theme.withUpdatedWallpaper(.init(wallpaper: .init(value), associated: nil))
                    } else {
                        current.theme = current.theme.withUpdatedWallpaper(theme.wallpaper)
                    }
                    current.wallpaper = value
                }
            }) {
            showModal(with: controller, for: context.window)
        }
    }

    private func openBoost() {
        guard let context, let status = state.status else { return }
        if let controller = AppActions.perform(.selectColorMakeBoostInfoController, context, (source.peer, status, state.myStatus, .basic)) ?? nil {
            showModal(with: controller, for: context.window)
        }
    }

    private func wearCollectible(_ unique: StarGift.UniqueGift) {
        switch destination {
        case .all, .profile:
            guard let file = unique.modelFile, let patternFile = unique.patternFile else { return }
            for attr in unique.attributes {
                if case let .backdrop(_, _, innerColor, outerColor, patternColor, textColor, _) = attr {
                    mutateState { current in
                        current.rememberSelectionBeforeGift()
                        current.emojiStatus = .init(content: .starGift(id: unique.id, fileId: file.fileId.id, title: unique.title, slug: unique.slug, patternFileId: patternFile.fileId.id, innerColor: innerColor, outerColor: outerColor, patternColor: patternColor, textColor: textColor), expirationDate: nil)
                        current.selected_profile = .preset(.other(outerColor))
                        current.backgroundEmojiId_profile = patternFile.fileId.id
                        current.emojiStatusGift = unique
                    }
                    break
                }
            }
        case .name:
            guard let color = unique.peerColor else { return }
            mutateState { current in
                current.rememberSelectionBeforeGift()
                current.selected = .collectible(color)
                current.selected_Gift = unique
            }
        }
    }

    private func selectCollection(tabId: Int64) {
        guard let context else { return }
        let collections = state.getCollections(dest: destination)
        guard let value = collections.first(where: { $0.tabId == tabId }) else { return }
        mutateState { current in
            if current.selectedCollection != value {
                current.deselectGift()
            }
            current.selectedCollection = value
        }
        if let stableId = value.stableId {
            let resaleContext = resaleContexts[stableId] ?? ResaleGiftsContext(account: context.account, giftId: stableId, forCrafting: false)
            if SelectColorHooks.shared.restrictGiftResaleToStars() {
                resaleContext.updateCurrencyFilter(.stars)
            }
            resaleContexts[stableId] = resaleContext
            resaleContextDisposable.set((resaleContext.state |> deliverOnMainQueue).start(next: { [weak self] resaleState in
                self?.mutateState { current in
                    current.resaleState[stableId] = resaleState
                }
            }))
        } else {
            resaleContextDisposable.set(nil)
        }
    }

    private func loadMore() {
        nameGiftsContext?.loadMore()
        profileGiftsContext?.loadMore()
        for resale in resaleContexts.values {
            resale.loadMore()
        }
    }

    private func buyAndApplyGift(_ gift: StarGift.UniqueGift, needClose: Bool, call: LoomCall?, closedEvent: String?) {
        guard let context, !gift.isListedOnchain, let collectionId = state.selectedCollection.stableId else { return }
        guard SelectColorHooks.shared.giftHasResellStars(gift, context), let resaleContext = resaleContexts[collectionId] else { return }
        let peerSignal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue
        let starsFormSignal: Signal<BotPaymentForm?, BotPaymentFormRequestError>
        if gift.resellForTonOnly {
            starsFormSignal = .single(nil)
        } else {
            starsFormSignal = context.engine.payments.fetchBotPaymentForm(source: .starGiftResale(slug: gift.slug, toPeerId: peerId, ton: false, hideName: true, text: nil, entities: nil), themeParams: nil)
                |> map(Optional.init)
        }
        let tonFormSignal = context.engine.payments.fetchBotPaymentForm(source: .starGiftResale(slug: gift.slug, toPeerId: peerId, ton: true, hideName: true, text: nil, entities: nil), themeParams: nil)
        _ = showModalProgress(signal: combineLatest(peerSignal |> castError(BotPaymentFormRequestError.self), starsFormSignal, tonFormSignal), for: context.window).start(next: { [weak self] peer, starsForm, tonForm in
            if let self, let peer {
                self.presentBuyConfirmation(gift: gift, peer: peer, starsForm: starsForm ?? tonForm, tonForm: tonForm, resaleContext: resaleContext, needClose: needClose, call: call, closedEvent: closedEvent)
            }
        })
    }

    private func presentBuyConfirmation(gift: StarGift.UniqueGift, peer: EnginePeer, starsForm: BotPaymentForm, tonForm: BotPaymentForm, resaleContext: ResaleGiftsContext, needClose: Bool, call: LoomCall?, closedEvent: String?) {
        guard let context else { return }
        var buyForSelected: CurrencyAmount.Currency = gift.resellForTonOnly ? .ton : .stars
        var modifyData: ((ModalAlertData) -> Void)?
        var getData: () -> ModalAlertData = { .init(info: "") }
        getData = {
            let form = buyForSelected == .stars ? starsForm : tonForm
            let fullAmount = form.invoice.prices.first?.amount ?? 0
            let resellStars = CurrencyAmount(amount: StarsAmount(value: fullAmount, nanos: 0), currency: buyForSelected).fullyFormatted
            let infoText = peer.id == context.peerId
                ? L.star.nftGiftBuyConfirmSelf(gift.title, resellStars)
                : L.star.nftGiftBuyConfirm(gift.title, resellStars, peer._asPeer().displayTitle)
            return ModalAlertData(title: L.star.nftGiftConfirmTitle, info: infoText, description: nil, ok: L.star.nftGiftConfirmOk(resellStars), options: [], mode: .confirm(text: L.modal.cancel, isThird: false), header: SelectColorHooks.shared.makeBuyGiftHeader(gift, peer, context, gift.resellForTonOnly, buyForSelected, { updated in
                buyForSelected = updated
                modifyData?(getData())
            }), footer: SelectColorHooks.shared.makeGiftAttributesFooter(gift))
        }

        showModalAlert(for: context.window, data: getData(), completion: { [weak self] _ in
            guard let self, let context = self.context else { return }
            let myBalance = (buyForSelected == .stars ? self.state.myBalance : self.state.myTonBalance) ?? StarsAmount(value: 0, nanos: 0)
            let form = buyForSelected == .stars ? starsForm : tonForm
            let fullAmount = form.invoice.prices.first?.amount ?? 0
            let resellAmount = CurrencyAmount(amount: StarsAmount(value: fullAmount, nanos: 0), currency: buyForSelected).fullyFormatted
            if fullAmount > myBalance.value {
                if buyForSelected == .ton {
                    LoomScreens.open("ton.add_funds", context: context, state: ["tonAmount": .int(Int(fullAmount - myBalance.value))], presentation: .modal)
                } else {
                    if let controller = SelectColorHooks.shared.makeBuyStarsModal(context, fullAmount) {
                        showModal(with: controller, for: context.window)
                    }
                }
            } else {
                _ = showModalProgress(signal: context.engine.payments.sendStarsPaymentForm(formId: form.id, source: .starGiftResale(slug: gift.slug, toPeerId: self.peerId, ton: buyForSelected == .ton, hideName: true, text: nil, entities: nil)), for: context.window).startStandalone(next: { [weak self] result in
                    guard let self, let context = self.context else { return }
                    if case let .done(_, _, uniqueStarGift) = result {
                        SelectColorHooks.shared.playStarsConfetti(context.window)
                        context.starsContext.load(force: true)
                        context.tonContext.load(force: true)
                        context.starsSubscriptionsContext.load(force: true)
                        resaleContext.removeStarGift(gift: .unique(gift))
                        self.currentGiftsContext()?.insertStarGifts(gifts: uniqueStarGift.flatMap { [$0] } ?? [])
                        self.mutateState { current in
                            current.selectedCollection = .all
                            current.selected_Gift = uniqueStarGift?.gift.unique
                        }
                        let successText = peer.id == context.peerId
                            ? L.star.nftGiftBuySuccessSelf(gift.title, resellAmount)
                            : L.star.nftGiftBuySuccess(gift.title, resellAmount, peer._asPeer().displayTitle)
                        showModalText(for: context.window, text: successText)
                        if needClose, let closedEvent {
                            call?.send(closedEvent, [])
                        }
                    }
                }, error: { error in
                    let text: String
                    switch error {
                    case .alreadyPaid: text = L.checkout.errorInvoiceAlreadyPaid
                    case .generic: text = L.unscoped.unknownError
                    case .paymentFailed: text = L.checkout.errorPaymentFailed
                    case .precheckoutFailed: text = L.checkout.errorPrecheckoutFailed
                    case .starGiftOutOfStock: text = L.gift.soldOutError
                    case .disallowedStarGift: text = L.gift.sendDisallowError
                    case .starGiftUserLimit: text = L.gift.optionsGiftBuyLimitReached
                    case let .serverProvided(value): text = value
                    }
                    showModalText(for: context.window, text: text)
                })
            }
        }, takeNewData: { f in
            modifyData = f
        })
    }

    private func apply(call: LoomCall, savedEvent: String, failedEvent: String, closedEvent: String) {
        guard let context, saveAction.isActive, !saveAction.isPending else { return }
        guard let view = call.origin as? NSView else { return }
        let window = (view.window as? Window) ?? context.window

        if case .account = source {
            guard state.peer.id == context.peerId, state.peer._asPeer() is TelegramUser else { return }
        }

        if case .peerId(peerId) = state.selected_Gift?.owner {
        } else if let unique = state.selected_Gift {
            buyAndApplyGift(unique, needClose: true, call: call, closedEvent: closedEvent)
            return
        }

        let nameColor = state.selected ?? state.peer.nameColor ?? .preset(.blue)
        let backgroundEmojiId = state.backgroundEmojiId
        let profileColor = state.selected_profile
        let profileBackgroundEmojiId = state.backgroundEmojiId_profile
        let emojiStatus = state.emojiStatus
        let emojiStatusGift = state.emojiStatusGift
        let wallpaper = state.wallpaper
        let actualWallpaper = state.actualWallpaper
        let emojiPack = state.emojiPack
        let actualEmojiPack = state.actualEmojiPack

        func performSave() {
            var signals: [Signal<Never, SelectColorSaveError>] = []
            switch source {
            case .account:
                signals.append(context.engine.accountData.updateNameColorAndEmoji(nameColor: nameColor.getUpdate(backgroundEmojiId), profileColor: profileColor?.nameColor, profileBackgroundEmojiId: profileBackgroundEmojiId) |> ignoreValues |> mapError { _ in SelectColorSaveError.generic })
            case .channel, .group:
                signals.append(context.engine.peers.updatePeerNameColorAndEmoji(peerId: peerId, nameColor: nameColor.nameColor ?? .blue, backgroundEmojiId: backgroundEmojiId, profileColor: profileColor?.nameColor, profileBackgroundEmojiId: profileBackgroundEmojiId) |> ignoreValues |> mapError { _ in SelectColorSaveError.generic })
                if emojiPack != actualEmojiPack {
                    signals.append(context.engine.peers.updateGroupSpecificEmojiset(peerId: peerId, info: emojiPack) |> ignoreValues |> mapError { _ in SelectColorSaveError.generic })
                }
            }

            signals.append(SelectColorStatusUpdate.request(context: context, peer: state.peer, status: emojiStatus, gift: emojiStatusGift))
            if wallpaper != actualWallpaper {
                if let wallpaper = wallpaper {
                    switch wallpaper {
                    case let .file(file):
                        let rep = TelegramMediaImageRepresentation(dimensions: file.file.dimensions ?? .init(CGSize(width: 1024, height: 1024)), resource: file.file.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
                        context.account.pendingPeerMediaUploadManager.add(peerId: peerId, content: .wallpaper(wallpaper: .image([rep], file.settings), forBoth: false))
                    default:
                        signals.append(context.engine.themes.setChatWallpaper(peerId: peerId, wallpaper: wallpaper, forBoth: false) |> mapError { _ in SelectColorSaveError.generic })
                    }
                } else {
                    signals.append(context.engine.themes.setChatWallpaper(peerId: peerId, wallpaper: nil, forBoth: false) |> mapError { _ in SelectColorSaveError.generic })
                }
            }

            let clearSaving: () -> Void = { [weak self] in
                self?.mutateState { $0.saving = false }
            }
            saveAction.perform(signal: combineLatest(signals) |> ignoreValues, window: window, canPresent: { [weak view, weak window] in
                guard let view, let window else { return false }
                return view.window === window
            }, started: { [weak self] in
                self?.mutateState { $0.saving = true }
            }, cancelled: clearSaving, failed: { [weak view, weak window, weak saveAction] in
                clearSaving()
                if let view, let window, saveAction?.isActive == true, view.window === window {
                    call.send(failedEvent, [])
                }
            }, completed: {
                clearSaving()
                call.send(savedEvent, [])
            })
        }

        let peer = source.peer
        switch source {
        case .channel, .group:
            guard let stats = state.status else { return }
            let myStatus = state.myStatus
            let nameColorLevel: Int32
            let nameIconLevel: Int32
            let profileColorLevel: Int32
            let profileIconLevel: Int32
            let emojiStatusLevel: Int32
            let emojiPackLevel: Int32
            let wallpaperLevel: Int32
            let customWallpaperLevel: Int32

            switch source {
            case .channel:
                emojiPackLevel = 0
                nameColorLevel = context.peerNameColors.nameColorsChannelMinRequiredBoostLevel[state.selected?.nameColor?.rawValue ?? 0] ?? 0
                nameIconLevel = premiumConfiguration.minChannelNameIconLevel
                profileColorLevel = context.peerNameColors.nameColorsChannelMinRequiredBoostLevel[state.selected_profile?.nameColor?.rawValue ?? 0] ?? 0
                profileIconLevel = premiumConfiguration.minChannelProfileIconLevel
                emojiStatusLevel = premiumConfiguration.minChannelEmojiStatusLevel
                wallpaperLevel = premiumConfiguration.minChannelWallpaperLevel
                customWallpaperLevel = premiumConfiguration.minChannelCustomWallpaperLevel
            case .group:
                nameColorLevel = 0
                nameIconLevel = 0
                profileColorLevel = context.peerNameColors.nameColorsGroupMinRequiredBoostLevel[state.selected_profile?.nameColor?.rawValue ?? 0] ?? 0
                profileIconLevel = premiumConfiguration.minGroupProfileIconLevel
                emojiStatusLevel = premiumConfiguration.minGroupEmojiStatusLevel
                emojiPackLevel = premiumConfiguration.minGroupEmojiPackLevel
                wallpaperLevel = premiumConfiguration.minGroupWallpaperLevel
                customWallpaperLevel = premiumConfiguration.minGroupCustomWallpaperLevel
            case .account:
                return
            }

            if wallpaper != actualWallpaper, let wallpaper = wallpaper {
                switch wallpaper {
                case .emoticon:
                    if stats.level < wallpaperLevel {
                        if let controller = AppActions.perform(.selectColorMakeBoostInfoController, context, (peer, stats, myStatus, .wallpaper(wallpaperLevel))) ?? nil {
                            showModal(with: controller, for: context.window)
                        }
                        return
                    }
                default:
                    if stats.level < customWallpaperLevel {
                        if let controller = AppActions.perform(.selectColorMakeBoostInfoController, context, (peer, stats, myStatus, .wallpaper(customWallpaperLevel))) ?? nil {
                            showModal(with: controller, for: context.window)
                        }
                        return
                    }
                }
            }

            if stats.level < nameColorLevel, nameColor != peer.nameColor {
                if let controller = AppActions.perform(.selectColorMakeBoostInfoController, context, (peer, stats, myStatus, .nameColor(nameColorLevel))) ?? nil {
                    showModal(with: controller, for: context.window)
                }
            } else if stats.level < nameIconLevel, backgroundEmojiId != peer.backgroundEmojiId {
                if let controller = AppActions.perform(.selectColorMakeBoostInfoController, context, (peer, stats, myStatus, .nameIcon(nameIconLevel))) ?? nil {
                    showModal(with: controller, for: context.window)
                }
            } else if stats.level < profileColorLevel, profileColor?.nameColor != peer.profileColor {
                if let controller = AppActions.perform(.selectColorMakeBoostInfoController, context, (peer, stats, myStatus, .profileColor(profileColorLevel))) ?? nil {
                    showModal(with: controller, for: context.window)
                }
            } else if stats.level < profileIconLevel, profileBackgroundEmojiId != peer.profileBackgroundEmojiId {
                if let controller = AppActions.perform(.selectColorMakeBoostInfoController, context, (peer, stats, myStatus, .profileIcon(profileIconLevel))) ?? nil {
                    showModal(with: controller, for: context.window)
                }
            } else if stats.level < emojiStatusLevel, emojiStatus != peer.emojiStatus {
                if let controller = AppActions.perform(.selectColorMakeBoostInfoController, context, (peer, stats, myStatus, .emojiStatus(emojiStatusLevel))) ?? nil {
                    showModal(with: controller, for: context.window)
                }
            } else if stats.level < emojiPackLevel, emojiPack != actualEmojiPack {
                if let controller = AppActions.perform(.selectColorMakeBoostInfoController, context, (peer, stats, myStatus, .emojiPack(emojiPackLevel))) ?? nil {
                    showModal(with: controller, for: context.window)
                }
            } else {
                performSave()
            }
        case .account:
            if context.isPremium {
                performSave()
            }
        }
    }
}

private final class SelectColorImages: LoomImageSource {
    private weak var session: SelectColorSession?
    private let fallback: LoomImageSource?

    init(session: SelectColorSession, fallback: LoomImageSource?) {
        self.session = session
        self.fallback = fallback
    }

    private func owns(_ name: String) -> Bool {
        name.hasPrefix("selectColorFill:") || name.hasPrefix("selectColorRing:") || name.hasPrefix("selectColorBoost:") || name.hasPrefix("selectColorIcon:") || name.hasPrefix(Self.collectionIconPrefix)
    }

    private static let collectionIconPrefix = "selectColorCollectionIcon:"

    func handles(_ name: String) -> Bool {
        owns(name) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !owns(name) && fallback?.appliesTransforms(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if owns(name) {
            if name.hasPrefix(Self.collectionIconPrefix) {
                guard let session, let fileId = Int64(name.dropFirst(Self.collectionIconPrefix.count)) else {
                    update(nil, false)
                    return nil
                }
                return session.collectionIcon(fileId: fileId, update: update)
            }
            if name.hasPrefix("selectColorFill:") || name.hasPrefix("selectColorRing:") {
                update(session?.swatchImage(name), false)
            } else if name.hasPrefix("selectColorBoost:") {
                update(session?.boostBadgeImage(name), false)
            } else if name.hasPrefix("selectColorIcon:") {
                update(session?.iconImage(name), false)
            }
            return nil
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if owns(name) {
            return loadImage(name, size: size, scale: scale, update: update)
        }
        guard let fallback else { return nil }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }
}

private final class SelectColorProfileBgHost: LoomHostedLayer {
    let layer = CALayer()
    private weak var session: SelectColorSession?
    private let backgroundGradientLayer = SimpleGradientLayer()
    private let avatarBackgroundGradientLayer = SimpleGradientLayer()
    private var uniqueBackgroundHost: (any SelectColorUniqueBackgroundHost)?
    private let patternContainer = SimpleLayer()
    private var patternLayers: [SimpleLayer] = []
    private var patternTarget: InlineStickerItemLayer?
    private var lastKey = ""
    private var lastSize: CGSize = .zero

    init(session: SelectColorSession) {
        self.session = session
        layer.masksToBounds = true
        backgroundGradientLayer.anchorPoint = .zero
        backgroundGradientLayer.type = .radial
        backgroundGradientLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        backgroundGradientLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        layer.addSublayer(backgroundGradientLayer)

        avatarBackgroundGradientLayer.anchorPoint = .zero
        avatarBackgroundGradientLayer.type = .radial
        avatarBackgroundGradientLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        avatarBackgroundGradientLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        let numSteps = 6
        avatarBackgroundGradientLayer.colors = (0 ..< numSteps).map { i in
            let step: CGFloat = 1.0 - CGFloat(i) / CGFloat(numSteps - 1)
            return NSColor.white.withAlphaComponent(0.2 * pow(step, 2.0)).cgColor
        }
        layer.addSublayer(avatarBackgroundGradientLayer)

        patternContainer.masksToBounds = false
        layer.addSublayer(patternContainer)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme loomTheme: LoomTheme) {
        guard size.width > 0, size.height > 0, let data = session?.profileBackdropData() else { return }
        let key = element.style.image
        let needsUpdate = key != lastKey || size != lastSize
        guard needsUpdate else { return }
        lastKey = key
        lastSize = size

        let bounds = CGRect(origin: .zero, size: size)
        backgroundGradientLayer.frame = bounds
        avatarBackgroundGradientLayer.frame = bounds.focus(NSMakeSize(300, 300))

        if let uniqueEmojiStatus = data.uniqueEmojiStatus {
            backgroundGradientLayer.isHidden = true
            avatarBackgroundGradientLayer.isHidden = true
            patternContainer.isHidden = true
            patternTarget = nil
            let bg: (any SelectColorUniqueBackgroundHost)?
            if let existing = uniqueBackgroundHost {
                bg = existing
            } else if let created = SelectColorHooks.shared.makeUniqueProfileBackdrop() {
                layer.insertSublayer(created.layer, above: avatarBackgroundGradientLayer)
                uniqueBackgroundHost = created
                bg = created
            } else {
                bg = nil
            }
            bg?.updateProfile(context: data.context, emojiStatus: uniqueEmojiStatus, bounds: bounds, scale: scale, colorSpace: space, avatarCenter: CGPoint(x: size.width / 2, y: 90), avatarSize: 120, defaultHeight: size.height, gradientCenter: CGPoint(x: 0.5, y: 0.5))
        } else {
            uniqueBackgroundHost?.layer.removeFromSuperlayer()
            uniqueBackgroundHost = nil

            if let colors = data.nameColor {
                backgroundGradientLayer.isHidden = false
                backgroundGradientLayer.colors = [colors.main.cgColor, (colors.secondary ?? colors.main).cgColor]
                avatarBackgroundGradientLayer.isHidden = false
            } else {
                backgroundGradientLayer.isHidden = true
                avatarBackgroundGradientLayer.isHidden = true
            }

            if let emojiId = data.emojiId {
                patternContainer.isHidden = false
                let darkensCover = data.nameColor != nil
                let patternColor: NSColor = darkensCover ? .black : theme.colors.text.withAlphaComponent(0.3)
                if patternTarget?.fileId != emojiId || patternTarget?.textColor != patternColor {
                    let target = InlineStickerItemLayer(account: data.context.account, inlinePacksContext: data.context.inlinePacksContext, emoji: .init(fileId: emojiId, file: nil, emoji: clown), size: NSMakeSize(64, 64), playPolicy: .loop, textColor: patternColor, contentDidUpdate: { [weak self] image in
                        self?.patternLayers.forEach { $0.contents = image }
                    })
                    target.noDelayBeforeplay = true
                    target.isPlayable = true
                    patternTarget = target
                }
                layoutPattern(size: size, patternColor: patternColor, darkensCover: darkensCover)
            } else {
                patternContainer.isHidden = true
                patternTarget = nil
            }
        }
    }

    private func layoutPattern(size: CGSize, patternColor: NSColor, darkensCover: Bool) {
        let spawnSize = NSMakeSize(180, 180)
        let originX = floor((size.width - spawnSize.width) / 2)
        let center = CGPoint(x: originX + spawnSize.width / 2, y: 30 + spawnSize.height / 2 - 30)
        patternContainer.frame = CGRect(origin: center, size: spawnSize)
        var count = 0
        var lokiRng = SelectColorPatternRng(seed0: 123, seed1: 0, seed2: 0)
        for row in 0 ..< 4 {
            let angleSpan: CGFloat = CGFloat.pi * 2.0 / 8.0
            for i in 0 ..< 8 {
                let baseItemDistance: CGFloat = 80 + CGFloat(row) * 28.0
                let itemDistanceFraction = max(0.0, min(1.0, baseItemDistance / 140.0))
                let itemScaleFraction = patternScaleValueAt(fraction: 0, t: itemDistanceFraction, reverse: false)
                let itemDistance = baseItemDistance * (1.0 - itemScaleFraction) + 20.0 * itemScaleFraction
                var itemAngle = -CGFloat.pi * 0.5 + CGFloat(i) * angleSpan
                if row % 2 != 0 {
                    itemAngle += angleSpan * 0.5
                }
                let itemPosition = CGPoint(x: cos(itemAngle) * itemDistance, y: sin(itemAngle) * itemDistance)
                let itemScale: CGFloat = 0.7 + CGFloat(lokiRng.next()) * (1.0 - 0.7)
                let itemSize: CGFloat = floor(26.0 * itemScale)
                let itemFrame = CGSize(width: itemSize, height: itemSize).centered(around: itemPosition)
                let itemLayer: SimpleLayer
                if patternLayers.count > count {
                    itemLayer = patternLayers[count]
                } else {
                    itemLayer = SimpleLayer()
                    itemLayer.contents = patternTarget?.contents
                    patternContainer.addSublayer(itemLayer)
                    patternLayers.append(itemLayer)
                }
                itemLayer.frame = itemFrame
                itemLayer.layerTintColor = patternColor.cgColor
                if darkensCover {
                    let ellipse = hypot(itemPosition.x / 190.0, itemPosition.y / 90.0)
                    itemLayer.compositingFilter = "overlayBlendMode"
                    itemLayer.opacity = Float(0.6 * max(0.0, 1.0 - ellipse / sqrt(2.0)) * (1.0 - itemScaleFraction))
                } else {
                    itemLayer.compositingFilter = nil
                    itemLayer.opacity = Float((1.0 - CGFloat(row) / 5.0) * (1.0 - itemScaleFraction))
                }
                count += 1
            }
        }
    }
}

private final class SelectColorPreviewControl: LoomNativeControl {
    let view: NSView = NSView()
    private weak var session: SelectColorSession?
    private var rowView: HostedRowView?
    private var lastKey = ""
    private var lastWidth: CGFloat = 0

    init(session: SelectColorSession) {
        self.session = session
    }

    func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
        let width = element.frame.width
        guard width > 0, let item = session?.previewItem(width: width) else { return }
        let key = element.style.image
        let rowFrame = NSMakeRect(0, 0, width, item.height)
        if let rowView, rowView.item === item, lastKey == key, lastWidth == width {
            rowView.frame = rowFrame
            return
        }
        lastKey = key
        lastWidth = width

        let current: HostedRowView
        if let rowView, type(of: rowView) == item.viewClass() {
            current = rowView
        } else {
            rowView?.removeFromSuperview()
            guard let cls = item.viewClass() as? HostedRowView.Type else { return }
            current = cls.init(frame: rowFrame)
            view.addSubview(current)
            rowView = current
        }
        current.frame = rowFrame
        current.set(item: item, animated: false)
        SelectColorHooks.shared.updateChatPreviewBackground(current, true)
    }
}

private struct SelectColorPatternRng {
    private var seed: Float

    init(seed0: UInt, seed1: UInt, seed2: UInt) {
        let s0 = UInt32(truncatingIfNeeded: seed0) &* 1099087573
        let s1 = UInt32(truncatingIfNeeded: seed1) &* 1099087573
        let s2 = UInt32(truncatingIfNeeded: seed2) &* 1099087573
        let mixed = Self.mix(Self.mix(Self.mix(s0) ^ s1) ^ s2)
        self.seed = Float(mixed) * 2.3283064365387e-10
    }

    mutating func next() -> Float {
        let hashed = UInt32(self.seed * Float(1099087573 as UInt32))
        let previous = self.seed
        self.seed = Float(Self.mix(hashed)) * 2.3283064365387e-10
        return previous
    }

    private static func tausStep(_ z: UInt32, _ s1: UInt32, _ s2: UInt32, _ s3: UInt32, _ mask: UInt32) -> UInt32 {
        let b = ((z &<< s1) ^ z) &>> s2
        return ((z & mask) &<< s3) ^ b
    }

    private static func mix(_ value: UInt32) -> UInt32 {
        let z1 = tausStep(value, 13, 19, 12, 429496729)
        let z2 = tausStep(value, 2, 25, 4, 4294967288)
        let z3 = tausStep(value, 3, 11, 17, 429496280)
        let z4 = value &* 1664525 &+ 1013904223
        return z1 ^ z2 ^ z3 ^ z4
    }
}
