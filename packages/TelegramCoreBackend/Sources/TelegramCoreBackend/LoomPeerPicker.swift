import Cocoa
import ColorPalette
import InputDataUI
import Localization
import LoomAppKit
import LoomCore
import Colors; import ColorEquality; import FoundationUtils
import LoomTelegram
import LoomUI
import PlatformServices
import Postbox
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public struct PeerPickerSettings: OptionSet {
    public var rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let remote = PeerPickerSettings(rawValue: 1 << 1)
    public static let contacts = PeerPickerSettings(rawValue: 1 << 2)
    public static let groups = PeerPickerSettings(rawValue: 1 << 3)
    public static let excludeBots = PeerPickerSettings(rawValue: 1 << 4)
    public static let channels = PeerPickerSettings(rawValue: 1 << 5)
    public static let bots = PeerPickerSettings(rawValue: 1 << 6)
    public static let checkInvite = PeerPickerSettings(rawValue: 1 << 7)
    public static let botAdminChannels = PeerPickerSettings(rawValue: 1 << 8)

    enum ChatSource: Equatable {
        case recent(count: Int)
        case localChannels(count: Int)
        case search(String)
    }

    func chatSource(for query: String) -> ChatSource {
        if !query.isEmpty { return .search(query.lowercased()) }
        return contains(.botAdminChannels) ? .localChannels(count: .max) : .recent(count: 100)
    }

    func allows(_ peer: Peer, exclude: Set<PeerId>) -> Bool {
        if exclude.contains(peer.id) { return false }
        if contains(.botAdminChannels), let channel = peer as? TelegramChannel {
            return channel.isChannel && channel.participationStatus == .member && channel.hasPermission(.addAdmins)
        }
        if peer.isGroup || peer.isSupergroup || peer.isGigagroup, contains(.groups) { return !contains(.checkInvite) || peer.canInviteUsers }
        if peer.isUser, !peer.isBot, contains(.contacts) { return true }
        if peer.isChannel, contains(.channels) { return !contains(.checkInvite) || peer.canInviteUsers }
        if peer.isBot, contains(.bots) { return true }
        return false
    }
}

public struct PeerPickerBlock {
    public let separator: String
    public let peerIds: [PeerId]
    public init(separator: String, peerIds: [PeerId]) {
        self.separator = separator
        self.peerIds = peerIds
    }
}

public struct PeerPickerTopAction {
    public let title: String
    public let color: NSColor
    public let icon: CGImage
    public let callback: () -> Void
    public init(title: String, color: NSColor, icon: CGImage, callback: @escaping () -> Void) {
        self.title = title
        self.color = color
        self.icon = icon
        self.callback = callback
    }
}

public struct PeerPickerVisibility {
    public let isPrivate: Bool
    public let hiddenPeerIds: Set<PeerId>
    public let allowsActivity: (PeerId) -> Bool
    public let showsAsStranger: (Peer, String) -> Bool
    public init(isPrivate: Bool = false, hiddenPeerIds: Set<PeerId> = [], allowsActivity: @escaping (PeerId) -> Bool = { _ in true }, showsAsStranger: @escaping (Peer, String) -> Bool = { _, _ in false }) {
        self.isPrivate = isPrivate
        self.hiddenPeerIds = hiddenPeerIds
        self.allowsActivity = allowsActivity
        self.showsAsStranger = showsAsStranger
    }
    func allows(_ peer: Peer, query: String) -> Bool {
        guard isPrivate || !hiddenPeerIds.isEmpty else { return true }
        return allowsActivity(peer.id) || showsAsStranger(peer, query)
    }
}

public typealias PeerPickerFactsPayload = (request: String, groups: [String: [(peer: Peer, presence: PeerPresence?, flags: [String: Bool])]], fields: [String: Value], icons: [String: CGImage])

public struct PeerPickerHooks {
    public var visibility: (Account) -> Signal<PeerPickerVisibility, NoError> = { _ in .single(PeerPickerVisibility()) }
    public var currentVisibility: (Account) -> PeerPickerVisibility = { _ in PeerPickerVisibility() }
    public var stringForRight: (TelegramChatAdminRightsFlags, Bool, TelegramChatBannedRights?) -> String = { _, _, _ in "" }
    public var createGroupDirectly: (any AccountContextProtocol, [PeerId], CreateGroupRequires, @escaping (PeerId) -> Void) -> Void = { _, _, _, _ in }
    public var openChat: (any AccountContextProtocol, PeerId) -> Void = { _, _ in }
    public init() {}
    private static var installed = PeerPickerHooks()
    public static var shared: PeerPickerHooks { installed }
    public static func install(_ hooks: PeerPickerHooks) { installed = hooks }
}

public enum PeerPickerSource {
    case contacts(settings: PeerPickerSettings = [.contacts, .remote], excludePeerIds: [PeerId] = [], blocks: [PeerPickerBlock] = [], defaultSelected: [PeerId] = [], topAction: PeerPickerTopAction? = nil, isLookSavedMessage: Bool = true, savedStatus: String? = nil, linkInvation: ((Int) -> Void)? = nil)
    case chats(settings: PeerPickerSettings = [.contacts, .remote], excludePeerIds: [PeerId] = [], premiumBlock: Bool = false, miniappsBlock: Bool = false, topAction: PeerPickerTopAction? = nil)
    case communityChats(excludePeerIds: [PeerId] = [])
    case groupMembers(peerId: PeerId, participants: Atomic<[PeerId: RenderedChannelParticipant]>? = nil)
    case channelMembers(peerId: PeerId, manager: PeerChannelMemberCategoriesContextsManager, settings: PeerPickerSettings = [.remote], topAction: PeerPickerTopAction? = nil, participants: Atomic<[PeerId: RenderedChannelParticipant]>? = nil, contextMenu: ((Peer, @escaping () -> Void) -> Signal<[ContextMenuItem], NoError>)? = nil)
    case channelOwner(peerId: PeerId, manager: PeerChannelMemberCategoriesContextsManager, participants: Atomic<[PeerId: RenderedChannelParticipant]>? = nil)
    case botRequest(peerType: ReplyMarkupButtonRequestPeerType, createGroup: (() -> Void)?, createChannel: (() -> Void)?, limit: Int32, window: Window)
    case facts(provider: (String) -> Signal<PeerPickerFactsPayload, NoError>, linkInvation: ((Int) -> Void)?, performPeerAction: ((PeerId, Int) -> Void)?)
}

private enum PickerItem {
    case requirements(Value)
    case actionButton(title: String, icon: CGImage, index: Int, color: NSColor, closes: Bool, action: (Int) -> Void)
    case separator(String)
    case peer(peer: Peer, presence: PeerPresence?, enabled: Bool, ignoreStatus: Bool, isLookSaved: Bool, savedStatus: String?)
    case searchEmpty(CGImage)
    case botRequestEmpty(requirements: Value, create: (() -> Void)?)
}

private final class PickerDynamicImages: LoomImageSource {
    private var storage: [String: CGImage] = [:]
    private let fallback: LoomImageSource?
    init(fallback: LoomImageSource?) { self.fallback = fallback }
    func set(_ images: [String: CGImage]) { storage = images }
    func handles(_ name: String) -> Bool { storage[name] != nil || fallback?.handles(name) == true }
    func appliesTransforms(_ name: String) -> Bool { storage[name] == nil && fallback?.appliesTransforms(name) == true }
    func drawsRowThumbInWindowSpace(_ name: String) -> Bool { storage[name] == nil && fallback?.drawsRowThumbInWindowSpace(name) == true }
    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? { fallback?.inlineMedia(id, size: size, tint: tint) }
    func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        if let image = storage[name] { let f = max(1, scale); return CGSize(width: CGFloat(image.width) / f, height: CGFloat(image.height) / f) }
        return fallback?.imageSize(name, scale: scale)
    }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if let image = storage[name] { update(image, false); return nil }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if let image = storage[name] { update(image, false); return nil }
        return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
    }
}

private final class PeerPickerSession {
    let context: any AccountContextProtocol
    let source: PeerPickerSource
    let limit: Int32
    let okTitle: String
    let preventsConcurrent: Bool
    let isNewGroup: Bool
    let selectedPeerIds: Set<PeerId>
    let confirmation: ([PeerId]) -> Signal<Bool, NoError>
    let onProceed: ([PeerId]) -> Void
    let presentation: TelegramPresentationTheme?
    let imageSource: PickerDynamicImages
    let avatars: any LoomPeerAvatarSource
    private let queryPromise = ValuePromise<String>("", ignoreRepeated: true)
    private let cachedPeers = Atomic<[PeerId: Peer]>(value: [:])
    private var actionButtons: [String: (Int, (Int) -> Void)] = [:]
    private var peerAction: ((PeerId, Int) -> Void)?
    private var tokenSeq = 0
    private var revision = 0
    private let entriesDisposable = MetaDisposable()
    private let confirmDisposable = MetaDisposable()
    private let menuDisposable = MetaDisposable()
    private let loadDisposable = MetaDisposable()
    private let adminsDisposable = MetaDisposable()
    private weak var screen: LoomScreenController?

    init(context: any AccountContextProtocol, source: PeerPickerSource, limit: Int32, okTitle: String, preventsConcurrent: Bool, isNewGroup: Bool, selectedPeerIds: Set<PeerId>, presentation: TelegramPresentationTheme?, confirmation: @escaping ([PeerId]) -> Signal<Bool, NoError>, onProceed: @escaping ([PeerId]) -> Void) {
        self.context = context
        self.source = source
        self.limit = limit
        self.okTitle = okTitle
        self.preventsConcurrent = preventsConcurrent
        self.isNewGroup = isNewGroup
        self.selectedPeerIds = selectedPeerIds
        self.presentation = presentation
        self.confirmation = confirmation
        self.onProceed = onProceed
        self.imageSource = PickerDynamicImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        self.avatars = LoomPeerAvatars.make(account: context.account, fallback: imageSource)
    }

    deinit {
        entriesDisposable.dispose()
        confirmDisposable.dispose()
        menuDisposable.dispose()
        loadDisposable.dispose()
        adminsDisposable.dispose()
    }

    private var activeTheme: TelegramPresentationTheme { presentation ?? theme }

    func initialState(extra: [String: Value] = [:]) -> [String: Value] {
        var categories: [Peer] = [], peerIds: [Value] = []
        for id in selectedPeerIds.sorted() {
            if id.namespace._internalGetInt32Value() == ChatListFilterPeerCategories.Namespace {
                categories.append(TelegramFilterCategory(category: .init(rawValue: Int32(id.id._internalGetInt64Value()))))
            } else {
                peerIds.append(.string(String(id.toInt64())))
            }
        }
        if !categories.isEmpty { remember(categories) }
        var state = extra
        state["initialPeerIds"] = .list(peerIds)
        state["initData"] = .record([
            "ready": .bool(true),
            "selected": .list(categories.map { .record(["peerId": .string(String($0.id.toInt64())), "title": .string($0.compactDisplayTitle), "avatar": .string("peer:\($0.id.toInt64())")]) }),
            "limit": .int(Int(limit)),
            "okTitle": .string(okTitle),
            "behaviorTitle": .null,
            "preventsConcurrent": .bool(preventsConcurrent),
            "isNewGroup": .bool(isNewGroup),
            "maxGroupMembers": .int(0),
            "maxSupergroupMembers": .int(0),
        ])
        return state
    }

    func libraries() -> LoomLibraries {
        LoomTelegramLibraries.requests { [weak self] command, args, call in
            self?.handle(command, args: args, call: call)
            call.reply(.null)
        }
    }

    func attach(to screen: LoomScreenController) {
        self.screen = screen
        _ = screen.hostObject("peers.picker.session") { self }
        let query = queryPromise.get() |> distinctUntilChanged
        let signal: Signal<(Value, Bool), NoError>
        if case let .facts(provider, linkInvation, performPeerAction) = source {
            self.peerAction = performPeerAction
            let visibility = PeerPickerHooks.shared.visibility(context.account)
            let lastQuery = Atomic<String>(value: "")
            signal = combineLatest(query |> mapToSignal { provider($0) }, visibility) |> deliverOnMainQueue |> map { [weak self] payload, vis in
                let updated = lastQuery.swap(payload.request) != payload.request && !payload.request.isEmpty
                return (self?.encodeFacts(payload, visibility: vis, linkInvation: linkInvation, updated: updated) ?? .null, updated)
            }
        } else {
            let visibility = PeerPickerHooks.shared.visibility(context.account)
            let showsStrangers: Bool = switch source {
            case let .contacts(settings, _, _, _, _, _, _, _): settings.contains(.remote)
            case .channelMembers: true
            default: false
            }
            signal = combineLatest(makeItems(query: query), visibility) |> deliverOnMainQueue |> map { [weak self] pack, vis in
                let (items, updated, req) = pack
                let q = showsStrangers ? req : ""
                let filtered = items.filter { item in
                    guard case let .peer(peer, _, _, _, _, _) = item else { return true }
                    return vis.allows(peer, query: q)
                }
                return (self?.encodeItems(filtered, updated: updated) ?? .null, updated)
            }
        }
        entriesDisposable.set(signal.start(next: { [weak screen] value, updated in
            guard let screen, value != .null else { return }
            screen.set("list", value)
            screen.handle("change", [.string("list")])
            if updated, let view = screen.loomView, let scroll = view.firstScroll(), scroll.scrollOffset.y != 0 {
                view.scroll(scroll, toOffset: 0, animated: false)
            }
        }))
    }

    private func handle(_ command: String, args: [Value], call: LoomCall) {
        switch command {
        case "search": queryPromise.set(args.first?.text ?? "")
        case "confirm":
            guard args.count >= 2 else { return }
            let peerIds = Self.peerIds(from: args[1]) ?? []
            let idStrings = peerIds.map { Value.string(String($0.toInt64())) }
            confirmDisposable.set((confirmation(peerIds) |> then(.single(false)) |> take(1) |> deliverOnMainQueue).start(next: { accepted in
                call.send(args[0].text, [.bool(accepted), .list(idStrings)])
            }))
        case "proceed":
            if let ids = args.first.flatMap(Self.peerIds(from:)) { onProceed(ids) }
        case "action":
            if let id = args.first?.text, let handler = actionButtons[id] { handler.1(handler.0) }
        case "peerAction":
            guard args.count >= 2, let raw = Int64(args[0].text), let idx = Int(args[1].text) else { return }
            peerAction?(PeerId(raw), idx)
        case "menu":
            guard let raw = args.first?.text, let id = Int64(raw), let peer = cachedPeers.with({ $0[PeerId(id)] }),
                  case let .channelMembers(_, _, _, _, _, menu?) = source, let screen = call.ownerScreen else { return }
            menuDisposable.set((menu(peer) { [weak screen] in screen?.finish(.null) } |> deliverOnMainQueue).start(next: { [weak screen] items in
                if !items.isEmpty { screen?.showMenu(items) }
            }))
        case "limitReached":
            if case let .botRequest(_, _, _, lim, window) = source {
                LoomAppUI.info(translate(key: "SelectPeers.LimitReached", ["\(lim)"]), for: window)
            } else {
                Platform.current.sounds.beep()
            }
        default: break
        }
    }

    private func remember(_ peers: [Peer]) {
        cachedPeers.modify { current in
            var next = current
            for p in peers { next[p.id] = p }
            return next
        }
        avatars.update(peers)
    }

    private static let peerShape = LoomShapeBuilder([
        "account", "actions", "addressName", "avatar", "bot", "channel", "emojiStatus", "enabled", "fake",
        "grayAccent", "group", "id", "ignoreStatus", "index", "kind", "lookSaved", "passLeft", "peerId", "premium",
        "presence", "presenceAccent", "savedStatus", "savedStatusAccent", "scam", "selectLeft", "shortTitle",
        "subscribers", "title", "verificationIcon", "verified",
    ])

    private func peerRecord(_ peer: Peer, presence: PeerPresence?, rowId: String, index: Int, enabled: Bool, ignoreStatus: Bool, isLookSaved: Bool, savedStatus: String?) -> Value {
        let avatar = isLookSaved ? LoomPeerAvatars.savedLookName(peer.id, accountPeerId: context.peerId) : "peer:\(peer.id.toInt64())"
        let status = presenceStatus(presence)
        let t = activeTheme
        return Self.peerShape.make([
            .bool(peer.id == context.peerId), .list([]), peer.addressName.map(Value.string) ?? .null,
            .string(avatar), .bool(peer.isBot), .bool(peer.isChannel), .bool(peer.emojiStatus != nil),
            .bool(enabled), .bool(peer.isFake), .bool(t.colors.grayText == t.colors.accent),
            .bool(peer.isGroup || peer.isSupergroup), .string(rowId), .bool(ignoreStatus), .int(index),
            .string("peer"), .bool(isLookSaved), .bool(false), .string(String(peer.id.toInt64())),
            .bool(peer.isPremium), status.map { .string($0.0) } ?? .null, .bool(status?.1 == true),
            savedStatus.map(Value.string) ?? .null, .bool(theme.colors.grayText == t.colors.accent),
            .bool(peer.isScam), .bool(false), .string(peer.compactDisplayTitle), .null,
            .string(peer.displayTitle), .bool(peer.verificationIconFileId != nil), .bool(peer.isVerified),
        ])
    }

    private func presenceStatus(_ presence: PeerPresence?) -> (String, Bool)? {
        guard let p = presence as? TelegramUserPresence else { return nil }
        let serverTime = context.account.network.globalTime
        let diff = serverTime > 0 ? floor(serverTime - Date().timeIntervalSince1970) : 0
        let now = Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
        let t = activeTheme
        let (text, _, color) = userPresenceText(p, timeDifference: diff, relativeTo: now, customTheme: UserPresenceColors(grayTextColor: t.colors.grayText, accentColor: t.colors.accent))
        return (text, color == t.colors.accent)
    }

    private func encodeItems(_ items: [PickerItem], updated: Bool) -> Value {
        if updated { revision += 1 }
        var out: [Value] = [], peers: [Peer] = [], nextActions: [String: (Int, (Int) -> Void)] = [:], nextImages: [String: CGImage] = [:]
        var seen: Set<PeerId> = []
        let accent = activeTheme.colors.accent
        for (offset, item) in items.enumerated() {
            switch item {
            case let .requirements(req):
                out.append(.record(["id": .string("req:\(offset)"), "kind": .string("requirements"), "index": .int(-10), "requirements": req]))
            case let .actionButton(title, icon, idx, color, closes, action):
                let id = "action:\(offset):\(idx)"
                nextActions[id] = (idx, action)
                tokenSeq += 1
                let iconName = "selectPeersAction:\(id):\(tokenSeq)"
                nextImages[iconName] = icon
                let sz = icon.backingSize
                out.append(.record(["id": .string(id), "kind": .string("actionButton"), "index": .int(idx), "title": .string(title),
                                    "color": .string(color == accent ? "accent" : LoomColorHex.clampedSRGB(color.srgba, omittingOpaqueAlpha: true)),
                                    "icon": .string(iconName), "iconWidth": .double(sz.width), "iconHeight": .double(sz.height), "closes": .bool(closes)]))
            case let .separator(title):
                out.append(.record(["id": .string("sep:\(offset)"), "kind": .string("separator"), "index": .int(offset), "title": .string(title)]))
            case let .peer(peer, presence, enabled, ignoreStatus, isLookSaved, savedStatus):
                peers.append(peer)
                let packed = String(peer.id.toInt64())
                let rowId = seen.insert(peer.id).inserted ? "peer:\(packed)" : "peer:\(packed):\(offset)"
                out.append(peerRecord(peer, presence: presence, rowId: rowId, index: offset, enabled: enabled, ignoreStatus: ignoreStatus, isLookSaved: isLookSaved, savedStatus: savedStatus))
            case let .searchEmpty(icon):
                tokenSeq += 1
                let iconName = "selectPeersEmpty:\(offset):\(tokenSeq)"
                nextImages[iconName] = icon
                let sz = icon.backingSize
                out.append(.record(["id": .string("searchEmpty:\(offset)"), "kind": .string("searchEmpty"), "index": .int(offset),
                                    "icon": .string(iconName), "iconWidth": .double(sz.width), "iconHeight": .double(sz.height)]))
            case let .botRequestEmpty(req, create):
                if let create { nextActions["botRequestEmpty"] = (0, { _ in create() }) }
                out.append(.record(["id": .string("botRequestEmpty"), "kind": .string("botRequestEmpty"), "index": .int(offset), "requirements": req]))
            }
        }
        remember(peers)
        actionButtons = nextActions
        imageSource.set(nextImages)
        return .record(["ready": .bool(true), "revision": .int(revision), "items": .list(out)])
    }

    private func encodeFacts(_ payload: PeerPickerFactsPayload, visibility: PeerPickerVisibility, linkInvation: ((Int) -> Void)?, updated: Bool) -> Value {
        if updated { revision += 1 }
        var images: [String: CGImage] = [:], iconsRecord: [String: Value] = [:], peers: [Peer] = []
        for (name, img) in payload.icons {
            tokenSeq += 1
            let key = "selectPeersFact:\(name):\(tokenSeq)"
            images[key] = img
            let sz = img.backingSize
            iconsRecord[name] = .record(["name": .string(key), "width": .double(sz.width), "height": .double(sz.height)])
        }
        var record = payload.fields
        record["request"] = .string(payload.request)
        record["icons"] = .record(iconsRecord)
        for (group, rows) in payload.groups {
            let visible = rows.filter { visibility.allows($0.peer, query: "") }
            peers.append(contentsOf: visible.map(\.peer))
            record[group] = .list(visible.map { row in
                var fields: [String: Value] = row.flags.mapValues { .bool($0) }
                fields["row"] = peerRecord(row.peer, presence: row.presence, rowId: "peer:\(row.peer.id.toInt64())", index: 0, enabled: true, ignoreStatus: false, isLookSaved: true, savedStatus: nil)
                return .record(fields)
            })
        }
        remember(peers)
        actionButtons = [:]
        if let linkInvation { for i in 0..<2 { actionButtons["link:\(i)"] = (i, linkInvation) } }
        imageSource.set(images)
        return .record(["ready": .bool(true), "revision": .int(revision), "items": .list([]), "facts": .record(record)])
    }

    private static func isPeerLess(_ lhs: Peer, _ rhs: Peer) -> Bool {
        let cmp: ComparisonResult
        switch (lhs.indexName, rhs.indexName) {
        case let (.title(a, _), .title(b, _)): cmp = a.compare(b)
        case let (.title(a, _), .personName(_, b, _, _)): let r = a.compare(b); cmp = r == .orderedSame ? .orderedAscending : r
        case let (.personName(a, _, _, _), .title(b, _)): let r = a.compare(b); cmp = r == .orderedSame ? .orderedDescending : r
        case let (.personName(af, al, _, _), .personName(bf, bl, _, _)):
            let r = al.compare(bl)
            if r != .orderedSame { cmp = r }
            else if let c = af.first, let s = String(c).unicodeScalars.first, !CharacterSet.letters.contains(s) { cmp = .orderedDescending }
            else { cmp = af.compare(bf) }
        }
        return cmp == .orderedAscending
    }

    private static func isGroupCompatible(_ peer: Peer) -> Bool {
        if let user = peer as? TelegramUser, let botInfo = user.botInfo { return botInfo.flags.contains(.worksWithGroups) }
        return true
    }

    private func makeItems(query: Signal<String, NoError>) -> Signal<([PickerItem], Bool, String), NoError> {
        let account = context.account, engine = context.engine
        func chatPeers(_ query: String, settings: PeerPickerSettings = []) -> Signal<[Peer], NoError> {
            switch settings.chatSource(for: query) {
            case let .search(text):
                return account.postbox.searchPeers(query: text) |> map { $0.compactMap(\.chatMainPeer) }
            case let .localChannels(count):
                return engine.messages.getAllLocalChannels(count: count) |> mapToSignal(engine.data.loomReadStoredPeers)
                    |> map { $0.map { $0._asPeer() } }
            case let .recent(count):
                return account.viewTracker.tailChatListView(groupId: .root, count: count) |> map { value in
                    value.0.entries.reversed().compactMap { if case let .MessageEntry(d) = $0 { return d.renderedPeer.chatMainPeer }; return nil }
                }
            }
        }
        let prev = Atomic<String?>(value: nil)
        let emptyIcon: () -> CGImage = { [weak self] in TelegramThemeHooks.shared.image(.iconEmptySearchResults).precomposed((self?.activeTheme ?? theme).colors.grayText) }
        switch source {
        case let .contacts(settings, excludeIds, blocks, defaultSelected, topAction, isLookSaved, savedStatus, linkInvation):
            let exclude = Set(excludeIds)
            let excludeBots = settings.contains(.excludeBots)
            return query |> mapToSignal { [context] q in
                if q.isEmpty {
                    let accountPeer = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId))
                    return combineLatest(context.engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: true)), accountPeer, context.engine.peers.recentPeers(), PeerPickerHooks.shared.visibility(account))
                        |> deliverOn(prepareQueue)
                        |> map { view, accPeer, recent, vis in
                            var items: [PickerItem] = []
                            if let linkInvation {
                                let icon = TelegramThemeHooks.shared.image(.iconInviteViaLink).precomposed(theme.colors.accent, flipVertical: true)
                                items.append(.actionButton(title: translate(key: "PeerSelect.InviteViaLink", []), icon: icon, index: 0, color: theme.colors.accent, closes: true, action: linkInvation))
                            }
                            if let topAction {
                                items.append(.actionButton(title: topAction.title, icon: topAction.icon, index: 0, color: topAction.color, closes: false, action: { _ in topAction.callback() }))
                            }
                            if let accPeer = accPeer?._asPeer() {
                                let ok: (Peer) -> Bool = { !$0.isDeleted && (!excludeBots || !$0.isBot) }
                                var peers = view.peers.map { $0._asPeer() }.filter { ok($0) && vis.allowsActivity($0.id) }.sorted(by: Self.isPeerLess)
                                let all = peers + [accPeer]
                                var seen: Set<PeerId> = []
                                func add(_ p: Peer) {
                                    seen.insert(p.id)
                                    items.append(.peer(peer: p, presence: view.presences[p.id]?._asPresence(), enabled: !exclude.contains(p.id), ignoreStatus: false, isLookSaved: isLookSaved, savedStatus: savedStatus))
                                }
                                for b in blocks {
                                    let ids = Set(b.peerIds)
                                    let found = all.filter { ids.contains($0.id) }
                                    guard !found.isEmpty else { continue }
                                    items.append(.separator(b.separator))
                                    for p in found where !seen.contains(p.id) { add(p) }
                                }
                                if !defaultSelected.isEmpty {
                                    let ds = Set(defaultSelected)
                                    for p in peers where ds.contains(p.id) && !seen.contains(p.id) { add(p) }
                                }
                                if case let .peers(rawRecent) = recent {
                                    let list = rawRecent.filter { !seen.contains($0.id) && (!excludeBots || ok($0)) && vis.allowsActivity($0.id) }
                                    if !list.isEmpty {
                                        items.append(.separator(translate(key: "SelectPeers.Frequent", [])))
                                        for p in list where !p.isEqual(accPeer) { add(p) }
                                        peers = peers.filter { !seen.contains($0.id) }
                                        if !peers.isEmpty { items.append(.separator(translate(key: "SelectPeers.Contacts", []))) }
                                    }
                                }
                                for p in peers where !p.isEqual(accPeer) && !seen.contains(p.id) {
                                    seen.insert(p.id)
                                    if Self.isGroupCompatible(p) { add(p) }
                                }
                            }
                            if items.isEmpty { items.append(.searchEmpty(emptyIcon())) }
                            return (items, prev.swap(q) != q, q)
                        }
                }
                let lower = q.lowercased()
                let local = account.postbox.searchContacts(query: lower) |> map { uniquePeers(from: $0.0) }
                let remote: Signal<([Peer], Bool), NoError> = settings.contains(.remote)
                    ? .single(([], true)) |> then(Signal<Void, NoError>.single(()) |> delay(0.2, queue: Queue.concurrentDefaultQueue()) |> mapToSignal { _ in
                        context.engine.contacts.searchRemotePeers(query: lower) |> map { ($0.map { $0.peer._asPeer() } + $1.map { $0.peer._asPeer() }, false) }
                    })
                    : .single(([], false))
                return combineLatest(local, remote) |> runOn(prepareQueue) |> mapToSignal { localPeers, remotePair in
                    let ok: (Peer) -> Bool = { p in !p.isDeleted && (!excludeBots || !p.isBot) && (!p.isChannel || settings.contains(.channels)) && (settings.contains(.groups) || (!p.isSupergroup && !p.isGroup)) }
                    let vis = PeerPickerHooks.shared.currentVisibility(account)
                    let loc = localPeers.filter { ok($0) && vis.allowsActivity($0.id) && $0.id != account.peerId && Self.isGroupCompatible($0) }
                    let locIds = Set(loc.map(\.id))
                    let glob = remotePair.0.filter { ok($0) && vis.allows($0, query: q) && $0.id != account.peerId && !locIds.contains($0.id) && Self.isGroupCompatible($0) }
                    return account.postbox.transaction { tx -> [PeerId: PeerPresence] in
                        loc.reduce(into: [:]) { if let p = tx.getPeerPresence(peerId: $1.id) { $0[$1.id] = p } }
                    } |> map { presences in
                        var items: [PickerItem] = loc.map { .peer(peer: $0, presence: presences[$0.id], enabled: !exclude.contains($0.id), ignoreStatus: false, isLookSaved: isLookSaved, savedStatus: savedStatus) }
                        if !glob.isEmpty {
                            items.append(.separator(translate(key: "Search.Separator.GlobalPeers", [])))
                            items += glob.map { .peer(peer: $0, presence: nil, enabled: !exclude.contains($0.id), ignoreStatus: false, isLookSaved: isLookSaved, savedStatus: savedStatus) }
                        }
                        if items.isEmpty && !(remotePair.1 && q.count >= 5) { items.append(.searchEmpty(theme.icons[.emptySearch])) }
                        return (items, prev.swap(q) != q, q)
                    }
                }
            }
        case let .chats(settings, excludeIds, premiumBlock, miniappsBlock, topAction):
            let exclude = Set(excludeIds)
            return query |> mapToSignal { q in
                return chatPeers(q, settings: settings) |> deliverOn(prepareQueue) |> map { peers in
                    var items: [PickerItem] = []
                    if let topAction { items.append(.actionButton(title: topAction.title, icon: topAction.icon, index: 0, color: topAction.color, closes: false, action: { _ in topAction.callback() })) }
                    func addCat(_ cat: ChatListFilterPeerCategories) {
                        items.append(.separator(translate(key: "SelectPeers.UserTypes", [])))
                        items.append(.peer(peer: TelegramFilterCategory(category: cat), presence: nil, enabled: true, ignoreStatus: true, isLookSaved: true, savedStatus: nil))
                        items.append(.separator(translate(key: "SelectPeers.Chats", [])))
                    }
                    if premiumBlock { addCat(.premiumUsers) }
                    if miniappsBlock { addCat(.miniApps) }
                    for p in peers where settings.allows(p, exclude: exclude) {
                        items.append(.peer(peer: p, presence: nil, enabled: true, ignoreStatus: true, isLookSaved: true, savedStatus: nil))
                    }
                    if items.isEmpty { items.append(.searchEmpty(theme.icons[.emptySearch])) }
                    return (items, prev.swap(q) != q, q)
                }
            }
        case let .communityChats(excludeIds):
            let exclude = Set(excludeIds)
            return context.engine.peers.adminedPublicChannels(scope: .forCommunity) |> map { $0.map { $0.peer._asPeer() } } |> mapToSignal { peers in
                query |> map { q in
                    let lower = q.lowercased()
                    let list = peers.filter { !exclude.contains($0.id) && (lower.isEmpty || $0.displayTitle.lowercased().contains(lower)) }
                    var items: [PickerItem] = list.map { .peer(peer: $0, presence: nil, enabled: true, ignoreStatus: true, isLookSaved: true, savedStatus: nil) }
                    if items.isEmpty { items.append(.searchEmpty(theme.icons[.emptySearch])) }
                    return (items, prev.swap(q) != q, q)
                }
            }
        case let .groupMembers(peerId, participants):
            let key = PostboxViewKey.peer(peerId: peerId, components: .all)
            return query |> mapToSignal { q in
                let lower = q.lowercased()
                return account.postbox.combinedView(keys: [key]) |> map { combined in
                    guard let pv = combined.views[key] as? PeerView, let cached = pv.cachedData as? CachedGroupData, let list = cached.participants,
                          let creator = list.participants.first(where: { if case .creator = $0 { return true }; return false }).flatMap({ pv.peers[$0.peerId] }) else {
                        return ([.searchEmpty(theme.icons[.emptySearch])], prev.swap(q) != q, q)
                    }
                    let rendered: [RenderedChannelParticipant] = list.participants.compactMap { part in
                        guard let peer = pv.peers[part.peerId] else { return nil }
                        let item: RenderedChannelParticipant
                        switch part {
                        case .creator: item = RenderedChannelParticipant(participant: .creator(id: peer.id, adminInfo: nil, rank: nil), peer: .init(peer))
                        case .admin:
                            let info = ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: .internal_groupSpecific), promotedBy: creator.id, canBeEditedByAccountPeer: creator.id == account.peerId)
                            item = RenderedChannelParticipant(participant: .member(id: peer.id, invitedAt: 0, adminInfo: info, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: .init(peer), peers: [creator.id: .init(creator), peer.id: .init(peer)])
                        case .member:
                            item = RenderedChannelParticipant(participant: .member(id: peer.id, invitedAt: 0, adminInfo: nil, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: .init(peer), peers: [creator.id: .init(creator), peer.id: .init(peer)])
                        }
                        if lower.isEmpty { return item }
                        return peer.displayTitle.lowercased().components(separatedBy: " ").contains { $0.hasPrefix(lower) } ? item : nil
                    }
                    _ = participants?.swap(rendered.reduce(into: [:]) { $0[$1.peer.id] = $1 })
                    var items: [PickerItem] = rendered.filter { $0.peer.id != account.peerId }.map { .peer(peer: $0.peer._asPeer(), presence: $0.presences[$0.peer.id], enabled: true, ignoreStatus: false, isLookSaved: true, savedStatus: nil) }
                    if items.isEmpty { items.append(.searchEmpty(theme.icons[.emptySearch])) }
                    return (items, prev.swap(q) != q, q)
                }
            }
        case let .channelMembers(peerId, manager, settings, topAction, participants, _):
            let loadDisposable = self.loadDisposable
            let debounced: Signal<String, NoError> = query |> mapToSignal { q in
                q.isEmpty ? .single(q) : .single(q) |> delay(0.2, queue: .mainQueue())
            }
            return debounced |> mapToSignal { [context] q in
                let promise = Promise<[RenderedChannelParticipant]>()
                var isLoading = false
                loadDisposable.set(manager.recent(peerId: peerId, searchQuery: q.isEmpty ? nil : q, requestUpdate: true) { state in
                    if case .loading = state.loadingState { isLoading = true; if q.isEmpty { promise.set(.single(state.list)) } }
                    else { isLoading = false; promise.set(.single(state.list)); _ = participants?.swap(state.list.reduce(into: [:]) { $0[$1.peer.id] = $1 }) }
                }.0)
                let remote: Signal<([(Peer, PeerPresence?)], [(Peer, PeerPresence?)], Bool), NoError>
                if !q.isEmpty && settings.contains(.remote) {
                    let lower = q.lowercased()
                    remote = combineLatest(account.postbox.searchContacts(query: lower) |> map(\.0), context.engine.contacts.searchRemotePeers(query: lower) |> map { ($0.map { $0.peer._asPeer() }, $1.map { $0.peer._asPeer() }) })
                        |> mapToSignal { loc, rem in
                            let allLocal = loc + rem.0
                            return account.postbox.multiplePeersView(allLocal.map(\.id)) |> take(1) |> map { view in
                                let vis = PeerPickerHooks.shared.currentVisibility(account)
                                let ok: (Peer) -> Bool = { $0.isUser || ($0.isBot && !settings.contains(.excludeBots)) }
                                let c = allLocal.filter { ok($0) && vis.allowsActivity($0.id) }.map { ($0, view.presences[$0.id]) }
                                let g = (allLocal.filter { vis.showsAsStranger($0, q) } + rem.1).filter(ok).map { ($0, vis.allowsActivity($0.id) ? view.presences[$0.id] : nil) }
                                return (c, g, false)
                            }
                        }
                } else {
                    remote = .single(([], [], false))
                }
                return combineLatest(promise.get(), remote) |> map { list, extra in
                    var items: [PickerItem] = [], seen: Set<PeerId> = [account.peerId]
                    if let topAction { items.append(.actionButton(title: topAction.title, icon: topAction.icon, index: 0, color: topAction.color, closes: false, action: { _ in topAction.callback() })) }
                    for p in list where seen.insert(p.peer.id).inserted {
                        items.append(.peer(peer: p.peer._asPeer(), presence: p.presences[p.peer.id], enabled: true, ignoreStatus: false, isLookSaved: true, savedStatus: nil))
                    }
                    let users = extra.0.filter { seen.insert($0.0.id).inserted }
                    if !users.isEmpty {
                        items.append(.separator(translate(key: "Channel.SelectPeers.Contacts", [])))
                        items += users.map { .peer(peer: $0.0, presence: $0.1, enabled: true, ignoreStatus: false, isLookSaved: true, savedStatus: nil) }
                    }
                    let glob = extra.1.filter { seen.insert($0.0.id).inserted }
                    if !glob.isEmpty {
                        items.append(.separator(translate(key: "Channel.SelectPeers.Global", [])))
                        items += glob.map { .peer(peer: $0.0, presence: $0.1, enabled: true, ignoreStatus: false, isLookSaved: true, savedStatus: nil) }
                    }
                    if items.isEmpty && !isLoading { items.append(.searchEmpty(theme.icons[.emptySearch])) }
                    return (items, prev.swap(q) != q, q)
                }
            }
        case let .channelOwner(peerId, manager, participants):
            let adminsDisposable = self.adminsDisposable, loadDisposable = self.loadDisposable
            let debounced: Signal<String, NoError> = query |> mapToSignal { q in
                q.isEmpty ? .single(q) : .single(q) |> delay(0.2, queue: .mainQueue())
            }
            return debounced |> mapToSignal { q in
                let adminsP = Promise<[RenderedChannelParticipant]>(), membersP = Promise<[RenderedChannelParticipant]>()
                var loadA = false, loadM = false
                let sq = q.isEmpty ? nil : q
                adminsDisposable.set(manager.admins(peerId: peerId, searchQuery: sq) { s in loadA = { if case .loading = s.loadingState { return true }; return false }(); adminsP.set(.single(s.list)) }.0)
                loadDisposable.set(manager.recent(peerId: peerId, searchQuery: sq, requestUpdate: true) { s in loadM = { if case .loading = s.loadingState { return true }; return false }(); membersP.set(.single(s.list)) }.0)
                return combineLatest(adminsP.get(), membersP.get()) |> map { admins, members in
                    var map = admins.reduce(into: [PeerId: RenderedChannelParticipant]()) { $0[$1.peer.id] = $1 }
                    for m in members where map[m.peer.id] == nil { map[m.peer.id] = m }
                    _ = participants?.swap(map)
                    var items: [PickerItem] = [], seen: Set<PeerId> = [account.peerId]
                    func addGroup(_ list: [RenderedChannelParticipant], title: String?) {
                        let filtered = list.filter { !$0.peer._asPeer().isBot && seen.insert($0.peer.id).inserted }
                        guard !filtered.isEmpty else { return }
                        if let title { items.append(.separator(title)) }
                        items += filtered.map { .peer(peer: $0.peer._asPeer(), presence: $0.presences[$0.peer.id], enabled: true, ignoreStatus: false, isLookSaved: true, savedStatus: nil) }
                    }
                    addGroup(admins, title: translate(key: "Admins.GroupAdmins", []))
                    addGroup(members, title: translate(key: "Stats.GroupMembersTitle", []))
                    if items.isEmpty && !(loadA || loadM) { items.append(.searchEmpty(theme.icons[.emptySearch])) }
                    return (items, prev.swap(q) != q, q)
                }
            }
        case let .botRequest(peerType, createGroup, createChannel, _, _):
            return query |> mapToSignal { q in
                return chatPeers(q) |> deliverOn(prepareQueue) |> map { peers in
                    let (req, hasHeader) = Self.botRequirements(peerType)
                    var items: [PickerItem] = peers.filter { Self.matchesBotRequest($0, peerType) }.map { .peer(peer: $0, presence: nil, enabled: true, ignoreStatus: true, isLookSaved: true, savedStatus: nil) }
                    if items.isEmpty && q.isEmpty {
                        let create: (() -> Void)? = switch peerType { case .channel: createChannel; case .group: createGroup; default: nil }
                        items.append(.botRequestEmpty(requirements: req, create: create))
                    }
                    if hasHeader && !q.isEmpty {
                        if items.isEmpty { items.append(.searchEmpty(theme.icons[.emptySearch])) }
                        items.insert(.requirements(req), at: 0)
                        switch peerType {
                        case .group: items.append(.actionButton(title: translate(key: "ChoosePeer.Requirements.Group.Create", []), icon: theme.icons[.select_peer_create_group], index: 0, color: theme.colors.accent, closes: true, action: { _ in createGroup?() }))
                        case .channel: items.append(.actionButton(title: translate(key: "ChoosePeer.Requirements.Channel.Create", []), icon: theme.icons[.select_peer_create_channel], index: 0, color: theme.colors.accent, closes: true, action: { _ in createChannel?() }))
                        default: break
                        }
                    }
                    return (items, prev.swap(q) != q, q)
                }
            }
        case .facts:
            return .never()
        }
    }

    private static func matchesBotRequest(_ peer: Peer, _ peerType: ReplyMarkupButtonRequestPeerType) -> Bool {
        func matchUser(_ expected: Bool?) -> Bool {
            guard let expected else { return true }
            return (peer.usernames.first(where: \.isActive)?.username ?? peer.username != nil) == expected
        }
        func matchRights(_ required: TelegramChatAdminRights?, legacy: Bool) -> Bool {
            guard let required else { return true }
            if let ch = peer as? TelegramChannel { return required.rights.intersection(ch.adminRights?.rights ?? []) == required.rights }
            return legacy && peer.isAdmin
        }
        switch peerType {
        case .createBot: return false
        case let .user(u):
            guard (peer.isUser || peer.isBot), !peer.isDeleted, peer.isBot == (u.isBot ?? false) else { return false }
            return u.isPremium.map { peer.isPremium == $0 } ?? true
        case let .group(g):
            guard peer.isGroup || peer.isSupergroup || peer.isGigagroup, !g.isCreator || peer.groupAccess.isCreator, matchUser(g.hasUsername), g.isForum.map({ peer.isForum == $0 }) ?? true, !g.botParticipant || peer.groupAccess.canAddMembers else { return false }
            return matchRights(g.userAdminRights, legacy: true)
        case let .channel(c):
            guard peer.isChannel, !c.isCreator || peer.groupAccess.isCreator, matchUser(c.hasUsername) else { return false }
            return matchRights(c.userAdminRights, legacy: false)
        }
    }

    private static func botRequirements(_ peerType: ReplyMarkupButtonRequestPeerType) -> (Value, Bool) {
        let base: [TelegramChatAdminRightsFlags] = [.canChangeInfo, .canPostMessages, .canManageDirect, .canEditMessages, .canDeleteMessages, .canBanUsers, .canInviteUsers, .canPinMessages, .canAddAdmins, .canBeAnonymous, .canManageCalls, .canManageTopics]
        let groupFlags: [TelegramChatAdminRightsFlags] = [.canChangeInfo, .canPostMessages, .canManageDirect, .canEditMessages, .canDeleteMessages, .canPostStories, .canEditStories, .canDeleteStories, .canBanUsers, .canInviteUsers, .canPinMessages, .canAddAdmins, .canBeAnonymous, .canManageCalls, .canManageTopics]
        func rights(_ r: TelegramChatAdminRights?, stories: Bool) -> [Value] {
            guard let r else { return [] }
            return (stories ? groupFlags : base).compactMap { r.rights.contains($0) ? .string(PeerPickerHooks.shared.stringForRight($0, true, nil)) : nil }
        }
        switch peerType {
        case .createBot: return (.record(["kind": .string("createBot"), "adminRights": .list([])]), false)
        case let .user(u): return (.record(["kind": .string("user"), "isPremium": u.isPremium.map(Value.bool) ?? .null, "adminRights": .list([])]), u.isPremium != nil)
        case let .group(g):
            let h = g.userAdminRights != nil || g.isForum != nil || g.isCreator || g.hasUsername != nil
            return (.record(["kind": .string("group"), "hasUsername": g.hasUsername.map(Value.bool) ?? .null, "isCreator": .bool(g.isCreator), "isForum": g.isForum.map(Value.bool) ?? .null, "adminRights": .list(h ? rights(g.userAdminRights, stories: true) : [])]), h)
        case let .channel(c):
            let h = c.userAdminRights != nil || c.isCreator || c.hasUsername != nil
            return (.record(["kind": .string("channel"), "hasUsername": c.hasUsername.map(Value.bool) ?? .null, "isCreator": .bool(c.isCreator), "adminRights": .list(h ? rights(c.botAdminRights, stories: false) : [])]), h)
        }
    }

    static func peerIds(from value: Value) -> [PeerId]? {
        guard case let .list(items) = value else { return nil }
        return items.compactMap { Int64($0.text).map(PeerId.init) }
    }
}

public enum LoomPeerPicker {
    public static func configure(screenId: String, environment: LoomUIEnvironment, arguments: LoomScreenArguments) -> LoomScreenConfiguration? {
        guard let context = arguments.context else { return nil }
        let source: PeerPickerSource
        if let direct = arguments.native("source", as: PeerPickerSource.self) {
            source = direct
        } else if let facts = arguments.native("facts", as: ((String) -> Signal<PeerPickerFactsPayload, NoError>).self) {
            source = .facts(provider: facts, linkInvation: arguments.native("linkInvation"), performPeerAction: arguments.native("performPeerAction"))
        } else {
            source = .contacts()
        }
        let limit = arguments.native("limit", as: Int32.self) ?? Int32.max
        let okTitle = arguments.native("okTitle", as: String.self) ?? translate(key: "Modal.OK", [])
        let dark = arguments.native("dark", as: Bool.self) ?? false
        let presentation: TelegramPresentationTheme? = dark ? TelegramThemeHooks.shared.darkAppearance() : arguments.native("presentation", as: TelegramPresentationTheme.self)
        let resolvedEnv = presentation.flatMap { InputDataUIHooks.shared.loomEnvironment($0) } ?? environment
        let isNewGroup = screenId == "create.group.members" || (arguments.native("isNewGroup", as: Bool.self) ?? false)
        let session = PeerPickerSession(
            context: context, source: source, limit: limit, okTitle: okTitle,
            preventsConcurrent: arguments.native("preventsConcurrent", as: Bool.self) ?? false,
            isNewGroup: isNewGroup,
            selectedPeerIds: arguments.native("selectedPeerIds", as: Set<PeerId>.self) ?? [],
            presentation: presentation,
            confirmation: arguments.native("confirmation", as: (([PeerId]) -> Signal<Bool, NoError>).self) ?? { _ in .single(true) },
            onProceed: arguments.native("onProceed", as: (([PeerId]) -> Void).self) ?? { _ in }
        )
        let isSingle = limit == 1 && screenId == "app.peer_picker"
        let onResult = arguments.native("onResult", as: (([PeerId]) -> Void).self)
        let onClose = arguments.native("onClose", as: (() -> Void).self)
        var extra = arguments.state
        if let status = arguments.native("status", as: String.self) { extra["subtitle"] = .string(status) }
        return LoomScreenConfiguration(
            environment: resolvedEnv,
            title: arguments.native("title", as: String.self),
            state: session.initialState(extra: extra),
            libraries: session.libraries(),
            images: session.avatars,
            presentation: presentation,
            meta: isSingle ? ["button": .null] : (screenId == "app.peer_picker" ? ["button": .string(okTitle)] : [:]),
            onResult: onResult.map { cb in { value in if let ids = PeerPickerSession.peerIds(from: value) { cb(ids) } } },
            onClose: onClose,
            configure: { presentable in
                if let screen = (presentable as? LoomScreenModal)?.screen ?? (presentable as? LoomScreenController) {
                    if screenId == "create.group.members" {
                        screen.pageInsets = .init(top: 0, left: 0, bottom: 0, right: 0)
                        screen.observe("headerTitle") { [weak screen] v in screen?.titleText = v.asString }
                    }
                    session.attach(to: screen)
                }
            }
        )
    }

    public static func close(in window: Window) {
        for case let modal as LoomScreenModal in LoomModals.controllers(in: window) where modal.screen.screenId == "app.peer_picker" {
            modal.close()
        }
    }

    public static func present(
        window: Window, context: any AccountContextProtocol, title: String, status: String? = nil,
        source: PeerPickerSource = .contacts(), limit: Int32 = .max,
        confirmation: @escaping ([PeerId]) -> Signal<Bool, NoError> = { _ in .single(true) },
        selectedPeerIds: Set<PeerId> = [], okTitle: String = translate(key: "Modal.OK", []),
        preventsConcurrent: Bool = false, purpose: String = "", dark: Bool = false,
        presentation: TelegramPresentationTheme? = nil, morphSource: LoomModalSource = .automatic
    ) -> Signal<[PeerId], NoError> {
        let resultPromise = Promise<[PeerId]>(), dismissed = DisposableSet(), selected = Atomic(value: false), closed = Atomic(value: false)
        var native: [String: Any] = ["source": source, "limit": limit, "title": title, "okTitle": okTitle, "selectedPeerIds": selectedPeerIds, "preventsConcurrent": preventsConcurrent, "dark": dark, "confirmation": confirmation, "onResult": { (ids: [PeerId]) in _ = selected.swap(true); resultPromise.set(.single(ids)) }, "onClose": { if !selected.with({ $0 }) { _ = closed.swap(true); dismissed.dispose() } }]
        if let status { native["status"] = status }
        if let presentation { native["presentation"] = presentation }
        let open = { if LoomScreens.present("app.peer_picker", context: context, state: ["purpose": .string(purpose)], native: native, source: morphSource, window: window) == nil { _ = closed.swap(true); dismissed.dispose() } }
        if Thread.isMainThread { open() } else { Queue.mainQueue().async(open) }
        let result = resultPromise.get() |> take(1)
        return Signal { subscriber in
            if closed.with({ $0 }) { subscriber.putCompletion(); return EmptyDisposable }
            let disposable = result.start(next: subscriber.putNext, completed: subscriber.putCompletion)
            dismissed.add(ActionDisposable { disposable.dispose(); subscriber.putCompletion() })
            return disposable
        }
    }

    public static func makeGroupMembersController(context: any AccountContextProtocol, title: String, done: String, selectedPeers: Set<PeerId>, onComplete: @escaping ([PeerId]) -> Void) -> LoomScreenHost? {
        LoomScreens.controller("create.group.members", context: context, native: [
            "source": PeerPickerSource.contacts(settings: [.contacts, .remote]),
            "title": title, "okTitle": done, "isNewGroup": true, "selectedPeerIds": selectedPeers, "onProceed": onComplete
        ]) as? LoomScreenHost
    }

    public static func presentBotInvite(context: any AccountContextProtocol, window: Window, bot: TelegramUser) {
        guard canInviteUsersToBot(bot) else { return }
        let limit = Int32(botInviteRecipientLimit)
        let title = translate(key: "Bot.InvitePicker.Title", [])
        let status = L.bot.invitePickerRecipientLimit(botInviteRecipientLimit, bot.displayTitle)
        let ok = translate(key: "Bot.InvitePicker.Invite", [])
        let selection = present(
            window: window, context: context, title: title, status: status,
            source: .contacts(settings: [.contacts, .remote, .excludeBots], excludePeerIds: [context.peerId, bot.id], isLookSavedMessage: false),
            limit: limit,
            confirmation: { [weak window] recipients in
                guard let window else { return .single(false) }
                return context.engine.messages.inviteUsersToBot(botPeerId: bot.id, userPeerIds: recipients) |> deliverOnMainQueue |> map { true } |> `catch` { [weak window] err in
                    if let window {
                        let text: String = switch err {
                        case .invalidUsers: translate(key: "Bot.InvitePicker.ChooseDifferentPeople", [])
                        case .tooManyUsers: L.bot.invitePickerTooManyUsers(botInviteRecipientLimit)
                        case .notOwner: translate(key: "Bot.InvitePicker.OnlyOwner", [])
                        case .alreadyStarted: translate(key: "Bot.InvitePicker.AlreadyStarted", [])
                        case .privacyRestricted: translate(key: "Bot.InvitePicker.PrivacyRestricted", [])
                        case .rateLimited: translate(key: "Bot.InvitePicker.RateLimited", [])
                        case .failed: translate(key: "Bot.InvitePicker.SendFailed", [])
                        }
                        LoomAppUI.toast(text, for: window)
                    }
                    return .single(false)
                }
            }, okTitle: ok, preventsConcurrent: true
        )
        _ = selection.start(next: { [weak window] _ in
            if let window { LoomAppUI.toast(translate(key: "Bot.InvitePicker.InvitationSent", []), for: window) }
        })
    }

    public static func selectSpecificPeer(context: any AccountContextProtocol, peerType: ReplyMarkupButtonRequestPeerType, messageId: MessageId, buttonId: Int32, maxQuantity: Int32) {
        presentSpecificPeer(context: context, peerType: peerType, botPeerId: messageId.peerId, maxQuantity: maxQuantity, window: context.window, send: { context.engine.peers.sendBotRequestedPeer(messageId: messageId, buttonId: buttonId, requestedPeerIds: $0) }, completion: { _ in })
    }

    public static func selectSpecificPeerForWebView(context: any AccountContextProtocol, peerType: ReplyMarkupButtonRequestPeerType, botPeerId: PeerId, requestId: String, buttonId: Int32, maxQuantity: Int32, window: Window, completion: @escaping (Bool) -> Void) {
        presentSpecificPeer(context: context, peerType: peerType, botPeerId: botPeerId, maxQuantity: maxQuantity, window: window, send: { context.engine.peers.sendBotRequestedPeer(peerId: botPeerId, requestId: requestId, buttonId: buttonId, requestedPeerIds: $0) }, completion: completion)
    }

    private static func presentSpecificPeer(context: any AccountContextProtocol, peerType: ReplyMarkupButtonRequestPeerType, botPeerId: PeerId, maxQuantity: Int32, window: Window, send: @escaping ([PeerId]) -> Signal<Void, SendBotRequestedPeerError>, completion: @escaping (Bool) -> Void) {
        if case let .createBot(cb) = peerType {
            let modal = LoomScreens.present("compose.createbot", context: context, state: [
                "managerId": .string(String(botPeerId.toInt64())), "botUsername": .string(cb.suggestedUsername ?? ""),
                "botName": .string(cb.suggestedName ?? ""), "openAutomatically": false
            ], window: window, onResult: { result in
                guard let id = result.asString.flatMap(Int64.init) else { completion(false); return }
                _ = pendingToast(send([PeerId(id)]), for: window).start(next: { completion(true) }, error: { _ in LoomAppUI.toast(translate(key: "UnknownError", []), for: window); completion(false) })
            })
            if modal == nil { completion(false) }
            return
        }
        let titleKey: String = switch peerType {
        case let .user(u): u.isBot == true ? (maxQuantity > 1 ? "ChoosePeer.Title.Bot.Multiple" : "ChoosePeer.Title.Bot") : (maxQuantity > 1 ? "ChoosePeer.Title.User.Multiple" : "ChoosePeer.Title.User")
        case .group: "ChoosePeer.Title.Group"
        case .channel: "ChoosePeer.Title.Channel"
        case .createBot: ""
        }
        var handled = false
        let invoke: ([PeerId]) -> Void = { ids in
            handled = true
            _ = pendingToast(send(ids), for: window).start(next: { completion(true) }, error: { _ in LoomAppUI.toast(translate(key: "UnknownError", []), for: window); completion(false) })
        }
        let createGroup: () -> Void = {
            handled = true
            var requires: CreateGroupRequires = []
            if case let .group(g) = peerType { if g.hasUsername == true { requires.insert(.username) }; if g.isForum == true { requires.insert(.forum) } }
            LoomModals.closeAll(in: window)
            PeerPickerHooks.shared.createGroupDirectly(context, [botPeerId], requires) { invoke([$0]) }
        }
        let createChannel: () -> Void = {
            handled = true
            var requires: CreateChannelRequires = []
            if case let .channel(c) = peerType, c.hasUsername == true { requires.insert(.username) }
            let onComplete: (PeerId) -> Void = { id in PeerPickerHooks.shared.openChat(context, id); invoke([id]) }
            guard LoomScreens.open("channel.create", context: context, native: ["requires": requires, "onComplete": onComplete], presentation: .push) != nil else { return }
            LoomModals.closeAll(in: window)
        }
        _ = present(window: window, context: context, title: translate(key: titleKey, []), source: .botRequest(peerType: peerType, createGroup: createGroup, createChannel: createChannel, limit: maxQuantity, window: window), limit: maxQuantity).start(next: invoke, completed: { if !handled { completion(false) } })
    }
}
