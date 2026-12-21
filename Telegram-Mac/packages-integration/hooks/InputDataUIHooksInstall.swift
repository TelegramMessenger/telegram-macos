import InputDataUI
import InputTextView
import LoomAppKit
import TelegramCoreBackend

func installInputDataUIHooks() {
    installProgressModalLoom()
    InputDataUIHooks.install(InputDataUIHooks(
        mainWindow: { mainWindow },
        loomEnvironment: { telegramLoomEnvironment($0) },
        globalLinkExecutor: { globalLinkExecutor },
        hostingInputSuffixText: LoomInputControl.hostingSuffixText
    ))
}
