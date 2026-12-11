import ChatModeTypes
import InputDataUI
import Localization
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore

public extension AppAction where Input == String, Output == String {
    static var monetizationFormatPhoneNumber: Self { .init("monetization.formatPhoneNumber") }
}

public extension AppAction where Input == (Message, any ChatInteractionProtocol), Output == Signal<[ContextMenuItem], NoError> {
    static var monetizationAdMenuItems: Self { .init("monetization.adMenuItems") }
}

public extension AppAction where Input == PeerId, Output == ViewController? {
    static var monetizationMakeAffiliatePeerController: Self { .init("monetization.makeAffiliatePeerController") }
}

public extension AppAction where Input == Void, Output == Int32 {
    static var monetizationMinChannelRestrictAdsLevel: Self { .init("monetization.minChannelRestrictAdsLevel") }
}

public extension AppAction where Input == (Peer, ChannelBoostStatus, MyBoostStatus, Int32), Output == Void {
    static var monetizationShowAdBoosts: Self { .init("monetization.showAdBoosts") }
}

public enum MonetizationChartKind: Equatable {
    case hourlyStep
    case currency(String)
}

public protocol MonetizationChartBuilder: AnyObject {
    func setSkeleton(_ id: String, seriesCount: Int) -> Value
    func clear(_ id: String)
    func update(_ id: String, graph: StatsGraph?, kind: MonetizationChartKind, seriesCount: Int, rate: Double, loadDetails: ((StatsGraph, Int64) -> Signal<StatsGraph?, NoError>)?) -> Value
}

public extension AppAction where Input == Void, Output == any MonetizationChartBuilder {
    static var monetizationMakeChartBuilder: Self { .init("monetization.makeChartBuilder") }
}

public extension AppAction where Input == (PeerId, EnginePeer?, StarsContext.State.Transaction), Output == ModalViewController? {
    static var monetizationMakeStarTransactionModal: Self { .init("monetization.makeStarTransactionModal") }
}

public extension AppAction where Input == TelegramMediaFile, Output == any LoomHostedLayer {
    static var monetizationMakeGiftStickerLayer: Self { .init("monetization.makeGiftStickerLayer") }
}

public extension AppAction where Input == StarsContext.State.Transaction, Output == (title: String, date: String, detail: String?) {
    static var monetizationTransactionRowPresentation: Self { .init("monetization.transactionRowPresentation") }
}

public enum MonetizationLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("monetization.withdraw", bundle: .module) { context, arguments in
            guard let balance = arguments.native("balance", as: StarsAmount.self),
                  let updates = arguments.native("updates", as: Signal<StarsRevenueStatsContextState, NoError>.self) else {
                return nil
            }
            let withdraw = arguments.native("withdraw", as: ((Int64) -> Void).self) ?? { _ in }
            return StarWithdrawLoomLibrary.make(context: context, balance: balance, updates: updates, withdraw: withdraw)
        }
        LoomScreenRegistry.registerScreen("monetization.revenue", bundle: .module, requiresAccount: true) { _, arguments in
            if arguments.state["amountEntry"]?.isTruthy == true {
                return LoomScreenConfiguration(
                    meta: [
                        "presentation": .string("modal"),
                        "header": .bool(false),
                        "returnKey": .string("primary"),
                        "analytics": .string("peer_info.stars_balance.withdraw"),
                    ]
                )
            }
            guard let context = arguments.context,
                  let peerId = arguments.native("peerId", as: PeerId.self)
                    ?? arguments.state["peerId"]?.asInt.map({ PeerId(Int64($0)) })
                    ?? arguments.state["peerId"]?.asString.flatMap(Int64.init).map({ PeerId($0) }) else {
                return nil
            }
            let onlyTonContext = arguments.native("onlyTonContext", as: StarsRevenueStatsContext.self)
            let capabilities = FragmentMonetizationLoomLibrary.make(context: context, peerId: peerId, onlyTonContext: onlyTonContext)
            return LoomScreenConfiguration(
                title: onlyTonContext.map { _ in L.stats.ton },
                libraries: capabilities.libraries,
                images: capabilities.images
            )
        }
    }
}
