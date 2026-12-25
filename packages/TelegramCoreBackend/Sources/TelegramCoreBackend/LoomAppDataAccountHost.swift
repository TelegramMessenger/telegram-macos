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
@_exported import TelegramWalletBackend

extension LoomAppDataAccountHooks {
    public typealias AIShortcuts = (store: AIShortcutStore, changes: Signal<Int, NoError>, changed: () -> Void, hasContents: () -> Bool, hasChat: () -> Bool, edit: (AIShortcut?, String, LoomCall) -> Void, run: (AIShortcut) -> Void)
    public typealias AIProfile = (store: AIAssistantConversations, changes: Signal<Void, NoError>, taskChanges: Signal<Void, NoError>, chatAgents: (Int64) -> [Int], chatAgentHooks: (Int, Int64) -> [LocalAgentHook], agentName: (Int) -> String?, addAgent: (Int, Int64, Int32, @escaping (String?) -> Void) -> Void, removeAgent: (Int, Int64, @escaping (String?) -> Void) -> Void, chatAction: (String, Int32, Value, LoomCall) -> Void, agentAction: (String, LocalAgentCustomAgent?, LocalAgentGroup?, [Int], String?, LoomCall) -> Void, askName: (String, String, LoomCall, @escaping (String) -> Void) -> Void, deleteGroup: (Int32, @escaping (Bool) -> Void) -> Bool, openNav: (String, [String: Value], [String: Any], ((Value) -> Void)?) -> Bool, openAccess: (String, String, @escaping () -> Void) -> Void, close: () -> Void, showError: (LocalAgentError) -> Void, setAnimation: (TelegramMediaFile?, @escaping () -> Void) -> Bool, agent: LocalAgentCustomAgent?, group: LocalAgentGroup?, missingGroupError: (Int) -> String)
    public typealias AISidebar = (store: AIAssistantConversations, changes: Signal<Void, NoError>, taskChanges: Signal<Void, NoError>, groupsSupported: Bool, groupsFeature: String, hooks: () -> [LocalAgentHook], isBlank: (Int32) -> Bool, isBusy: (Int32) -> Bool, group: (AIAssistantConversation) -> LocalAgentGroup?, groupPeer: (AIAssistantConversation) -> Peer?, agentPeers: ([LocalAgentCustomAgent]) -> [Int: Peer], settle: () -> Void, updatePeers: ([Peer]) -> Void, setAnimatedAvatars: ([String: (LocalAgentAvatar, TelegramMediaFile)], @escaping (String) -> Void) -> Void, dragSection: (String, CGFloat, Bool, [String], LoomCall) -> Void, observeTab: (Bool, Bool, LoomCall, @escaping (Value) -> Void) -> () -> Void, setTab: (Bool, Bool) -> Void, uiAction: (String, Value, Value, Any?, LoomCall, @escaping (String, Int) -> Void) -> Void)
    public typealias AIUI = (openAgentCreator: (LoomCall, String) -> Void, createGroup: (LoomCall, String, String, [Int]) -> Void, pickChat: (LoomCall, @escaping (PeerId) -> Void) -> Void, pickEmoji: (LoomCall, String, @escaping (String, Int64?) -> Void) -> Void, openDictatorRelease: (String) -> Void, clearHistory: () -> Void, openHarness: (Bool) -> Void, shortcuts: (LoomCall) -> AIShortcuts?, profile: (LoomCall) -> AIProfile?, animatedEmojies: (Set<String>) -> Signal<[String: StickerPackItem], NoError>, saveAgentEditor: (LoomCall, String, String, Bool, @escaping (LocalAgentError?) -> Void) -> Void, sidebar: (LoomCall) -> AISidebar?)
    private var additions: LoomWalletAndAssistant? { features as? LoomWalletAndAssistant }
    public var walletIcons: (LoomCall) -> WalletIcons? { get { additions?.wallet.walletIcons ?? { _ in nil } } nonmutating set { additions?.wallet.walletIcons = newValue } }
    public var aiUI: AIUI? { get { additions?.aiUI } nonmutating set { additions?.aiUI = newValue } }
    public init(context: any AccountContextProtocol & LoomWalletAccount, present: @escaping ([Peer], LoomCall) -> Void,
                visibility: Signal<LoomTelegramReadVisibility, NoError>, openPeer: @escaping (PeerId, LoomCall) -> Void,
                openMessage: @escaping (MessageId, LoomCall) -> Void, openURL: @escaping (String, LoomCall) -> Void,
                share: @escaping (String, LoomCall) -> Void, block: @escaping (PeerId, Bool, LoomCall) -> Void) {
        self.init(context: context, visibility: visibility)
        (self.present, self.openPeer, self.openMessage, self.openURL, self.share, self.block) = (present, openPeer, openMessage, openURL, share, block)
        features = LoomWalletAndAssistant()
    }
}

final class LoomWalletAndAssistant: LoomBackendFeatures {
    let wallet = LoomWalletFeatures()
    var aiUI: LoomAppDataAccountHooks.AIUI?

    func observe(_ requestRead: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        wallet.observe(requestRead, call, backend, emit)
    }

    func observe(_ requestRead: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (Value) -> Void) -> (() -> Void)? {
        backend.aiAssistantObserve(requestRead, call, emit)
    }

    func signal(_ requestRead: LoomReadRequest, _ backend: LoomAppDataAccountBackend) -> AppDataSignal? { wallet.signal(requestRead, backend) }

    func perform(_ requestAction: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        backend.aiAssistantPerform(requestAction, call) || wallet.perform(requestAction, call, backend)
    }

    func write(_ requestWrite: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        backend.aiAssistantWrite(requestWrite, call) || wallet.write(requestWrite, call, backend)
    }
}
