import ChatCore
import Foundation
import TelegramCore
import Postbox
import CurrencyFormat
import LoomCore
import ChatModeTypes
import LoomUI
import InputDataUI
import Strings
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputTextView

extension ChatServiceContent {
    mutating func paymentText(_ action: TelegramMediaActionType) {
        let message = self.message
        let chatInteraction = self.chatInteraction
        let context = self.context
        let theme = self.theme
        let grayTextColor = self.grayTextColor
        let authorId = self.authorId
        let authorName = self.authorName
        let isIncoming = self.isIncoming
        let composer = self.composer
        switch action {
        case let .paymentSent(currency, totalAmount, _, isRecurringInit, isRecurringUsed):
            var paymentMessage: Message?
            for case let reply as ReplyMessageAttribute in message.attributes {
                if let replied = message.associatedMessages[reply.messageId] {
                    paymentMessage = replied
                }
            }
            let invoice = paymentMessage?.anyMedia as? TelegramMediaInvoice
            let invoicePeer = paymentMessage.flatMap { $0.peers[$0.id.peerId] }
            let plan = ChatServicePresentation.record("paymentSent", [
                "amount": .string(paymentServiceAmount(totalAmount, currency: currency)), "currency": .string(currency),
                "peer": coreMessageMainPeer(message).map { .string($0.displayTitle) } ?? .null,
                "invoicePeer": invoicePeer.map { .string($0.displayTitle) } ?? .null,
                "hasInvoice": .bool(invoice != nil), "title": invoice.map { .string($0.title) } ?? .null,
                "recurringInit": .bool(isRecurringInit), "recurringUsed": .bool(isRecurringUsed)
            ])
            if let text = plan?["text"]?.asString {
                composer.append(string: text, color: grayTextColor, font: .normal(theme.fontSize))
                composer.detectBoldColorInString(with: .medium(theme.fontSize))
            }
            if plan?["linkReceipt"]?.isTruthy == true, let media = invoice, let peer = invoicePeer {
                composer.add(link:inAppLink.callback("", { _ in
                    if currency == XTR {
                        _ = withLoomSpinner(context.engine.payments.requestBotPaymentReceipt(messageId: message.id), progress: LoomSpinnerBinding.current, window: context.window).startStandalone(next: { receipt in
                            if let transactionId = receipt.transactionId {
                                let transaction = StarsContext.State.Transaction(flags: .isLocal, id: transactionId, count: .init(amount: .init(value: -media.totalAmount, nanos: 0), currency: .stars), date: message.timestamp, peer: .peer(.init(peer)), title: media.title, description: media.description, photo: media.photo, transactionDate: message.timestamp, transactionUrl: nil, paidMessageId: nil, giveawayMessageId: nil, media: [], subscriptionPeriod: nil, starGift: nil, floodskipNumber: nil, starrefCommissionPermille: nil, starrefPeerId: nil, starrefAmount: nil, paidMessageCount: nil, premiumGiftMonths: nil, adsProceedsFromDate: nil, adsProceedsToDate: nil)
                                if let modal = LoomScreens.modal("stars.transaction", context: context, state: ["fromPeerId": .string(String(context.peerId.toInt64()))], native: ["peer": messageMainPeer(.init(message)) as Any, "transaction": transaction]) {
                                    LoomScreens.present(modal, for: context.window)
                                }
                            }
                        })
                        
                    } else {
                        showPaymentReceipt(message.id, invoice: media, context: context)
                    }
                }), for: composer.range, color: grayTextColor)
            }

            if plan?["embedStars"]?.isTruthy == true {
                composer.insertEmbedded(.bundled(name: XTR_ICON, color: grayTextColor, resize: false), for: XTR)
            }
        case let .giftPremium(currency, amount, days, _, _, note, entities):
            let plan = ChatServicePresentation.record("premiumGift", [
                "days": .int(Int(days)), "currency": .string(currency), "stars": .int(Int(amount)),
                "amount": currency == XTR ? .null : .string(formatCurrencyAmount(amount, currency: currency)),
                "note": note.map(Value.string) ?? .null, "author": .string(authorName), "byAccount": .bool(authorId == context.peerId)
            ])
            guard let heading = plan?["heading"]?.asString else { return }
            let header = ChatTextComposer(boldMarked: heading, color: grayTextColor, font: .normal(theme.fontSize), bold: .medium(theme.fontSize))
            var info: ChatTextSpans?
            if plan?["useNote"]?.isTruthy == true, let note {
                info = giftNote(note, entities: entities, textColor: grayTextColor, linkColor: theme.colors.link)
            } else if let text = plan?["info"]?.asString {
                info = ChatTextSpans(text, color: grayTextColor, font: .normal(.text))
            }
            self.giftData = .init(from: authorId ?? message.id.peerId, to: message.id.peerId, text: header.label, info: info.flatMap { $0.string.isEmpty ? nil : $0 }, infoLineLimit: 4, source: .premium(days: days), ribbon: nil, uniqueAttributes: nil, giftMessage: nil, authorTitle: nil, author: nil, isPrepaidUpgrade: false, spoilersRevealed: spoilersRevealed)
            if let text = plan?["text"]?.asString {
                appendLinkingAuthor(text, color: grayTextColor, font: .normal(theme.fontSize))
            }
        case let .giveawayLaunched(stars):
            appendPaymentNotice("giveawayStarted", ["author": .string(authorName), "stars": stars.map { .int(Int($0)) } ?? .null])
        case let .giveawayResults(winners, unclaimed, stars):
            guard let text = ChatServicePresentation.text("giveawayResults", [
                "winners": .int(Int(winners)), "unclaimed": .int(Int(unclaimed)), "stars": .bool(stars)
            ]) else { return }
            composer.append(string: text, color: grayTextColor, font: LoomFont.normal(theme.fontSize))
            composer.detectBoldColorInString(with: .medium(theme.fontSize))
            
            let messageId: MessageId? = message.replyAttribute?.messageId
            
            if let messageId = messageId {
                composer.add(link: inAppLink.callback("", { [weak chatInteraction] _ in
                    chatInteraction?.focusMessageId(nil, .init(messageId: messageId, string: nil), .CenterEmpty)
                }), for: composer.range, color: grayTextColor)
            }
        case let .boostsApplied(boosts):
            appendPaymentNotice("boostsApplied", [
                "count": .int(Int(boosts)), "sender": .string(message.author?.compactDisplayTitle ?? ""), "byAccount": .bool(authorId == context.peerId)
            ])
        case let .paymentRefunded(_, _, totalAmount, _, transactionId):
            let peerName = message.author?.compactDisplayTitle ?? ""

            if let text = ChatServicePresentation.text("refund", ["author": .string(peerName), "marker": .string(clown_space), "amount": .string(String(totalAmount))]) {
                composer.append(string: text, color: grayTextColor, font: .normal(theme.fontSize))
            }
            composer.insertEmbedded(.bundled(name: XTR_ICON, color: grayTextColor, resize: false), for: clown)
            
            if let peer = message.author {
                let transaction = StarsContext.State.Transaction(flags: [.isRefund], id: transactionId, count: .init(amount: .init(value: totalAmount, nanos: 0), currency: .stars), date: message.timestamp, peer: .peer(.init(peer)), title: nil, description: nil, photo: nil, transactionDate: nil, transactionUrl: nil, paidMessageId: nil, giveawayMessageId: nil, media: [], subscriptionPeriod: nil, starGift: nil, floodskipNumber: nil, starrefCommissionPermille: nil, starrefPeerId: nil, starrefAmount: nil, paidMessageCount: nil, premiumGiftMonths: nil, adsProceedsFromDate: nil, adsProceedsToDate: nil)
                let link = inAppLink.callback("", { _ in
                    if let modal = LoomScreens.modal("stars.transaction", context: context, state: ["fromPeerId": .string(String(context.peerId.toInt64()))], native: ["peer": EnginePeer(peer), "transaction": transaction]) {
                        LoomScreens.present(modal, for: context.window)
                    }
                })
                composer.add(link: link, for: composer.range, color: grayTextColor)
            }
        case let .giftStars(currency, amount, count, _, _, transactionId):
            let plan = currencyGiftPlan(["kind": .string("stars"), "stars": .int(Int(count)), "amount": .string(formatCurrencyAmount(amount, currency: currency))])
            applyCurrencyGift(plan, source: .stars(amount: isIncoming ? count : -count, date: message.timestamp, transactionId: transactionId, peer: currencyGiftPeer))
        case let .paidMessagesRefunded(_, stars):
            let peerName = message.peers[message.id.peerId]?.compactDisplayTitle ?? authorName
            appendPaymentNotice("paidMessage", [
                "stars": .int(Int(stars)), "peer": .string(peerName), "author": .string(authorName),
                "byAccount": .bool(authorId == context.peerId), "refund": .bool(true)
            ])
        case let .paidMessagesPriceEdited(stars, _):
            appendPaymentNotice("paidMessage", [
                "stars": .int(Int(stars)), "author": .string(authorName),
                "byAccount": .bool(authorId == context.peerId), "refund": .bool(false)
            ])
        case let .giftTon(currency, amount, cryptoCurrency, cryptoAmount, transactionId):
            let crypto = cryptoAmount ?? 0
            let plan = currencyGiftPlan([
                "kind": .string("ton"), "amount": .string(formatCurrencyAmount(amount, currency: currency)),
                "cryptoCurrency": cryptoCurrency.map(Value.string) ?? .null,
                "cryptoAmount": cryptoCurrency.map { .string(formatCurrencyAmount(crypto, currency: $0).prettyCurrencyNumberUsd) } ?? .null
            ])
            applyCurrencyGift(plan, source: .ton(amount: isIncoming ? crypto : -crypto, date: message.timestamp, transactionId: transactionId, peer: currencyGiftPeer))
        case let .suggestedPostApprovalStatus(status):
            let text: String
            switch status {
            case .approved:
                text = L.chat.serviceSuggestPostStatusApproved
            case .rejected:
                text = L.chat.serviceSuggestPostStatusRejected
            }
            composer.append(string: text, color: grayTextColor, font: .normal(theme.fontSize))
        case let .suggestedPostSuccess(amount):
            let title = (message.peers[message.id.peerId] as? TelegramChannel)?.title ?? ""
            if let text = ChatServicePresentation.text("suggestedPostSuccess", ["channel": .string(title), "amount": .string(amount.fullyFormatted)]) {
                composer.append(string: text, color: grayTextColor, font: .normal(.text))
            }
        case let .suggestedPostRefund(info):
            let channel = message.peers[message.id.peerId] as? TelegramChannel
            let linked = channel?.linkedMonoforumId.flatMap { message.peers[$0] as? TelegramChannel }
            if let text = ChatServicePresentation.text("suggestedPostRefund", [
                "userInitiated": .bool(info.isUserInitiated), "monoforum": .bool(channel?.isMonoForum == true),
                "canManageLinked": .bool(linked?.hasPermission(.manageDirect) == true)
            ]) {
                composer.append(string: text, color: grayTextColor, font: .normal(.text))
            }
        case .noPaidMessagesTokenUsed:
            let peerName = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
            let plan = ChatServicePresentation.record("noPaidMessages", ["peer": .string(peerName), "byAccount": .bool(authorId == context.peerId)])
            guard let text = plan?["text"]?.asString else { return }
            composer.append(string: text, color: grayTextColor, font: .normal(theme.fontSize))
            if let start = plan?["start"]?.asInt, let length = plan?["length"]?.asInt, length > 0 {
                let range = NSRange(location: start, length: length)
                let link = inAppLink.peerInfo(link: "", peerId: message.id.peerId, action: nil, openChat: false, postId: nil, callback: chatInteraction.openInfo)
                composer.add(link: link, for: range, color: grayTextColor)
                composer.setFont(LoomFont.medium(theme.fontSize), range: range)
            }
        default:
            break
        }
    }

    private var currencyGiftPeer: EnginePeer? {
        let peer = isIncoming ? message.author : message.peers[message.id.peerId]
        return peer.flatMap(EnginePeer.init)
    }

    private func currencyGift(heading: String, info: String, source: ChatServicePayloads.GiftData.Source) -> ChatServicePayloads.GiftData {
        let header = LoomCoreTextBackend.Label(heading, font: .medium(theme.fontSize + 1), color: grayTextColor.cgColor)
        let description = ChatTextComposer(boldMarked: info, color: grayTextColor, font: .normal(theme.fontSize), bold: .medium(theme.fontSize))
        return .init(from: authorId ?? message.id.peerId, to: message.id.peerId,
                     text: header, info: description.spans(color: grayTextColor),
                     source: source, ribbon: nil, uniqueAttributes: nil, giftMessage: nil, authorTitle: nil, author: nil, isPrepaidUpgrade: false)
    }

    private func currencyGiftPlan(_ facts: [String: Value]) -> LoomRecord? {
        var input = facts
        input["author"] = .string(authorName)
        input["byAccount"] = .bool(authorId == context.peerId)
        input["servicePeer"] = .bool(authorId == servicePeerId)
        return ChatServicePresentation.record("currencyGift", input)
    }

    private mutating func applyCurrencyGift(_ plan: LoomRecord?, source: ChatServicePayloads.GiftData.Source) {
        if let heading = plan?["heading"]?.asString, let info = plan?["info"]?.asString {
            giftData = currencyGift(heading: heading, info: info, source: source)
        }
        if let text = plan?["text"]?.asString {
            appendLinkingAuthor(text, color: grayTextColor, font: .normal(theme.fontSize))
        }
    }

    private func appendPaymentNotice(_ handler: String, _ facts: [String: Value]) {
        if let text = ChatServicePresentation.text(handler, facts) {
            appendLinkingAuthor(text, color: grayTextColor, font: .normal(theme.fontSize))
        }
    }
}
