#if DEBUG
import AppKit
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomTools
import SwiftSignalKit
import TGUIKit
import Postbox
import TelegramContext
import TelegramCore

public protocol AppLabsHistoryReader {
    func lastMessages(_ peer: PeerId, count: Int) -> Signal<[MessageHistoryEntry], NoError>
    func messagesAround(peerId: PeerId, messageId: MessageId, count: Int) -> Signal<Value, NoError>
    func historyMessages(peerId: PeerId, count: Int, cursor: TelegramReadMessageCursor?) -> Signal<Value, NoError>
    func messagePaginationWindow(peerId: PeerId, anchorId: MessageId?, count: Int, cursor: TelegramReadMessageCursor?, direction: String) -> Signal<Value, NoError>
    func messageLinkPreviews(peerId: PeerId, messageId: MessageId?, count: Int, cursor: TelegramReadMessageCursor?) -> Signal<Value, NoError>
    func messageThreadTree(peerId: PeerId, rootMessageId: MessageId, maxDepth: Int, maxNodes: Int) -> Signal<Value, NoError>
}

public protocol AppLabsEncryptedExport: AnyObject {
    var copied: Bool { get }
    var isShowingModals: Bool { get }
    func showProgress(peerTitle: String)
    func closeAll()
    func showReady(folderURL: URL)
    func copyPassword()
    func pressDone()
}

public struct AppLabsHooks {
    let loomUI: () -> LoomUIEnvironment
    let loomLibraries: () -> LoomLibraries
    let agentTools: () -> LoomAgentTools?
    let exportTheme: (URL) -> Void
    let editorConfiguration: (String, URL) -> LoomEditorConfiguration?
    let showChatList: (any AccountContextProtocol) -> Void
    let setBindings: (any AccountContextProtocol, AccountContextBindings) -> Void
    let navigateToChat: (NavigationViewController, any AccountContextProtocol, PeerId, Bool) -> Void
    let historyReader: (any AccountContextProtocol) -> any AppLabsHistoryReader
    let installLabLottieRenderer: () -> Void
    let applyColdStartStrings: (URL) -> Void
    let makeSharedContext: (AccountManager<TelegramAccountManagerTypes>, NetworkInitializationArguments, String, ValueBoxEncryptionParameters) -> any SharedAccountContextProtocol
    let makeOfflineContext: (any SharedAccountContextProtocol, Window, Account) -> any AccountContextProtocol
    let implementGroupCallSchedule: (LoomLibraries) -> Void
    let makeEncryptedExport: (Window, String, NSPasteboard) -> any AppLabsEncryptedExport
    let mountMonochromeAppearanceCard: (View, View, Bool) -> Void

    public init(
        loomUI: @escaping () -> LoomUIEnvironment,
        loomLibraries: @escaping () -> LoomLibraries,
        agentTools: @escaping () -> LoomAgentTools?,
        exportTheme: @escaping (URL) -> Void,
        editorConfiguration: @escaping (String, URL) -> LoomEditorConfiguration?,
        showChatList: @escaping (any AccountContextProtocol) -> Void,
        setBindings: @escaping (any AccountContextProtocol, AccountContextBindings) -> Void,
        navigateToChat: @escaping (NavigationViewController, any AccountContextProtocol, PeerId, Bool) -> Void,
        historyReader: @escaping (any AccountContextProtocol) -> any AppLabsHistoryReader,
        installLabLottieRenderer: @escaping () -> Void,
        applyColdStartStrings: @escaping (URL) -> Void,
        makeSharedContext: @escaping (AccountManager<TelegramAccountManagerTypes>, NetworkInitializationArguments, String, ValueBoxEncryptionParameters) -> any SharedAccountContextProtocol,
        makeOfflineContext: @escaping (any SharedAccountContextProtocol, Window, Account) -> any AccountContextProtocol,
        implementGroupCallSchedule: @escaping (LoomLibraries) -> Void,
        makeEncryptedExport: @escaping (Window, String, NSPasteboard) -> any AppLabsEncryptedExport,
        mountMonochromeAppearanceCard: @escaping (View, View, Bool) -> Void
    ) {
        self.loomUI = loomUI
        self.loomLibraries = loomLibraries
        self.agentTools = agentTools
        self.exportTheme = exportTheme
        self.editorConfiguration = editorConfiguration
        self.showChatList = showChatList
        self.setBindings = setBindings
        self.navigateToChat = navigateToChat
        self.historyReader = historyReader
        self.installLabLottieRenderer = installLabLottieRenderer
        self.applyColdStartStrings = applyColdStartStrings
        self.makeSharedContext = makeSharedContext
        self.makeOfflineContext = makeOfflineContext
        self.implementGroupCallSchedule = implementGroupCallSchedule
        self.makeEncryptedExport = makeEncryptedExport
        self.mountMonochromeAppearanceCard = mountMonochromeAppearanceCard
    }
}

public enum AppLabs {
    static var hooks: AppLabsHooks!

    public static func install(_ hooks: AppLabsHooks) {
        self.hooks = hooks
        if MediaEncryptionLab.runIfRequested() || ExportPasswordLab.runIfRequested() || OptimizeDatabaseLab.runIfRequested() || PasscodeStrengthWindowLab.runIfRequested() || MonochromeLab.runIfRequested() || LoomParityLab.runIfRequested() {
            exit(0)
        }
    }

    public static func startMediaImagesIfRequested(postbox: Postbox) {
        LoomParityLab.startMediaImagesSceneIfRequested(postbox: postbox)
    }

    public static func startAccountParityIfRequested(context: any AccountContextProtocol) {
        LoomParityLab.startAccountSceneIfRequested(context: context)
    }

    public static func startPerformanceIfRequested<Context: AccountContextProtocol>(context: Context, outputDirectory: URL) {
        SessionSoakLab.startIfRequested(context: context, outputDirectory: outputDirectory)
        ActiveUseLab.startIfRequested(context: context, outputDirectory: outputDirectory)
    }
}
#endif
