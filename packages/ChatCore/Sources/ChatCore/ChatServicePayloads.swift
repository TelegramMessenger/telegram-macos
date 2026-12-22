import LoomCore; import LoomUI; import LoomAppKit
import Foundation
import TelegramCore
import Postbox
import CurrencyFormat
import ThemeSettings
import ChatHistoryModel
import ChatModeTypes
import InlineStickerLayer
import InputTextView
import PlatformServices; import FoundationUtils
import InputView
import Strings
import TelegramTheme
import TelegramUtils
import UniqueGiftBackground

public enum ChatServicePayloads {
    public static var photoSize = NSMakeSize(200, 200)

    public struct TextBlock {
        public let label: TelegramTextLayout
        public let image: PlatformImage?
        public let size: NSSize
        public let textOrigin: NSPoint

        public init(_ label: TelegramTextLayout, color: PlatformColor) {
            let pill = ChatLabelPill(label, color: color)
            self.label = label
            image = (pill?.image).map { PlatformImage($0) }
            size = pill?.size ?? label.layoutSize
            textOrigin = pill?.textOrigin ?? .zero
        }

        public init(leadingLine text: LoomCoreTextBackend.Label, width: CGFloat, truncation: LoomTextTruncation, color: PlatformColor) {
            func label(_ alignment: LoomTextAlignment) -> TelegramTextLayout {
                TelegramTextLayout(text, width: width, lineLimit: 1, alignment: alignment, truncation: truncation)
            }
            let natural = label(.leading)
            let startsAtTheRight = natural.lines.first?.flush == 1
            self.init(startsAtTheRight ? label(.trailing) : natural, color: color)
        }
    }

    public struct GiftData {
        public static let textWidth: CGFloat = 200

        public struct Ribbon {
            public let colors: [PlatformColor]
            public let text: String

            public init(colors: [PlatformColor], text: String) {
                self.colors = colors
                self.text = text
            }
        }
        
        public enum Source {
            case premium(days: Int32)
            case starGift(amount: Int64, date: Int32, from: EnginePeer?, to: EnginePeer?, details: ChatStarGiftDetails)
            case stars(amount: Int64, date: Int32, transactionId: String?, peer: EnginePeer?)
            case ton(amount: Int64, date: Int32, transactionId: String?, peer: EnginePeer?)
            case boughtOnchainGift(StarGift.UniqueGift)

            public var uniqueGift: StarGift.UniqueGift? {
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
                public let name: TelegramTextLayout
                public let value: TelegramTextLayout

                public init(name: LoomCoreTextBackend.Label, value: LoomCoreTextBackend.Label, tableWidth: CGFloat = GiftData.textWidth) {
                    self.name = TelegramTextLayout(name, width: tableWidth / 2)
                    self.value = TelegramTextLayout(value, width: tableWidth / 2)
                }
            }
            public let header: TelegramTextLayout
            public let attributes: [Attribute]

            public init(header: LoomCoreTextBackend.Label, headerAlignment: LoomTextAlignment = .leading, attributes: [Attribute], width: CGFloat = GiftData.textWidth) {
                self.header = TelegramTextLayout(header, width: width, alignment: headerAlignment)
                self.attributes = attributes
            }

            public static func giftAttributes(_ gift: StarGift.UniqueGift, orderForPurchase: Bool = false) -> [Attribute] {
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
                    return (order, .init(name: LoomCoreTextBackend.Label(title, font: .normal(.text), color: PlatformColor.white.withAlphaComponent(0.8).cgColor),
                                         value: LoomCoreTextBackend.Label(name, font: .medium(.text), color: .white)))
                }
                return (orderForPurchase ? attributes.sorted { $0.order < $1.order } : attributes).map { $0.row }
            }
            
            public var height: CGFloat {
                return attributes.reduce(15 + header.layoutSize.height) { $0 + $1.value.layoutSize.height + 6 }
            }
        }
        
        public struct GiftMessage {
            public let peer: EnginePeer?
            public let text: TelegramTextLayout
            public init(peer: EnginePeer?, text: ChatTextSpans, spoilersRevealed: Bool = false) {
                let inset = GiftMessageLayout.avatarSize + GiftMessageLayout.avatarSpacing + GiftMessageLayout.tailWidth + GiftMessageLayout.insets.left + GiftMessageLayout.insets.right
                self.peer = peer
                self.text = GiftData.richLabel(text, width: GiftData.textWidth - inset, spoilersRevealed: spoilersRevealed)
            }

            public var bubbleSize: NSSize {
                let width = GiftMessageLayout.tailWidth + GiftMessageLayout.insets.left + text.layoutSize.width + GiftMessageLayout.insets.right
                let height = GiftMessageLayout.insets.top + text.layoutSize.height + GiftMessageLayout.insets.bottom
                return NSMakeSize(width, max(height, GiftMessageLayout.avatarSize))
            }

            public var size: NSSize {
                let bubble = bubbleSize
                return NSMakeSize(GiftMessageLayout.avatarSize + GiftMessageLayout.avatarSpacing + bubble.width, bubble.height)
            }

            public var height: CGFloat {
                return GiftMessageLayout.topSpacing + size.height + GiftMessageLayout.bottomSpacing
            }
        }

        public let from: PeerId
        public let to: PeerId
        public let text: TelegramTextLayout
        public let info: TelegramTextLayout?
        public let source: Source
        public let ribbon: Ribbon?

        public let authorBlock: TextBlock?
        public let author: EnginePeer?

        public let uniqueAttributes: UniqueAttributes?
        public let giftMessage: GiftMessage?
        public let isPrepaidUpgrade: Bool

        public init(from: PeerId, to: PeerId, text: LoomCoreTextBackend.Label, info: ChatTextSpans?, infoLineLimit: Int = 0, source: Source, ribbon: Ribbon?,
                    uniqueAttributes: UniqueAttributes?, giftMessage: GiftMessage?, authorTitle: LoomCoreTextBackend.Label?, author: EnginePeer?, isPrepaidUpgrade: Bool,
                    spoilersRevealed: Bool = false) {
            self.from = from
            self.to = to
            self.text = TelegramTextLayout(text, width: Self.textWidth, alignment: .center)
            self.info = info.map {
                Self.richLabel($0, width: Self.textWidth, lineLimit: infoLineLimit, alignment: .center, spoilersRevealed: spoilersRevealed)
            }
            self.source = source
            self.ribbon = ribbon
            self.uniqueAttributes = uniqueAttributes
            self.giftMessage = giftMessage
            self.isPrepaidUpgrade = isPrepaidUpgrade
            authorBlock = authorTitle.map { title in
                TextBlock(leadingLine: title, width: Self.textWidth, truncation: .middle, color: PlatformColor.black.withAlphaComponent(0.15))
            }
            self.author = author
        }
        
        fileprivate static func richLabel(_ text: ChatTextSpans, width: CGFloat, lineLimit: Int = 0, alignment: LoomTextAlignment = .leading,
                                          spoilersRevealed: Bool) -> TelegramTextLayout {
            let paragraph = text.paragraph
            let layout = text.hasBlocks ? paragraph.layout(width: width) : paragraph.layout(width: width, lineLimit: lineLimit, alignment: alignment)
            let interactions = text.hasBlocks ? TextViewInteractions(copyToClipboard: { Platform.current.pasteboard.copy($0) }) : TextViewInteractions()
            let spoilerColor = text.spoilerRanges.first.map { text.ink(at: $0.location) }
            return layout.selectable(interactions: interactions, spoilerColor: spoilersRevealed ? nil : spoilerColor ?? presentation.colors.text)
        }

        public var stickerSize: NSSize {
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
            if let authorBlock {
                height += authorBlock.size.height
            }
            return height + 38
        }
        
        public var alt: String {
            guard case .premium(let months) = source else { return "" }
            switch months {
            case 1:
                return "1️⃣"
            case 3:
                return "2️⃣"
            case 6:
                return "3️⃣"
            case 12:
                return "4️⃣"
            default:
                return "5️⃣"
            }
        }
    }
    
    public struct SuggestPhotoData {
        public let text: String
        public let image: TelegramMediaImage
        public let isIncoming: Bool
        public init(from _: PeerId, to _: PeerId, text: String, isIncoming: Bool, image: TelegramMediaImage) {
            self.text = text
            self.isIncoming = isIncoming
            self.image = image
        }
    }
    
    public struct SetThemeData {
        public let text: String
        public let gift: StarGift.UniqueGift
        public init(text: String, gift: StarGift.UniqueGift) {
            self.text = text
            self.gift = gift
        }
    }
    
    public struct CommunityChangedData {
        public let text: String
        public let communityId: PeerId
        public init(text: String, communityId: PeerId) {
            self.text = text
            self.communityId = communityId
        }
    }

    public struct SuggestpostHeader {
        public let attributes: ChatServicePayloads.GiftData.UniqueAttributes
        public init(text: String, peer: Peer, isIncoming: Bool) {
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

            let tableWidth: CGFloat = 140
            let labelColor = color.withAlphaComponent(0.7)
            attributes = .init(
                header: ChatTextComposer(boldMarked: isIncoming ? L.chat.serviceSuggestPostHeaderTitle(peer.displayTitle) : L.chat.serviceSuggestPostHeaderTitleYou, color: color, font: .medium(.text), bold: .medium(.text)).label,
                headerAlignment: .center,
                attributes: [
                    .init(
                        name: LoomCoreTextBackend.Label(L.chat.serviceSuggestPostHeaderLabelPrice, font: .normal(.text), color: labelColor.cgColor),
                        value: LoomCoreTextBackend.Label(amountString, font: .medium(.text), color: color.cgColor),
                        tableWidth: tableWidth
                    ),
                    .init(
                        name: LoomCoreTextBackend.Label(L.chat.serviceSuggestPostHeaderLabelTime, font: .normal(.text), color: labelColor.cgColor),
                        value: LoomCoreTextBackend.Label(timeString, font: .medium(.text), color: color.cgColor),
                        tableWidth: tableWidth
                    )
                ],
                width: tableWidth
            )
        }
        
        public var height: CGFloat {
            return attributes.height
        }
    }
    
    public struct WallpaperData {
        public let wallpaper: Wallpaper
        public let isIncoming: Bool
        public let installed: TelegramWallpaper?
        public init(wallpaper: Wallpaper, peerId _: PeerId, isIncoming: Bool, forBoth _: Bool, installed: TelegramWallpaper?) {
            self.wallpaper = wallpaper
            self.isIncoming = isIncoming
            self.installed = installed
        }
    }
    
    public struct WalletTransferData {
        public static let cardSize = NSMakeSize(216, 148)
        public static let outerInset: CGFloat = 4
        public static let captionWidth: CGFloat = cardSize.width - 24
        public static let captionSpacing: CGFloat = 7
        public static let captionBottomInset: CGFloat = 4

        public let amount: Int64
        public let isIncoming: Bool
        public let transactionId: String
        public let comment: String?
        public let commentEncrypted: Bool
        public var hasEncryptedComment: Bool { commentEncrypted }
        public let peer: EnginePeer?
        public let peerAddress: String
        public let name: String
        public let operationId: String?
        public let pendingTransactionId: String?
        public let captionLayout: TelegramTextLayout?

        public init(amount: Int64, isIncoming: Bool, transactionId: String, comment: String?, commentEncrypted: Bool = false, peer: EnginePeer?, peerAddress: String, name: String, operationId: String? = nil, pendingTransactionId: String? = nil, textColor: PlatformColor) {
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
            if commentEncrypted {
                let placeholder = L.chat.serviceItemEncryptedComment
                let spoiler = MessageTextEntity(range: 0 ..< (placeholder as NSString).length, type: .Spoiler)
                let spans = ChatTextSpans(message: placeholder, entities: [spoiler], fontSize: 13, color: textColor, spoilers: true) ?? ChatTextSpans(placeholder, color: textColor, font: .normal(13))
                captionLayout = spans.paragraph.layout(width: Self.captionWidth, alignment: .center).selectable(spoilerColor: textColor)
            } else if let comment, !comment.isEmpty {
                captionLayout = TelegramTextLayout(LoomCoreTextBackend.Label(comment, font: .normal(13), color: textColor.cgColor), width: Self.captionWidth, alignment: .center)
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
