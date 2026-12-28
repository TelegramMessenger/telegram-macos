import Foundation
import SwiftSignalKit
import LoomCore; import LoomUI; import FoundationUtils

public protocol LottieFramePlayback: AnyObject {
    var state: Signal<LottiePlayerState, NoError> { get }
}

extension LottiePlayerView: LottieFramePlayback {}

public final class LottieLayerPlayer: LottieFramePlayback {
    private final class Rendering {
        let layer: SimpleLayer
        var context: AnimationPlayerContext?

        init(size: CGSize) {
            layer = SimpleLayer(frame: CGRect(origin: .zero, size: size))
            layer.contentsGravity = .resize
        }

        func retire() {
            context = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.032) { [self] in
                layer.removeFromSuperlayer()
            }
        }

        deinit {
            layer.removeFromSuperlayer()
        }
    }

    public let layer = SimpleLayer()
    public var onFirstFrame: (() -> Void)?
    public private(set) var animation: LottieAnimation?
    public private(set) var currentState: LottiePlayerState = .initializing
    private let stateValue = ValuePromise<LottiePlayerState>(.initializing, ignoreRepeated: true)
    private var rendering: Rendering?
    private var outgoing: Rendering?

    public init(frame: CGRect) { layer.frame = frame }

    public var frameLayer: SimpleLayer? { rendering?.layer }
    public var currentFrame: Int32? { rendering?.context?.currentFrame }
    public var state: Signal<LottiePlayerState, NoError> { stateValue.get() }

    public func playAgain() { rendering?.context?.playAgain() }

    public func stop() { [rendering, outgoing].forEach { $0?.context = nil } }

    public func resize(_ size: CGSize) {
        layer.frame.size = size
        [rendering, outgoing].forEach { $0?.layer.frame = CGRect(origin: .zero, size: size) }
    }

    public func updateBackingScale(_ scale: Int) {
        guard let animation, animation.backingScale != scale else { return }
        var resized = animation.withUpdatedBackingScale(scale)
        if currentState == .finished {
            if resized.playPolicy == .toEnd(from: .max) { resized = resized.withUpdatedPolicy(.toEnd(from: .max)) }
            resized.onFinish = nil
            resized.triggerOn = nil
        }
        set(resized, saveContext: true)
    }

    public func set(_ animation: LottieAnimation?, reset: Bool = false, saveContext: Bool = false, animated: Bool = false) {
        assert(Thread.isMainThread)
        if !reset, let animation, self.animation == animation { return }
        self.animation = animation
        guard let animation, animation.playPolicy != .framesCount(0) else {
            rendering?.retire()
            rendering = nil
            outgoing = nil
            return
        }

        let next = Rendering(size: layer.bounds.size)
        if animated { next.layer.animateAlpha(from: 0, to: 1, duration: 0.2) }
        layer.addSublayer(next.layer)
        outgoing?.retire()
        if !saveContext { rendering?.retire() }
        outgoing = saveContext ? rendering : nil
        rendering = next
        updateState(.initializing)

        next.context = AnimationPlayerContext(animation, displayFrame: { [weak self, weak next] frame, _ in
            guard let image = frame.image else { return }
            lottieDispatchMain {
                guard let self, let next, self.rendering === next || self.outgoing === next else { return }
                let first = next.layer.contents == nil
                next.layer.contents = image
                if self.rendering === next {
                    self.outgoing = nil
                    if first { self.onFirstFrame?() }
                }
            }
        }, release: {}, updateState: { [weak self, weak next] state in
            guard let self, let next, self.rendering === next else { return }
            switch state {
            case .playing, .stoped, .finished, .failed:
                self.outgoing = nil
            case .initializing:
                break
            }
            self.updateState(state)
        })
    }

    private func updateState(_ state: LottiePlayerState) {
        currentState = state
        stateValue.set(state)
    }
}

public final class LottieLoomLayer: LoomSlotLayer {
    public let playsMedia = true
    private let player = LottieLayerPlayer(frame: .zero)
    private let name: String
    private let data: Data
    private let policy: LottiePlayPolicy
    private let colors: () -> [LottieColor]
    private var shown: (size: CGSize, scale: CGFloat, colors: [LottieColor]) = (.zero, 0, [])
    private var playable = false { didSet { if playable != oldValue { play() } } }

    public var nativeContent: LoomHostLayer { player.layer }

    public convenience init(name: String, data: Data, loops: Bool, colors: @escaping () -> [LottieColor]) {
        self.init(name: name, data: data, playPolicy: loops ? .loop : .onceEnd, colors: colors)
    }

    public init(name: String, data: Data, playPolicy: LottiePlayPolicy, colors: @escaping () -> [LottieColor]) {
        (self.name, self.data, self.policy, self.colors) = (name, data, playPolicy, colors)
    }

    public func updateSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        let next = (size: size, scale: scale, colors: colors())
        guard next != shown else { return }
        shown = next
        play()
    }

    public func setPlayable(_ playable: Bool) { self.playable = playable }

    private func play() {
        guard playable, shown.size.width > 0, shown.size.height > 0, shown.scale > 0 else { return player.stop() }
        player.layer.bounds.size = shown.size
        player.set(LottieAnimation(compressed: data, key: .init(key: .bundle(name), size: shown.size, backingScale: shown.scale.animationScale, fitzModifier: nil), playPolicy: policy, colors: shown.colors), reset: true, saveContext: true)
    }
}
