@_exported import ChatTranslation
import InAppSettings
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramCore

extension ChatLiveTranslateContext {
    public convenience init(peerId: PeerId, context: any AccountContextProtocol, visit: (from: String, to: String)? = nil, visibleHistory: Signal<[Message], NoError>? = nil) {
        self.init(peerId: peerId, environment: ChatTranslationEnvironment(
            engine: context.engine, accountManager: context.sharedContext.accountManager, language: appearanceSignal |> map(\.languageCode), currentLanguage: { appAppearance.languageCode },
            isAvailable: { (AppConfigTranslateState(rawValue: context.appConfiguration.getStringValue("translations_auto_enabled", orElse: "enabled")) ?? .disabled).canTranslate },
            summaryFailed: { LoomAppUI.toast($0 == .limitExceeded ? L.login.floodWait : L.unscoped.unknownError, for: context.window) }), visit: visit, visibleHistory: visibleHistory)
    }
}
