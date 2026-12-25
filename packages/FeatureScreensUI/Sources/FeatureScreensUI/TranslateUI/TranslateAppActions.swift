import AppAnalytics
import Foundation
import InputDataUI
import LoomUI
import Postbox
import TelegramContext
import TelegramCore

enum TranslateAnalytics {
    static func capture(_ context: any AccountContextProtocol, peerId: PeerId? = nil, inherited: AnalyticsContext? = nil) -> AnalyticsContext {
        Analytics.shared.captureContext(engine: context.engine, peerId: peerId ?? context.peerId, inherited: inherited ?? Analytics.shared.unresolvedContext())
    }
    static func withPresentation<T>(_ context: any AccountContextProtocol, peerId: PeerId? = nil, inherited: AnalyticsContext, _ body: (AnalyticsContext) -> T) -> T {
        let current = capture(context, peerId: peerId, inherited: inherited)
        return current.withPresentation { body(current) }
    }
}

extension AnalyticsContext {
    func apply(to screen: LoomScreenController) {
        screen.analyticsContext = self
        screen.hostModal?.analyticsContext = self
    }
}
