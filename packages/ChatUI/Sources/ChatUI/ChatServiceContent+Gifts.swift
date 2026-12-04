import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import CurrencyFormat
import AlertsUI
import ChatHistoryModel
import Localization
import MessageUtils
import Strings
import TelegramContext
import TelegramTheme
import TelegramUtils
import InlineStickerLayer
import UniqueGiftBackground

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
        let attributedString = self.attributedString
        switch action {
        case let .starGift(gift, convertStars, text, entities, nameHidden, savedToProfile, convertedToStars, upgraded, canUpgrade, upgradeStars, isRefunded, isPrepaidUpgrade, _, peerId, senderId, savedId, _, giftMessageId, upgradeSeparate, auctionAcquired, toId, number):
            let info = NSMutableAttributedString()
            let header = NSMutableAttributedString()
            
            
            let authorPeer: EnginePeer?
            if let authorId = gift.releasedBy {
                authorPeer = message.peers[authorId].flatMap(EnginePeer.init)
            } else {
                authorPeer = nil
            }
            
            let authorLayout: TextViewLayout?
            if let authorPeer, let addressName = authorPeer.addressName {
                authorLayout = TextViewLayout(
                    .initialize(
                        string: L.star.transactionReleasedBy(addressName),
                        color: .white,
                        font: .normal(.short)
                    ),
                    maximumNumberOfLines: 1,
                    truncationType: .middle
                )
            } else {
                authorLayout = nil
            }
            
            
            guard let gift = gift.generic else {
                break
            }
            
           
            let toPeer: EnginePeer?
            if authorId != context.peerId {
                toPeer = context.myPeer.flatMap { .init($0) }
            } else {
                toPeer = message.peers[message.id.peerId].flatMap( { .init($0) })
            }
            
            var headerTitle: String? = nil
            if let title = gift.title {
                headerTitle = gift.title
                if let number {
                    headerTitle = title + " #\(number)"
                }
            }
            
            if message.id.peerId == context.peerId {
                header.append(string: headerTitle ?? L.notification.starGiftSelfTitle, color: grayTextColor, font: .medium(theme.fontSize + 1))
            } else {
                if let senderId, let author = message.peers[senderId] {
                    header.append(string: L.chat.serviceStarGiftFrom("\(author.displayTitle)"), color: grayTextColor, font: .medium(theme.fontSize + 1))
                } else {
                    if let toId {
                        if toId == context.peerId {
                            header.append(string: headerTitle ?? L.notification.starGiftSelfTitle, color: grayTextColor, font: .medium(theme.fontSize + 1))
                        } else if let author = message.peers[toId] {
                            header.append(string: L.chat.serviceStarGiftFrom("\(author.displayTitle)"), color: grayTextColor, font: .medium(theme.fontSize + 1))
                        }
                    } else if context.peerId == message.author?.id {
                        header.append(string: L.chat.serviceStarGiftFrom("\(authorName)"), color: grayTextColor, font: .medium(theme.fontSize + 1))
                    } else {
                        header.append(string: L.chat.serviceStarGiftFor("\(authorName)"), color: grayTextColor, font: .medium(theme.fontSize + 1))
                    }
                }
            }


            if let text = text, !text.isEmpty {
                let attr = ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: entities ?? [])], for: text, message: nil, context: context, fontSize: theme.fontSize, openInfo: { _, _, _, _ in }, textColor: grayTextColor, isDark: theme.colors.isDark, bubbled: true).mutableCopy() as! NSMutableAttributedString
                
                InlineStickerItem.apply(to: attr, associatedMedia: message.associatedMedia, entities: entities ?? [], isPremium: context.isPremium)

                info.append(attr)

            } else if isRefunded {
                info.append(string: L.chat.serviceStarGiftRefunded, color: grayTextColor, font: .normal(theme.fontSize))
            } else if let upgradeStars, upgradeStars > 0, !upgraded, message.id.peerId != context.peerId {
                let text: String
                if isIncoming {
                    text = L.chat.serviceGiftUnpackIncoming
                } else {
                    text = L.chat.serviceGiftUnpackOutgoing(toPeer?._asPeer().compactDisplayTitle ?? "")
                }
                info.append(string: text, color: grayTextColor, font: .normal(theme.fontSize))
            } else if let convertStars {
                let text: String

                if message.id.peerId == context.peerId {
                    text = L.notification.starsGiftSubtitleSelf
                } else {
                    let displayTitle = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
                    let convertStarsString = L.star.listItemCount(Int(convertStars))

                    if isIncoming {
                        if savedToProfile {
                            text = L.stars.starGiftTextKeptOnPageIncoming
                        } else if convertedToStars {
                            text = L.stars.starGiftTextConvertedIncoming(convertStarsString)
                        } else {
                            if let peerId, peerId.namespace == Namespaces.Peer.CloudChannel {
                                text = L.stars.starGiftTextIncomingChannel(convertStarsString)
                            } else {
                                text = L.stars.starGiftTextIncoming(convertStarsString)
                            }
                        }
                    } else {
                        if savedToProfile {
                            text = L.stars.starGiftTextKeptOnPageOutgoing(displayTitle)
                        } else if convertedToStars {
                            text = L.stars.starGiftTextConvertedOutgoing(displayTitle, convertStarsString)
                        } else {
                            text = L.stars.starGiftTextOutgoing(displayTitle, convertStarsString)
                        }
                    }
                }
                
                info.append(string: text, color: grayTextColor, font: .normal(theme.fontSize))
            }
            
            let reference: StarGiftReference
            if let peerId, let giftMessageId {
                reference = .message(messageId: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: giftMessageId))
            } else if let peerId, let savedId {
                reference = .peer(peerId: peerId, id: savedId)
            } else {
                reference = .message(messageId: message.id)
            }

            
            let details = ChatStarGiftDetails(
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
            
            
            self.giftData = .init(from: authorId ?? message.id.peerId, to: toPeer?.id ?? message.id.peerId, text: TextViewLayout(header, alignment: .center), info: info.string.isEmpty ? nil : TextViewLayout(info, maximumNumberOfLines: 4, alignment: .center), source: .starGift(amount: isIncoming ? gift.price : -gift.price, date: message.timestamp, from: senderId.flatMap { message.peers[$0].flatMap(EnginePeer.init)} ?? message.author.flatMap { .init($0) }, to: toPeer, details: details), ribbon: ribbon, uniqueAttributes: nil, giftMessage: nil, authorLayout: authorLayout, author: authorPeer, isPrepaidUpgrade: (upgradeStars ?? 0) > 0 && !upgraded)
            
            var finalPrice = gift.price
            if let upgradeStars, !upgradeSeparate {
                finalPrice += upgradeStars
            }

            let text: String
            if authorId == context.peerId {
                if message.id.peerId == context.peerId {
                    text = L.notification.starsGiftSelfBought(
                        L.star.listItemCount(Int(finalPrice))
                    )
                } else {
                    if isPrepaidUpgrade, let upgradeStars, let toPeer {
                        let giftValue = L.star.listItemCount(Int(upgradeStars))
                        let toPeerName = toPeer._asPeer().compactDisplayTitle

                        if let senderId, let author = message.peers[senderId] {
                            if senderId == context.peerId {
                                text = L.notification.starsGiftUpgradeToSelf(giftValue, toPeerName)
                            } else {
                                let authorName = author.compactDisplayTitle
                                text = L.notification.starsGiftUpgradeFromOther(giftValue, toPeerName, authorName)
                            }
                        } else {
                            text = L.notification.starsGiftUpgradeGeneric(giftValue, toPeerName)
                        }
                    } else {
                        text = L.chat.serviceStarGiftSentYou(
                            L.star.listItemCount(Int(finalPrice))
                        )
                    }
                }
            } else {

                if auctionAcquired {
                    text = L.notification.starsGiftSelfAuctionBought(
                        L.star.listItemCount(Int(gift.price)))
                } else if isPrepaidUpgrade, let upgradeStars {
                    let formattedStars = L.star.listItemCount(Int(upgradeStars))

                    if let senderId, let author = message.peers[senderId] {
                        if senderId == context.peerId {
                            text = L.chat.starsGiftUpgradeSelf(authorName, formattedStars)
                        } else {
                            text = L.chat.starsGiftUpgradeOther(authorName, formattedStars, author.compactDisplayTitle)
                        }
                    } else {
                        text = L.chat.starsGiftUpgradeSelf(authorName, formattedStars)
                    }
                } else {
                    if let senderId, let author = message.peers[senderId], let peerId = peerId, let toPeer = message.peers[peerId] {
                        text = L.chat.serviceStarGiftChannelSelt(author.displayTitle, toPeer.displayTitle, L.star.listItemCount(Int(finalPrice)))
                    } else {
                        text = L.chat.serviceStarGiftSent(authorName, L.star.listItemCount(Int(finalPrice)))
                    }
                }
            }
            let _ =  attributedString.append(string: text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
            attributedString.detectBoldColorInString(with: .medium(theme.fontSize))
            
            linkAuthorName()
        case let .starGiftUnique(gift, isUpgrade, isTransferred, savedToProfile, canExportDate, transferStars, refunded, isPrepaidUpgrade, _, senderId, saverId, resaleAmount, canTransferDate, canResaleDate, dropOriginalDetailsStars, assigned, fromOffer, canCraftAt, isCrafted, giftText, giftEntities, nameHidden):


            let authorPeer: EnginePeer?
            if let authorId = gift.releasedBy {
                authorPeer = message.peers[authorId].flatMap(EnginePeer.init)
            } else {
                authorPeer = nil
            }

            let authorLayout: TextViewLayout?
            if let authorPeer, let addressName = authorPeer.addressName {
                authorLayout = TextViewLayout(
                    .initialize(
                        string: L.star.transactionReleasedBy(addressName),
                        color: grayTextColor,
                        font: .normal(.short)
                    ),
                    maximumNumberOfLines: 1,
                    truncationType: .middle
                )
            } else {
                authorLayout = nil
            }
            
            
            if case let .unique(gift) = gift {
                let isSavedAssignment = assigned && message.id.peerId == context.account.peerId
                let isSavedOnchainPurchase = isSavedAssignment && resaleAmount?.currency == .ton
                self.isDirectOnchainGift = assigned && !fromOffer && !refunded && resaleAmount?.currency == .ton
                    && message.id.peerId.namespace == Namespaces.Peer.CloudUser && message.id.peerId != context.peerId
                self.acceptsOnchainGift = isDirectOnchainGift && isIncoming && !savedToProfile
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
                                text = L.chat.serviceResaleYouSelf(giftString, price)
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
                                text = L.chat.serviceResaleYouSelf(giftString, resaleAmount.fullyFormatted)
                            } else {
                                text = L.chat.serviceResaleYou(giftString, resaleAmount.fullyFormatted, peerName)
                            }
                        } else {
                            text = L.chat.serviceResale(peerName, giftString, resaleAmount.fullyFormatted)
                        }
                    } else if isUpgrade {
                        if message.author?.id == context.account.peerId {
                            if isPrepaidUpgrade {
                                text = L.notification.starsGiftUpgradePrepaidYou(peerName)
                            } else {
                                text = L.notification.starsGiftUpgradeYou(peerName)
                            }
                        } else {
                            if isPrepaidUpgrade {
                                text = L.notification.starsGiftUpgradePrepaid(peerName)
                            } else if let _ = senderId {
                                text = L.notification.starsGiftUpgradeChannel(peerName)
                            } else {
                                text = L.notification.starsGiftUpgrade(peerName)
                            }
                        }
                    } else if isSavedAssignment {
                        let number = gift.number > 9999 ? Int(gift.number).separatedNumber : "\(gift.number)"
                        text = "You started displaying **\(gift.title) #\(number)** on your Telegram profile page."
                    } else if isTransferred {
                        if message.author?.id == context.account.peerId {
                            text = L.notification.starsGiftTransferYou
                        } else {
                            text = L.notification.starsGiftTransfer(peerName)
                        }
                    }
                }
                
                
                appendLinkingAuthor(text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
                attributedString.detectBoldColorInString(with: .medium(.text))
                
                let details = ChatStarGiftDetails(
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
                

                let toPeer: EnginePeer?
                if isDirectOnchainGift ? isIncoming : authorId != context.peerId {
                    toPeer = context.myPeer.flatMap { .init($0) }
                } else {
                    toPeer = message.peers[message.id.peerId].flatMap( { .init($0) })
                }
                
                let info = NSMutableAttributedString()
                let header = NSMutableAttributedString()
                
                if gift.flags.contains(.isBurned) {
                    header.append(string: L.chat.serviceGiftBurnedHeader, color: NSColor.white.withAlphaComponent(0.8), font: .medium(theme.fontSize + 1))
                } else if isCrafted {
                    header.append(string: L.chatService.craftedGift, color: NSColor.white.withAlphaComponent(0.8), font: .medium(theme.fontSize + 1))
                } else {
                    if isDirectOnchainGift {
                        let title = isIncoming
                            ? L.chat.serviceStarGiftFrom(sender?.displayTitle ?? authorName)
                            : L.chat.serviceStarGiftFor(message.peers[message.id.peerId]?.compactDisplayTitle ?? "")
                        header.append(string: title, color: NSColor.white.withAlphaComponent(0.8), font: .medium(theme.fontSize + 1))
                    } else if let senderId, let author = message.peers[senderId] {
                        header.append(string: L.chat.serviceStarGiftFrom("\(author.displayTitle)"), color: NSColor.white.withAlphaComponent(0.8), font: .medium(theme.fontSize + 1))
                    } else {
                        if context.peerId == message.author?.id {
                            header.append(string: L.chat.serviceStarGiftFrom("\(authorName)"), color: NSColor.white.withAlphaComponent(0.8), font: .medium(theme.fontSize + 1))
                        } else {
                            header.append(string: L.chat.serviceStarGiftFor("\(authorName)"), color: NSColor.white.withAlphaComponent(0.8), font: .medium(theme.fontSize + 1))
                        }
                    }
                }
                
                let giftMessage: GiftData.GiftMessage?
                if let giftText, !giftText.isEmpty {
                    let messageAttr = ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: giftEntities ?? [])], for: giftText, message: nil, context: context, fontSize: theme.fontSize, openInfo: { _, _, _, _ in }, textColor: NSColor.white, linkColor: NSColor.white, isDark: theme.colors.isDark, bubbled: true).mutableCopy() as! NSMutableAttributedString
                    InlineStickerItem.apply(to: messageAttr, associatedMedia: message.associatedMedia, entities: giftEntities ?? [], isPremium: context.isPremium)
                    giftMessage = .init(peer: nameHidden ? nil : senderPeer, text: TextViewLayout(messageAttr))
                } else {
                    giftMessage = nil
                }

                let attributes = giftMessage == nil ? GiftData.UniqueAttributes.giftAttributes(gift) : []
                var backdropColor: NSColor?

                for attribute in gift.attributes {
                    switch attribute {
                    case let .backdrop(_, _, _, outerColor, _, _, _):
                        backdropColor = theme.contentFilter.apply(NSColor(UInt32(outerColor)))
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
                    uniqueAttributes = .init(header: .init(.initialize(string: "\(gift.title) #\(gift.number)", color: NSColor.white.withAlphaComponent(0.8), font: .medium(.header))), attributes: attributes)
                }
                
                
                if refunded {
                    info.append(string: L.gift.upgradeRefunded, color: grayTextColor, font: .normal(theme.fontSize))
                }
                
                self.giftData = .init(from: isDirectOnchainGift && !isIncoming ? context.peerId : (authorId ?? message.id.peerId), to: isDirectOnchainGift ? (isIncoming ? context.peerId : message.id.peerId) : message.id.peerId, text: TextViewLayout(header, alignment: .center), info: info.string.isEmpty ? nil : TextViewLayout(info, maximumNumberOfLines: 4, alignment: .center), source: .starGift(amount: 0, date: message.timestamp, from: senderPeer, to: toPeer, details: details), ribbon: ribbon, uniqueAttributes: uniqueAttributes, giftMessage: giftMessage, authorLayout: authorLayout, author: authorPeer, isPrepaidUpgrade: false)

            } else if refunded, let gift = gift.generic {
                let toPeer: EnginePeer?
                if authorId != context.peerId {
                    toPeer = context.myPeer.flatMap { .init($0) }
                } else {
                    toPeer = message.peers[message.id.peerId].flatMap( { .init($0) })
                }

                let info = NSMutableAttributedString()
                let header = NSMutableAttributedString()

                if let senderId, let author = message.peers[senderId] {
                    header.append(string: L.chat.serviceStarGiftFrom("\(author.displayTitle)"), color: grayTextColor, font: .medium(theme.fontSize + 1))
                } else if context.peerId == message.author?.id {
                    header.append(string: L.chat.serviceStarGiftFrom("\(authorName)"), color: grayTextColor, font: .medium(theme.fontSize + 1))
                } else {
                    header.append(string: L.chat.serviceStarGiftFor("\(authorName)"), color: grayTextColor, font: .medium(theme.fontSize + 1))
                }

                info.append(string: L.chat.serviceStarGiftRefunded, color: grayTextColor, font: .normal(theme.fontSize))

                let details = ChatStarGiftDetails(
                    gift: .generic(gift),
                    savedToProfile: savedToProfile,
                    reference: .message(messageId: message.id),
                    sender: senderId.flatMap { message.peers[$0].flatMap(EnginePeer.init)},
                    saverId: saverId,
                    isRefunded: true
                )

                self.giftData = .init(from: authorId ?? message.id.peerId, to: message.id.peerId, text: TextViewLayout(header, alignment: .center), info: TextViewLayout(info, maximumNumberOfLines: 4, alignment: .center), source: .starGift(amount: 0, date: message.timestamp, from: senderId.flatMap { message.peers[$0].flatMap(EnginePeer.init)} ?? message.author.flatMap { .init($0) }, to: toPeer, details: details), ribbon: nil, uniqueAttributes: nil, giftMessage: nil, authorLayout: authorLayout, author: authorPeer, isPrepaidUpgrade: false)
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
                
                attributedString.append(string: text, color: grayTextColor, font: .normal(.text))
                                        
            }
        case let .starGiftOnchainOffer(offer):
            let hooks = ChatNavigationHooks.shared
            let actions = hooks.onchainGiftOfferActions(context, message)
            let offerDetails = hooks.onchainGiftOfferDetails
            if let originalMessageId = actions?.originalMessageId, !offer.flags.contains([.buyer, .accepted]) {
                self.onchainOfferReply = originalMessageId
                let details = offerDetails(offer, context.timestamp)
                attributedString.append(string: details + "\n", color: grayTextColor, font: .normal(.text))
                let linkStart = attributedString.length
                attributedString.append(string: L.channel.eventLogOriginalMessage, color: grayTextColor, font: .medium(.text))
                let linkRange = NSRange(location: linkStart, length: attributedString.length - linkStart)
                attributedString.add(link: LinkHooks.shared.callbackLink("", { [weak chatInteraction] _ in
                    chatInteraction?.focusMessageId(nil, .init(messageId: originalMessageId, string: nil), .CenterEmpty)
                }), for: linkRange, color: grayTextColor)
                break
            }
            let amount = CurrencyAmount(amount: .init(value: offer.amount, nanos: 0), currency: .ton)
            let price = walletGramsUnitText(formatTonAmountText(offer.amount, maxDecimalPositions: nil))
            guard let gift = offer.gift.unique else {
                attributedString.append(string: L.chat.serviceItemOnChainGiftOffer(price), color: grayTextColor, font: .normal(.text))
                break
            }
            let giftName = "\(gift.title) #\(gift.number)"
            if actions?.originalMessageId != nil, offer.flags.contains([.buyer, .accepted]) {
                attributedString.append(string: L.chat.serviceItemOfferAccepted(price, giftName), color: grayTextColor, font: .normal(.text))

                let heading = NSMutableAttributedString()
                heading.append(string: gift.title, color: .white, font: .medium(.header))
                heading.append(string: "\n#\(gift.number)", color: NSColor.white.withAlphaComponent(0.65), font: .medium(.text))
                let attributes = GiftData.UniqueAttributes(header: TextViewLayout(heading, alignment: .center),
                                                           attributes: GiftData.UniqueAttributes.giftAttributes(gift, orderForPurchase: true))
                let ribbon = GiftData.Ribbon(colors: StarGift.unique(gift).backdropColor?.last.map(GiftRibbonPalette.collectible(outer:)) ?? GiftRibbonPalette.chatOverlay(isDark: false), text: L.chat.serviceItemBought)
                self.giftData = .init(from: message.id.peerId, to: context.peerId, text: .init(NSAttributedString()), info: nil,
                                      source: .boughtOnchainGift(gift), ribbon: ribbon, uniqueAttributes: attributes, giftMessage: nil,
                                      authorLayout: nil, author: nil, isPrepaidUpgrade: false)
                break
            }
            let isSeller = actions != nil && !offer.flags.contains(.buyer)
            let text = NSMutableAttributedString()
            if isSeller {
                let fiat = hooks.onchainGiftOfferFiatEstimate(offer.amount, context).map { " (\($0))" } ?? ""
                text.append(string: L.chat.serviceItemOffered, color: grayTextColor, font: .normal(.text))
                text.append(string: price, color: grayTextColor, font: .medium(.text))
                text.append(string: L.chat.serviceItemOfferedAmount(fiat), color: grayTextColor, font: .normal(.text))
                text.append(string: "\(giftName).", color: grayTextColor, font: .medium(.text))
            } else {
                let description = actions == nil ? L.chat.serviceItemOnChainOffer(price, giftName) : L.chat.serviceItemYourOffer(price, giftName)
                text.append(NSAttributedString.initialize(string: description, color: grayTextColor, font: .normal(.text)).detectBold(with: .medium(.text)))
            }
            let timestamp = context.timestamp
            let details = offerDetails(offer, timestamp)
            let deadlineDetails = offerDetails(offer, offer.expiresAt)
            let infoLayout: (String) -> TextViewLayout = { details in
                let text = NSMutableAttributedString(attributedString: .initialize(string: details, color: grayTextColor, font: .normal(.short)))
                if details != deadlineDetails, let newline = details.lastIndex(of: "\n") {
                    let range = NSRange(details.index(after: newline)..<details.endIndex, in: details)
                    text.addAttribute(.font, value: NSFont.digits(.short, weight: .medium), range: range)
                }
                return .init(text, alignment: .center)
            }
            let deadline: (Int32, TextViewLayout, (Int32) -> TextViewLayout)?
            if offer.expiresAt > timestamp, details != deadlineDetails {
                deadline = (offer.expiresAt, infoLayout(deadlineDetails), { infoLayout(offerDetails(offer, $0)) })
            } else {
                deadline = nil
            }
            let isSold = isSeller && offer.flags.contains(.accepted)
            let sellerBadge: OnchainGiftSellerBadge? = isSeller ? (isSold ? .sold : .number) : nil
            self.offerData = .init(
                context: context, message: message, receiver: message.author.map { EnginePeer($0) }, amount: amount, gift: gift,
                text: .init(text, alignment: .center),
                info: isSold ? nil : infoLayout(details),
                isActive: actions?.decline != nil, allowsAccept: actions?.accept != nil, theme: theme, accept: { actions?.accept?() }, reject: { actions?.decline?() },
                cancel: actions?.cancel, onchain: true, deadline: deadline, sellerBadge: sellerBadge
            )
        case let .starGiftPurchaseOffer(gift, amount, expireDate, isAccepted, isDeclined):
            if let gift = gift.unique {
                let text: String
                let info: String
                let giftString = "\(gift.title) #\(gift.number)"
                let peerName = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""

                if isIncoming {
                    text = L.chat.serviceOfferReceivedOffer(peerName, amount.fullyFormatted, giftString)
                } else {
                    text = L.chat.serviceOfferSentOffer(amount.fullyFormatted, peerName, giftString)
                }

                let isActive: Bool = !isAccepted && !isDeclined && expireDate > context.timestamp && isIncoming

                if isAccepted {
                    info = L.chat.serviceOfferAccepted

                } else if isDeclined {
                    info = L.chat.serviceOfferRejected
                } else if expireDate < context.timestamp {
                    info = L.chat.serviceOfferExpired
                } else {
                    info = L.chat.serviceOfferExpiresIn(timerText(Int(expireDate - context.timestamp)))
                }
                if let authorPeer = message.author {
                    
                    
                    let textLayout = TextViewLayout(.initialize(string: text, color: grayTextColor, font: .normal(.text)).detectBold(with: .medium(.text)), alignment: .center)
                    
                    let infoLayout = TextViewLayout(.initialize(string: info, color: grayTextColor, font: .normal(.short)).detectBold(with: .medium(.text)), alignment: .center)

                    self.offerData = .init(context: context, message: message, receiver: EnginePeer(authorPeer), amount: amount, gift: gift, text: textLayout, info: infoLayout, isActive: isActive, allowsAccept: ChatNavigationHooks.shared.allowsGiftOfferCurrency(amount.currency), theme: theme, accept: {
                        let giftString = "\(gift.title) #\(gift.number)"

                        let comission: Double = context.marketComission(amount.currency)
                        let receiveAmount = ChatHistoryUIHooks.shared.currencyAmount(context, amount, comission)

                        var priceFooter: ModalAlertData.FooterNote? = nil
                        
                        if let valueAmount = gift.valueUsdAmount {
                            let usd_rate: Double
                            let offerUsdValue: Double
                            let giftUsdValue = Double(valueAmount) / 100.0

                            switch amount.currency {
                            case .ton:
                                usd_rate = context.appConfiguration.getGeneralValueDouble("ton_usd_rate", orElse: 3)
                                offerUsdValue = Double(amount.amount.value) / 1_000_000_000 * usd_rate
                            case .stars:
                                usd_rate = context.appConfiguration.getGeneralValueDouble("star_usd_rate", orElse: 0.013)
                                offerUsdValue = Double(amount.amount.value) * usd_rate
                            }
                            
                            let fraction = giftUsdValue / offerUsdValue
                            let percentage = Int(fraction * 100) - 100

                            var text: String?
                            var color: NSColor?
                            if percentage > 20 {
                                text = L.chatService.giftOfferValueHigher("\(percentage)" + "%")
                                color = theme.colors.redUI
                            } else if percentage < -20, context.debug {
                                text = L.chatService.giftOfferValueLower("\(abs(percentage))" + "%")
                                color = theme.colors.greenUI
                            }
                            if let text, let color {
                                priceFooter = .init(text: .initialize(string: text, color: color, font: .normal(.text)).detectBold(with: .medium(.text)), top: 14, bottom: 2, alignment: .left)
                            }
                        }
                        
                        let details = ChatNavigationHooks.shared.giftPurchaseOfferConfirmationDetails(context, gift, EnginePeer(authorPeer))
                        var data = ModalAlertData(title: nil, info: L.chat.serviceOfferConfirmSale(giftString, authorPeer.compactDisplayTitle, amount.fullyFormatted, receiveAmount.fullyFormatted), description: nil, ok: L.chat.serviceOfferConfirmSaleOk, options: [], mode: .confirm(text: L.modal.cancel, isThird: false), header: details?.header, footer: details?.footer)
                        if details?.footer != nil {
                            data.footerNote = priceFooter
                        }
                        
                        showModalAlert(for: context.window, data: data, completion: { result in
                            _ = showModalProgress(signal: context.engine.payments.resolveStarGiftOffer(messageId: message.id, accept: true), for: context.window).startStandalone()
                        })
                    }, reject: {
                        verifyAlert(for: context.window, information: L.chat.serviceOfferRejectConfirm, ok: L.chat.serviceOfferReject, successHandler: { _ in
                            _ = showModalProgress(signal: context.engine.payments.resolveStarGiftOffer(messageId: message.id, accept: false), for: context.window).startStandalone()
                        })
                    })
                }
                
            }
        default:
            break
        }
    }
}
