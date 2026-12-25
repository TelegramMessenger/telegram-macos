import AppWiring
import ChatUI
import InputDataUI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

enum StartChatWindows {
    static func make(account: @escaping (AccountRecordId) -> StartContext?) -> ChatWindows<StartShared, StartContext> {
        ChatWindows(open: { parent, size, minimum in
            guard LoomPresentedWindow.presenter != nil else { return nil }
            let window = PortableWindow(size: size)
            window.orderOut(nil)
            (window.minSize, window.backingScaleFactor) = (minimum, System.backingScale)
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
        }, account: account, peer: { ChatController<StartContext>.binding($0)?.chatLocation.peerId }, entertainment: { _ in LoomScreenHost() }, isLocked: { .single(false) })
    }
}
