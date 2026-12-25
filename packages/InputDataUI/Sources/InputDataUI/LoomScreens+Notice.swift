import LoomCore
import LoomUI
import PlatformServices; import Colors

public extension LoomScreens {
    @discardableResult
    static func notice(_ source: LoomScreenSource, environment: LoomUIEnvironment, account: AnyObject?, event: String, arguments: [Value] = [], state: [String: Value] = [:], libraries: LoomLibraries? = nil, for window: PlatformWindow, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) -> Bool {
        guard let content = window.contentHost, let screen = try? LoomScreenController(source, environment: environment, state: state) else { return false }
        guard screen.document.handlers.contains(where: { $0.name == event }) else { return false }
        screen.account = account
        screen.libraries = libraries
        screen.onResult = onResult
        screen.onClose = onClose
        screen.barHeight = 0
        screen._frameRect = .zero
        var closing: PlatformObservation?
        screen.popFromStack = { [weak screen] in
            closing?.cancel()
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
        closing = Platform.current.application.observeWindow(window, [.close]) { [weak screen] _ in screen?.popFromStack?() }
        screen.view.setAccessibilityElement(false)
        content.attachSlot(screen.view, below: nil)
        screen.handle(event, arguments)
        return true
    }
}
