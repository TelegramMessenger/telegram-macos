import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentFeaturedAndReceiptEnvironment: AnyObject {
    func featuredStickerSets(emoji: Bool, limit: Int) -> [[String: Any]]?
    func paymentReceipt(in chat: LocalAgentChat, messageId: Int32) -> [String: Any]?
}

public extension LocalAgentFeaturedAndReceiptEnvironment {
    func featuredStickerSets(emoji: Bool, limit: Int) -> [[String: Any]]? {
        return nil
    }

    func paymentReceipt(in chat: LocalAgentChat, messageId: Int32) -> [String: Any]? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    func performFeaturedAndReceipt(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "featured_sticker_sets":
            let emoji = params["emoji"] as? Bool ?? false
            let limit = LocalAgentActionDispatcher.int(params["limit"], default: 20, range: 1 ... 100)
            return confirmIfNeeded(rule, request(L10n.featuredAndReceiptActionsViewTrendingSets(emoji ? L10n.featuredAndReceiptActionsEmoji : L10n.featuredAndReceiptActionsSticker))).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let sets = self.environment.featuredStickerSets(emoji: emoji, limit: limit) else {
                    return .failure(.failed(L10n.featuredAndReceiptActionsTrendingSetsLoadFailed))
                }
                return .success(["sets": sets, "note": L10n.featuredAndReceiptActionsInstallSetNote])
            }
        case "payment_receipt":
            return chat(params, permissions: permissions).flatMap { chat in
                self.messageId(params).flatMap { messageId in
                    self.confirmIfNeeded(rule, self.request(L10n.featuredAndReceiptActionsReadPaymentReceipt(chat.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                        guard let receipt = self.environment.paymentReceipt(in: chat, messageId: messageId) else {
                            return .failure(.failed(L10n.featuredAndReceiptActionsReceiptNotFound(Int(messageId), chat.title)))
                        }
                        return .success(receipt)
                    }
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    func featuredStickerSets(emoji: Bool, limit: Int) -> [[String: Any]]? {
        let collection = emoji ? Namespaces.OrderedItemList.CloudFeaturedEmojiPacks : Namespaces.OrderedItemList.CloudFeaturedStickerPacks
        return wait(context.account.postbox.transaction { transaction -> [[String: Any]] in
            return transaction.getOrderedListItems(collectionId: collection).prefix(limit).compactMap { item -> [String: Any]? in
                guard let featured = item.contents.get(FeaturedStickerPackItem.self) else {
                    return nil
                }
                let info = featured.info._parse()
                let installed = transaction.getItemCollectionInfo(collectionId: info.id) != nil
                var object: [String: Any] = ["title": info.title, "name": info.shortName, "count": Int(info.count), "installed": installed, "link": "https://t.me/\(emoji ? "addemoji" : "addstickers")/\(info.shortName)"]
                if featured.unread {
                    object["new"] = true
                }
                return object
            }
        }, timeout: 10)
    }

    func paymentReceipt(in chat: LocalAgentChat, messageId: Int32) -> [String: Any]? {
        guard let peerId = peerId(chat) else {
            return nil
        }
        let id = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: messageId)
        let request = context.engine.payments.requestBotPaymentReceipt(messageId: id) |> map(Optional.init) |> `catch` { _ -> Signal<BotPaymentReceipt?, NoError> in
            return .single(nil)
        }
        guard let found = wait(request |> take(1), timeout: 20), let receipt = found else {
            return nil
        }
        var object: [String: Any] = [
            "title": receipt.invoiceMedia.title,
            "description": receipt.invoiceMedia.description,
            "currency": receipt.invoice.currency,
            "total_minor_units": Int(receipt.invoiceMedia.totalAmount),
            "items": receipt.invoice.prices.map { ["label": $0.label, "amount_minor_units": Int($0.amount)] },
            "paid_at": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(receipt.date))),
            "paid_with": receipt.credentialsTitle,
            "note": "Amounts are in the currency's smallest unit (cents for USD). The receipt is a record; refunds go through the seller."
        ]
        if let tip = receipt.tipAmount, tip > 0 {
            object["tip_minor_units"] = Int(tip)
        }
        if let shipping = receipt.shippingOption {
            object["shipping"] = shipping.title
        }
        return object
    }
}
