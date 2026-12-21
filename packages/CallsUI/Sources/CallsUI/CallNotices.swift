import InputDataUI
import LoomCore
import LoomAppKit
import TelegramCore
import TelegramTheme

public func showCallNotice(_ event: String, _ arguments: [String], for window: Window, onResult: @escaping (String?) -> Void) {
    var answer: String?
    CallNotices.show(event, arguments.map(Value.string), for: window, onResult: { answer = $0.asString }, onClose: { onResult(answer) })
}

enum CallNotices {
    static func show(_ event: String, _ arguments: [Value] = [], environment: LoomUIEnvironment? = InputDataUIHooks.shared.loomEnvironment(theme), libraries: LoomLibraries? = nil, for window: Window, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) {
        guard let environment, LoomScreens.notice(.bundled(id: "calls.notices", bundle: .module), environment: environment, account: nil, event: event, arguments: arguments, libraries: libraries, for: window, onResult: onResult, onClose: onClose) else {
            onClose?()
            return
        }
    }

    static func facts(_ error: CallSessionError) -> (kind: Value, message: Value) {
        switch error {
        case .privacyRestricted: ("privacyRestricted", .null)
        case .notSupportedByPeer: ("notSupportedByPeer", .null)
        case let .serverProvided(text): ("serverProvided", .string(text))
        case .generic: ("generic", .null)
        case .disconnected: ("disconnected", .null)
        }
    }
}
