import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import TelegramLinks
import InputDataUI
import ChatHistoryModel
import TelegramCallsCore
import ChatModeTypes
import AppAnalytics

public protocol ChatInterfaceSyntaxTheme: AnyObject {
}

public protocol ChatInterfaceForwardAction: NavigationModalAction {
    var ids: [MessageId] { get }
}

public protocol ChatInterfaceInlineResultAction: NavigationModalAction {
    var payload: String { get }
}

public protocol ChatInterfaceController: ViewController {
    var chatInteraction: ChatInteraction { get }
    func inheritAnalyticsContext(_ inherited: AnalyticsContext)
}

public enum ChatInterfaceInAppLink {
    case external(link: String, Bool)
    case followResolvedName(link: String, username: String, postId: Int32?, forceProfile: Bool, context: any AccountContextProtocol, action: ChatInitialAction?, callback: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void)
    case botInvite(link: String)
    case joinchat(link: String, String, context: any AccountContextProtocol, callback: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void)
    case wallpaper(link: String, context: any AccountContextProtocol, preview: WallpaperPreview)
    case theme(link: String, context: any AccountContextProtocol, name: String)
    case instantView(link: String, webpage: TelegramMediaWebpage, anchor: String?)
    case other
}

public extension AppAction where Input == Void, Output == Void {
    static var chatInterfaceFreezeAlert: Self { .init("chatInterface.freezeAlert") }
}

public extension AppAction where Input == String, Output == Signal<Peer?, NoError> {
    static var chatInterfaceResolveUsername: Self { .init("chatInterface.resolveUsername") }
}

public extension AppAction where Input == (PeerId, Bool, GroupCallSummary), Output == Signal<GroupCallPanelData?, GetCurrentGroupCallError> {
    static var chatInterfaceMakeGroupCallPanelData: Self { .init("chatInterface.makeGroupCallPanelData") }
}

public extension AppAction where Input == (ChatInterfaceTempState, PeerId, Int64?), Output == Void {
    static var chatInterfaceSetTempState: Self { .init("chatInterface.setTempState") }
}

public extension AppAction where Input == Void, Output == InputSources {
    static var chatInterfaceInputSource: Self { .init("chatInterface.inputSource") }
}

public extension AppAction where Input == (ReplyMarkupButtonAction.PeerTypes, String), Output == Void {
    static var chatInterfaceShareSwitchInlineQuery: Self { .init("chatInterface.shareSwitchInlineQuery") }
}

public extension AppAction where Input == (String, EnginePeer, MessageActionUrlAuthResult.ClientData?, MessageActionUrlAuthResult.Flags, MessageActionUrlSubject, [String]?, EnginePeer.Id?), Output == Void {
    static var chatInterfaceShowLoginWidgetConfirmation: Self { .init("chatInterface.showLoginWidgetConfirmation") }
}

public extension AppAction where Input == String, Output == ChatInterfaceInAppLink {
    static var chatInterfaceUrlPreviewInAppLink: Self { .init("chatInterface.urlPreviewInAppLink") }
}

public extension AppAction where Input == Void, Output == Signal<Bool, NoError> {
    static var chatInterfaceNewsFeedEnabled: Self { .init("chatInterface.newsFeedEnabled") }
}

public struct ChatInterfaceHooks {
    public let executeUrl: (ChatInteraction, String) -> Void
    public let executeConfirmedUrl: (ChatInteraction, String) -> Void
    public let makeNewPollController: (ChatInteraction, Bool?) -> ModalViewController?
    public let makeTopicIconFile: (String, Int32, Bool) -> TelegramMediaFile
    public let peerIsForum: (Peer) -> Bool

    public init(executeUrl: @escaping (ChatInteraction, String) -> Void,
                executeConfirmedUrl: @escaping (ChatInteraction, String) -> Void,
                makeNewPollController: @escaping (ChatInteraction, Bool?) -> ModalViewController?,
                makeTopicIconFile: @escaping (String, Int32, Bool) -> TelegramMediaFile,
                peerIsForum: @escaping (Peer) -> Bool) {
        self.executeUrl = executeUrl
        self.executeConfirmedUrl = executeConfirmedUrl
        self.makeNewPollController = makeNewPollController
        self.makeTopicIconFile = makeTopicIconFile
        self.peerIsForum = peerIsForum
    }

    private static var _shared: ChatInterfaceHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: ChatInterfaceHooks {
        if let value = _shared {
            return value
        }
        preconditionFailure("ChatInterfaceHooks.install must be called before chat interface is used")
    }

    public static func install(_ hooks: ChatInterfaceHooks) {
        assert(Thread.isMainThread, "ChatInterfaceHooks.install must be called on the main thread")
        _shared = hooks
    }
}

public func installChatInterfaceHooks(_ hooks: ChatInterfaceHooks) {
    ChatInterfaceHooks.install(hooks)
}
