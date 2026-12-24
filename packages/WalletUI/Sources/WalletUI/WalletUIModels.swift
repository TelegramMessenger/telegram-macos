import TelegramContext
import Foundation; import LoomCore; import LoomUI; import PlatformServices
import InputDataUI
func walletUIWindow(_ context: any AccountContextProtocol, _ controller: LoomPresentable?) -> PlatformWindow {
    return controller?.window ?? context.window
}
