import Foundation
import SwiftSignalKit
import LoomUI; import FoundationUtils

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
    public private(set) var animation: LottieAnimation?
    public private(set) var currentState: LottiePlayerState = .initializing
    private let stateValue = ValuePromise<LottiePlayerState>(.initializing, ignoreRepeated: true)
    private var rendering: Rendering?
    private var outgoing: Rendering?

    public init(frame: CGRect) {
        layer.frame = frame
    }

    public var frameLayer: SimpleLayer? { rendering?.layer }
    public var currentFrame: Int32? { rendering?.context?.currentFrame }
    public var state: Signal<LottiePlayerState, NoError> { stateValue.get() }

    public func playAgain() {
        rendering?.context?.playAgain()
    }

    public func updateBackingScale(_ scale: Int) {
        guard let animation, animation.backingScale != scale else { return }
        let resized = animation.withUpdatedBackingScale(scale)
        if currentState == .finished {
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
            let image = frame.image
            lottieDispatchMain {
                guard let self, let next, self.rendering === next || self.outgoing === next else { return }
                next.layer.contents = image
                if self.rendering === next {
                    self.outgoing = nil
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
