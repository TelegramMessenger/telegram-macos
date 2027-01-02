import LoomApp
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
@_exported import TelegramEngineBackend
@_exported import TelegramScreenBackend

extension LoomAppDataAccountHooks {
    public var assistant: (any LoomPageBackend)? { features?.assistant }
    public init(wallet: (any LoomBackendFeatures)?, assistant: any LoomPageBackend, context: any AccountContextProtocol, visibility: Signal<LoomTelegramReadVisibility, NoError>) {
        self.init(context: context, visibility: visibility)
        features = (wallet, assistant, LoomAppDataAIAssistant.self)
    }
}
