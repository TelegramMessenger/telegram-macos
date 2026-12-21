import InlineStickerLayer
import ChatCore
import Cocoa
import CoreText
import InputDataUI
import InputTextView
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import LoomAppKit; import FoundationUtils; import Colors
import ChatModeTypes

extension MediaPlayerSurface {
    func applyPlaybackVisibility(_ status: MediaPlayerPlaybackStatus) {
        switch status {
        case .playing:
            setPlaybackVisible(true)
        case .paused:
            setPlaybackVisible(false, animateHide: true)
        case .buffering:
            break
        }
    }

    func setPlaybackVisible(_ visible: Bool, animateHide: Bool = false) {
        let opacity: Float = visible ? 1 : 0
        guard layer.opacity != opacity else { return }
        if !visible, animateHide {
            LoomHostMotion.host.play("fade", [.double(1), .double(0), .double(0.3)], [.play("fade", on: layer)])
        }
        layer.opacity = opacity
    }
}

extension CALayer {
    func containsVisiblePointer(in view: NSView?) -> Bool {
        guard let view, let window = view.window, let root = view.layer, superlayer != nil else { return false }
        let location = window.mouseLocationOutsideOfEventStream
        let point = view.convert(location, from: nil)
        guard view.visibleRect.contains(point), convert(bounds, to: root).contains(point),
              let hit = window.contentView?.hitTest(location) else { return false }
        return hit === view || hit.isDescendant(of: view)
    }
}

extension ChatLoomVisualBubble {
    private static let accessoryLayout = ChatPresentationDocument("chat.history.video-accessory", bundle: ChatDrawnRowsBundle.bundle)
    public static let accessoryFont: CGFloat = 10
    private static let downloadDigitShape = LoomShape.of(sorted: ["k", "t", "x", "y"])
    private static func downloadDigitMetrics(_ font: NSFont) -> (advance: CGFloat, baseline: CGFloat) {
        let digit = ChatTextSpans("0", color: .white, font: font).singleLine
        return (digit?.lineGeometry.first?.width ?? 0, LoomTextBaseline.first(font))
    }

    public static let sensitiveIcon: CGImage = TelegramThemeHooks.shared.image(.iconMediaSensitiveContent).precomposed(.white)

    static func accessory(file: TelegramMediaFile, parent: Message, status: MediaResourceStatus, width: CGFloat,
                          controls: Bool, compact: Bool, player: MediaPlayerStatus? = nil, buffering: Bool = false) -> Accessory? {
        let facts: Value = ["width": .double(width), "controls": .bool(controls), "compact": .bool(compact), "buffering": .bool(buffering),
                            "duration": .double(Double(file.videoDuration)), "animated": .bool(file.isVideo && file.isAnimated),
                            "streamable": .bool(file.isStreamable), "bytes": .int(Int(file.elapsedSize))]
        let playback: Value = player.map { player in
            let playing: Bool
            if case .playing = player.status { playing = true } else { playing = false }
            return ["generated": .double(player.generationTimestamp), "now": .double(CACurrentMediaTime()), "playing": .bool(playing),
                    "duration": .double(player.duration), "timestamp": .double(player.timestamp), "rate": .double(Double(player.baseRate))]
        } ?? .null
        let transfer = ChatLoomDrawnAudioLive.transferFacts(status, message: parent)
        guard case let .record(m)? = accessoryLayout.value("measure", [facts, transfer, playback], slot: "layout"),
              let string = m["text"]?.asString, let width = m["limit"]?.asFiniteDouble else { return nil }
        let image: CGImage?
        switch m["control"]?.asString {
        case "cancel": image = theme.icons[.compactStreamingFetchingCancel]
        case "compact": image = theme.icons[.videoCompactFetching]
        case "download": image = theme.icons[.streamingVideoDownload]
        default: image = nil
        }
        let multiline = m["multiline"]?.isTruthy == true
        let font = NSFont.normal(accessoryFont)
        let label = TelegramTextLayout(LoomCoreTextBackend.Label(string, font: font, color: .white), width: width, lineLimit: multiline ? 2 : 1).selectable(alwaysStaticItems: true)
        let size = ChatHistoryStatus.size
        guard case let .record(plan)? = accessoryLayout.value("place", [.record(m), size(label.layoutSize), size(image?.backingSize), .double(System.backingScale)], slot: "layout"),
              let point = ChatLoomDrawnSeparatorLayout.point(plan["text"]) else { return nil }
        let frame = ChatLoomDrawnSeparatorLayout.frame
        let caption = m["counter"]?.isTruthy == true
            ? downloadCounter(layout: label, string: string, font: font, width: width, origin: point, multiline: multiline)
            : (layout: label, digits: [Value]())
        let blur = theme.shouldBlurService && !TelegramUtilsHooks.shared.isLite(.blur)
        return Accessory(frame: plan.frame("frame"), radius: plan.dimension("radius"), blur: blur, color: blur ? theme.blurServiceColor : .blackTransparent,
                         text: caption.layout, textOrigin: point, download: image.map { .init(image: $0, frame: plan.frame("icon")) },
                         downloadFrame: frame(plan["button"]), ring: frame(plan["ring"]), ringValue: m["progress"]?.asFiniteDouble ?? 0,
                         buffering: frame(plan["buffer"]), digits: caption.digits)
    }

    private static func downloadCounter(layout: TelegramTextLayout, string: String, font: NSFont, width: CGFloat, origin: CGPoint,
                                        multiline: Bool) -> (layout: TelegramTextLayout, digits: [Value]) {
        let start = string.range(of: multiline ? "\n" : ", ")?.upperBound ?? string.startIndex
        let amount = string[start...].prefix { $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }
        guard !amount.isEmpty else { return (layout, []) }
        let wholeDigits = amount.prefix { $0.isNumber }.count
        let lines = Array(zip(layout.lines, layout.drawnOrigins))
        var masked: [NSRange] = []
        let number = ChatLoomDrawnRecord.number
        let metrics = downloadDigitMetrics(.digits(accessoryFont))
        var digits: [Value] = []
        for (index, character) in zip(amount.indices, amount) where character.isNumber {
            let range = NSRange(index ..< string.index(after: index), in: string)
            guard let (line, point) = lines.first(where: { NSLocationInRange(range.location, $0.0.range) }) else { continue }
            let left = CTLineGetOffsetForStringIndex(line.line, range.location, nil)
            let right = CTLineGetOffsetForStringIndex(line.line, NSMaxRange(range), nil)
            guard right > left, point.x + right <= layout.layoutSize.width else { continue }
            let position = amount.distance(from: amount.startIndex, to: index) - wholeDigits
            let x = origin.x + point.x + (left + right - metrics.advance) / 2
            let y = origin.y + point.y - metrics.baseline
            digits.append(.record(LoomRecord(shape: downloadDigitShape, values: [
                .int(position), .string(String(character)), number(x), number(y)
            ])))
            masked.append(range)
        }
        guard !digits.isEmpty else { return (layout, []) }
        let source = string as NSString
        var spans: [LoomCoreTextBackend.Label.Span] = []
        var cursor = 0
        for range in masked {
            spans.append(.init(source.substring(with: NSRange(location: cursor, length: range.location - cursor)), font: font, color: .white))
            spans.append(.init(source.substring(with: range), font: font, color: .clear))
            cursor = NSMaxRange(range)
        }
        spans.append(.init(source.substring(from: cursor), font: font, color: .white))
        let staticText = TelegramTextLayout(LoomCoreTextBackend.Label(spans: spans), width: width, lineLimit: multiline ? 2 : 1).selectable(alwaysStaticItems: true)
        return (staticText, digits)
    }

    public static func sensitive(in size: CGSize) -> Sensitive {
        let text = TelegramTextLayout(LoomCoreTextBackend.Label(L.chat.sensitiveContent, font: .medium(.text), color: NSColor.white))
        let icon = sensitiveIcon
        let pill = ChatLoomDrawnWebpageMedia.sensitivePill(in: size, textSize: text.layoutSize, iconSize: icon.backingSize)
        return Sensitive(frame: pill.frame, icon: ChatLoomTextBubble.Check(image: icon, frame: pill.icon), text: text, textOrigin: pill.text)
    }

    public static func playerFrame(file: TelegramMediaFile, size: CGSize, blur: Bool) -> CGRect {
        let dimensions = file.dimensions?.size ?? size
        let value = blur ? dimensions.aspectFitted(size) : size
        return CGRect(x: round((size.width - value.width) / 2), y: round((size.height - value.height) / 2), width: value.width, height: value.height)
    }
}

public final class ChatLoomVisualPlayerConfig {
    public enum Mode {
        case autoplay
        case live
    }

    public let source: String
    public let file: TelegramMediaFile
    public let reference: FileMediaReference
    public let postbox: Postbox
    public let corners: LoomImageOptions
    public let fill: Bool
    public let protected: Bool
    public let mode: Mode
    public let lite: Bool

    public var requiresHover: Bool {
        TelegramUtilsHooks.shared.isLite(mode == .autoplay && file.isVideo && file.isAnimated ? .gif : .video)
    }

    public init(source: String, file: TelegramMediaFile, reference: FileMediaReference, postbox: Postbox, corners: LoomImageOptions, fill: Bool, protected: Bool,
         mode: Mode = .autoplay, lite: Bool = false) {
        self.source = source
        self.file = file
        self.reference = reference
        self.postbox = postbox
        self.corners = corners
        self.fill = fill
        self.protected = protected
        self.mode = mode
        self.lite = lite
    }
}

public final class ChatLoomVisualPlayerLayer: LoomHostedLayer {
    public let layer: CALayer = SimpleLayer()
    private weak var store: ChatLoomVisualStore?
    private var config: ChatLoomVisualPlayerConfig
    private var surface: MediaPlayerSurface?
    private var player: (any ChatDrawnVideoAutoplayPlayer)?
    private var surfaceBounds: CGRect = .zero
    private var playerScheduled = false
    private static let playerDelay: TimeInterval = 0.15
    private let statusDisposable = MetaDisposable()
    private weak var hostView: NSView?
    private var visible = false
    private var playing = false
    private var livePlayed = false

    public init(store: ChatLoomVisualStore, config: ChatLoomVisualPlayerConfig) {
        self.store = store
        self.config = config
        store.track(self)
    }

    deinit {
        statusDisposable.dispose()
        player?.pause()
    }

    public var playsMedia: Bool { true }

    public var requiresHover: Bool { config.requiresHover }


    public func hosted(in view: NSView?) {
        hostView = view
    }

    public func setPlayable(_ playable: Bool) {
        visible = playable
        if playable, player == nil, !config.requiresHover {
            schedulePlayer()
            return
        }
        refreshPlayback()
    }

    private func schedulePlayer() {
        guard !playerScheduled else { return }
        playerScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.playerDelay) { [weak self] in
            guard let self else { return }
            self.playerScheduled = false
            guard self.visible, self.player == nil else { return }
            self.makePlayer()
        }
    }

    private func makePlayer() {
        let made = Self.make(config)
        if surfaceBounds != .zero { made.surface.bounds = surfaceBounds }
        surface = made.surface
        player = made.player
        attach(made.surface, made.player)
    }

    private static func make(_ config: ChatLoomVisualPlayerConfig) -> (surface: MediaPlayerSurface, player: any ChatDrawnVideoAutoplayPlayer) {
        let surface = MediaPlayerSurface()
        surface.preventsCapture = config.protected
        surface.corners = config.corners
        let player = ChatDrawnRowsHooks.shared.makeVideoAutoplayPlayer(config, surface)
        switch config.mode {
        case .autoplay:
            player.setActionAtEnd(.loop(nil))
            surface.setVideoLayerGravity(config.fill ? .resizeAspectFill : .resize)
        case .live:
            player.setActionAtEnd(.stop)
            surface.setVideoLayerGravity(.resizeAspectFill)
            surface.layer.opacity = 0
        }
        return (surface, player)
    }

    private func attach(_ surface: MediaPlayerSurface, _ player: any ChatDrawnVideoAutoplayPlayer) {
        layer.addSublayer(surface.layer)
        player.attachPlayerSurface(surface)
        let source = config.source
        let mode = config.mode
        statusDisposable.set((player.status |> deliverOnMainQueue).start(next: { [weak self] status in
            guard let self else { return }
            switch mode {
            case .autoplay:
                self.store?.playerChanged(source, status: status)
            case .live:
                self.surface?.applyPlaybackVisibility(status.status)
            }
        }))
        playing = false
        livePlayed = false
        refreshPlayback()
    }

    public func refreshPlayback() {
        let requiresHover = config.requiresHover
        let accept = visible && (!requiresHover || layer.containsVisiblePointer(in: hostView))
        guard let player else {
            if accept, requiresHover { makePlayer() }
            return
        }
        switch config.mode {
        case .autoplay:
            guard accept != playing || requiresHover != config.lite else { return }
            if accept != playing {
                playing = accept
                if accept {
                    player.play()
                } else {
                    player.pause()
                }
            }
            store?.playerPlaying(config.source, accept, requiresHover: requiresHover)
        case .live:
            if !accept {
                if livePlayed {
                    livePlayed = false
                    player.pause()
                    surface?.setPlaybackVisible(false)
                }
            } else if !livePlayed {
                livePlayed = true
                player.seek(timestamp: 0, play: true)
            }
        }
    }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        if let next = store?.playerConfig(config.source), next !== config {
            if next.file.fileId != config.file.fileId || next.fill != config.fill || next.mode != config.mode {
                let existed = player != nil
                player?.pause()
                surface?.layer.removeFromSuperlayer()
                config = next
                player = nil
                surface = nil
                if existed { makePlayer() }
            } else {
                config = next
                surface?.corners = next.corners
                surface?.preventsCapture = next.protected
            }
        }
        let bounds = CGRect(origin: .zero, size: size)
        surfaceBounds = bounds
        if let surface, surface.bounds != bounds { surface.bounds = bounds }
        refreshPlayback()
    }
}
