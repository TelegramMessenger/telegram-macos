import Cocoa
import TGUIKit
import TelegramCore
import TGCurrencyFormatter
import Postbox
import CurrencyFormat
import Localization
import MessageTextUtils
import MessageUtils
import StarsUI
import Strings
import TelegramContext
import TelegramTheme
import TelegramUtils
import InlineStickerLayer

extension ChatServiceContent {
    mutating func paymentText(_ action: TelegramMediaActionType) {
        let message = self.message
        let peer = self.peer
        let chatInteraction = self.chatInteraction
        let context = self.context
        let theme = self.theme
        let grayTextColor = self.grayTextColor
        let authorId = self.authorId
        let authorName = self.authorName
        let isIncoming = self.isIncoming
        let attributedString = self.attributedString
        switch action {
        case let .paymentSent(currency, totalAmount, _, isRecurringInit, isRecurringUsed):
            var paymentMessage:Message?
            for attr in message.attributes {
                if let attr = attr as? ReplyMessageAttribute {
                    if let message = message.associatedMessages[attr.messageId] {
                        paymentMessage = message
                    }
                }
            }
            let media = paymentMessage?.anyMedia as? TelegramMediaInvoice
            
            if let paymentMessage = paymentMessage, let media = media, let peer = paymentMessage.peers[paymentMessage.id.peerId] {
                if isRecurringInit {
                    _ = attributedString.append(string: L.chat.servicePaymentSentRecurringInit(TGCurrencyFormatter.shared().formatAmount(totalAmount, currency: currency), peer.displayTitle, media.title), color: grayTextColor, font: NSFont.normal(theme.fontSize))
                } else if isRecurringUsed {
                    _ = attributedString.append(string: L.chat.servicePaymentSentRecurringUsed(TGCurrencyFormatter.shared().formatAmount(totalAmount, currency: currency), peer.displayTitle, media.title), color: grayTextColor, font: NSFont.normal(theme.fontSize))
                } else {
                    _ = attributedString.append(string: L.chat.servicePaymentSent1(TGCurrencyFormatter.shared().formatAmount(totalAmount, currency: currency), peer.displayTitle, media.title), color: grayTextColor, font: NSFont.normal(theme.fontSize))
                }
                attributedString.detectBoldColorInString(with: .medium(theme.fontSize))
                
                attributedString.add(link:LinkHooks.shared.callbackLink("", { _ in
                    if currency == XTR {
                        _ = showModalProgress(signal: context.engine.payments.requestBotPaymentReceipt(messageId: message.id), for: context.window).startStandalone(next: { receipt in
                            if let transactionId = receipt.transactionId {
                                let transaction = StarsContext.State.Transaction(flags: .isLocal, id: transactionId, count: .init(amount: .init(value: -media.totalAmount, nanos: 0), currency: .stars), date: message.timestamp, peer: .peer(.init(peer)), title: media.title, description: media.description, photo: media.photo, transactionDate: message.timestamp, transactionUrl: nil, paidMessageId: nil, giveawayMessageId: nil, media: [], subscriptionPeriod: nil, starGift: nil, floodskipNumber: nil, starrefCommissionPermille: nil, starrefPeerId: nil, starrefAmount: nil, paidMessageCount: nil, premiumGiftMonths: nil, adsProceedsFromDate: nil, adsProceedsToDate: nil)
                                if let modal = Star_TransactionScreen(context: context, fromPeerId: context.peerId, peer: messageMainPeer(.init(message)), transaction: transaction) {
                                    showModal(with: modal, for: context.window)
                                }
                            }
                        })
                        
                    } else {
                        ChatNavigationHooks.shared.showPaymentsReceipt(context, message.id, media, context.window)
                    }
                }), for: attributedString.range, color: grayTextColor)
            } else if let peer = coreMessageMainPeer(message) {
                if isRecurringInit {
                    _ = attributedString.append(string: L.chat.servicePaymentSentRecurringInitNoTitle(TGCurrencyFormatter.shared().formatAmount(totalAmount, currency: currency), peer.displayTitle), color: grayTextColor, font: NSFont.normal(theme.fontSize))
                } else if isRecurringUsed {
                    _ = attributedString.append(string: L.chat.servicePaymentSentRecurringUsedNoTitle(TGCurrencyFormatter.shared().formatAmount(totalAmount, currency: currency), peer.displayTitle), color: grayTextColor, font: NSFont.normal(theme.fontSize))
                } else {
                    _ = attributedString.append(string: L.chat.servicePaymentSent1NoTitle(TGCurrencyFormatter.shared().formatAmount(totalAmount, currency: currency), peer.displayTitle), color: grayTextColor, font: NSFont.normal(theme.fontSize))
                }
                attributedString.detectBoldColorInString(with: .medium(theme.fontSize))
            }
            
            if currency == XTR {
                attributedString.insertEmbedded(.embedded(name: XTR_ICON, color: grayTextColor, resize: false), for: XTR)
            }
        case let .giftPremium(currency, amount, days, _, _, text, entities):
            
            
            let header = NSMutableAttributedString()
            
            _ = header.append(string: L.gift.premiumHeader(timeIntervalString(Int(days) * 60 * 60 * 24)), color: grayTextColor, font: .normal(theme.fontSize))
            header.detectBoldColorInString(with: .medium(theme.fontSize))
            
            let info = NSMutableAttributedString()
            
            if let text = text, !text.isEmpty {
                let attr = ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: entities ?? [])], for: text, message: nil, context: context, fontSize: theme.fontSize, openInfo: { _, _, _, _ in }, textColor: grayTextColor, isDark: theme.colors.isDark, bubbled: true).mutableCopy() as! NSMutableAttributedString
                InlineStickerItem.apply(to: attr, associatedMedia: message.associatedMedia, entities: entities ?? [], isPremium: context.isPremium)
                info.append(attr)
            } else {
                info.append(string: L.gift.premiumText, color: grayTextColor, font: .normal(.text))
            }
            
            
            self.giftData = .init(from: authorId ?? message.id.peerId, to: message.id.peerId, text: TextViewLayout(header, alignment: .center), info: info.string.isEmpty ? nil : TextViewLayout(info, maximumNumberOfLines: 4, alignment: .center), source: .premium(days: days), ribbon: nil, uniqueAttributes: nil, giftMessage: nil, authorLayout: nil, author: nil, isPrepaidUpgrade: false)
            
            let text: String
            let formattedCurrency: String
            if currency == XTR {
                formattedCurrency = L.star.listItemCount(Int(amount))
            } else {
                formattedCurrency = formatCurrencyAmount(amount, currency: currency)
            }
            if authorId == context.peerId {
                
                text = L.chat.servicePremiumGiftSentYou(formattedCurrency)
            } else {
                text = L.chat.servicePremiumGiftSent(authorName, formattedCurrency)
            }
            appendLinkingAuthor(text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case let .giveawayLaunched(stars):
            let text: String
            if let stars {
                text = L.chat.serviceGiveawayStartedStars(authorName, Int(stars))
            } else {
                text = L.chat.serviceGiveawayStarted(authorName)
            }
            appendLinkingAuthor(text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case let .giveawayResults(winners, unclaimed, stars):
            var text: String
            if winners == 0 {
                text = stars ? L.chatService.giveawayResultsNoWinnersStars(Int(unclaimed)) : L.chatService.giveawayResultsNoWinners(Int(unclaimed))
            } else if unclaimed > 0 {
                text = stars ? L.chatService.giveawayResultsStars(Int(winners)) : L.chatService.giveawayResults(Int(winners))
                let winnersString = stars ? L.chatService.giveawayResultsMixedWinnersStars(Int(winners)) : L.chatService.giveawayResultsMixedWinners(Int(winners))
                let unclaimedString = stars ? L.chatService.giveawayResultsMixedUnclaimedStars(Int(unclaimed)) : L.chatService.giveawayResultsMixedUnclaimed(Int(unclaimed))
                text = winnersString + "\n" + unclaimedString
            } else {
                text = stars ? L.chatService.giveawayResultsStars(Int(winners)) : L.chatService.giveawayResults(Int(winners))
            }
            let _ = attributedString.append(string: text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
            attributedString.detectBoldColorInString(with: .medium(theme.fontSize))
            
            let messageId: MessageId? = message.replyAttribute?.messageId
            
            if let messageId = messageId {
                attributedString.add(link: LinkHooks.shared.callbackLink("", { [weak chatInteraction] _ in
                    chatInteraction?.focusMessageId(nil, .init(messageId: messageId, string: nil), .CenterEmpty)
                }), for: attributedString.range, color: grayTextColor)
            }
        case let .boostsApplied(boosts):
            let text: String
            if authorId == context.peerId {
                if boosts == 1 {
                    text = L.notification.boostSingleYou
                } else {
                    let boostsString = L.notification.boostTimes(Int(boosts), "\(boosts)")
                    text = L.notification.boostMultipleYou(boostsString)
                }
            } else {
                let peerName = message.author?.compactDisplayTitle ?? ""
                if boosts == 1 {
                    text = L.notification.boostSingle(peerName)
                } else {
                    let boostsString = L.notification.boostTimes(Int(boosts), "\(boosts)")
                    text = L.notification.boostMultiple(peerName, boostsString)
                }
            }
            appendLinkingAuthor(text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case let .paymentRefunded(_, _, totalAmount, _, transactionId):
            let peerName = message.author?.compactDisplayTitle ?? ""

            let _ = attributedString.append(string: L.chat.serviceRefund(peerName, "\(clown_space)\(totalAmount)"), color: grayTextColor, font: NSFont.normal(theme.fontSize))
            attributedString.insertEmbedded(.embedded(name: XTR_ICON, color: grayTextColor, resize: false), for: clown)
            
            if let peer = message.author {
                let transaction = StarsContext.State.Transaction(flags: [.isRefund], id: transactionId, count: .init(amount: .init(value: totalAmount, nanos: 0), currency: .stars), date: message.timestamp, peer: .peer(.init(peer)), title: nil, description: nil, photo: nil, transactionDate: nil, transactionUrl: nil, paidMessageId: nil, giveawayMessageId: nil, media: [], subscriptionPeriod: nil, starGift: nil, floodskipNumber: nil, starrefCommissionPermille: nil, starrefPeerId: nil, starrefAmount: nil, paidMessageCount: nil, premiumGiftMonths: nil, adsProceedsFromDate: nil, adsProceedsToDate: nil)
                let link = LinkHooks.shared.callbackLink("", { _ in
                    if let modal = Star_TransactionScreen(context: context, fromPeerId: context.peerId, peer: .init(peer), transaction: transaction) {
                        showModal(with: modal, for: context.window)
                    }
                })
                attributedString.add(link: link, for: attributedString.range, color: grayTextColor)
            }
        case let .giftStars(currency, amount, count, _, _, transactionId):
            
            let info = NSMutableAttributedString()
            let header = NSMutableAttributedString()
            header.append(string: L.star.listItemCount(Int(count)), color: grayTextColor, font: .medium(theme.fontSize + 1))
            
            
            _ = info.append(string: L.stars.giftServiceInfo, color: grayTextColor, font: .normal(theme.fontSize))
            info.detectBoldColorInString(with: .medium(theme.fontSize))
            
            
            self.giftData = .init(from: authorId ?? message.id.peerId, to: message.id.peerId, text: TextViewLayout(header, alignment: .center), info: TextViewLayout(info, alignment: .center), source: .stars(amount: isIncoming ? count : -count, date: message.timestamp, transactionId: transactionId, peer: isIncoming ? message.author.flatMap(EnginePeer.init) : message.peers[message.id.peerId].flatMap(EnginePeer.init)), ribbon: nil, uniqueAttributes: nil, giftMessage: nil, authorLayout: nil, author: nil, isPrepaidUpgrade: false)
            
            let text: String
            if authorId == context.peerId {
                text = L.chat.servicePremiumGiftSentYou(formatCurrencyAmount(amount, currency: currency))
            } else {
                if authorId == servicePeerId {
                    text = L.chat.servicePremiumGiftSent(L.chat.servicePremiumUnknown, formatCurrencyAmount(amount, currency: currency))
                } else {
                    text = L.chat.servicePremiumGiftSent(authorName, formatCurrencyAmount(amount, currency: currency))
                }
            }
            appendLinkingAuthor(text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case let .paidMessagesRefunded(_, stars):
            let starsString = L.star.listItemCount(Int(stars))
            let text: String
            
            
            let toPeer: Peer?
            if authorId != context.peerId {
                toPeer = context.myPeer
            } else {
                toPeer = message.peers[message.id.peerId]
            }
            
            if authorId == context.peerId {
                text = L.notification.paidMessageRefundYou(starsString, toPeer?.compactDisplayTitle ?? authorName)
            } else {
                text = L.notification.paidMessageRefund(toPeer?.compactDisplayTitle ?? authorName, starsString)
            }
            
            appendLinkingAuthor(text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case .paidMessagesPriceEdited(let stars, _):
            let starsString = L.star.listItemCount(Int(stars))
            let text: String
            if authorId == context.peerId {
                text = L.notification.paidMessagePriceChangedYou(starsString)
            } else {
                text = L.notification.paidMessagePriceChanged(authorName, starsString)
            }
            
            appendLinkingAuthor(text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case let .suggestedPostApprovalStatus(status):
            
            var peer: Peer = peer
            if let monoforumId = (peer as? TelegramChannel)?.linkedMonoforumId {
                peer = message.peers[monoforumId] ?? peer
            }
            
            let postId: MessageId?
            if let replyAttribute = message.replyAttribute {
                postId = replyAttribute.messageId
            } else {
                postId = nil
            }
            
            self.suggestPostStatus = SuggestPostData(status: status, messageId: postId, peer: peer, isIncoming: isIncoming)
        case let .giftTon(currency, amount, cryptoCurrency, cryptoAmount, transactionId):
            
            let cryptoAmount = cryptoAmount ?? 0
            
            let info = NSMutableAttributedString()
            let header = NSMutableAttributedString()
            let formatted: String
            if let cryptoCurrency {
                formatted = formatCurrencyAmount(cryptoAmount, currency: cryptoCurrency).prettyCurrencyNumberUsd + " " + cryptoCurrency
            } else {
                formatted = formatCurrencyAmount(amount, currency: currency)
            }
            
            header.append(string: formatted, color: grayTextColor, font: .medium(theme.fontSize + 1))
            
            
            _ = info.append(
                string: L.chat.serviceTonGiftInfo,
                color: grayTextColor,
                font: .normal(theme.fontSize)
            )
            info.detectBoldColorInString(with: .medium(theme.fontSize))
            
            
            self.giftData = .init(from: authorId ?? message.id.peerId, to: message.id.peerId, text: TextViewLayout(header, alignment: .center), info: TextViewLayout(info, alignment: .center), source: .ton(amount: isIncoming ? cryptoAmount : -cryptoAmount, date: message.timestamp, transactionId: transactionId, peer: isIncoming ? message.author.flatMap(EnginePeer.init) : message.peers[message.id.peerId].flatMap(EnginePeer.init)), ribbon: nil, uniqueAttributes: nil, giftMessage: nil, authorLayout: nil, author: nil, isPrepaidUpgrade: false)
            
            
            let text: String
            if authorId == context.peerId {
                text = L.chat.servicePremiumGiftSentYou(formatCurrencyAmount(amount, currency: currency))
            } else {
                if authorId == servicePeerId {
                    text = L.chat.servicePremiumGiftSent(L.chat.servicePremiumUnknown, formatCurrencyAmount(amount, currency: currency))
                } else {
                    text = L.chat.servicePremiumGiftSent(authorName, formatCurrencyAmount(amount, currency: currency))
                }
            }
            appendLinkingAuthor(text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case let .suggestedPostSuccess(amount):
            var isUser = true
            var channelName: String = ""
            if let peer = message.peers[message.id.peerId] as? TelegramChannel {
                channelName = peer.title
                if peer.isMonoForum, let linkedMonoforumId = peer.linkedMonoforumId, let mainChannel = message.peers[linkedMonoforumId] as? TelegramChannel, mainChannel.hasPermission(.manageDirect) {
                    isUser = false
                }
            }
            let _ = isUser
            
            let amountString: String = amount.fullyFormatted
            
            attributedString.append(string: L.chat.serviceSuggestPostSuccessReceived(channelName, amountString), color: grayTextColor, font: .normal(.text))
        case let .suggestedPostRefund(info):
            var isUser = true
            if let peer = message.peers[message.id.peerId] as? TelegramChannel {
                if peer.isMonoForum, let linkedMonoforumId = peer.linkedMonoforumId, let mainChannel = message.peers[linkedMonoforumId] as? TelegramChannel, mainChannel.hasPermission(.manageDirect) {
                    isUser = false
                }
            }
            let text: String
            if info.isUserInitiated {
                if isUser {
                    text = L.chat.serviceSuggestPostRefundedUser
                } else {
                    text = L.chat.serviceSuggestPostRefundedOther
                }
            } else {
                text = L.chat.serviceSuggestPostRefundedDeleted
            }
            attributedString.append(string: text, color: grayTextColor, font: .normal(.text))
        case .noPaidMessagesTokenUsed:
            let peerName = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
            let serviceText = noPaidMessagesTokenUsedText(peerName: peerName, isAuthor: authorId == context.peerId)
            let _ = attributedString.append(string: serviceText.text, color: grayTextColor, font: .normal(theme.fontSize))
            if serviceText.peerRange.location != NSNotFound, serviceText.peerRange.length > 0 {
                let link = ChatHistoryLink.peerInfo(link: "", peerId: message.id.peerId, action: nil, openChat: false, postId: nil, callback: chatInteraction.openInfo)
                attributedString.add(link: link, for: serviceText.peerRange, color: grayTextColor)
                attributedString.addAttribute(.font, value: NSFont.medium(theme.fontSize), range: serviceText.peerRange)
            }
        default:
            break
        }
    }
}
