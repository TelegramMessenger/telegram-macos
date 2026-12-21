import AppAnalytics
import InputDataUI
import Postbox
import LoomAppKit
import LoomCore
import TelegramContext

enum ChannelStatsSections {
    struct Sections {
        let controllers: [LoomScreenHost]
        let available: Value
        let origin: AnalyticsContext
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId, isChannel: Bool, monetization: Bool, stars: Bool, onlyMonetization: Bool, analyticsContext: AnalyticsContext?) -> Sections {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let lifetime = origin.beginPresentation()
        defer { lifetime.end() }
        let statistics = onlyMonetization ? nil : LoomScreens.controller(isChannel ? "channel.statistics" : "statistics.groups", context: context, native: ["peerId": peerId, "analyticsContext": origin]) as? LoomScreenHost
        let monetizationController = isChannel && monetization ? LoomScreens.controller("monetization.revenue", context: context, native: ["peerId": peerId]) as? LoomScreenHost : nil
        let starsController = isChannel && stars ? LoomScreens.controller("monetization.stars", context: context, native: ["peerId": peerId]) as? LoomScreenHost : nil
        let boosts = onlyMonetization ? nil : LoomScreens.controller("channel.booststats", context: context, native: ["peerId": peerId, "isGroup": !isChannel]) as? LoomScreenHost

        for controller in [statistics, boosts, monetizationController, starsController].compactMap({ $0 }) {
            if let current = controller.analyticsContext, current.isExcluded || current.scope?.isValid != true {
                controller.analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: current)
            } else {
                controller.analyticsContext = origin
            }
        }

        let candidates: [(LoomScreenHost?, String)] = [
            (statistics, "statistics"),
            (boosts, "boosts"),
            (monetizationController, "monetization"),
            (starsController, "stars"),
        ]
        let present = candidates.compactMap { controller, id in controller.map { ($0, id) } }
        return Sections(controllers: present.map { $0.0 }, available: .list(present.map { .string($0.1) }), origin: origin)
    }
}
