import Cocoa
import BoostUI
import ChatHistoryModel
import ChatUI
import EntertainmentUI
import Postbox
import SelectColorUI
import TelegramCore
import TelegramTheme

extension ChatInteraction: @retroactive SelectColorChatPreviewContext {
}

extension PremiumConfiguration: SelectColorPremiumConfiguration {
}

extension EntertainmentInteractions: @retroactive SelectColorEntertainmentInteractions {
    public var selectColorSendAnimatedEmoji: (StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void {
        get {
            return self.sendAnimatedEmoji
        }
        set {
            self.sendAnimatedEmoji = newValue
        }
    }
}

func mapSelectColorEmojisMode(_ mode: SelectColorEmojisMode) -> EmojiesControllerMode {
    switch mode {
    case .emoji:
        return .emoji
    case .status:
        return .status
    case .reactions:
        return .reactions
    case .quickReaction:
        return .quickReaction
    case .selectAvatar:
        return .selectAvatar
    case .forumTopic:
        return .forumTopic
    case .backgroundIcon:
        return .backgroundIcon
    case .stories:
        return .stories
    case .channelReactions:
        return .channelReactions
    case .channelStatus:
        return .channelStatus
    case .defaultTags:
        return .defaultTags
    case .messageEffects:
        return .messageEffects
    }
}

func mapSelectColorEmojiSelectedItem(_ item: SelectColorEmojiSelectedItem) -> EmojiesSectionRowItem.SelectedItem {
    let source: EmojiesSectionRowItem.SelectedItem.Source
    switch item.source {
    case let .builtin(emoji):
        source = .builtin(emoji)
    case let .custom(fileId):
        source = .custom(fileId)
    }
    let type: EmojiesSectionRowItem.SelectedItem.Selection
    switch item.type {
    case .normal:
        type = .normal
    case .transparent:
        type = .transparent
    }
    return .init(source: source, type: type)
}

func mapSelectColorBoostSource(_ source: SelectColorBoostSource) -> BoostChannelSource {
    switch source {
    case .basic:
        return .basic
    case let .nameColor(level):
        return .nameColor(level)
    case let .nameIcon(level):
        return .nameIcon(level)
    case let .profileColor(level):
        return .profileColor(level)
    case let .profileIcon(level):
        return .profileIcon(level)
    case let .emojiStatus(level):
        return .emojiStatus(level)
    case let .emojiPack(level):
        return .emojiPack(level)
    case let .wallpaper(level):
        return .wallpaper(level)
    }
}

func installSelectColorHooks() {
    SelectColorHooks.install(SelectColorHooks(
        makeChatPreviewItem: { initialSize, previewContext, entry, theme in
            return ChatMessagePreview.makeRow(initialSize, entry: entry, interaction: previewContext as! ChatInteraction, presentation: theme)
        },
        updateChatPreviewBackground: { view, rotated in
            ChatMessagePreview.updateBackground(view, animated: false, rotated: rotated)
        },
        makeSelectColorPreviewContext: { context, chatLocation, isLogInteraction, disableSelectAbility, isGlobalSearchMessage in
            return ChatInteraction(chatLocation: chatLocation, context: context as! AccountContext, isLogInteraction: isLogInteraction, disableSelectAbility: disableSelectAbility, isGlobalSearchMessage: isGlobalSearchMessage)
        },
        boostLevelBadgeImage: { text in
            return generateDisclosureActionBoostLevelBadgeImage(text: text)
        },
        makeEntertainmentInteractions: { defaultState, peerId in
            return EntertainmentInteractions(defaultState, peerId: peerId)
        }
    ))
}
