import InputDataUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public enum WebAppLoomScreens {
    public static func register() {
        AppActions.register(.featureOpenMainMiniApp) { context, bot in
            BrowserStateContext.get(context).open(tab: .mainapp(bot: bot, source: .generic))
        }
        AppActions.register(.featureOpenAttachMenuBot) { openWebBot($1.0, context: $0, analyticsContext: $1.1) }
        AppActions.register(.featureOpenInstantView) { context, page in
            BrowserStateContext.get(context).open(tab: .instantView(url: page.0, webPage: page.1, anchor: page.2))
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
