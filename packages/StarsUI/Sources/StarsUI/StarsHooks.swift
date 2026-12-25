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
import InAppSettings
import ChatModeTypes
import LoomUI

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

public struct StarsHooks {
    public var onchainGiftTransferAddress: ((String) -> String?)?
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
