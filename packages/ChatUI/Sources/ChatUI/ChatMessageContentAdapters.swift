import Foundation
import ChatCore
import ChatMessageContent
import TelegramTheme
import InputDataUI

private let installChatMessageContentHooksOnce: Void = {
    ChatMessageContentHooks.makeMediaView = { ChatLoomMediaView(frame: $0) }
    ChatMessageContentHooks.clearChatTextSelection = { selectManager.removeAll() }
}()

func installChatMessageContentHooksIfNeeded() {
    _ = installChatMessageContentHooksOnce
}

extension ChatLoomHistoryServiceItem {
    @available(macOS 10.15, *)
    func openWalletTransfer(decryptComment: Bool, morphRegion: @escaping () -> ModalMorphRegion?) {
        guard let data = walletTransferData, let message else { return }
        let context = self.context
        let hooks = ChatHistoryUIHooks.walletHooks
        guard let wallet = hooks.walletContext(context) else { return }
        guard context.appConfiguration.getBoolValue("wallet_available", orElse: false) else {
            LoomAppUI.toast(L.chat.serviceItemWalletUnavailable, for: context.window)
            return
        }
        wallet.showTransaction(context: context, data: data, timestamp: message.timestamp, decrypt: decryptComment, source: .region(morphRegion))
    }
}

@available(macOS 10.15, *)
extension ChatWalletTransferAnimation {
    convenience init(chatInteraction: ChatInteraction, tableView: ChatHistoryViewport) {
        self.init(chatInteraction: chatInteraction, tableView: tableView, findTransferViews: { history, visibleOnly in
            ChatLoomDrawnService.walletTransferEntries(in: history, visibleOnly: visibleOnly).map(\.surface)
        })
    }
}
