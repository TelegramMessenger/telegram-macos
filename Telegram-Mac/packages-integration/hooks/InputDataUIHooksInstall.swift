import InputDataUI
import Foundation; import InputTextView
import LoomAppKit
import TelegramCoreBackend

func installInputDataUIHooks() {
    LoomAlertsBackend.installProgressModal()
    InputDataUIHooks.install(InputDataUIHooks(
        mainWindow: { mainWindow },
        loomEnvironment: { telegramLoomEnvironment($0) },
        globalLinkExecutor: { globalLinkExecutor }
    ))
}
