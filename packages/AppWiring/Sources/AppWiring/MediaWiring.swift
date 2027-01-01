import ChatListUI
import Colors
import Foundation
import FoundationUtils
import ImageCanvasUI
import InputDataUI
import LocalAnimations
import LoomCore
import LoomUI
import LottiePlayer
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

    public var followsAncestorOpacity: Bool { hasOpacityKeyframes }
    public var onPlaybackEvent: ((Value) -> Void)? {
        didSet { (content as? LoomInlineLottieMedia)?.onPlaybackEvent = onPlaybackEvent }
    }

    fileprivate init(_ content: LoomMediaContent) {
        self.content = content
    }

    public static func menuFactory(_ context: (any AppAccountContext)?) -> LoomNativeControlFactory {
        { element, _ in context.flatMap { make(element, context: $0) } }
    }

    public static func make(_ element: any LoomMediaSlot, context: any AppAccountContext) -> LoomNativeControl? {
        let control = make(element.image, context: context)
        (control as? LoomMediaControl)?.hasOpacityKeyframes = element.animatesOpacity
        (control as? LoomFrameMedia)?.followsAncestorOpacity = element.animatesOpacity
        return control
    }

    private static func make(_ source: String, context: any AppAccountContext) -> LoomNativeControl? {
        guard let colon = source.firstIndex(of: ":") else { return nil }
        let kind = source[..<colon]
        let value = String(source[source.index(after: colon)...])
        switch kind {
        case "premiumVideo": return PremiumDemoPhone.giftMedia(source, context: context)
        case "lottie":
            return LoomMediaSource(source).flatMap { $0.isData ? LoomMediaControl(LoomInlineLottieMedia($0, context: context)) : nil }
        case "menuEmoji":
            guard let id = value.split(separator: ":").first.flatMap({ Int64($0) }) else { return nil }
            return LoomFrameMedia(context: context, emoji: id, menu: true)
        case "emoji": return Int64(value).flatMap { LoomFrameMedia(context: context, emoji: $0) }
        case "sticker": return LoomStickerSource(source).flatMap { _ in LoomFrameMedia(context: context) }
        case "peerStatus":
            let parts = value.split(separator: ":")
            guard let raw = parts.first.flatMap({ Int64($0) }) else { return nil }
            return LoomPeerStatusMedia(EnginePeer.Id(raw), left: parts.contains("left"), selected: parts.contains("selected"), context: context)
        default: return nil
        }
    }

    public func updateSlot(_ element: any LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        let tint = element.foreground.flatMap { PlatformColor(theme.color($0, default: "text")) }
        if let lottie = content as? LoomInlineLottieMedia, let source = LoomMediaSource(element.image) { lottie.updateData(source) }
        content.update(size: element.frame.size, tint: tint)
        hasOpacityKeyframes = element.animatesOpacity
        if view.alphaValue != element.opacity { view.alphaValue = element.opacity }
    }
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
    private struct DataPlayback: Equatable {
        let id: String
        let revision: Int
        let policy: LottiePlayPolicy
        let replay: String?
        let size: CGSize
        let scale = System.backingScale
    }

    private var dataSource: LoomMediaSource
    private var dataPlayer: LottieLayerPlayer?
    private var shownData: DataPlayback?
    var onPlaybackEvent: ((Value) -> Void)?

    init(_ source: LoomMediaSource, context: any AppAccountContext) {
        dataSource = source
        super.init(context: context)
    }

    func updateData(_ source: LoomMediaSource) {
        guard source.isData else { return }
        if source.payload == nil, let bytes = LoomMediaControl.bundledAnimations[source.name]?().flatMap({ try? Data(contentsOf: $0) }) ?? LocalAnimatedSticker(rawValue: source.name)?.data {
            LoomMediaData.register(bytes, id: source.name)
        }
        dataSource = source
        reloadData()
    }

    override func load(_ size: CGSize) {
        dataPlayer?.layer.removeFromSuperlayer()
        let player = LottieLayerPlayer(frame: size.bounds)
        slot.view.layer?.addSublayer(player.layer)
        dataPlayer = player
        shownData = nil
        reloadData()
    }

    private func reloadData() {
        let source = dataSource
        guard let player = dataPlayer else { return }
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

    override func playbackChanged() { reloadData() }
}

private final class LoomFrameMedia: LoomSlotControl, LoomNativePlaybackControl {
    private let screen: LoomEmbeddedScreen
    private var frames: FrameSourceRegistration?
    private var file: TelegramMediaFile?
    private var tint: PlatformColor?
    private let isEmoji: Bool
    let playsInBackgroundWindow: Bool
    var followsAncestorOpacity = false
    var view: LoomPlatformView { screen.platformView }
    var nativeHost: LoomHost { view }

    init?(context: any AppAccountContext, emoji: Int64? = nil, menu: Bool = false) {
        let frames = emoji.flatMap { EmojiFrames.register(fileId: $0, context: context)?.registration }
        guard emoji == nil || frames != nil, let entry = LoomScreenRegistry.entry("media.emoji", trust: .app) else { return nil }
        let images = LoomImagePipeline()
        let still = context.isLite(.emoji) || (menu && isLite(.menu_animations)) || Platform.current.accessibility.reduceMotion
        guard let screen = LoomEmbeddedScreen(entry.source, environment: context.loomUI, account: context, frame: .zero,
                                              state: ["asset": .string(frames?.key ?? ""), "menu": .bool(menu), "still": .bool(still)],
                                              images: images, prefetchImages: false, rendersInitially: false) else { return nil }
        self.frames = frames
        self.screen = screen
        isEmoji = emoji != nil
        playsInBackgroundWindow = menu
        screen.platformView.hitTestRegions = []
        images.register("stickerFallback") { [weak self] _, _, _, update in
            let emoji = self?.file.flatMap { $0.customEmojiText ?? $0.stickerText }
            update(emoji.flatMap(editImageCanvasEmojiImage), false)
            return nil
        }
    }

    func setPlayable(_ playable: Bool) { screen.platformView.publish("playing", .bool(playable)) }

    func updateSlot(_ element: any LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        view.alphaValue = element.opacity
        if playsInBackgroundWindow { screen.handle("hovered", [.bool(element.image.hasSuffix(":hot"))]) }
        guard !isEmoji, let context = screen.account as? any AppAccountContext else { return }
        let foreground = element.foreground.map { PlatformColor(theme.color($0, default: "text")) }
        guard let source = LoomStickerSource(element.image), let file = LoomStickerFiles.owner(of: view)?.file(id: source.fileId) else { return }
        let ink = source.tinted && !source.inline ? foreground : nil
        if self.file != file || tint != ink || frames == nil {
            self.file = file
            tint = ink
            frames = EmojiFrames.register(file: file, context: context, explicitColor: ink)?.registration
        }
        let size = element.frame.size
        screen.handle("showSticker", [.record([
            "key": .string(frames?.key ?? ""), "width": .double(size.width), "height": .double(size.height),
            "pixelWidth": file.dimensions.map { .integer($0.width) } ?? .null,
            "pixelHeight": file.dimensions.map { .integer($0.height) } ?? .null,
            "inline": .bool(source.inline), "once": .bool(source.once),
            "still": .bool(source.play == false || context.isLite(.stickers) || Platform.current.accessibility.reduceMotion),
            "fallback": .bool(source.play == false && !source.inline && !file.paintToText && ink == nil),
            "ink": ink.map { .string($0.loomSRGBHex(uppercase: true)) } ?? .null
        ])])
    }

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

private final class LoomPeerStatusMedia: LoomSlotControl {
    private let peerId: EnginePeer.Id
    private let left: Bool
    private let selected: Bool
    private let screen: LoomEmbeddedScreen
    private var resolved = false
    private var peer: EngineRawPeer?
    private var frames: EmojiFrameRegistration?
    private let disposable = MetaDisposable()

    var view: LoomPlatformView { screen.platformView }
    var nativeHost: LoomHost { view }

    init?(_ peerId: EnginePeer.Id, left: Bool, selected: Bool, context: any AppAccountContext) {
        guard let entry = LoomScreenRegistry.entry("peer.status.badge", trust: .app),
              let screen = LoomEmbeddedScreen(entry.source, environment: context.loomUI, account: context, frame: .zero,
                                              prefetchImages: false, rendersInitially: false) else { return nil }
        self.peerId = peerId
        self.left = left
        self.selected = selected
        self.screen = screen
        screen.platformView.hitTestRegions = []
        screen.platformView.pausesWhenInactive = true
    }

    deinit { disposable.dispose() }

    func updateSlot(_ element: any LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        if view.alphaValue != element.opacity { view.alphaValue = element.opacity }
        guard !resolved, view.superview != nil, let context = screen.account as? any AppAccountContext else { return }
        resolved = true
        if let peer = screenPeer() { show(peer, context: context) }
        disposable.set((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { [weak self, weak context] peer in
            guard let self, let context, let peer else { return }
            self.show(peer._asPeer(), context: context)
        }))
    }

    private func show(_ peer: EngineRawPeer, context: any AccountContextProtocol) {
        guard self.peer?.isEqual(peer) != true else { return }
        let nextId = left ? peer.verificationIconFileId : peer.emojiStatus?.fileId
        let oldId = left ? self.peer?.verificationIconFileId : self.peer?.emojiStatus?.fileId
        if nextId != oldId { frames = nextId.flatMap { EmojiFrames.register(fileId: $0, context: context) } }
        self.peer = peer
        var fields = LoomPeerRecord.marks(peer)
        fields[left ? "verificationKey" : "statusKey"] = frames.map { .string($0.key) }
        fields["still"] = .bool(context.isLite(.emoji) || Platform.current.accessibility.reduceMotion)
        fields["selected"] = .bool(selected)
        if case let .starGift(_, _, _, _, _, color, _, _, _)? = peer.emojiStatus?.content {
            fields["giftColor"] = .string(theme.contentFilter.apply(PlatformColor(UInt32(color))).loomSRGBHex(uppercase: true))
        }
        screen.handle("peerBadge", [.record(fields), .bool(left)])
    }

    private func screenPeer() -> EngineRawPeer? {
        var parent = view.superview
        while let current = parent {
            if current is any LoomPageView { return (LoomScreenController.owner(of: current)?.images as? any LoomPeerAvatarSource)?.peer(peerId) }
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
