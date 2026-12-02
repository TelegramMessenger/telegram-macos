import AppAnalytics
import Cocoa
import TGUIKit
import TelegramContext
import TelegramCore

public extension AppAction where Input == AnalyticsContext, Output == Void {
    static var translateShowAboutCocoonModal: Self { .init("translate.showAboutCocoonModal") }
}

public extension AppAction where Input == (String, AnalyticsContext), Output == Void {
    static var translateShareLink: Self { .init("translate.shareLink") }
}

public extension AppAction where Input == (String, String, AnalyticsContext), Output == Void {
    static var translateFollowResolvedName: Self { .init("translate.followResolvedName") }
}

public extension AppAction where Input == (Control, AnalyticsContext, (TelegramMediaFile) -> Void), Output == Void {
    static var translateShowStyleEmojiPicker: Self { .init("translate.showStyleEmojiPicker") }
}

enum TranslateAppActions {
    static func showAboutCocoonModal(_ context: any AccountContextProtocol, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.translateShowAboutCocoonModal, context, origin)
    }

    static func shareLink(_ context: any AccountContextProtocol, _ link: String, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.translateShareLink, context, (link, origin))
    }

    static func followResolvedName(_ handle: String, _ username: String, _ context: any AccountContextProtocol, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.translateFollowResolvedName, context, (handle, username, origin))
    }

    static func showStyleEmojiPicker(_ context: any AccountContextProtocol, _ control: Control, analyticsContext: AnalyticsContext, selected: @escaping (TelegramMediaFile) -> Void) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let completion: (TelegramMediaFile) -> Void = { file in
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let presentation = current.beginPresentation()
            defer { presentation.end() }
            selected(file)
        }
        AppActions.perform(.translateShowStyleEmojiPicker, context, (control, origin, completion))
    }
}
