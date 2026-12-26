import Foundation
import InputDataUI
import LoomUI
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import LottiePlayer

public enum SceneEffectsHooks {
    public static var customReactionFallbackData: () -> Data? = { nil }
    public static var loadCustomReactionFileAndAnimation: (any AccountContextProtocol, Int64, CGSize) -> Signal<(TelegramMediaFile?, LottieAnimation?), NoError> = { _, _, _ in .single((nil, nil)) }
    public static var inlineStickerContent: (any AccountContextProtocol, Int64, TelegramMediaFile?) -> LayerContent = { _, _, _ in .init() }

    public static func install() {
        LoomNativeSlots.register("scene.reaction.effect") { (input: (CGRect, any AccountContextProtocol, Int64, () -> Void)) in
            let (frame, context, id, finish) = input
            guard let effect = CustomReactionEffect(frame: frame, context: context, fileId: id) else { return nil }
            effect.triggerOnFinish = { [weak effect] in effect?.view.removeFromSuperview(); finish() }
            return LoomViewSlot(effect.view, owner: effect)
        }
    }
}
