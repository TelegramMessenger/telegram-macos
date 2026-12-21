import Cocoa
import LoomCore
import LoomUI
import LoomAppKit; import Colors

public extension LoomScreens {
    @discardableResult
    static func notice(_ source: LoomScreenSource, environment: LoomUIEnvironment, account: AnyObject?, event: String, arguments: [Value] = [], state: [String: Value] = [:], libraries: LoomLibraries? = nil, for window: Window, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) -> Bool {
        guard let content = window.contentView, let screen = try? LoomScreenController(source, environment: environment, state: state) else { return false }
        guard screen.document.handlers.contains(where: { $0.name == event }) else { return false }
        screen.account = account
        screen.libraries = libraries
        screen.onResult = onResult
        screen.onClose = onClose
        screen.barHeight = 0
        screen._frameRect = .zero
        var closing: NSObjectProtocol?
        screen.popFromStack = { [weak screen] in
            if let closing { NotificationCenter.default.removeObserver(closing) }
            closing = nil
            guard let screen else { return }
            withExtendedLifetime(screen) {
                screen.popFromStack = nil
                screen.noticeLifetime = nil
                screen.view.removeFromSuperview()
                screen.didRemovedFromStack()
            }
        }
        screen.noticeLifetime = screen
        closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { [weak screen] _ in screen?.popFromStack?() }
        screen.view.setAccessibilityElement(false)
        content.addSubview(screen.view)
        screen.handle(event, arguments)
        return true
    }
}
