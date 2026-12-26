import Foundation
import AppAnalytics
import FeatureNavigation
import InputDataUI
import InputView
import LoomCore
import PlatformServices
import TelegramContext
import TelegramTheme

public extension AppAction where Input == (ChatTextInputState, Bool), Output == Range<String.Index>? {
    static var inputTextViewContextQueryRange: Self { .init("inputTextView.contextQueryRange") }
}

enum InputTextViewAppActions {
    static func showTranslateObserved(_ context: any AccountContextProtocol, _ window: PlatformWindow, _ from: String?, _ draft: ChatTextInputState, analyticsContext: AnalyticsContext, onUse: @escaping (ChatTextInputState) -> Void) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation(); defer { presentation.end() }
        let completion: (ChatTextInputState) -> Void = { translated in
            let currentOrigin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let presentation = currentOrigin.beginPresentation(); defer { presentation.end() }
            onUse(currentOrigin.isExcluded || currentOrigin.scope?.isValid != true ? translated.excludingAnalytics : translated)
        }
        LoomScreens.present("translate.modal", context: context, state: ["from": .string(from ?? ""), "toLang": .string(appAppearance.languageCode), "text": .string(draft.inputText)], native: ["entities": draft.messageTextEntities(), "draft": draft, "onUse": completion, "analyticsContext": origin], window: window)
    }

    static func showPremiumBoardingObserved(_ context: any AccountContextProtocol, _ window: PlatformWindow, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation(); defer { presentation.end() }
        context.showPremium(.translations, features: true, in: window, analyticsContext: origin)
    }
}
