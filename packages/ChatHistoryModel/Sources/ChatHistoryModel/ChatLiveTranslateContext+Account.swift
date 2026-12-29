@_exported import ChatTranslation
import InAppSettings
import InputDataUI
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramCore

extension ChatLiveTranslateContext {
    public convenience init(peerId: EnginePeer.Id, context: any AccountContextProtocol, visit: (from: String, to: String)? = nil, visibleHistory: Signal<[EngineRawMessage], NoError>? = nil) {
        self.init(peerId: peerId, environment: ChatTranslationEnvironment(
            engine: context.engine, accountManager: context.sharedContext.accountManager, language: appearanceSignal |> map(\.languageCode), currentLanguage: { appAppearance.languageCode },
            isAvailable: { (AppConfigTranslateState(rawValue: context.appConfiguration.getStringValue("translations_auto_enabled", orElse: "enabled")) ?? .disabled).canTranslate },
            requestFailed: { LoomAppUI.toast($0 ? L.login.floodWait : L.unscoped.unknownError, for: context.window) }), visit: visit, visibleHistory: visibleHistory)
    }
}
