import Cocoa
import AppAnalytics
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import TelegramMedia
import InputView
import InputTextView
import InAppSettings
import ChatModeTypes
import LoomUI
import UniqueGiftBackground

public enum StarsStickerPlayback {
    case standard
    case lastFrame
    case onceEnd
    case loopHidden
}

public protocol StarsStickerView: AnyObject {
    var overridePlayValue: Bool? { get set }
    var starsStickerReady: Signal<Bool, NoError> { get }
    func updateStarsSticker(file: TelegramMediaFile, size: NSSize, context: any AccountContextProtocol, colors: [LottieColor], playback: StarsStickerPlayback, animated: Bool)
}
public extension AppAction where Input == (PeerId, ChatInitialAction?), Output == Void {
    static var starsOpenChat: Self { .init("stars.openChat") }
}

public extension AppAction where Input == MessageId, Output == Void {
    static var starsOpenChatAt: Self { .init("stars.openChatAt") }
}

public extension AppAction where Input == PeerId, Output == Void {
    static var starsOpenChatIfNotCurrent: Self { .init("stars.openChatIfNotCurrent") }
    static var starsOpenPeerInfo: Self { .init("stars.openPeerInfo") }
}

public extension AppAction where Input == Void, Output == Int32 {
    static var starsWearGiftBoostLevel: Self { .init("stars.wearGiftBoostLevel") }
}

public extension AppAction where Input == (Peer, ChannelBoostStatus?, MyBoostStatus?, Window), Output == Void {
    static var starsOpenBoostForWear: Self { .init("stars.openBoostForWear") }
}

public extension AppAction where Input == (String, (PeerId) -> Void), Output == Void {
    static var starsOpenInviteHash: Self { .init("stars.openInviteHash") }
}

public extension AppAction where Input == (Control, (TelegramMediaFile, String) -> Void, (String) -> Void), Output == Void {
    static var starsShowEmojiPicker: Self { .init("stars.showEmojiPicker") }
}

public extension AppAction where Input == (PeerId, ProfileGiftsContext?), Output == Void {
    static var starsOpenGiftsProfile: Self { .init("stars.openGiftsProfile") }
}

public extension AppAction where Input == ([MessageTextEntity], String, CGFloat, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, NSColor?, Bool, Bool), Output == NSAttributedString {
    static var starsApplyMessageEntities: Self { .init("stars.applyMessageEntities") }
}

public extension AppAction where Input == ([MessageTextEntity], String), Output == NSAttributedString {
    static var starsApplyGiftMessagePreviewEntities: Self { .init("stars.applyGiftMessagePreviewEntities") }
}

public extension AppAction where Input == (String, Window), Output == Void {
    static var starsShareLink: Self { .init("stars.shareLink") }
}

public extension AppAction where Input == (String, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void), Output == Void {
    static var starsOpenLink: Self { .init("stars.openLink") }
}

public extension AppAction where Input == EnginePeer, Output == Void {
    static var starsOpenMiniApp: Self { .init("stars.openMiniApp") }
}

public extension AppAction where Input == Peer, Output == ContextMenuItem? {
    static var starsMakeAvatarMenuItem: Self { .init("stars.makeAvatarMenuItem") }
}

public extension AppAction where Input == (Window, StarGift.UniqueGift, StarGiftReference, ProfileGiftsContext, AnalyticsContext), Output == (title: String, icon: NSImage, action: () -> Void)? {
    static var starsGiftTransferBlockchainOption: Self { .init("stars.giftTransferBlockchainOption") }
}

public extension AppAction where Input == StarGift.UniqueGift, Output == Bool {
    static var starsCanManageOnchainGift: Self { .init("stars.canManageOnchainGift") }
    static var starsCanMakeOnchainGiftOffer: Self { .init("stars.canMakeOnchainGiftOffer") }
}

public extension AppAction where Input == Void, Output == Signal<Int64, NoError>? {
    static var starsMarketplaceGramBalance: Self { .init("stars.marketplaceGramBalance") }
}

public extension AppAction where Input == Window, Output == Void {
    static var starsOpenMarketplaceWallet: Self { .init("stars.openMarketplaceWallet") }
}

public extension AppAction where Input == Void, Output == Signal<Int64?, NoError> {
    static var starsOnchainGiftOfferBalance: Self { .init("stars.onchainGiftOfferBalance") }
}

public extension AppAction where Input == (Window, Int64), Output == Void {
    static var starsDepositForOnchainGiftOffer: Self { .init("stars.depositForOnchainGiftOffer") }
}

public extension AppAction where Input == (Window, StarGift.UniqueGift, Int64, Int32, StarGiftOnchainOfferFundingForm?), Output == Void {
    static var starsSendOnchainGiftOffer: Self { .init("stars.sendOnchainGiftOffer") }
}

public extension AppAction where Input == (MessageId, StarGiftOnchainOfferDecision), Output == Void {
    static var starsResolveOnchainGiftOffer: Self { .init("stars.resolveOnchainGiftOffer") }
}

public extension AppAction where Input == (Window, StarGift.UniqueGift, StarGiftOnchainSaleAction, (@escaping () -> Void) -> Void, (StarGiftOnchainSaleError) -> Void), Output == Void {
    static var starsPerformOnchainGiftAction: Self { .init("stars.performOnchainGiftAction") }
}

public extension AppAction where Input == (Window, StarGift.UniqueGift), Output == (() -> Void)? {
    static var starsGiftMoveToGiftsAction: Self { .init("stars.giftMoveToGiftsAction") }
}

public extension AppAction where Input == (Window, String, ([PeerId]) -> Signal<Bool, NoError>), Output == Signal<[PeerId], NoError> {
    static var starsSelectContact: Self { .init("stars.selectContact") }
}

public extension AppAction where Input == (PeerId, StarsRevenueStatsContext?), Output == Void {
    static var starsOpenStarMonetization: Self { .init("stars.openStarMonetization") }
}

public extension AppAction where Input == ([Media], Message, InteractionContentViewProtocol?), Output == Void {
    static var starsShowGalleryMedia: Self { .init("stars.showGalleryMedia") }
}

public extension AppAction where Input == Date, Output == Void {
    static var starsUpdateBirthday: Self { .init("stars.updateBirthday") }
}

public extension AppAction where Input == (PeerId, Bool), Output == Void {
    static var starsOpenAffiliatePeer: Self { .init("stars.openAffiliatePeer") }
}

public struct StarsGiftPeerSelectionBlock {
    public let separator: String
    public let peerIds: [PeerId]

    public init(separator: String, peerIds: [PeerId]) {
        self.separator = separator
        self.peerIds = peerIds
    }
}

public struct StarsGiftPeerSelectionTopItem {
    public let title: String
    public let color: NSColor
    public let icon: CGImage
    public let callback: () -> Void

    public init(title: String, color: NSColor, icon: CGImage, callback: @escaping () -> Void) {
        self.title = title
        self.color = color
        self.icon = icon
        self.callback = callback
    }
}

public struct StarsHooks {
    public var makeCraftingArea: ((any AccountContextProtocol, UniqueGiftLoomImages) -> any GiftCraftingAreaProviding)?
    public var onchainGiftOwnerAddressLayout: ((String) -> NSAttributedString?)?
    public var selectGiftPeers: (Window, any AccountContextProtocol, String, Int32, [StarsGiftPeerSelectionBlock], StarsGiftPeerSelectionTopItem?, [PeerId], String, (() -> NSView?)?, @escaping ([PeerId]) -> Signal<Bool, NoError>) -> Signal<[PeerId], NoError> = { _, _, _, _, _, _, _, _, _, _ in .complete() }
    public var setReactionStatus: (any AccountContextProtocol, TelegramMediaFile, Peer, Int32, StarGift.UniqueGift) -> Void = { _, _, _, _, _ in }
    public var sendStarsReaction: (any AccountContextProtocol, MessageId, Int, TelegramPaidReactionPrivacy, NSRect?) -> Void = { _, _, _, _, _ in }
    public var forceSendStarReactions: (any AccountContextProtocol) -> Void = { _ in }
    public var openPremiumLimitedGift: (any AccountContextProtocol, StarGift.Gift, Window) -> Void = { _, _, _ in }
    public var openPremiumEmojiStatus: (any AccountContextProtocol, Window) -> Void = { _, _ in }
    public var makePremiumBoardingFeaturesController: (any AccountContextProtocol, PremiumValue, PremiumPromoConfiguration, NSRect, @escaping () -> Void) -> ViewController? = { _, _, _, _, _ in nil }
    public var makeGiftPromoSlideView: (NSSize) -> (view: NSView, setup: (any AccountContextProtocol, TelegramMediaFile?) -> Void)? = { _ in nil }
    public var makePremiumDiamondSceneView: (CGRect, (any AccountContextProtocol)?) -> (view: NSView, setBackground: (NSColor) -> Void, updateLayout: (CGSize, ContainedViewLayoutTransition) -> Void)? = { _, _ in nil }
    public var premiumValueIcon: (PremiumValue, Int) -> CGImage? = { _, _ in nil }
    public var premiumValueTitleAndInfo: (PremiumValue, PremiumLimitConfig) -> (title: String, info: String) = { _, _ in ("", "") }
    public var premiumValueIsBusiness: (PremiumValue) -> Bool = { _ in false }
    public var restrictGiftResaleToStars = false

    public func allowsGiftResaleListing(_ gift: StarGift.UniqueGift) -> Bool {
        guard restrictGiftResaleToStars else { return true }
        return !gift.usesOnchainSale && !gift.resellForTonOnly && (gift.resell(.stars)?.amount ?? .zero) > .zero
    }

    public init(makeCraftingArea: ((any AccountContextProtocol, UniqueGiftLoomImages) -> any GiftCraftingAreaProviding)? = nil) {
        self.makeCraftingArea = makeCraftingArea
    }

    private static var value: StarsHooks?

    public static var installed: StarsHooks? { value }

    public static var shared: StarsHooks {
        guard let value = value else {
            preconditionFailure("StarsHooks not installed")
        }
        return value
    }

    public static func install(_ hooks: StarsHooks) {
        self.value = hooks
    }
}

public func installStarsHooks(_ hooks: StarsHooks) {
    StarsHooks.install(hooks)
}
