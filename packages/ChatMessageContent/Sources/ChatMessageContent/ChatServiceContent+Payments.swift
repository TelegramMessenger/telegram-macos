import ChatCore
import Foundation
import TelegramCore
import CurrencyFormat
import LoomApp
import ChatModeTypes
import LoomUI
import InputDataUI
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputTextView

extension ChatServiceContent {
    mutating func paymentText(_ action: TelegramMediaActionType) {
        let message = self.message
        let context = self.context
        switch action {
        case let .paymentSent(currency, totalAmount, _, isRecurringInit, isRecurringUsed):
            let paymentMessage = message.attributes.compactMap {
                ($0 as? ReplyMessageAttribute).flatMap { message.associatedMessages[$0.messageId] }
            }.last
            let invoice = paymentMessage?.anyMedia as? TelegramMediaInvoice
            let invoicePeer = paymentMessage.flatMap { $0.peers[$0.id.peerId] }
            let plan = ChatServicePresentation.record("paymentSent", [
                "amount": .string(paymentServiceAmount(totalAmount, currency: currency)), "currency": .string(currency),
                "peer": coreMessageMainPeer(message).map { .string($0.displayTitle) } ?? .null,
                "invoicePeer": invoicePeer.map { .string($0.displayTitle) } ?? .null,
                "hasInvoice": .bool(invoice != nil), "title": invoice.map { .string($0.title) } ?? .null,
                "recurringInit": .bool(isRecurringInit), "recurringUsed": .bool(isRecurringUsed)
            ])
            append(plan?["text"])
            if plan?["linkReceipt"]?.isTruthy == true, let media = invoice, let peer = invoicePeer {
                composer.add(link:inAppLink.callback("", { _ in
                    if currency == XTR {
                        context.sayIfRefused(withLoomSpinner(context.engine.payments.requestBotPaymentReceipt(messageId: message.id), progress: LoomSpinnerBinding.current, window: context.window) |> deliverOnMainQueue |> afterNext { receipt in
                            if let transactionId = receipt.transactionId {
                                let transaction = StarsContext.State.Transaction(flags: .isLocal, id: transactionId, count: .init(amount: .init(value: -media.totalAmount, nanos: 0), currency: .stars), date: message.timestamp, peer: .peer(.init(peer)), title: media.title, description: media.description, photo: media.photo, transactionDate: message.timestamp, transactionUrl: nil, paidMessageId: nil, giveawayMessageId: nil, media: [], subscriptionPeriod: nil, starGift: nil, floodskipNumber: nil, starrefCommissionPermille: nil, starrefPeerId: nil, starrefAmount: nil, paidMessageCount: nil, premiumGiftMonths: nil, adsProceedsFromDate: nil, adsProceedsToDate: nil, storyId: nil)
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
            let header = ChatTextComposer(runs: plan?["heading"], color: grayTextColor, font: .normal(theme.fontSize), bold: .medium(theme.fontSize))
            var info: ChatTextSpans?
            if plan?["useNote"]?.isTruthy == true, let note {
                info = giftNote(note, entities: entities, textColor: grayTextColor, linkColor: theme.colors.link)
            } else if let text = plan?["info"]?.asString {
                info = ChatTextSpans(text, color: grayTextColor, font: .normal(.text))
            }
            self.giftData = .init(from: authorId ?? message.id.peerId, to: message.id.peerId, text: header.label, info: info.flatMap { $0.string.isEmpty ? nil : $0 }, infoLineLimit: 4, source: .premium(days: days), ribbon: nil, uniqueAttributes: nil, giftMessage: nil, authorTitle: nil, author: nil, isPrepaidUpgrade: false, spoilersRevealed: spoilersRevealed)
            append(plan?["text"])
        case let .giveawayLaunched(stars):
            append(ChatServicePresentation.resolve("giveawayStarted", ["author": .string(authorName), "stars": stars.map { .int(Int($0)) } ?? .null]))
        case let .giveawayResults(winners, unclaimed, stars):
            append(ChatServicePresentation.resolve("giveawayResults", [
                "winners": .int(Int(winners)), "unclaimed": .int(Int(unclaimed)), "stars": .bool(stars)
            ]))
            if let messageId = message.replyAttribute?.messageId {
                composer.add(link: inAppLink.callback("", { [weak chatInteraction] _ in
                    chatInteraction?.focusMessageId(nil, .init(messageId: messageId, string: nil), .CenterEmpty)
                }), for: composer.range, color: grayTextColor)
            }
        case let .boostsApplied(boosts):
            append(ChatServicePresentation.resolve("boostsApplied", [
                "count": .int(Int(boosts)), "sender": .string(message.author?.compactDisplayTitle ?? ""), "byAccount": .bool(authorId == context.peerId)
            ]))
        case let .paymentRefunded(_, _, totalAmount, _, transactionId):
            let peerName = message.author?.compactDisplayTitle ?? ""

            append(ChatServicePresentation.resolve("refund", ["author": .string(peerName), "marker": .string(clown_space), "amount": .string(String(totalAmount))]))
            composer.insertEmbedded(.bundled(name: XTR_ICON, color: grayTextColor, resize: false), for: clown)
            
            if let peer = message.author {
                let transaction = StarsContext.State.Transaction(flags: [.isRefund], id: transactionId, count: .init(amount: .init(value: totalAmount, nanos: 0), currency: .stars), date: message.timestamp, peer: .peer(.init(peer)), title: nil, description: nil, photo: nil, transactionDate: nil, transactionUrl: nil, paidMessageId: nil, giveawayMessageId: nil, media: [], subscriptionPeriod: nil, starGift: nil, floodskipNumber: nil, starrefCommissionPermille: nil, starrefPeerId: nil, starrefAmount: nil, paidMessageCount: nil, premiumGiftMonths: nil, adsProceedsFromDate: nil, adsProceedsToDate: nil, storyId: nil)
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
            append(ChatServicePresentation.resolve("paidMessage", [
                "stars": .int(Int(stars)), "peer": .string(peerName), "author": .string(authorName),
                "byAccount": .bool(authorId == context.peerId), "refund": .bool(true)
            ]))
        case let .paidMessagesPriceEdited(stars, _):
            append(ChatServicePresentation.resolve("paidMessage", [
                "stars": .int(Int(stars)), "author": .string(authorName),
                "byAccount": .bool(authorId == context.peerId), "refund": .bool(false)
            ]))
        case let .giftTon(currency, amount, cryptoCurrency, cryptoAmount, transactionId):
            let crypto = cryptoAmount ?? 0
            let plan = currencyGiftPlan([
                "kind": .string("ton"), "amount": .string(formatCurrencyAmount(amount, currency: currency)),
                "cryptoCurrency": cryptoCurrency.map(Value.string) ?? .null,
                "cryptoAmount": cryptoCurrency.map { .string(formatCurrencyAmount(crypto, currency: $0).prettyCurrencyNumberUsd) } ?? .null
            ])
            applyCurrencyGift(plan, source: .ton(amount: isIncoming ? crypto : -crypto, date: message.timestamp, transactionId: transactionId, peer: currencyGiftPeer))
        case .suggestedPostSuccess, .suggestedPostRefund:
            append(ChatServicePresentation.suggestedPost(action, in: message, accountPeerId: context.peerId), size: .text)
        case .noPaidMessagesTokenUsed:
            let peerName = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
            append(ChatServicePresentation.resolve("noPaidMessages", ["peer": .string(peerName), "byAccount": .bool(authorId == context.peerId)]), people: [message.id.peerId])
        default:
            break
        }
    }

    private var currencyGiftPeer: EnginePeer? {
        let peer = isIncoming ? message.author : message.peers[message.id.peerId]
        return peer.flatMap(EnginePeer.init)
    }

    private func currencyGift(heading: String, info: Value?, source: ChatServicePayloads.GiftData.Source) -> ChatServicePayloads.GiftData {
        let header = LoomCoreTextBackend.Label(heading, font: .medium(theme.fontSize + 1), color: grayTextColor.cgColor)
        let description = ChatTextComposer(runs: info, color: grayTextColor, font: .normal(theme.fontSize), bold: .medium(theme.fontSize))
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
        if let heading = plan?["heading"]?.asString {
            giftData = currencyGift(heading: heading, info: plan?["info"], source: source)
        }
        append(plan?["text"])
    }
}
