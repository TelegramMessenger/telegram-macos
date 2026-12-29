import AppAnalytics
import InputDataUI
import TelegramCore
import TelegramContext

enum TranslateAnalytics {
    static func capture(_ context: any AccountContextProtocol, peerId: EnginePeer.Id? = nil, inherited: AnalyticsContext? = nil) -> AnalyticsContext {
        Analytics.shared.captureContext(engine: context.engine, peerId: peerId ?? context.peerId, inherited: inherited ?? Analytics.shared.unresolvedContext())
    }
    static func withPresentation<T>(_ context: any AccountContextProtocol, peerId: EnginePeer.Id? = nil, inherited: AnalyticsContext, _ body: (AnalyticsContext) -> T) -> T {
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
