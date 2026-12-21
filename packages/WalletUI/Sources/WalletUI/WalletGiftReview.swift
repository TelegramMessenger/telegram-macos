import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme

public struct WalletGiftReviewHeaderRegion {
    public var state: [String: Value]
    public var images: LoomImageSource?
    public var layers: LoomHostedLayerFactory?
    public var onEvent: ((String, [Value]) -> Void)?

    public init(state: [String: Value], images: LoomImageSource?, layers: LoomHostedLayerFactory?, onEvent: ((String, [Value]) -> Void)?) {
        self.state = state
        self.images = images
        self.layers = layers
        self.onEvent = onEvent
    }
}
