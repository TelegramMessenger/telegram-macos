import Foundation
import AppAnalytics
import LoomUI
import PlatformServices
import TelegramCore
import Postbox
import TelegramContext
import TelegramUtils
import ChatModeTypes
import InputDataUI

public struct EntertainmentStickerImage {
    public let url: URL
    public let dimensions: PixelDimensions

    public init(url: URL, dimensions: PixelDimensions) {
        self.url = url
        self.dimensions = dimensions
    }
}

public extension AppAction {
    static var entertainmentMakeChatInteraction: AppAction<PeerId, any ChatInteractionProtocol> { .init("entertainment.makeChatInteraction") }
    static var entertainmentMakeStickerImage: AppAction<(PlatformWindow, AnalyticsContext, AnalyticsStickerJourney?, ((EntertainmentStickerImage, @escaping () -> Void) -> [ContextMenuItem])?, (EntertainmentStickerImage) -> Void), Void> { .init("entertainment.makeStickerImage") }
}

enum EntertainmentAppActions {
    static func makeStickerImageObserved(_ context: any AccountContextProtocol, _ window: PlatformWindow, analyticsContext: AnalyticsContext, journey: AnalyticsStickerJourney?, doneMenu: ((EntertainmentStickerImage, @escaping () -> Void) -> [ContextMenuItem])?, completion: @escaping (EntertainmentStickerImage) -> Void) {
        AppActions.perform(.entertainmentMakeStickerImage, context, (window, analyticsContext, journey, doneMenu, completion))
    }
}
