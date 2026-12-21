import Foundation
import AppAnalytics
import FeatureNavigation
import InputView
import LoomAppKit
import TelegramContext

public extension AppAction where Input == (Window, String?, ChatTextInputState, AnalyticsContext, (ChatTextInputState) -> Void), Output == Void {
    static var inputTextViewShowTranslate: Self { .init("inputTextView.showTranslate") }
}

public extension AppAction where Input == ((Updated_ChatTextInputState) -> Void), Output == LoomScreenHost? {
    static var inputTextViewMakeEmojiPicker: Self { .init("inputTextView.makeEmojiPicker") }
}

public extension AppAction where Input == (ChatTextInputState, Bool), Output == Range<String.Index>? {
    static var inputTextViewContextQueryRange: Self { .init("inputTextView.contextQueryRange") }
}

enum InputTextViewAppActions {
    static func showTranslateObserved(_ context: any AccountContextProtocol, _ window: Window, _ from: String?, _ draft: ChatTextInputState, analyticsContext: AnalyticsContext, onUse: @escaping (ChatTextInputState) -> Void) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation(); defer { presentation.end() }
        let completion: (ChatTextInputState) -> Void = { translated in
            let currentOrigin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let presentation = currentOrigin.beginPresentation(); defer { presentation.end() }
            onUse(currentOrigin.isExcluded || currentOrigin.scope?.isValid != true ? translated.excludingAnalytics : translated)
        }
        AppActions.perform(.inputTextViewShowTranslate, context, (window, from, draft, origin, completion))
    }

    static func showPremiumBoardingObserved(_ context: any AccountContextProtocol, _ window: Window, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation(); defer { presentation.end() }
        FeatureNavigationAppActions.showPremiumBoardingObserved(context, window, .translations, true, nil, analyticsContext: origin)
    }
}
