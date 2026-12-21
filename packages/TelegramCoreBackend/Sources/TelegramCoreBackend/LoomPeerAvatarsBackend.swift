import Cocoa
import InputDataUI
import Localization
import LoomAppKit; import Colors; import ColorEquality; import FoundationUtils
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils

public final class TelegramPeerAvatars: LoomPeerAvatarSource, LoomPeerLookup {
    private final class Load {
        let peerId: PeerId, size: CGSize, scale: CGFloat, forceForum: Bool, font: NSFont?
        let update: (CGImage?, Bool) -> Void
        private var disposable: Disposable?, generation: UInt64 = 0, cancelled = false
        private(set) var hasDeliveredImage = false

        init(peerId: PeerId, size: CGSize, scale: CGFloat, font: NSFont?, forceForum: Bool, update: @escaping (CGImage?, Bool) -> Void) {
            self.peerId = peerId; self.size = size; self.scale = scale; self.font = font; self.forceForum = forceForum; self.update = update
        }
        func deliver(_ image: CGImage?, animated: Bool) { hasDeliveredImage = image != nil; update(image, animated) }
        @discardableResult func reset() -> UInt64? {
            generation &+= 1; let version = generation; let previous = disposable; disposable = nil; previous?.dispose()
            return !cancelled && generation == version ? version : nil
        }
        func cancel() { cancelled = true; reset() }
        func subscribe(_ version: UInt64, _ start: (@escaping (CGImage?, Bool) -> Void) -> Disposable?) {
            let sub = start { [weak self] img, anim in guard let self, generation == version else { return }; deliver(img, animated: anim) }
            if generation == version { disposable = sub } else { sub?.dispose() }
        }
        deinit { disposable?.dispose() }
    }

    private final class Batch {
        var ids: [PeerId] = []
        var subscription: Disposable?
        deinit { subscription?.dispose() }
    }

    private final class LookKey: NSObject {
        struct Identity: Hashable {
            let look: String, width: Int, height: Int, scale: CGFloat, top: NSColor, bottom: NSColor, icon: ObjectIdentifier
        }
        let identity: Identity, icon: CGImage
        init(look: String, size: CGSize, scale: CGFloat, top: NSColor, bottom: NSColor, icon: CGImage) {
            identity = Identity(look: look, width: Int(size.width.rounded()), height: Int(size.height.rounded()), scale: scale, top: top, bottom: bottom, icon: ObjectIdentifier(icon))
            self.icon = icon
        }
        override func isEqual(_ object: Any?) -> Bool { identity == (object as? LookKey)?.identity }
        override var hash: Int { identity.hashValue }
    }

    private static let prefix = "peer:", lookPrefix = "peerLook:"
    private static let lookCache: NSCache<LookKey, CGImage> = {
        let c = NSCache<LookKey, CGImage>(); c.countLimit = 64; c.totalCostLimit = 2 * 1024 * 1024; return c
    }()

    public static var resolver: ((Account, [PeerId]) -> Signal<[Peer], NoError>)?

    private let account: Account
    private var avatarAccounts: [PeerId: Account] = [:]
    private let fallback: LoomImageSource?
    private let roundsForumAvatars: Bool
    private let placeholderFont: (CGSize) -> NSFont
    public var loadsPlaceholdersSynchronously = false
    public var inlineEmoji: ((_ id: String, _ size: CGSize, _ tint: CGColor) -> LoomInlineMedia?)?
    private var peers: [PeerId: Peer] = [:]
    private var loads: [PeerId: [ObjectIdentifier: Load]] = [:]
    private let resolve: (([PeerId]) -> Signal<[Peer], NoError>)?
    private var resolving: [PeerId: Batch] = [:]
    private var collecting: Batch?

    public init(account: Account, fallback: LoomImageSource? = nil, roundsForumAvatars: Bool = false, placeholderFont: @escaping (CGSize) -> NSFont = { _ in .avatar(.text) }) {
        self.account = account; self.fallback = fallback; self.roundsForumAvatars = roundsForumAvatars; self.placeholderFont = placeholderFont
        self.resolve = Self.resolver.map { r in { r(account, $0) } }
    }

    public static func install() {
        LoomPeerAvatars.makeProvider = { TelegramPeerAvatars(account: $0, fallback: $1, roundsForumAvatars: $2, placeholderFont: $3) }
        LoomPeerAvatars.savedLookNameProvider = savedLookName
        LoomPeerAvatars.inlineAvatarProvider = { TelegramInlinePeerAvatar(account: $0, peer: $1, side: $2) }
        ChatActivityPresentation.resolver = resolveChatActivity
    }

    private static func owns(_ name: String) -> Bool { name.hasPrefix(prefix) || name.hasPrefix(lookPrefix) }

    public static func savedLookName(_ peerId: PeerId, accountPeerId: PeerId) -> String {
        let colors = theme.colors.peerColors(5)
        let tag = ":\(colors.top.argb)-\(colors.bottom.argb)-\(theme.colors.isDark ? 1 : 0)"
        if peerId.isAnonymousSavedMessages { return lookPrefix + "anonymous" + tag }
        if peerId == accountPeerId { return lookPrefix + "saved" + tag }
        if peerId == repliesPeerId { return lookPrefix + "replies" + tag }
        return LoomPeerAvatars.name(peerId)
    }

    private static func lookImage(_ raw: Substring, size: CGSize, scale: CGFloat) -> CGImage? {
        let named = raw.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first ?? raw
        let parts = named.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let look = parts[0]
        guard let idx = parts.count > 1 ? Int(parts[1]).flatMap({ (0..<7).contains($0) ? $0 : nil }) : 5 else { return nil }
        let factor = max(1, scale)
        var colors = theme.colors.peerColors(idx)
        let icon: CGImage
        var box: CGSize
        switch look {
        case "anonymous": icon = theme.icons[.chat_hidden_author]; box = NSMakeSize(size.width - 5, size.height - 5)
        case "saved": icon = theme.icons[.searchSaved]; box = NSMakeSize(size.width - 15, size.height - 15)
        case "replies": icon = theme.icons[.chat_replies_avatar]; box = NSMakeSize(size.width - 17, size.height - 17)
        case "nonContacts": icon = theme.icons[.chat_filter_non_contacts_avatar]; box = NSMakeSize(24, 24)
        case "giveawayStars": icon = TelegramThemeHooks.shared.image(.iconGiveawayStars).precomposed(); box = NSMakeSize(37, 37); colors = (.clear, .clear)
        case "fragment", "market":
            icon = TelegramThemeHooks.shared.image(look == "fragment" ? .iconStarTransactionRowFragment : .iconMarket).precomposed()
            box = size; colors = (theme.colors.listBackground, theme.colors.listBackground)
        default: return nil
        }
        box = NSMakeSize(max(8, box.width), max(8, box.height))
        let key = LookKey(look: String(named), size: size, scale: factor, top: colors.top, bottom: colors.bottom, icon: icon)
        return cachedLook(key, size: size, scale: factor, bubble: false, iconBox: box)
    }

    private static func cachedLook(_ key: LookKey, size: CGSize, scale: CGFloat, bubble: Bool, iconBox: CGSize) -> CGImage? {
        if let cached = lookCache.object(forKey: key) { return cached }
        let rendered = renderEmptyPhoto(size, type: .icon(colors: (key.identity.top, key.identity.bottom), icon: key.icon, iconSize: key.icon.backingSize.aspectFitted(iconBox), cornerRadius: nil), bubble: bubble, scale: scale)
        if let rendered { lookCache.setObject(rendered, forKey: key, cost: rendered.bytesPerRow * rendered.height) }
        return rendered
    }

    private func avatarEquivalent(_ lhs: Peer, _ rhs: Peer) -> Bool {
        if lhs === rhs { return true }
        let lu = lhs as? TelegramUser, ru = rhs as? TelegramUser
        let ld = lu.map { $0.firstName == nil && $0.lastName == nil } ?? false
        let rd = ru.map { $0.firstName == nil && $0.lastName == nil } ?? false
        if ld || rd { return ld && rd }
        if lu == nil || ru == nil {
            if lhs.emptyAvatar != nil || rhs.emptyAvatar != nil { return lhs.isEqual(rhs) }
            guard lhs.isMonoForum == rhs.isMonoForum, (lhs is TelegramCommunity) == (rhs is TelegramCommunity) else { return false }
            let linked = (lhs as? TelegramChannel)?.linkedMonoforumId
            if linked != (rhs as? TelegramChannel)?.linkedMonoforumId { return false }
            if let linked, !roundsForumAvatars, lhs.isMonoForum, linked != lhs.id, peers[linked] != nil { return true }
        }
        if !roundsForumAvatars && lhs.isForumOrMonoForum != rhs.isForumOrMonoForum { return false }
        if let photo = lhs.smallProfileImage { return photo == rhs.smallProfileImage }
        guard rhs.smallProfileImage == nil, lhs.namePeerColor == rhs.namePeerColor else { return false }
        if let lu, let ru, lu.firstName == ru.firstName, lu.lastName == ru.lastName { return true }
        if let lc = lhs as? TelegramChannel, let rc = rhs as? TelegramChannel, lc.title == rc.title { return true }
        if let lg = lhs as? TelegramGroup, let rg = rhs as? TelegramGroup, lg.title == rg.title { return true }
        return peerDisplayLetters(lhs) == peerDisplayLetters(rhs)
    }

    public func peer(_ peerId: PeerId) -> Peer? { peers[peerId] }
    public func updateAccount(_ account: Account, peer: Peer) { guard peer.id == account.peerId else { return }; avatarAccounts[peer.id] = account; update([peer]) }
    public func update(_ peers: [Peer]) { update(peers, removed: []) }

    private func update(_ peers: [Peer], removed: Set<PeerId>) {
        if removed.isEmpty, peers.count == 1, let p = peers.first, self.peers[p.id] === p { return }
        var originals: [PeerId: Peer?] = [:]
        for id in removed { if let old = self.peers.removeValue(forKey: id) { originals[id] = old } }
        var linked: Set<PeerId>?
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

    private func linkedMainIds(before originals: [PeerId: Peer?]) -> Set<PeerId> {
        var out: Set<PeerId> = []
        for id in loads.keys where id.namespace == Namespaces.Peer.CloudChannel {
            if let ch = (originals[id] ?? peers[id]) as? TelegramChannel, ch.isMonoForum, let main = ch.linkedMonoforumId { out.insert(main) }
        }
        return out
    }

    public func replacePeers(_ peers: [Peer]) {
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

    public func handles(_ name: String) -> Bool { Self.owns(name) || fallback?.handles(name) == true }
    public func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? { inlineEmoji?(id, size, tint) ?? fallback?.inlineMedia(id, size: size, tint: tint) }
    public func appliesTransforms(_ name: String) -> Bool { !Self.owns(name) && fallback?.appliesTransforms(name) == true }
    public func drawsRowThumbInWindowSpace(_ name: String) -> Bool { !Self.owns(name) && fallback?.drawsRowThumbInWindowSpace(name) == true }
    public func imageSize(_ name: String, scale: CGFloat) -> CGSize? { Self.owns(name) ? nil : fallback?.imageSize(name, scale: scale) }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard !Self.owns(name), let fb = fallback else { return loadImage(name, size: size, scale: scale, update: update) }
        return fb.appliesTransforms(name) ? fb.loadImage(name, size: size, scale: scale, options: options, update: update) : fb.loadImage(name, size: size, scale: scale, update: update)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(Self.lookPrefix) {
            guard let img = Self.lookImage(name.dropFirst(Self.lookPrefix.count), size: size, scale: scale) else { return nil }
            update(img, false); return nil
        }
        guard name.hasPrefix(Self.prefix) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        guard let parsed = Self.parseAvatar(name) else { return nil }
        let load = Load(peerId: parsed.peerId, size: size, scale: scale, font: parsed.letters.map { .avatar($0) }, forceForum: parsed.forceForum, update: update)
        let id = ObjectIdentifier(load)
        loads[load.peerId, default: [:]][id] = load
        start(load)
        return LoomImageRequest { [weak self, weak load] in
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

    private static func parseAvatar(_ name: String) -> (peerId: PeerId, letters: CGFloat?, forceForum: Bool)? {
        guard name.hasPrefix(prefix) else { return nil }
        let forceForum = name.hasSuffix(":forum")
        let parts = name.dropFirst(prefix.count).dropLast(forceForum ? 6 : 0).split(separator: ":", omittingEmptySubsequences: false)
        guard let value = Int64(parts[0]) else { return nil }
        guard parts.count > 1 else { return (PeerId(value), nil, forceForum) }
        guard parts.count == 3, parts[1] == "letters", let pts = Double(parts[2]), pts >= 1, pts <= 200 else { return nil }
        return (PeerId(value), CGFloat(pts), forceForum)
    }

    private func releaseResolvedPeer(_ id: PeerId) {
        guard resolving[id] != nil, loads[id] == nil else { return }
        if id.namespace == Namespaces.Peer.CloudChannel, !roundsForumAvatars, linkedMainIds(before: [:]).contains(id) { return }
        resolving[id] = nil
        if let ch = peers.removeValue(forKey: id) as? TelegramChannel, ch.isMonoForum, let main = ch.linkedMonoforumId { releaseResolvedPeer(main) }
    }

    private func resolvePeer(_ peerId: PeerId) {
        guard resolve != nil, resolving[peerId] == nil else { return }
        let batch = collecting ?? Batch()
        if collecting == nil {
            collecting = batch
            DispatchQueue.main.async { [weak self, weak batch] in if let batch { self?.startResolving(batch) } }
        }
        batch.ids.append(peerId)
        resolving[peerId] = batch
    }

    private func startResolving(_ batch: Batch) {
        if collecting === batch { collecting = nil }
        guard let resolve else { return }
        var seen: Set<PeerId> = []
        let ids = batch.ids.filter { resolving[$0] === batch && seen.insert($0).inserted }
        guard !ids.isEmpty else { return }
        batch.subscription = (resolve(ids) |> deliverOnMainQueue).start(next: { [weak self, weak batch] found in
            guard let self, let batch else { return }
            let foundPeers = found.filter { self.resolving[$0.id] === batch }
            let removed = found.count == ids.count ? Set<PeerId>() : Set(ids.filter { self.resolving[$0] === batch }).subtracting(foundPeers.map(\.id))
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
        let sig = Self.avatarSignal(peer, main: main, account: acc, size: load.size, scale: load.scale, font: font, syncPlaceholder: loadsPlaceholdersSynchronously, roundsForumAvatars: roundsForumAvatars, forceForum: load.forceForum, genCap: !load.hasDeliveredImage) |> deliverOnImageDisplayQueue
        load.subscribe(version) { update in sig.start(next: { update($0, $1) }) }
    }

    private static func deletedImage(_ peer: Peer, size: CGSize, scale: CGFloat) -> CGImage? {
        let factor = max(1, scale), idx = Int(peer.id.id._internalGetInt64Value() % 7)
        let colors = theme.colors.peerColors(idx), icon = theme.icons[.deletedAccount]
        let key = LookKey(look: "deleted:\(idx):\(peer.isMonoForum ? 1 : 0)", size: size, scale: factor, top: colors.top, bottom: colors.bottom, icon: icon)
        return cachedLook(key, size: size, scale: factor, bubble: peer.isMonoForum, iconBox: NSMakeSize(max(8, min(50, size.width - 20)), max(8, min(50, size.height - 20))))
    }

    private static func cachedImage(_ peer: Peer, main: Peer?, size: CGSize, scale: CGFloat, font: NSFont, roundsForumAvatars: Bool, forceForum: Bool) -> CGImage? {
        if peer.emptyAvatar != nil { return nil }
        if let u = peer as? TelegramUser, u.firstName == nil && u.lastName == nil { return deletedImage(peer, size: size, scale: scale) }
        let isForum = !roundsForumAvatars && (peer.isForumOrMonoForum || peer is TelegramCommunity)
        let look = main ?? peer
        return cachedPeerAvatarImage(peer: peer, representation: look.smallProfileImage, displayLetters: peerDisplayLetters(look), displayDimensions: size, scale: scale, font: font, disableForum: !isForum && !forceForum, forceForum: forceForum)
    }

    private static func avatarSignal(_ peer: Peer, main: Peer?, account: Account, size: CGSize, scale: CGFloat, font: NSFont, syncPlaceholder: Bool, roundsForumAvatars: Bool, forceForum: Bool, genCap: Bool) -> Signal<(CGImage?, Bool), NoError> {
        if let empty = peer.emptyAvatar { return .single((renderEmptyPhoto(size, type: empty, bubble: false, scale: scale), false)) }
        if let u = peer as? TelegramUser, u.firstName == nil && u.lastName == nil { return .single((deletedImage(peer, size: size, scale: scale), false)) }
        let isForum = !roundsForumAvatars && (peer.isForumOrMonoForum || peer is TelegramCommunity)
        let look = main ?? peer, rep = look.smallProfileImage
        let photo: PeerPhoto = .peer(peer, rep, look.namePeerColor, peerDisplayLetters(look), nil, nil)
        return peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: font, genCap: genCap, synchronousLoad: syncPlaceholder && rep == nil, disableForum: !isForum && !forceForum, forceForum: forceForum)
    }
}

public final class TelegramInlinePeerAvatar: LoomInlineMedia {
    private final class Placement: NSObject, CALayerDelegate {
        let avatar = CALayer(), side: CGFloat
        init(side: CGFloat) { self.side = side }
        func layoutSublayers(of layer: CALayer) {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            avatar.frame = CGRect(x: 0, y: layer.contentsAreFlipped() ? 3 : layer.bounds.height - 3 - side, width: side, height: side)
            CATransaction.commit()
        }
    }
    private let holder = CALayer(), placement: Placement, disposable: Disposable
    public var layer: CALayer { holder }
    public init(account: Account, peer: Peer, side: CGFloat) {
        placement = Placement(side: side); holder.delegate = placement; holder.addSublayer(placement.avatar)
        placement.avatar.contentsGravity = .resize
        let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil)
        let avatar = placement.avatar
        disposable = (peerAvatarImage(account: account, photo: photo, displayDimensions: NSMakeSize(side, side), scale: System.backingScale, font: .avatar(side / 3 + 3), genCap: true, synchronousLoad: false) |> deliverOnMainQueue).start(next: { img, _ in avatar.contents = img })
        holder.setNeedsLayout()
    }
    deinit { disposable.dispose() }
    public func setPlayable(_ playable: Bool) {}
}

private func singleChatActivity(_ activity: PeerInputActivity, name: String?) -> (ChatActivityAnimation, String) {
    switch activity {
    case .recordingVoice: return (.recording, name.map(L.peer.activityChatRecordingAudio) ?? L.peer.activityUserRecordingAudio)
    case .uploadingFile: return (.uploading, name.map(L.peer.activityChatSendingFile) ?? L.peer.activityUserSendingFile)
    case .uploadingVideo: return (.uploading, name.map(L.peer.activityChatSendingVideo) ?? L.peer.activityUserSendingVideo)
    case .uploadingPhoto: return (.uploading, name.map(L.peer.activityChatSendingPhoto) ?? L.peer.activityUserSendingPhoto)
    case .choosingSticker: return (.choosingSticker, name.map(L.peer.activityChatChoosingSticker) ?? L.peer.activityUserChoosingSticker)
    case let .seeingEmojiInteraction(e): return (.choosingSticker, name.map { L.peer.activityChatEnjoyingAnimations($0, e) } ?? L.peer.activityUserEnjoyingAnimations(e))
    case .recordingInstantVideo: return (.recording, name.map(L.peer.activityChatRecordingVideo) ?? L.peer.activityUserRecordingVideo)
    case .playingGame: return (.text, name.map(L.peer.activityChatPlayingGame) ?? L.peer.activityUserPlayingGame)
    default: return (.text, name.map(L.peer.activityChatTypingText) ?? L.peer.activityUserTypingText)
    }
}

public func resolveChatActivity(_ activities: (PeerId, [(Peer, PeerInputActivity)]), includesCompactTitle: Bool) -> ChatActivityPresentation? {
    guard !activities.1.isEmpty else { return nil }
    let firstActivity = activities.1[0].1
    if activities.1.count == 1 {
        let isDirect = activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat
        let (anim, text) = singleChatActivity(firstActivity, name: isDirect ? nil : activities.1[0].0.compactDisplayTitle)
        return ChatActivityPresentation(animation: anim, text: text, compactTitle: nil, fallbackText: singleChatActivity(firstActivity, name: nil).1)
    }
    var anim: ChatActivityAnimation = .text, fallback: PeerInputActivity = firstActivity
    let same: Bool = { if case .typingText = firstActivity { return false }; return activities.1.dropFirst().allSatisfy { $0.1 == firstActivity } }()
    let format: ((String, Int) -> String)?
    if same {
        switch firstActivity {
        case .recordingVoice: anim = .recording; format = L.peer.activityChatMultiRecordingAudio1
        case .uploadingFile: anim = .uploading; format = L.peer.activityChatMultiSendingFile1
        case .uploadingPhoto: anim = .uploading; format = L.peer.activityChatMultiSendingPhoto1
        case .uploadingVideo: anim = .uploading; format = L.peer.activityChatMultiSendingVideo1
        case .recordingInstantVideo: anim = .recording; format = L.peer.activityChatMultiRecordingVideo1
        case .choosingSticker: anim = .choosingSticker; format = L.peer.activityChatMultiChoosingSticker1
        case .playingGame: format = L.peer.activityChatMultiPlayingGame1
        default: fallback = .typingText; format = L.peer.activityChatMultiTypingText1
        }
    } else {
        fallback = .typingText; format = activities.1.count > 2 ? L.peer.activityChatMultiTypingText1 : nil
    }
    let first = activities.1[0].0, others = activities.1.count - 1
    let text = format?(first.displayTitle, others) ?? activities.1.map { $0.0.compactDisplayTitle }.joined(separator: ", ")
    let compact = (includesCompactTitle && first.compactDisplayTitle != first.displayTitle) ? format?(first.compactDisplayTitle, others) : nil
    return ChatActivityPresentation(animation: anim, text: text, compactTitle: compact, fallbackText: singleChatActivity(fallback, name: nil).1)
}
