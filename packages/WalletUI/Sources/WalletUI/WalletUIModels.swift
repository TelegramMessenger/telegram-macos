import TelegramContext
import LoomAppKit
import InputDataUI
func walletUIWindow(_ context: any AccountContextProtocol, _ controller: LoomPresentable?) -> Window {
    return controller?.window ?? context.window
}
