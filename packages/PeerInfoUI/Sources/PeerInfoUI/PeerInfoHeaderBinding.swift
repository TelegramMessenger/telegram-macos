import Cocoa
import ColorPalette
import CurrencyFormat
import HostedRows
import ImageDecodeXPC
import InlineStickerLayer
import InputDataUI
import InputView
import LoomCore
import LoomAppKit; import Colors; import ColorEquality; import FoundationUtils
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import UniqueGiftBackground

enum PeerInfoHeaderInk {
    static func color(_ value: Value?) -> NSColor {
        func resolve(_ ref: ColorRef) -> NSColor {
            switch ref {
            case let .alpha(base, alpha): return resolve(base).withAlphaComponent(alpha)
            case .token("accent"): return theme.colors.accent
            case .token("white"): return .white
            case .token("grayText"), .token("secondary"): return theme.colors.grayText
            case .token("background"): return theme.colors.background
            case let .rgba(rgb): return NSColor(cgColor: LoomTheme.rgb(rgb >> 8, CGFloat(rgb & 255) / 255)) ?? theme.colors.text
            default: return theme.colors.text
            }
        }
        return value.flatMap { ColorRef($0) }.map(resolve) ?? theme.colors.text
    }
    static func record(_ value: Value?) -> LoomRecord { if case let .record(fields)? = value { return fields }; return [:] }
    static func colors(_ value: Value?) -> [NSColor] { (value?.asList ?? []).map(color) }
    static func rgba(_ color: NSColor) -> Value { LoomColorComponents.rgbaList(color.srgba) }
    static func material(_ value: Value?) -> NSColor? {
        switch LoomColorComponents.material(value) {
        case let .solid(color)?: return NSColor(srgba: color)
        case let .blend(from, to, fraction)?:
            let start = NSColor(srgba: from)
            return start.blended(withFraction: CGFloat(fraction), of: NSColor(srgba: to)) ?? start
        case nil: return nil
        }
    }
    static func rgb(_ color: NSColor) -> Value {
        let s = color.usingColorSpace(.sRGB) ?? color
        func b(_ c: CGFloat) -> Int { Int((min(1, max(0, c)) * 255).rounded()) }
        return .int(b(s.redComponent) << 16 | b(s.greenComponent) << 8 | b(s.blueComponent))
    }
    static func facts(_ peer: Peer?, nameColors: PeerNameColors?, dark: Bool) -> LoomRecord {
        let filter = theme.contentFilter
        var facts: LoomRecord = ["named": .bool(peer?.profileColor != nil), "cover": false, "layout": false, "thread": false, "dark": .bool(dark),
                                 "themeText": rgb(theme.colors.text), "filter": .record(["saturation": .double(filter.saturation), "tint": filter.tint.map { .int(Int($0)) } ?? .null])]
        if case let .starGift(_, _, title, _, _, inner, outer, pattern, text)? = peer?.emojiStatus?.content {
            facts["gift"] = .record(["inner": .int(Int(inner)), "outer": .int(Int(outer)), "pattern": .int(Int(pattern)), "text": .int(Int(text)), "title": .string(title)])
        }
        if let profileColor = peer?.profileColor, let nameColors {
            let colors = nameColors.getProfile(profileColor, dark: dark, fallbackToRawColor: false)
            facts["gradient"] = .list([rgb(colors.main), colors.secondary.map(rgb) ?? .null])
            facts["emoji"] = rgb(nameColors.getProfile(profileColor).main)
        }
        return facts
    }
}

protocol PeerInfoPageHeaderRow: AnyObject {
    var headerActions: PeerInfoHeaderActionSet { get }
    var layout: LoomRecord { get }
    var editing: Bool { get }
    func makeHeaderBinding(page: PeerInfoLoomPage) -> PeerInfoHeaderBindingHost
}

protocol PeerInfoHeaderBindingHost: AnyObject {
    var boundItem: HostedRowItem? { get }
    var nameInteractions: TextViewInteractions? { get }
    func performIdentityAction(_ action: String)
    func applyOnlineCounts(recent: Int32?, total: Int32?)
    func accepts(_ item: HostedRowItem) -> Bool
    func update(_ item: HostedRowItem, animated: Bool)
    func layout()
    func windowChanged()
    func hostedLayer(_ element: Element) -> LoomHostedLayer?
    func interactionPhoto(animateIn: Bool) -> String
    func interactionFinished()
    func detach()
}

final class PeerInfoHeaderBlockLayer: LoomHostedLayer {
    let layer: CALayer, source: String
    init(layer: CALayer, source: String) { (self.layer, self.source) = (layer, source) }
    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
}

final class PeerInfoProfileHeader<Context: AccountContextProtocol>: PeerInfoRowItem, PeerInfoPageHeaderRow {
    let context: Context, peer: Peer?, threadPeer: EnginePeer?, mutedByDefault: Bool, peerView: PeerView
    let musicFile: TelegramMediaFile?, walletBalance: Int64?, editing: Bool, updatingPhotoState: PeerInfoUpdatingPhotoState?
    let updatePhoto: (NSImage?, NSEvent?) -> Void, arguments: PeerInfoArguments<Context>
    let threadData: MessageHistoryThreadData?, threadId: Int64?, giftsContext: ProfileGiftsContext?
    let profileSavedMusic: ProfileSavedMusicContext?, savedMusic: ProfileSavedMusicContext.State?
    let model: LoomRecord, flags: LoomRecord, palette: LoomRecord, canExpandAvatar: Bool
    private(set) var layoutFacts: LoomRecord = [:]
    private var measuredLayout: (viewport: LoomRecord, layout: LoomRecord)?
    private(set) var headerActions = PeerInfoHeaderActionSet.empty
    private let badges: (left: Value, right: Value)
    var profileNameInteractions = TextViewInteractions()
    var result: PeerStatusStringResult { didSet { if oldValue.title != result.title { profileNameInteractions = LinkHooks.shared.globalLinkExecutor() } } }

    var usesCompactDetachedHeader: Bool { model["detached"]?.isTruthy == true && scrollHost?.window?.styleMask.contains(.fullScreen) != true && width < 650 }
    override var inset: NSEdgeInsets { usesCompactDetachedHeader ? NSEdgeInsets() : super.inset }
    override var blockWidth: CGFloat { usesCompactDetachedHeader ? width : super.blockWidth }
    override var height: CGFloat { layout.dimension("height") }
    var usesProfileLayout: Bool { flags["profileLayout"]?.isTruthy == true }
    var usesProfileEditLayout: Bool { flags["contactEditLayout"]?.isTruthy == true }
    var usesProfileCover: Bool { flags["profileCover"]?.isTruthy == true }
    var isTopic: Bool { flags["topic"]?.isTruthy == true }
    var colorfulProfile: Bool { palette["colorful"]?.isTruthy == true }
    var profileBandWidth: CGFloat { layoutFacts.dimension("band") }
    var canPinProfileIdentity: Bool { layout["pin"]?.isTruthy == true }
    var effectivePeer: Peer? { threadPeer?._asPeer() ?? peer }
    var isAvatarExpanded: Bool { get { canExpandAvatar && arguments.isAvatarExpanded } set { arguments.isAvatarExpanded = newValue } }

    static func colorful(_ peer: Peer?) -> Bool { PeerInfoStructure.record("palette", PeerInfoHeaderInk.facts(peer, nameColors: nil, dark: theme.colors.isDark))["colorful"]?.isTruthy == true }
    static func usesContactEditor(for view: PeerView) -> Bool { PeerInfoStructure.resolve("contactEditor", .record(["contact": .bool(view.peerIsContact), "mainUserBot": (peerViewMainPeer(view) as? TelegramUser).map { .bool($0.isBot) } ?? .null])).isTruthy }
    static func contactEditTheme(for peer: Peer?, context: Context, presentation: TelegramPresentationTheme = theme) -> PeerInfoRowTheme {
        var facts = PeerInfoHeaderInk.facts(peer, nameColors: context.peerNameColors, dark: presentation.colors.isDark); facts["cover"] = true
        let edge = PeerInfoStructure.resolve("edge", .record(facts))
        return PeerInfoCardAppearance.contactEditTheme(edge: edge == .null ? nil : PeerInfoHeaderInk.color(edge), presentation: presentation)
    }

    var layout: LoomRecord {
        let outer = inset, expanded = isAvatarExpanded
        let viewport: LoomRecord = ["top": .double(outer.top), "bottom": .double(outer.bottom), "left": .double(outer.left), "right": .double(outer.right),
                                    "compact": .bool(usesCompactDetachedHeader), "width": .double(width), "block": .double(blockWidth),
                                    "expanded": .bool(expanded), "viewport": .double(expanded ? scrollHost?.bounds.height ?? 0 : 0)]
        if let measuredLayout, measuredLayout.viewport == viewport { return measuredLayout.layout }
        var input = layoutFacts; for (k, v) in viewport { input[k] = v }
        let result = PeerInfoStructure.record("layout", input)
        measuredLayout = (viewport, result)
        return result
    }

    init(_ initialSize: NSSize, stableId: AnyHashable, context: Context, arguments: PeerInfoArguments<Context>, peerView: PeerView, threadData: MessageHistoryThreadData?, threadId: Int64?, stories: PeerExpiringStoryListContext.State? = nil, viewType: PeerInfoViewType, editing: Bool, updatingPhotoState: PeerInfoUpdatingPhotoState? = nil, updatePhoto: @escaping (NSImage?, NSEvent?) -> Void = { _, _ in }, giftsContext: ProfileGiftsContext? = nil, threadPeer: EnginePeer? = nil, savedMusic: ProfileSavedMusicContext.State? = nil, profileSavedMusic: ProfileSavedMusicContext? = nil, isAgent: Bool = false, mutedByDefault: Bool = false) {
        var peer = peerInfoMainPeer(peerView, context: context)
        let cachedUser = peerView.cachedData as? CachedUserData, hideEmojiStatus = cachedUser?.isSuspiciousPeer == true
        if hideEmojiStatus, let user = peer as? TelegramUser { peer = user.withUpdatedEmojiStatus(nil) }
        (self.peer, self.threadPeer, self.threadData, self.peerView, self.context, self.editing, self.threadId) = (peer, threadPeer, threadData, peerView, context, editing, threadId)
        (self.giftsContext, self.arguments, self.savedMusic, self.profileSavedMusic, self.mutedByDefault, self.updatingPhotoState, self.updatePhoto) = (giftsContext, arguments, savedMusic, profileSavedMusic, mutedByDefault, updatingPhotoState, updatePhoto)
        let walletCardBalance: Int64?, wallet: Value
        if #available(macOS 10.15, *) {
            walletCardBalance = cachedUser?.walletCard?.totalBalance()
            wallet = .record(["platform": true, "cloud": .bool(peerView.peerId.namespace == Namespaces.Peer.CloudUser), "hasWallet": .bool(AppActions.perform(.peerInfoHasWallet, context) == true), "balance": walletCardBalance.map { .int(Int($0)) } ?? .null])
        } else { (walletCardBalance, wallet) = (nil, .null) }
        let user = peer as? TelegramUser, forum = peer.map(peerIsChannelForum) == true
        let story: Value = stories.map { state in
            let colors = peer?.profileColor.map { context.peerNameColors.getProfile($0).filtered(theme.contentFilter) }
            return .record(["count": .int(state.items.count), "unseen": .int(state.unseenCount), "active": .bool(state.hasUnseen), "close": .bool(state.hasUnseenCloseFriends),
                            "live": .bool(state.hasLiveItems), "monochrome": .bool(theme.colors.parent.isMonochrome), "main": colors.map { PeerInfoHeaderInk.rgba($0.main.lighter()) } ?? .null, "secondary": colors?.secondary.map(PeerInfoHeaderInk.rgba) ?? .null])
        } ?? .null
        let badges = (left: Self.badgeValue(peer, left: true), right: Self.badgeValue(peer, left: false))
        self.badges = badges
        var result = stringStatus(for: peerView, context: context, expanded: true)
        let presence: Value = switch (peerView.peerPresences[arguments.peerId] as? TelegramUserPresence)?.status {
        case let .lastMonth(hidden)?: .record(["kind": "lastMonth", "hidden": .bool(hidden)])
        case let .lastWeek(hidden)?: .record(["kind": "lastWeek", "hidden": .bool(hidden)])
        case let .recently(hidden)?: .record(["kind": "recently", "hidden": .bool(hidden)])
        default: .null
        }
        let giftSlug: Value = { if case let .starGift(_, _, _, slug, _, _, _, _, _)? = peer?.emojiStatus?.content { return .string(slug) }; return .null }()
        let rating: Value = cachedUser?.starRating.map { .record(["peerId": peer.map { .string(String($0.id.toInt64())) } ?? .null, "level": .int(Int($0.level))]) } ?? .null
        let facts: LoomRecord = [
            "flags": .record(["avatarSize": LoomSkinHost.token("profileAvatarSize", screen: "peerinfo.root").map(Value.int) ?? .null, "compactHeader": LoomSkinHost.token("profileCompactHeader", screen: "peerinfo.root").map(Value.int) ?? .null,
                              "kind": .string(user != nil ? "user" : peer is TelegramGroup ? "group" : peer is TelegramChannel ? "channel" : ""), "contact": .bool(peerView.peerIsContact),
                              "photoEmpty": .bool(user?.photo.isEmpty == true), "botCanEdit": .bool(user?.botInfo?.flags.contains(.canEdit) == true), "canEditGroupInfo": .bool(peer?.groupAccess.canEditGroupInfo == true),
                              "editing": .bool(editing), "thread": .bool(threadId != nil), "largeImage": .bool(peer?.largeProfileImage != nil), "threadData": .bool(threadData != nil), "forum": .bool(forum),
                              "presence": presence, "mainUserBot": (peerViewMainPeer(peerView) as? TelegramUser).map { .bool($0.isBot) } ?? .null,
                              "scam": .bool(peer?.isScam == true), "fake": .bool(peer?.isFake == true), "verified": .bool(peer?.isVerified == true), "premium": .bool(peer?.isPremium == true)]),
            "story": story,
            "status": .record(["agent": .bool(isAgent), "status": .string(result.status), "personalPhoto": .bool(user?.photo.contains(where: \.isPersonal) == true),
                               "monoforum": peerViewMonoforumMainPeer(peerView).map { .string($0.displayTitle) } ?? .null, "threadPeer": threadPeer.map { .string($0._asPeer().displayTitle) } ?? .null,
                               "threadTitle": threadData.map { .string($0.info.title) } ?? .null, "peerTitle": peer.map { .string($0.displayTitle) } ?? .null]),
            "identity": .record(["peer": .bool(peer != nil), "peerId": peer.map { .string(String($0.id.toInt64())) } ?? .null, "emoji": .bool(peer?.emojiStatus != nil),
                                 "verificationIcon": .bool(peer?.verificationIconFileId != nil), "control": badges.right, "leftBadge": badges.left,
                                 "premiumBlocked": .bool(context.premiumIsBlocked), "hidesEmojiStatus": .bool(hideEmojiStatus), "giftSlug": giftSlug, "rating": rating]),
            "palette": .record(PeerInfoHeaderInk.facts(peer, nameColors: context.peerNameColors, dark: theme.colors.isDark)),
            "music": .record(["context": .bool(profileSavedMusic != nil), "first": .bool(savedMusic?.files.first != nil), "state": .bool(savedMusic != nil), "loading": .bool(savedMusic?.dataState == .loading), "cached": .bool(cachedUser?.savedMusic != nil)]),
            "subscribe": .record(["channelData": .bool(peerView.cachedData is CachedChannelData), "video": .bool(peer?.hasVideo == true),
                                  "group": .bool(peer.map { $0.isGroup || $0.isSupergroup || $0.isGigagroup } == true), "members": .int(Int((peerView.cachedData as? CachedChannelData)?.participantsSummary.memberCount ?? 0))]),
            "wallet": wallet, "external": .bool(context.isExternal), "emojiId": .bool(peer?.profileBackgroundEmojiId != nil), "background": .string(PeerInfoLoomRowsItem.hex(theme.colors.background)),
        ]
        let model = PeerInfoStructure.record("headerRow", facts, environment: PeerInfoPresentationLocalization.shared)
        (self.model, self.flags, self.palette) = (model, PeerInfoHeaderInk.record(model["flags"]), PeerInfoHeaderInk.record(model["palette"]))
        self.canExpandAvatar = self.flags["canExpandAvatar"]?.isTruthy == true
        let music = model["music"]?.asString
        self.musicFile = music == "first" ? savedMusic?.files.first : music == "cached" ? cachedUser?.savedMusic : nil
        self.walletBalance = model["wallet"]?.isTruthy == true ? walletCardBalance : nil
        let texts = PeerInfoHeaderInk.record(model["texts"])
        if let title = texts["title"]?.asString { result = result.withUpdatedTitle(title) }
        if let status = texts["status"]?.asString { result = result.withUpdatedStatus(status) }
        self.result = result
        super.init(initialSize, stableId: stableId, viewType: viewType, inset: NSEdgeInsets(left: 8, right: 8, top: 8))
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        let success = super.makeSize(width, oldWidth: oldWidth)
        let inner = viewType.innerInset
        layoutFacts = PeerInfoStructure.record("headerMetrics", [
            "model": .record(model), "title": .string(result.title), "status": .string(result.status),
            "width": .double(self.width), "block": .double(blockWidth), "selfPeer": .bool(peer?.id == context.peerId),
            "innerLeft": .double(inner.left), "innerRight": .double(inner.right), "innerTop": .double(inner.top), "innerBottom": .double(inner.bottom),
            "right": badges.right, "left": badges.left, "legacy": .bool(viewType == .legacy),
            "navigation": .double(PeerInfoView<Context>.navigationHeight), "spacing": .double(PeerInfoView<Context>.profileSectionSpacing),
            "detachedSide": .double(12)
        ], environment: PeerInfoPresentationLocalization.shared)
        headerActions = model["actions"]?.isTruthy == true ? peerInfoHeaderActions(
            arguments: arguments, peerView: peerView, peer: peer, threadId: threadId, usesProfileLayout: usesProfileLayout,
            profileBandWidth: profileBandWidth, colored: colorfulProfile, accent: PeerInfoLoomRowsItem.hex(PeerInfoHeaderInk.color(palette["accent"])),
            mutedByDefault: mutedByDefault, translate: { [weak self] in self?.arguments.enableTranslate() }, width: blockWidth, theme: theme
        ) : .empty
        layoutFacts["n"] = .int(headerActions.buttons.count)
        layoutFacts["tiles"] = .list(headerActions.tileHeight.map { [$0] } ?? [])
        measuredLayout = nil
        return success
    }

    private static func badgeValue(_ peer: Peer?, left: Bool) -> Value {
        peer.flatMap { PremiumStatusControl.controlSize($0, true, left: left) }.map { .record(["w": .double($0.width), "h": .double($0.height)]) } ?? .null
    }

    func makeHeaderBinding(page: PeerInfoLoomPage) -> PeerInfoHeaderBindingHost { PeerInfoHeaderBinding<Context>(page: page) }
    func showStatusUnlocker() { if let peer { LoomScreens.present("premium.privacy_upsell", context: context, state: ["peerId": .string(String(peer.id.toInt64()))]) } }
    func openNavigationTopics() { if let peer, isTopic { PeerInfoUIHooks.shared.openForum(peer.id, true, context) } }
    func openWalletBalance(morphSource: (() -> NSView?)? = nil) { if #available(macOS 10.15, *), let peer { PeerInfoAppActions.showPeerBalanceObserved(context, peer, morphSource, analyticsContext: arguments.captureAnalyticsContext()) } }
    func openProfileMusic() {
        guard let profileSavedMusic, let musicFile, let peer = peer.flatMap(EnginePeer.init) else { return }
        if let active = PeerInfoUIHooks.shared.activeProfileMusic(context, peer.id) {
            PeerInfoUIHooks.shared.showProfileMusicPlayerList(context, peer, active.playing ?? musicFile, active.state, active.context)
        } else { PeerInfoUIHooks.shared.startProfileMusic(context, peer, profileSavedMusic, musicFile, savedMusic) }
    }
    func openPeerStory() {
        guard let peerId = peer?.id else { return }
        let table = scrollHost
        arguments.openStory(.init(peerId: peerId, id: nil, messageId: nil, transitionSlot: { [weak table] peerId, _, _ in
            table?.firstRowValue { row in
                guard let header = row as? PeerInfoProfileHeader, header.peer?.id == peerId else { return nil }
                return header.scrollHost?.screen?.loomView?.interactionView(id: PeerInfoLoomPage.headerAvatarPictureID).map(ObjectIdentifier.init)
            }
        }, setProgress: { [weak self] in (self?.scrollHost?.headerBinding as? PeerInfoHeaderBinding<Context>)?.setOpenProgress($0) }))
    }
}

final class PeerInfoHeaderBinding<Context: AccountContextProtocol>: NSObject, PeerInfoHeaderBindingHost {
    static var uniqueSource: String { "peerHeader:uniqueBackground" }
    static var patternSource: String { "peerHeader:emojiPattern" }
    private weak var page: PeerInfoLoomPage?
    private(set) weak var boundItem: HostedRowItem?
    private func headerItem() -> PeerInfoProfileHeader<Context>? { boundItem as? PeerInfoProfileHeader<Context> }
    var nameInteractions: TextViewInteractions? { headerItem()?.profileNameInteractions }
    private var cornersMove = false, profileMusic: PeerInfoProfileMusic?, preloadedWalletCard: WalletCard?
    private var emojiSpawn: PeerInfoSpawnEmojiPattern?
    private let patternSlot = PeerInfoHeaderBlockLayer(layer: CALayer(), source: PeerInfoHeaderBinding.patternSource)
    private var uniqueBackground: UniqueGiftBackgroundLayer?, uniqueSlot: PeerInfoHeaderBlockLayer?, uniqueSerial = 0
    private let giftOrbit = ProfileGiftOrbitDriver()
    private var storyRequest: MetaDisposable?, listener: TableScrollListener!, photoImportGeneration: UInt64 = 0
    private var geometry: LoomRecord = [:], plan: LoomRecord = [:]
    private var block: CGRect { frame(geometry["block"]) }
    private lazy var structureRuntime = try? PeerInfoStructure.makeRuntime()
    private var topicIcon: (sticker: InlineStickerItemLayer, source: String)?, topicIconSerial = 0

    init(page: PeerInfoLoomPage) {
        self.page = page
        super.init()
        patternSlot.layer.masksToBounds = false
        giftOrbit.attachSticker = { [weak self] in $0.superview = self?.page?.screen?.view }
        giftOrbit.musicLighting = { [weak self] night, avatar, pulse, lights in
            guard let self, let page = self.page, let view = page.profileOwner as? PeerInfoView<Context>, let root = view.page?.view, let pageView = page.screen?.view else { return }
            let origin = root.convert(NSPoint(x: self.block.minX, y: self.block.minY - page.liveDocumentOffset.y), from: pageView)
            var shifted = lights
            for index in stride(from: 0, to: shifted.count - 6, by: 7) { shifted[index] += Float(origin.x); shifted[index + 1] += Float(origin.y) }
            view.setProfileMusicLighting(night: night, avatar: avatar == .zero ? .zero : avatar.offsetBy(dx: origin.x, dy: origin.y), pulse: pulse, lights: shifted)
        }
        giftOrbit.openGift = { [weak self] context, peer, _, gift, giftsContext, morph in
            guard let self, let page = self.page, let window = page.window as? Window,
                  let controller = LoomScreens.modal("stars.gift.nft", context: context, native: ["peer": peer, "profileGift": gift, "giftsContext": giftsContext as Any]) else { return }
            LoomScreens.present(controller, for: window, source: .region { [weak page] in
                guard let page, let pageView = page.screen?.view else { return nil }
                let offset = page.liveDocumentOffset.y
                return morph.frame().map { ModalMorphRegion(view: pageView, rect: $0.offsetBy(dx: 0, dy: -offset), cornerRadius: min($0.width, $0.height) / 2, onHold: morph.hold, landingLayer: morph.landing) }
            })
        }
        listener = .init(dispatchWhenVisibleRangeUpdated: false) { [weak self] _ in self?.updateSpawnerFraction() }
    }

    deinit {
        storyRequest?.dispose()
        if let emojiSpawn { emojiSpawn.hostedProfilePattern(own: patternSlot.layer)?.removeFromSuperlayer() }
    }

    func accepts(_ item: HostedRowItem) -> Bool { item is PeerInfoProfileHeader<Context> }
    private var backingScale: CGFloat { page?.backingScaleFactor ?? System.backingScale }

    func performIdentityAction(_ action: String) {
        guard let item = headerItem() else { return }
        switch action {
        case "show": item.showStatusUnlocker()
        case "topics": item.openNavigationTopics()
        case "badgeNft": if case let .starGift(_, _, _, slug, _, _, _, _, _)? = item.peer?.emojiStatus?.content { AppActions.perform(.peerInfoExecuteNftLink, item.context, (item.context.meUrlDisplayPrefix + "nft/\(slug)", slug)) }
        case "badgePremium": if let peerId = item.peer?.id { PeerInfoUIHooks.shared.showPremiumBoarding(item.context, .profile(peerId), false, nil) }
        default: break
        }
    }

    func applyOnlineCounts(recent: Int32?, total: Int32?) {
        guard let item = headerItem() else { return }
        let updated = stringStatus(for: item.peerView, context: item.context, onlineMemberCount: recent, memberCount: total)
        guard updated != item.result else { return }
        item.result = updated
        _ = item.makeSize(item.width, oldWidth: 0)
        item.noteHeightOfRow(animated: true)
        (item.scrollHost?.profileOwner as? PeerInfoView<Context>)?.refreshProfileIdentity(for: item)
    }

    func hostedLayer(_ element: Element) -> LoomHostedLayer? {
        if let topicIcon, element.style.image == topicIcon.source { return LoomAnimatedEmoji(topicIcon.sticker, respectsLiteMode: false) }
        if element.style.image == Self.patternSource, emojiSpawn != nil { return patternSlot }
        if let uniqueSlot, element.style.image == uniqueSlot.source { return uniqueSlot }
        return nil
    }

    private func avatarEvent(_ name: String, _ args: [Value]) {
        guard let item = headerItem() else { return }
        switch name {
        case "headerAvatarTap":
            if args.first?.asString == "story" { item.openPeerStory() }
            else if args.first?.asString == "gallery" { openAvatarGallery(item) }
        case "headerAvatarMenu":
            guard let page = item.scrollHost, let view = page.screen?.loomView, let event = Platform.current.input.nativeEvent else { return }
            LoomMenuHost.show("peer.info.avatar.menu", bundle: .module, data: ["mode": "story"], event: event, for: view, account: item.context) { [weak self, weak item] id in
                if id == "photo", let item { self?.openAvatarGallery(item) }
            }
        case "headerAvatarExpand":
            let expanded = args.first?.isTruthy == true, settle = args.dropFirst().first?.asDouble ?? 0
            DispatchQueue.main.async { [weak self] in self?.setAvatarExpanded(expanded, settle: settle) }
        case "headerAvatarTopic":
            if let file = topicIcon?.sticker.file, let ref = file.emojiReference ?? file.stickerReference,
               let preview = LoomScreens.modal("stickers.set", context: item.context, native: ["emoji": ref]) { LoomScreens.present(preview, for: item.context.window) }
        case "headerPill":
            if args.first?.asString == "peerHeader:pill:music" { item.openProfileMusic() }
            else if args.first?.asString == "peerHeader:pill:balance" { item.openWalletBalance(morphSource: { [weak item] in item?.scrollHost?.screen?.loomView?.interactionView(id: "peerHeader:pill:balance") }) }
        case "headerAvatarDropProbe":
            let pb = Platform.current.pasteboard(named: "Apple CFPasteboard drag")
            let files = pb.filePaths.map { Value.list($0.map { .record(["size": (try? URL(fileURLWithPath: $0).resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Value.int) ?? .null, "importable": .bool(isImportableImageFile(URL(fileURLWithPath: $0)))]) }) }
            let facts: Value = .record(["image": .bool(pb.availableType(from: [.tiff, .png]) != nil), "files": files ?? .null])
            DispatchQueue.main.async { [weak item] in item?.scrollHost?.setHeaderDropFacts(facts) }
        case "headerAvatarDrop":
            guard let name = args.first?.asString else { return }
            photoImportGeneration &+= 1
            let generation = photoImportGeneration
            isolatedImage(pasteboard: Platform.current.pasteboard(named: name)) { [weak self, weak item] image in
                guard let self, let item, self.page?.window != nil, self.boundItem === item, self.photoImportGeneration == generation, let image else { return }
                item.updatePhoto(image, nil)
            }
        default: break
        }
    }

    private func openAvatarGallery(_ item: PeerInfoProfileHeader<Context>) {
        guard let peer = item.peer, peer.largeProfileImage != nil else { return }
        PeerInfoUIHooks.shared.showPhotosGallery(item.context, peer.id, item.stableId, item.scrollHost)
    }

    private func setAvatarExpanded(_ expanded: Bool, settle: Double) {
        guard let item = headerItem() else { return }
        notePhotoExpanded(expanded, animated: true)
        item.isAvatarExpanded = expanded
        item.noteHeightOfRow(animated: true)
        item.arguments.avatarExpandedDidChange?()
        delay(settle) { [weak self, weak item] in
            _ = self?.page?.screen?.loomView?.handle("headerAvatarSettled")
            self?.updateSpawnerFraction()
            item?.arguments.avatarExpandedDidChange?()
        }
    }

    private func notePhotoExpanded(_ expanded: Bool, animated: Bool) {
        guard let event = structure("photoShown", [.bool(expanded), .bool(animated)])?.asString,
              let view = headerItem()?.scrollHost?.screen?.loomView else { return }
        _ = view.handle(event, [.double(CACurrentMediaTime())])
    }

    private func frame(_ value: Value?) -> CGRect {
        let v = (value?.asList ?? []).map { CGFloat($0.asDouble ?? 0) } + [0, 0, 0, 0]
        return CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
    }
    private func media(_ name: String) -> CGRect { if case let .record(frames)? = geometry["frames"] { return frame(frames[name]) }; return .zero }
    private func structure(_ handler: String, _ args: [Value]) -> Value? { guard let rt = structureRuntime, rt.handle(handler, args) else { return nil }; return rt.value(of: "result") }
    private func structureRecord(_ handler: String, _ facts: LoomRecord) -> LoomRecord { PeerInfoHeaderInk.record(structure(handler, [.record(facts)])) }
    private func profilePatternHost(for item: PeerInfoProfileHeader<Context>) -> CALayer? { plan["patternHosted"]?.isTruthy == true ? (item.scrollHost?.profileOwner as? PeerInfoView<Context>)?.profilePatternLayer : nil }

    private func updateSpawnerFraction() {
        giftOrbit.updateViewport(headerItem()?.scrollHost?.giftOrbitPlanes, cornerRadius: headerItem()?.scrollHost?.layer?.cornerRadius ?? 0)
        guard let item = headerItem(), let table = item.scrollHost else { giftOrbit.resetGifts(); return }
        let layout = item.layout
        let scroll = structureRecord("scrollDecor", ["offset": number(table.liveDocumentOffset.y), "height": layout["height"] ?? .null, "unique": .bool(uniqueBackground != nil), "emoji": .bool(emojiSpawn != nil),
                                                     "expanded": .bool(item.isAvatarExpanded), "editing": .bool(item.editing), "bot": .bool(item.peer?.isBot == true),
                                                     "nameY": number(item.inset.top + layout.dimension("name")), "navigation": number(PeerInfoView<Context>.navigationHeight)])
        if let emojiSpawn {
            if let owner = table.profileOwner as? PeerInfoView<Context>, let root = owner.page?.view, emojiSpawn.patternLayer.superlayer === owner.profilePatternLayer {
                let avatar = media("avatar")
                emojiSpawn.updateProfilePattern(center: root.convert(CGPoint(x: block.minX + avatar.midX, y: block.minY + avatar.midY - table.liveDocumentOffset.y), from: table.screen?.view), scrollOffset: table.liveDocumentOffset.y, headerHeight: layout.dimension("height"))
            } else { emojiSpawn.fraction = CGFloat(scroll["emojiFraction"]?.asDouble ?? 0) }
        }
        uniqueBackground?.patternTransitionFraction = CGFloat(scroll["photoFraction"]?.asDouble ?? 0)
        if let peer = item.peer, let giftsContext = item.giftsContext {
            giftOrbit.hasColoredProfile = item.colorfulProfile
            giftOrbit.update(context: item.context, giftsContext: giftsContext, peer: .init(peer), avatarTransitionFraction: CGFloat(scroll["giftTransition"]?.asDouble ?? 0))
        } else { giftOrbit.resetGifts() }
    }

    func windowChanged() {
        if let uniqueBackground, let window = page?.window { uniqueBackground.contentsScale = window.backingScaleFactor }
        if boundItem != nil { layout() }
    }

    func detach() {
        if let emojiSpawn { emojiSpawn.hostedProfilePattern(own: patternSlot.layer)?.removeFromSuperlayer() }
        page?.removeScroll(listener: listener)
        giftOrbit.resetGifts()
        boundItem = nil
    }

    func layout() { layout(animated: false) }

    private func layout(animated: Bool) {
        guard let item = headerItem() else { return }
        cornersMove = animated
        publishFacts()
        guard block.width > 0 else { return }
        let collapsedPhotoFrame = media("collapsed")
        if let uniqueBackground, let status = item.peer?.emojiStatus {
            uniqueBackground.update(context: item.context, content: UniqueGiftBackgroundContent(emojiStatus: status),
                                    style: .profile(avatarCenter: media("uniqueCenter").origin, avatarSize: collapsedPhotoFrame.width, defaultHeight: block.height, gradientCenter: media("uniqueGradientCenter").origin))
        }
        if let emoji = emojiSpawn {
            if let host = profilePatternHost(for: item) { if emoji.placeProfilePattern(in: host) { item.scrollHost?.showProfilePattern(animated: animated) } }
            else { emoji.restoreOwnPattern(in: patternSlot.layer, size: media("pattern").size); emoji.patternCenter = nil }
        }
        if let page = item.scrollHost, case let .record(identity)? = geometry["identity"], identity["inline"]?.isTruthy == true {
            page.placeInlineHeaderIdentity(item, top: item.inset.top, centerX: block.midX, nameTop: CGFloat(identity["nameTop"]?.asDouble ?? 0), visible: identity["visible"]?.isTruthy == true)
        }
        if block.height > 0 { giftOrbit.blockFrame = block; giftOrbit.avatarFrame = media("avatar") }
        updateSpawnerFraction()
    }

    func update(_ newItem: HostedRowItem, animated: Bool) {
        guard let item = newItem as? PeerInfoProfileHeader<Context> else { return }
        boundItem = item
        let monoforum = peerViewMonoforumMainPeer(item.peerView)
        let binding = structureRecord("avatarBinding", ["expanded": .bool(item.arguments.isAvatarExpanded), "available": .bool(item.canExpandAvatar), "video": false,
                                                        "uploading": .bool(item.updatingPhotoState != nil), "thread": .bool(item.threadPeer != nil), "monoforum": .bool(monoforum != nil)])
        let expanded = binding["expanded"]?.isTruthy == true
        if item.arguments.isAvatarExpanded != expanded { item.arguments.isAvatarExpanded = expanded }
        item.scrollHost?.addScroll(listener: listener)
        item.scrollHost?.headerAvatarEvent = { [weak self] in self?.avatarEvent($0, $1) }
        updateTopicIcon(item)
        var avatarPeers = [item.effectivePeer].compactMap { $0 }
        if let monoforum, binding["monoforum"]?.isTruthy == true { avatarPeers.append(monoforum) }
        item.scrollHost?.setHeaderAvatarPeers(item, peers: avatarPeers)
        plan = PeerInfoHeaderInk.record(item.model["decor"])
        if plan["unique"]?.isTruthy == true {
            if uniqueBackground == nil {
                let current = UniqueGiftBackgroundLayer()
                uniqueBackground = current; uniqueSerial &+= 1
                uniqueSlot = PeerInfoHeaderBlockLayer(layer: current.layer, source: Self.uniqueSource + ":\(uniqueSerial)")
                if let window = page?.window { current.contentsScale = window.backingScaleFactor }
            }
        } else { uniqueBackground = nil; uniqueSlot = nil }
        if plan["emoji"]?.isTruthy == true, let emoji = item.peer?.profileBackgroundEmojiId {
            let current = emojiSpawn ?? {
                let p = PeerInfoSpawnEmojiPattern(size: NSMakeSize(180, 180))
                if profilePatternHost(for: item) == nil { patternSlot.layer.addSublayer(p.patternLayer) }
                emojiSpawn = p; return p
            }()
            current.darkensCover = item.palette["patternDarkensCover"]?.isTruthy == true
            let host = profilePatternHost(for: item)
            current.set(fileId: emoji, color: PeerInfoHeaderInk.color(item.palette["emoji"]), context: item.context, inlinePacksContext: item.context.inlinePacksContext, animated: animated && (host == nil || current.patternLayer.superlayer === host))
        } else if let pattern = emojiSpawn {
            if let hosted = pattern.hostedProfilePattern(own: patternSlot.layer), !animated || item.scrollHost?.fadeOutProfilePattern(hosted) != true { hosted.removeFromSuperlayer() }
            pattern.patternLayer.removeFromSuperlayer(); emojiSpawn = nil
        }
        if item.musicFile != nil, let peer = item.peer {
            let music = profileMusic ?? PeerInfoProfileMusic()
            profileMusic = music; music.changed = { [weak self] in self?.layout() }; music.bindPlayback(item.context, peerId: peer.id)
        } else { profileMusic = nil }
        if #available(macOS 10.15, *), item.walletBalance != nil, let card = (item.peerView.cachedData as? CachedUserData)?.walletCard, card != preloadedWalletCard {
            preloadedWalletCard = card; AppActions.perform(.peerInfoPreloadPeerCard, item.context, card)
        }
        notePhotoExpanded(item.isAvatarExpanded, animated: animated)
        updateSpawnerFraction()
        item.scrollHost?.headerGiftEvent = { [weak self] name, args in
            if name == "headerGiftIntroStart" { self?.emojiSpawn?.animateIn(delay: args.first?.asDouble ?? 0); self?.giftOrbit.willAnimateIn() }
            else if name == "headerGiftCover" { self?.giftOrbit.animateIn() }
        }
        layout(animated: animated)
    }

    func interactionPhoto(animateIn: Bool) -> String {
        guard case let .record(decision)? = structure("interactionPhoto", [.bool(headerItem()?.isAvatarExpanded == true), .bool(animateIn)]) else { return PeerInfoLoomPage.headerAvatarPictureID }
        if decision["morph"]?.isTruthy == true, let item = boundItem { item.scrollHost?.updateHeaderPhotoMorph(for: item, started: true) }
        return decision["expanded"]?.isTruthy == true ? PeerInfoLoomPage.headerExpandedPhotoID : PeerInfoLoomPage.headerAvatarPictureID
    }
    func interactionFinished() { if let item = boundItem { item.scrollHost?.updateHeaderPhotoMorph(for: item, started: false) } }

    private func updateTopicIcon(_ item: PeerInfoProfileHeader<Context>) {
        guard let threadData = item.threadData, item.isTopic else { topicIcon = nil; return }
        let info = threadData.info
        if let topicIcon, topicIcon.sticker.file?.fileId.id == info.icon { return }
        let size = NSMakeSize(item.flags.dimension("photo"), item.flags.dimension("photo"))
        let sticker: InlineStickerItemLayer? = info.icon.map { .init(account: item.context.account, inlinePacksContext: item.context.inlinePacksContext, emoji: .init(fileId: $0, file: nil, emoji: ""), size: size, playPolicy: .loop) }
            ?? (TelegramUtilsHooks.shared.topicFile?(info.title, info.iconColor, item.threadId == 1)).map { .init(account: item.context.account, file: $0, size: size, playPolicy: .loop) }
        topicIconSerial += 1
        topicIcon = sticker.map { ($0, "peerHeader:topicIcon:\(topicIconSerial)") }
    }

    func setOpenProgress(_ signal: Signal<Never, NoError>) {
        let request = MetaDisposable(); storyRequest = request; SetOpenStoryDisposable(request)
        Queue.mainQueue().after(0.2) { [weak self, weak request] in if let self, let request, self.storyRequest === request { self.publishFacts(ringAnimated: true) } }
        request.set((signal |> afterDisposed { [weak self, weak request] in
            Queue.mainQueue().async { if let self, let request, self.storyRequest === request { self.storyRequest = nil; self.publishFacts(ringAnimated: true) } }
        }).start())
    }

    private func pillFacts(_ item: PeerInfoProfileHeader<Context>) -> Value {
        let music = item.musicFile.flatMap { profileMusic?.facts($0) }
        let balance: Value? = item.walletBalance.map { .record(["nano": .string(String($0)), "separator": .string(walletDecimalSeparator), "grouping": .string(walletGroupingSeparator)]) }
        guard music != nil || balance != nil else { return .null }
        let card = PeerInfoCardAppearance.cardLayout
        func axis(_ s: CGFloat) -> Value { let f = NSFont.semibold(s); return number(f.ascender + f.descender) }
        return .record(["music": music ?? .null, "balance": balance ?? .null, "style": .record([
            "glass": .string(String(describing: theme.appearance.glassAppearance)), "background": item.model["background"] ?? .null,
            "band": number(item.profileBandWidth), "cardMax": number(card.maxWidth), "cardInset": number(card.horizontalInset), "axis": .list([axis(.short), axis(.text)])
        ])])
    }

    private func publishFacts(ringAnimated: Bool = false) {
        guard let item = headerItem(), let page = item.scrollHost else { return }
        let layout = item.layout, inner = item.viewType.innerInset
        let image = item.peer?.largeProfileImage?.dimensions.size ?? CGSize(width: 640, height: 640)
        let facts: LoomRecord = [
            "layout": .record(layout),
            "onlinePeer": .string(String(item.peerView.peerId.toInt64())),
            "block": .record(["width": number(item.width), "scale": number(backingScale), "top": number(item.inset.top), "bottom": number(item.inset.bottom),
                              "left": number(item.inset.left), "right": number(item.inset.right), "legacy": .bool(item.viewType == .legacy),
                              "compact": .bool(item.usesCompactDetachedHeader), "card": item.cardLayout.map { number($0.width(for: item.width)) } ?? .null]),
            "media": .record(["imageW": number(image.width), "imageH": number(image.height)]),
            "corners": .record(["position": item.viewType.documentPosition, "plainList": .bool(theme.colors.listBackground == theme.colors.background),
                                "radius": item.cardLayout.map { number($0.cornerRadius) } ?? .null, "unique": uniqueSlot.map { .string($0.source) } ?? .null,
                                "patternSource": emojiSpawn != nil ? .string(Self.patternSource) : .null, "patternHosted": .bool(profilePatternHost(for: item) != nil),
                                "expanded": .bool(item.isAvatarExpanded), "innerLeft": number(inner.left), "innerRight": number(inner.right), "move": .bool(cornersMove)]),
            "identity": .record(["pinHost": .bool(page.profileOwner is PeerInfoView<Context>), "innerTop": number(inner.top)]),
            "identitySource": .record(["layout": .record(layout), "text": item.layoutFacts["text"] ?? .null, "statusInk": item.palette["grayText"] ?? .null, "facts": item.model["identity"] ?? .null]),
            "model": .record(item.model), "pills": pillFacts(item),
            "avatar": .record(["peer": item.effectivePeer.map { .string(String($0.id.toInt64())) } ?? .null, "topicIcon": topicIcon.map { .string($0.source) } ?? .null,
                               "title": .string(item.effectivePeer?.displayTitle ?? item.result.title.trimmingCharacters(in: .whitespacesAndNewlines)),
                               "expanded": .bool(item.isAvatarExpanded), "loading": .bool(storyRequest != nil), "ringAnimated": .bool(ringAnimated),
                               "editable": .record(["uploading": .bool(item.updatingPhotoState != nil)]), "scroll": .record(["unique": .bool(uniqueBackground != nil), "emoji": .bool(emojiSpawn != nil)])]),
        ]
        geometry = page.setHeaderFacts(item, facts, upload: item.updatingPhotoState) { [weak item, weak self, weak page] in
            guard let item, let self, self.boundItem === item, page?.headerAvatarEditable == true else { return }
            if let photo = item.updatingPhotoState { photo.cancel() } else { item.updatePhoto(nil, Platform.current.input.nativeEvent) }
        }
    }
}

private func number(_ value: CGFloat) -> Value { .double(Double(value)) }
