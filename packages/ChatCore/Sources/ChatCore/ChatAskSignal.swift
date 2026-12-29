import InputDataUI
import SwiftSignalKit
import Foundation; import LoomCore; import LoomUI; import PlatformServices
import TelegramContext
import TelegramUtils

public func chatAsk(_ text: String, title: String? = appName, ok: String? = nil, cancel: String? = nil, option: String? = nil, destructive: Bool = false, transfer: ModalAlertData.Header.OwnershipTransferPeers? = nil, in context: any AccountContextProtocol) -> Signal<LoomAskAnswer, NoError> {
    Signal { subscriber in
        LoomAppUI.ask(text, title: title, ok: ok, cancel: cancel, option: option, destructive: destructive, transfer: transfer, for: context.window) { answer in
            subscriber.putNext(answer)
            subscriber.putCompletion()
        }
        return EmptyDisposable
    }
}
