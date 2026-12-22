import Foundation
import LoomAppKit
import LoomUI
import TelegramContext

public enum FeatureSceneEffectsHooks {
    public static var playConfettiProvider: (Window, Bool, Bool) -> Void = { _, _, _ in }

    public static func playConfetti(for window: Window, playEffect: Bool = false, stars: Bool = false) {
        playConfettiProvider(window, playEffect, stars)
    }

    public static func premiumStarSlot(frame: CGRect) -> LoomViewSlot? {
        LoomNativeSlots.slot("scene.premium.star", frame)
    }

    public static func reactionSlot(frame: CGRect, context: any AccountContextProtocol, fileId: Int64, onFinish: @escaping () -> Void = {}) -> LoomViewSlot? {
        LoomNativeSlots.slot("scene.reaction.effect", (frame, context, fileId, onFinish))
    }
}
