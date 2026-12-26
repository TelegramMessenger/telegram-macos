import AppWiring
import InputDataUI
import InputTextView

func installInputDataUIHooks() {
    InputDataUIHooks.install(InputDataUIHooks(mainWindow: { mainWindow }, loomEnvironment: telegramLoomEnvironment, globalLinkExecutor: { globalLinkExecutor }))
}
