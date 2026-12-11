import Cocoa
import ChatPermissions
import FoundationUtils
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import Localization
import InAppSettings
import TelegramThemeShare
import TelegramUtilsShare
import LoomCore
import LoomUI
import LoomTelegram

private struct SEHiddenChatsSettings: Codable {
    let p: [Int64]?
}

private struct SEHiddenChatsAccountEntry: Codable {
    let u: Int64
    let s: SEHiddenChatsSettings
}

private struct SEHiddenChatsSharedData: Codable {
    let e: [SEHiddenChatsAccountEntry]?
}

private let seHiddenChatsKey = applicationSpecificPreferencesKey(1101)
private let seHiddenPeerIds = Atomic<Set<PeerId>>(value: Set())

private func seHiddenChats(context: AccountContext) -> Signal<Set<PeerId>, NoError> {
    let userId = context.account.peerId.toInt64()
    let legacy = context.account.postbox.preferencesView(keys: [seHiddenChatsKey]) |> map { view -> Set<PeerId> in
        let ids = view.values[seHiddenChatsKey]?.get(SEHiddenChatsSettings.self)?.p ?? []
        return Set(ids.map { PeerId($0) })
    }
    let shared = context.sharedContext.accountManager.sharedData(keys: [seHiddenChatsKey]) |> map { view -> Set<PeerId> in
        let entries = view.entries[seHiddenChatsKey]?.get(SEHiddenChatsSharedData.self)?.e ?? []
        let ids = entries.first(where: { $0.u == userId })?.s.p ?? []
        return Set(ids.map { PeerId($0) })
    }
    return combineLatest(legacy, shared) |> map { $0.union($1) } |> take(1) |> map { value in
        _ = seHiddenPeerIds.swap(value)
        return value
    }
}

private func seIsPeerVisible(_ peer: Peer, hidden: Set<PeerId>) -> Bool {
    guard !hidden.isEmpty else {
        return true
    }
    return !hidden.contains(peer.id) && !(peer.associatedPeerId.map { hidden.contains($0) } ?? false)
}

private let seTopicColors: [([UInt32], [UInt32])] = [
    ([0x6FB9F0, 0x0261E4], [0x026CB5, 0x064BB7]),
    ([0x6FB9F0, 0x0261E4], [0x026CB5, 0x064BB7]),
    ([0xFFD67E, 0xFC8601], [0xDA9400, 0xFA5F00]),
    ([0xCB86DB, 0x9338AF], [0x812E98, 0x6F2B87]),
    ([0x8EEE98, 0x02B504], [0x02A01B, 0x009716]),
    ([0xFF93B2, 0xE23264], [0xFC447A, 0xC80C46]),
    ([0xFB6F5F, 0xD72615], [0xDC1908, 0xB61506]),
]

private func seTopicColor(_ iconColor: Int32) -> ([NSColor], [NSColor]) {
    let raw = UInt32(bitPattern: iconColor)
    let matched = seTopicColors.first(where: { $0.0.contains(raw) }) ?? seTopicColors[0]
    return (matched.0.map { NSColor($0) }, matched.1.map { NSColor($0) })
}

private func seGenerateTopicIcon(size: NSSize, backgroundColors: [NSColor], strokeColors: [NSColor], title: String, scale: CGFloat) -> CGImage? {
    let letter = title.isEmpty ? "A" : String(title.prefix(1)).uppercased()
    let side = max(1, min(size.width, size.height))
    let realSize = NSMakeSize(side, side)
    let context = DrawingContext(size: realSize, scale: scale, clear: true)
    context.withFlippedContext(isHighQuality: true, horizontal: false, vertical: true, { ctx in
        ctx.clear(CGRect(origin: .zero, size: realSize))
        ctx.saveGState()

        let baseSize = CGSize(width: 32.0, height: 32.0)
        let ratio = realSize.width / baseSize.width
        ctx.scaleBy(x: ratio, y: ratio)
        ctx.translateBy(x: baseSize.width / 2.0, y: baseSize.height / 2.0)
        ctx.translateBy(x: -15.0, y: -15.0)

        let _ = try? drawSvgPath(ctx, path: "M24.1835,4.71703 C21.7304,2.42169 18.2984,0.995605 14.5,0.995605 C7.04416,0.995605 1.0,6.49029 1.0,13.2683 C1.0,17.1341 2.80572,20.3028 5.87839,22.5523 C6.27132,22.84 6.63324,24.4385 5.75738,25.7811 C5.39922,26.3301 5.00492,26.7573 4.70138,27.0861 C4.26262,27.5614 4.01347,27.8313 4.33716,27.967 C4.67478,28.1086 6.66968,28.1787 8.10952,27.3712 C9.23649,26.7392 9.91903,26.1087 10.3787,25.6842 C10.7588,25.3331 10.9864,25.1228 11.187,25.1688 C11.9059,25.3337 12.6478,25.4461 13.4075,25.5015 C13.4178,25.5022 13.4282,25.503 13.4386,25.5037 C13.7888,25.5284 14.1428,25.5411 14.5,25.5411 C21.9558,25.5411 28.0,20.0464 28.0,13.2683 C28.0,9.94336 26.5455,6.92722 24.1835,4.71703 ")
        ctx.closePath()
        ctx.clip()

        let bgArray = backgroundColors.map { $0.cgColor } as NSArray
        var bgLocations: [CGFloat] = [0.0, 1.0]
        if let gradient = CGGradient(colorsSpace: deviceColorSpace, colors: bgArray, locations: &bgLocations) {
            ctx.drawLinearGradient(gradient, start: CGPoint(), end: CGPoint(x: 0.0, y: baseSize.height), options: CGGradientDrawingOptions())
        }

        ctx.resetClip()

        let _ = try? drawSvgPath(ctx, path: "M24.1835,4.71703 C21.7304,2.42169 18.2984,0.995605 14.5,0.995605 C7.04416,0.995605 1.0,6.49029 1.0,13.2683 C1.0,17.1341 2.80572,20.3028 5.87839,22.5523 C6.27132,22.84 6.63324,24.4385 5.75738,25.7811 C5.39922,26.3301 5.00492,26.7573 4.70138,27.0861 C4.26262,27.5614 4.01347,27.8313 4.33716,27.967 C4.67478,28.1086 6.66968,28.1787 8.10952,27.3712 C9.23649,26.7392 9.91903,26.1087 10.3787,25.6842 C10.7588,25.3331 10.9864,25.1228 11.187,25.1688 C11.9059,25.3337 12.6478,25.4461 13.4075,25.5015 C13.4178,25.5022 13.4282,25.503 13.4386,25.5037 C13.7888,25.5284 14.1428,25.5411 14.5,25.5411 C21.9558,25.5411 28.0,20.0464 28.0,13.2683 C28.0,9.94336 26.5455,6.92722 24.1835,4.71703 ")
        ctx.closePath()
        if let path = ctx.path {
            let strokePath = path.copy(strokingWithWidth: 1.0, lineCap: .round, lineJoin: .round, miterLimit: 0.0)
            ctx.beginPath()
            ctx.addPath(strokePath)
            ctx.clip()

            let strokeArray = strokeColors.map { $0.cgColor } as NSArray
            var strokeLocations: [CGFloat] = [0.0, 1.0]
            if let gradient = CGGradient(colorsSpace: deviceColorSpace, colors: strokeArray, locations: &strokeLocations) {
                ctx.drawLinearGradient(gradient, start: CGPoint(), end: CGPoint(x: 0.0, y: baseSize.height), options: CGGradientDrawingOptions())
            }
        }

        ctx.restoreGState()

        let fontSize = round(15.0 * ratio)
        let attributedString = NSAttributedString(string: letter, attributes: [.font: NSFont.avatar(fontSize), .foregroundColor: NSColor.white])
        let line = CTLineCreateWithAttributedString(attributedString)
        let lineBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        var lineOffset = CGPoint(x: 0, y: floor(realSize.height * 0.05) + 1)
        if realSize.height == 19 {
            lineOffset.y += 1
        }
        let lineOrigin = CGPoint(
            x: round(-lineBounds.origin.x + (realSize.width - lineBounds.size.width) / 2.0) + lineOffset.x,
            y: round(-lineBounds.origin.y + (realSize.height - lineBounds.size.height) / 2.0) + lineOffset.y - 1
        )
        ctx.translateBy(x: realSize.width / 2.0, y: realSize.height / 2.0)
        ctx.scaleBy(x: 1.0, y: -1.0)
        ctx.translateBy(x: -realSize.width / 2.0, y: -realSize.height / 2.0)
        ctx.translateBy(x: lineOrigin.x, y: lineOrigin.y)
        CTLineDraw(line, ctx)
        ctx.translateBy(x: -lineOrigin.x, y: -lineOrigin.y)
    })
    return context.generateImage()
}

struct ShareExtensionTopicIconSpec {
    let fileId: Int64?
    let title: String
    let iconColor: Int32
    let isGeneral: Bool
}

final class ShareExtensionImages: LoomImageSource {
    private final class PeerLoad {
        let peerId: PeerId
        let size: CGSize
        let scale: CGFloat
        let update: (CGImage?, Bool) -> Void
        let disposable = MetaDisposable()

        init(peerId: PeerId, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) {
            self.peerId = peerId
            self.size = size
            self.scale = scale
            self.update = update
        }

        deinit {
            disposable.dispose()
        }
    }

    private final class AccountLoad {
        let recordId: String
        let size: CGSize
        let scale: CGFloat
        let update: (CGImage?, Bool) -> Void
        let disposable = MetaDisposable()

        init(recordId: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) {
            self.recordId = recordId
            self.size = size
            self.scale = scale
            self.update = update
        }

        deinit {
            disposable.dispose()
        }
    }

    private static let peerPrefix = "peer:"
    private static let lookPrefix = "peerLook:"
    private static let accountPrefix = "account:"
    private static let topicGeneral = "topic:general"
    private static let topicLetterPrefix = "topic:letter:"

    private let account: Account
    private var peers: [PeerId: Peer] = [:]
    private var accountEntries: [String: (account: Account, peer: Peer)] = [:]
    private var topicSpecs: [String: ShareExtensionTopicIconSpec] = [:]
    private var topicImageCache: [String: CGImage] = [:]
    private var loads: [PeerId: [ObjectIdentifier: PeerLoad]] = [:]
    private var accountLoads: [String: [ObjectIdentifier: AccountLoad]] = [:]

    init(account: Account) {
        self.account = account
    }

    static func peerName(_ peerId: PeerId, accountPeerId: PeerId) -> String {
        if peerId.isAnonymousSavedMessages {
            return lookPrefix + "anonymous"
        }
        if peerId == accountPeerId {
            return lookPrefix + "saved"
        }
        return peerPrefix + String(peerId.toInt64())
    }

    static func accountName(_ id: String) -> String {
        accountPrefix + id
    }

    static func topicLetterName(_ token: String) -> String {
        topicLetterPrefix + token
    }

    static var topicGeneralName: String {
        topicGeneral
    }

    func peer(_ peerId: PeerId) -> Peer? {
        peers[peerId]
    }

    func update(_ newPeers: [Peer]) {
        for peer in newPeers {
            let previous = peers[peer.id]
            peers[peer.id] = peer
            if let previous, previous.isEqual(peer) {
                continue
            }
            if let active = loads[peer.id] {
                for load in active.values {
                    startPeer(load)
                }
            }
        }
    }

    func updateAccounts(_ accounts: [AccountWithInfo]) {
        var next: [String: (account: Account, peer: Peer)] = [:]
        for info in accounts {
            let id = String(info.account.id.int64)
            next[id] = (info.account, info.peer)
        }
        accountEntries = next
        for (id, active) in accountLoads {
            for load in active.values {
                startAccount(load, id: id)
            }
        }
    }

    func setTopicSpec(_ spec: ShareExtensionTopicIconSpec, for token: String) {
        topicSpecs[token] = spec
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.peerPrefix)
            || name.hasPrefix(Self.lookPrefix)
            || name.hasPrefix(Self.accountPrefix)
            || name == Self.topicGeneral
            || name.hasPrefix(Self.topicLetterPrefix)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name == Self.topicGeneral {
            let image = NSImage(resource: .iconTopicGeneral).precomposed(theme.chatList.badgeMutedBackgroundColor)
            update(image, false)
            return nil
        }
        if name.hasPrefix(Self.topicLetterPrefix) {
            let token = String(name.dropFirst(Self.topicLetterPrefix.count))
            guard let spec = topicSpecs[token] else {
                update(nil, false)
                return nil
            }
            let effectiveSize = size.width > 0 && size.height > 0 ? size : NSMakeSize(24, 24)
            let cacheEntry = token + "_" + String(Int(effectiveSize.width)) + "_" + String(Int(scale))
            if let cached = topicImageCache[cacheEntry] {
                update(cached, false)
                return nil
            }
            let colors = seTopicColor(spec.iconColor)
            let image = seGenerateTopicIcon(size: effectiveSize, backgroundColors: colors.0, strokeColors: colors.1, title: spec.title, scale: max(1, scale))
            if let image {
                if topicImageCache.count > 128 {
                    topicImageCache.removeAll()
                }
                topicImageCache[cacheEntry] = image
            }
            update(image, false)
            return nil
        }
        if name.hasPrefix(Self.lookPrefix) {
            let look = name.dropFirst(Self.lookPrefix.count)
            let icon: CGImage
            let inset: CGFloat
            switch look {
            case "anonymous":
                icon = theme.icons.chat_hidden_author
                inset = 5
            case "saved":
                icon = theme.icons.searchSaved
                inset = 15
            case "replies":
                icon = theme.icons.chat_replies_avatar
                inset = 17
            default:
                return nil
            }
            let targetSize = size.width > 0 && size.height > 0 ? size : NSMakeSize(30, 30)
            let type: EmptyAvatartType = .icon(
                colors: theme.colors.peerColors(5),
                icon: icon,
                iconSize: icon.backingSize.aspectFitted(NSMakeSize(max(1, targetSize.width - inset), max(1, targetSize.height - inset))),
                cornerRadius: nil
            )
            let signal = generateEmptyPhoto(targetSize, type: type, bubble: false) |> map { ($0, false) } |> deliverOnImageDisplayQueue
            let disposable = signal.start(next: { image, animated in
                update(image, animated)
            })
            return LoomImageRequest { disposable.dispose() }
        }
        if name.hasPrefix(Self.accountPrefix) {
            let recordId = String(name.dropFirst(Self.accountPrefix.count))
            let load = AccountLoad(recordId: recordId, size: size, scale: scale, update: update)
            let objectId = ObjectIdentifier(load)
            accountLoads[recordId, default: [:]][objectId] = load
            startAccount(load, id: recordId)
            return LoomImageRequest { [weak self, weak load] in
                guard let load else { return }
                load.disposable.dispose()
                self?.accountLoads[load.recordId]?[objectId] = nil
                if self?.accountLoads[load.recordId]?.isEmpty == true {
                    self?.accountLoads[load.recordId] = nil
                }
            }
        }
        guard name.hasPrefix(Self.peerPrefix),
              let raw = Int64(name.dropFirst(Self.peerPrefix.count)) else {
            return nil
        }
        let peerId = PeerId(raw)
        let load = PeerLoad(peerId: peerId, size: size, scale: scale, update: update)
        let objectId = ObjectIdentifier(load)
        loads[peerId, default: [:]][objectId] = load
        startPeer(load)
        return LoomImageRequest { [weak self, weak load] in
            guard let load else { return }
            load.disposable.dispose()
            self?.loads[load.peerId]?[objectId] = nil
            if self?.loads[load.peerId]?.isEmpty == true {
                self?.loads[load.peerId] = nil
            }
        }
    }

    private func startPeer(_ load: PeerLoad) {
        guard let peer = peers[load.peerId] else {
            load.disposable.set(nil)
            load.update(nil, false)
            return
        }
        let update = load.update
        let main = peer.isMonoForum ? (peer as? TelegramChannel)?.linkedMonoforumId.flatMap { peers[$0] } : nil
        let targetSize = load.size.width > 0 && load.size.height > 0 ? load.size : NSMakeSize(30, 30)
        let signal = Self.avatarSignal(peer: peer, main: main, account: account, size: targetSize, scale: load.scale, font: .avatar(.text)) |> deliverOnImageDisplayQueue
        load.disposable.set(signal.start(next: { image, animated in
            update(image, animated)
        }))
    }

    private func startAccount(_ load: AccountLoad, id: String) {
        guard let entry = accountEntries[id] else {
            load.disposable.set(nil)
            load.update(nil, false)
            return
        }
        let update = load.update
        let targetSize = load.size.width > 0 && load.size.height > 0 ? load.size : NSMakeSize(30, 30)
        let font: NSFont = targetSize.width <= 22 ? .avatar(8) : .avatar(12)
        let signal = Self.avatarSignal(peer: entry.peer, main: nil, account: entry.account, size: targetSize, scale: load.scale, font: font) |> deliverOnImageDisplayQueue
        load.disposable.set(signal.start(next: { image, animated in
            update(image, animated)
        }))
    }

    private static func avatarSignal(peer: Peer, main: Peer?, account: Account, size: CGSize, scale: CGFloat, font: NSFont) -> Signal<(CGImage?, Bool), NoError> {
        if let emptyAvatar = peer.emptyAvatar {
            return generateEmptyPhoto(size, type: emptyAvatar, bubble: false) |> map { ($0, false) }
        }
        if let user = peer as? TelegramUser, user.firstName == nil && user.lastName == nil {
            let icon = theme.icons.deletedAccount
            let index = Int(abs(peer.id.id._internalGetInt64Value() % 7))
            let type: EmptyAvatartType = .icon(
                colors: theme.colors.peerColors(index),
                icon: icon,
                iconSize: icon.backingSize.aspectFitted(NSMakeSize(max(1, min(50, size.width - 20)), max(1, min(50, size.height - 20)))),
                cornerRadius: nil
            )
            return generateEmptyPhoto(size, type: type, bubble: peer.isMonoForum) |> map { ($0, false) }
        }
        let isForum = peer.isForumOrMonoForum || peer is TelegramCommunity
        let look = main ?? peer
        let representation = look.smallProfileImage
        let photo: PeerPhoto = .peer(peer, representation, look.namePeerColor, look.displayLetters, nil, nil)
        return peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: font, synchronousLoad: false, disableForum: !isForum)
    }
}

private final class ShareExtensionTopicMediaControl: LoomNativeControl {
    private let playerView = SE_LottiePlayerView(frame: NSMakeRect(0, 0, 24, 24))
    private let resolveDisposable = MetaDisposable()
    private let dataDisposable = MetaDisposable()

    var view: NSView { playerView }

    init(fileId: Int64, context: AccountContext) {
        let size = NSMakeSize(24, 24)
        let resolve = context.engine.stickers.resolveInlineStickers(fileIds: [fileId]) |> map { $0.first?.value } |> deliverOnMainQueue
        resolveDisposable.set(resolve.start(next: { [weak self] file in
            guard let self, let file else { return }
            let resourceSignal = context.account.postbox.mediaBox.resourceData(file.resource, attemptSynchronously: false)
                |> map { resourceData -> Data? in
                    if resourceData.complete, file.mimeType != "video/webm", let data = resourceData.read() {
                        return data
                    }
                    return nil
                }
                |> deliverOnMainQueue
            self.dataDisposable.set(resourceSignal.start(next: { [weak self] data in
                guard let self else { return }
                if let data {
                    let type: SE_LottieAnimationType = file.mimeType == "image/webp" ? .webp : .lottie
                    let animation = SE_LottieAnimation(
                        compressed: data,
                        key: SE_LottieAnimationEntryKey(key: .media(file.id), size: size, fitzModifier: nil, mirror: false),
                        type: type,
                        playPolicy: .playCount(2),
                        maximumFps: 30,
                        colors: [],
                        postbox: context.account.postbox,
                        metalSupport: false
                    )
                    self.playerView.set(animation)
                } else {
                    self.playerView.set(nil)
                }
            }))
        }))
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }

    deinit {
        resolveDisposable.dispose()
        dataDisposable.dispose()
    }
}

private final class ShareExtensionCommentContainerView: View {
    let textView: SE_UITextView

    init(textView: SE_UITextView) {
        self.textView = textView
        super.init(frame: NSMakeRect(0, 0, 240, 50))
        addSubview(textView)
    }

    required init(frame frameRect: NSRect) {
        self.textView = SE_UITextView(frame: frameRect.size.bounds)
        super.init(frame: frameRect)
        addSubview(textView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func layoutTextView(transition: ContainedViewLayoutTransition) {
        let width = max(1, bounds.width)
        let textHeight = textView.height(for: width)
        let size = NSMakeSize(width, bounds.height)
        textView.frame = CGRect(origin: .zero, size: size)
        textView.updateLayout(size: size, textHeight: textHeight, transition: transition)
    }

    override func layout() {
        super.layout()
        layoutTextView(transition: .immediate)
    }
}

final class ShareExtensionCommentControl: LoomNativeControl {
    let textView: SE_UITextView
    private let container: ShareExtensionCommentContainerView
    private var appliedThemeIdentity: Int?
    private(set) var commentText: String = ""
    var onHeightChange: (() -> Void)?
    var onReturn: (() -> Bool)?

    var view: NSView { container }

    init() {
        let tv = SE_UITextView(frame: NSMakeRect(0, 0, 240, 50))
        tv.interactions.max_height = 180
        tv.interactions.min_height = 50
        tv.placeholder = L.previewSender.commentPlaceholder
        tv.inputTheme = theme.inputTheme
        self.textView = tv
        self.container = ShareExtensionCommentContainerView(textView: tv)

        tv.interactions.inputDidUpdate = { [weak self] state in
            guard let self else { return }
            self.commentText = state.inputText.string
            self.container.layoutTextView(transition: .animated(duration: 0.2, curve: .easeOut))
            self.onHeightChange?()
        }
        tv.interactions.processEnter = { [weak self] _ in
            return self?.onReturn?() ?? false
        }
        tv.interactions.processPaste = { _ in
            return false
        }
        tv.interactions.processAttriburedCopy = { _ in
            return false
        }
    }

    func measure(maxWidth: CGFloat) -> CGSize {
        let width = maxWidth.isFinite && maxWidth > 0 ? maxWidth : 240
        let rawHeight = textView.height(for: width)
        let clamped = min(max(rawHeight, textView.min_height), textView.max_height)
        return CGSize(width: width, height: clamped)
    }

    func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
        if appliedThemeIdentity != loomTheme.identity {
            appliedThemeIdentity = loomTheme.identity
            textView.inputTheme = theme.inputTheme
        }
    }
}

final class ShareExtensionLoomLibrary {
    private let share: ShareObject
    private let context: AccountContext
    let images: ShareExtensionImages
    let commentControl: ShareExtensionCommentControl
    weak var hostView: NSView?
    weak var loomView: LoomView?
    private let onReady: () -> Void

    private var filtersById: [Int32: ChatListFilter] = [ChatListFilter.allChats.id: .allChats]
    private var accountRecordIds: [String: AccountRecordId] = [:]
    private let inSearchSelected: Atomic<[PeerId]> = Atomic(value: [])
    private var communityChildPeerIds: [PeerId: Set<PeerId>] = [:]
    private var cachedCommunityPeers: [PeerId: [Peer]] = [:]
    private var cachedForumTopics: [String: [EngineChatList.Item]] = [:]
    private var topicSpecs: [String: ShareExtensionTopicIconSpec] = [:]
    private var selectedPeerIds: [PeerId] = []
    private var readyDelivered = false

    init(share: ShareObject, onReady: @escaping () -> Void) {
        self.share = share
        self.context = share.context
        self.images = ShareExtensionImages(account: share.context.account)
        self.commentControl = ShareExtensionCommentControl()
        self.onReady = onReady

        self.commentControl.onHeightChange = { [weak self] in
            self?.loomView?.invalidateMedia { $0 == "shareExt:comment" }
        }
        self.commentControl.onReturn = { [weak self] in
            guard let self, !self.selectedPeerIds.isEmpty else {
                return false
            }
            _ = self.loomView?.handle("returnPressed")
            return true
        }
    }

    func makeMediaFactory() -> LoomNativeControlFactory {
        return { [weak self] element, _ in
            guard let self else { return nil }
            let source = element.style.image
            if source == "shareExt:comment" {
                return self.commentControl
            }
            let topicPrefix = "shareExt:topic:"
            if source.hasPrefix(topicPrefix) {
                let token = String(source.dropFirst(topicPrefix.count))
                guard let spec = self.topicSpecs[token], let fileId = spec.fileId else {
                    return nil
                }
                return ShareExtensionTopicMediaControl(fileId: fileId, context: self.context)
            }
            return nil
        }
    }

    func makeMediaMeasure() -> LoomNativeControlMeasure {
        return { [weak self] element, maxWidth in
            guard let self, element.style.image == "shareExt:comment" else {
                return nil
            }
            return self.commentControl.measure(maxWidth: maxWidth)
        }
    }

    func makeLibraries() -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.shareExtension])

        libraries.implementSource("shareExtension.accounts") { [weak self] _, _, update in
            guard let self else { return {} }
            return self.subscribeAccounts(update)
        }
        libraries.implementSource("shareExtension.folders") { [weak self] _, _, update in
            guard let self else { return {} }
            return self.subscribeFolders(update)
        }
        libraries.implementSource("shareExtension.items") { [weak self] args, call, update in
            guard let self else { return {} }
            if let view = call.origin as? LoomView {
                self.loomView = view
            }
            let query = args[0].text
            let focused = args[1].isTruthy
            let folderId = Int32(args[2].asInt ?? Int(ChatListFilter.allChats.id))
            let destKind = args[3].text
            let destPeerId = Int64(args[4].text).map(PeerId.init)
            let destMonoforum = args[5].isTruthy
            return self.subscribeItems(
                query: query,
                focused: focused,
                folderId: folderId,
                destinationKind: destKind,
                destinationPeerId: destPeerId,
                destinationMonoforum: destMonoforum,
                update: update
            )
        }
        libraries.implementAction("shareExtension.trackSearchSelection") { [weak self] args, _ in
            guard let self, let raw = Int64(args[0].text) else { return }
            let peerId = PeerId(raw)
            _ = self.inSearchSelected.modify { current in
                [peerId] + current.filter { $0 != peerId }
            }
        }
        libraries.implementAction("shareExtension.selectionChanged") { [weak self] args, _ in
            guard let self else { return }
            self.selectedPeerIds = (args[0].asList ?? []).compactMap { Int64($0.text).map(PeerId.init) }
            self.applyThreadIds(args[1])
        }
        libraries.implementAction("shareExtension.send") { [weak self] args, _ in
            guard let self, let view = self.hostView else { return }
            let peerIds = (args[0].asList ?? []).compactMap { Int64($0.text).map(PeerId.init) }
            guard !peerIds.isEmpty else { return }
            self.selectedPeerIds = peerIds
            self.applyThreadIds(args[1])
            self.share.perform(to: peerIds, view: view, comment: self.commentControl.commentText)
        }
        libraries.implementAction("shareExtension.cancel") { [weak self] _, _ in
            self?.share.cancel()
        }
        libraries.implementAction("shareExtension.switchAccount") { [weak self] args, _ in
            guard let self, let recordId = self.accountRecordIds[args[0].text] else { return }
            self.context.sharedContext.switchToAccount(id: recordId, action: nil)
        }
        libraries.implementAction("shareExtension.scrollTop") { [weak self] _, call in
            let view = (call.origin as? LoomView) ?? self?.loomView
            if let view, let scroll = view.element(id: "listScroll") ?? view.firstScroll(), scroll.scrollOffset.y != 0 {
                view.scroll(scroll, by: -scroll.scrollOffset.y)
            }
        }
        libraries.implementAction("shareExtension.clearSearchField") { [weak self] args, call in
            let view = (call.origin as? LoomView) ?? self?.loomView
            let animated = args.first?.isTruthy ?? true
            if let view, let element = view.element(id: "search"), let searchView = view.nativeView(for: element) as? LoomSearchView {
                searchView.cancel(animated)
            }
        }
        libraries.implementAction("shareExtension.ready") { [weak self] _, _ in
            guard let self, !self.readyDelivered else { return }
            self.readyDelivered = true
            self.onReady()
        }

        return libraries
    }

    private func applyThreadIds(_ value: Value) {
        var mapped: [PeerId: Int32] = [:]
        if case let .record(fields) = value {
            for (peerRaw, threadValue) in fields {
                if let p = Int64(peerRaw), let t = Int64(threadValue.text) {
                    mapped[PeerId(p)] = Int32(clamping: t)
                }
            }
        }
        share.threadIds = mapped
    }

    private func subscribeAccounts(_ update: @escaping (Value) -> Void) -> () -> Void {
        let signal = context.sharedContext.activeAccountsWithInfo |> deliverOnMainQueue
        let disposable = signal.start(next: { [weak self] result in
            guard let self else { return }
            self.images.updateAccounts(result.accounts)
            var recordIds: [String: AccountRecordId] = [:]
            let primaryId = result.primary.map { String($0.int64) } ?? ""
            var primaryTitle = ""
            let list: [Value] = result.accounts.map { info in
                let id = String(info.account.id.int64)
                recordIds[id] = info.account.id
                let isSelected = info.account.id == result.primary
                if isSelected {
                    primaryTitle = info.peer.displayTitle
                }
                return .record([
                    "id": .string(id),
                    "title": .string(info.peer.displayTitle),
                    "avatar": .string(ShareExtensionImages.accountName(id)),
                    "selected": .bool(isSelected),
                ])
            }
            self.accountRecordIds = recordIds
            update(.record([
                "primary": .string(primaryId),
                "avatar": .string(primaryId.isEmpty ? "" : ShareExtensionImages.accountName(primaryId)),
                "title": .string(primaryTitle),
                "accounts": .list(list),
            ]))
        })
        return { disposable.dispose() }
    }

    private func subscribeFolders(_ update: @escaping (Value) -> Void) -> () -> Void {
        let signal = chatListFilterPreferences(engine: context.engine) |> deliverOnMainQueue
        let disposable = signal.start(next: { [weak self] filters in
            guard let self else { return }
            var map: [Int32: ChatListFilter] = [:]
            let records: [Value] = filters.list.map { tab in
                map[tab.id] = tab
                return .record([
                    "id": .int(Int(tab.id)),
                    "title": .string(tab.title),
                ])
            }
            if map[ChatListFilter.allChats.id] == nil {
                map[ChatListFilter.allChats.id] = .allChats
            }
            self.filtersById = map
            update(.record([
                "ready": .bool(true),
                "folders": .list(records),
                "defaultId": .int(Int(ChatListFilter.allChats.id)),
            ]))
        })
        return { disposable.dispose() }
    }

    private func subscribeItems(
        query: String,
        focused: Bool,
        folderId: Int32,
        destinationKind: String,
        destinationPeerId: PeerId?,
        destinationMonoforum: Bool,
        update: @escaping (Value) -> Void
    ) -> () -> Void {
        if destinationKind == "forum", let peerId = destinationPeerId {
            return subscribeForumTopics(peerId: peerId, isMonoforum: destinationMonoforum, query: query, update: update)
        }
        if destinationKind == "community", let peerId = destinationPeerId {
            cachedForumTopics.removeAll()
            return subscribeCommunityChats(peerId: peerId, query: query, update: update)
        }
        cachedCommunityPeers.removeAll()
        cachedForumTopics.removeAll()
        if !focused {
            return subscribeChatList(folderId: folderId, update: update)
        }
        return subscribeSearch(query: query, update: update)
    }

    private func subscribeChatList(folderId: Int32, update: @escaping (Value) -> Void) -> () -> Void {
        let filter = filtersById[folderId] ?? .allChats
        let context = self.context
        let account = context.account
        let inSearchSelected = self.inSearchSelected

        let signal = seHiddenChats(context: context)
            |> mapToSignal { hidden -> Signal<(Set<PeerId>, EngineChatList, Peer), NoError> in
                combineLatest(
                    chatListViewForLocation(chatListLocation: .chatList(groupId: .root), location: .Initial(100, nil), filter: filter, account: account) |> take(1),
                    account.postbox.loadedPeerWithId(account.peerId)
                )
                |> map { view, mainPeer in
                    (hidden, view.list, mainPeer)
                }
            }
            |> deliverOnMainQueue

        let disposable = signal.start(next: { [weak self] hidden, chatList, mainPeer in
            guard let self else { return }
            let fromSearch = inSearchSelected.with { $0 }
            let fromSetIds = Set(fromSearch)
            var fromPeers: [PeerId: Peer] = [:]
            var contains: Set<PeerId> = Set()
            var entries: [(peer: Peer, index: ChatListIndex)] = []

            if filter == .allChats {
                let index = MessageIndex(id: MessageId(peerId: PeerId(0), namespace: 0, id: Int32.max), timestamp: Int32.max)
                entries.append((mainPeer, ChatListIndex(pinningIndex: 0, messageIndex: index)))
                contains.insert(mainPeer.id)
            }

            for item in chatList.items {
                if let peer = item.renderedPeer.chatMainPeer?._asPeer() {
                    if !fromSetIds.contains(peer.id), !contains.contains(peer.id) {
                        if peer.canSendMessage(false) {
                            entries.append((peer, item.chatListIndex))
                            contains.insert(peer.id)
                        }
                    } else if peer.canSendMessage(false) {
                        fromPeers[peer.id] = peer
                    }
                }
            }

            var i: Int32 = Int32.max
            for peerId in fromSearch {
                if let peer = fromPeers[peerId], !contains.contains(peer.id) {
                    let index = MessageIndex(id: MessageId(peerId: peer.id, namespace: 1, id: i), timestamp: i)
                    entries.append((peer, ChatListIndex(pinningIndex: nil, messageIndex: index)))
                    contains.insert(peer.id)
                }
                i -= 1
            }

            let visible = entries
                .filter { seIsPeerVisible($0.peer, hidden: hidden) }
                .sorted { $0.index > $1.index }

            let peers = visible.map(\.peer)
            self.images.update(peers)
            let rows = peers.enumerated().map { idx, peer in
                self.peerRow(peer: peer, drawSeparator: idx < peers.count - 1)
            }
            update(self.itemsPayload(ready: true, loading: false, rows: rows))
        })
        return { disposable.dispose() }
    }

    private func subscribeSearch(query: String, update: @escaping (Value) -> Void) -> () -> Void {
        let context = self.context
        let account = context.account
        let lower = query.lowercased()

        let peersSignal: Signal<[Peer], NoError>
        if query.isEmpty {
            peersSignal = context.engine.peers.recentPeers()
                |> map { recent -> [Peer] in
                    switch recent {
                    case .disabled:
                        return []
                    case let .peers(peers):
                        return peers
                    }
                }
                |> deliverOn(prepareQueue)
        } else {
            let foundLocal = account.postbox.searchPeers(query: lower) |> map { $0.compactMap { $0.chatMainPeer } }
            let foundRemote: Signal<[Peer], NoError> = .single([]) |> then(
                context.engine.contacts.searchRemotePeers(query: lower) |> map { $0.map { $0.peer._asPeer() } + $1.map { $0.peer._asPeer() } }
            )
            peersSignal = combineLatest(foundLocal, foundRemote) |> map { $0 + $1 }
        }

        let assignSavedMessages: Bool
        if query.isEmpty {
            assignSavedMessages = true
        } else {
            assignSavedMessages = L.peer.savedMessages.lowercased().hasPrefix(lower)
        }

        let signal = combineLatest(
            seHiddenChats(context: context),
            account.postbox.loadedPeerWithId(account.peerId),
            peersSignal
        ) |> deliverOnMainQueue

        let disposable = signal.start(next: { [weak self] hidden, mainPeer, peers in
            guard let self else { return }
            var contains: Set<PeerId> = Set()
            var savedRow: Value?
            var resultPeers: [Peer] = []

            if assignSavedMessages && seIsPeerVisible(mainPeer, hidden: hidden) {
                contains.insert(mainPeer.id)
                self.images.update([mainPeer])
                savedRow = self.peerRow(peer: mainPeer, drawSeparator: true)
            }

            for peer in peers {
                if peer.canSendMessage(false), !contains.contains(peer.id), seIsPeerVisible(peer, hidden: hidden) {
                    contains.insert(peer.id)
                    resultPeers.append(peer)
                }
            }

            self.images.update(resultPeers)
            var rows: [Value] = []
            if let savedRow {
                rows.append(savedRow)
            }
            if query.isEmpty && !resultPeers.isEmpty {
                rows.append(Self.sectionRow(id: "section:recent", title: L.search.separatorRecent.uppercased()))
            }
            for (idx, peer) in resultPeers.enumerated() {
                rows.append(self.peerRow(peer: peer, drawSeparator: idx < resultPeers.count - 1))
            }
            update(self.itemsPayload(ready: true, loading: false, rows: rows))
        })
        return { disposable.dispose() }
    }

    private func subscribeCommunityChats(peerId: PeerId, query: String, update: @escaping (Value) -> Void) -> () -> Void {
        let deliver: ([Peer]) -> Void = { [weak self] allowed in
            guard let self else { return }
            self.communityChildPeerIds[peerId] = Set(allowed.map(\.id))
            let lower = query.lowercased()
            let filtered = query.isEmpty ? allowed : allowed.filter { $0.displayTitle.lowercased().contains(lower) }
            self.images.update(filtered)

            var rows: [Value] = []
            if let communityTitle = self.images.peer(peerId)?.displayTitle, !communityTitle.isEmpty {
                rows.append(Self.sectionRow(id: "section:community:" + String(peerId.toInt64()), title: communityTitle))
            }
            for (idx, peer) in filtered.enumerated() {
                rows.append(self.peerRow(peer: peer, drawSeparator: idx < filtered.count - 1))
            }
            update(self.itemsPayload(ready: true, loading: false, rows: rows))
        }

        if let cached = cachedCommunityPeers[peerId] {
            deliver(cached)
            return {}
        }

        update(itemsPayload(ready: true, loading: true, rows: []))
        let context = self.context
        context.account.viewTracker.forceUpdateCachedPeerData(peerId: peerId)

        let linkedPeerIds: Signal<[PeerId], NoError> = context.engine.data.subscribe(
            TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId)
        )
        |> mapToSignal { cachedData -> Signal<[PeerId], NoError> in
            guard let cachedData = cachedData as? CachedCommunityData else {
                return .never()
            }
            return .single(cachedData.linkedPeers.compactMap { $0.peerId == peerId ? nil : $0.peerId })
        }
        |> distinctUntilChanged

        let childPeers: Signal<[Peer], NoError> = linkedPeerIds
        |> mapToSignal { peerIds -> Signal<[Peer], NoError> in
            if peerIds.isEmpty {
                return .single([])
            }
            return context.engine.data.subscribe(
                EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) })
            )
            |> map { peers -> [Peer] in
                peerIds.compactMap { id in
                    (peers[id] ?? nil)?._asPeer()
                }
            }
        }
        |> take(1)
        |> deliverOnMainQueue

        let disposable = childPeers.start(next: { [weak self] peers in
            guard let self else { return }
            let hidden = seHiddenPeerIds.with { $0 }
            let allowed = peers.filter { !$0.isCommunity && $0.canSendMessage(false) && seIsPeerVisible($0, hidden: hidden) }
            self.cachedCommunityPeers[peerId] = allowed
            deliver(allowed)
        })
        return { disposable.dispose() }
    }

    private func subscribeForumTopics(peerId: PeerId, isMonoforum: Bool, query: String, update: @escaping (Value) -> Void) -> () -> Void {
        let forumToken = String(peerId.toInt64()) + "_" + (isMonoforum ? "1" : "0")
        let deliver: ([EngineChatList.Item]) -> Void = { [weak self] allItems in
            guard let self else { return }
            let lower = query.lowercased()
            let items: [EngineChatList.Item]
            if query.isEmpty {
                items = allItems
            } else {
                items = allItems.filter { item in
                    let title = item.threadData?.info.title ?? item.renderedPeer.chatMainPeer?._asPeer().displayTitle ?? ""
                    return title.lowercased().contains(lower)
                }
            }
            var peerUpdates: [Peer] = []
            var rows: [Value] = []
            if let forumTitle = self.images.peer(peerId)?.displayTitle, !forumTitle.isEmpty {
                rows.append(Self.sectionRow(id: "section:forum:" + String(peerId.toInt64()), title: forumTitle))
            }
            for (idx, item) in items.enumerated() {
                let threadId: Int64
                switch item.id {
                case let .forum(id):
                    threadId = id
                case let .chatList(pid):
                    threadId = pid.toInt64()
                }
                let fallbackPeer = item.renderedPeer.chatMainPeer?._asPeer()
                let title = item.threadData?.info.title ?? fallbackPeer?.displayTitle ?? ""
                var avatar = ""
                var topicMedia = ""
                if let info = item.threadData?.info {
                    let isGeneral = threadId == 1
                    let token = String(peerId.toInt64()) + "_" + String(threadId) + "_" + String(info.icon ?? 0) + "_" + String(info.iconColor)
                    let spec = ShareExtensionTopicIconSpec(fileId: info.icon, title: info.title, iconColor: info.iconColor, isGeneral: isGeneral)
                    self.topicSpecs[token] = spec
                    self.images.setTopicSpec(spec, for: token)
                    if info.icon != nil {
                        topicMedia = "shareExt:topic:" + token
                    } else if isGeneral {
                        avatar = ShareExtensionImages.topicGeneralName
                    } else {
                        avatar = ShareExtensionImages.topicLetterName(token)
                    }
                } else if let fallbackPeer {
                    peerUpdates.append(fallbackPeer)
                    avatar = ShareExtensionImages.peerName(fallbackPeer.id, accountPeerId: self.context.account.peerId)
                }
                rows.append(Self.topicRow(
                    id: "topic:" + String(threadId),
                    peerId: String(peerId.toInt64()),
                    threadId: String(threadId),
                    avatar: avatar,
                    topicMedia: topicMedia,
                    title: title,
                    drawSeparator: idx < items.count - 1
                ))
            }
            if !peerUpdates.isEmpty {
                self.images.update(peerUpdates)
            }
            update(self.itemsPayload(ready: true, loading: false, rows: rows))
        }

        if let cached = cachedForumTopics[forumToken] {
            deliver(cached)
            return {}
        }

        update(itemsPayload(ready: true, loading: true, rows: []))
        let context = self.context
        let signal = chatListViewForLocation(
            chatListLocation: isMonoforum ? .savedMessagesChats(peerId: peerId) : .forum(peerId: peerId),
            location: .Initial(100, nil),
            filter: nil,
            account: context.account
        )
        |> filter { !$0.list.isLoading }
        |> take(1)
        |> map { updateView -> [EngineChatList.Item] in
            updateView.list.items.reversed().filter {
                $0.renderedPeer.peer?._asPeer().canSendMessage(true, threadData: $0.threadData) ?? true
            }
        }
        |> deliverOnMainQueue

        let disposable = signal.start(next: { [weak self] allItems in
            guard let self else { return }
            self.cachedForumTopics[forumToken] = allItems
            deliver(allItems)
        })
        return { disposable.dispose() }
    }

    private func peerRow(peer: Peer, drawSeparator: Bool) -> Value {
        let isSaved = peer.id == context.account.peerId
        let title = isSaved ? L.peer.savedMessages : peer.displayTitle
        let isForum = peer.isForumOrMonoForum
        return .record([
            "id": .string("peer:" + String(peer.id.toInt64())),
            "kind": .string("peer"),
            "peerId": .string(String(peer.id.toInt64())),
            "threadId": .string(""),
            "avatar": .string(ShareExtensionImages.peerName(peer.id, accountPeerId: context.account.peerId)),
            "topicMedia": .string(""),
            "title": .string(title),
            "isCommunity": .bool(peer.isCommunity),
            "isForum": .bool(isForum),
            "isMonoforum": .bool(peer.isMonoForum),
            "separator": .bool(drawSeparator),
        ])
    }

    private static func topicRow(
        id: String,
        peerId: String,
        threadId: String,
        avatar: String,
        topicMedia: String,
        title: String,
        drawSeparator: Bool
    ) -> Value {
        .record([
            "id": .string(id),
            "kind": .string("topic"),
            "peerId": .string(peerId),
            "threadId": .string(threadId),
            "avatar": .string(avatar),
            "topicMedia": .string(topicMedia),
            "title": .string(title),
            "isCommunity": .bool(false),
            "isForum": .bool(false),
            "isMonoforum": .bool(false),
            "separator": .bool(drawSeparator),
        ])
    }

    private static func sectionRow(id: String, title: String) -> Value {
        .record([
            "id": .string(id),
            "kind": .string("section"),
            "peerId": .string(""),
            "threadId": .string(""),
            "avatar": .string(""),
            "topicMedia": .string(""),
            "title": .string(title),
            "isCommunity": .bool(false),
            "isForum": .bool(false),
            "isMonoforum": .bool(false),
            "separator": .bool(false),
        ])
    }

    private func itemsPayload(ready: Bool, loading: Bool, rows: [Value]) -> Value {
        var childrenMap: [String: Value] = [:]
        for (communityId, childIds) in communityChildPeerIds {
            childrenMap[String(communityId.toInt64())] = .list(childIds.map { .string(String($0.toInt64())) })
        }
        return .record([
            "ready": .bool(ready),
            "loading": .bool(loading),
            "rows": .list(rows),
            "communityChildren": .record(childrenMap),
        ])
    }
}
