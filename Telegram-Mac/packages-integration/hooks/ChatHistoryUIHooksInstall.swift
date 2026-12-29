import LoomCore
import TelegramCore
import SwiftSignalKit
import ChatCore
import WalletContext
import WalletUI
import InputDataUI

func installChatHistoryUIHooks() {
    if #available(macOS 10.15, *) {
        var hooks = ChatHistoryWalletHooks()
        hooks.withWalletAvailability = { $0.concrete.withWalletAvailability($1) }
        hooks.walletContext = { $0.concrete.walletContext }
        hooks.showWalletTransaction = { context, walletContext, data, timestamp, decryptComment, source in
            guard let context = context as? AccountContext, let walletContext = walletContext as? WalletContext else { return }
            let subject = WalletTransactionSubject(walletContext: walletContext, transfer: data, timestamp: timestamp)
            LoomScreens.present("wallet.transaction", context: context, state: ["fromChat": true, "decrypt": .bool(decryptComment)],
                                native: ["wallet": walletContext, "subject": subject], source: source)
        }
        hooks.resolveTonAddress = { context, address in
            context.concrete.walletContext.map { walletTonAddressActions(context: context, walletContext: $0, address: address) } ?? .single((nil, nil))
        }
        hooks.normalizeTransferAddress = { WalletContext.transferAddress(from: $0, preserveBounce: true) }
        ChatHistoryUIHooks.wallet = hooks
    } else {
        ChatHistoryUIHooks.wallet = nil
    }
}
