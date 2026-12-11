import Cocoa
import TGUIKit
import TelegramContext
import TelegramCore

public enum FeatureSceneEffectsHooks {
    public static var playConfettiProvider: (Window, Bool, Bool) -> Void = { _, _, _ in }
    public static var makePremiumStarSceneViewProvider: (NSRect) -> View = { View(frame: $0) }
    public static var makeCustomReactionEffectViewProvider: (NSRect, any AccountContextProtocol, Int64, TelegramMediaFile?, @escaping () -> Void) -> View = { frame, _, _, _, _ in
        let view = View(frame: frame)
        view.isEventLess = true
        return view
    }

    public static func playConfetti(for window: Window, playEffect: Bool = false, stars: Bool = false) {
        playConfettiProvider(window, playEffect, stars)
    }

    public static func makePremiumStarSceneView(frame: NSRect) -> View {
        makePremiumStarSceneViewProvider(frame)
    }

    public static func makeCustomReactionEffectView(
        frame: NSRect,
        context: any AccountContextProtocol,
        fileId: Int64,
        file: TelegramMediaFile? = nil,
        onFinish: @escaping () -> Void
    ) -> View {
        makeCustomReactionEffectViewProvider(frame, context, fileId, file, onFinish)
    }
}
