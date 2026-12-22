import Foundation
import LoomAppKit
import QuartzCore
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import LottiePlayer

public struct SceneEffectsHooks {
    public let customReactionFallbackData: () -> Data?
    public let loadCustomReactionFileAndAnimation: (any AccountContextProtocol, Int64, CGSize) -> Signal<(TelegramMediaFile?, LottieAnimation?), NoError>
    public let makeInlineStickerLayer: (any AccountContextProtocol, Int64, TelegramMediaFile?, CGSize) -> CALayer
    public let isDefaultStatusesPack: (TelegramMediaFile) -> Bool

    public init(
        customReactionFallbackData: @escaping () -> Data? = { nil },
        loadCustomReactionFileAndAnimation: @escaping (any AccountContextProtocol, Int64, CGSize) -> Signal<(TelegramMediaFile?, LottieAnimation?), NoError> = { _, _, _ in .single((nil, nil)) },
        makeInlineStickerLayer: @escaping (any AccountContextProtocol, Int64, TelegramMediaFile?, CGSize) -> CALayer = { _, _, _, _ in CALayer() },
        isDefaultStatusesPack: @escaping (TelegramMediaFile) -> Bool = { _ in false }
    ) {
        self.customReactionFallbackData = customReactionFallbackData
        self.loadCustomReactionFileAndAnimation = loadCustomReactionFileAndAnimation
        self.makeInlineStickerLayer = makeInlineStickerLayer
        self.isDefaultStatusesPack = isDefaultStatusesPack
    }

    private static var _shared: SceneEffectsHooks?

    public static var shared: SceneEffectsHooks {
        if let value = _shared { return value }
        assertionFailure("SceneEffectsHooks.install must be called before scene effects are used")
        return .placeholder
    }

    public static func install(_ hooks: SceneEffectsHooks) {
        assert(Thread.isMainThread, "SceneEffectsHooks.install must be called on the main thread")
        _shared = hooks
        LoomNativeSlots.register("scene.reaction.effect") { (input: (CGRect, any AccountContextProtocol, Int64, () -> Void)) in
            let (frame, context, id, finish) = input
            guard let effect = CustomReactionEffect(frame: frame, context: context, fileId: id) else { return nil }
            effect.triggerOnFinish = { [weak effect] in effect?.view.removeFromSuperview(); finish() }
            return LoomViewSlot(effect.view, owner: effect)
        }
        LoomNativeSlots.register("scene.premium.star") { (frame: CGRect) in
            let scene = PremiumStarSceneView(frame: frame)
            scene.updateLayout(size: frame.size, transition: .immediate)
            return LoomViewSlot(scene.sceneView, owner: scene)
        }
    }

    public static let placeholder = SceneEffectsHooks()
}
