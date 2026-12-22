import SceneKit
import LoomAppKit
import LoomUI
import TelegramContext

public enum FeatureSceneEffectsHooks {
    public static var playConfettiProvider: (Window, Bool, Bool) -> Void = { _, _, _ in }
    public static var makePremiumStarSceneViewProvider: (NSRect) -> (SCNView, SCNSceneRendererDelegate)? = { _ in nil }

    public static func playConfetti(for window: Window, playEffect: Bool = false, stars: Bool = false) {
        playConfettiProvider(window, playEffect, stars)
    }

    public static func makePremiumStarSceneView(frame: NSRect) -> (SCNView, SCNSceneRendererDelegate)? {
        makePremiumStarSceneViewProvider(frame)
    }

    public static func reactionSlot(frame: NSRect, context: any AccountContextProtocol, fileId: Int64, onFinish: @escaping () -> Void = {}) -> LoomViewSlot? {
        LoomNativeSlots.slot("scene.reaction.effect", (frame, context, fileId, onFinish))
    }
}
