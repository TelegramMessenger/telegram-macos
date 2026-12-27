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
import ChatModeTypes
import LoomUI

public extension AppAction {
    static var starsGiftTransferBlockchainOption: AppAction<(PlatformWindow, StarGift.UniqueGift, StarGiftReference, ProfileGiftsContext, AnalyticsContext), (title: String, icon: String, action: () -> Void)?> { .init("stars.giftTransferBlockchainOption") }
    static var starsCanManageOnchainGift: AppAction<StarGift.UniqueGift, Bool> { .init("stars.canManageOnchainGift") }
    static var starsCanMakeOnchainGiftOffer: AppAction<StarGift.UniqueGift, Bool> { .init("stars.canMakeOnchainGiftOffer") }
    static var starsOpenMarketplaceWallet: AppAction<PlatformWindow, Void> { .init("stars.openMarketplaceWallet") }
    static var starsDepositForOnchainGiftOffer: AppAction<(PlatformWindow, Int64), Void> { .init("stars.depositForOnchainGiftOffer") }
    static var starsSendOnchainGiftOffer: AppAction<(PlatformWindow, StarGift.UniqueGift, Int64, Int32, StarGiftOnchainOfferFundingForm?), Void> { .init("stars.sendOnchainGiftOffer") }
    static var starsPerformOnchainGiftAction: AppAction<(PlatformWindow, StarGift.UniqueGift, StarGiftOnchainSaleAction, (@escaping () -> Void) -> Void, (StarGiftOnchainSaleError) -> Void), Void> { .init("stars.performOnchainGiftAction") }
    static var starsBuyCraftGift: AppAction<(PlatformWindow, StarGift.UniqueGift, (StarGift.UniqueGift) -> Void), Void> { .init("stars.buyCraftGift") }
    static var starsGiftMoveToGiftsAction: AppAction<(PlatformWindow, StarGift.UniqueGift), (() -> Void)?> { .init("stars.giftMoveToGiftsAction") }
}

public enum StarsHooks {
    public static var onchainGiftTransferAddress: ((String) -> String?)?
}
