import AppWiring
import InputDataUI
import Foundation; import InputTextView
import TelegramCoreBackend

func installInputDataUIHooks() {
    InputDataUIHooks.install(InputDataUIHooks(
        mainWindow: { mainWindow },
        loomEnvironment: { telegramLoomEnvironment($0) },
        globalLinkExecutor: { globalLinkExecutor }
    ))
}
