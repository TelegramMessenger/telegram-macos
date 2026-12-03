import AppAnalytics
import InputDataUI
import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import PremiumUI
import TelegramMediaPlayer
import TelegramMedia
import BusinessUI

func premiumNavigationChild<T: ViewController>(analyticsContext: AnalyticsContext, create: () -> T?) -> T? {
    let presentation = analyticsContext.beginPresentation()
    guard let controller = create() else {
        presentation.end()
        return nil
    }
    controller.analyticsContext = analyticsContext
    let onDeinit = controller.onDeinit
    controller.onDeinit = {
        onDeinit?()
        presentation.end()
    }
    return controller
}

func makePremiumBusinessController(context: AccountContext, value: PremiumValue) -> ViewController? {
    switch value {
    case .business_location:
        return LoomScreens.controller("business.location", context: context)
    case .business_hours:
        return LoomScreens.controller("business.hours", context: context)
    case .quick_replies:
        return BusinessQuickReplyController(context: context)
    case .greeting_message:
        return BusinessMessageController(context: context, type: .greetings)
    case .away_message:
        return BusinessMessageController(context: context, type: .away)
    case .business_bots:
        return BusinessChatbotController(context: context)
    case .business_intro:
        return BusinessIntroController(context: context)
    case .business_links:
        return LoomScreens.controller("business.links", context: context)
    default:
        return nil
    }
}
