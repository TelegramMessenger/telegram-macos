import SceneKit
import LoomAppKit
import LoomUI
import TelegramContext
import TelegramCore

public enum FeatureSceneEffectsHooks {
    public static var playConfettiProvider: (Window, Bool, Bool) -> Void = { _, _, _ in }
    public static var makePremiumStarSceneViewProvider: (NSRect) -> (SCNView, SCNSceneRendererDelegate)? = { _ in nil }
    public static var makeCustomReactionEffectViewProvider: (NSRect, any AccountContextProtocol, Int64, TelegramMediaFile?, @escaping () -> Void) -> LoomView? = { _, _, _, _, _ in nil }

    public static func playConfetti(for window: Window, playEffect: Bool = false, stars: Bool = false) {
        playConfettiProvider(window, playEffect, stars)
    }

    public static func makePremiumStarSceneView(frame: NSRect) -> (SCNView, SCNSceneRendererDelegate)? {
        makePremiumStarSceneViewProvider(frame)
    }

    public static func makeCustomReactionEffectView(
        frame: NSRect,
        context: any AccountContextProtocol,
        fileId: Int64,
        file: TelegramMediaFile? = nil,
        onFinish: @escaping () -> Void
    ) -> LoomView? {
        makeCustomReactionEffectViewProvider(frame, context, fileId, file, onFinish)
    }
}
