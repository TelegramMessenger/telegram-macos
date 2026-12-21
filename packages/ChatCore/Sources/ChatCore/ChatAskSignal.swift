import InputDataUI
import SwiftSignalKit
import LoomAppKit
import TelegramUtils

public func chatAsk(_ text: String, title: String? = appName, ok: String? = nil, cancel: String? = nil, option: String? = nil, destructive: Bool = false, for window: Window) -> Signal<LoomAskAnswer, NoError> {
    Signal { subscriber in
        LoomAppUI.ask(text, title: title, ok: ok, cancel: cancel, option: option, destructive: destructive, for: window) { answer in
            subscriber.putNext(answer)
            subscriber.putCompletion()
        }
        return EmptyDisposable
    }
}
