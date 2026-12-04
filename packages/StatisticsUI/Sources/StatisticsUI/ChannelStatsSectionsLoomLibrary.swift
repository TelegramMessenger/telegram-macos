import Foundation
import AppAnalytics
import InputDataUI
import Postbox
import TGUIKit
import LoomCore
import LoomTelegram
import TelegramContext

enum ChannelStatsSectionsLoomLibrary {
    struct Sections {
        let controllers: [ViewController]
        let libraries: LoomLibraries
        let origin: AnalyticsContext
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId, isChannel: Bool, monetization: Bool, stars: Bool, onlyMonetization: Bool, analyticsContext: AnalyticsContext?) -> Sections {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let lifetime = origin.beginPresentation()
        defer { lifetime.end() }
        let statistics: ViewController?
        let monetizationController: ViewController?
        let starsController: ViewController?
        if isChannel {
            statistics = ChannelStatsViewController(context, peerId: peerId, analyticsContext: origin)
            monetizationController = monetization ? LoomScreens.controller("monetization.revenue", context: context, native: ["peerId": peerId]) : nil
            starsController = stars ? (AppActions.perform(.statisticsMakeStarMonetizationController, context, peerId) ?? nil) : nil
        } else {
            statistics = GroupStatsViewController(context, peerId: peerId, analyticsContext: origin)
            monetizationController = nil
            starsController = nil
        }
        let boosts = onlyMonetization ? nil : LoomScreens.controller("channel.booststats", context: context, native: ["peerId": peerId, "isGroup": !isChannel])

        for controller in [statistics, boosts, monetizationController, starsController].compactMap({ $0 }) {
            if let current = controller.analyticsContext, current.isExcluded || current.scope?.isValid != true {
                controller.analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: current)
            } else {
                controller.analyticsContext = origin
            }
        }

        let candidates: [(ViewController?, String)] = [
            (onlyMonetization ? nil : statistics, "statistics"),
            (boosts, "boosts"),
            (monetizationController, "monetization"),
            (starsController, "stars"),
        ]
        let present = candidates.compactMap { controller, id in controller.map { ($0, id) } }
        let available = Value.list(present.map { .string($0.1) })
        let libraries = LoomLibraries([LoomTelegramLibraries.statsSections])
        libraries.implementSource("statsSections.available") { _, _, update in
            update(available)
            return {}
        }
        return Sections(controllers: present.map { $0.0 }, libraries: libraries, origin: origin)
    }
}
