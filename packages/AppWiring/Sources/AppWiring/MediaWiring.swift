import ChatListUI
import Colors
import Foundation
import FoundationUtils
import ImageCanvasUI
import InlineStickerLayer
import InputDataUI
import LocalAnimations
import LoomCore
import LoomUI
import LottiePlayer
import NewsUI
import PlatformServices
import PremiumUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils

public final class LoomMediaControl: LoomSlotControl, LoomMediaPlaybackControl, LoomNativePlaybackControl {
    public static var bundledAnimations: [String: () -> URL?] = [:]
    public static let menuIcons = MenuIconFrames()

    public func setPlayable(_ playable: Bool) { content.playable = playable }
    private let content: LoomMediaContent
    public var view: LoomPlatformView { content.slot.view }
    public var nativeHost: LoomHost { view }
    private var hasOpacityKeyframes = false

    public let followsAncestorMotion: Bool
    public var followsAncestorOpacity: Bool { followsAncestorMotion || hasOpacityKeyframes }
    public var onPlaybackEvent: ((Value) -> Void)? {
        didSet { (content as? LoomInlineLottieMedia)?.onPlaybackEvent = onPlaybackEvent }
    }

    fileprivate init(_ content: LoomMediaContent, followsAncestorMotion: Bool = false) {
        self.content = content
        self.followsAncestorMotion = followsAncestorMotion
    }

    public static func menuFactory(_ context: (any AppAccountContext)?) -> LoomNativeControlFactory {
        { element, _ in menu(element.style.image) ?? context.flatMap { make(element, context: $0) } }
    }

    public static func menu(_ source: String) -> LoomMediaControl? {
        let parts = source.split(separator: ":")
        guard parts.count > 2, parts[0] == "lottie", parts[2] == "menu", let sticker = LocalAnimatedSticker(rawValue: String(parts[1])) else { return nil }
        return LoomMediaControl(LoomMenuLottieMedia(sticker), followsAncestorMotion: parts.dropFirst(3).contains("receipt"))
    }

    public static func make(_ element: any LoomMediaSlot, context: any AppAccountContext) -> LoomNativeControl? {
        let control = make(element.image, context: context)
        (control as? LoomMediaControl)?.hasOpacityKeyframes = element.animatesOpacity
        return control
    }

    private static func make(_ source: String, context: any AppAccountContext) -> LoomNativeControl? {
        guard let colon = source.firstIndex(of: ":") else { return nil }
        let kind = source[..<colon]
        let value = String(source[source.index(after: colon)...])
        switch kind {
        case "premiumVideo": return PremiumDemoPhone.giftMedia(source, context: context)
        case "lottie":
            let media = LoomMediaSource(source).flatMap { $0.isData ? $0 : nil }
            guard let mode = media.map(LoomInlineLottieMedia.Mode.data) ?? LocalAnimationLayers.source(source).map(LoomInlineLottieMedia.Mode.bundled) else { return nil }
            return LoomMediaControl(LoomInlineLottieMedia(mode, context: context))
        case "menuEmoji":
            guard let id = value.split(separator: ":").first.flatMap({ Int64($0) }) else { return nil }
            return LoomMediaControl(LoomMenuEmojiMedia(id, context: context))
        case "emoji": return Int64(value).map { LoomMediaControl(LoomEmojiMedia($0, context: context)) }
        case "sticker":
            guard let source = LoomStickerSource(source) else { return nil }
            return LoomMediaControl(LoomStickerFileMedia(source, context: context))
        case "peerStatus":
            let parts = value.split(separator: ":")
            guard let raw = parts.first.flatMap({ Int64($0) }) else { return nil }
            return LoomPeerStatusMedia(EnginePeer.Id(raw), left: parts.contains("left"), selected: parts.contains("selected"), context: context)
        default: return nil
        }
    }

    public func updateSlot(_ element: any LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        let tint = element.foreground.flatMap { PlatformColor(theme.color($0, default: "text")) }
        if let emoji = content as? LoomMenuEmojiMedia { emoji.update(hot: element.image.hasSuffix(":hot")) }
        if let sticker = content as? LoomStickerFileMedia, let source = LoomStickerSource(element.image) { sticker.set(source) }
        if let lottie = content as? LoomInlineLottieMedia, let source = LoomMediaSource(element.image) { lottie.updateData(source) }
        content.update(size: element.frame.size, tint: tint)
        if let menu = content as? LoomMenuLottieMedia { menu.update(hot: element.image.hasSuffix(":hot")) }
        hasOpacityKeyframes = element.animatesOpacity
        if view.alphaValue != element.opacity { view.alphaValue = element.opacity }
    }
}

private final class LoomMenuEmojiMedia: LoomMediaContent {
    private let sticker: InlineStickerItemLayer
    private var hot = false

    init(_ id: Int64, context: any AppAccountContext) {
        let size = CGSize(width: 18, height: 18)
        sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: id, file: nil, emoji: ""), size: size, playPolicy: .framesCount(1))
        super.init(context: context)
        sticker.frame = size.bounds
        slot.view.layer?.addSublayer(sticker)
        sticker.isPlayable = true
    }

    func update(hot: Bool) {
        if hot && !self.hot { sticker.playAgain() }
        self.hot = hot
    }
}

private final class LoomMenuLottieMedia: LoomMediaContent {
    private let icon: MenuIconPlayer
    private var color: PlatformColor { tint ?? theme.colors.text }

    init(_ sticker: LocalAnimatedSticker) {
        icon = MenuIconPlayer(sticker, frames: LoomMediaControl.menuIcons, playsOnHover: { !isLite(.menu_animations) })
        super.init(context: nil)
        slot.view.layer?.addSublayer(icon.layer)
    }

    override func load(_ size: CGSize) { icon.load(color, scale: System.backingScale.animationScale) }

    func update(hot: Bool) { icon.update(hot: hot, color: color, scale: System.backingScale.animationScale) }
}

private class LoomMediaContent {
    let slot = LoomLayerSlot()
    weak var context: (any AppAccountContext)?
    private(set) var size: CGSize = .zero
    private(set) var tint: PlatformColor?

    init(context: (any AppAccountContext)?) {
        self.context = context
        slot.onMove = { [weak self] windowChanged in
            if windowChanged { self?.viewDidMoveToWindow() }
            else { self?.playbackChanged() }
        }
    }

    func update(size: CGSize, tint: PlatformColor?) {
        slot.view.layer?.sublayers?.forEach { $0.contentsScale = System.backingScale }
        guard size != self.size || tint != self.tint, size.width > 0, size.height > 0 else { return }
        self.size = size
        self.tint = tint
        load(size)
    }

    func load(_ size: CGSize) {}
    func playbackChanged() {}

    var playable = false {
        didSet { if playable != oldValue { playbackChanged() } }
    }

    func viewDidMoveToWindow() { playbackChanged() }
}

private final class LoomInlineLottieMedia: LoomMediaContent {
    enum Mode {
        case data(LoomMediaSource)
        case bundled(LocalAnimationLayers.Source)
    }

    private struct DataPlayback: Equatable {
        let id: String
        let revision: Int
        let policy: LottiePlayPolicy
        let replay: String?
        let size: CGSize
        let scale = System.backingScale
    }

    private let mode: Mode
    private var playerLayer: InlineStickerItemLayer?
    private var dataSource: LoomMediaSource?
    private var dataPlayer: LottieLayerPlayer?
    private var shownData: DataPlayback?
    var onPlaybackEvent: ((Value) -> Void)?

    init(_ mode: Mode, context: any AppAccountContext) {
        self.mode = mode
        super.init(context: context)
        if case let .data(source) = mode { dataSource = source }
    }

    func updateData(_ source: LoomMediaSource) {
        guard case .data = mode, source.isData else { return }
        if source.payload == nil, let bytes = LoomMediaControl.bundledAnimations[source.name]?().flatMap({ try? Data(contentsOf: $0) }) ?? LocalAnimatedSticker(rawValue: source.name)?.data {
            LoomMediaData.register(bytes, id: source.name)
        }
        dataSource = source
        reloadData()
    }

    private func loadData(_ size: CGSize) {
        dataPlayer?.layer.removeFromSuperlayer()
        let player = LottieLayerPlayer(frame: size.bounds)
        slot.view.layer?.addSublayer(player.layer)
        dataPlayer = player
        shownData = nil
        reloadData()
    }

    private func reloadData() {
        guard let player = dataPlayer, let source = dataSource else { return }
        guard let payload = source.payload else {
            shownData = nil
            player.set(nil)
            return
        }
        let current = player.currentFrame.map(Int.init) ?? source.from ?? 0
        let held = !source.playing || (source.loop && !playable) ? current : nil
        let waiting = !source.autoplay && source.replay == nil
        let still = source.still || source.last || waiting
        let policy = LottiePlayPolicy.media(loop: source.loop, still: still, held: held, from: source.last ? source.to ?? .max : source.from, to: source.to)
        let next = DataPlayback(id: source.name, revision: payload.revision, policy: policy, replay: source.replay, size: size)
        guard next != shownData else { return }
        shownData = next
        let animation = LottieAnimation(compressed: payload.data, key: LottieAnimationEntryKey(key: .bundle("loom.data.\(source.name).\(payload.revision)"), size: size),
                                        cachePurpose: .none, playPolicy: policy, maximumFps: 60, colors: source.flags.contains("tint") ? tint.map { [.init(keyPath: "", color: $0)] } ?? [] : [])
        if held == nil, !still {
            let report: (@escaping (Int) -> Value) -> () -> Void = { [weak self, weak player] event in
                return {
                    guard let self, let player, self.dataPlayer === player else { return }
                    self.onPlaybackEvent?(event(Int(player.currentFrame ?? 0)))
                }
            }
            if source.loop {
                animation.triggerOn = (.last, report(LoomMediaPlaybackEvent.looped(frame:)), {})
            } else { animation.onFinish = report(LoomMediaPlaybackEvent.ended(frame:)) }
        }
        player.set(animation, reset: true)
    }

    override func load(_ size: CGSize) {
        guard case let .bundled(source) = mode else { return loadData(size) }
        guard let context else { return }
        let colors = source.colors(tint: tint)
        if source.isStill {
            let current = InlineStickerItemLayer(account: context.account, file: source.sticker.file, size: size, playPolicy: source.policy,
                                                getColors: source.isTinted ? { _ in colors } : nil, synchronyous: source.isTinted)
            current.superview = slot.view
            current.isPlayable = source.isTinted || playable
            playerLayer?.removeFromSuperlayer()
            slot.view.layer?.addSublayer(current)
            playerLayer = current
            return
        }
        let current = InlineStickerItemLayer(account: context.account, file: source.sticker.file, size: size, playPolicy: source.policy, getColors: { _ in colors })
        if source.isOnce { current.isPlayable = true } else { current.superview = slot.view }
        current.frame = size.bounds
        playerLayer?.removeFromSuperlayer()
        slot.view.layer?.addSublayer(current)
        playerLayer = current
        playbackChanged()
    }

    override func viewDidMoveToWindow() {
        if case let .bundled(source) = mode, !source.isOnce, !source.isStill, playerLayer == nil, size != .zero { load(size) }
        super.viewDidMoveToWindow()
    }

    override func playbackChanged() {
        guard case let .bundled(source) = mode else { return reloadData() }
        if !source.isOnce, !(source.isStill && source.isTinted) { playerLayer?.isPlayable = playable }
    }
}

private final class LoomEmojiMedia: LoomMediaContent {
    private var fileId: Int64 = 0
    private var sticker: InlineStickerItemLayer?

    convenience init(_ fileId: Int64, context: any AppAccountContext) {
        self.init(context: context)
        self.fileId = fileId
    }

    override func load(_ size: CGSize) {
        guard let context else { return }
        sticker?.removeFromSuperlayer()
        let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                          emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size)
        layer.superview = slot.view
        sticker = layer
        slot.view.layer?.addSublayer(layer)
        playbackChanged()
    }

    override func playbackChanged() { sticker?.isPlayable = playable }
}

private struct LoomStickerSource: Equatable {
    let fileId: Int64
    let inline: Bool
    let tinted: Bool
    let play: Bool?
    let once: Bool

    init?(_ name: String) {
        guard let fileId = LoomStickerFiles.fileId(name) else { return nil }
        let flags = name.dropFirst(LoomStickerFiles.prefix.count).split(separator: ":").dropFirst()
        self.fileId = fileId
        self.inline = flags.contains("inline")
        self.tinted = flags.contains("tint")
        self.play = flags.contains("play") ? true : flags.contains("still") ? false : nil
        self.once = flags.contains("once")
    }
}

private final class LoomStickerFileMedia: LoomMediaContent {
    private var source: LoomStickerSource?
    private var player: InlineStickerItemLayer?
    private var shown: (file: TelegramMediaFile, size: CGSize, tint: PlatformColor?, inline: Bool)?
    private let stillWatch = MetaDisposable()
    private var stillFallback: SimpleLayer?
    private var retriedStills = Set<EngineMedia.Id>()

    convenience init(_ source: LoomStickerSource, context: any AppAccountContext) {
        self.init(context: context)
        self.source = source
    }

    deinit { stillWatch.dispose() }

    func set(_ source: LoomStickerSource) {
        let previous = self.source
        self.source = source
        if size != .zero, previous?.fileId != source.fileId || previous?.inline != source.inline || previous?.tinted != source.tinted { load(size) }
        else if previous?.play != source.play { playbackChanged() }
    }

    override func load(_ size: CGSize) {
        guard let context, let source, let file = LoomStickerFiles.owner(of: slot.view)?.file(id: source.fileId) else { return }
        let color = source.tinted && !source.inline ? tint : nil
        guard shown?.file.fileId != file.fileId || shown?.size != size || shown?.tint != color || shown?.inline != source.inline else { return }
        if source.inline || shown?.file.fileId != file.fileId { removeStillFallback() }
        let colors: [LottieColor] = color.map { [.init(keyPath: "", color: $0)] } ?? []
        let fitted = source.inline ? size : file.dimensions?.size.aspectFitted(size) ?? size
        let current = InlineStickerItemLayer(account: context.account, file: file, size: fitted, playPolicy: source.once ? .onceEnd : .loop, getColors: color == nil ? nil : { _ in colors })
        current.superview = slot.view
        current.frame = CGRect(origin: CGPoint(x: floor((size.width - fitted.width) / 2), y: floor((size.height - fitted.height) / 2)), size: fitted)
        current.isHidden = stillFallback != nil
        player?.removeFromSuperlayer()
        slot.view.layer?.addSublayer(current)
        player = current
        shown = (file, size, color, source.inline)
        playbackChanged()
        if stillFallback != nil { showStillFallback(file, size: size) } else { watchStill(file, tinted: color != nil, context: context) }
    }

    override func viewDidMoveToWindow() {
        if slot.view.window != nil, stillFallback != nil, let file = shown?.file, retriedStills.insert(file.fileId).inserted {
            stillWatch.set(nil)
            removeStillFallback()
            player?.removeFromSuperlayer()
            player = nil
            shown = nil
        }
        if shown == nil, size != .zero { load(size) }
        super.viewDidMoveToWindow()
    }

    override func playbackChanged() { player?.isPlayable = source?.play ?? playable }

    private func watchStill(_ file: TelegramMediaFile, tinted: Bool, context: any AppAccountContext) {
        guard source?.inline == false, source?.play == false, !tinted, file.isCustomEmoji else { stillWatch.set(nil); return }
        let fileId = file.fileId
        let completed = context.engine.resources.data(resource: EngineMediaResource(file.resource)) |> filter(\.isComplete) |> take(1) |> delay(2.0, queue: .mainQueue()) |> deliverOnMainQueue
        stillWatch.set(completed.start(next: { [weak self] in self?.checkStill(fileId, data: $0) }))
    }

    private func checkStill(_ fileId: EngineMedia.Id, data: EngineMediaResource.ResourceData) {
        guard source?.play == false, let shown, shown.tint == nil, shown.file.fileId == fileId, let player, player.contents == nil else { return }
        traceMissingStill(shown.file, data: data)
        showStillFallback(shown.file, size: shown.size)
        let poll = Signal<Void, NoError>.single(()) |> delay(1.0, queue: .mainQueue()) |> restart |> take(30) |> deliverOnMainQueue
        stillWatch.set(poll.start(next: { [weak self] in self?.resolveStillFallback(fileId) }))
    }

    private func resolveStillFallback(_ fileId: EngineMedia.Id) {
        guard let shown, shown.file.fileId == fileId, stillFallback != nil, player?.contents != nil else { return }
        removeStillFallback()
        stillWatch.set(nil)
    }

    private func showStillFallback(_ file: TelegramMediaFile, size: CGSize) {
        guard let text = file.customEmojiText ?? file.stickerText, !text.isEmpty else { return }
        let glyph = stillFallback ?? SimpleLayer(), side = floor(size.height * 1.12)
        glyph.contents = editImageCanvasEmojiImage(text)
        glyph.frame = CGRect(x: floor((size.width - side) / 2), y: floor((size.height - side) / 2), width: side, height: side)
        if stillFallback == nil { slot.view.layer?.addSublayer(glyph) }
        stillFallback = glyph
        player?.isHidden = true
    }

    private func removeStillFallback() {
        stillFallback?.removeFromSuperlayer()
        stillFallback = nil
        player?.isHidden = false
    }

    private func traceMissingStill(_ file: TelegramMediaFile, data: EngineMediaResource.ResourceData) {
        #if DEBUG
        let head = EngineMediaBoxContent.read(path: data.storagePath, offset: 0, count: 16).map { $0.map { String(format: "%02x", $0) }.joined() } ?? "unreadable"
        let route: String = if file.mimeType == "image/webp" {
            "inline-layer(webp)"
        } else if file.isVideoSticker || file.fileName == "webm-preview" {
            "inline-layer(video)"
        } else { "inline-layer(lottie)" }
        let dimensions = file.dimensions.map { "\($0.width)x\($0.height)" } ?? "none"
        let line = "sticker still missing: resource=\(file.resource.id.stringRepresentation) mime=\(file.mimeType) fileName=\(file.fileName ?? "none") size=\(file.size.map { String($0) } ?? "none") stored=\(data.availableSize) dimensions=\(dimensions) animated=\(file.isAnimatedSticker) video=\(file.isVideoSticker) route=\(route) head=\(head) attempt=\(retriedStills.contains(file.fileId) ? 2 : 1)"
        if !NewsTraceMonitor.log(line) { NSLog("%@", line) }
        #endif
    }
}

private final class LoomPeerStatusMedia: LoomSlotControl {
    private let peerId: EnginePeer.Id
    private let left: Bool
    private let selected: Bool
    private weak var context: (any AppAccountContext)?
    private let badge: LoomPeerStatusBadge
    private var resolved = false
    private let disposable = MetaDisposable()

    var view: LoomPlatformView { badge.view }
    var nativeHost: LoomHost { view }

    init?(_ peerId: EnginePeer.Id, left: Bool, selected: Bool, context: any AppAccountContext) {
        guard let badge = LoomPeerStatusBadge(context: context.loomUI.context) else { return nil }
        self.peerId = peerId
        self.left = left
        self.selected = selected
        self.context = context
        self.badge = badge
    }

    deinit { disposable.dispose() }

    func updateSlot(_ element: any LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        if view.alphaValue != element.opacity { view.alphaValue = element.opacity }
        guard !resolved, view.superview != nil, let context else { return }
        resolved = true
        if let peer = screenPeer() {
            badge.set(peer, left: left, selected: selected, context: context)
        } else {
            disposable.set((context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { [weak self, weak context] peer in
                guard let self, let context, let peer else { return }
                self.badge.set(peer._asPeer(), left: self.left, selected: self.selected, context: context)
            }))
        }
    }

    private func screenPeer() -> EngineRawPeer? {
        var parent = view.superview
        while let current = parent {
            if current is LoomView { return (LoomScreenController.owner(of: current)?.images as? any LoomPeerAvatarSource)?.peer(peerId) }
            parent = current.superview
        }
        return nil
    }
}

final class LoomAudioObserver: APDelegate {
    private let update: (Value) -> Void
    private weak var controller: APController?
    private var last: LoomRecord?

    init(_ update: @escaping (Value) -> Void) { self.update = update }

    static func messageId(_ key: String) -> EngineMessage.Id? {
        let parts = key.split(separator: "_")
        guard parts.count == 3, let peer = Int64(parts[0]), let namespace = Int32(parts[1]), let id = Int32(parts[2]) else { return nil }
        return EngineMessage.Id(peerId: EnginePeer.Id(peer), namespace: namespace, id: id)
    }

    static func record(_ controller: APController?) -> LoomRecord {
        guard let song = controller?.currentSong else { return ["id": .string(""), "inlineId": .string(""), "playing": .bool(false)] }
        let (id, inlineId): (EngineMessage.Id?, Int64?) = switch song.stableId {
        case let .message(message): (message.id, nil)
        case let .id(value): (value.base as? EngineMessage.Id, value.base as? Int64)
        }
        let phase: String = switch song.state {
        case .waiting: "waiting"
        case .playing: "playing"
        case .paused: "paused"
        case .stoped: "stopped"
        case .fetching: "fetching"
        }
        return ["id": .string(id.map(LoomMediaImages.key) ?? ""), "inlineId": .string(inlineId.map { String($0) } ?? ""),
                "playing": .bool(phase == "playing"), "resource": .string(song.resource.id.stringRepresentation), "phase": .string(phase)]
    }

    func attach(_ controller: APController?) {
        if self.controller !== controller {
            self.controller?.remove(listener: self)
            self.controller = controller
            controller?.add(listener: self)
        }
        publish()
    }

    func playbackDidChange(for controller: APController, animated: Bool) { publish() }
    private func publish() {
        let value = LoomAudioObserver.record(controller)
        guard value != last else { return }
        last = value
        var timestamped = value
        timestamped["changedAt"] = .double(ProcessInfo.processInfo.systemUptime)
        update(.record(timestamped))
    }
}

public enum AppServiceLog {
    private struct Window {
        var start: TimeInterval
        var count = 0
        var suppressed = 0
    }

    private static let rateLock = NSLock(), pendingLock = NSLock()
    private static let limit = 30, period: TimeInterval = 60
    private static var windows: [String: Window] = [:]
    private static var pending: [(String, String)]? = []

    public static func write(_ tag: String, _ text: String) {
        pendingLock.lock()
        if let count = pending?.count {
            if count < 200 { pending?.append((tag, text)) }
            pendingLock.unlock()
            return
        }
        pendingLock.unlock()
        Logger.shared.log(tag, text)
    }

    public static func loggerReady() {
        pendingLock.lock()
        let items = pending
        pending = nil
        pendingLock.unlock()
        for (tag, text) in items ?? [] { Logger.shared.log(tag, text) }
    }

    public static func limited(_ tag: String) -> (String) -> Void {
        { text in logLimited(tag, text) }
    }

    private static func logLimited(_ tag: String, _ text: String) {
        let now = ProcessInfo.processInfo.systemUptime
        rateLock.lock()
        var window = windows[tag] ?? Window(start: now)
        var suppressedBefore = 0
        if now - window.start >= period {
            suppressedBefore = window.suppressed
            window = Window(start: now)
        }
        let allowed = window.count < limit
        if allowed { window.count += 1 } else { window.suppressed += 1 }
        windows[tag] = window
        rateLock.unlock()
        guard allowed else { return }
        if suppressedBefore > 0 {
            write(tag, "suppressed \(suppressedBefore) lines in the previous \(Int(period)) s")
        }
        write(tag, text)
    }
}
