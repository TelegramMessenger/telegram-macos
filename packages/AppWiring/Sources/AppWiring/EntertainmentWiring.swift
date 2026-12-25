import AppAnalytics
import ChatCore
import ChatModeTypes
import EntertainmentUI
import FeatureNavigation
import Foundation
import InputDataUI
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramTheme

public func installEntertainment(launchSendFlight: @escaping (any ChatInteractionProtocol, LoomHost, CGRect, LoomHostLayer?, MediaId) -> Void) {
    var hooks = EntertainmentUIHooks(launchSendFlight: launchSendFlight)
    hooks.appendPackEmojiWithContext = { interaction, text, analyticsContext in
        if let interaction = interaction as? ChatInteraction {
            interaction.appendTextObserved(text, analyticsContext: analyticsContext)
        } else {
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            _ = interaction.appendText(text.excludingAnalytics, selectedRange: nil)
        }
    }
    hooks.sendPackStickerWithContext = { interaction, file, silent, scheduled, analyticsContext in
        if let interaction = interaction as? ChatInteraction {
            interaction.sendAppFileObserved(file, silent, nil, scheduled, nil, nil, nil, analyticsContext: analyticsContext)
        } else {
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            interaction.sendFile(file, silent: silent, query: nil, scheduled: scheduled, collectionId: nil)
        }
    }
    hooks.sendCreatedStickerWithAnalytics = { interaction, file, analyticsContext, request in
        if let interaction = interaction as? ChatInteraction, let send = interaction.sendCreatedStickerWithAnalytics {
            send(file, analyticsContext, request)
        } else {
            request?.end()
            let presentation = analyticsContext.beginPresentation()
            withExtendedLifetime(presentation) {
                interaction.sendFile(file, silent: false, query: nil, scheduled: false, collectionId: nil)
            }
        }
    }
    hooks.emojiPanelCategories = {
        return EmojiPanelStore.shared.panel().categories
    }
    EntertainmentUIHooks.install(hooks)
    AppActions.register(.entertainmentMakeStickerImage) { context, input in
        presentStickerImageEditor(context: context, window: input.0 as? HandlerWindow ?? context.window, analyticsContext: input.1, journey: input.2, doneMenu: input.3, completion: input.4)
    }
    AppActions.register(.featureEmojiPicker) { context, request in
        EmojiesControllerMode(rawValue: request.mode).flatMap { AppEmojiPicker(context, mode: $0, peerId: request.peerId, selected: request.selected, sendAnimatedEmoji: { sticker, _, _, _, from in request.pick(sticker, from) }) }
    }
}

public final class AppEmojiPicker: EmojiPicker {
    public let controller: LoomScreenController
    public let panel: EmojiesPanel
    public let interactions: EntertainmentInteractions
    public let chatInteraction: ChatInteraction

    public init?(
        _ context: any AccountContextProtocol,
        mode: EmojiesControllerMode = .emoji,
        peerId: PeerId? = nil,
        selected: [Int64] = [],
        presentation: TelegramPresentationTheme? = nil,
        ignorePremium: Bool = false,
        glass: Bool = false,
        glassSurface: Bool = false,
        staticEmojiFilter: ((String) -> Bool)? = nil,
        analyticsScreen: AnalyticsScreen? = nil,
        analyticsContext: AnalyticsContext? = nil,
        sendEmoji: ((String, CGRect?) -> Void)? = nil,
        sendAnimatedEmoji: ((StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, CGRect?) -> Void)? = nil
    ) {
        panel = EmojiesPanel(selectedItems: selected.map(Self.item))
        guard let controller = LoomScreens.controller("entertainment.emojies", context: context, state: ["mode": .string(mode.rawValue), "ignorePremium": .bool(ignorePremium), "glass": .bool(glass), "glassSurface": .bool(glassSurface)], native: ["panel": panel, "presentation": presentation as Any, "staticEmojiFilter": staticEmojiFilter as Any]) as? LoomScreenController else {
            return nil
        }
        if let analyticsContext { controller.analyticsContext = analyticsContext }
        if let analyticsScreen { controller.analyticsScreen = analyticsScreen }
        interactions = EntertainmentInteractions(.emoji, peerId: peerId ?? context.peerId)
        if let sendEmoji { interactions.sendEmoji = sendEmoji }
        if let sendAnimatedEmoji { interactions.sendAnimatedEmoji = sendAnimatedEmoji }
        chatInteraction = ChatInteraction(chatLocation: .peer(peerId ?? context.peerId), context: context)
        if let analyticsContext { chatInteraction.inheritedAnalyticsContext = analyticsContext }
        panel.update(with: interactions, chatInteraction: chatInteraction)
        self.controller = controller
    }

    private static func item(_ fileId: Int64) -> EmojiesSectionRowItem.SelectedItem { .init(source: .custom(fileId), type: .normal) }
    public func select(_ fileIds: [Int64]) { panel.setSelectedItems(fileIds.map(Self.item)) }
    public func showTopic(_ title: String, color: Int32) { panel.setExternalForumTitle(title, iconColor: color) }
}
