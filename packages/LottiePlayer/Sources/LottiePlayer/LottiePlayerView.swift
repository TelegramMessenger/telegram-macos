#if canImport(QuartzCore)
import Foundation
import FoundationUtils
import LoomCore
import LoomUI
import SwiftSignalKit

open class LottiePlayerView: LoomHostView {
    private let player = LottieLayerPlayer(frame: .zero)
    public var currentState: LottiePlayerState { player.currentState }
    public var currentFrame: Int32? { player.currentFrame }
    public var state: Signal<LottiePlayerState, NoError> { player.state }

    public static func registerAnimationSlot() {
        LoomNativeSlots.register("lottie.once") { (input: (String, Data, NSSize, Bool)) in
            let (name, data, size, still) = input
            let player = LottiePlayerView(frame: NSRect(origin: .zero, size: size))
            player.userInteractionEnabled = false
            player.setAccessibilityElement(false)
            player.set(LottieAnimation(compressed: data, key: .init(key: .bundle(name), size: size), cachePurpose: .none, playPolicy: still ? .framesCount(1) : .onceEnd))
            return LoomViewSlot(player)
        }
    }

    public override var isFlipped: Bool { true }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        player.resize(newSize)
    }

    public override func viewDidChangeBackingProperties() { player.updateBackingScale(Int(backingScaleFactor)) }

    public func playAgain() { player.playAgain() }

    public func set(_ animation: LottieAnimation?, reset: Bool = false) {
        if player.layer.superlayer == nil {
            player.resize(frame.size)
            layer?.addSublayer(player.layer)
        }
        player.set(animation, reset: reset)
    }
}
#endif
