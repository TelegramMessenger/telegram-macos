import AppAnalytics
import Foundation
import ColorPalette
import FeatureNavigation
import InlineStickerLayer
import InputDataUI
import PlatformServices
import LoomCore
import SettingsState
import LoomTelegramAPI
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import HostedRows
import FoundationUtils; import Colors
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import ThemeSettings
import UniqueGiftBackground

enum SelectColorType: String {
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

    var isGroup: Bool { if case .group = self { return true }; return false }
    var peer: Peer {
        switch self {
        case .account(let peer), .channel(let peer), .group(let peer): return peer
        }
    }
    var peerId: PeerId { peer.id }

    func nameColor(_ type: SelectColorType) -> PeerColor? {
        type == .name ? peer.nameColor : peer.profileColor.flatMap { .preset($0) }
    }

    func backgroundIcon(_ type: SelectColorType) -> Int64? {
        type == .name ? peer.backgroundEmojiId : peer.profileBackgroundEmojiId
    }
}

struct SelectColorState: Equatable {
    var boostLevel: Int32 {
        if let status { return Int32(status.level) }
        return (peer._asPeer() as? TelegramChannel)?.approximateBoostLevel ?? 0
    }

    var wearable: [StarGift.UniqueGift] = []
    var collections: [StarGift.Gift] = []
    var selectedCollectionId: Int64? = nil
    var resaleState: [Int64: ResaleGiftsContext.State] = [:]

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

    var subscribers: Int?
    var theme: TelegramPresentationTheme
    var wallpaper: TelegramWallpaper?
    var actualWallpaper: TelegramWallpaper?
    var emojiPack: StickerPackCollectionInfo?
    var actualEmojiPack: StickerPackCollectionInfo?
    var emojiPackFile: TelegramMediaFile?
    var myBalance: StarsAmount?
    var myTonBalance: StarsAmount?

    static func colorKey(_ color: PeerColor?) -> String {
        switch color {
        case let .preset(value)?: String(value.rawValue)
        case .collectible?: color?.collectibleId.map { "collectible:\($0)" } ?? ""
        case nil: ""
        }
    }

    static func statusKey(_ status: PeerEmojiStatus?) -> String {
        guard let status else { return "" }
        let expiry = status.expirationDate.map { ":\($0)" } ?? ""
        return switch status.content {
        case let .emoji(fileId): "emoji:\(fileId)\(expiry)"
        case let .starGift(id, _, _, _, _, _, _, _, _): "gift:\(id)\(expiry)"
        }
    }

    static func saved(of peer: Peer) -> Value {
        [
            "nameColor": .string(colorKey(peer.nameColor)),
            "nameIcon": key(peer.backgroundEmojiId),
            "profileColor": .string(colorKey(peer.profileColor.map { .preset($0) })),
            "profileIcon": key(peer.profileBackgroundEmojiId),
            "status": .string(statusKey(peer.emojiStatus)),
        ]
    }

    var selection: Value {
        [
            "nameColor": .string(Self.colorKey(selected)),
            "nameIcon": Self.key(backgroundEmojiId),
            "nameGift": Self.key(selected_Gift?.id),
            "profileColor": .string(Self.colorKey(selected_profile)),
            "profileIcon": Self.key(backgroundEmojiId_profile),
            "status": .string(Self.statusKey(emojiStatus)),
            "statusFile": (emojiStatus?.fileId).map { .string(String($0)) } ?? .null,
            "statusGift": Self.key(emojiStatusGift?.id),
        ]
    }

    static func profileColor(of peer: EnginePeer) -> PeerColor? {
        if case let .starGift(_, _, _, _, _, innerColor, _, _, _) = peer.emojiStatus?.content { return .preset(.other(innerColor)) }
        return peer.profileColor.flatMap { .preset($0) }
    }

    func nameColor(over now: EnginePeer) -> (color: PeerColor, emojiId: Int64?) {
        let chosen = selected ?? peer.nameColor
        return ((chosen != peer.nameColor ? chosen : now.nameColor) ?? .preset(.blue),
                backgroundEmojiId != peer.backgroundEmojiId ? backgroundEmojiId : now.backgroundEmojiId)
    }

    func profileColor(over now: EnginePeer) -> (color: PeerNameColor?, emojiId: Int64?) {
        (selected_profile != Self.profileColor(of: peer) ? selected_profile?.nameColor : now.profileColor,
         backgroundEmojiId_profile != peer.profileBackgroundEmojiId ? backgroundEmojiId_profile : now.profileBackgroundEmojiId)
    }

    mutating func select(_ next: LoomRecord, from gifts: [StarGift.UniqueGift]) {
        func text(_ field: String) -> String { next[field]?.text ?? "" }
        selected_Gift = SelectColorSelection.gift(text("nameGift"), current: selected_Gift, available: gifts, id: \.id)
        emojiStatusGift = SelectColorSelection.gift(text("statusGift"), current: emojiStatusGift, available: gifts, id: \.id)
        backgroundEmojiId = Int64(text("nameIcon"))
        backgroundEmojiId_profile = Int64(text("profileIcon"))
        selected_profile = Int32(text("profileColor")).map { .preset(PeerNameColor(rawValue: $0)) }

        let nameColor = text("nameColor")
        selected = SelectColorSelection.value(nameColor, current: selected, saved: peer.nameColor, key: Self.colorKey) {
            if let preset = Int32(nameColor) { return .preset(PeerNameColor(rawValue: preset)) }
            return selected_Gift?.peerColor.map { .collectible($0) }
        }
        emojiStatus = SelectColorSelection.value(text("status"), current: emojiStatus, saved: peer.emojiStatus, key: Self.statusKey) {
            emojiStatusGift.flatMap(Self.status)
        }
    }

    static func status(_ gift: StarGift.UniqueGift) -> PeerEmojiStatus? {
        guard let file = gift.modelFile, let patternFile = gift.patternFile else { return nil }
        for case let .backdrop(_, _, innerColor, outerColor, patternColor, textColor, _) in gift.attributes {
            return PeerEmojiStatus(content: .starGift(id: gift.id, fileId: file.fileId.id, title: gift.title, slug: gift.slug, patternFileId: patternFile.fileId.id, innerColor: innerColor, outerColor: outerColor, patternColor: patternColor, textColor: textColor), expirationDate: nil)
        }
        return nil
    }

    private static func key(_ id: Int64?) -> Value {
        .string(id.map(String.init) ?? "")
    }

    func unownedNameGift(by peerId: PeerId) -> StarGift.UniqueGift? {
        selected_Gift.flatMap { $0.owner == .peerId(peerId) ? nil : $0 }
    }

    func unownedStatusGift(by peerId: PeerId) -> StarGift.UniqueGift? {
        guard emojiStatus != peer.emojiStatus, case let .starGift(id, _, _, _, _, _, _, _, _)? = emojiStatus?.content,
              let gift = emojiStatusGift, gift.id == id, (gift.owner?.peerId ?? gift.hostPeerId) != peerId else { return nil }
        return gift
    }

    mutating func purchased(_ id: Int64, as bought: StarGift.UniqueGift?) {
        guard selected_Gift?.id == id || emojiStatusGift?.id == id else { return }
        selectedCollectionId = nil
        if selected_Gift?.id == id { selected_Gift = bought }
        if emojiStatusGift?.id == id, let bought { emojiStatusGift = bought }
    }

    func previewProfilePeer() -> Peer {
        switch peer {
        case let .channel(channel): return channel.withUpdatedEmojiStatus(emojiStatus)
        case let .user(user): return user.withUpdatedEmojiStatus(emojiStatus)
        default: return peer._asPeer()
        }
    }
}

private struct SelectColorPurchaseOffer {
    let gift: StarGift.UniqueGift
    let peer: EnginePeer
    let starsForm: BotPaymentForm
    let tonForm: BotPaymentForm
    let resaleContext: ResaleGiftsContext
}

private struct SelectColorPendingPurchase {
    let gift: StarGift.UniqueGift
    let peer: EnginePeer
    let form: BotPaymentForm
    let currency: CurrencyAmount.Currency
    let resaleContext: ResaleGiftsContext
}

final class SelectColorSession: LoomAppDataHost, LoomBoundLibrary {
    private weak var context: (any AccountContextProtocol)?
    private let source: SelectColorSource
    private let destination: SelectColorType
    private let premiumConfiguration: AppConfiguration
    private let peerId: PeerId
    private var state: SelectColorState
    private let giftCards: any SelectColorGiftCards
    private let avatars: any LoomPeerAvatarSource
    private let actionsDisposable = DisposableSet()
    private var signals = DisposableSet()
    private let resaleContextDisposable = MetaDisposable()
    private var nameGiftsContext: ProfileGiftsContext?
    private var profileGiftsContext: ProfileGiftsContext?
    private var resaleContexts: [Int64: ResaleGiftsContext] = [:]
    private var trackedEmojiPack: StickerPackCollectionInfo?
    private var emojiPackLoadDisposable = MetaDisposable()
    private var currentGifts: [StarGift.UniqueGift] = []
    private var revision = 0
    private var previewCache: (rev: Int, width: CGFloat, themePtr: ObjectIdentifier, sample: Value, item: HostedRowItem)?
    private var previewThemeCache: (source: TelegramPresentationTheme, preview: TelegramPresentationTheme)?
    private var wallpaperModeCache: (theme: TelegramPresentationTheme, mode: LoomWallpaperMode?)?
    private var loomEnvironment: LoomUIEnvironment?
    private var updateStateCallback: ((Value) -> Void)?
    private weak var hostView: LoomView?
    private var liveStarted = false
    private var pendingPurchase: SelectColorPendingPurchase?
    private var purchaseOffer: SelectColorPurchaseOffer?
    private var purchaseHeader: ModalAlertData.LoomRegion?

    private let profile: SelectColorSession?
    private var opensPages = false

    convenience init?(_ arguments: LoomScreenArguments) {
        let paged = arguments.id == "settings.selectcolor.parent"
        guard let context = arguments.context, let peer: Peer = arguments.native("peer") ?? (paged ? nil : context.myPeer) else { return nil }
        let source = SelectColorSource(peer: peer), profile = paged ? SelectColorSession(context: context, source: source, destination: .profile) : nil
        self.init(context: context, source: source, destination: paged ? .name : .profile, profile: profile)
        (loomEnvironment, opensPages) = (arguments.environment, paged)
        profile?.loomEnvironment = arguments.environment
    }

    private init(context: any AccountContextProtocol, source: SelectColorSource, destination: SelectColorType, profile: SelectColorSession? = nil) {
        self.profile = profile
        self.context = context
        self.source = source
        self.destination = destination
        self.premiumConfiguration = context.appConfiguration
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
        self.avatars = LoomPeerAvatars.make(account: context.account, fallback: baseImages)
        self.avatars.update([source.peer])
        self.giftCards = SelectColorHooks.makeGiftCards(context, self.avatars)
        self.actionsDisposable.add(self.resaleContextDisposable)
        self.actionsDisposable.add(self.emojiPackLoadDisposable)
    }

    deinit {
        signals.dispose()
        actionsDisposable.dispose()
    }

    func observe(_ request: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        guard request.operation == .profileColors else { return {} }
        hostView = call.origin as? LoomView
        updateStateCallback = update
        update(record())
        startSignals()
        return { [weak self] in self?.stopSignals() }
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        switch request.fields {
        case .selectColors(let value): let gifts = currentGifts; mutateState { $0.select(value, from: gifts) }
        case .colorEmoji(let scope, let anchor): showEmojiPanel(scope: scope, anchorId: anchor, call: call)
        case .colorPack: showEmojiPack()
        case .colorWallpaper: showChannelWallpaper()
        case .colorBoost(let reason, let level): openBoost(reason.asString, level: Int32(clamping: level ?? 0))
        case .colorCollection(let id): selectCollection(tabId: Int64(id))
        case .moreColorGifts: nameGiftsContext?.loadMore(); profileGiftsContext?.loadMore(); resaleContexts.values.forEach { $0.loadMore() }
        default: break
        }
    }

    func write(_ request: LoomWriteRequest, call: LoomCall) {
        switch request.fields {
        case .colorOffer: prepareBuy(call: call)
        case .confirmColorGift(let currency): confirmBuy(currency: currency, call: call)
        case .payColorGift: pay(call: call)
        case .applyColors: apply(call: call)
        default: call.fail(.string("unsupported"))
        }
    }

    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("profile.colors") { self }
        guard let profile, opensPages else { return }
        opensPages = false
        screen.sectionControllers = [profile, self].compactMap { LoomScreens.controller("settings.selectcolor", environment: screen.environment, account: context, native: ["session": $0]) as? LoomScreenHost }
        screen.sectionsBarFactory = { $0.makeSectionsBar(source: .bundled(id: "settings.selectcolor.tabs", bundle: .module)) }
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let giftLayers = giftCards.layers
        screen.layers = { [weak self] element in
            guard let self else { return nil }
            let name = element.style.image
            if name.hasPrefix("selectColorPattern:") { return self.context.map(SelectColorProfileBgHost.init) }
            if name.hasPrefix("selectColorStatus:") { return self.makeProfileStatusLayer(name) }
            if name.hasPrefix("selectColorIcon:") { return self.makeIconLayer(name) }
            return self.purchaseLayer(element) ?? giftLayers(element)
        }
        screen.images = makeSelectColorImages(session: self, fallback: SelectColorPurchaseImages(session: self, fallback: giftCards.images))
        if opensPages { return }
        guard let base = loomEnvironment ?? InputDataUIHooks.loomEnvironment(theme) else { return }
        var language = ObjectIdentifier(appAppearance.language)
        let environment = base.derived { [weak self] () -> LoomUIContext in
            let currentLanguage = ObjectIdentifier(appAppearance.language)
            var ui: LoomUIContext = language == currentLanguage ? base.refreshTheme() : base.refresh()
            language = currentLanguage
            let inherited = ui.theme.wallpaperProvider
            ui.theme.wallpaperProvider = { [weak self] in self?.previewWallpaper(inherited: inherited) ?? (nil, 0) }
            return ui
        }
        (loomEnvironment, screen.environment) = (environment, environment)
        let analytics: AnalyticsScreen = if case .account = source { .settingsAccountColor } else { .peerInfoColor }
        screen.media = { [weak self] element, _ in
            guard let self, element.style.image.hasPrefix("selectColorPreview:") else { return nil }
            return SelectColorPreviewControl(session: self)
        }
        screen.mediaMeasure = { [weak self] element, width in
            guard let self, element.style.image.hasPrefix("selectColorPreview:"), let item = self.previewItem(width: width, sample: element.style.embedState) else { return nil }
            return CGSize(width: width, height: item.height)
        }
        screen.meta["analytics"] = .string(analytics.rawValue)
    }

    private func getColor(_ color: PeerColor, _ type: SelectColorType) -> PeerNameColors.Colors {
        guard let context else { return PeerNameColors.Colors(main: theme.colors.accent) }
        return type == .name ? color.nameColors(context) : color.profileColors(context)
    }

    private func applyWallpaper(_ wallpaper: TelegramWallpaper?, to base: TelegramPresentationTheme) -> TelegramPresentationTheme {
        if let wallpaper {
            return base.withUpdatedWallpaper(.init(wallpaper: .init(wallpaper), associated: nil))
        }
        return base.withUpdatedWallpaper(theme.wallpaper)
    }

    private func currentGiftsContext() -> ProfileGiftsContext? {
        nameGiftsContext ?? profileGiftsContext
    }

    private func startSignals() {
        guard !liveStarted, let context else { return }
        liveStarted = true
        signals = DisposableSet()

        let peerSignal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        signals.add((combineLatest(peerSignal, context.engine.payments.cachedStarGifts()) |> deliverOnMainQueue).start(next: { [weak self] peer, gifts in
            guard let self, let peer else { return }
            self.mutateState { current in
                current.peer = peer
                current.emojiStatus = peer.emojiStatus
                current.selected_profile = SelectColorState.profileColor(of: peer)
                current.selected = peer.nameColor
                current.backgroundEmojiId_profile = peer.profileBackgroundEmojiId
                current.backgroundEmojiId = peer.backgroundEmojiId
                current.collections = gifts?.compactMap(\.generic).filter { $0.title != nil } ?? []
            }
        }))

        let cachedData = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId))
            |> map { $0 as? CachedChannelData } |> take(1) |> deliverOnMainQueue
        signals.add(cachedData.start(next: { [weak self] cachedData in
            guard let self else { return }
            let wallpaper = cachedData?.wallpaper
            let emojiPack = cachedData?.emojiPack
            self.mutateState { current in
                current.theme = self.applyWallpaper(wallpaper, to: current.theme)
                current.wallpaper = wallpaper
                current.actualWallpaper = wallpaper
                current.emojiPack = emojiPack
                current.actualEmojiPack = emojiPack
            }
        }))

        signals.add((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] appearance in
            guard let self, let context = self.context else { return }
            self.mutateState { current in
                let updated = appearance.presentation.withUpdatedEmoticonThemes(accountEmoticonThemes(for: context))
                current.theme = current.wallpaper != nil ? self.applyWallpaper(current.wallpaper, to: updated) : updated
            }
        }))

        if case let .account(peer) = source {
            if destination == .name {
                nameGiftsContext = ProfileGiftsContext(account: context.account, peerId: context.account.peerId, filter: .peerColor, limit: 100)
            } else if peer.id != context.peerId || peer.isPremium {
                profileGiftsContext = ProfileGiftsContext(account: context.account, peerId: context.account.peerId, filter: [.All, .unique], limit: 100)
            }
            if let giftsContext = currentGiftsContext() {
                signals.add((giftsContext.state |> deliverOnMainQueue).start(next: { [weak self] giftsState in
                    self?.mutateState { $0.wearable = giftsState.filteredGifts.compactMap { $0.gift.unique } }
                }))
            }
        }

        signals.add((context.engine.data.get(TelegramEngine.EngineData.Item.Peer.ParticipantCount(id: peerId)) |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.mutateState { $0.subscribers = value }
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

        syncEmojiPack()
    }

    private func stopSignals() {
        updateStateCallback = nil
        signals.dispose()
        resaleContextDisposable.set(nil)
        emojiPackLoadDisposable.set(nil)
        liveStarted = false
    }

    private func mutateState(_ transform: (inout SelectColorState) -> Void) {
        let old = state
        transform(&state)
        guard state != old else { return }
        avatars.update([state.peer._asPeer()])
        syncEmojiPack()
        revision += 1
        previewCache = nil
        updateStateCallback?(record())
        if old.wallpaper != state.wallpaper || (state.wallpaper != nil && old.theme !== state.theme) {
            if let loomEnvironment, let view = hostView {
                view.update(theme: loomEnvironment.refreshTheme())
            }
        }
    }

    private func sizedPreviewTheme() -> TelegramPresentationTheme {
        if let cached = previewThemeCache, cached.source === state.theme { return cached.preview }
        let preview = state.theme.withUpdatedBackgroundSize(WallpaperDimensions.aspectFilled(CGSize(width: 200, height: 200)))
        previewThemeCache = (state.theme, preview)
        return preview
    }

    private func previewWallpaper(inherited: (() -> (mode: LoomWallpaperMode?, phase: Int))?) -> (mode: LoomWallpaperMode?, phase: Int) {
        guard state.wallpaper != nil else { return inherited?() ?? (nil, 0) }
        let presentation = sizedPreviewTheme()
        if let cached = wallpaperModeCache, cached.theme === presentation { return (cached.mode, 0) }
        let mode = LoomWallpaperMode(presentation.backgroundMode, plain: presentation.colors.background.cgColor)
        wallpaperModeCache = (presentation, mode)
        return (mode, 0)
    }

    private func syncEmojiPack() {
        guard let context, state.emojiPack != trackedEmojiPack else { return }
        trackedEmojiPack = state.emojiPack
        guard let info = state.emojiPack else {
            emojiPackLoadDisposable.set(nil)
            state.emojiPackFile = nil
            return
        }
        let signal = context.engine.stickers.loadedStickerPack(reference: .id(id: info.id.id, accessHash: info.accessHash), forceActualized: false)
            |> mapToSignal { result -> Signal<StickerPackItem?, NoError> in
                if case let .result(_, items, _) = result { return .single(items.first) }
                return .complete()
            }
            |> deliverOnMainQueue
        emojiPackLoadDisposable.set(signal.start(next: { [weak self] item in
            self?.mutateState { $0.emojiPackFile = item?.file._parse() }
        }))
    }

    private func makeIconLayer(_ name: String) -> LoomHostedLayer? {
        let parts = name.split(separator: ":").map(String.init)
        guard let context, parts.count == 4, let fileId = Int64(parts[1]), let side = Double(parts[3]),
              let tint = loomEnvironment?.context.theme.colorOrNil(ColorRef(string: parts[2])) else { return nil }
        return LoomAnimatedEmoji.still(fileId: fileId, file: state.emojiPackFile, size: CGSize(width: CGFloat(side), height: CGFloat(side)), tint: tint, context: context)
    }

    private func swatches(order: [Int32], type: SelectColorType) -> Value {
        .list(order.map { raw in
            let colors = getColor(.preset(PeerNameColor(rawValue: raw)), type)
            var fields = peerNameColorFields(colors)
            fields["id"] = .string(String(raw))
            return .record(fields)
        })
    }

    func record() -> Value {
        guard let context else { return .record(["ready": .bool(false)]) }

        let previewProfilePeer = state.previewProfilePeer()
        let tabId = state.selectedCollectionId ?? -1
        let isResale = state.selectedCollectionId != nil
        let wearable: [StarGift.UniqueGift]
        if let selectedCollectionId = state.selectedCollectionId {
            wearable = state.resaleState[selectedCollectionId]?.gifts.compactMap { gift in
                guard let unique = gift.unique, unique.allowsResaleListing() else { return nil }
                return unique
            } ?? []
        } else {
            wearable = state.wearable
        }
        giftCards.reset()
        currentGifts = wearable
        let giftItems: [Value] = wearable.map { gift in
            let id = String(gift.id)
            guard case var .record(card) = giftCards.uniqueRecord(gift, showNumber: isResale, key: "\(tabId)_\(id)") else { return .null }
            card["gift"] = .string(id)
            card["file"] = gift.modelFile.map { .string(String($0.fileId.id)) } ?? .null
            card["nameColor"] = gift.peerColor.map { .string(SelectColorState.colorKey(.collectible($0))) } ?? .null
            if case let .starGift(_, _, _, _, patternFileId, _, outerColor, _, _)? = SelectColorState.status(gift)?.content {
                card["cover"] = ["color": .string(String(outerColor)), "icon": .string(String(patternFileId))]
            }
            return .record(card)
        }

        let resaleStatus = if let id = state.selectedCollectionId, let resale = state.resaleState[id] {
            if case .loading = resale.dataState { "loading" } else { "loaded" }
        } else {
            ""
        }

        let resell = (state.selected_Gift ?? state.emojiStatusGift).flatMap { gift in
            gift.resell.map { amount -> Value in
                var price = Self.price(amount)
                price["owned"] = .bool(gift.owner == .peerId(peerId))
                return .record(price)
            }
        }

        func level(_ key: String, _ fallback: Int32) -> Value { .int(Int(premiumConfiguration.getExactInt32Value(key, orElse: fallback))) }
        func colorLevels(_ values: [Int32: Int32]) -> Value {
            (try? LoomValueEncoder.encode(Dictionary(uniqueKeysWithValues: values.map { (String($0.key), $0.value) }))) ?? .null
        }
        let wallpaperKind: Value = switch state.wallpaper {
        case nil: .null
        case .emoticon?: .string("emoticon")
        default: .string("custom")
        }

        var fields: [String: Value] = [
            "ready": .bool(true),
            "source": .string(source.key),
            "destination": .string(destination.rawValue),
            "isPremium": .bool(context.isPremium),
            "selection": state.selection,
            "saved": SelectColorState.saved(of: source.peer),
            "wallpaperEdited": .bool(state.wallpaper != state.actualWallpaper),
            "emojiPackEdited": .bool(state.emojiPack != state.actualEmojiPack),
            "peer": .record(settingsPeerTitleFields(previewProfilePeer)),
            "bubbled": .bool(state.theme.bubbled),
            "chatBackground": .string(LoomColorHex.clampedSRGB(state.theme.colors.chatBackground)),
            "rev": .int(revision),
            "boostLevel": .int(Int(state.boostLevel)),
            "boostReady": .bool(state.status != nil),
            "wallpaperKind": wallpaperKind,
            "boostLevels": [
                "channel": ["colors": colorLevels(context.peerNameColors.nameColorsChannelMinRequiredBoostLevel),
                            "emojiStatus": level("channel_emoji_status_level_min", 8), "customWallpaper": level("channel_custom_wallpaper_level_min", 10),
                            "nameIcon": level("channel_bg_icon_level_min", 4), "profileIcon": level("channel_profile_bg_icon_level_min", 7), "wallpaper": level("channel_wallpaper_level_min", 9)],
                "group": ["colors": colorLevels(context.peerNameColors.nameColorsGroupMinRequiredBoostLevel),
                            "emojiStatus": level("group_emoji_status_level_min", 8), "customWallpaper": level("group_custom_wallpaper_level_min", 9),
                            "profileIcon": .int(Int(premiumConfiguration.groupProfileIconLevel)), "wallpaper": level("group_wallpaper_level_min", 9), "emojiPack": level("group_emoji_stickers_level_min", 9)],
            ],
            "nameColors": swatches(order: context.peerNameColors.displayOrder, type: .name),
            "peerNameColor": .string(SelectColorState.colorKey(state.peer.nameColor)),
            "profileAvatar": .string(LoomPeerAvatars.name(previewProfilePeer.id)),
            "profileStatus": .record([
                "key": .string("\(previewProfilePeer.id.toInt64()):\(String(describing: previewProfilePeer.emojiStatus)):\(ObjectIdentifier(theme).hashValue)"),
                "verified": .bool(previewProfilePeer.isVerified), "scam": .bool(previewProfilePeer.isScam), "fake": .bool(previewProfilePeer.isFake),
                "premium": .bool(previewProfilePeer.isPremium), "emoji": .bool(previewProfilePeer.emojiStatus != nil),
            ]),
            "profileColors": swatches(order: context.peerNameColors.profileDisplayOrder, type: .profile),
            "emojiPackIcon": state.emojiPackFile.map { .string(String($0.fileId.id)) } ?? .null,
            "collections": .list(state.collections.map {
                .record(["tab": .int(Int($0.id)), "title": .string($0.title ?? ""), "fileId": .int(Int($0.file.fileId.id)), "peerColorAvailable": .bool($0.flags.contains(.peerColorAvailable))])
            }),
            "selectedCollectionId": .int(Int(tabId)),
            "resaleStatus": .string(resaleStatus),
            "resell": resell ?? .null,
            "gifts": .list(giftItems),
        ]
        fields["subscribers"] = state.subscribers.map(Value.int)
        fields["nameCover"] = state.selected.map { .record(peerNameColorFields(getColor($0, .name))) }
        fields["profileCover"] = state.selected_profile.map { .record(peerNameColorFields(getColor($0, .profile))) }
        return .record(fields)
    }

    fileprivate func profileGiftImage(size: CGSize, geometry: [CGFloat]) -> String? {
        guard geometry.count == 5 else { return nil }
        return state.previewProfilePeer().emojiStatus.flatMap(UniqueGiftBackgroundContent.init).map {
            UniqueGiftLoomImages.name($0, style: .profile(avatarCenter: CGPoint(x: size.width * geometry[0], y: geometry[1]), avatarSize: geometry[2], defaultHeight: size.height, gradientCenter: CGPoint(x: geometry[3], y: geometry[4])))
        }
    }

    private static func price(_ amount: CurrencyAmount) -> [String: Value] {
        ["currency": amount.currency == .ton ? "ton" : "stars", "value": .int(Int(amount.amount.value))]
    }

    private func makeProfileStatusLayer(_ name: String) -> LoomHostedLayer? {
        guard let context, let tone = name.split(separator: ":").dropFirst().first else { return nil }
        return LoomEmojiStatusLayer(peer: state.previewProfilePeer(), account: context.account, context: context, isBig: true, selected: false, color: PlatformColor(loomEnvironment?.context.theme.colorOrNil(ColorRef(string: String(tone))) ?? theme.colors.accent.cgColor), playTwice: true, autoupdate: false)
    }

    fileprivate func collectionIcon(fileId: Int64, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let context, let file = state.collections.first(where: { $0.file.fileId.id == fileId })?.file else {
            update(nil, false)
            return nil
        }
        let holder = InlineStickerItemLayer(account: context.account, file: file, size: CGSize(width: 18, height: 18), playPolicy: context.isLite(.emoji) ? .framesCount(1) : .playCount(1), shimmerColor: .init(color: .clear), contentDidUpdate: { image in
            update(image, false)
        })
        holder.superview = hostView
        holder.isPlayable = true
        return LoomImageRequest {
            holder.superview = nil
            holder.isPlayable = false
        }
    }

    fileprivate func previewItem(width: CGFloat, sample: Value) -> HostedRowItem? {
        guard let context, width > 0 else { return nil }
        let previewTheme = sizedPreviewTheme()
        let themePtr = ObjectIdentifier(previewTheme)
        if let cached = previewCache, cached.rev == revision, cached.width == width, cached.themePtr == themePtr, cached.sample == sample {
            return cached.item
        }
        let fakePeerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(0))
        let previewPeer: Peer?
        if let user = source.peer as? TelegramUser {
            previewPeer = TelegramUser(id: fakePeerId, accessHash: user.accessHash, firstName: user.firstName, lastName: user.lastName, username: user.username, phone: user.phone, photo: user.photo, botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: state.emojiStatus, usernames: [], storiesHidden: nil, nameColor: state.selected, backgroundEmojiId: state.backgroundEmojiId, profileColor: state.selected?.nameColor, profileBackgroundEmojiId: state.backgroundEmojiId, subscriberCount: nil, verificationIconFileId: nil)
        } else if let channel = source.peer as? TelegramChannel {
            previewPeer = TelegramChannel(id: fakePeerId, accessHash: channel.accessHash, title: channel.title, username: channel.username, photo: channel.profileImageRepresentations, creationDate: channel.creationDate, version: channel.version, participationStatus: channel.participationStatus, info: channel.info, flags: channel.flags, restrictionInfo: channel.restrictionInfo, adminRights: channel.adminRights, bannedRights: channel.bannedRights, defaultBannedRights: channel.defaultBannedRights, usernames: channel.usernames, storiesHidden: channel.storiesHidden, nameColor: state.selected?.nameColor, backgroundEmojiId: state.backgroundEmojiId, profileColor: state.selected?.nameColor, profileBackgroundEmojiId: state.backgroundEmojiId, emojiStatus: state.emojiStatus, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        } else {
            previewPeer = nil
        }
        guard let previewPeer else { return nil }
        let peers = SimpleDictionary<PeerId, Peer>([previewPeer.id: previewPeer])
        let fields: LoomRecord
        if case let .record(record) = sample { fields = record } else { fields = LoomRecord() }
        let firstMessage = settingsPreviewMessage(0, id: MessageId(peerId: previewPeer.id, namespace: 0, id: 0), author: previewPeer, peers: peers, timestamp: Int32(fields["firstTime"]?.asInt ?? 0), text: fields["first"]?.text ?? "", incoming: fields["firstIncoming"]?.isTruthy == true, groupingKey: 0)
        let media = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: "photo", websiteName: appName, title: fields["linkTitle"]?.text ?? "", text: fields["linkText"]?.text ?? "", embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: nil)))
        let secondMessage = settingsPreviewMessage(1, id: MessageId(peerId: previewPeer.id, namespace: 0, id: 1), author: previewPeer, peers: peers, timestamp: Int32(fields["secondTime"]?.asInt ?? 0), text: fields["second"]?.text ?? "", incoming: fields["secondIncoming"]?.isTruthy == true, replyTo: fields["secondRepliesToFirst"]?.isTruthy == true ? firstMessage : nil, media: [media], groupingKey: 0)
        var gradient = CGRect.zero
        let item = SelectColorHooks.makeChatPreviewItem(width, context, secondMessage, previewTheme) { gradient }
        _ = item.makeSize(max(1, width - CGFloat(fields["textInset"]?.asDouble ?? 0)), oldWidth: 0)
        let rowHeight = item.height + CGFloat(fields["backdropPadding"]?.asDouble ?? 0)
        gradient = CGRect(x: 0, y: rowHeight, width: width, height: rowHeight)
        previewCache = (revision, width, themePtr, sample, item)
        return item
    }

    func showEmojiPanel(scope: String, anchorId: String, call: LoomCall) {
        let type: SelectColorType = scope == "name" ? .name : .profile
        guard let context, let view = call.origin as? LoomView, view.element(id: anchorId) != nil else { return }
        let colors = (type == .name ? state.selected : state.selected_profile).map { getColor($0, type) }
        let icon = scope == "status" ? state.emojiStatus?.fileId : (type == .name ? state.backgroundEmojiId : state.backgroundEmojiId_profile)
        guard let emojis = LoomScreens.controller("entertainment.emojies", context: context,
            state: ["mode": "backgroundIcon", "selectedId": icon.map { .int(Int($0)) } ?? .null, "peerId": .int(Int(peerId.toInt64()))],
            native: ["color": colors?.main ?? theme.colors.text]) as? LoomScreenController else { return }
        var picker: LoomPopoverHandle?
        emojis.onResult = { [weak self, weak emojis] value in
            guard case let .record(record) = value, let file = emojis?.stickerFiles.file(record["file"]?.text ?? "") else { return }
            let fileId = file.mimeType.hasPrefix("bundle") ? nil : file.fileId.id
            self?.mutateState { current in
                if scope == "status" {
                    current.emojiStatus = fileId.map { PeerEmojiStatus(content: .emoji(fileId: $0), expirationDate: nil) }
                    current.emojiStatusGift = nil
                } else if type == .name { current.backgroundEmojiId = fileId } else { current.backgroundEmojiId_profile = fileId }
            }
            picker?.close()
        }
        picker = LoomPopovers.show(emojis, in: view, element: anchorId, isStatic: true)
    }
    func showEmojiPack() {
        guard let context else { return }
        let selected = self.state.emojiPack.map { Value.record(["id": .string(String($0.id.id)), "accessHash": .string(String($0.accessHash)), "title": .string($0.title), "shortName": .string($0.shortName), "count": .int(Int($0.count)), "thumbnail": .string("")]) }
        LoomScreens.open("channel.groupemojipack", context: context, state: selected.map { ["selected": $0] } ?? [:], presentation: .push) { [weak self, weak context] value in
            guard let name = value.asString, !name.isEmpty, let context else { self?.mutateState { $0.emojiPack = nil }; return }
            _ = (context.engine.stickers.loadedStickerPack(reference: .name(name), forceActualized: false) |> filter { if case .result = $0 { return true }; return false } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] in if case let .result(info, _, _) = $0 { self?.mutateState { $0.emojiPack = info._parse() } } })
        }
    }

    func showChannelWallpaper() {
        guard let context else { return }
        let callback: (TelegramWallpaper?) -> Void = { [weak self] value in
            guard let self else { return }
            self.mutateState { current in
                current.theme = self.applyWallpaper(value, to: current.theme)
                current.wallpaper = value
            }
        }
        let selected = (state.actualWallpaper != state.wallpaper, state.wallpaper)
        if let controller = LoomScreens.modal("channel.wallpapers", context: context, state: ["isGroup": .bool(source.isGroup)], native: ["peerId": peerId, "level": state.boostLevel, "selected": selected, "callback": callback]) {
            LoomScreens.present(controller, for: context.window)
        }
    }

    func openBoost(_ reason: String?, level: Int32) {
        let target: BoostChannelSource = switch reason {
        case "wallpaper": .wallpaper(level)
        case "nameColor": .nameColor(level)
        case "nameIcon": .nameIcon(level)
        case "profileColor": .profileColor(level)
        case "profileIcon": .profileIcon(level)
        case "emojiStatus": .emojiStatus(level)
        case "emojiPack": .emojiPack(level)
        default: .basic
        }
        guard let context, let status = state.status,
              let controller = LoomScreens.modal("boosts.overview", context: context, native: ["peer": source.peer, "boosts": status, "myStatus": state.myStatus as Any, "infoOnly": true, "source": target]) else { return }
        LoomScreens.present(controller, for: context.window)
    }

    func selectCollection(tabId: Int64) {
        guard let context else { return }
        let nextId: Int64?
        if tabId == -1 {
            nextId = nil
        } else {
            guard state.collections.contains(where: { $0.id == tabId && (destination != .name || $0.flags.contains(.peerColorAvailable)) }) else { return }
            nextId = tabId
        }
        mutateState { $0.selectedCollectionId = nextId }
        if let stableId = nextId {
            let resaleContext = resaleContexts[stableId] ?? ResaleGiftsContext(account: context.account, source: .collection(giftId: stableId), forCrafting: false)
            if StarGift.UniqueGift.resaleOnlyForStars { resaleContext.updateCurrencyFilter(.stars) }
            resaleContexts[stableId] = resaleContext
            resaleContextDisposable.set((resaleContext.state |> deliverOnMainQueue).start(next: { [weak self] resaleState in
                self?.mutateState { $0.resaleState[stableId] = resaleState }
            }))
        } else {
            resaleContextDisposable.set(nil)
        }
    }

    private func unownedGift() -> (session: SelectColorSession, gift: StarGift.UniqueGift)? {
        if let gift = state.unownedNameGift(by: peerId) { return (self, gift) }
        let holder = profile ?? self
        return holder.state.unownedStatusGift(by: peerId).map { (holder, $0) }
    }

    func prepareBuy(call: LoomCall) {
        let unowned = unownedGift()
        let holder = unowned?.session ?? self
        guard let context, let gift = unowned?.gift ?? state.selected_Gift ?? state.emojiStatusGift, !gift.isListedOnchain, let collectionId = holder.state.selectedCollectionId,
              gift.resellStars(context) != nil, let resaleContext = holder.resaleContexts[collectionId] else {
            return call.reply(.null)
        }
        let peerSignal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        let starsFormSignal: Signal<BotPaymentForm?, BotPaymentFormRequestError> = gift.resellForTonOnly
            ? .single(nil)
            : context.engine.payments.fetchBotPaymentForm(source: .starGiftResale(slug: gift.slug, toPeerId: peerId, ton: false, hideName: true, text: nil, entities: nil), themeParams: nil) |> map(Optional.init)
        let tonFormSignal = context.engine.payments.fetchBotPaymentForm(source: .starGiftResale(slug: gift.slug, toPeerId: peerId, ton: true, hideName: true, text: nil, entities: nil), themeParams: nil)
        call.complete(combineLatest(peerSignal |> castError(BotPaymentFormRequestError.self), starsFormSignal, tonFormSignal), value: { [weak self] peer, starsForm, tonForm in
            guard let self, let context = self.context, let peer else { return .null }
            let offer = SelectColorPurchaseOffer(gift: gift, peer: peer, starsForm: starsForm ?? tonForm, tonForm: tonForm, resaleContext: resaleContext)
            let header = SelectColorHooks.makeBuyGiftHeader(gift, peer, context, gift.resellForTonOnly, gift.resellForTonOnly ? .ton : .stars)
            LoomAsk.registerHeader(header.source)
            self.pendingPurchase = nil
            self.purchaseOffer = offer
            self.purchaseHeader = header
            return .record(Self.offerRecord(offer, header: header, isSelf: peer.id == context.peerId))
        })
    }

    private static func offerRecord(_ offer: SelectColorPurchaseOffer, header: ModalAlertData.LoomRegion, isSelf: Bool) -> LoomRecord {
        let gift = offer.gift
        func amount(_ form: BotPaymentForm) -> Int64 { form.invoice.prices.first?.amount ?? 0 }
        let attributes: [Value] = gift.attributes.compactMap { attribute in
            let kind: String
            let name: String
            let rarity: StarGift.UniqueGift.Attribute.Rarity
            switch attribute {
            case let .model(title, _, value, _): (kind, name, rarity) = ("model", title, value)
            case let .pattern(title, _, value): (kind, name, rarity) = ("pattern", title, value)
            case let .backdrop(title, _, _, _, _, _, value): (kind, name, rarity) = ("backdrop", title, value)
            case .originalInfo: return nil
            }
            var record: [String: Value] = ["kind": .string(kind), "name": .string(name)]
            switch rarity {
            case let .permille(value): record["permille"] = .int(Int(value))
            case .rare: record["tier"] = "rare"
            case .epic: record["tier"] = "epic"
            case .legendary: record["tier"] = "legendary"
            case .uncommon: record["tier"] = "uncommon"
            }
            return .record(LoomRecord(record))
        }
        let value: Value = gift.valueAmount.flatMap { amount in gift.valueCurrency.map { .record(["amount": .int(Int(amount)), "currency": .string($0)]) } } ?? .null
        return LoomRecord([
            "gift": .string(gift.title),
            "onlyTon": .bool(gift.resellForTonOnly),
            "prices": .record([
                "stars": .record(price(CurrencyAmount(amount: StarsAmount(value: amount(offer.starsForm), nanos: 0), currency: .stars))),
                "ton": .record(price(CurrencyAmount(amount: StarsAmount(value: amount(offer.tonForm), nanos: 0), currency: .ton))),
            ]),
            "recipient": isSelf ? .null : .string(offer.peer._asPeer().displayTitle),
            "header": .record(["screen": .string(header.source.id ?? ""), "state": header.state["header"] ?? .null, "height": .double(Double(header.height?(0) ?? 0))]),
            "attributes": .list(attributes),
            "value": value,
        ])
    }

    func confirmBuy(currency: String, call: LoomCall) {
        guard let context, let offer = purchaseOffer else { return call.reply(.bool(false)) }
        purchaseOffer = nil
        purchaseHeader = nil
        let selected: CurrencyAmount.Currency = currency == "ton" ? .ton : .stars
        let balances = (unownedGift()?.session ?? self).state
        let myBalance = (selected == .stars ? balances.myBalance : balances.myTonBalance) ?? StarsAmount(value: 0, nanos: 0)
        let form = selected == .stars ? offer.starsForm : offer.tonForm
        let fullAmount = form.invoice.prices.first?.amount ?? 0
        if fullAmount > myBalance.value {
            if selected == .ton {
                LoomScreens.open("ton.add_funds", context: context, state: ["tonAmount": .int(Int(fullAmount - myBalance.value))], presentation: .modal)
            } else {
                LoomScreens.present("stars.list", context: context, state: ["amount": .int(Int(fullAmount))])
            }
            return call.reply(.bool(false))
        }
        pendingPurchase = SelectColorPendingPurchase(gift: offer.gift, peer: offer.peer, form: form, currency: selected, resaleContext: offer.resaleContext)
        call.reply(.bool(true))
    }

    fileprivate func purchaseLayer(_ element: Element) -> LoomHostedLayer? {
        guard let header = purchaseHeader, case let .record(fields)? = header.state["header"], let sticker = fields["sticker"]?.text, !sticker.isEmpty, element.style.image == sticker else { return nil }
        return header.layers?(element)
    }

    fileprivate func purchaseImageSource(for name: String) -> LoomImageSource? {
        guard let header = purchaseHeader, case let .record(fields)? = header.state["header"], let images = header.images else { return nil }
        let owned = [fields["backdrop"]?.text, fields["peerAvatar"]?.text].contains { $0 == name } || name.hasPrefix("giftTransferHeader:")
        return owned && !name.isEmpty && images.handles(name) ? images : nil
    }

    func pay(call: LoomCall) {
        guard let context, let purchase = pendingPurchase else { return call.fail(.string("cancelled")) }
        pendingPurchase = nil
        let gift = purchase.gift
        let peer = purchase.peer
        let fullAmount = purchase.form.invoice.prices.first?.amount ?? 0
        let price = Self.price(CurrencyAmount(amount: StarsAmount(value: fullAmount, nanos: 0), currency: purchase.currency))
        let payment = context.engine.payments.sendStarsPaymentForm(formId: purchase.form.id, source: .starGiftResale(slug: gift.slug, toPeerId: peerId, ton: purchase.currency == .ton, hideName: true, text: nil, entities: nil))
        call.waiveTimeout()
        _ = (payment |> deliverOnMainQueue).startStandalone(next: { [weak self] result in
            guard let self, let context = self.context, case let .done(_, _, uniqueStarGift) = result else { return call.reply(.null) }
            FeatureSceneEffectsHooks.playConfetti(for: context.window, stars: true)
            context.starsContext.load(force: true)
            context.tonContext.load(force: true)
            context.starsSubscriptionsContext.load(force: true)
            purchase.resaleContext.removeStarGift(gift: .unique(gift))
            let holder = self.profile.flatMap { $0.state.emojiStatusGift?.id == gift.id ? $0 : nil } ?? self
            holder.currentGiftsContext()?.insertStarGifts(gifts: uniqueStarGift.flatMap { [$0] } ?? [])
            for session in [self, self.profile].compactMap({ $0 }) {
                session.mutateState { $0.purchased(gift.id, as: uniqueStarGift?.gift.unique) }
            }
            call.reply([
                "gift": .string(gift.title),
                "price": .record(price),
                "peer": peer.id == context.peerId ? .null : .string(peer._asPeer().displayTitle),
            ])
        }, error: { error in
            let failure: Value = switch error {
            case .alreadyPaid: ["reason": "alreadyPaid"]
            case .generic: ["reason": "generic"]
            case .paymentFailed: ["reason": "paymentFailed"]
            case .precheckoutFailed: ["reason": "precheckoutFailed"]
            case .starGiftOutOfStock: ["reason": "outOfStock"]
            case .disallowedStarGift: ["reason": "disallowed"]
            case .starGiftUserLimit: ["reason": "userLimit"]
            case let .serverProvided(value): ["reason": "server", "text": .string(value)]
            }
            call.fail(failure)
        }, completed: {
            call.reply(.null)
        })
    }

    func apply(call: LoomCall) {
        guard let context else { return call.fail(.string("cancelled")) }
        if profile != nil || source.key == "account" {
            guard state.peer.id == context.peerId, state.peer._asPeer() is TelegramUser else { return call.reply(.string("none")) }
        }
        if unownedGift() != nil {
            return call.reply(.string("gift"))
        }

        let nameState = state
        let profileState = profile?.state ?? state
        let emojiStatus = profileState.emojiStatus
        let emojiStatusGift = profileState.emojiStatusGift
        let wallpaper = state.wallpaper
        let actualWallpaper = state.actualWallpaper
        let emojiPack = state.emojiPack
        let actualEmojiPack = state.actualEmojiPack

        guard source.key == "account" ? (profile != nil || context.isPremium) : state.status != nil else { return call.reply(.string("none")) }
        let engine = context.engine, peerId = peerId, isAccount = source.key == "account"
        let colors = engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            |> castError(SelectColorSaveError.self)
            |> mapToSignal { now -> Signal<Never, SelectColorSaveError> in
                guard let now else { return .fail(.generic) }
                let name = nameState.nameColor(over: now), profile = profileState.profileColor(over: now)
                if isAccount {
                    return engine.accountData.updateNameColorAndEmoji(nameColor: name.color.getUpdate(name.emojiId), profileColor: profile.color, profileBackgroundEmojiId: profile.emojiId)
                        |> ignoreValues |> mapError { _ in .generic }
                }
                return engine.peers.updatePeerNameColorAndEmoji(peerId: peerId, nameColor: name.color.nameColor ?? .blue, backgroundEmojiId: name.emojiId, profileColor: profile.color, profileBackgroundEmojiId: profile.emojiId)
                    |> ignoreValues |> mapError { _ in .generic }
            }
        var signals = [colors, SelectColorStatusUpdate.request(context: context, peer: isAccount ? profileState.peer : nameState.peer, status: emojiStatus, gift: emojiStatusGift)]
        if isAccount {
            if profile != nil { signals.reverse() }
        } else if emojiPack != actualEmojiPack {
            signals.append(engine.peers.updateGroupSpecificEmojiset(peerId: peerId, info: emojiPack) |> ignoreValues |> mapError { _ in .generic })
        }

        if profile == nil && wallpaper != actualWallpaper {
            if case let .file(file)? = wallpaper {
                let rep = TelegramMediaImageRepresentation(dimensions: file.file.dimensions ?? .init(CGSize(width: 1024, height: 1024)), resource: file.file.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
                context.account.pendingPeerMediaUploadManager.add(peerId: peerId, content: .wallpaper(wallpaper: .image([rep], file.settings), forBoth: false))
            } else {
                signals.append(context.engine.changeChatWallpaper(peerId: peerId, wallpaper: wallpaper, forBoth: false) |> mapError { _ in .generic })
            }
        }

        call.complete(combineLatest(signals) |> ignoreValues, value: { _ in .null })
    }
}

private func SelectColorPurchaseImages(session: SelectColorSession?, fallback: LoomImageSource?) -> LoomImageSource {
    LoomChainedImageSource(.matching { [weak session] in session?.purchaseImageSource(for: $0) != nil }, fallback: fallback,
                           localTransforms: { [weak session] in session?.purchaseImageSource(for: $0)?.appliesTransforms($0) == true }) { [weak session] name, size, scale, options, update in
        guard let images = session?.purchaseImageSource(for: name) else {
            update(nil, false)
            return nil
        }
        return images.loadImage(name, size: size, scale: scale, options: options, update: update)
    }
}

private func makeSelectColorImages(session: SelectColorSession, fallback: LoomImageSource?) -> LoomImageSource {
    let giftPrefix = "selectColorProfileGift:"
    let collectionPrefix = "selectColorCollectionIcon:"
    let names: LoomChainedImageSource.Names = .matching { name in
        name.hasPrefix(giftPrefix) || name.hasPrefix(collectionPrefix)
    }
    return LoomChainedImageSource(names, fallback: fallback) { [weak session] name, size, scale, _, update in
        if name.hasPrefix(giftPrefix) {
            let geometry = name.dropFirst(giftPrefix.count).split(separator: ":").dropFirst().compactMap { Double($0).map { CGFloat($0) } }
            guard let image = session?.profileGiftImage(size: size, geometry: geometry) else { return nil }
            return fallback?.loadImage(image, size: size, scale: scale, update: update)
        }
        if name.hasPrefix(collectionPrefix) {
            guard let session, let fileId = Int64(name.dropFirst(collectionPrefix.count)) else {
                update(nil, false)
                return nil
            }
            return session.collectionIcon(fileId: fileId, update: update)
        }
        return nil
    }
}

private final class SelectColorProfileBgHost: LoomHostedArtwork {
    private let context: any AccountContextProtocol
    private var pattern: PeerInfoSpawnEmojiPattern?

    init(context: any AccountContextProtocol) {
        self.context = context
        super.init(playsMedia: false)
    }

    override func arrange(_ element: Element, size: CGSize, scale: CGFloat, theme loomTheme: LoomTheme) {
        let parts = element.style.image.split(separator: ":").map(String.init)
        if parts.count == 6, let x = Double(parts[4]), let y = Double(parts[5]),
           let color = loomTheme.colorOrNil(ColorRef(string: parts[3])), let emojiId = Int64(parts[2]) {
            let pattern = self.pattern ?? {
                let created = PeerInfoSpawnEmojiPattern(size: size)
                layer.addSublayer(created.patternLayer)
                self.pattern = created
                return created
            }()
            pattern.darkensCover = parts[1] == "cover"
            pattern.patternCenter = CGPoint(x: x, y: y)
            pattern.set(fileId: emojiId, tint: color, context: context, inlinePacksContext: context.inlinePacksContext, animated: false)
        }
    }
}

private final class SelectColorPreviewControl: LoomHostedControl {
    private weak var session: SelectColorSession?
    private var rowView: HostedRowView?
    private var directPreview: (any HostedRowPreviewMount)?
    private weak var boundItem: HostedRowItem?
    private var lastKey = ""
    private var lastWidth: CGFloat = 0

    init(session: SelectColorSession) {
        self.session = session
        super.init(LoomHostView())
    }

    override func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
        let width = element.frame.width
        guard width > 0, let item = session?.previewItem(width: width, sample: element.style.embedState) else { return }
        let key = element.style.image
        let rowFrame = CGRect(x: 0, y: 0, width: width, height: item.height)
        if directPreview != nil || rowView != nil, boundItem === item, lastKey == key, lastWidth == width {
            directPreview?.place(in: rowFrame)
            rowView?.view.frame = rowFrame
            return
        }
        lastKey = key
        lastWidth = width

        if let directPreview, directPreview.bind(item, in: rowFrame, animated: false) {
            boundItem = item
            directPreview.updateBackground(animated: false, rotated: true)
            return
        }
        directPreview?.view.removeFromSuperview()
        directPreview = nil
        if let mounted = (item as? HostedRowPreviewItem)?.mountPreview(in: rowFrame) {
            rowView?.view.removeFromSuperview()
            rowView = nil
            directPreview = mounted
            boundItem = item
            view.attachSlot(mounted.view, below: nil)
            mounted.updateBackground(animated: false, rotated: true)
            return
        }

        guard item.hostsRowView, let current = rowView ?? HostedRowView(frame: rowFrame) else { return rowView?.view.removeFromSuperview() ?? () }
        view.attachSlot(current.view, below: nil)
        rowView = current
        current.view.frame = rowFrame
        current.set(item: item, animated: false)
        boundItem = item
    }
}
