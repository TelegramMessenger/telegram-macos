import AppAnalytics
import ChatCore
import ChatModeTypes
import EntertainmentUI
import FeatureNavigation
import Foundation
import InputDataUI
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme

public func installEntertainment() {
    ReactionHooks.collections = { $0.loomReadReactionCollections($1, count: $2) }
    EntertainmentHooks.packItems = { $0.loomReadStickerPackItems($1) }
    EntertainmentHooks.emojiPackContents = { $0.loomReadEmojiPackContents($1, minimum: $2) }
    EntertainmentHooks.installedEmoji = { $0.stickers.searchInstalledEmojiItems(tokens: $1) }
    EntertainmentHooks.emojiPacks = { $0.loomReadEmojiPacks(listIds: $1) }
    EntertainmentHooks.stickerPage = { $0.loomReadStickerPage(collectionIndex: $1, collectionId: $2, around: $3, ids: $4, count: $5) }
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
        peerId: EnginePeer.Id? = nil,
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
