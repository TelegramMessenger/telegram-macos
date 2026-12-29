import AppWiring
import InputDataUI
import LoomCore
import LoomUI
import TelegramLinks
import WalletContext
import WalletUI

func installAppLinks() {
    var links = AppLinks(window: { mainWindow }, handlesPluginLinks: true)
    links.accounts = {
        var accounts: [AccountContext] = []
        appDelegate?.enumerateAccountContexts { accounts.append($0) }
        return accounts
    }
    if #available(macOS 10.15, *) { links.wallet = AppWalletLinks() }
    links.loginCode = { appDelegate?.applyExternalLoginCode($0) }
    links.isClosed = { $0.isExternal && appDelegate?.supportAccountContextValue?.chats.isOpen($0) != true }
    installLinks(links)
}

@available(macOS 10.15, *)
private func withAvailableWallet(context: AccountContext, _ action: @escaping (AccountContext, WalletContext) -> Void) {
    context.withWalletAvailability { [weak context] available in
        guard let context else { return }
        guard available else {
            LoomAppUI.toast(L.inAppLinks.walletUnavailable, for: context.window)
            return
        }
        guard let walletContext = context.walletContext else { return }
        action(context, walletContext)
    }
}

@available(macOS 10.15, *)
private struct AppWalletLinks: WalletLinks {
    func isConnect(_ link: String) -> Bool { WalletContext.isTonConnectUrl(link) }
    func connects(_ link: String, _ context: any AppAccountContext) -> Bool { context.concrete.walletContext != nil && isConnect(link) }

    func connect(_ link: String, _ context: any AppAccountContext) {
        withAvailableWallet(context: context.concrete) { context, walletContext in
            WalletUI.walletEnsureSigningAccess(context: context, walletContext: walletContext, window: context.window) {
                walletContext.processTonConnectUrl(link)
            }
        }
    }

    func transfers(_ link: String) -> Bool { WalletContext.transferAddress(from: link) != nil }

    func transfer(_ link: String, _ resolver: LinkResolver) {
        withAvailableWallet(context: resolver.context.concrete) { context, walletContext in
            LoomScreens.present(WalletLoomScreens.transferScreen(link), context: context, state: ["initialAddress": .string(link)], native: ["wallet": walletContext])
        }
    }

    func send(_ request: ParsedSendGramsLink, _ resolver: LinkResolver) {
        withAvailableWallet(context: resolver.context.concrete) { context, wallet in
            wallet.openGramsLink(request, context: context, window: resolver.window, pending: resolver.pending)
        }
    }
}
