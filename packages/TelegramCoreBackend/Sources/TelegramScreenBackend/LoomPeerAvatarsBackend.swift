import HiddenChats
import InputDataUI
import LoomApp; import LoomCore; import PlatformServices; import Colors; import FoundationUtils
import LoomUI
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

public final class TelegramPeerAvatars: LoomPeerAvatarSource, LoomLayeredImageSource, LoomPeerLookup {
    private final class Load {
        let peerId: EnginePeer.Id, size: CGSize, scale: CGFloat, forceForum: Bool, font: LoomFont?
        let update: (LoomPixelImage?, Bool) -> Void
        private var disposable: Disposable?, generation: UInt64 = 0, cancelled = false
        private(set) var hasDeliveredImage = false

        init(peerId: EnginePeer.Id, size: CGSize, scale: CGFloat, font: LoomFont?, forceForum: Bool, update: @escaping (LoomPixelImage?, Bool) -> Void) {
            self.peerId = peerId; self.size = size; self.scale = scale; self.font = font; self.forceForum = forceForum; self.update = update
        }
        func deliver(_ image: LoomPixelImage?, animated: Bool) { hasDeliveredImage = image != nil; update(image, animated) }
        @discardableResult func reset() -> UInt64? {
            generation &+= 1; let version = generation; let previous = disposable; disposable = nil; previous?.dispose()
            return !cancelled && generation == version ? version : nil
        }
        func cancel() { cancelled = true; reset() }
        func subscribe(_ version: UInt64, _ start: (@escaping (LoomPixelImage?, Bool) -> Void) -> Disposable?) {
            let sub = start { [weak self] img, anim in guard let self, generation == version else { return }; deliver(img, animated: anim) }
            if generation == version { disposable = sub } else { sub?.dispose() }
        }
        deinit { disposable?.dispose() }
    }

    private final class Batch {
        var ids: [EnginePeer.Id] = []
        var subscription: Disposable?
        deinit { subscription?.dispose() }
    }

    private struct LookKey: Hashable {
        struct Identity: Hashable {
            let look: String, width: Int, height: Int, scale: CGFloat, top: PlatformColor, bottom: PlatformColor, icon: ObjectIdentifier
        }
        let identity: Identity, icon: LoomPixelImage
        init(look: String, size: CGSize, scale: CGFloat, top: PlatformColor, bottom: PlatformColor, icon: LoomPixelImage) {
            identity = Identity(look: look, width: Int(size.width.rounded()), height: Int(size.height.rounded()), scale: scale, top: top, bottom: bottom, icon: ObjectIdentifier(icon))
            self.icon = icon
        }
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.identity == rhs.identity }
        func hash(into hasher: inout Hasher) { hasher.combine(identity) }
    }

    private static let lookPrefix = "peerLook:"
    private static let lookCache: PlatformCache<AnyObject, LoomPixelImage> = {
        let c = PlatformCache<AnyObject, LoomPixelImage>(); c.countLimit = 64; c.totalCostLimit = 2 * 1024 * 1024; return c
    }()

    private let account: Account
    private var avatarAccounts: [EnginePeer.Id: Account] = [:]
    public let fallback: LoomImageSource?
    private let roundsForumAvatars: Bool, rules: PeerAvatarRules
    private let placeholderFont: (CGSize) -> LoomFont
    public var loadsPlaceholdersSynchronously = false
    public var inlineEmoji: ((_ id: String, _ size: CGSize, _ tint: LoomColor) -> LoomInlineMedia?)?
    private let themed = ThemedImages()
    private var peers: [EnginePeer.Id: EngineRawPeer] = [:]
    private var loads: [EnginePeer.Id: [ObjectIdentifier: Load]] = [:]
    private var resolving: [EnginePeer.Id: Batch] = [:]
    private var collecting: Batch?

    public init(account: Account, fallback: LoomImageSource? = nil, roundsForumAvatars: Bool = false, placeholderFont: @escaping (CGSize) -> LoomFont = { _ in .avatar(.text) }) {
        self.account = account; self.fallback = fallback; self.roundsForumAvatars = roundsForumAvatars; self.placeholderFont = placeholderFont
        rules = PeerAvatarRules(roundsForumAvatars: roundsForumAvatars, isSynthetic: { $0.emptyAvatar != nil }, letters: TelegramUtils.peerDisplayLetters)
    }

    public static func install() {
        LoomPeerAvatars.makeProvider = { TelegramPeerAvatars(account: $0, fallback: $1, roundsForumAvatars: $2, placeholderFont: $3) }
        LoomPeerAvatars.savedLookNameProvider = savedLookName
        (LoomTelegramReadHooks.peerDisplayTitle, LoomTelegramReadHooks.peerDisplayLetters) = ({ $0.displayTitle }, TelegramUtils.peerDisplayLetters)
    }

    public func owns(_ name: String) -> Bool { name.hasPrefix(PeerAvatarName.prefix) || name.hasPrefix(Self.lookPrefix) }
    public func ownSize(_ name: String, scale: CGFloat) -> CGSize? { nil }

    public static func savedLookName(_ peerId: EnginePeer.Id, accountPeerId: EnginePeer.Id) -> String {
        if peerId.isAnonymousSavedMessages { return lookPrefix + "anonymous" }
        if peerId == accountPeerId { return lookPrefix + "saved" }
        if peerId == repliesPeerId { return lookPrefix + "replies" }
        return LoomPeerAvatars.name(peerId)
    }

    private static func lookImage(_ named: Substring, size: CGSize, scale: CGFloat) -> LoomPixelImage? {
        let parts = named.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let look = parts[0]
        guard let idx = parts.count > 1 ? Int(parts[1]).flatMap({ (0..<7).contains($0) ? $0 : nil }) : 5 else { return nil }
        let factor = max(1, scale)
        var colors = theme.colors.peerColors(idx)
        let icon: LoomPixelImage
        var box: CGSize
        switch look {
        case "anonymous": icon = theme.icons[.chat_hidden_author]; box = NSMakeSize(size.width - 5, size.height - 5)
        case "saved": icon = theme.icons[.searchSaved]; box = NSMakeSize(size.width - 15, size.height - 15)
        case "replies": icon = theme.icons[.chat_replies_avatar]; box = NSMakeSize(size.width - 17, size.height - 17)
        case "nonContacts": icon = theme.icons[.chat_filter_non_contacts_avatar]; box = NSMakeSize(24, 24)
        case "giveawayStars": icon = themeImage(.iconGiveawayStars).precomposed(); box = NSMakeSize(37, 37); colors = (.clear, .clear)
        case "fragment", "market":
            icon = themeImage(look == "fragment" ? .iconStarTransactionRowFragment : .iconMarket).precomposed()
            box = size; colors = (theme.colors.listBackground, theme.colors.listBackground)
        default: return nil
        }
        box = NSMakeSize(max(8, box.width), max(8, box.height))
        let key = LookKey(look: String(named), size: size, scale: factor, top: colors.top, bottom: colors.bottom, icon: icon)
        return cachedLook(key, size: size, scale: factor, bubble: false, iconBox: box)
    }

    private static func cachedLook(_ key: LookKey, size: CGSize, scale: CGFloat, bubble: Bool, iconBox: CGSize) -> LoomPixelImage? {
        let stored = key as AnyObject
        if let cached = lookCache.object(forKey: stored) { return cached }
        let rendered = emptyAvatarImage(size, type: .icon((key.identity.top, key.identity.bottom), icon: key.icon, iconSize: key.icon.backingSize.aspectFitted(iconBox), cornerRadius: nil), bubble: bubble, scale: scale)
        if let rendered { lookCache.setObject(rendered, forKey: stored, cost: rendered.bytesPerRow * rendered.height) }
        return rendered
    }

    private func avatarEquivalent(_ lhs: EngineRawPeer, _ rhs: EngineRawPeer) -> Bool { rules.looksSame(lhs, rhs) { peers[$0] != nil } }

    public func peer(_ peerId: EnginePeer.Id) -> EngineRawPeer? { peers[peerId] }
    public func updateAccount(_ account: Account, peer: EngineRawPeer) { guard peer.id == account.peerId else { return }; avatarAccounts[peer.id] = account; update([peer]) }
    public func update(_ peers: [EngineRawPeer]) { update(peers, removed: []) }

    private func update(_ peers: [EngineRawPeer], removed: Set<EnginePeer.Id>) {
        if removed.isEmpty, peers.count == 1, let p = peers.first, self.peers[p.id] === p { return }
        var originals: [EnginePeer.Id: EngineRawPeer?] = [:]
        for id in removed { if let old = self.peers.removeValue(forKey: id) { originals[id] = old } }
        var linked: Set<EnginePeer.Id>?
        for peer in peers {
            let id = peer.id, prev = self.peers.updateValue(peer, forKey: id)
            if prev === peer { continue }
            guard !loads.isEmpty else { continue }
            if !loads.keys.contains(id) {
                guard !roundsForumAvatars, id.namespace == Namespaces.Peer.CloudChannel else { continue }
                if linked == nil { linked = linkedMainIds(before: originals) }
                guard linked?.contains(id) == true else { continue }
            }
            let original = originals[id] ?? prev
            if let original, avatarEquivalent(original, peer) {
                if !originals.isEmpty { originals.removeValue(forKey: id) }
            } else {
                originals.updateValue(original, forKey: id)
            }
        }
        guard !originals.isEmpty else { return }
        for (id, orig) in originals where id.namespace == Namespaces.Peer.CloudChannel && resolving[id] != nil {
            if let ch = orig as? TelegramChannel, ch.isMonoForum, let main = ch.linkedMonoforumId { releaseResolvedPeer(main) }
        }
        for (id, live) in loads {
            if originals[id] == nil {
                guard !roundsForumAvatars, id.namespace == Namespaces.Peer.CloudChannel,
                      let ch = self.peers[id] as? TelegramChannel, ch.isMonoForum,
                      let main = ch.linkedMonoforumId, originals[main] != nil else { continue }
            }
            for load in live.values { start(load) }
        }
    }

    private func linkedMainIds(before originals: [EnginePeer.Id: EngineRawPeer?]) -> Set<EnginePeer.Id> {
        var out: Set<EnginePeer.Id> = []
        for id in loads.keys where id.namespace == Namespaces.Peer.CloudChannel {
            if let ch = (originals[id] ?? peers[id]) as? TelegramChannel, ch.isMonoForum, let main = ch.linkedMonoforumId { out.insert(main) }
        }
        return out
    }

    public func replacePeers(_ peers: [EngineRawPeer]) {
        resolving = [:]; collecting = nil
        let previous = self.peers
        self.peers = Dictionary(peers.lazy.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        for (peerId, live) in loads {
            guard let peer = self.peers[peerId] else { for load in live.values { load.reset() }; continue }
            if let old = previous[peerId], avatarEquivalent(old, peer) {
                guard !roundsForumAvatars, peer.isMonoForum, let main = (peer as? TelegramChannel)?.linkedMonoforumId else { continue }
                if previous[main] == nil && self.peers[main] == nil { continue }
                if let lhs = previous[main], let rhs = self.peers[main], avatarEquivalent(lhs, rhs) { continue }
            }
            for load in live.values { start(load) }
        }
    }

    public func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? { inlineEmoji?(id, size, tint) ?? fallback?.inlineMedia(id, size: size, tint: tint) }

    public func loadOwn(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(Self.lookPrefix) {
            let look = name.dropFirst(Self.lookPrefix.count)
            return themed.keep { if let image = Self.lookImage(look, size: size, scale: scale) { update(image, false) } }
        }
        guard let parsed = PeerAvatarName(name) else { return nil }
        let load = Load(peerId: parsed.peerId, size: size, scale: scale, font: parsed.letters.map { .avatar($0) }, forceForum: parsed.forceForum, update: update)
        let id = ObjectIdentifier(load)
        loads[load.peerId, default: [:]][id] = load
        let drawing = themed.keep { [weak self] in self?.start(load) }
        return LoomImageRequest { [weak self, weak load] in
            drawing.cancel()
            guard let load else { return }
            load.cancel()
            guard let self else { return }
            self.loads[load.peerId]?[id] = nil
            if self.loads[load.peerId]?.isEmpty == true {
                self.loads[load.peerId] = nil
                self.releaseResolvedPeer(load.peerId)
            }
        }
    }

    private func releaseResolvedPeer(_ id: EnginePeer.Id) {
        guard resolving[id] != nil, loads[id] == nil else { return }
        if id.namespace == Namespaces.Peer.CloudChannel, !roundsForumAvatars, linkedMainIds(before: [:]).contains(id) { return }
        resolving[id] = nil
        if let ch = peers.removeValue(forKey: id) as? TelegramChannel, ch.isMonoForum, let main = ch.linkedMonoforumId { releaseResolvedPeer(main) }
    }

    private func resolvePeer(_ peerId: EnginePeer.Id) {
        guard resolving[peerId] == nil else { return }
        let batch = collecting ?? Batch()
        if collecting == nil {
            collecting = batch
            DispatchQueue.main.async { [weak self, weak batch] in if let batch { self?.startResolving(batch) } }
        }
        batch.ids.append(peerId)
        resolving[peerId] = batch
    }

    private func resolve(_ ids: [EnginePeer.Id]) -> Signal<[EngineRawPeer], NoError> {
        let peers = TelegramEngine(account: account).data.subscribe(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }))
        return combineLatest(peers, HiddenChatsContext.context(for: account).visibility) |> map { [own = account.peerId] peers, visibility in
            ids.compactMap { $0 == own || visibility.allowsActivity(from: $0) ? peers[$0]??._asPeer() : nil }
        }
    }

    private func startResolving(_ batch: Batch) {
        if collecting === batch { collecting = nil }
        var seen: Set<EnginePeer.Id> = []
        let ids = batch.ids.filter { resolving[$0] === batch && seen.insert($0).inserted }
        guard !ids.isEmpty else { return }
        batch.subscription = (resolve(ids) |> deliverOnMainQueue).start(next: { [weak self, weak batch] found in
            guard let self, let batch else { return }
            let foundPeers = found.filter { self.resolving[$0.id] === batch }
            let removed = found.count == ids.count ? Set<EnginePeer.Id>() : Set(ids.filter { self.resolving[$0] === batch }).subtracting(foundPeers.map(\.id))
            if !self.roundsForumAvatars {
                for peer in foundPeers where peer.isMonoForum {
                    if let main = (peer as? TelegramChannel)?.linkedMonoforumId, self.peers[main] == nil { self.resolvePeer(main) }
                }
            }
            self.update(foundPeers, removed: removed)
        })
    }

    private func start(_ load: Load) {
        guard let version = load.reset() else { return }
        guard let peer = peers[load.peerId] else { load.deliver(nil, animated: false); resolvePeer(load.peerId); return }
        let acc = avatarAccounts[peer.id] ?? account
        let main = !roundsForumAvatars && peer.isMonoForum ? (peer as? TelegramChannel)?.linkedMonoforumId.flatMap { peers[$0] } : nil
        let font = load.font ?? placeholderFont(load.size)
        if let cached = Self.cachedImage(peer, main: main, size: load.size, scale: load.scale, font: font, roundsForumAvatars: roundsForumAvatars, forceForum: load.forceForum) {
            load.deliver(cached, animated: false); return
        }
        let sig = Self.avatarSignal(peer, main: main, account: acc, size: load.size, scale: load.scale, font: font, syncPlaceholder: loadsPlaceholdersSynchronously, roundsForumAvatars: roundsForumAvatars, forceForum: load.forceForum, genCap: !load.hasDeliveredImage)
        load.subscribe(version) { update in sig.start(next: { image, animated in LoomImagePipeline.deliverOnMain { update(image, animated) } }) }
    }

    private static func deletedImage(_ peer: EngineRawPeer, size: CGSize, scale: CGFloat) -> LoomPixelImage? {
        let factor = max(1, scale), idx = Int(peer.id.id._internalGetInt64Value() % 7)
        let colors = theme.colors.peerColors(idx), icon = theme.icons[.deletedAccount]
        let key = LookKey(look: "deleted:\(idx):\(peer.isMonoForum ? 1 : 0)", size: size, scale: factor, top: colors.top, bottom: colors.bottom, icon: icon)
        return cachedLook(key, size: size, scale: factor, bubble: peer.isMonoForum, iconBox: NSMakeSize(max(8, min(50, size.width - 20)), max(8, min(50, size.height - 20))))
    }

    private static func cachedImage(_ peer: EngineRawPeer, main: EngineRawPeer?, size: CGSize, scale: CGFloat, font: LoomFont, roundsForumAvatars: Bool, forceForum: Bool) -> LoomPixelImage? {
        if peer.emptyAvatar != nil { return nil }
        if let u = peer as? TelegramUser, u.firstName == nil && u.lastName == nil { return deletedImage(peer, size: size, scale: scale) }
        let isForum = !roundsForumAvatars && (peer.isForumOrMonoForum || peer is TelegramCommunity)
        let look = main ?? peer
        return cachedPeerAvatarImage(peer: peer, representation: look.smallProfileImage, displayLetters: peerDisplayLetters(look), displayDimensions: size, scale: scale, font: font, disableForum: !isForum && !forceForum, forceForum: forceForum)
    }

    private static func avatarSignal(_ peer: EngineRawPeer, main: EngineRawPeer?, account: Account, size: CGSize, scale: CGFloat, font: LoomFont, syncPlaceholder: Bool, roundsForumAvatars: Bool, forceForum: Bool, genCap: Bool) -> Signal<(LoomPixelImage?, Bool), NoError> {
        if let empty = peer.emptyAvatar { return .single((emptyAvatarImage(size, type: empty, bubble: false, scale: scale), false)) }
        if let u = peer as? TelegramUser, u.firstName == nil && u.lastName == nil { return .single((deletedImage(peer, size: size, scale: scale), false)) }
        let isForum = !roundsForumAvatars && (peer.isForumOrMonoForum || peer is TelegramCommunity)
        let look = main ?? peer, rep = look.smallProfileImage
        let photo: PeerPhoto = .peer(peer, rep, EnginePeer(look).namePeerColor, peerDisplayLetters(look), nil, nil)
        return peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: font, genCap: genCap, synchronousLoad: syncPlaceholder && rep == nil, disableForum: !isForum && !forceForum, forceForum: forceForum)
    }
}
