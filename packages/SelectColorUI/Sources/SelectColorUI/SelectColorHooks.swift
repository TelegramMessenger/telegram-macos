import ModalAlerts
import Cocoa
import HostedRows
import InAppSettings
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme

public protocol SelectColorGiftCards: AnyObject {
    var layers: LoomHostedLayerFactory { get }
    var images: LoomImageSource { get }
    var hostTextRegistry: LoomHostText { get }
    func reset()
    func uniqueRecord(_ unique: StarGift.UniqueGift, context: any AccountContextProtocol, showNumber: Bool, key: String) -> Value
}

public protocol SelectColorUniqueBackgroundHost: AnyObject {
    var layer: CALayer { get }
    func updateProfile(context: any AccountContextProtocol, emojiStatus: PeerEmojiStatus, bounds: CGRect, scale: CGFloat, colorSpace: CGColorSpace, avatarCenter: CGPoint, avatarSize: CGFloat, defaultHeight: CGFloat, gradientCenter: CGPoint)
}

public protocol SelectColorChatPreviewContext: AnyObject {
    var getGradientOffsetRect: () -> NSRect { get set }
}

public protocol SelectColorPremiumConfiguration {
    var minChannelEmojiStatusLevel: Int32 { get }
    var minChannelNameIconLevel: Int32 { get }
    var minChannelProfileIconLevel: Int32 { get }
    var minChannelWallpaperLevel: Int32 { get }
    var minChannelCustomWallpaperLevel: Int32 { get }
    var minGroupEmojiStatusLevel: Int32 { get }
    var minGroupProfileIconLevel: Int32 { get }
    var minGroupWallpaperLevel: Int32 { get }
    var minGroupCustomWallpaperLevel: Int32 { get }
    var minGroupEmojiPackLevel: Int32 { get }
}

public struct SelectColorPlaceholderPremiumConfiguration: SelectColorPremiumConfiguration {
    public var minChannelEmojiStatusLevel: Int32 = 0
    public var minChannelNameIconLevel: Int32 = 0
    public var minChannelProfileIconLevel: Int32 = 0
    public var minChannelWallpaperLevel: Int32 = 0
    public var minChannelCustomWallpaperLevel: Int32 = 0
    public var minGroupEmojiStatusLevel: Int32 = 0
    public var minGroupProfileIconLevel: Int32 = 0
    public var minGroupWallpaperLevel: Int32 = 0
    public var minGroupCustomWallpaperLevel: Int32 = 0
    public var minGroupEmojiPackLevel: Int32 = 0
    public init() {}
}

public struct SelectColorEmojiSelectedItem: Equatable {
    public enum Selection: Equatable {
        case normal
        case transparent
    }
    public enum Source: Equatable {
        case builtin(String)
        case custom(Int64)
    }
    public let source: Source
    public let type: Selection
    public init(source: Source, type: Selection) {
        self.source = source
        self.type = type
    }
}

public enum SelectColorEmojisMode {
    case emoji
    case status
    case reactions
    case quickReaction
    case selectAvatar
    case forumTopic
    case backgroundIcon
    case stories
    case channelReactions
    case channelStatus
    case defaultTags
    case messageEffects
}

public protocol SelectColorEntertainmentInteractions: AnyObject {
    var selectColorSendAnimatedEmoji: (StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void { get set }
}

public enum SelectColorBoostSource {
    case basic
    case nameColor(Int32)
    case nameIcon(Int32)
    case profileColor(Int32)
    case profileIcon(Int32)
    case emojiStatus(Int32)
    case emojiPack(Int32)
    case wallpaper(Int32)
}

private final class SelectColorPlaceholderChatPreviewContext: SelectColorChatPreviewContext {
    var getGradientOffsetRect: () -> NSRect = { return .zero }
}

private final class SelectColorPlaceholderEntertainmentInteractions: SelectColorEntertainmentInteractions {
    var selectColorSendAnimatedEmoji: (StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void = { _, _, _, _, _ in }
}

private final class SelectColorPlaceholderGiftCards: SelectColorGiftCards {
    let layers: LoomHostedLayerFactory = { _ in nil }
    let images: LoomImageSource
    let hostTextRegistry = LoomHostText(limit: .max, costLimit: .max, keepsTextForRegistration: true)

    init(fallback: LoomImageSource?) {
        self.images = fallback ?? LoomImagePipeline()
    }

    func reset() {}

    func uniqueRecord(_ unique: StarGift.UniqueGift, context: any AccountContextProtocol, showNumber: Bool, key: String) -> Value {
        .null
    }
}

public struct SelectColorHooks {
    public let makeChatPreviewItem: (NSSize, SelectColorChatPreviewContext, Message, TelegramPresentationTheme) -> HostedRowItem
    public var updateChatPreviewBackground: (HostedRowView, Bool) -> Void = { _, _ in }
    public let makeSelectColorPreviewContext: (any AccountContextProtocol, ChatLocation, Bool, Bool, Bool) -> SelectColorChatPreviewContext
    public let boostLevelBadgeImage: (String) -> CGImage
    public let makeEntertainmentInteractions: (EntertainmentState, PeerId) -> SelectColorEntertainmentInteractions
    public var makeChannelWallpapersController: (any AccountContextProtocol, PeerId, Bool, Int32, (Bool, TelegramWallpaper?), @escaping (TelegramWallpaper?) -> Void) -> ModalViewController? = { _, _, _, _, _, _ in nil }
    public var makeGiftCards: (any AccountContextProtocol, LoomImageSource?) -> any SelectColorGiftCards = { _, fallback in
        SelectColorPlaceholderGiftCards(fallback: fallback)
    }
    public var allowsGiftResaleListing: (StarGift.UniqueGift) -> Bool = { _ in false }
    public var restrictGiftResaleToStars: () -> Bool = { true }
    public var giftResellAmount: (StarGift.UniqueGift) -> CurrencyAmount? = { _ in nil }
    public var giftHasResellStars: (StarGift.UniqueGift, any AccountContextProtocol) -> Bool = { _, _ in false }
    public var makeBuyGiftHeader: (StarGift.UniqueGift, EnginePeer, any AccountContextProtocol, Bool, CurrencyAmount.Currency, @escaping (CurrencyAmount.Currency) -> Void) -> ModalAlertData.Header? = { _, _, _, _, _, _ in nil }
    public var makeGiftAttributesFooter: (StarGift.UniqueGift) -> ModalAlertData.Footer? = { _ in nil }
    public var makeBuyStarsModal: (any AccountContextProtocol, Int64) -> ModalViewController? = { _, _ in nil }
    public var playStarsConfetti: (Window) -> Void = { _ in }
    public var hasUniqueProfileBackdrop: (PeerEmojiStatus) -> Bool = { _ in false }
    public var makeUniqueProfileBackdrop: () -> (any SelectColorUniqueBackgroundHost)? = { nil }
    public var makeProfileStatusLayer: (Peer, any AccountContextProtocol, NSColor) -> (any LoomHostedLayer)? = { _, _, _ in nil }

    public init(
        makeChatPreviewItem: @escaping (NSSize, SelectColorChatPreviewContext, Message, TelegramPresentationTheme) -> HostedRowItem,
        updateChatPreviewBackground: @escaping (HostedRowView, Bool) -> Void = { _, _ in },
        makeSelectColorPreviewContext: @escaping (any AccountContextProtocol, ChatLocation, Bool, Bool, Bool) -> SelectColorChatPreviewContext,
        boostLevelBadgeImage: @escaping (String) -> CGImage,
        makeEntertainmentInteractions: @escaping (EntertainmentState, PeerId) -> SelectColorEntertainmentInteractions
    ) {
        self.makeChatPreviewItem = makeChatPreviewItem
        self.updateChatPreviewBackground = updateChatPreviewBackground
        self.makeSelectColorPreviewContext = makeSelectColorPreviewContext
        self.boostLevelBadgeImage = boostLevelBadgeImage
        self.makeEntertainmentInteractions = makeEntertainmentInteractions
    }

    private static var _shared: SelectColorHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: SelectColorHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("SelectColorHooks.install must be called before select color screens are used")
        return .placeholder
    }

    public static func install(_ hooks: SelectColorHooks) {
        assert(Thread.isMainThread, "SelectColorHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = SelectColorHooks(
        makeChatPreviewItem: { initialSize, _, _, _ in
            HostedRowItem(initialSize, stableId: arc4random())
        },
        makeSelectColorPreviewContext: { _, _, _, _, _ in
            SelectColorPlaceholderChatPreviewContext()
        },
        boostLevelBadgeImage: { _ in
            generateImage(NSMakeSize(1, 1), contextGenerator: { size, ctx in
                ctx.clear(size.bounds)
            })!
        },
        makeEntertainmentInteractions: { _, _ in
            SelectColorPlaceholderEntertainmentInteractions()
        }
    )
}

public extension AppAction where Input == Void, Output == any SelectColorPremiumConfiguration {
    static var selectColorPremiumConfiguration: Self { .init("selectColor.premiumConfiguration") }
}

public extension AppAction where Input == (SelectColorEmojisMode, [SelectColorEmojiSelectedItem], NSColor?, SelectColorEntertainmentInteractions, ChatLocation), Output == ViewController? {
    static var selectColorMakeEmojisController: Self { .init("selectColor.makeEmojisController") }
}

public extension AppAction where Input == (Peer, ChannelBoostStatus, MyBoostStatus?, SelectColorBoostSource), Output == ModalViewController? {
    static var selectColorMakeBoostInfoController: Self { .init("selectColor.makeBoostInfoController") }
}
