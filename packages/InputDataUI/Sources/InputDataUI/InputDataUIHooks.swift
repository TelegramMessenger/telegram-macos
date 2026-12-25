import Foundation
import InAppSettings
import PlatformServices; import Colors
import TelegramTheme
import TelegramUtils

public protocol LoomMutableTextInput: AnyObject {
    var allowsTextMutation: (() -> Bool)? { get set }
}

public struct InputDataUIHooks {
    public let mainWindow: () -> HandlerWindow
    public let loomEnvironment: (TelegramPresentationTheme) -> LoomUIEnvironment?
    public let globalLinkExecutor: () -> (any LinkExecutor)?

    public init(mainWindow: @escaping () -> HandlerWindow,
                loomEnvironment: @escaping (TelegramPresentationTheme) -> LoomUIEnvironment? = { _ in nil },
                globalLinkExecutor: @escaping () -> (any LinkExecutor)? = { nil }) {
        self.mainWindow = mainWindow
        self.loomEnvironment = loomEnvironment
        self.globalLinkExecutor = globalLinkExecutor
    }

    public private(set) static var current: InputDataUIHooks?

    public static var shared: InputDataUIHooks {
        guard let hooks = current else {
            preconditionFailure("Install InputDataUIHooks before using input controllers")
        }
        return hooks
    }

    public static func install(_ hooks: InputDataUIHooks) {
        precondition(Thread.isMainThread)
        current = hooks
        #if !os(macOS) || LOOM_PORTABLE
        PortableWindow.commands = { KeyboardShortcut(event: $0).map(Shortcuts.shared.commands) ?? [] }
        #endif
    }
}

public extension LinkHooks {
    static var executor: (any LinkExecutor)? { InputDataUIHooks.current?.globalLinkExecutor() }
    func globalLinkExecutor<Executor: LinkExecutor>() -> Executor { Self.executor as? Executor ?? Executor() }
    func openLink(_ link: Any) { Self.executor?.processURL(link) }
}
