import Cocoa
import TGUIKit
import TelegramTheme

public protocol LoomMutableTextInput: AnyObject {
    var allowsTextMutation: (() -> Bool)? { get set }
}

public struct InputDataUIHooks {
    public let checkSendingAbility: (NSEvent) -> Bool
    public let mainWindow: () -> Window
    public let detectExternalURL: (String) -> String?
    public let loomEnvironment: (TelegramPresentationTheme) -> LoomUIEnvironment?
    public let globalLinkExecutor: () -> TextViewInteractions
    public let hostingInputSuffixText: (LoomUIEnvironment, String) -> LoomUIEnvironment

    public init(checkSendingAbility: @escaping (NSEvent) -> Bool,
                mainWindow: @escaping () -> Window,
                detectExternalURL: @escaping (String) -> String?,
                loomEnvironment: @escaping (TelegramPresentationTheme) -> LoomUIEnvironment? = { _ in nil },
                globalLinkExecutor: @escaping () -> TextViewInteractions = { TextViewInteractions() },
                hostingInputSuffixText: @escaping (LoomUIEnvironment, String) -> LoomUIEnvironment = { base, _ in base }) {
        self.checkSendingAbility = checkSendingAbility
        self.mainWindow = mainWindow
        self.detectExternalURL = detectExternalURL
        self.loomEnvironment = loomEnvironment
        self.globalLinkExecutor = globalLinkExecutor
        self.hostingInputSuffixText = hostingInputSuffixText
    }

    private static var installed: InputDataUIHooks?

    static var current: InputDataUIHooks? {
        return installed
    }

    public static var shared: InputDataUIHooks {
        guard let hooks = installed else {
            preconditionFailure("Install InputDataUIHooks before using input controllers")
        }
        return hooks
    }

    public static func install(_ hooks: InputDataUIHooks) {
        precondition(Thread.isMainThread)
        installed = hooks
    }
}
