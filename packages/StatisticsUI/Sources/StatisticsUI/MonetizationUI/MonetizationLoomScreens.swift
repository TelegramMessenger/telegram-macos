import ChatModeTypes
import InputDataUI
import Postbox
import SwiftSignalKit
import LoomAppKit
import TelegramContext
import TelegramCore
import TelegramTheme

func monetizationModalButtonTheme() -> ModalTheme {
    ModalTheme(background: theme.colors.background, listBackground: theme.colors.background)
}

public extension AppAction where Input == (Message, any ChatInteractionProtocol), Output == Signal<[ContextMenuItem], NoError> {
    static var monetizationAdMenuItems: Self { .init("monetization.adMenuItems") }
}

public enum MonetizationLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("fragment.collectible", bundle: .module, requiresAccount: true) { _, _ in
            var config = LoomScreenConfiguration()
            config.buttonTheme = monetizationModalButtonTheme
            return config
        }
        LoomScreenRegistry.registerScreen("monetization.fragment_ads_info", bundle: .module, requiresAccount: true) { _, args in
            var config = LoomScreenConfiguration(meta: args.state["searchAd"]?.isTruthy == true ? ["analytics": "search.ad_info"] : [:])
            config.buttonTheme = monetizationModalButtonTheme
            if let context = args.context, let message: Message = args.native("message"), let interaction: any ChatInteractionProtocol = args.native("interaction") {
                config.state["hasAdMenu"] = .bool(true)
                config.configure = { content in
                    _ = (content as? LoomScreenModal)?.screen.hostObject("adMenu") { SponsoredAdMenu(context: context, message: message, interactions: interaction) }
                }
            }
            return config
        }
        LoomScreenRegistry.registerScreen("monetization.promo", bundle: .module, requiresAccount: true) { _, _ in
            LoomScreenConfiguration(modal: { screen, interactions, size in
                LoomScreenModal(screen, modalInteractions: interactions, size: size, chromeTheme: monetizationModalButtonTheme())
            })
        }
        LoomScreenRegistry.registerScreen("monetization.stars", bundle: .module, requiresAccount: true) { _, args in
            guard args.context != nil, let peerId = args.statisticsPeerId else { return nil }
            return LoomScreenConfiguration(state: ["peerId": .string(String(peerId.toInt64()))])
        }
        LoomScreenRegistry.registerScreen("monetization.withdraw", bundle: .module, requiresAccount: true) { _, _ in LoomScreenConfiguration() }
        LoomScreenRegistry.registerScreen("monetization.revenue", bundle: .module, requiresAccount: true) { _, arguments in
            if arguments.state["amountEntry"]?.isTruthy == true {
                return LoomScreenConfiguration(meta: [
                    "presentation": .string("modal"), "header": .bool(false), "returnKey": .string("primary"),
                    "analytics": .string("peer_info.stars_balance.withdraw"),
                ])
            }
            guard arguments.context != nil, let peerId = arguments.statisticsPeerId else { return nil }
            let onlyTon = arguments.native("onlyTonContext", as: StarsRevenueStatsContext.self) != nil
            return LoomScreenConfiguration(title: onlyTon ? L.stats.ton : nil,
                                           state: ["revenuePeerId": .string(String(peerId.toInt64())), "onlyTon": .bool(onlyTon)])
        }
    }
}
