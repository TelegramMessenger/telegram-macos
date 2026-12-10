import Cocoa
import AppAnalytics
import InputView
import TGUIKit
import TelegramContext
import TelegramCore

public protocol InputInlineAvatarLayer: SimpleLayer {
}

public extension AppAction where Input == (Window, Date, (Date) -> Void), Output == Void {
    static var inputTextViewShowDateSelector: Self { .init("inputTextView.showDateSelector") }
}

public extension AppAction where Input == (Window, AnalyticsContext), Output == Void {
    static var inputTextViewShowPremiumBoarding: Self { .init("inputTextView.showPremiumBoarding") }
}

public extension AppAction where Input == (Window, String?, ChatTextInputState, AnalyticsContext, (NSAttributedString) -> Void), Output == Void {
    static var inputTextViewShowTranslate: Self { .init("inputTextView.showTranslate") }
}

public extension AppAction where Input == (NSRect, EnginePeer), Output == any InputInlineAvatarLayer {
    static var inputTextViewMakeInlineAvatarLayer: Self { .init("inputTextView.makeInlineAvatarLayer") }
}

public extension AppAction where Input == ((NSAttributedString) -> Void), Output == ViewController? {
    static var inputTextViewMakeEmojiPicker: Self { .init("inputTextView.makeEmojiPicker") }
}

public extension AppAction where Input == (ChatTextInputState, Bool), Output == Range<String.Index>? {
    static var inputTextViewContextQueryRange: Self { .init("inputTextView.contextQueryRange") }
}

public enum InputTextViewAppActions {
    public static func showTranslateObserved(_ context: any AccountContextProtocol, _ window: Window, _ from: String?, _ draft: ChatTextInputState, analyticsContext: AnalyticsContext, onUse: @escaping (NSAttributedString) -> Void) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let completion: (NSAttributedString) -> Void = { translated in
            let currentOrigin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let presentation = currentOrigin.beginPresentation()
            defer { presentation.end() }
            onUse(currentOrigin.isExcluded || currentOrigin.scope?.isValid != true ? chatInputTextExcludingAnalytics(translated) : translated)
        }
        AppActions.perform(.inputTextViewShowTranslate, context, (window, from, draft, origin, completion))
    }

    public static func showPremiumBoardingObserved(_ context: any AccountContextProtocol, _ window: Window, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.inputTextViewShowPremiumBoarding, context, (window, origin))
    }
}

public struct InputTextViewHooks {
    public let checkSendingAbility: (NSEvent) -> Bool
    public var detectLanguage: (String) -> String? = { _ in nil }

    public init(checkSendingAbility: @escaping (NSEvent) -> Bool) {
        self.checkSendingAbility = checkSendingAbility
    }

    private static var installed: InputTextViewHooks?

    public static var shared: InputTextViewHooks {
        guard let hooks = installed else {
            fatalError("InputTextViewHooks.install must be called before the input view is used")
        }
        return hooks
    }

    public static func install(_ hooks: InputTextViewHooks) {
        installed = hooks
    }
}
