import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import CurrencyFormat
import Localization
import MessageUtils
import TelegramContext
import TelegramTheme
import TelegramUtils

extension ChatServiceContent {
    mutating func walletText(_ action: TelegramMediaActionType) {
        let message = self.message
        let chatInteraction = self.chatInteraction
        let context = self.context
        let entry = self.entry
        let theme = self.theme
        let grayTextColor = self.grayTextColor
        let authorName = self.authorName
        let isIncoming = self.isIncoming
        let nameColor = self.nameColor
        let attributedString = self.attributedString
        switch action {
        case let .walletTonConnectRequest(flags, sessionId, _, _, _, dappName):
            let text: String
            if flags & (1 << 3) != 0 {
                text = dappName.map { L.chat.serviceItemWalletRequestFromDeclined($0) } ?? L.chat.serviceItemWalletRequestDeclined
            } else if flags & (1 << 2) != 0 {
                text = dappName.map { L.chat.serviceItemWalletRequestFromAccepted($0) } ?? L.chat.serviceItemWalletRequestAccepted
            } else {
                text = dappName.map { L.chat.serviceItemWalletRequestFrom($0) } ?? L.chat.serviceItemWalletRequest
            }
            let _ = attributedString.append(string: text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
            let servicePeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(777000))
            let messageId = message.id
            if #available(macOS 10.15, *), messageId.namespace == Namespaces.Message.Cloud, messageId.peerId == servicePeerId, message.author?.id == servicePeerId, isIncoming {
                let link = ChatHistoryLink.code(text, { [context] _ in
                    let hooks = ChatHistoryUIHooks.shared.walletHooks
                    hooks.withWalletAvailability(context) { [weak context] available in
                        guard let context else { return }
                        guard available else {
                            showModalText(for: context.window, text: L.chat.serviceItemWalletUnavailable)
                            return
                        }
                        hooks.walletContext(context)?.openChatTonConnectRequest(sessionId: sessionId, messageId: messageId)
                    }
                })
                attributedString.add(link: link, for: NSMakeRange(0, attributedString.length), color: grayTextColor)
            }
        case let .gramTransfer(amount, peerAddress, transactionId, comment, commentEncrypted, onrampProviderName):
            let conversationPeer = message.peers[message.id.peerId]
            let isUnknownSender = message.id.peerId == servicePeerId
            let peerName = conversationPeer?.compactDisplayTitle ?? authorName
            let amountText = formatGramsText(amount, maxDecimalPositions: 3)
            let text: String
            let provider = onrampProviderName.flatMap { $0.isEmpty ? nil : $0 }
            if isIncoming, let provider {
                text = L.chat.serviceItemBoughtViaProvider(amountText, provider)
            } else if isIncoming && isUnknownSender {
                text = L.chat.serviceItemGramTransferUnknown(amountText)
            } else if isIncoming {
                text = L.chat.serviceItemGramTransfer(peerName, amountText)
            } else {
                text = L.chat.serviceItemGramTransferYou(peerName, amountText)
            }
            let _ = attributedString.append(string: text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
            if let conversationPeer {
                let range = attributedString.string.nsstring.range(of: peerName)
                if range.location != NSNotFound {
                    let link = ChatHistoryLink.peerInfo(link: "", peerId: conversationPeer.id, action: nil, openChat: false, postId: nil, callback: chatInteraction.openInfo)
                    attributedString.add(link: link, for: range, color: nameColor(conversationPeer.id))
                    attributedString.addAttribute(.font, value: NSFont.medium(theme.fontSize), range: range)
                }
            }
            let amountRange = attributedString.string.nsstring.range(of: amountText, options: .backwards)
            if amountRange.location != NSNotFound {
                attributedString.addAttribute(.font, value: NSFont.medium(theme.fontSize), range: amountRange)
            }
            if isIncoming, let provider {
                let providerRange = attributedString.string.nsstring.range(of: provider, options: .backwards)
                if providerRange.location != NSNotFound {
                    attributedString.addAttribute(.font, value: NSFont.medium(theme.fontSize), range: providerRange)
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
            if let fiatText {
                let _ = attributedString.append(string: L.chat.serviceItemGramTransferFiat(fiatText), color: grayTextColor, font: NSFont.normal(theme.fontSize))
            }
            let trimmedComment = comment?.trimmingCharacters(in: .whitespacesAndNewlines)
            let pendingAttribute = message.attributes.first { $0 is PendingWalletTransferMessageAttribute } as? PendingWalletTransferMessageAttribute
            self.walletTransferData = WalletTransferData(
                amount: amount,
                isIncoming: isIncoming,
                transactionId: transactionId,
                comment: trimmedComment?.isEmpty == false ? trimmedComment : nil,
                commentEncrypted: commentEncrypted,
                peer: conversationPeer.flatMap(EnginePeer.init),
                peerAddress: peerAddress,
                name: isUnknownSender ? L.chat.serviceItemUnknownUser : peerName,
                operationId: pendingAttribute?.operationId,
                pendingTransactionId: pendingAttribute?.transactionId,
                textColor: grayTextColor
            )
        default:
            break
        }
    }
}

extension ChatLoomHistoryServiceItem {
    @available(macOS 10.15, *)
    func openWalletTransfer(decryptComment: Bool, morphSource: @escaping () -> NSView?) {
        guard let data = walletTransferData, let message else { return }
        let context = self.context
        let hooks = ChatHistoryUIHooks.shared.walletHooks
        guard let wallet = hooks.walletContext(context) else { return }
        guard context.appConfiguration.getBoolValue("wallet_available", orElse: false) else {
            showModalText(for: context.window, text: L.chat.serviceItemWalletUnavailable)
            return
        }
        if let controller = hooks.makeWalletTransactionController(context, wallet, data, message.timestamp, decryptComment) {
            showModal(with: controller, for: context.window, morphSource: morphSource)
        }
    }
}
