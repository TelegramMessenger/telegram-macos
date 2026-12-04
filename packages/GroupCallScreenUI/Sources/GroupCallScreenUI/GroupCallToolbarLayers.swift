import Cocoa
import Foundation
import LocalAnimations
import LoomCore
import LoomUI
import SwiftSignalKit
import TGUIKit
import TelegramCallsCore
import TelegramMedia

enum GroupCallToolbarLayerName {
    static let speak = "gcSpeakIcon"
    static let titleSpeaking = "gcTitleSpeaking"
    static let actionPrefix = "gcCallAction:"
}

private final class GroupCallFrameLayer: CALayer {
    override func action(forKey event: String) -> CAAction? {
        NSNull()
    }
}

final class GroupCallLottieSurface {
    let layer: CALayer
    private let inset: CGFloat
    private var frameLayer: GroupCallFrameLayer?
    private var context: AnimationPlayerContext?
    private var current: LottieAnimation?
    private var finished = false
    private var ignoresFrame = false
    private var size: CGSize = .zero
    private(set) var scale: Int = Int(System.backingScale)

    init(inset: CGFloat) {
        self.inset = inset
        self.layer = GroupCallFrameLayer()
    }

    var currentFrame: Int32? {
        ignoresFrame ? nil : context?.currentFrame
    }

    func ignoreCachedFrame() {
        ignoresFrame = true
    }

    func update(size: CGSize, scale: CGFloat) {
        self.size = size
        if let frameLayer {
            frameLayer.frame = contentFrame
        }
        let backing = max(1, Int(scale))
        guard backing != self.scale else { return }
        self.scale = backing
        guard let current, current.backingScale != backing else { return }
        let rescaled = current.withUpdatedBackingScale(backing)
        if finished {
            rescaled.onFinish = nil
            rescaled.triggerOn = nil
        }
        start(rescaled, animated: false)
    }

    func set(_ animation: LottieAnimation?, animated: Bool = false) {
        ignoresFrame = false
        guard let animation else {
            retire(frameLayer, animated: animated)
            frameLayer = nil
            context = nil
            current = nil
            return
        }
        if case .framesCount(0) = animation.playPolicy {
            return
        }
        guard current != animation else { return }
        start(animation, animated: animated)
    }

    private var contentFrame: CGRect {
        let width = size.width - inset * 2
        let height = size.height - inset * 2
        guard width > 0, height > 0 else { return .zero }
        return CGRect(x: inset, y: inset, width: width, height: height)
    }

    private func start(_ animation: LottieAnimation, animated: Bool) {
        let previous = frameLayer
        let next = GroupCallFrameLayer()
        next.contentsGravity = .resize
        next.frame = contentFrame
        layer.addSublayer(next)
        frameLayer = next
        if animated {
            next.animateAlpha(from: 0, to: 1, duration: 0.2)
        }
        current = animation
        finished = false
        context = AnimationPlayerContext(animation, displayFrame: { frame, _ in
            let image = frame.image
            DispatchQueue.main.async { [weak next] in
                next?.contents = image
            }
        }, release: {}, updateState: { [weak self, weak next] state in
            guard let self, let next, self.frameLayer === next else { return }
            self.finished = state == .finished
        })
        retire(previous, animated: animated)
    }

    private func retire(_ old: CALayer?, animated: Bool) {
        guard let old else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.032) { [weak old] in
            guard let old else { return }
            if animated {
                old.animateAlpha(from: 1, to: 0, duration: 0.2, removeOnCompletion: false, completion: { [weak old] _ in
                    old?.removeFromSuperlayer()
                })
            } else {
                old.removeFromSuperlayer()
            }
        }
    }
}

final class GroupCallSpeakIconLayer: LoomHostedLayer {
    static let renderSize = CGSize(width: 120, height: 120)

    private let surface = GroupCallLottieSurface(inset: 10)
    private var previous: GroupCallSpeakSnapshot?
    private var wave: LocalAnimatedSticker?

    var layer: CALayer {
        surface.layer
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        surface.update(size: size, scale: scale)
    }

    func sync(_ state: GroupCallUIState) {
        let snapshot = GroupCallSpeakSnapshot(state: state.state, isStream: state.isStream, isFullScreen: state.windowIsFullscreen, isMuted: state.isMuted)
        defer { previous = snapshot }
        guard let previous else {
            apply(GroupCallSpeakAnimation.initial(snapshot))
            return
        }
        if let step = GroupCallSpeakAnimation.transition(from: previous, to: snapshot) {
            apply(step)
        }
    }

    func playRaiseHand() {
        let pick = GroupCallSpeakAnimation.raiseHand(
            current: wave,
            currentFrame: surface.currentFrame,
            nextIndex: { Int.random(in: 0 ... 6) },
            nextPercent: { Int.random(in: 0 ..< 100) }
        )
        let key = "\(arc4random())"
        guard let animation = makeAnimation(pick.animation, key: key, policy: .toStart(from: pick.startFrame)) else { return }
        animation.onFinish = { [weak self] in
            self?.wave = nil
            self?.surface.ignoreCachedFrame()
        }
        wave = pick.animation
        surface.set(animation)
    }

    private func apply(_ step: GroupCallSpeakStep) {
        switch step.kind {
        case .firstFrame:
            if let animation = makeAnimation(step.animation, key: step.animation.rawValue, policy: .framesCount(1)) {
                surface.set(animation)
            }
        case .lastFrame:
            if let animation = makeAnimation(step.animation, key: step.animation.rawValue, policy: .toEnd(from: .max)) {
                surface.set(animation)
            }
        case .play:
            let playback = GroupCallSpeakAnimation.changePlayback(step.animation, current: wave, currentFrame: surface.currentFrame)
            if let animation = makeAnimation(step.animation, key: step.animation.rawValue, policy: playback.policy) {
                surface.set(animation, animated: playback.crossfades)
            }
        }
    }

    private func makeAnimation(_ sticker: LocalAnimatedSticker, key: String, policy: LottiePlayPolicy) -> LottieAnimation? {
        guard let data = sticker.data else { return nil }
        return LottieAnimation(
            compressed: data,
            key: .init(key: .bundle(key), size: Self.renderSize, backingScale: surface.scale),
            cachePurpose: .none,
            playPolicy: policy,
            maximumFps: 60,
            colors: [.init(keyPath: "", color: NSColor(0xffffff))],
            runOnQueue: .mainQueue()
        )
    }
}

final class GroupCallActionIconLayer: LoomHostedLayer {
    static let renderSize = CGSize(width: 48, height: 48)

    let icon: GroupCallActionIcon
    private let surface = GroupCallLottieSurface(inset: 0)
    private var sticker: LocalAnimatedSticker?

    init(icon: GroupCallActionIcon) {
        self.icon = icon
    }

    var layer: CALayer {
        surface.layer
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        surface.update(size: size, scale: scale)
    }

    func sync(_ state: GroupCallUIState, animated: Bool) {
        let next = icon.animation(hasVideo: state.hasVideo, hasScreencast: state.hasScreencast)
        guard next != sticker, let data = next.data else { return }
        let policy = GroupCallActionIcon.playback(current: sticker, animated: animated)
        sticker = next
        surface.set(LottieAnimation(
            compressed: data,
            key: .init(key: .bundle(next.rawValue), size: Self.renderSize, backingScale: surface.scale),
            type: .lottie,
            cachePurpose: .none,
            playPolicy: policy,
            colors: [.init(keyPath: "", color: .white)],
            runOnQueue: .mainQueue()
        ))
    }
}

final class GroupCallTitleSpeakingLayer: LoomHostedLayer {
    static let animationKey = "contents"
    static let duration: CFTimeInterval = 0.7
    private static let defaultImages: [CGImage] = GroupCallTheme.titleSpeakingAnimation

    private let images: [CGImage]
    private let content = GroupCallFrameLayer()

    var layer: CALayer {
        content
    }

    init(images: [CGImage]? = nil) {
        self.images = images ?? Self.defaultImages
        content.contentsGravity = .resizeAspect
        content.contents = self.images.first
        attachAnimation()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        content.contentsScale = scale
        restoreAnimation()
    }

    func restoreAnimation() {
        if content.animation(forKey: Self.animationKey) == nil {
            attachAnimation()
        }
    }

    private func attachAnimation() {
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = images
        animation.duration = Self.duration
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        content.add(animation, forKey: Self.animationKey)
    }
}
