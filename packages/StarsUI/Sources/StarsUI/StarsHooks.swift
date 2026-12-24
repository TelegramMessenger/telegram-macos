import LoomCore
import PlatformServices
import Foundation
import AppAnalytics
import InputDataUI
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import InputTextView
import InAppSettings
import ChatModeTypes
import LoomUI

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

public extension AppAction where Input == (PeerId, ProfileGiftsContext?), Output == Void {
    static var starsOpenGiftsProfile: Self { .init("stars.openGiftsProfile") }
}

public extension AppAction where Input == ([MessageTextEntity], String, Int, (PeerId) -> Void), Output == Any? {
    static var starsMessageEntityLink: Self { .init("stars.messageEntityLink") }
}

public extension AppAction where Input == (String, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void), Output == Void {
    static var starsOpenLink: Self { .init("stars.openLink") }
}

public extension AppAction where Input == (PlatformWindow, StarGift.UniqueGift, StarGiftReference, ProfileGiftsContext, AnalyticsContext), Output == (title: String, icon: String, action: () -> Void)? {
    static var starsGiftTransferBlockchainOption: Self { .init("stars.giftTransferBlockchainOption") }
}

public extension AppAction where Input == StarGift.UniqueGift, Output == Bool {
    static var starsCanManageOnchainGift: Self { .init("stars.canManageOnchainGift") }
    static var starsCanMakeOnchainGiftOffer: Self { .init("stars.canMakeOnchainGiftOffer") }
}

public extension AppAction where Input == PlatformWindow, Output == Void {
    static var starsOpenMarketplaceWallet: Self { .init("stars.openMarketplaceWallet") }
}

public extension AppAction where Input == (PlatformWindow, Int64), Output == Void {
    static var starsDepositForOnchainGiftOffer: Self { .init("stars.depositForOnchainGiftOffer") }
}

public extension AppAction where Input == (PlatformWindow, StarGift.UniqueGift, Int64, Int32, StarGiftOnchainOfferFundingForm?), Output == Void {
    static var starsSendOnchainGiftOffer: Self { .init("stars.sendOnchainGiftOffer") }
}

public extension AppAction where Input == (PlatformWindow, StarGift.UniqueGift, StarGiftOnchainSaleAction, (@escaping () -> Void) -> Void, (StarGiftOnchainSaleError) -> Void), Output == Void {
    static var starsPerformOnchainGiftAction: Self { .init("stars.performOnchainGiftAction") }
}

public extension AppAction where Input == (PlatformWindow, StarGift.UniqueGift, (StarGift.UniqueGift) -> Void), Output == Void {
    static var starsBuyCraftGift: Self { .init("stars.buyCraftGift") }
}

public extension AppAction where Input == (PlatformWindow, StarGift.UniqueGift), Output == (() -> Void)? {
    static var starsGiftMoveToGiftsAction: Self { .init("stars.giftMoveToGiftsAction") }
}

public extension AppAction where Input == (PlatformWindow, String, ([PeerId]) -> Signal<Bool, NoError>), Output == Signal<[PeerId], NoError> {
    static var starsSelectContact: Self { .init("stars.selectContact") }
}

public extension AppAction where Input == ([Media], Message, InteractionContentViewProtocol?), Output == Void {
    static var starsShowGalleryMedia: Self { .init("stars.showGalleryMedia") }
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
    public let color: PlatformColor
    public let icon: LoomPixelImage
    public let callback: () -> Void

    public init(title: String, color: PlatformColor, icon: LoomPixelImage, callback: @escaping () -> Void) {
        self.title = title
        self.color = color
        self.icon = icon
        self.callback = callback
    }
}

public struct StarsHooks {
    public var onchainGiftTransferAddress: ((String) -> String?)?
    public var selectGiftPeers: (PlatformWindow, any AccountContextProtocol, String, Int32, [StarsGiftPeerSelectionBlock], StarsGiftPeerSelectionTopItem?, [PeerId], String, (() -> PlatformHost?)?, @escaping ([PeerId]) -> Signal<Bool, NoError>) -> Signal<[PeerId], NoError> = { _, _, _, _, _, _, _, _, _, _ in .complete() }
    public var openPremiumLimitedGift: (any AccountContextProtocol, StarGift.Gift, PlatformWindow) -> Void = { _, _, _ in }
    public var premiumValueIsBusiness: (PremiumValue) -> Bool = { _ in false }
    public var restrictGiftResaleToStars = false

    public func allowsGiftResaleListing(_ gift: StarGift.UniqueGift) -> Bool {
        guard restrictGiftResaleToStars else { return true }
        return !gift.usesOnchainSale && !gift.resellForTonOnly && (gift.resell(.stars)?.amount ?? .zero) > .zero
    }

    public init() {}

    private static var value: StarsHooks?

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
