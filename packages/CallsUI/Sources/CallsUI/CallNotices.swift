import InputDataUI
import LoomCore
import Foundation; import LoomUI; import PlatformServices
import TelegramCore
import TelegramTheme

public func showCallNotice(_ event: String, _ arguments: [String], for window: PlatformWindow, onResult: @escaping (String?) -> Void) {
    var answer: String?
    CallNotices.show(event, arguments.map(Value.string), for: window, onResult: { answer = $0.asString }, onClose: { onResult(answer) })
}

enum CallNotices {
    static func show(_ event: String, _ arguments: [Value] = [], environment: LoomUIEnvironment? = InputDataUIHooks.shared.loomEnvironment(theme), libraries: LoomLibraries? = nil, for window: PlatformWindow, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) {
        guard let environment, LoomScreens.notice(.bundled(id: "calls.notices", bundle: .module), environment: environment, account: nil, event: event, arguments: arguments, libraries: libraries, for: window, onResult: onResult, onClose: onClose) else {
            onClose?()
            return
        }
    }
}
