import Foundation
import AppAnalytics
import ChatCore
import InputView
import PlatformServices
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import RichTextEditorViews
import RichTextEditorCore
import InputDataUI

@available(macOS 10.15, *)
public extension AppAction where Input == Void, Output == (any ChatWalletContext)? {
    static var chatInputWalletContext: Self { .init("chatInput.walletContext") }
}

public enum ChatInputAppActions {
    private static func withPresentation<T>(_ context: any AccountContextProtocol, _ inherited: AnalyticsContext, _ body: (AnalyticsContext) -> T) -> T {
        let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: inherited)
        let presentation = current.beginPresentation()
        defer { presentation.end() }
        return body(current)
    }

    public static func presentTranslation(_ context: any AccountContextProtocol, _ from: String?, _ toLang: String, _ draft: ChatTextInputState, alwaysUsePeerId: PeerId?, analyticsContext: AnalyticsContext, onUse: @escaping (ChatTextInputState) -> Void, onSend: @escaping (ChatTextInputState) -> Void, source: LoomModalSource) {
        withPresentation(context, analyticsContext) { origin in
            func guarded(_ callback: @escaping (ChatTextInputState) -> Void) -> (ChatTextInputState) -> Void {
                { translated in
                    withPresentation(context, origin) { current in
                        callback(current.isExcluded || current.scope?.isValid != true ? translated.excludingAnalytics : translated)
                    }
                }
            }
            LoomScreens.present("translate.modal", context: context, state: ["from": .string(from ?? ""), "toLang": .string(toLang), "text": .string(draft.inputText)], native: ["entities": draft.messageTextEntities(), "draft": draft, "alwaysUsePeerId": alwaysUsePeerId as Any, "analyticsContext": origin, "onUse": guarded(onUse), "onSend": guarded(onSend)], source: source)
        }
    }

    public static func presentRichTranslation(_ context: any AccountContextProtocol, _ from: String?, _ toLang: String, _ text: String, _ entities: [MessageTextEntity], _ blocks: [Block], analyticsContext: AnalyticsContext, onUse: @escaping ([Block], AnalyticsContext) -> Void) {
        withPresentation(context, analyticsContext) { origin in
            let use: ([Block]) -> Void = { translated in
                withPresentation(context, origin) { onUse(translated, $0) }
            }
            LoomScreens.present("translate.modal", context: context, state: ["from": .string(from ?? ""), "toLang": .string(toLang), "text": .string(text)], native: ["entities": entities, "richBlocks": blocks, "analyticsContext": origin, "onUseRich": use])
        }
    }

}

@available(macOS 10.15, *)
public struct ChatInputWalletHooks {
    public var normalizeTransferAddress: (String) -> String?

    public init(normalizeTransferAddress: @escaping (String) -> String? = { _ in nil }) {
        self.normalizeTransferAddress = normalizeTransferAddress
    }
}

public enum ChatInputUIHooks {
    public static var bindAudio: (any AccountContextProtocol, @escaping (String) -> MediaResource?, @escaping (String) -> Void) -> (key: String, close: () -> Void) = { _, _, _ in ("", {}) }
    public static var wallet: Any?

    @available(macOS 10.15, *)
    public static var walletHooks: ChatInputWalletHooks { wallet as! ChatInputWalletHooks }
}
