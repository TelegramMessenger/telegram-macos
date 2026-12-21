import AppAnalytics
import InputDataUI
import LoomAppKit
import TelegramMediaPlayer
import TelegramMedia
import BusinessUI

func analyticsNavigationChild(analyticsContext: AnalyticsContext, create: () -> LoomPresentable?) -> LoomPresentable? {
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

func makePremiumBusinessController(context: AccountContext, value: PremiumValue) -> LoomScreenHost? {
    switch value {
    case .business_location:
        return LoomScreens.controller("business.location", context: context) as? LoomScreenHost
    case .business_hours:
        return LoomScreens.controller("business.hours", context: context) as? LoomScreenHost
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
        return LoomScreens.controller("business.links", context: context) as? LoomScreenHost
    default:
        return nil
    }
}
