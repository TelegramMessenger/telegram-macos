import Foundation
import LocalAgent
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
@_exported import TelegramEngineBackend
@_exported import TelegramScreenBackend

extension LoomAppDataAccountHooks {
    public typealias AIUI = (openAgentCreator: (LoomCall, String) -> Void, createGroup: (LoomCall, String, String, [Int]) -> Void, pickChat: (LoomCall, @escaping (PeerId) -> Void) -> Void, pickEmoji: (LoomCall, String, @escaping (String, Int64?) -> Void) -> Void, openDictatorRelease: (String) -> Void, clearHistory: () -> Void, openHarness: (Bool) -> Void, animatedEmojies: (Set<String>) -> Signal<[String: StickerPackItem], NoError>, saveAgentEditor: (LoomCall, String, String, Bool, @escaping (LocalAgentError?) -> Void) -> Void)
    private var additions: LoomWalletAndAssistant? { features as? LoomWalletAndAssistant }
    public var aiUI: AIUI? { get { additions?.aiUI } nonmutating set { additions?.aiUI = newValue } }
    public init(wallet: (any LoomBackendFeatures)?, context: any AccountContextProtocol & LoomBackendContext, visibility: Signal<LoomTelegramReadVisibility, NoError>) {
        self.init(context: context, visibility: visibility)
        features = LoomWalletAndAssistant(wallet: wallet)
    }
}

final class LoomWalletAndAssistant: LoomBackendFeatures {
    let wallet: (any LoomBackendFeatures)?
    var aiUI: LoomAppDataAccountHooks.AIUI?

    init(wallet: (any LoomBackendFeatures)?) { self.wallet = wallet }

    func observe(_ requestRead: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        wallet?.observe(requestRead, call, backend, emit)
    }

    func observe(_ requestRead: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (Value) -> Void) -> (() -> Void)? {
        backend.aiAssistantObserve(requestRead, call, emit)
    }

    func signal(_ requestRead: LoomReadRequest, _ backend: LoomAppDataAccountBackend) -> AppDataSignal? { wallet?.signal(requestRead, backend) }

    func perform(_ requestAction: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        backend.aiAssistantPerform(requestAction, call) || wallet?.perform(requestAction, call, backend) == true
    }

    func write(_ requestWrite: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        backend.aiAssistantWrite(requestWrite, call) || wallet?.write(requestWrite, call, backend) == true
    }
}
