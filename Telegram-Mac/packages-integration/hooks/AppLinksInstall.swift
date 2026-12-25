import AppWiring
import CallsUI
import ChatModeTypes
import FeatureNavigation
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SettingsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramLinks
import TelegramUtils
import WalletContext
import WalletUI

func installAppLinks() {
    var links = AppLinks(window: { mainWindow })
    links.accounts = {
        var accounts: [AccountContext] = []
        appDelegate?.enumerateAccountContexts { accounts.append($0) }
        return accounts
    }
    if #available(macOS 10.15, *) { links.wallet = AppWalletLinks() }
    links.conference = conferencePreview
    links.faq = { resolveFaq(context: $0) }
    links.plugin = { TelegramLoomPlugins.link($0, context: $1.concrete) }
    links.loginCode = { appDelegate?.applyExternalLoginCode($0) }
    #if APP_STORE
    links.update = { _ in execute(inapp: .external(link: itunesAppLink, false)) }
    #else
    links.update = { appDelegate?.checkForUpdates($0) }
    #endif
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
            WalletUI.walletEnsureSigningAccess(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: walletContext, window: context.window) {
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
        withAvailableWallet(context: resolver.context.concrete) { resolver.sendGrams(request, $0, $1) }
    }
}

private extension LinkResolver {
    @available(macOS 10.15, *)
    func sendGrams(_ data: ParsedSendGramsLink, _ context: AccountContext, _ walletContext: WalletContext) {
        switch data {
        case .invalid: LoomAppUI.toast(L.inAppLinks.invalidWalletLink, for: window)
        case .wallet, .staking:
            WalletUI.showWallet(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: walletContext, for: window, opensStaking: data == .staking)
        case let .send(recipient, amount):
            switch walletContext.stateValue.phase {
            case .empty, .creating, .failed:
                WalletUI.showWallet(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: walletContext, for: window)
            case .restoring, .wallet:
                switch recipient {
                case let .address(address):
                    LoomScreens.present(WalletLoomScreens.transferScreen(address), context: context, state: ["initialAddress": .string(address), "initialAmount": amount.map { .int(Int($0)) } ?? .null], native: ["wallet": walletContext], window: window)
                case let .username(username):
                    _ = pending(namedPeer(username, context: context) |> take(1)).start(next: { peer in
                        let user = peer?._asPeer() as? TelegramUser
                        guard let user else {
                            LoomAppUI.toast(L.alert.userDoesntExists, for: window)
                            return
                        }
                        let completed = {
                            LoomModals.closeAll(in: window)
                            context.pushChat(user.id)
                        }
                        LoomScreens.present("wallet.send", context: context, state: ["initialAmount": amount.map { .int(Int($0)) } ?? .null], native: ["wallet": walletContext, "peer": user, "completed": completed], window: window)
                    })
                }
            }
        }
    }
}
