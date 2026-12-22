import InputDataUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TelegramTheme

public enum WebAppLoomScreens {
    public static func register() {
        AppActions.register(.featureOpenMainMiniApp) { context, bot in
            BrowserStateContext.get(context).open(tab: .mainapp(bot: bot, source: .generic))
        }
        AppActions.register(.featureHasOpenMiniApps) { context, _ in
            BrowserStateContext.get(context).fullState()
                |> map { $0.opened.contains { $0.data.peer != nil } }
                |> distinctUntilChanged
        }
        AppActions.register(.featureBringMiniAppsToFront) { context, _ in
            BrowserStateContext.get(context).browser?.makeKeyAndOrderFront()
        }
    }
}
