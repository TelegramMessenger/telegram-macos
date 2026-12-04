import Cocoa
import QuartzCore
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramMedia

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

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: SceneEffectsHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("SceneEffectsHooks.install must be called before scene effects are used")
        return .placeholder
    }

    public static func install(_ hooks: SceneEffectsHooks) {
        assert(Thread.isMainThread, "SceneEffectsHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = SceneEffectsHooks()
}
