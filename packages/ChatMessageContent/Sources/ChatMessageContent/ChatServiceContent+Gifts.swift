import Colors
import ChatCore
import Foundation
import TelegramCore
import Postbox
import CurrencyFormat
import ChatHistoryModel
import ChatModeTypes
import LoomCore; import LoomUI
import Strings
import TelegramContext
import TelegramTheme
import TelegramUtils

extension ChatServiceContent {
    mutating func giftText(_ action: TelegramMediaActionType) {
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
        case let .starGift(gift, convertStars, text, entities, nameHidden, savedToProfile, convertedToStars, upgraded, canUpgrade, upgradeStars, isRefunded, isPrepaidUpgrade, _, peerId, senderId, savedId, _, giftMessageId, upgradeSeparate, auctionAcquired, toId, number):
            var info: ChatTextSpans?
            let (authorPeer, authorTitle) = releasedGiftAuthor(gift.releasedBy, color: .white)
            guard let gift = gift.generic else { break }

            let toPeer = giftRecipient(useCurrentAccount: authorId != context.peerId)
            let ownTitle = gift.title.map { title in number.map { "\(title) #\($0)" } ?? title }
            let heading: String?
            if message.id.peerId == context.peerId {
                heading = ownTitle ?? L.notification.starGiftSelfTitle
            } else if let senderId, let sender = message.peers[senderId] {
                heading = giftSenderHeading(sender)
            } else if let toId {
                if toId == context.peerId {
                    heading = ownTitle ?? L.notification.starGiftSelfTitle
                } else {
                    heading = message.peers[toId].map { L.chat.serviceStarGiftFrom($0.displayTitle) }
                }
            } else {
                heading = giftSenderHeading(nil)
            }
            let header = LoomCoreTextBackend.Label(heading ?? "", font: .medium(theme.fontSize + 1), color: grayTextColor.cgColor)

            if let text = text, !text.isEmpty {
                info = giftNote(text, entities: entities, textColor: grayTextColor, linkColor: theme.colors.link)
            } else if isRefunded {
                info = ChatTextSpans(L.chat.serviceStarGiftRefunded, color: grayTextColor, font: .normal(theme.fontSize))
            } else if let upgradeStars, upgradeStars > 0, !upgraded, message.id.peerId != context.peerId {
                let text: String
                if isIncoming {
                    text = L.chat.serviceGiftUnpackIncoming
                } else {
                    text = L.chat.serviceGiftUnpackOutgoing(toPeer?._asPeer().compactDisplayTitle ?? "")
                }
                info = ChatTextSpans(text, color: grayTextColor, font: .normal(theme.fontSize))
            } else if let convertStars {
                let text: String

                if message.id.peerId == context.peerId {
                    text = L.notification.starsGiftSubtitleSelf
                } else {
                    let displayTitle = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
                    let convertStarsString = L.star.listItemCount(Int(convertStars))

                    switch (isIncoming, savedToProfile, convertedToStars) {
                    case (true, true, _):
                        text = L.stars.starGiftTextKeptOnPageIncoming
                    case (true, false, true):
                        text = L.stars.starGiftTextConvertedIncoming(convertStarsString)
                    case (true, false, false):
                        if peerId?.namespace == Namespaces.Peer.CloudChannel {
                            text = L.stars.starGiftTextIncomingChannel(convertStarsString)
                        } else {
                            text = L.stars.starGiftTextIncoming(convertStarsString)
                        }
                    case (false, true, _):
                        text = L.stars.starGiftTextKeptOnPageOutgoing(displayTitle)
                    case (false, false, true):
                        text = L.stars.starGiftTextConvertedOutgoing(displayTitle, convertStarsString)
                    case (false, false, false):
                        text = L.stars.starGiftTextOutgoing(displayTitle, convertStarsString)
                    }
                }
                
                info = ChatTextSpans(text, color: grayTextColor, font: .normal(theme.fontSize))
            }
            
            let reference: StarGiftReference
            if let peerId, let giftMessageId {
                reference = .message(messageId: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: giftMessageId))
            } else if let peerId, let savedId {
                reference = .peer(peerId: peerId, id: savedId)
            } else {
                reference = .message(messageId: message.id)
            }

            
            let details = Star_TransactionPurpose.GiftDetails(
                gift: .generic(gift),
                convertStars: convertStars,
                text: text,
                entities: entities,
                nameHidden: nameHidden,
                savedToProfile: savedToProfile,
                converted: convertedToStars,
                upgraded: upgraded,
                reference: reference,
                sender: senderId.flatMap { message.peers[$0].flatMap(EnginePeer.init)},
                saverId: savedId,
                canUpgrade: canUpgrade,
                number: number,
                isRefunded: isRefunded,
                upgradeStars: upgradeStars
            )
            
            let ribbon: ChatServicePayloads.GiftData.Ribbon?
            if let availability = gift.availability {
                ribbon = .init(colors: GiftRibbonPalette.chatOverlay(isDark: theme.colors.isDark), text: L.star.transactionAvailabilityOf(1, Int(availability.total).prettyNumber))
            } else {
                ribbon = nil
            }
            
            
            self.giftData = .init(from: authorId ?? message.id.peerId, to: toPeer?.id ?? message.id.peerId, text: header, info: info.flatMap { $0.string.isEmpty ? nil : $0 }, infoLineLimit: 4, source: .starGift(amount: isIncoming ? gift.price : -gift.price, date: message.timestamp, from: senderId.flatMap { message.peers[$0].flatMap(EnginePeer.init)} ?? message.author.flatMap { .init($0) }, to: toPeer, details: details), ribbon: ribbon, uniqueAttributes: nil, giftMessage: nil, authorTitle: authorTitle, author: authorPeer, isPrepaidUpgrade: (upgradeStars ?? 0) > 0 && !upgraded, spoilersRevealed: spoilersRevealed)
            
            let text = genericStarGiftServiceText(
                message, authorName: authorName, accountPeerId: context.peerId, authoredByAccount: authorId == context.peerId,
                price: gift.price, upgradeStars: upgradeStars, prepaid: isPrepaidUpgrade, upgradeSeparate: upgradeSeparate,
                auctionAcquired: auctionAcquired, senderId: senderId, peerId: peerId, style: .chat(recipient: toPeer)
            )
            let _ =  composer.append(string: text, color: grayTextColor, font: LoomFont.normal(theme.fontSize))
            composer.detectBoldColorInString(with: .medium(theme.fontSize))
            
            linkAuthorName()
        case let .starGiftUnique(gift, isUpgrade, isTransferred, savedToProfile, canExportDate, transferStars, refunded, isPrepaidUpgrade, _, senderId, saverId, resaleAmount, canTransferDate, canResaleDate, dropOriginalDetailsStars, assigned, fromOffer, canCraftAt, isCrafted, giftText, giftEntities, nameHidden):


            let (authorPeer, authorTitle) = releasedGiftAuthor(gift.releasedBy, color: grayTextColor)

            if case let .unique(gift) = gift {
                let isSavedAssignment = assigned && message.id.peerId == context.account.peerId
                let isSavedOnchainPurchase = isSavedAssignment && resaleAmount?.currency == .ton
                let isDirectOnchainGift = assigned && !fromOffer && !refunded && resaleAmount?.currency == .ton
                    && message.id.peerId.namespace == Namespaces.Peer.CloudUser && message.id.peerId != context.peerId
                let explicitSender = senderId.flatMap { message.peers[$0] }
                let sender = isDirectOnchainGift && !isIncoming
                    ? (explicitSender ?? context.myPeer)
                    : (explicitSender ?? message.author)
                let senderPeer = sender.flatMap(EnginePeer.init)
                var text: String = ""
                if let messagePeer = message.peers[message.id.peerId] {
                    let peerName = senderId.flatMap { message.peers[$0]?.displayTitle } ?? messagePeer.compactDisplayTitle
                    let _: [(Int, EnginePeer.Id?)] = [(0, messagePeer.id)]
                    if isCrafted {
                        text = L.chatService.craftedUniqueCollectible
                    } else if let resaleAmount {
                        let giftString = "\(gift.title) #\(gift.number)"

                        if isSavedOnchainPurchase || isDirectOnchainGift {
                            let price = walletGramsUnitText(formatTonAmountText(resaleAmount.amount.value, maxDecimalPositions: nil))
                            if isSavedOnchainPurchase {
                                text = L.notification.starsGiftBoughtForYouself(price)
                            } else if isIncoming {
                                text = L.chat.serviceResale(sender?.displayTitle ?? peerName, giftString, price)
                            } else {
                                text = L.chat.serviceResaleYou(giftString, price, messagePeer.compactDisplayTitle)
                            }
                        } else if fromOffer {
                            if message.author?.id == context.account.peerId {
                                text = L.chat.serviceOfferSoldGift(giftString, peerName, resaleAmount.fullyFormatted)
                            } else {
                                text = L.chat.serviceOfferBoughtGift(giftString, peerName, resaleAmount.fullyFormatted)
                            }
                        } else if message.author?.id == context.account.peerId {
                            if message.id.peerId == context.account.peerId {
                                text = L.notification.starsGiftBoughtForYouself(resaleAmount.fullyFormatted)
                            } else {
                                text = L.chat.serviceResaleYou(giftString, resaleAmount.fullyFormatted, peerName)
                            }
                        } else {
                            text = L.chat.serviceResale(peerName, giftString, resaleAmount.fullyFormatted)
                        }
                    } else if isUpgrade {
                        text = uniqueGiftUpgradeServiceText(peerName: peerName, authoredByAccount: message.author?.id == context.account.peerId, isPrepaid: isPrepaidUpgrade, hasSender: senderId != nil)
                    } else if isSavedAssignment {
                        let number = gift.number > 9999 ? Int(gift.number).separatedNumber : "\(gift.number)"
                        text = "You started displaying **\(gift.title) #\(number)** on your Telegram profile page."
                    } else if isTransferred {
                        text = uniqueGiftTransferServiceText(peerName: peerName, authoredByAccount: message.author?.id == context.account.peerId)
                    }
                }
                
                
                appendLinkingAuthor(text, color: grayTextColor, font: LoomFont.normal(theme.fontSize))
                composer.detectBoldColorInString(with: .medium(.text))
                
                let details = Star_TransactionPurpose.GiftDetails(
                    gift: .unique(gift),
                    text: giftText,
                    entities: giftEntities,
                    nameHidden: nameHidden,
                    savedToProfile: savedToProfile,
                    upgraded: true,
                    transferStars: transferStars,
                    canExportDate: canExportDate,
                    reference: .message(messageId: message.id),
                    sender: senderPeer,
                    saverId: saverId,
                    canTransferDate: canTransferDate,
                    canResaleDate: canResaleDate,
                    dropOriginalDetailsStars: dropOriginalDetailsStars,
                    canCraftAt: canCraftAt,
                    craftChancePermille: gift.craftChancePermille
                )
                

                let toPeer = giftRecipient(useCurrentAccount: isDirectOnchainGift ? isIncoming : authorId != context.peerId)
                var info: ChatTextSpans?
                let heading: String
                if gift.flags.contains(.isBurned) {
                    heading = L.chat.serviceGiftBurnedHeader
                } else if isCrafted {
                    heading = L.chatService.craftedGift
                } else if message.id.peerId == context.account.peerId && !isDirectOnchainGift {
                    heading = isUpgrade ? L.notification.starGiftUpgradedTitle : L.notification.starGiftPurchasedTitle
                } else if isDirectOnchainGift {
                    heading = isIncoming
                        ? L.chat.serviceStarGiftFrom(sender?.displayTitle ?? authorName)
                        : L.chat.serviceStarGiftFor(message.peers[message.id.peerId]?.compactDisplayTitle ?? "")
                } else {
                    heading = giftSenderHeading(explicitSender)
                }
                let header = LoomCoreTextBackend.Label(heading, font: .medium(theme.fontSize + 1), color: PlatformColor.white.withAlphaComponent(0.8).cgColor)

                let giftMessage: GiftData.GiftMessage?
                if let giftText, !giftText.isEmpty {
                    let messageAttr = giftNote(giftText, entities: giftEntities, textColor: .white, linkColor: .white)
                    giftMessage = .init(peer: nameHidden ? nil : senderPeer, text: messageAttr, spoilersRevealed: spoilersRevealed)
                } else {
                    giftMessage = nil
                }

                let attributes = giftMessage == nil ? GiftData.UniqueAttributes.giftAttributes(gift) : []
                var backdropColor: PlatformColor?

                for attribute in gift.attributes {
                    switch attribute {
                    case let .backdrop(_, _, _, outerColor, _, _, _):
                        backdropColor = theme.contentFilter.apply(PlatformColor(UInt32(outerColor)))
                    default:
                        break
                    }
                }

                let ribbon: ChatServicePayloads.GiftData.Ribbon?
                if gift.flags.contains(.isBurned) {
                    ribbon = .init(colors: GiftRibbonPalette.chatRed, text: L.chat.serviceGiftRibbonBurned)
                } else if fromOffer && (!isSavedAssignment || resaleAmount != nil) {
                    if !isIncoming && !isSavedOnchainPurchase {
                        ribbon = .init(colors: GiftRibbonPalette.chatRed, text: L.chat.serviceGiftRibbonSold)
                    } else {
                        ribbon = nil
                    }
                } else {
                    ribbon = .init(colors: backdropColor.map(GiftRibbonPalette.collectible(outer:)) ?? GiftRibbonPalette.chatOverlay(isDark: false), text: L.chat.serviceGiftRibbonGift)
                }

                
                var uniqueAttributes: GiftData.UniqueAttributes?
                if !refunded {
                    uniqueAttributes = .init(header: LoomCoreTextBackend.Label("\(gift.title) #\(gift.number)", font: .medium(.header), color: PlatformColor.white.withAlphaComponent(0.8).cgColor), attributes: attributes)
                }
                
                
                if refunded {
                    info = ChatTextSpans(L.gift.upgradeRefunded, color: grayTextColor, font: .normal(theme.fontSize))
                }
                
                self.giftData = .init(from: isDirectOnchainGift && !isIncoming ? context.peerId : (authorId ?? message.id.peerId), to: isDirectOnchainGift ? (isIncoming ? context.peerId : message.id.peerId) : message.id.peerId, text: header, info: info.flatMap { $0.string.isEmpty ? nil : $0 }, infoLineLimit: 4, source: .starGift(amount: 0, date: message.timestamp, from: senderPeer, to: toPeer, details: details), ribbon: ribbon, uniqueAttributes: uniqueAttributes, giftMessage: giftMessage, authorTitle: authorTitle, author: authorPeer, isPrepaidUpgrade: false)

            } else if refunded, let gift = gift.generic {
                let toPeer = giftRecipient(useCurrentAccount: authorId != context.peerId)
                let sender = senderId.flatMap { message.peers[$0] }
                let header = LoomCoreTextBackend.Label(giftSenderHeading(sender), font: .medium(theme.fontSize + 1), color: grayTextColor.cgColor)
                let info = ChatTextSpans(L.chat.serviceStarGiftRefunded, color: grayTextColor, font: .normal(theme.fontSize))

                let details = Star_TransactionPurpose.GiftDetails(
                    gift: .generic(gift),
                    savedToProfile: savedToProfile,
                    reference: .message(messageId: message.id),
                    sender: senderId.flatMap { message.peers[$0].flatMap(EnginePeer.init)},
                    saverId: saverId,
                    isRefunded: true
                )

                self.giftData = .init(from: authorId ?? message.id.peerId, to: message.id.peerId, text: header, info: info, infoLineLimit: 4, source: .starGift(amount: 0, date: message.timestamp, from: senderId.flatMap { message.peers[$0].flatMap(EnginePeer.init)} ?? message.author.flatMap { .init($0) }, to: toPeer, details: details), ribbon: nil, uniqueAttributes: nil, giftMessage: nil, authorTitle: authorTitle, author: authorPeer, isPrepaidUpgrade: false)
            }
        case let .starGiftPurchaseOffer(gift, amount, _, _, _):
            if let gift = gift.unique {
                let giftString = "\(gift.title) #\(gift.number)"
                let peerName = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
                let text = authorId != context.peerId
                    ? L.chat.serviceOfferReceivedOffer(peerName, amount.fullyFormatted, giftString)
                    : L.chat.serviceOfferSentOffer(amount.fullyFormatted, peerName, giftString)
                composer.append(string: text, color: grayTextColor, font: .normal(theme.fontSize))
            }
        case let .starGiftPurchaseOfferDeclined(gift, amount, hasExpired):
            if let gift = gift.unique {
                let text: String
                let giftString = "\(gift.title) #\(gift.number)"
                let peerName = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
                if hasExpired {
                    if !isIncoming {
                        text = L.chatService.giftOfferExpiredOutgoing(peerName, giftString, amount.fullyFormatted)
                    } else {
                        text = L.chatService.giftOfferExpiredIncoming(peerName, giftString, amount.fullyFormatted)
                    }
                } else {
                    if !isIncoming {
                        text = L.chatService.giftOfferRejectedOutgoing(peerName, giftString, amount.fullyFormatted)
                    } else {
                        text = L.chatService.giftOfferRejectedIncoming(peerName, giftString, amount.fullyFormatted)
                    }
                }
                
                composer.append(string: text, color: grayTextColor, font: .normal(.text))
                                        
            }
        case let .starGiftOnchainOffer(offer):
            let originalMessageId = StarGiftOnchainOfferCard(message: message)?.originalMessageId
            if let originalMessageId, !offer.flags.contains([.buyer, .accepted]) {
                let details = starGiftOnchainOfferDetails(offer, timestamp: context.timestamp)
                composer.append(string: details + "\n", color: grayTextColor, font: .normal(.text))
                let linkStart = composer.length
                composer.append(string: L.channel.eventLogOriginalMessage, color: grayTextColor, font: .medium(.text))
                let linkRange = NSRange(location: linkStart, length: composer.length - linkStart)
                composer.add(link: inAppLink.callback("", { [weak chatInteraction] _ in
                    chatInteraction?.focusMessageId(nil, .init(messageId: originalMessageId, string: nil), .CenterEmpty)
                }), for: linkRange, color: grayTextColor)
                break
            }
            let price = walletGramsUnitText(formatTonAmountText(offer.amount, maxDecimalPositions: nil))
            guard let gift = offer.gift.unique else {
                composer.append(string: L.chat.serviceItemOnChainGiftOffer(price), color: grayTextColor, font: .normal(.text))
                break
            }
            let giftName = "\(gift.title) #\(gift.number)"
            if originalMessageId != nil, offer.flags.contains([.buyer, .accepted]) {
                composer.append(string: L.chat.serviceItemOfferAccepted(price, giftName), color: grayTextColor, font: .normal(.text))

                let heading = LoomCoreTextBackend.Label(spans: [.init(gift.title, font: .medium(.header), color: .white),
                                                                .init("\n#\(gift.number)", font: .medium(.text), color: PlatformColor.white.withAlphaComponent(0.65).cgColor)], color: nil)
                let attributes = GiftData.UniqueAttributes(header: heading, headerAlignment: .center,
                                                           attributes: GiftData.UniqueAttributes.giftAttributes(gift, orderForPurchase: true))
                let ribbon = GiftData.Ribbon(colors: StarGift.unique(gift).backdropColor?.last.map(GiftRibbonPalette.collectible(outer:)) ?? GiftRibbonPalette.chatOverlay(isDark: false), text: L.chat.serviceItemBought)
                self.giftData = .init(from: message.id.peerId, to: context.peerId, text: LoomCoreTextBackend.Label("", font: .normal(.text)), info: nil,
                                      source: .boughtOnchainGift(gift), ribbon: ribbon, uniqueAttributes: attributes, giftMessage: nil,
                                      authorTitle: nil, author: nil, isPrepaidUpgrade: false)
            }
        default:
            break
        }
    }

    func giftNote(_ text: String, entities: [MessageTextEntity]?, textColor: PlatformColor, linkColor: PlatformColor) -> ChatTextSpans {
        Self.giftNote(text, entities: entities, associatedMedia: message.associatedMedia, context: context, theme: theme, textColor: textColor, linkColor: linkColor)
    }

    static func giftNote(_ text: String, entities: [MessageTextEntity]?, associatedMedia: [MediaId: Media], context: any AccountContextProtocol,
                         theme: TelegramPresentationTheme, textColor: PlatformColor, linkColor: PlatformColor) -> ChatTextSpans {
        let link: (MessageTextEntityType, String) -> Any? = { type, text in
            ChatMessageEntities.linkValue(type, text: text, message: nil, context: context, openInfo: { _, _, _, _ in }, botCommand: { _ in }, hashtag: { _ in },
                                          applyProxy: { _ in }, openBank: { _ in }, openPhoneNumber: nil, openTonAddress: nil, confirm: true)
        }
        let blocks = ChatTextSpans.Blocks(quote: .init(main: textColor), code: theme.chat.bubble(false, true).activity, pre: textColor, isDark: theme.colors.isDark)
        return ChatMessageEntities.entitySpans(text, entities: entities ?? [], message: nil, context: context, fontSize: theme.fontSize, textColor: textColor,
                                               linkColor: linkColor, codeColor: textColor, emoji: .embedded(associatedMedia), blocks: blocks, link: link)
    }

    private func releasedGiftAuthor(_ id: PeerId?, color: PlatformColor) -> (EnginePeer?, LoomCoreTextBackend.Label?) {
        let peer = id.flatMap { message.peers[$0].flatMap(EnginePeer.init) }
        guard let addressName = peer?.addressName else { return (peer, nil) }
        return (peer, LoomCoreTextBackend.Label(L.star.transactionReleasedBy(addressName), font: .normal(.short), color: color.cgColor))
    }

    private func giftRecipient(useCurrentAccount: Bool) -> EnginePeer? {
        let peer = useCurrentAccount ? context.myPeer : message.peers[message.id.peerId]
        return peer.flatMap(EnginePeer.init)
    }

    private func giftSenderHeading(_ sender: Peer?) -> String {
        if let sender { return L.chat.serviceStarGiftFrom(sender.displayTitle) }
        if context.peerId == message.author?.id { return L.chat.serviceStarGiftFrom(authorName) }
        return L.chat.serviceStarGiftFor(authorName)
    }
}
