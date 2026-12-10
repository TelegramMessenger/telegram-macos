import Cocoa
import BoostUI
import ChatHistoryModel
import ChatUI
import EntertainmentUI
import InAppSettings
import LoomCore
import LoomUI
import Postbox
import PremiumStatusViews
import SceneEffects
import SelectColorUI
import StarsUI
import TelegramContext
import TelegramCore
import TelegramTheme
import FeatureBadgeArtwork
import UniqueGiftBackground
import WallpaperUI

private final class SelectColorUniqueBackgroundAdapter: SelectColorUniqueBackgroundHost {
    private let backgroundLayer = UniqueGiftBackgroundLayer()

    var layer: CALayer {
        return backgroundLayer
    }

    func updateProfile(context: any AccountContextProtocol, emojiStatus: PeerEmojiStatus, bounds: CGRect, scale: CGFloat, colorSpace: CGColorSpace, avatarCenter: CGPoint, avatarSize: CGFloat, defaultHeight: CGFloat, gradientCenter: CGPoint) {
        guard let content = UniqueGiftBackgroundContent(emojiStatus: emojiStatus) else {
            return
        }
        backgroundLayer.frame = bounds
        backgroundLayer.renderScale = scale
        backgroundLayer.renderColorSpace = colorSpace
        backgroundLayer.update(context: context, content: content, style: .profile(avatarCenter: avatarCenter, avatarSize: avatarSize, defaultHeight: defaultHeight, gradientCenter: gradientCenter))
    }
}

extension GiftCardsLoom: @retroactive SelectColorGiftCards {
    public func uniqueRecord(_ unique: StarGift.UniqueGift, context: any AccountContextProtocol, showNumber: Bool, key: String) -> Value {
        let option = GiftOptionsRowItem.Option.initialize(unique, context: context, showNumber: showNumber)
        return self.record(option, key: key, catalog: false)
    }
}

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
    var hooks = SelectColorHooks(
        makeChatPreviewItem: { initialSize, previewContext, message, theme in
            let entry: ChatHistoryEntry = .MessageEntry(message, MessageIndex(message), true, theme.bubbled ? .bubble : .list, .Full(rank: nil, rankType: .none, header: .normal), nil, ChatHistoryEntryData(nil, MessageEntryAdditionalData(), AutoplayMediaPreferences.defaultSettings))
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
    )
    hooks.makeChannelWallpapersController = { context, peerId, isGroup, boostLevel, selected, callback in
        return ChannelWallpapersController(context: context, peerId: peerId, isGroup: isGroup, boostLevel: boostLevel, selected: selected, callback: callback)
    }
    hooks.makeGiftCards = { context, fallback in
        return GiftCardsLoom(context: context, fallback: fallback)
    }
    hooks.allowsGiftResaleListing = { unique in
        return StarsHooks.shared.allowsGiftResaleListing(unique)
    }
    hooks.restrictGiftResaleToStars = {
        return StarsHooks.shared.restrictGiftResaleToStars
    }
    hooks.giftResellAmount = { gift in
        return gift.resell
    }
    hooks.giftHasResellStars = { gift, context in
        return gift.resellStars(context) != nil
    }
    hooks.makeBuyGiftHeader = { gift, peer, context, onlyTon, buyForSelected, onBuyChanged in
        return TransferUniqueGiftHeader.header(gift: gift, toPeer: peer, context: context, transferType: .buy(onlyTon: onlyTon), buyForSelected: buyForSelected, onBuyChanged: onBuyChanged)
    }
    hooks.makeGiftAttributesFooter = { gift in
        return makeStarGiftAttributesFooter(gift: gift)
    }
    hooks.makeBuyStarsModal = { context, amount in
        return Star_ListScreen(context: context, source: .buy(suffix: nil, amount: amount))
    }
    hooks.playStarsConfetti = { window in
        PlayConfetti(for: window, stars: true)
    }
    hooks.hasUniqueProfileBackdrop = { emojiStatus in
        UniqueGiftBackgroundContent(emojiStatus: emojiStatus) != nil
    }
    hooks.makeUniqueProfileBackdrop = {
        SelectColorUniqueBackgroundAdapter()
    }
    hooks.makeProfileStatusLayer = { peer, context, color in
        LoomEmojiStatusLayer(peer: peer, account: context.account, context: context, isBig: true, selected: false, color: color, playTwice: true, autoupdate: false)
    }
    SelectColorHooks.install(hooks)
}
