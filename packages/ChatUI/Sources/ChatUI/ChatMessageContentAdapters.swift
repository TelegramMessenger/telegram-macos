import Foundation
import ChatCore
import ChatMessageContent
import TelegramTheme
import InputDataUI
#if os(macOS)
import InteractiveDiamond
#endif

private let installChatMessageContentHooksOnce: Void = {
    ChatMessageContentHooks.shared = ChatMessageContentHooks(
        makeMediaView: { ChatLoomMediaView(frame: $0) },
        clearChatTextSelection: { selectManager.removeAll() },
        showSingleTimeMedia: showSingleTimeMedia
    )
}()

func installChatMessageContentHooksIfNeeded() {
    _ = installChatMessageContentHooksOnce
}

extension ChatLoomMediaView: ChatMediaHostView {}

#if os(macOS)
extension InteractiveDiamondView: @retroactive ChatWalletTransferDiamond {
    public func fly(width: CGFloat, rotationSpeed: Float, isDark: Bool, matchesCard: Bool) {
        updateWalletTransfer(width: width, rotationSpeed: rotationSpeed, completion: false, isDark: isDark, appearance: matchesCard ? .cool : .blue)
    }
}
#endif

extension ChatUnsupportedPapercutLayout {
    func frostedPanels(in rect: CGRect, offsetBy offset: CGPoint) -> [ChatFrostedPanel] {
        var result: [ChatFrostedPanel] = []
        result.append(.init(
            rect: self.panelRect(in: rect).offsetBy(dx: offset.x, dy: offset.y),
            cornerRadius: self.panelCornerRadius,
            blurTint: self.style.panelBlurTint,
            flatColor: self.style.panelColor
        ))
        result.append(.init(
            rect: self.iconRect(in: rect).offsetBy(dx: offset.x, dy: offset.y),
            cornerRadius: 0,
            blurTint: self.style.pillColor,
            flatColor: self.style.pillColor,
            mask: papercutIconMask()
        ))
        let pill = self.pillRect(in: rect)
        if pill.width > 0, pill.height > 0 {
            result.append(.init(
                rect: pill.offsetBy(dx: offset.x, dy: offset.y),
                cornerRadius: pill.height / 2.0,
                blurTint: self.style.pillColor,
                flatColor: self.style.pillColor
            ))
        }
        return result
    }
}


extension ChatLoomHistoryServiceItem {
    @available(macOS 10.15, *)
    func openWalletTransfer(decryptComment: Bool, morphRegion: @escaping () -> ModalMorphRegion?) {
        guard let data = walletTransferData, let message else { return }
        let context = self.context
        let hooks = ChatHistoryUIHooks.shared.walletHooks
        guard let wallet = hooks.walletContext(context) else { return }
        guard context.appConfiguration.getBoolValue("wallet_available", orElse: false) else {
            LoomAppUI.toast(L.chat.serviceItemWalletUnavailable, for: context.window)
            return
        }
        hooks.showWalletTransaction(context, wallet, data, message.timestamp, decryptComment, .region(morphRegion))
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
