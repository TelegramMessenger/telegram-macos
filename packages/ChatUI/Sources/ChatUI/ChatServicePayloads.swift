import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import CurrencyFormat
import ThemeSettings
import ChatHistoryModel
import Localization
import Strings
import TelegramContext
import TelegramTheme
import TelegramUtils
import UniqueGiftBackground

public enum ChatServicePayloads {
    public static var photoSize = NSMakeSize(200, 200)

    public struct GiftData {
        
        public struct Ribbon {
            public let colors: [NSColor]
            public let text: String
        }
        
        public enum Source {
            case premium(days: Int32)
            case starGift(amount: Int64, date: Int32, from: EnginePeer?, to: EnginePeer?, details: ChatStarGiftDetails)
            case stars(amount: Int64, date: Int32, transactionId: String?, peer: EnginePeer?)
            case ton(amount: Int64, date: Int32, transactionId: String?, peer: EnginePeer?)
            case boughtOnchainGift(StarGift.UniqueGift)

            var uniqueGift: StarGift.UniqueGift? {
                switch self {
                case let .boughtOnchainGift(gift):
                    return gift
                case let .starGift(_, _, _, _, details):
                    return details.gift.unique
                default:
                    return nil
                }
            }
        }
        
        public struct UniqueAttributes {
            public struct Attribute {
                public var name: TextViewLayout
                public var value: TextViewLayout
            }
            public var header: TextViewLayout
            public var attributes: [Attribute]

            static func giftAttributes(_ gift: StarGift.UniqueGift, orderForPurchase: Bool = false) -> [Attribute] {
                let attributes = gift.attributes.compactMap { attribute -> (order: Int, row: Attribute)? in
                    let order: Int
                    let title: String
                    let name: String
                    switch attribute {
                    case let .model(value, _, _, _):
                        (order, title, name) = (0, L.gift.uniqueModel, value)
                    case let .backdrop(value, _, _, _, _, _, _):
                        (order, title, name) = (1, L.gift.uniqueBackdrop, value)
                    case let .pattern(value, _, _):
                        (order, title, name) = (2, L.gift.uniqueSymbol, value)
                    default:
                        return nil
                    }
                    return (order, .init(name: .init(.initialize(string: title, color: NSColor.white.withAlphaComponent(0.8), font: .normal(.text))),
                                         value: .init(.initialize(string: name, color: .white, font: .medium(.text)))))
                }
                return (orderForPurchase ? attributes.sorted { $0.order < $1.order } : attributes).map { $0.row }
            }
            
            public var height: CGFloat {
                var height: CGFloat = 5
                height += header.layoutSize.height
                height += 5
                
                for attribute in attributes {
                    height += attribute.value.layoutSize.height + 6
                }
                height += 5
                return height
            }
            
            public func makeSize(width: CGFloat) {
                header.measure(width: width)
                
                for attribute in attributes {
                    attribute.name.measure(width: width / 2)
                    attribute.value.measure(width: width / 2)
                }
            }
        }
        
        public typealias GiftMessage = GiftMessageLayout

        public let from: PeerId
        public let to: PeerId
        public let text: TextViewLayout
        public let info: TextViewLayout?
        public let source: Source
        public let ribbon: Ribbon?

        public let authorLayout: TextViewLayout?
        public let author: EnginePeer?

        public let uniqueAttributes: UniqueAttributes?
        public let giftMessage: GiftMessage?
        public let isPrepaidUpgrade: Bool

        public init(from: PeerId, to: PeerId, text: TextViewLayout, info: TextViewLayout?, source: Source, ribbon: Ribbon?, uniqueAttributes: UniqueAttributes?, giftMessage: GiftMessage?, authorLayout: TextViewLayout?, author: EnginePeer?, isPrepaidUpgrade: Bool) {
            self.from = from
            self.to = to
            self.text = text
            self.info = info
            self.source = source
            self.ribbon = ribbon
            self.uniqueAttributes = uniqueAttributes
            self.giftMessage = giftMessage
            self.text.measure(width: 200)
            self.info?.measure(width: 200)
            self.isPrepaidUpgrade = isPrepaidUpgrade
            self.uniqueAttributes?.makeSize(width: 200)
            self.giftMessage?.makeSize(width: 200)
            authorLayout?.measure(width: 200)
            authorLayout?.generateAutoBlock(backgroundColor: NSColor.black.withAlphaComponent(0.15))
            self.authorLayout = authorLayout
            self.author = author
        }
        
        var stickerSize: NSSize {
            switch source {
            case .starGift, .boughtOnchainGift:
                return NSMakeSize(120, 120)
            default:
                return NSMakeSize(150, 150)
            }
        }

        public var height: CGFloat {
            var height = 10 + stickerSize.height + 10 + text.layoutSize.height + 15
            if let info {
                height += 4 + info.layoutSize.height
            }
            if let uniqueAttributes {
                height += uniqueAttributes.height
            }
            if let giftMessage {
                height += giftMessage.height
            }
            if let authorLayout {
                height += authorLayout.layoutSize.height
            }
            return height + 38
        }
        
        public var alt: String {
            if case .premium(let months) = source {
                let alt: String
                switch months {
                case 1:
                    alt = "1️⃣"
                case 3:
                    alt = "2️⃣"
                case 6:
                    alt = "3️⃣"
                case 12:
                    alt = "4️⃣"
                case 24:
                    alt = "5️⃣"
                default:
                    alt = "5️⃣"
                }
                return alt
            } else {
                return ""
            }
        }
    }
    
    public struct OfferData {
        static let onchainButtonHeight: CGFloat = 34

        private let width: CGFloat
        var textWidth: CGFloat { width - 20 }
        let sellerBadge: OnchainGiftSellerBadge?
        let isOnchain: Bool
        var artworkSize: CGFloat { isOnchain ? OnchainGiftArtwork.size : 80 }

        public let context: any AccountContextProtocol
        public let message: Message
        public let receiver: EnginePeer?
        public let amount: CurrencyAmount
        public let text: TextViewLayout
        public private(set) var info: TextViewLayout?
        public let gift: StarGift.UniqueGift
        public private(set) var isActive: Bool
        public private(set) var replyMarkupModel: ReplyMarkupNode?
        private(set) var onchainAction: (title: String, perform: () -> Void, decline: (() -> Void)?)?
        private(set) var accessibilityActions: [(title: String, perform: () -> Void)] = []
        private(set) var deadline: (timestamp: Int32, info: TextViewLayout, countdown: (Int32) -> TextViewLayout)?

        public init(context: any AccountContextProtocol, message: Message, receiver: EnginePeer?, amount: CurrencyAmount, gift: StarGift.UniqueGift, text: TextViewLayout, info: TextViewLayout?, isActive: Bool, allowsAccept: Bool = true, theme: TelegramPresentationTheme, accept: @escaping()->Void = {}, reject: @escaping()->Void = {}, cancel: (() -> Void)? = nil, onchain: Bool = false, deadline: (Int32, TextViewLayout, (Int32) -> TextViewLayout)? = nil, sellerBadge: OnchainGiftSellerBadge? = nil) {
            self.sellerBadge = sellerBadge
            self.isOnchain = onchain
            self.width = sellerBadge != nil ? 196 : 240
            self.context = context
            self.message = message
            self.isActive = isActive
            self.amount = amount
            self.receiver = receiver
            self.gift = gift
            self.text = text
            self.info = info
            self.deadline = deadline
            self.deadline?.info.measure(width: textWidth)

            self.text.measure(width: textWidth)
            self.info?.measure(width: textWidth)
            if onchain, let cancel {
                let title = L.chat.serviceItemWithdraw
                onchainAction = (title, cancel, nil)
                accessibilityActions = [(title, cancel)]
            } else if onchain, isActive {
                let rejectTitle = L.chat.serviceOfferReject
                if allowsAccept {
                    let title = L.chat.serviceItemReview
                    onchainAction = (title, accept, reject)
                    accessibilityActions = [(title, accept), (rejectTitle, reject)]
                } else {
                    onchainAction = (rejectTitle, reject, nil)
                    accessibilityActions = [(rejectTitle, reject)]
                }
            } else if isActive || cancel != nil {
                let buttons: [ReplyMarkupButton]
                if let cancel {
                    let title = L.chat.serviceItemWithdraw
                    accessibilityActions = [(title, cancel)]
                    buttons = [.init(title: title, titleWhenForwarded: nil, action: .url(SuggestedPostMessageAttribute.commandDecline), style: nil)]
                } else if !allowsAccept {
                    let title = L.chat.serviceOfferReject
                    accessibilityActions = [(title, reject)]
                    buttons = [.init(title: title, titleWhenForwarded: nil, action: .url(SuggestedPostMessageAttribute.commandDecline), style: nil)]
                } else {
                    let acceptTitle = L.chat.serviceOfferAccept
                    accessibilityActions = [(L.chat.serviceOfferReject, reject), (acceptTitle, accept)]
                    buttons = [
                        .init(title: L.chat.serviceOfferReject, titleWhenForwarded: nil, action: .url(SuggestedPostMessageAttribute.commandDecline), style: nil),
                        .init(title: acceptTitle, titleWhenForwarded: nil, action: .url(SuggestedPostMessageAttribute.commandApprove), style: nil)
                    ]
                }
                replyMarkupModel = ReplyMarkupNode([.init(buttons: buttons)], [], ReplyMarkupInteractions(context: context, proccess: { btn, _ in
                    switch btn.action {
                    case let .url(value):
                        if value == SuggestedPostMessageAttribute.commandDecline {
                            (cancel ?? reject)()
                        } else if allowsAccept, value == SuggestedPostMessageAttribute.commandApprove {
                            accept()
                        }
                    default:
                        break
                    }
                }), theme, paid: false, xtrAmount: nil, isPostSuggest: true)
                
                replyMarkupModel?.measureSize(width)
            } else {
                replyMarkupModel = nil
            }

        }
        
        mutating func expire(at timestamp: Int32) -> Bool {
            guard let deadline, deadline.timestamp <= timestamp else { return false }
            self.info = deadline.info
            self.deadline = nil
            self.isActive = false
            self.replyMarkupModel = nil
            self.onchainAction = nil
            self.accessibilityActions = []
            return true
        }

        public var height: CGFloat {
            var height = 10 + artworkSize + 10 + text.layoutSize.height + 10
            
            if let info {
                height += info.layoutSize.height + 10
            }
            if onchainAction != nil {
                height += Self.onchainButtonHeight + 10
            } else if let replyMarkupModel {
                height += replyMarkupModel.size.height + 2
            }
            return height
        }
        
        public var size: NSSize {
            return NSMakeSize(width, height)
        }
        
    }
    
    public struct SuggestPhotoData {
        public let from: PeerId
        public let to: PeerId
        public let text: TextViewLayout
        public let image: TelegramMediaImage
        public let isIncoming: Bool
        public init(from: PeerId, to: PeerId, text: TextViewLayout, isIncoming: Bool, image: TelegramMediaImage) {
            self.from = from
            self.to = to
            self.text = text
            self.isIncoming = isIncoming
            self.image = image
            self.text.measure(width: 160)
        }
        
        public var height: CGFloat {
            return 10 + 100 + 10 + text.layoutSize.height + 10 + 30 + 10
        }
    }
    
    public struct SetThemeData {
        public let text: TextViewLayout
        public let gift: StarGift.UniqueGift
        public init(text: TextViewLayout, gift: StarGift.UniqueGift) {
            self.text = text
            self.gift = gift
            self.text.measure(width: 180)
        }
        
        public var height: CGFloat {
            return 10 + 80 + 10 + text.layoutSize.height + 10 + 30 + 10
        }
        
        public var size: NSSize {
            return NSMakeSize(200, height)
        }
    }
    
    public struct SuggestBirthdayData {
        public let text: TextViewLayout
        public let birthday: TelegramBirthday
        public let isIncoming: Bool
        public init(text: TextViewLayout, birthday: TelegramBirthday, isIncoming: Bool) {
            self.text = text
            self.birthday = birthday
            self.isIncoming = isIncoming
            self.text.measure(width: 180)
        }
        
        public var height: CGFloat {
            return 10 + 80 + 10 + text.layoutSize.height + 10 + 50 + (isIncoming ? 40 : 0)
        }
        
        public var size: NSSize {
            return NSMakeSize(200, height)
        }
    }
    
    public struct CommunityChangedData {
        public let text: TextViewLayout
        public let communityId: PeerId
        public init(text: TextViewLayout, communityId: PeerId) {
            self.text = text
            self.communityId = communityId
            self.text.measure(width: 180)
        }
        public var height: CGFloat {
            return 10 + 80 + 10 + text.layoutSize.height + 10 + 34 + 10
        }
        public var size: NSSize {
            return NSMakeSize(200, height)
        }
    }

    public struct CopyProtectionRequestData {
        public let text: TextViewLayout
        public let items: [TextViewLayout]
        public let isActive: Bool
        public let replyMarkupModel: ReplyMarkupNode?

        public init(text: TextViewLayout, items: [TextViewLayout], isActive: Bool, theme: TelegramPresentationTheme, context: any AccountContextProtocol, accept: @escaping () -> Void = {}, reject: @escaping () -> Void = {}) {
            self.text = text
            self.items = items
            self.isActive = isActive

            self.text.measure(width: 220)
            for item in self.items {
                item.measure(width: 220)
            }

            if isActive {
                var rows: [ReplyMarkupRow] = []
                rows.append(.init(buttons: [
                    .init(title: L.chatService.copyProtectionReject, titleWhenForwarded: nil, action: .url("reject"), style: nil),
                    .init(title: L.chatService.copyProtectionAccept, titleWhenForwarded: nil, action: .url("accept"), style: nil)
                ]))
                replyMarkupModel = ReplyMarkupNode(rows, [], ReplyMarkupInteractions(context: context, proccess: { btn, _ in
                    switch btn.action {
                    case let .url(value):
                        if value == "reject" {
                            reject()
                        } else if value == "accept" {
                            accept()
                        }
                    default:
                        break
                    }
                }), theme, paid: false, xtrAmount: nil, isPostSuggest: true)
                replyMarkupModel?.measureSize(240)
            } else {
                replyMarkupModel = nil
            }
        }

        public var itemsHeight: CGFloat {
            guard !items.isEmpty else { return 0 }
            return items.reduce(0) { $0 + $1.layoutSize.height } + CGFloat(items.count - 1) * 10
        }

        public var height: CGFloat {
            var height: CGFloat = 10 + text.layoutSize.height + 10 + itemsHeight + 15
            if let replyMarkupModel {
                height += replyMarkupModel.size.height + 2
            }
            return height
        }

        public var size: NSSize {
            return NSMakeSize(240, height)
        }
    }

    public struct SuggestpostHeader {
        let peer: Peer
        let attributes: ChatServicePayloads.GiftData.UniqueAttributes
        public init(text: String, peer: Peer, authorName: String, isIncoming: Bool) {
            
            self.peer = peer
            
            let components = text.components(separatedBy: ":")
            let amount = components[1]
            let timestamp = components[2]
            let currency = CurrencyAmount.Currency(components[3])

            let color = theme.chatServiceItemTextColor
            
            let timeString: String
            if let int = Int32(timestamp), int > 0 {
                timeString = stringForDate(timestamp: int)
            } else {
                timeString = L.chat.serviceSuggestPostHeaderTimeAnytime
            }

            let amountString: String
            if let int = Int(amount), int > 0 {
                switch currency {
                case .stars:
                    amountString = L.star.listItemCount(int)
                case .ton:
                    amountString = formatCurrencyAmount(Int64(int), currency: TON).prettyCurrencyNumberUsd + " " + TON
                }
            } else {
                amountString = L.chat.serviceSuggestPostHeaderPriceFree
            }

            attributes = .init(
                header: .init(
                    .initialize(string: isIncoming ? L.chat.serviceSuggestPostHeaderTitle(peer.displayTitle) : L.chat.serviceSuggestPostHeaderTitleYou, color: color, font: .medium(.text)).detectBold(with: .medium(.text)),
                    alignment: .center
                ),
                attributes: [
                    .init(
                        name: .init(.initialize(string: L.chat.serviceSuggestPostHeaderLabelPrice, color: color.withAlphaComponent(0.7), font: .normal(.text))),
                        value: .init(.initialize(string: amountString, color: color, font: .medium(.text)))
                    ),
                    .init(
                        name: .init(.initialize(string: L.chat.serviceSuggestPostHeaderLabelTime, color: color.withAlphaComponent(0.7), font: .normal(.text))),
                        value: .init(.initialize(string: timeString, color: color, font: .medium(.text)))
                    )
                ]
            )

            attributes.makeSize(width: 140)
        }
        
        public var height: CGFloat {
            return attributes.height
        }
    }
    
    public struct SuggestPostData {
        public let status: TelegramMediaActionType.SuggestedPostApprovalStatus
        public let layout: TextViewLayout
        public let titleLayout: TextViewLayout
        public let messageId: MessageId?
        
        public init(status: TelegramMediaActionType.SuggestedPostApprovalStatus, messageId: MessageId?, peer: Peer, isIncoming: Bool) {
            self.status = status
            self.messageId = messageId
            var text: String = ""
            
            switch status {
            case .approved(let timestamp, let amount):
                self.titleLayout = .init(
                    .initialize(string: L.chat.serviceSuggestPostStatusTitle, color: theme.chatServiceItemTextColor, font: .medium(.text)).detectBold(with: .medium(.text)),
                    alignment: .center
                )

                var text = ""

                if let timestamp {
                    let date = stringForDate(timestamp: timestamp)
                    if !isIncoming {
                        text += L.chat.serviceSuggestPostStatusPublishOutgoing(peer.displayTitle, date)
                    } else {
                        text += L.chat.serviceSuggestPostStatusPublishIncoming(peer.displayTitle, date)
                    }
                }

                if let amount, amount.amount.value > 0 {
                    text += "\n\n"
                    let formatted = amount.fullyFormatted
                    if !isIncoming {
                        text += L.chat.serviceSuggestPostStatusChargeOutgoing(formatted)
                    } else {
                        text += L.chat.serviceSuggestPostStatusChargeIncoming(formatted)
                    }
                }

                text += "\n\n"
                if !isIncoming {
                    text += L.chat.serviceSuggestPostStatusReleaseOutgoing(peer.displayTitle)
                } else {
                    text += L.chat.serviceSuggestPostStatusReleaseIncoming(peer.displayTitle)
                }

                text += "\n\n"
                text += L.chat.serviceSuggestPostStatusRefundCondition(peer.displayTitle)

            case .rejected(let reason, let comment):
                let title: String
                switch reason {
                case .generic:
                    title = L.chat.serviceSuggestPostStatusRejectedTitle
                case .lowBalance:
                    title = L.chat.serviceSuggestPostStatusRejectedLowBalanceTitle
                }

                self.titleLayout = .init(
                    .initialize(string: title, color: theme.chatServiceItemTextColor, font: .medium(.text)),
                    alignment: .center
                )

                switch reason {
                case .generic:
                    if !isIncoming {
                        if let comment {
                            text = L.chat.serviceSuggestPostStatusRejectedOutgoingWithComment(comment)
                        } else {
                            text = L.chat.serviceSuggestPostStatusRejectedOutgoingNoComment
                        }
                    } else {
                        if let comment {
                            text = L.chat.serviceSuggestPostStatusRejectedIncomingWithComment(peer.displayTitle, comment)
                        } else {
                            text = L.chat.serviceSuggestPostStatusRejectedIncomingNoComment(peer.displayTitle)
                        }
                    }

                case .lowBalance:
                    if !isIncoming {
                        text = L.chat.serviceSuggestPostStatusRejectedOutgoingLowBalance(peer.displayTitle)
                    } else {
                        text = L.chat.serviceSuggestPostStatusRejectedIncomingLowBalance(peer.displayTitle)
                    }
                }
            }
            
            let grayTextColor: NSColor = theme.chatServiceItemTextColor
            
            let attr = NSMutableAttributedString()
            attr.append(string: text, color: grayTextColor, font: .normal(.text))
            attr.detectBoldColorInString(with: .medium(.text))
            self.layout = TextViewLayout(attr, alignment: .left)
            
            self.titleLayout.measure(width: 200)
            self.layout.measure(width: 200)

        }
        
        public var height: CGFloat {
            var height: CGFloat = 10 + titleLayout.layoutSize.height + 10
            if !layout.string.isEmpty {
                height += layout.layoutSize.height + 10
            }
            return height
        }
    }
    
    public struct WallpaperData {
        public let wallpaper: Wallpaper
        public let peerId: PeerId
        public let isIncoming: Bool
        public let forBoth: Bool
        public let installed: TelegramWallpaper?
        public init(wallpaper: Wallpaper, peerId: PeerId, isIncoming: Bool, forBoth: Bool, installed: TelegramWallpaper?) {
            self.wallpaper = wallpaper
            self.peerId = peerId
            self.isIncoming = isIncoming
            self.forBoth = forBoth
            self.installed = installed
        }
        
        public var height: CGFloat {
            return 160
        }
    }
    
    public struct WalletTransferData {
        public static let cardSize = NSMakeSize(216, 148)
        public static let outerInset: CGFloat = 4
        static let textOverlap: CGFloat = 4
        public static let captionSpacing: CGFloat = 7
        public static let captionBottomInset: CGFloat = 4

        public let amount: Int64
        public let isIncoming: Bool
        public let transactionId: String
        public let comment: String?
        public let commentEncrypted: Bool
        public let hasEncryptedComment: Bool
        public let peer: EnginePeer?
        public let peerAddress: String
        public let name: String
        public let operationId: String?
        public let pendingTransactionId: String?
        public let captionLayout: TextViewLayout?

        public init(amount: Int64, isIncoming: Bool, transactionId: String, comment: String?, commentEncrypted: Bool = false, peer: EnginePeer?, peerAddress: String, name: String, operationId: String? = nil, pendingTransactionId: String? = nil, textColor: NSColor) {
            self.amount = amount
            self.isIncoming = isIncoming
            self.transactionId = transactionId
            self.comment = comment
            self.commentEncrypted = commentEncrypted
            self.peer = peer
            self.peerAddress = peerAddress
            self.name = name
            self.operationId = operationId
            self.pendingTransactionId = pendingTransactionId
            self.hasEncryptedComment = commentEncrypted
            if self.hasEncryptedComment {
                let placeholder = NSMutableAttributedString()
                placeholder.append(string: L.chat.serviceItemEncryptedComment, color: textColor, font: .normal(13))
                placeholder.addAttribute(TextInputAttributes.spoiler, value: true as NSNumber, range: placeholder.range)
                let layout = TextViewLayout(placeholder, alignment: .center, spoilerColor: textColor, isSpoilerRevealed: false)
                layout.measure(width: WalletTransferData.cardSize.width - 24)
                self.captionLayout = layout
            } else if !commentEncrypted, let comment, !comment.isEmpty {
                let layout = TextViewLayout(.initialize(string: comment, color: textColor, font: .normal(13)), alignment: .center)
                layout.measure(width: WalletTransferData.cardSize.width - 24)
                self.captionLayout = layout
            } else {
                self.captionLayout = nil
            }
        }

        public var width: CGFloat {
            return WalletTransferData.cardSize.width + WalletTransferData.outerInset * 2
        }

        public var height: CGFloat {
            var height = WalletTransferData.cardSize.height + WalletTransferData.outerInset * 2
            if let captionLayout {
                height += WalletTransferData.captionSpacing + captionLayout.layoutSize.height + WalletTransferData.captionBottomInset
            }
            return height
        }
    }
}
