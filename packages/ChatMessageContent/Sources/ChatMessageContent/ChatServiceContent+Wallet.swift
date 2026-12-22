import Foundation
import InputDataUI
import ChatCore
import TelegramCore
import Postbox
import CurrencyFormat
import LoomCore
import TelegramTheme
import TelegramUtils

extension ChatServiceContent {
    mutating func walletText(_ action: TelegramMediaActionType) {
        let message = self.message
        let context = self.context
        let entry = self.entry
        let theme = self.theme
        let grayTextColor = self.grayTextColor
        let authorName = self.authorName
        let isIncoming = self.isIncoming
        let composer = self.composer
        switch action {
        case let .walletTonConnectRequest(flags, sessionId, _, _, _, dappName):
            guard let text = ChatServicePresentation.text("walletRequest", [
                "flags": .int(Int(flags)), "dapp": dappName.map(Value.string) ?? .null
            ]) else { return }
            let _ = composer.append(string: text, color: grayTextColor, font: LoomFont.normal(theme.fontSize))
            let servicePeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(777000))
            let messageId = message.id
            if #available(macOS 10.15, *), messageId.namespace == Namespaces.Message.Cloud, messageId.peerId == servicePeerId, message.author?.id == servicePeerId, isIncoming {
                let link = ChatHistoryLink.code(text, { [context] _ in
                    let hooks = ChatHistoryUIHooks.shared.walletHooks
                    hooks.withWalletAvailability(context) { [weak context] available in
                        guard let context else { return }
                        guard available else {
                            LoomAppUI.toast(L.chat.serviceItemWalletUnavailable, for: context.window)
                            return
                        }
                        hooks.walletContext(context)?.openChatTonConnectRequest(sessionId: sessionId, messageId: messageId)
                    }
                })
                composer.add(link: link, for: NSMakeRange(0, composer.length), color: grayTextColor)
            }
        case let .gramTransfer(amount, peerAddress, transactionId, comment, commentEncrypted, onrampProviderName):
            let conversationPeer = message.peers[message.id.peerId]
            let isUnknownSender = message.id.peerId == servicePeerId
            let peerName = conversationPeer?.compactDisplayTitle ?? authorName
            let amountText = formatGramsText(amount, maxDecimalPositions: 3)
            let plan = ChatServicePresentation.record("gramTransfer", [
                "amount": .string(amountText), "incoming": .bool(isIncoming), "unknown": .bool(isUnknownSender), "peer": .string(peerName),
                "provider": onrampProviderName.map(Value.string) ?? .null, "comment": comment.map(Value.string) ?? .null
            ])
            guard let text = plan?["text"]?.asString, let name = plan?["name"]?.asString else { return }
            let _ = composer.append(string: text, color: grayTextColor, font: LoomFont.normal(theme.fontSize))
            if let conversationPeer {
                linkPeer(conversationPeer.id, range: composer.string.nsstring.range(of: peerName))
            }
            let amountRange = composer.string.nsstring.range(of: amountText, options: .backwards)
            if amountRange.location != NSNotFound {
                composer.setFont(LoomFont.medium(theme.fontSize), range: amountRange)
            }
            if let provider = plan?["provider"]?.asString {
                let providerRange = composer.string.nsstring.range(of: provider, options: .backwards)
                if providerRange.location != NSNotFound {
                    composer.setFont(LoomFont.medium(theme.fontSize), range: providerRange)
                }
            }
            let fiatText: String?
            if let fiat = entry.additionalData.walletFiatRate {
                fiatText = formatTonFiatValue(amount, rate: fiat.unitsPerGram, currencySymbol: fiat.currencySymbol)
            } else if #available(macOS 10.15, *), let fiat = ChatHistoryUIHooks.shared.walletHooks.walletContext(context)?.chatFiatRate {
                fiatText = formatTonFiatValue(amount, rate: fiat.unitsPerGram, currencySymbol: fiat.currencySymbol)
            } else if let rate = context.appConfiguration.data?["ton_usd_rate"] as? Double, rate.isFinite, rate > 0 {
                fiatText = formatTonUsdValue(amount, rate: rate)
            } else {
                fiatText = nil
            }
            if let fiatText, let text = ChatServicePresentation.text("gramFiat", ["value": .string(fiatText)]) {
                composer.append(string: text, color: grayTextColor, font: .normal(theme.fontSize))
            }
            let pendingAttribute = message.attributes.first { $0 is PendingWalletTransferMessageAttribute } as? PendingWalletTransferMessageAttribute
            self.walletTransferData = WalletTransferData(
                amount: amount,
                isIncoming: isIncoming,
                transactionId: transactionId,
                comment: plan?["comment"]?.asString,
                commentEncrypted: commentEncrypted,
                peer: conversationPeer.flatMap(EnginePeer.init),
                peerAddress: peerAddress,
                name: name,
                operationId: pendingAttribute?.operationId,
                pendingTransactionId: pendingAttribute?.transactionId,
                textColor: grayTextColor
            )
        default:
            break
        }
    }
}
