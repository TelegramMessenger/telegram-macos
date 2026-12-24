import Foundation
import AppAnalytics
import InputView
import LoomUI
import LoomCore; import PlatformServices; import TelegramTheme
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import TelegramMedia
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

public extension AppAction where Input == PeerId, Output == any ChatInteractionProtocol {
    static var entertainmentMakeChatInteraction: Self { .init("entertainment.makeChatInteraction") }
}

public extension AppAction where Input == Void, Output == (any ChatInteractionProtocol)? {
    static var entertainmentCurrentChatInteraction: Self { .init("entertainment.currentChatInteraction") }
}

public extension AppAction where Input == (PlatformWindow, AnalyticsContext, AnalyticsStickerJourney?, ((EntertainmentStickerImage, @escaping () -> Void) -> [ContextMenuItem])?, (EntertainmentStickerImage) -> Void), Output == Void {
    static var entertainmentMakeStickerImage: Self { .init("entertainment.makeStickerImage") }
}

public enum EntertainmentDiceEmojiSource {
    case statusSmall
    case status
    case reactionsSmall(Int)
    case reactions(Int)
}

public extension AppAction where Input == EntertainmentDiceEmojiSource, Output == Signal<ItemCollectionsView, NoError> {
    static var entertainmentDiceEmojies: Self { .init("entertainment.diceEmojies") }
}

enum EntertainmentAppActions {
    static func makeStickerImageObserved(_ context: any AccountContextProtocol, _ window: PlatformWindow, analyticsContext: AnalyticsContext, journey: AnalyticsStickerJourney?, doneMenu: ((EntertainmentStickerImage, @escaping () -> Void) -> [ContextMenuItem])?, completion: @escaping (EntertainmentStickerImage) -> Void) {
        AppActions.perform(.entertainmentMakeStickerImage, context, (window, analyticsContext, journey, doneMenu, completion))
    }
}

public struct EntertainmentUIHooks {
    public let launchSendFlight: (any ChatInteractionProtocol, LoomHost, CGRect, LoomHostLayer?, MediaId) -> Void
    public var appendPackEmojiWithContext: ((any ChatInteractionProtocol, Updated_ChatTextInputState, AnalyticsContext) -> Void)?
    public var sendPackStickerWithContext: ((any ChatInteractionProtocol, TelegramMediaFile, Bool, Bool, AnalyticsContext) -> Void)?

    private func withInteractionOrigin(_ interaction: any ChatInteractionProtocol, inherited: AnalyticsContext, _ body: (AnalyticsContext) -> Void) {
        var origin = Analytics.shared.captureContext(engine: interaction.interactionContext.engine, peerId: interaction.peerId, inherited: inherited)
        if let peer = interaction.peer { origin = origin.restricting(peerId: peer.id) }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        body(origin)
    }

    public func appendPackEmojiObserved(_ interaction: any ChatInteractionProtocol, file: TelegramMediaFile, analyticsContext: AnalyticsContext) {
        let text = Updated_ChatTextInputState.animated(file, text: file.customEmojiText ?? "")
        withInteractionOrigin(interaction, inherited: analyticsContext) { origin in
            if let appendPackEmojiWithContext { appendPackEmojiWithContext(interaction, text, origin) }
            else { _ = interaction.appendText(text.excludingAnalytics, selectedRange: nil) }
        }
    }

    public func sendPackStickerObserved(_ interaction: any ChatInteractionProtocol, file: TelegramMediaFile, silent: Bool, scheduled: Bool, analyticsContext: AnalyticsContext) {
        withInteractionOrigin(interaction, inherited: analyticsContext) { origin in
            if let sendPackStickerWithContext { sendPackStickerWithContext(interaction, file, silent, scheduled, origin) }
            else { interaction.sendFile(file, silent: silent, query: nil, scheduled: scheduled, collectionId: nil) }
        }
    }

    public var sendCreatedStickerWithAnalytics: ((any ChatInteractionProtocol, TelegramMediaFile, AnalyticsContext, AnalyticsStickerSendRequest?) -> Void)?
    public var emojiPanelCategories: () -> [[String]] = { [] }

    public func sendCreatedStickerObserved(_ interaction: any ChatInteractionProtocol, file: TelegramMediaFile, analyticsContext: AnalyticsContext, request: AnalyticsStickerSendRequest?) {
        if let sendCreatedStickerWithAnalytics {
            sendCreatedStickerWithAnalytics(interaction, file, analyticsContext, request)
        } else {
            request?.end()
            let presentation = analyticsContext.beginPresentation()
            withExtendedLifetime(presentation) {
                interaction.sendFile(file, silent: false, query: nil, scheduled: false, collectionId: nil)
            }
        }
    }

    public init(
                launchSendFlight: @escaping (any ChatInteractionProtocol, LoomHost, CGRect, LoomHostLayer?, MediaId) -> Void = { _, _, _, _, _ in }) {
        self.launchSendFlight = launchSendFlight
    }

    private static var _shared: EntertainmentUIHooks?

    public static var shared: EntertainmentUIHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("EntertainmentUIHooks.install must be called before the entertainment panel is used")
        fatalError("EntertainmentUIHooks.install must be called before the entertainment panel is used")
    }

    public static func install(_ hooks: EntertainmentUIHooks) {
        assert(Thread.isMainThread, "EntertainmentUIHooks.install must be called on the main thread")
        _shared = hooks
    }
}
