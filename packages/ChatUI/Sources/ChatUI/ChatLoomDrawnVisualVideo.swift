import Cocoa
import CoreText
import InAppSettings
import InlineStickerLayer
import InputView
import Localization
import LoomCore
import LoomUI
import Postbox
import Strings
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

extension ChatLoomVisualBubble {
    static let accessoryFont: CGFloat = 10
    static let accessoryControlSize: CGFloat = 28
    static let accessoryCompactControlSize: CGFloat = 10
    static let accessoryRingSize: CGFloat = 24
    static let accessoryBufferingSize: CGFloat = 10
    private static let downloadDigitShape = LoomShape.of(sorted: ["k", "t", "x", "y"])
    private static let downloadDigitMetrics: (advance: CGFloat, baseline: CGFloat) = {
        let font = NSFont.monospacedDigitSystemFont(ofSize: accessoryFont, weight: .regular)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "0", attributes: [.font: font]))
        let height = floor(CTFontGetAscent(font) + CTFontGetDescent(font))
        return (CTLineGetTypographicBounds(line, nil, nil, nil), height - 2 * floor(height * 0.12))
    }()

    static let sensitiveIcon: CGImage = TelegramThemeHooks.shared.image(.iconMediaSensitiveContent).precomposed(.white)

    static func accessoryText(file: TelegramMediaFile, status: MediaResourceStatus, player: MediaPlayerStatus?, maxWidth: CGFloat,
                              parent: Message, now: Double = CACurrentMediaTime()) -> String {
        switch status {
        case let .Fetching(_, progress), let .Paused(progress):
            let current = String.prettySized(with: Int(Float(file.elapsedSize) * progress), afterDot: 1, forceDecimal: true)
            var size = "\(current) / \(String.prettySized(with: file.elapsedSize))"
            if maxWidth < 150 || file.elapsedSize == 0 {
                size = "\(Int(progress * 100))%"
            }
            if file.isStreamable, parent.groupingKey == nil, maxWidth > 150,
               !parent.flags.contains(.Unsent), !parent.flags.contains(.Failed) {
                size = String.durationTransformed(elapsed: file.videoDuration) + ", \(size)"
            }
            return size
        case .Remote:
            var size = String.durationTransformed(elapsed: file.videoDuration)
            if file.isStreamable, parent.groupingKey == nil, maxWidth > 100 {
                size = size + ", " + String.prettySized(with: file.elapsedSize)
            }
            return size
        case .Local:
            if file.isVideo && file.isAnimated {
                return "GIF"
            }
            if let player, player.generationTimestamp > 0, player.duration > 0 {
                var timestamp = player.timestamp
                if case .playing = player.status {
                    timestamp += max(0.0, now - player.generationTimestamp) * player.baseRate
                }
                let remaining = max(0.0, min(player.duration, player.duration - timestamp))
                return String.durationTransformed(elapsed: Int(remaining))
            }
            return String.durationTransformed(elapsed: file.videoDuration)
        }
    }

    static func accessory(text: String, maxWidth: CGFloat, status: MediaResourceStatus?, isStreamable: Bool, isCompact: Bool,
                          isBuffering: Bool, scale: CGFloat) -> Accessory {
        let multiline = isStreamable && !isCompact
        let string = multiline ? text.components(separatedBy: ", ").joined(separator: "\n") : text
        let font = NSFont.normal(accessoryFont)
        let layout = TextViewLayout(.initialize(string: string, color: .white, font: font),
                                    maximumNumberOfLines: multiline ? 2 : 1, truncationType: .end, alwaysStaticItems: true)

        var downloadImage: CGImage?
        var ringValue: CGFloat?
        if let status, isStreamable {
            switch status {
            case .Remote:
                downloadImage = isCompact ? theme.icons.videoCompactFetching : theme.icons.streamingVideoDownload
            case .Local:
                break
            case let .Fetching(_, progress), let .Paused(progress):
                if isCompact {
                    downloadImage = theme.icons.compactStreamingFetchingCancel
                } else {
                    ringValue = CGFloat(progress)
                }
            }
        }
        let control = isCompact ? accessoryCompactControlSize : accessoryControlSize
        let hasControls = downloadImage != nil || ringValue != nil
        let leading = 6 + (hasControls ? control + 6 : 0)
        let trailing = 6 + (isBuffering ? accessoryBufferingSize + 4 : 0)
        let textWidth = max(1, maxWidth - leading - trailing)
        layout.measure(width: textWidth)
        let textSize = layout.layoutSize
        let width = min(leading + textSize.width + trailing, maxWidth)
        let height = hasControls && !isCompact ? 36 : textSize.height + 6
        let textOrigin = CGPoint(x: leading, y: round((height - textSize.height) / 2) + (scale == 2 ? 0.5 : 1))

        let downloadBox = CGRect(x: 6, y: round((height - control) / 2), width: control, height: control)
        let download = downloadImage.map { image in
            let size = image.backingSize
            return ChatLoomTextBubble.Check(image: image, frame: CGRect(x: downloadBox.midX - size.width / 2,
                                                                       y: downloadBox.midY - size.height / 2,
                                                                       width: size.width, height: size.height))
        }
        let ring = ringValue.map { _ in CGRect(x: 6, y: round((height - accessoryRingSize) / 2), width: accessoryRingSize, height: accessoryRingSize) }
        let buffering = isBuffering ? CGRect(x: width - accessoryBufferingSize - 7, y: round((height - accessoryBufferingSize) / 2),
                                             width: accessoryBufferingSize, height: accessoryBufferingSize) : nil
        let blur = theme.shouldBlurService && !TelegramUtilsHooks.shared.isLite(.blur)
        let caption: (layout: TextViewLayout, digits: [Value])
        switch status {
        case .Fetching?, .Paused?:
            caption = downloadCounter(layout: layout, width: textWidth, origin: textOrigin, multiline: multiline)
        default:
            caption = (layout, [])
        }
        return Accessory(frame: CGRect(origin: accessoryOrigin, size: CGSize(width: width, height: height)),
                         radius: isStreamable ? 8 : height / 2, blur: blur, color: blur ? theme.blurServiceColor : .blackTransparent,
                         text: caption.layout, textOrigin: textOrigin, download: download, downloadFrame: download == nil ? nil : downloadBox,
                         ring: ring, ringValue: ringValue ?? 0, buffering: buffering, digits: caption.digits)
    }

    private static func downloadCounter(layout: TextViewLayout, width: CGFloat, origin: CGPoint,
                                        multiline: Bool) -> (layout: TextViewLayout, digits: [Value]) {
        let string = layout.attributedString.string
        let start = string.range(of: multiline ? "\n" : ", ")?.upperBound ?? string.startIndex
        let amount = string[start...].prefix { $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }
        guard !amount.isEmpty else { return (layout, []) }
        let wholeDigits = amount.prefix { $0.isNumber }.count
        let lines = Array(zip(layout.lines, ChatLoomDrawnHostText.origins(layout, drawingSize: layout.layoutSize)))
        let masked = NSMutableAttributedString(attributedString: layout.attributedString)
        let number = ChatLoomDrawnRecord.number
        var digits: [Value] = []
        for (index, character) in zip(amount.indices, amount) where character.isNumber {
            let range = NSRange(index ..< string.index(after: index), in: string)
            guard let (line, point) = lines.first(where: { NSLocationInRange(range.location, $0.0.range) }) else { continue }
            let left = CTLineGetOffsetForStringIndex(line.line, range.location, nil)
            let right = CTLineGetOffsetForStringIndex(line.line, NSMaxRange(range), nil)
            guard right > left, point.x + right <= layout.layoutSize.width else { continue }
            let position = amount.distance(from: amount.startIndex, to: index) - wholeDigits
            let x = origin.x + point.x + (left + right - downloadDigitMetrics.advance) / 2
            let y = origin.y + point.y - downloadDigitMetrics.baseline
            digits.append(.record(LoomRecord(shape: downloadDigitShape, values: [
                .int(position), .string(String(character)), number(x), number(y)
            ])))
            masked.addAttribute(.foregroundColor, value: NSColor.clear, range: range)
        }
        guard !digits.isEmpty else { return (layout, []) }
        let staticText = TextViewLayout(masked, maximumNumberOfLines: multiline ? 2 : 1, truncationType: .end, alwaysStaticItems: true)
        staticText.measure(width: width)
        return (staticText, digits)
    }

    static func sensitive(in size: CGSize) -> Sensitive {
        let text = TextViewLayout(.initialize(string: L.chat.sensitiveContent, color: NSColor.white, font: .medium(.text)))
        text.measure(width: .greatestFiniteMagnitude)
        let icon = sensitiveIcon
        let iconSize = icon.backingSize
        let width = text.layoutSize.width + 25 + iconSize.width
        let frame = CGRect(x: round((size.width - width) / 2), y: round((size.height - sensitiveHeight) / 2), width: width, height: sensitiveHeight)
        let iconFrame = CGRect(x: 10, y: round((sensitiveHeight - iconSize.height) / 2), width: iconSize.width, height: iconSize.height)
        return Sensitive(frame: frame, icon: ChatLoomTextBubble.Check(image: icon, frame: iconFrame), text: text,
                         textOrigin: CGPoint(x: iconFrame.maxX + 5, y: round((sensitiveHeight - text.layoutSize.height) / 2)))
    }

    static func segments(_ layout: TextViewLayout) -> (parts: [(layout: TextViewLayout, origin: CGPoint)], emoji: (file: TelegramMediaFile, rect: CGRect))? {
        guard layout.embeddedItems.count == 1, let item = layout.embeddedItems.first,
              let sticker = item.value.base as? InlineStickerItem, case let .attribute(attribute) = sticker.source,
              let file = attribute.file else { return nil }
        let string = layout.attributedString
        let range = item.range
        guard range.location != NSNotFound, NSMaxRange(range) <= string.length else { return nil }
        var parts: [(layout: TextViewLayout, origin: CGPoint)] = []
        if range.location > 0 {
            let prefix = TextViewLayout(string.attributedSubstring(from: NSRange(location: 0, length: range.location)))
            prefix.measure(width: .greatestFiniteMagnitude)
            parts.append((prefix, .zero))
        }
        if NSMaxRange(range) < string.length {
            let suffix = TextViewLayout(string.attributedSubstring(from: NSRange(location: NSMaxRange(range), length: string.length - NSMaxRange(range))))
            suffix.measure(width: .greatestFiniteMagnitude)
            parts.append((suffix, CGPoint(x: item.rect.maxX, y: 0)))
        }
        return (parts, (file, item.rect))
    }

    static func playerFrame(file: TelegramMediaFile, size: CGSize, blur: Bool) -> CGRect {
        let dimensions = file.dimensions?.size ?? size
        let value = blur ? dimensions.aspectFitted(size) : size
        return CGRect(x: round((size.width - value.width) / 2), y: round((size.height - value.height) / 2), width: value.width, height: value.height)
    }
}

final class ChatLoomVisualPlayerConfig {
    enum Mode {
        case autoplay
        case live
    }

    let source: String
    let file: TelegramMediaFile
    let reference: FileMediaReference
    let postbox: Postbox
    let corners: ImageCorners
    let fill: Bool
    let protected: Bool
    let mode: Mode
    let lite: Bool

    var requiresHover: Bool {
        TelegramUtilsHooks.shared.isLite(mode == .autoplay && file.isVideo && file.isAnimated ? .gif : .video)
    }

    init(source: String, file: TelegramMediaFile, reference: FileMediaReference, postbox: Postbox, corners: ImageCorners, fill: Bool, protected: Bool,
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

final class ChatLoomVisualPlayerLayer: LoomHostedLayer {
    let layer: CALayer = SimpleLayer()
    private weak var store: ChatLoomVisualStore?
    private let source: String
    private var config: ChatLoomVisualPlayerConfig
    private var surface: MediaPlayerSurface?
    private var player: ChatVideoAutoplayPlayer?
    private var surfaceBounds: CGRect = .zero
    private var playerScheduled = false
    private static let playerDelay: TimeInterval = 0.15
    private let statusDisposable = MetaDisposable()
    private weak var hostView: NSView?
    private var visible = false
    private var playing = false
    private var livePlayed = false

    init(store: ChatLoomVisualStore, config: ChatLoomVisualPlayerConfig) {
        self.store = store
        self.source = config.source
        self.config = config
        store.track(self)
    }

    deinit {
        statusDisposable.dispose()
        player?.pause()
    }

    var playsMedia: Bool { true }

    var requiresHover: Bool { config.requiresHover }

    var isPlaying: Bool { config.mode == .autoplay ? playing : livePlayed }

    func placement(in view: NSView) -> (rect: CGRect, visible: CGRect)? {
        guard hostView === view, let root = view.layer, layer.superlayer != nil else { return nil }
        return (layer.convert(layer.bounds, to: root), view.visibleRect)
    }

    func hosted(in view: NSView?) {
        hostView = view
    }

    func setPlayable(_ playable: Bool) {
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

    private static func make(_ config: ChatLoomVisualPlayerConfig) -> (surface: MediaPlayerSurface, player: ChatVideoAutoplayPlayer) {
        let surface = MediaPlayerSurface()
        surface.preventsCapture = config.protected
        surface.corners = config.corners
        let player: ChatVideoAutoplayPlayer
        if config.mode == .autoplay, shouldUseChunkedVideoPlayer(file: config.reference.media) {
            player = ChatVideoChunkedAutoplayPlayer(postbox: config.postbox, fileReference: config.reference, volume: 0.0, surface: surface)
        } else {
            player = MediaPlayer(postbox: config.postbox, userLocation: config.reference.userLocation, userContentType: config.reference.userContentType,
                                 reference: config.reference.resourceReference(config.reference.media.resource), streamable: config.file.isStreamable,
                                 video: true, preferSoftwareDecoding: false, enableSound: false, volume: 0.0, fetchAutomatically: false)
        }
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

    private func attach(_ surface: MediaPlayerSurface, _ player: ChatVideoAutoplayPlayer) {
        layer.addSublayer(surface.layer)
        player.attachPlayerSurface(surface)
        let source = self.source
        let mode = config.mode
        statusDisposable.set((player.status |> deliverOnMainQueue).start(next: { [weak self] status in
            guard let self else { return }
            switch mode {
            case .autoplay:
                self.store?.playerChanged(source, status: status)
            case .live:
                switch status.status {
                case .playing:
                    self.showLive()
                case .paused:
                    self.hideLive(animated: true)
                case .buffering:
                    break
                }
            }
        }))
        playing = false
        livePlayed = false
        refreshPlayback()
    }

    private func showLive() {
        guard let layer = surface?.layer, layer.opacity != 1 else { return }
        layer.opacity = 1
    }

    private func hideLive(animated: Bool) {
        guard let layer = surface?.layer, layer.opacity != 0 else { return }
        layer.opacity = 0
        if animated {
            layer.animateAlpha(from: 1, to: 0, duration: 0.3)
        }
    }

    private var hovered: Bool {
        guard let view = hostView, let window = view.window, let root = view.layer, layer.superlayer != nil else { return false }
        let location = window.mouseLocationOutsideOfEventStream
        let point = view.convert(location, from: nil)
        guard view.visibleRect.contains(point), layer.convert(layer.bounds, to: root).contains(point),
              let hit = window.contentView?.hitTest(location) else { return false }
        return hit === view || hit.isDescendant(of: view)
    }

    func refreshPlayback() {
        let requiresHover = config.requiresHover
        let accept = visible && (!requiresHover || hovered)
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
            store?.playerPlaying(source, accept, requiresHover: requiresHover)
        case .live:
            if !accept {
                if livePlayed {
                    livePlayed = false
                    player.pause()
                    hideLive(animated: false)
                }
            } else if !livePlayed {
                livePlayed = true
                player.seek(timestamp: 0, play: true)
            }
        }
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        if let next = store?.playerConfig(source), next !== config {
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
