import AppWiring
import InputDataUI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramTheme

enum StartChatWindows {
    static func make() -> ChatWindows<StartShared, StartContext> {
        ChatWindows(open: { parent, size, minimum in
            guard LoomPresentedWindow.presenter != nil else { return nil }
            let window = PortableWindow(size: size)
            window.orderOut(nil)
            window.minSize = TelegramStart.minimumSize(for: size, minimum: minimum)
            window.backingScaleFactor = System.backingScale
            StartMenuKeys.install(in: window)
            return StartContext(parent.account, shared: parent.sharedContext, window: window, environment: parent.loomUI, isExternal: true,
                                initialData: AccountContextInitialData(isPremium: parent.isPremium, appConfiguration: .init(value: parent.appConfiguration)))
        }, show: { chat in
            guard let window = chat.context.hostWindow as? PortableWindow else { return }
            window.rootController = chat.navigation
            window.root.addSubview(chat.split.view)
            chat.subscriptions.add((appearanceSignal |> deliverOnMainQueue).start(next: { [weak window, weak navigation = chat.navigation] in
                window?.root.backgroundColor = $0.presentation.colors.background.cgColor
                navigation?.applyAppearance($0.presentation)
            }))
        }, account: StartContext.current(for:))
    }
}
