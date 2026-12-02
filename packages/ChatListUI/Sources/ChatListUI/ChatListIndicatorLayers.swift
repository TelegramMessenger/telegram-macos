import Cocoa
import TGUIKit
import ShortPeerRow
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import LoomCore
import LoomUI

final class ChatListActivityLayer: LoomHostedLayer {
    static let prefix = "chatlist-activity:"

    private struct Animation {
        let path: CAAnimation?
        let opacity: CAAnimation?
    }

    private static let animations = Atomic<[Int: [Animation]]>(value: [:])

    let layer = CALayer()
    let playsMedia = true
    private let indicator = ChatActivityIndicatorLayer()
    private let savedMessages: Bool
    private var configured: (animation: ChatActivityAnimation, theme: ActivitiesTheme, size: CGSize, scale: CGFloat)?
    private weak var host: NSView?
    private var playable = false
    private lazy var keyObserver = WindowKeyObserver { [weak self] in self?.updatePlayback() }

    init(savedMessages: Bool) {
        self.savedMessages = savedMessages
        layer.isGeometryFlipped = true
        layer.addSublayer(indicator)
    }

    func hosted(in view: NSView?) {
        host = view
        updatePlayback()
    }

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        updatePlayback()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme _: LoomTheme) {
        guard let kind = Int(exactly: element.style.value), let animation = ChatActivityAnimation(rawValue: kind), animation != .none else { return }
        let selected = element.style.image.hasSuffix(":1")
        let colors = theme.colors
        let background: NSColor = selected && !savedMessages ? .clear : colors.background
        let style = ActivitiesTheme(textColor: selected ? theme.chatList.activitySelectedColor : colors.grayIcon, backgroundColor: background)
        if configured?.animation != animation || configured?.theme != style || configured?.size != size || configured?.scale != scale {
            configured = (animation, style, size, scale)
            indicator.frame = CGRect(origin: .zero, size: size)
            indicator.contentsScale = scale
            indicator.configure(animation, theme: style)
            startAnimating(animation)
        }
        updatePlayback()
    }

    private func startAnimating(_ kind: ChatActivityAnimation) {
        var shapes: [CAShapeLayer] = []
        func collect(_ layer: CALayer) {
            if let shape = layer as? CAShapeLayer { shapes.append(shape) }
            layer.sublayers?.forEach(collect)
        }
        collect(indicator)
        if let animations = Self.animations.with({ $0[kind.rawValue] }), animations.count == shapes.count {
            for (shape, animation) in zip(shapes, animations) {
                if let path = animation.path { shape.add(path, forKey: "path") }
                if let opacity = animation.opacity { shape.add(opacity, forKey: "opacity") }
            }
        } else {
            indicator.startAnimating()
            let animations = shapes.map { shape in
                let path = shape.animation(forKey: "path")?.copy() as? CAAnimation
                let opacity = shape.animation(forKey: "opacity")?.copy() as? CAAnimation
                path?.beginTime = 0
                opacity?.beginTime = 0
                return Animation(path: path, opacity: opacity)
            }
            _ = Self.animations.modify { cached in
                var cached = cached
                cached[kind.rawValue] = animations
                return cached
            }
        }
    }

    private func updatePlayback() {
        let window = host?.window
        keyObserver.observe(window)
        indicator.setTimelineFrozen(!(playable && WindowKeyObserver.isKey(window)))
    }
}

final class ChatListCallLayer: LoomHostedLayer {
    static let prefix = "chatlist-call:"

    let layer = CALayer()
    let playsMedia = true
    private struct BadgeRaster: Equatable {
        let size: CGSize
        let scale: CGFloat
        let foreground: NSColor
        let background: NSColor

        func makeImage() -> CGImage? {
            generateImage(size, contextGenerator: { size, context in
                let rect = CGRect(origin: .zero, size: size)
                context.clear(rect)
                context.setFillColor(background.cgColor)
                context.fillEllipse(in: rect)
                context.setFillColor(foreground.cgColor)
                context.fillEllipse(in: rect.insetBy(dx: 2, dy: 2))
            }, scale: scale)
        }
    }

    private static let bitmaps = Atomic<[(BadgeRaster, CGImage)]>(value: [])
    private static let waveformSize = CGSize(width: 10, height: 20)
    private static let waveformFrame = CGRect(origin: .zero, size: waveformSize)
    private static let restingWaveform = GCChatListIndicator.waveformPath(in: waveformFrame, stage: 8, progress: 0.5)
    private static let startingWaveform = GCChatListIndicator.waveformPath(in: waveformFrame, stage: 0, progress: 0)
    private static let waveformAnimation = GCChatListIndicator.waveformAnimation(in: waveformFrame)

    private let waveform = SimpleShapeLayer()
    private var raster: BadgeRaster?
    private var waveformColor: NSColor?
    private weak var host: NSView?
    private var playable = false
    private var waveformBounds = CGRect.zero
    private var animating = false
    private var windowVisible = false
    private weak var visibilityWindow: NSWindow?
    private let visibilityObservation = MetaDisposable()
    private lazy var keyObserver = WindowKeyObserver { [weak self] in self?.updatePlayback() }

    init() {
        layer.addSublayer(waveform)
    }

    deinit {
        visibilityObservation.dispose()
    }

    func hosted(in view: NSView?) {
        host = view
        updatePlayback()
    }

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        updatePlayback()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme _: LoomTheme) {
        let selected = element.style.value == 1
        let compact = element.style.image.hasSuffix(":compact")
        let palette = theme.colors
        let foreground = selected ? palette.underSelectedColor : palette.accent
        let backdrop = selected ? palette.accent : (compact ? palette.listBackground : palette.background)
        let animation = selected ? palette.accent : palette.underSelectedColor
        let sizeChanged = raster?.size != size
        let scaleChanged = raster?.scale != scale
        if sizeChanged {
            let waveformSize = Self.waveformSize
            waveform.frame = CGRect(x: (size.width - waveformSize.width) / 2, y: (size.height - waveformSize.height) / 2,
                                    width: waveformSize.width, height: waveformSize.height)
        }
        if scaleChanged {
            layer.contentsScale = scale
        }
        if sizeChanged || scaleChanged || raster?.foreground != foreground || raster?.background != backdrop {
            let raster = BadgeRaster(size: size, scale: scale, foreground: foreground, background: backdrop)
            self.raster = raster
            layer.contents = Self.bitmap(for: raster)
        }
        if waveformColor != animation {
            waveformColor = animation
            waveform.fillColor = animation.cgColor
        }
        updatePlayback()
    }

    private static func bitmap(for raster: BadgeRaster) -> CGImage? {
        if let cached = bitmaps.with({ cache in cache.first(where: { $0.0 == raster })?.1 }) {
            return cached
        }
        guard let image = raster.makeImage() else { return nil }
        _ = bitmaps.modify { cache in
            Array(cache.suffix(5)) + [(raster, image)]
        }
        return image
    }

    private func updatePlayback() {
        let window = host?.window
        keyObserver.observe(window)
        if visibilityWindow !== window {
            visibilityWindow = window
            windowVisible = window != nil
            visibilityObservation.set((window as? Window)?.visibility.start(next: { [weak self] visible in
                guard let self else { return }
                self.windowVisible = visible
                self.updatePlayback()
            }))
        }
        let bounds = waveform.bounds
        let animate = playable && windowVisible && !bounds.isEmpty && !TelegramUtilsHooks.shared.isLite(.animations)
        if waveformBounds != bounds || animate != animating {
            waveformBounds = bounds
            animating = animate
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            waveform.path = animate ? Self.startingWaveform : Self.restingWaveform
            if animate {
                waveform.add(Self.waveformAnimation, forKey: "path")
            } else {
                waveform.removeAnimation(forKey: "path")
            }
            CATransaction.commit()
        }
        waveform.setTimelineFrozen(!WindowKeyObserver.isKey(window))
    }
}
