import Foundation
import InAppSettings
import PlatformServices; import Colors
import TelegramTheme
import TelegramUtils

public protocol LoomMutableTextInput: AnyObject {
    var allowsTextMutation: (() -> Bool)? { get set }
}

public enum InputDataUIHooks {
    public private(set) static var mainWindow: () -> HandlerWindow = { preconditionFailure("Install InputDataUIHooks before using input controllers") }
    public private(set) static var loomEnvironment: (TelegramPresentationTheme) -> LoomUIEnvironment? = { _ in nil }
    public private(set) static var globalLinkExecutor: () -> (any LinkExecutor)? = { nil }

    public static func install(mainWindow: @escaping () -> HandlerWindow, loomEnvironment: @escaping (TelegramPresentationTheme) -> LoomUIEnvironment? = { _ in nil },
                               globalLinkExecutor: @escaping () -> (any LinkExecutor)? = { nil }) {
        precondition(Thread.isMainThread)
        (self.mainWindow, self.loomEnvironment, self.globalLinkExecutor) = (mainWindow, loomEnvironment, globalLinkExecutor)
        #if !os(macOS) || LOOM_PORTABLE
        PortableWindow.commands = { KeyboardShortcut(event: $0).map(Shortcuts.shared.commands) ?? [] }
        #endif
    }
}

public extension LinkHooks {
    static var executor: (any LinkExecutor)? { InputDataUIHooks.globalLinkExecutor() }
    static func globalLinkExecutor<Executor: LinkExecutor>() -> Executor { executor as? Executor ?? Executor() }
    static func openLink(_ link: Any) { executor?.processURL(link) }
}
