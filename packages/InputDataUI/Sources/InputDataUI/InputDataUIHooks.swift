import Foundation
import LoomAppKit; import Colors
import InputView
import TelegramTheme

public protocol LoomMutableTextInput: AnyObject {
    var allowsTextMutation: (() -> Bool)? { get set }
}

public struct InputDataUIHooks {
    public let mainWindow: () -> Window
    public let loomEnvironment: (TelegramPresentationTheme) -> LoomUIEnvironment?
    public let globalLinkExecutor: () -> TextViewInteractions
    public let hostingInputSuffixText: (LoomUIEnvironment, String) -> LoomUIEnvironment

    public init(mainWindow: @escaping () -> Window,
                loomEnvironment: @escaping (TelegramPresentationTheme) -> LoomUIEnvironment? = { _ in nil },
                globalLinkExecutor: @escaping () -> TextViewInteractions = { TextViewInteractions() },
                hostingInputSuffixText: @escaping (LoomUIEnvironment, String) -> LoomUIEnvironment = { base, _ in base }) {
        self.mainWindow = mainWindow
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
