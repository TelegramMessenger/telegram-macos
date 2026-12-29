import AppWiring
import ChatCore
import HTMLBubbles
import WalletUI
import TelegramCore
import WidgetSandbox

extension WidgetRequestFailure: @retroactive WalletWidgetFailure {}

extension WalletCall {
    var checked: WalletWidgetCall {
        switch self {
        case let .sendTransaction(transaction, data): return (method, data, transaction.json)
        case let .signData(signature, data): return (method, data, signature.json)
        }
    }
}

func installChatUIHooks() {
    AppHooks.installChat()
    ChatNavigationHooks.widgetWalletAvailable = { context in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else { return false }
        return widgetWalletAvailable(context)
    }
    HTMLWidgetWallet.openProfile = { context, bot, call, complete in
        guard #available(macOS 10.15, *) else { complete(.failure(.notAllowed)); return }
        openProfileWidgetWallet(context: context, bot: bot, call: call.checked) { complete($0.map(WidgetRequestAnswer.init(result:))) }
    }
    HTMLWidgetWallet.open = { context, message, call, complete in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else { complete(.failure(.notAllowed)); return }
        openWidgetWallet(context: context, message: EngineMessage(message), call: call.checked) { complete($0.map(WidgetRequestAnswer.init(result:))) }
    }
}
