import AppAnalytics
import InputDataUI
import TelegramContext
import LoomAppKit

public enum BusinessLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("business.hours", bundle: .module)
        LoomScreenRegistry.register("business.links", bundle: .module)
        LoomScreenRegistry.register("business.timezones", bundle: .module)
        LoomScreenRegistry.register("business.linkname", bundle: .module)
        LoomScreenRegistry.register("business.hours.day", bundle: .module)
        LoomScreenRegistry.register("business.quickreplyname", bundle: .module)
        LoomScreenRegistry.register("business.quickreplies", bundle: .module)
        LoomScreenRegistry.register("business.chatbot", bundle: .module)
        LoomScreenRegistry.registerScreen("business.location", bundle: .module, requiresAccount: true) { _, _ in LoomScreenConfiguration() }
    }
}

public func BusinessChatbotController(context: any AccountContextProtocol) -> LoomScreenHost? {
    LoomScreens.controller("business.chatbot", context: context) as? LoomScreenHost
}

public func BusinessIntroController(context: any AccountContextProtocol) -> LoomScreenHost? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(.bundled(id: "business.intro", bundle: .module), environment: environment, account: context) as? LoomScreenHost
}

public enum BusinessMessageType: String {
    case away
    case greetings

    var analytics: AnalyticsScreen { self == .away ? .settingsBusinessAway : .settingsBusinessGreeting }
}

public func BusinessMessageController(context: any AccountContextProtocol, type: BusinessMessageType) -> LoomScreenHost? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(.bundled(id: "business.message", bundle: .module), environment: environment, account: context, state: ["kind": .string(type.rawValue)], meta: ["analytics": .string(type.analytics.rawValue)]) as? LoomScreenHost
}

public func BusinessQuickReplyController(context: any AccountContextProtocol) -> LoomScreenHost {
    LoomScreens.controller("business.quickreplies", context: context) as? LoomScreenHost ?? LoomScreenHost()
}
