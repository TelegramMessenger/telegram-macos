import Foundation
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
@_exported import TelegramEngineBackend
@_exported import TelegramScreenBackend

extension LoomAppDataAccountHooks {
    public var assistant: (any LoomPageBackend)? { (features as? LoomWalletAndAssistant)?.assistant }
    public init(wallet: (any LoomBackendFeatures)?, assistant: any LoomPageBackend, context: any AccountContextProtocol, visibility: Signal<LoomTelegramReadVisibility, NoError>) {
        self.init(context: context, visibility: visibility)
        features = LoomWalletAndAssistant(wallet: wallet, assistant: assistant)
    }
}

final class LoomWalletAndAssistant: LoomBackendFeatures {
    let wallet: (any LoomBackendFeatures)?
    let assistant: any LoomPageBackend

    init(wallet: (any LoomBackendFeatures)?, assistant: any LoomPageBackend) { (self.wallet, self.assistant) = (wallet, assistant) }

    func observe(_ requestRead: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        wallet?.observe(requestRead, call, backend, emit)
    }

    func observe(_ requestRead: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (Value) -> Void) -> (() -> Void)? {
        backend.aiAssistantObserve(requestRead, call, emit)
    }

    func signal(_ requestRead: LoomReadRequest, _ backend: LoomAppDataAccountBackend) -> AppDataSignal? { wallet?.signal(requestRead, backend) }

    func perform(_ requestAction: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        backend.aiAssistantPerform(requestAction, call) || assistant.perform(requestAction, call, backend) || wallet?.perform(requestAction, call, backend) == true
    }

    func write(_ requestWrite: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        backend.aiAssistantWrite(requestWrite, call) || wallet?.write(requestWrite, call, backend) == true
    }
}
