import TelegramContext
import TelegramTheme
import TelegramUtils
import GeneralRows
import InputDataUI
import Localization
import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import WalletContext

func walletTransactionDateText(_ timestamp: Int32, environment: WalletUIEnvironment) -> String {
    var t: time_t = Int(timestamp)
    var timeinfo = tm()
    localtime_r(&t, &timeinfo)

    let day = "\(timeinfo.tm_mday)"
    let time = environment.shortTimestamp(hours: Int32(timeinfo.tm_hour), minutes: Int32(timeinfo.tm_min))

    switch timeinfo.tm_mon + 1 {
    case 1:
        return strings().timePreciseMediumDateM1(day, time)
    case 2:
        return strings().timePreciseMediumDateM2(day, time)
    case 3:
        return strings().timePreciseMediumDateM3(day, time)
    case 4:
        return strings().timePreciseMediumDateM4(day, time)
    case 5:
        return strings().timePreciseMediumDateM5(day, time)
    case 6:
        return strings().timePreciseMediumDateM6(day, time)
    case 7:
        return strings().timePreciseMediumDateM7(day, time)
    case 8:
        return strings().timePreciseMediumDateM8(day, time)
    case 9:
        return strings().timePreciseMediumDateM9(day, time)
    case 10:
        return strings().timePreciseMediumDateM10(day, time)
    case 11:
        return strings().timePreciseMediumDateM11(day, time)
    case 12:
        return strings().timePreciseMediumDateM12(day, time)
    default:
        return time
    }
}

private let walletTransactionAvatarSize = NSMakeSize(40, 40)
private let walletTransactionPendingBadgeSize = NSMakeSize(14, 14)
private let walletTransactionPendingIndicatorSize = NSMakeSize(9, 9)
private let walletTransactionCollectibleImageSize = NSMakeSize(40, 40)
private let walletTransactionCollectibleChipHeight: CGFloat = 44

@available(macOS 10.15, *)
func walletOnchainGiftActionTitle(_ action: WalletOnchainGiftAction, direction: WalletContext.Transaction.Direction) -> String {
    switch action {
    case .buy: return action.isSoldLot(direction: direction) ? "Sold" : strings().walletTransactionRowItemPurchased //TODOLANG
    case .list: return strings().walletTransactionRowItemPutOnSale
    case let .changePrice(oldPrice, newPrice):
        let newValue = formatTonAmountText(newPrice, maxDecimalPositions: nil)
        if oldPrice != nil {
            return "Repriced to \(newValue) Gram" //TODOLANG
        }
        return strings().walletTransactionRowItemPutOnSaleFor(newValue)
    case .delist: return strings().walletTransactionRowItemRemovedFromSale
    case .offerCreate: return strings().walletTransactionRowItemOfferSent
    case .offerAccept: return strings().walletTransactionRowItemOfferAccepted
    case .offerCancel: return strings().walletTransactionRowItemOfferCancelled
    case .offerDecline: return strings().walletTransactionRowItemOfferDeclined
    case .offerExpire: return strings().walletTransactionRowItemOfferExpired
    }
}

@available(macOS 10.15, *)
func walletOnchainGiftActionStatus(_ action: WalletOnchainGiftAction, direction: WalletContext.Transaction.Direction) -> String {
    if case let .changePrice(oldPrice, _) = action {
        return oldPrice == nil ? strings().walletTransactionRowItemPutOnSale : "Repriced" //TODOLANG
    }
    return walletOnchainGiftActionTitle(action, direction: direction)
}

@available(macOS 10.15, *)
func walletOnchainGiftAvatarStyle(_ action: WalletOnchainGiftAction, direction: WalletContext.Transaction.Direction) -> (direction: WalletContext.Transaction.Direction, showsExchange: Bool) {
    switch action {
    case .buy:
        return (action.isSoldLot(direction: direction) ? .incoming : .outgoing, true)
    case let .offerAccept(_, isBuyer, _, _):
        return (isBuyer ? .outgoing : .incoming, true)
    case .list, .changePrice, .offerCreate:
        return (.outgoing, false)
    case .delist, .offerCancel, .offerDecline, .offerExpire:
        return (.incoming, false)
    }
}

struct WalletOnchainGiftOfferDetails: Equatable {
    let counterpartyTitle: String
    let counterpartyAddress: String?
    private(set) var price: Int64? = nil
    private(set) var serviceFee: Int64? = nil
    private(set) var fine: Int64? = nil
    private(set) var expiresAt: Int32? = nil

    @available(macOS 10.15, *)
    init?(_ action: WalletOnchainGiftAction, giftOwner: StarGift.UniqueGift.Owner?, walletAddress: String?) {
        guard let offer = action.offer else {
            return nil
        }
        switch action {
        case let .offerCreate(_, _, _, _, expiresAt):
            self.counterpartyTitle = strings().walletTransactionControllerRecipient
            self.expiresAt = expiresAt
        case let .offerAccept(_, isBuyer, price, serviceFee):
            self.counterpartyTitle = isBuyer ? strings().walletTransactionControllerSeller : strings().walletTransactionControllerBuyer
            self.price = price
            self.serviceFee = serviceFee > 0 ? serviceFee : nil
        case let .offerCancel(_, _, _, fine):
            self.counterpartyTitle = strings().walletTransactionControllerRecipient
            self.fine = fine
        case .offerDecline, .offerExpire:
            self.counterpartyTitle = strings().walletTransactionControllerSeller
        case .buy, .list, .delist, .changePrice:
            return nil
        }
        if let counterpartyAddress = offer.counterpartyAddress, !counterpartyAddress.isEmpty {
            self.counterpartyAddress = counterpartyAddress
        } else if case .offerAccept = action {
            self.counterpartyAddress = nil
        } else if case let .address(ownerAddress) = giftOwner, !ownerAddress.isEmpty,
                  !WalletContext.isSelfTransfer(recipient: ownerAddress, walletAddress: walletAddress) {
            self.counterpartyAddress = ownerAddress
        } else {
            self.counterpartyAddress = nil
        }
    }

    var serviceFeePercentText: String? {
        guard let serviceFee, let price, price > 0 else {
            return nil
        }
        let percent = Double(serviceFee) * 100.0 / Double(price)
        let text = abs(percent - percent.rounded()) < 0.05 ? "\(Int(percent.rounded()))" : String(format: "%.1f", percent)
        return "(\(text.replacingOccurrences(of: ".", with: walletDecimalSeparator))%)"
    }
}

@available(macOS 10.15, *)
private func walletTransactionCollectibleKindText(_ kind: WalletContext.Transaction.CollectibleTransfer.Kind) -> String {
    switch kind {
    case .gift:
        return strings().walletTransactionRowItemCollectibleGift
    case .username:
        return strings().walletTransactionRowItemUsername
    case .anonymousNumber:
        return strings().walletTransactionRowItemAnonymousNumber
    case .other:
        return strings().walletTransactionRowItemCollectible
    }
}

private func walletTransactionPendingBadgeFrame() -> NSRect {
    let circlePoint = NSMakePoint(
        walletTransactionAvatarSize.width / 2.0 + cos(CGFloat.pi / 4.0) * walletTransactionAvatarSize.width / 2.0 + 1.0,
        walletTransactionAvatarSize.height / 2.0 - sin(CGFloat.pi / 4.0) * walletTransactionAvatarSize.height / 2.0 - 1.0
    )
    return NSMakeRect(
        circlePoint.x - walletTransactionPendingBadgeSize.width / 2.0,
        circlePoint.y - walletTransactionPendingBadgeSize.height / 2.0,
        walletTransactionPendingBadgeSize.width,
        walletTransactionPendingBadgeSize.height
    )
}

private func walletTransactionPendingMaskPath(flipped: Bool) -> CGPath {
    let bounds = NSMakeRect(0, 0, walletTransactionAvatarSize.width, walletTransactionAvatarSize.height)
    var cutout = walletTransactionPendingBadgeFrame().insetBy(dx: -2.0, dy: -2.0)
    if !flipped {
        cutout.origin.y = bounds.height - cutout.maxY
    }
    let path = CGMutablePath()
    path.addRect(bounds)
    path.addEllipse(in: cutout)
    return path
}

@available(macOS 10.15, *)
private func walletTransactionKeyChangeImage() -> CGImage? {
    var symbol: CGImage? = nil
    if let url = Bundle.module.url(forResource: "WalletTransactionKey", withExtension: "pdf"), let image = NSImage(contentsOf: url) {
        symbol = image.precomposed(.white)
    } else if #available(macOS 11.0, *) {
        symbol = NSImage(systemSymbolName: "key.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold))?
            .precomposed(.white)
    }
    return walletTransactionServiceImage(symbol: symbol, symbolSize: symbol?.backingSize)
}

private func walletTransactionOnrampImage(providerName: String) -> CGImage? {
    let imageName: String
    switch providerName {
    case "MoonPay":
        imageName = "Wallet_TransactionCard"
    case "Walt":
        imageName = "Wallet_TransactionWalt"
    default:
        return nil
    }
    guard let symbol = NSImage(named: imageName)?.precomposed(.white) else {
        return nil
    }
    return walletTransactionServiceImage(symbol: symbol, symbolSize: symbol.backingSize)
}

private func walletTransactionServiceImage(symbol: CGImage?, symbolSize: NSSize?) -> CGImage? {
    let size = NSMakeSize(40, 40)
    return generateImage(size, contextGenerator: { size, ctx in
        ctx.clear(NSMakeRect(0, 0, size.width, size.height))
        ctx.saveGState()
        ctx.addEllipse(in: NSMakeRect(0, 0, size.width, size.height))
        ctx.clip()
        let gradientColors = [NSColor(rgb: 0x2a9ef1).cgColor, NSColor(rgb: 0x72d5fd).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: gradientColors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(gradient, start: NSMakePoint(0, 0), end: NSMakePoint(0, size.height), options: [])
        }
        ctx.restoreGState()
        if let symbol, let symbolSize {
            let rect = NSMakeRect((size.width - symbolSize.width) / 2, (size.height - symbolSize.height) / 2, symbolSize.width, symbolSize.height)
            ctx.draw(symbol, in: rect)
        }
    })
}

@available(macOS 10.15, *)
func walletTransactionAvatarImage(direction: WalletContext.Transaction.Direction, showsExchange: Bool = false) -> CGImage? {
    guard direction != .unknown else {
        return nil
    }

    let size = NSMakeSize(40, 40)
    let arrow = NSImage(named: "Wallet_TransactionArrow")?.precomposed(
        flipVertical: direction == .incoming,
        flipHorizontal: direction == .incoming
    )
    return generateImage(size, contextGenerator: { size, ctx in
        ctx.clear(NSMakeRect(0, 0, size.width, size.height))
        ctx.saveGState()
        ctx.addEllipse(in: NSMakeRect(0, 0, size.width, size.height))
        ctx.clip()
        let gradientColors: CFArray
        switch direction {
        case .incoming:
            gradientColors = [NSColor(rgb: 0x32b83b).cgColor, NSColor(rgb: 0x87d93b).cgColor] as CFArray
        case .outgoing, .unknown:
            gradientColors = [NSColor(rgb: 0x2a9ef1).cgColor, NSColor(rgb: 0x72d5fd).cgColor] as CFArray
        }
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: gradientColors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(gradient, start: NSMakePoint(0, 0), end: NSMakePoint(0, size.height), options: [])
        } else {
            ctx.setFillColor(walletClassicAccent.cgColor)
            ctx.fill(NSMakeRect(0, 0, size.width, size.height))
        }

        if showsExchange {
            let center = NSMakePoint(size.width / 2, size.height / 2)
            ctx.saveGState()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: NSMakeRect(center.x - 11, center.y - 11, 22, 22))
            ctx.setBlendMode(.destinationOut)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1.6)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for direction: CGFloat in [-1, 1] {
                let x = center.x + direction * 3.75
                let tip = center.y + direction * 4.4
                let shoulder = tip - direction * 2.5
                ctx.move(to: NSMakePoint(x, center.y - direction * 4.4))
                ctx.addLine(to: NSMakePoint(x, tip))
                ctx.move(to: NSMakePoint(x - 2.5, shoulder))
                ctx.addLine(to: NSMakePoint(x, tip))
                ctx.addLine(to: NSMakePoint(x + 2.5, shoulder))
            }
            ctx.strokePath()
            ctx.setBlendMode(.normal)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        } else if let arrow {
            let arrowSize = NSMakeSize(28, 28)
            ctx.draw(arrow, in: NSMakeRect(
                floor((size.width - arrowSize.width) / 2.0),
                floor((size.height - arrowSize.height) / 2.0),
                arrowSize.width,
                arrowSize.height
            ))
        }

        ctx.restoreGState()
    })
}

private func walletTransactionPendingGramIcon() -> CGImage? {
    guard let icon = NSImage(named: "Wallet_TransactionGram")?.precomposed(theme.colors.grayText), let highlight = NSImage(named: "Wallet_TransactionGramHighlight")?.precomposed() else {
        return nil
    }
    let size = NSMakeSize(18, 18)
    return generateImage(size, contextGenerator: { size, ctx in
        ctx.clear(size.bounds)
        ctx.draw(icon, in: size.bounds)
        ctx.draw(highlight, in: size.bounds)
    })
}

private func formatWalletTokenAmountText(_ value: Int64, decimalDigits: Int, showPlus: Bool, maxDecimalPositions: Int) -> String {
    let decimalSeparator = Locale.current.decimalSeparator ?? "."
    var digits = String(value.magnitude)
    while digits.count <= decimalDigits {
        digits.insert("0", at: digits.startIndex)
    }

    let fractionStart = digits.index(digits.endIndex, offsetBy: -decimalDigits)
    let integralPart = String(digits[..<fractionStart])
    var fractionalPart = String(digits[fractionStart...])
    while fractionalPart.last == "0" {
        fractionalPart.removeLast()
    }
    if fractionalPart.count > maxDecimalPositions {
        fractionalPart = String(fractionalPart.prefix(maxDecimalPositions))
    }

    var result = integralPart
    if !fractionalPart.isEmpty {
        result.append(decimalSeparator)
        result.append(fractionalPart)
    }
    if value < 0 {
        result.insert("-", at: result.startIndex)
    } else if showPlus {
        result.insert("+", at: result.startIndex)
    }
    return result
}

let walletTransactionAddressTitleScale: CGFloat = 14.0 / 17.0
let walletTransactionAddressTitleContentSize = NSMakeSize(152, 22)

func walletTransactionAddressTitle(address: String, domain: String?) -> (title: String, chipAddress: String?) {
    if let domain {
        return (domain, nil)
    }
    var address = address
    if #available(macOS 10.15, *) {
        address = WalletContext.transferAddress(from: address, preserveBounce: true) ?? address
    }
    guard !address.isEmpty else {
        return (strings().walletTransactionRowItemUnknownAddress, nil)
    }
    let title = address.count > 8 ? "\(address.prefix(4))…\(address.suffix(4))" : address
    return (title, address.count > 12 ? address : nil)
}

func walletTransactionAddressTitleChipFrame(index: Int, scale: CGFloat) -> NSRect {
    return NSMakeRect(CGFloat(index) * 52 * scale, 0, 48 * scale, 22 * scale)
}

func walletTransactionAddressTitleGroups(_ address: String) -> [String] {
    return [
        String(address.prefix(4)),
        String(address.dropFirst(4).prefix(2)) + String(address.suffix(6).prefix(2)),
        String(address.suffix(4))
    ]
}

@available(macOS 10.15, *)
final class WalletTransactionRowItem: GeneralRowItem {
    fileprivate let context: any AccountContextProtocol
    let environment: WalletUIEnvironment
    fileprivate let transaction: WalletContext.Transaction
    fileprivate let callback: (WalletContext.Transaction, (() -> NSView?)?) -> Void

    fileprivate let titleLayout: TextViewLayout
    fileprivate let subtitleLayout: TextViewLayout
    fileprivate let dateLayout: TextViewLayout
    fileprivate let sendingLayout: TextViewLayout
    fileprivate let amountLayout: TextViewLayout
    fileprivate let giftCountLayout: TextViewLayout?
    fileprivate let giftCountIcon: CGImage?
    fileprivate let leadsWithGrams: Bool
    fileprivate let usesGiftLayout: Bool
    private let showsCurrencyAmount: Bool
    fileprivate let avatarImage: CGImage?
    fileprivate let peerId: PeerId?
    fileprivate let amountIcon: CGImage?
    fileprivate let isPending: Bool
    fileprivate let isFailed: Bool
    fileprivate let collectibleTitleLayout: TextViewLayout?
    fileprivate let collectibleSubtitleLayout: TextViewLayout?
    fileprivate let collectibleImage: TelegramMediaWebFile?
    fileprivate var collectibleContentWidth: CGFloat = 0
    fileprivate let titleAddress: String?
    fileprivate var addressTitleLayouts: [TextViewLayout] = []
    fileprivate var addressTitleScale: CGFloat = walletTransactionAddressTitleScale
    let transferAnimation: WalletPendingTransferAnimation?

    @available(macOS 10.15, *)
    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, environment: WalletUIEnvironment, transaction: WalletContext.Transaction, walletAddress: String? = nil, transferAnimation: WalletPendingTransferAnimation? = nil, viewType: GeneralViewType, callback: @escaping (WalletContext.Transaction, (() -> NSView?)?) -> Void) {
        self.context = context
        self.environment = environment
        self.transaction = transaction
        self.callback = callback
        self.transferAnimation = transferAnimation
        self.isPending = transaction.status == .pending && transaction.kind != .keyChange && transferAnimation == nil
        self.isFailed = transaction.status == .failed
        let giftAction = transaction.onchainGiftAction
        let showsGiftPriceChange: Bool
        if case .changePrice = giftAction {
            showsGiftPriceChange = true
        } else {
            showsGiftPriceChange = false
        }
        let offer = giftAction?.offer
        let displayedDirection: WalletContext.Transaction.Direction
        if offer != nil {
            displayedDirection = transaction.amount == 0 ? .unknown : (transaction.amount > 0 ? .incoming : .outgoing)
        } else {
            displayedDirection = transaction.isSelfTransfer(walletAddress: walletAddress) ? .incoming : transaction.direction
        }
        let usesGiftLayout = transaction.kind == .transfer && transaction.status == .completed
            && transaction.collectible?.kind == .gift && (giftAction != nil || displayedDirection != .unknown)
        self.usesGiftLayout = usesGiftLayout
        let itemDirection: WalletContext.Transaction.Direction
        switch giftAction {
        case .buy, .delist:
            itemDirection = .incoming
        case .list, .changePrice(oldPrice: nil, newPrice: _):
            itemDirection = .outgoing
        case .changePrice:
            itemDirection = .unknown
        case .offerCreate, .offerAccept, .offerCancel, .offerDecline, .offerExpire, nil:
            itemDirection = displayedDirection
        }

        let titleText: String
        var titleAddress: String? = nil
        var peerId: PeerId? = nil
        switch transaction.peer {
        case let .user(peer, _, _):
            let displayName = environment.peerTitle(peer._asPeer(), compact: false)
            titleText = displayName.isEmpty ? strings().walletTransactionRowItemTelegramUser : displayName
            peerId = peer.id
        case let .channel(peer, _, _):
            titleText = environment.peerTitle(peer._asPeer(), compact: false)
            peerId = peer.id
        case let .address(address, _):
            let addressTitle = walletTransactionAddressTitle(address: address, domain: transaction.peer.domain)
            titleText = addressTitle.title
            titleAddress = addressTitle.chipAddress
        case let .onramp(_, _, providerName):
            titleText = providerName == "MoonPay" ? strings().walletTransactionRowItemCardTopUp : strings().walletTransactionRowItemCryptoTopUp
        case .telegramGift:
            titleText = strings().walletTransactionRowItemTelegram
        case .unsupported:
            titleText = giftAction != nil ? strings().walletTransactionRowItemTelegram : strings().walletTransactionRowItemUnknownAddress
        }
        self.titleLayout = TextViewLayout(.initialize(string: titleText, color: theme.colors.text, font: .medium(.title)), maximumNumberOfLines: 1)
        self.titleAddress = titleAddress

        var subtitleText: String
        var amountPrefix: String
        var amountColor: NSColor
        switch displayedDirection {
        case .incoming:
            if transaction.collectible != nil {
                subtitleText = strings().walletTransactionRowItemIncomingCollectible
            } else if case .user = transaction.peer {
                subtitleText = strings().walletTransactionRowItemIncomingTransfer
            } else {
                subtitleText = strings().walletTransactionRowItemDeposit
            }
            amountPrefix = "+"
            switch transaction.currency {
            case .ton:
                amountColor = theme.colors.greenUI
            case .usdt:
                amountColor = NSColor(rgb: 0x0B9696)
            }
        case .outgoing:
            if transaction.collectible != nil {
                subtitleText = strings().walletTransactionRowItemOutgoingCollectible
            } else if case .user = transaction.peer {
                subtitleText = strings().walletTransactionRowItemOutgoingTransfer
            } else {
                subtitleText = strings().walletTransactionRowItemWithdrawal
            }
            amountPrefix = "–"
            amountColor = theme.colors.text
        case .unknown:
            subtitleText = ""
            amountPrefix = ""
            amountColor = theme.colors.text
        }
        if case let .onramp(_, _, providerName) = transaction.peer {
            subtitleText = providerName
        }
        if case .telegramGift(true) = transaction.peer {
            switch displayedDirection {
            case .incoming: subtitleText = strings().walletTransactionRowItemMovedFromProfile
            case .outgoing: subtitleText = strings().walletTransactionRowItemMovedToProfile
            case .unknown: break
            }
        }
        if let giftAction {
            subtitleText = transaction.collectible == nil ? walletOnchainGiftActionTitle(giftAction, direction: transaction.direction) : strings().walletTransactionRowItemOnChainGift
            if transaction.amount == 0 {
                amountPrefix = ""
            }
        }
        if transaction.kind == .keyChange {
            subtitleText = strings().walletTransactionRowItemKeyUpdate
            amountPrefix = "–"
            amountColor = theme.colors.text
        }
        if self.isPending {
            amountColor = theme.colors.grayText
        }
        if self.isFailed {
            amountColor = theme.colors.redUI
        }
        let subtitleColor: NSColor = self.isFailed ? theme.colors.redUI : theme.colors.text
        let displayedSubtitleText = self.isFailed ? strings().walletTransactionRowItemFailed : subtitleText
        self.subtitleLayout = TextViewLayout(.initialize(string: displayedSubtitleText, color: subtitleColor, font: .normal(.text)), maximumNumberOfLines: showsGiftPriceChange ? 0 : 1)

        let dateText = walletTransactionDateText(transaction.timestamp, environment: environment)
        self.dateLayout = TextViewLayout(.initialize(string: dateText, color: theme.colors.grayText, font: .normal(.text)), maximumNumberOfLines: 1)
        self.sendingLayout = TextViewLayout(.initialize(string: strings().walletTransactionRowItemSending, color: theme.colors.grayText, font: .normal(.text)), maximumNumberOfLines: 1)

        let showsGiftCount: Bool
        switch giftAction {
        case .buy, .offerAccept: showsGiftCount = usesGiftLayout
        default: showsGiftCount = false
        }
        let collectibleIncoming = giftAction?.isSoldLot(direction: transaction.direction) != true && giftAction?.movedCollectibleDirection == .incoming
        self.leadsWithGrams = showsGiftCount && !collectibleIncoming

        let amountText: String
        let isRepricing = showsGiftPriceChange && itemDirection == .unknown
        self.showsCurrencyAmount = offer != nil || transaction.collectible == nil || (giftAction != nil && (!usesGiftLayout || giftAction == .buy || isRepricing))
        if isRepricing || (showsGiftCount && transaction.amount == 0) {
            amountText = ""
            self.amountIcon = nil
        } else if !showsCurrencyAmount {
            let direction = usesGiftLayout ? itemDirection : displayedDirection
            amountText = direction == .incoming ? strings().walletTransactionRowItemIncomingItem : strings().walletTransactionRowItemOutgoingItem
            if usesGiftLayout {
                amountColor = direction == .incoming ? theme.colors.greenUI : theme.colors.text
            } else if direction != .incoming {
                amountColor = theme.colors.grayText
            }
            self.amountIcon = NSImage(named: "Wallet_TransactionCollectible")?.precomposed(amountColor)
        } else {
            let isKeyChange = transaction.kind == .keyChange
            let absoluteAmount = isKeyChange ? abs(transaction.amount) + transaction.fee : abs(transaction.amount)
            switch transaction.currency {
            case .ton:
                amountText = amountPrefix + formatTonAmountText(absoluteAmount, maxDecimalPositions: transaction.onchainGiftAction != nil ? nil : (isKeyChange ? 5 : 3))
                self.amountIcon = self.isPending ? walletTransactionPendingGramIcon() : NSImage(named: "Wallet_TransactionGram")?.precomposed(self.isFailed ? theme.colors.redUI : nil)
            case .usdt:
                amountText = amountPrefix + formatWalletTokenAmountText(absoluteAmount, decimalDigits: 6, showPlus: false, maxDecimalPositions: 2)
                self.amountIcon = NSImage(named: "Wallet_TransactionUsdt")?.precomposed(self.isPending ? theme.colors.grayText : self.isFailed ? theme.colors.redUI : nil)
            }
        }
        self.amountLayout = TextViewLayout(tonAmountAttributedString(amountText, integralFont: .semibold(15), fractionalFont: .semibold(12), color: amountColor), maximumNumberOfLines: 1)
        if showsGiftCount {
            let color = collectibleIncoming ? theme.colors.greenUI : theme.colors.text
            self.giftCountLayout = TextViewLayout(.initialize(string: collectibleIncoming ? strings().walletTransactionRowItemIncomingItem : strings().walletTransactionRowItemOutgoingItem, color: color, font: .semibold(15)), maximumNumberOfLines: 1)
            self.giftCountIcon = NSImage(named: "Wallet_TransactionCollectible")?.precomposed(color)
        } else {
            self.giftCountLayout = nil
            self.giftCountIcon = nil
        }

        if let collectible = transaction.collectible {
            let collectibleName = collectible.name.isEmpty ? walletTransactionCollectibleKindText(collectible.kind) : collectible.name
            self.collectibleTitleLayout = TextViewLayout(.initialize(string: collectibleName, color: theme.colors.text, font: usesGiftLayout ? .normal(13) : .semibold(14)), maximumNumberOfLines: 1)
            let subtitle: String
            if let giftAction {
                subtitle = walletOnchainGiftActionTitle(giftAction, direction: transaction.direction)
            } else if usesGiftLayout {
                if case .telegramGift(true) = transaction.peer {
                    subtitle = subtitleText
                } else {
                    subtitle = itemDirection == .incoming ? strings().walletTransactionRowItemReceived : strings().walletTransactionRowItemSent
                }
            } else {
                subtitle = walletTransactionCollectibleKindText(collectible.kind)
            }
            self.collectibleSubtitleLayout = TextViewLayout(.initialize(string: subtitle, color: usesGiftLayout ? theme.colors.text : theme.colors.grayText, font: usesGiftLayout ? .semibold(13) : .normal(13)), maximumNumberOfLines: showsGiftPriceChange ? 0 : 1)
            self.collectibleImage = walletCollectibleWebFile(collectible.thumbnail ?? collectible.image)
        } else {
            self.collectibleTitleLayout = nil
            self.collectibleSubtitleLayout = nil
            self.collectibleImage = nil
        }

        if transaction.kind == .keyChange {
            self.peerId = nil
            self.avatarImage = walletTransactionKeyChangeImage()
        } else if case let .onramp(_, _, providerName) = transaction.peer, let onrampImage = walletTransactionOnrampImage(providerName: providerName) {
            self.peerId = nil
            self.avatarImage = onrampImage
        } else {
            self.peerId = peerId
            let avatar = giftAction.map { walletOnchainGiftAvatarStyle($0, direction: transaction.direction) } ?? (direction: displayedDirection, showsExchange: false)
            self.avatarImage = walletTransactionAvatarImage(direction: avatar.direction, showsExchange: avatar.showsExchange)
        }

        super.init(initialSize, stableId: stableId, viewType: viewType)
    }

    fileprivate var giftHeaderHeight: CGFloat {
        return max(titleLayout.layoutSize.height, titleAddress == nil ? 0 : walletTransactionAddressTitleContentSize.height * addressTitleScale)
    }

    fileprivate var collectibleChipHeight: CGFloat {
        return max(walletTransactionCollectibleChipHeight, 28 + (collectibleSubtitleLayout?.layoutSize.height ?? 0))
    }

    override var height: CGFloat {
        if usesGiftLayout {
            return 7 + giftHeaderHeight + 7 + collectibleChipHeight + 5 + dateLayout.layoutSize.height + 9
        }
        if transaction.collectible != nil {
            return 132 + collectibleChipHeight - walletTransactionCollectibleChipHeight
        }
        let height = 7 + titleLayout.layoutSize.height + 2 + subtitleLayout.layoutSize.height + 3 + dateLayout.layoutSize.height + 7
        return max(58, height)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)

        amountLayout.measure(width: .greatestFiniteMagnitude)
        giftCountLayout?.measure(width: .greatestFiniteMagnitude)

        let leftInset = viewType.innerInset.left
        let rightInset = viewType.innerInset.right
        let amountIconSpacing: CGFloat = transaction.collectible == nil ? 3 : 1
        let amountZone = max(amountLayout.layoutSize.width, giftCountLayout?.layoutSize.width ?? 0) + amountIconSpacing + 18
        let textWidth = blockWidth - leftInset - 40 - 10 - rightInset

        let titleWidth = max(0, textWidth - amountZone - 12)
        titleLayout.measure(width: titleWidth)
        if let titleAddress {
            addressTitleScale = min(walletTransactionAddressTitleScale, titleWidth / walletTransactionAddressTitleContentSize.width)
            let font = NSFont.monospacedSystemFont(ofSize: 16 * addressTitleScale, weight: .semibold)
            addressTitleLayouts = walletTransactionAddressTitleGroups(titleAddress).enumerated().map { index, group in
                let color = usesGiftLayout && index == 1 ? theme.colors.grayText : theme.colors.text
                let layout = TextViewLayout(.initialize(string: group, color: color, font: font), maximumNumberOfLines: 1)
                layout.measure(width: .greatestFiniteMagnitude)
                return layout
            }
        }
        subtitleLayout.measure(width: textWidth)
        dateLayout.measure(width: textWidth)
        sendingLayout.measure(width: textWidth)
        if let collectibleTitleLayout, let collectibleSubtitleLayout {
            let chipWidth = textWidth - (giftCountLayout == nil ? 0 : amountZone + 8)
            let collectibleTextWidth = max(0, chipWidth - 50 - 8)
            collectibleTitleLayout.measure(width: collectibleTextWidth)
            collectibleSubtitleLayout.measure(width: collectibleTextWidth)
            collectibleContentWidth = min(max(0, chipWidth), 50 + max(collectibleTitleLayout.layoutSize.width, collectibleSubtitleLayout.layoutSize.width) + 10)
        } else {
            collectibleContentWidth = 0
        }

        return true
    }

    override func viewClass() -> AnyClass {
        return WalletTransactionRowView.self
    }

    override var accessibilityLabel: String? {
        let title = TGUIKitAccessibility.spokenText(titleLayout.attributedString)
        return title.isEmpty ? nil : title
    }

    override var accessibilityValue: String? {
        var amount = TGUIKitAccessibility.spokenText(amountLayout.attributedString)
        if showsCurrencyAmount && !amount.isEmpty {
            switch transaction.currency {
            case .ton:
                amount = walletTonAccessibilityText(amount)
            case .usdt:
                amount += " " + strings().walletTransactionAmountRowItemUsdt
            }
        }
        let status = isPending ? TGUIKitAccessibility.spokenText(sendingLayout.attributedString) : TGUIKitAccessibility.spokenText(dateLayout.attributedString)
        let parts: [String?]
        if usesGiftLayout {
            let counts = [giftCountLayout.map { TGUIKitAccessibility.spokenText($0.attributedString) }, amount]
            parts = (leadsWithGrams ? Array(counts.reversed()) : counts) + [collectibleTitleLayout.map { TGUIKitAccessibility.spokenText($0.attributedString) }, collectibleSubtitleLayout.map { TGUIKitAccessibility.spokenText($0.attributedString) }, status]
        } else {
            parts = [TGUIKitAccessibility.spokenText(subtitleLayout.attributedString), amount, collectibleTitleLayout.map { TGUIKitAccessibility.spokenText($0.attributedString) }, status]
        }
        let values = parts.compactMap { $0 }.filter { !$0.isEmpty }
        return values.isEmpty ? nil : values.joined(separator: ", ")
    }

    override var accessibilityRole: NSAccessibility.Role? {
        return .button
    }

    override var accessibilityIncludesChildren: Bool {
        return false
    }

    override func accessibilityPerformPress() -> Bool {
        callback(transaction, nil)
        return true
    }
}

@available(macOS 10.15, *)
final class WalletTransactionRowView: GeneralContainableRowView {
    private let avatarView = ImageView(frame: NSMakeRect(0, 0, 40, 40))
    private let titleView = TextView()
    private let subtitleView = TextView()
    private let dateView = TextView()
    private let amountView = TextView()
    private let amountIconView = ImageView(frame: NSMakeRect(0, 0, 18, 18))
    private let giftCountView = TextView()
    private let giftCountIconView = ImageView(frame: NSMakeRect(0, 0, 18, 18))
    private let collectibleBackgroundView = View()
    private let collectibleImagePlaceholderView = View(frame: NSMakeRect(0, 0, 40, 40))
    private let collectibleImageView = TransformImageView(frame: NSMakeRect(0, 0, 40, 40))
    private let collectibleArtworkView = ImageView(frame: NSMakeRect(0, 0, 40, 40))
    private let collectibleTitleView = TextView()
    private let collectibleSubtitleView = TextView()
    private let collectibleArtworkDisposable = MetaDisposable()
    private let collectibleImageFetchDisposable = MetaDisposable()
    private let peerDisposable = MetaDisposable()
    private var peerAvatarView: WalletUIAvatarView?
    private var addressTitleView: WalletTransactionAddressTitleView?
    private var pendingBadgeView: View?
    private var pendingIndicatorView: InfiniteProgressView?
    private var amountIconState: (id: AnyHashable, isPending: Bool)?
    private var transferAnimation: WalletPendingTransferAnimation?
    private var transferPresentation: (expansion: CGFloat, iconAlpha: CGFloat, iconScale: CGFloat, clockAlpha: CGFloat, time: Double)?
    private var pendingClockView: View?
    private var pendingStatusView: TextView?
    private let clockMinuteLayer = CALayer()
    private let clockHourLayer = CALayer()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        amountIconView.contentGravity = .resizeAspect
        amountIconView.isAccessibilityDecorative = true
        giftCountIconView.contentGravity = .resizeAspect
        giftCountIconView.isAccessibilityDecorative = true
        avatarView.isAccessibilityDecorative = true
        collectibleArtworkView.layer?.cornerRadius = 8
        collectibleArtworkView.layer?.masksToBounds = true
        collectibleArtworkView.isEventLess = true
        collectibleArtworkView.isAccessibilityDecorative = true
        collectibleBackgroundView.layer?.cornerRadius = 10
        collectibleImagePlaceholderView.layer?.cornerRadius = 8

        for textView in [titleView, subtitleView, dateView, amountView, giftCountView, collectibleTitleView, collectibleSubtitleView] {
            textView.userInteractionEnabled = false
            textView.isSelectable = false
        }
        collectibleBackgroundView.userInteractionEnabled = false
        collectibleImagePlaceholderView.userInteractionEnabled = false

        addSubview(avatarView)
        addSubview(titleView)
        addSubview(subtitleView)
        addSubview(dateView)
        addSubview(amountView)
        addSubview(amountIconView)
        addSubview(giftCountView)
        addSubview(giftCountIconView)
        addSubview(collectibleBackgroundView)
        addSubview(collectibleImagePlaceholderView)
        addSubview(collectibleImageView)
        addSubview(collectibleArtworkView)
        addSubview(collectibleTitleView)
        addSubview(collectibleSubtitleView)

        containerView.set(handler: { [weak self] _ in
            self?.updateColors()
        }, for: .Highlight)
        containerView.set(handler: { [weak self] _ in
            self?.updateColors()
        }, for: .Normal)
        containerView.set(handler: { [weak self] _ in
            self?.updateColors()
        }, for: .Hover)

        containerView.set(handler: { [weak self] _ in
            guard let item = self?.item as? WalletTransactionRowItem else {
                return
            }
            item.callback(item.transaction, { [weak self] in self?.containerView })
        }, for: .Click)
    }

    deinit {
        collectibleArtworkDisposable.dispose()
        collectibleImageFetchDisposable.dispose()
        peerDisposable.dispose()
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateColors() {
        super.updateColors()
        collectibleBackgroundView.backgroundColor = theme.colors.grayText.withAlphaComponent(0.08)
        collectibleImagePlaceholderView.backgroundColor = theme.colors.grayForeground
        if let item = item as? GeneralRowItem {
            self.background = item.viewType.rowBackground
            let lifted = (item as? WalletTransactionRowItem)?.transferAnimation != nil
            let highlighted = isSelect ? self.backdorColor : theme.colors.grayHighlight
            containerView.set(background: lifted ? .clear : self.backdorColor, for: .Normal)
            containerView.set(background: lifted ? .clear : highlighted, for: .Highlight)
        }
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)

        guard let item = item as? WalletTransactionRowItem else {
            return
        }

        if let current = transferAnimation, current !== item.transferAnimation {
            current.unbind(row: self)
        }
        transferAnimation = item.transferAnimation
        if item.transferAnimation == nil {
            resetTransferPresentation()
        }

        avatarView.image = item.avatarImage
        avatarView.isHidden = item.avatarImage == nil || item.peerId != nil

        if let peerId = item.peerId {
            let avatar: WalletUIAvatarView
            if let current = peerAvatarView {
                avatar = current
            } else {
                avatar = item.environment.makeAvatar(font: .avatar(15))
                avatar.userInteractionEnabled = false
                avatar.setFrameSize(walletTransactionAvatarSize)
                addSubview(avatar)
                peerAvatarView = avatar
            }
            let account = item.context.account
            peerDisposable.set((walletUIPeerView(peerId: peerId, postbox: account.postbox)
            |> deliverOnMainQueue).start(next: { [weak avatar] peer in
                avatar?.update(peer: peer)
            }))
        } else {
            peerDisposable.set(nil)
            peerAvatarView?.removeFromSuperview()
            peerAvatarView = nil
        }

        var avatarVisuals: [NSView] = [avatarView]
        if let peerAvatarView {
            avatarVisuals.append(peerAvatarView)
        }
        for view in avatarVisuals {
            if item.isPending {
                let maskLayer = CAShapeLayer()
                maskLayer.frame = NSMakeRect(0, 0, walletTransactionAvatarSize.width, walletTransactionAvatarSize.height)
                maskLayer.fillRule = .evenOdd
                maskLayer.path = walletTransactionPendingMaskPath(flipped: view.isFlipped)
                view.layer?.mask = maskLayer
            } else {
                view.layer?.mask = nil
            }
        }

        titleView.update(item.titleLayout)
        titleView.isHidden = item.titleAddress != nil
        if item.titleAddress != nil {
            let current: WalletTransactionAddressTitleView
            if let addressTitleView {
                current = addressTitleView
            } else {
                current = WalletTransactionAddressTitleView(frame: .zero)
                addSubview(current)
                addressTitleView = current
            }
            current.update(layouts: item.addressTitleLayouts, scale: item.addressTitleScale)
        } else {
            addressTitleView?.removeFromSuperview()
            addressTitleView = nil
        }
        subtitleView.update(item.subtitleLayout)
        subtitleView.isHidden = item.usesGiftLayout
        dateView.update(item.dateLayout)
        amountView.update(item.amountLayout)
        giftCountView.isHidden = item.giftCountLayout == nil
        if let layout = item.giftCountLayout {
            giftCountView.update(layout)
        }
        giftCountIconView.image = item.giftCountIcon
        giftCountIconView.isHidden = item.giftCountIcon == nil
        amountIconView.image = item.amountIcon
        amountIconView.isHidden = item.amountIcon == nil
        if animated, let amountIconState, amountIconState.id == item.stableId, amountIconState.isPending != item.isPending {
            amountIconView.layer?.animateContents()
        }
        amountIconState = (item.stableId, item.isPending)

        let hasCollectible = item.transaction.collectible != nil
        collectibleBackgroundView.isHidden = !hasCollectible
        collectibleImagePlaceholderView.isHidden = !hasCollectible
        collectibleTitleView.isHidden = !hasCollectible
        collectibleSubtitleView.isHidden = !hasCollectible
        if let collectibleTitleLayout = item.collectibleTitleLayout, let collectibleSubtitleLayout = item.collectibleSubtitleLayout {
            collectibleTitleView.update(collectibleTitleLayout)
            collectibleSubtitleView.update(collectibleSubtitleLayout)
        }

        collectibleImageView.clear()
        collectibleImageFetchDisposable.set(nil)
        if hasCollectible, let image = item.collectibleImage {
            collectibleImageView.isHidden = false
            collectibleImageView.setSignal(item.environment.webFilePhoto( photo: image, scale: backingScaleFactor, useActualDimensions: true), clearInstantly: true)
            collectibleImageFetchDisposable.set(fetchedMediaResource(mediaBox: item.context.account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: MediaResourceReference.standalone(resource: image.resource)).start())
            collectibleImageView.set(arguments: TransformImageArguments(corners: ImageCorners(radius: 8), imageSize: walletTransactionCollectibleImageSize, boundingSize: walletTransactionCollectibleImageSize, intrinsicInsets: NSEdgeInsetsZero))
        } else {
            collectibleImageView.isHidden = true
        }

        collectibleArtworkDisposable.set(nil)
        collectibleArtworkView.image = nil
        collectibleArtworkView.isHidden = true
        if let collectible = item.transaction.collectible, collectible.kind == .gift {
            collectibleArtworkDisposable.set((WalletCollectibleArtworks.shared.artwork(walletTransactionDisplayCollectible(collectible), context: item.context)
            |> deliverOnMainQueue).start(next: { [weak self, weak item] artwork in
                guard let self, let item, self.item === item else {
                    return
                }
                let image = walletCollectibleCellImage(artwork, side: walletTransactionCollectibleImageSize.width, silhouette: false)
                self.collectibleArtworkView.image = image
                self.collectibleArtworkView.isHidden = image == nil
            }))
        }

        if item.isPending, item.avatarImage != nil || item.peerId != nil {
            let badgeView: View
            let indicatorView: InfiniteProgressView
            if let currentBadge = pendingBadgeView, let currentIndicator = pendingIndicatorView {
                badgeView = currentBadge
                indicatorView = currentIndicator
            } else {
                badgeView = View(frame: NSMakeRect(0, 0, walletTransactionPendingBadgeSize.width, walletTransactionPendingBadgeSize.height))
                badgeView.userInteractionEnabled = false
                badgeView.layer?.cornerRadius = walletTransactionPendingBadgeSize.height / 2.0
                indicatorView = InfiniteProgressView(color: .white, lineWidth: 1.5)
                indicatorView.userInteractionEnabled = false
                indicatorView.setFrameSize(walletTransactionPendingIndicatorSize)
                indicatorView.progress = nil
                badgeView.addSubview(indicatorView)
                indicatorView.setFrameOrigin(NSMakePoint(
                    (walletTransactionPendingBadgeSize.width - walletTransactionPendingIndicatorSize.width) / 2.0,
                    (walletTransactionPendingBadgeSize.height - walletTransactionPendingIndicatorSize.height) / 2.0
                ))
                addSubview(badgeView)
                pendingBadgeView = badgeView
                pendingIndicatorView = indicatorView
            }
            badgeView.backgroundColor = theme.colors.grayText
            badgeView.isHidden = false
        } else {
            pendingBadgeView?.removeFromSuperview()
            pendingBadgeView = nil
            pendingIndicatorView = nil
        }
        pendingStatusView?.update(item.sendingLayout)

        needsLayout = true
        item.transferAnimation?.bind(row: self)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        transferAnimation?.updateLink()
    }

    var transferIconFrame: NSRect {
        return amountIconView.frame
    }

    var transferAmountFrame: NSRect {
        let frame = amountView.frame
        guard let presentation = transferPresentation, let item = item as? WalletTransactionRowItem else { return frame }
        let transform = walletPendingTransferAmountTransform(expansion: presentation.expansion, width: frame.width, verticalOffset: containerView.bounds.midY - frame.midY, isCollectible: item.transaction.collectible != nil)
        let size = NSMakeSize(frame.width * transform.scale, frame.height * transform.scale)
        return NSMakeRect(frame.midX - size.width / 2 + transform.translation.x, frame.midY - size.height / 2 + transform.translation.y, size.width, size.height)
    }

    var transferRightInset: CGFloat {
        return (item as? WalletTransactionRowItem)?.viewType.innerInset.right ?? 0.0
    }

    func applyTransferPresentation(expansion: CGFloat, iconAlpha: CGFloat, iconScale: CGFloat, clockAlpha: CGFloat, time: Double) {
        transferPresentation = (expansion, iconAlpha, iconScale, clockAlpha, time)
        guard let item = item as? WalletTransactionRowItem, item.transferAnimation != nil else {
            return
        }
        if let layer = amountView.layer {
            let transform = walletPendingTransferAmountTransform(expansion: expansion, width: amountView.frame.width, verticalOffset: containerView.bounds.midY - amountView.frame.midY, isCollectible: item.transaction.collectible != nil)
            layer.transform = walletAmountCenteredTransform(CATransform3DConcat(CATransform3DMakeScale(transform.scale, transform.scale, 1.0), CATransform3DMakeTranslation(transform.translation.x, transform.translation.y, 0.0)), layer: layer)
        }
        amountIconView.alphaValue = iconAlpha
        if let layer = amountIconView.layer {
            let scale = max(0.001, iconScale)
            layer.transform = walletAmountCenteredTransform(CATransform3DMakeScale(scale, scale, 1.0), layer: layer)
        }
        if clockAlpha > 0.0 && pendingClockView == nil {
            let clock = View(frame: NSMakeRect(0, 0, 17, 17))
            clock.userInteractionEnabled = false
            clock.layer?.cornerRadius = 8.5
            let ring = CAShapeLayer()
            ring.path = CGPath(ellipseIn: NSMakeRect(2.9, 2.9, 11.2, 11.2), transform: nil)
            ring.fillColor = nil
            ring.strokeColor = walletPendingTransferTint.cgColor
            ring.lineWidth = 1.3
            clock.layer?.addSublayer(ring)
            for (hand, length) in [(clockMinuteLayer, 5.6 * 0.62), (clockHourLayer, 5.6 * 0.42)] {
                hand.backgroundColor = walletPendingTransferTint.cgColor
                hand.bounds = NSMakeRect(0, 0, length + 1.3, 1.3)
                hand.anchorPoint = NSMakePoint(0.65 / (length + 1.3), 0.5)
                hand.position = NSMakePoint(8.5, 8.5)
                hand.cornerRadius = 0.65
                clock.layer?.addSublayer(hand)
            }
            addSubview(clock)
            pendingClockView = clock
            let status = TextView()
            status.userInteractionEnabled = false
            status.isSelectable = false
            status.update(item.sendingLayout)
            addSubview(status)
            pendingStatusView = status
        }
        pendingStatusView?.setFrameOrigin(dateView.frame.origin)
        pendingStatusView?.alphaValue = clockAlpha
        dateView.alphaValue = 1.0 - clockAlpha
        if let clock = pendingClockView {
            let avatarFrame = avatarView.frame
            clock.backgroundColor = backdorColor
            clock.setFrameOrigin(NSMakePoint(avatarFrame.maxX - 5.5 - clock.frame.width / 2.0, avatarFrame.maxY - 5.5 - clock.frame.height / 2.0))
            clock.alphaValue = clockAlpha
        }
        let hands = walletPendingTransferClockHandAngles(time: time)
        clockMinuteLayer.setAffineTransform(CGAffineTransform(rotationAngle: hands.minute))
        clockHourLayer.setAffineTransform(CGAffineTransform(rotationAngle: hands.hour))
    }

    func resetTransferPresentation() {
        transferPresentation = nil
        amountView.layer?.transform = CATransform3DIdentity
        amountIconView.layer?.transform = CATransform3DIdentity
        amountIconView.alphaValue = 1.0
        pendingClockView?.removeFromSuperview()
        pendingClockView = nil
        pendingStatusView?.removeFromSuperview()
        pendingStatusView = nil
        dateView.alphaValue = 1.0
    }

    override func layout() {
        super.layout()

        guard let item = item as? WalletTransactionRowItem else {
            return
        }

        let leftInset = item.viewType.innerInset.left
        let rightInset = item.viewType.innerInset.right
        let textX = leftInset + 40 + 10

        if item.transaction.collectible != nil {
            avatarView.setFrameOrigin(NSMakePoint(leftInset, 7))
        } else {
            avatarView.centerY(x: leftInset)
        }
        peerAvatarView?.frame = avatarView.frame
        if let pendingBadgeView {
            let badgeFrame = walletTransactionPendingBadgeFrame()
            pendingBadgeView.setFrameOrigin(NSMakePoint(
                avatarView.frame.minX + badgeFrame.minX,
                avatarView.frame.minY + badgeFrame.minY
            ))
        }

        titleView.setFrameOrigin(NSMakePoint(textX, 7))
        if let addressTitleView {
            addressTitleView.setFrameOrigin(NSMakePoint(textX, 7 + floorToScreenPixels(backingScaleFactor, (titleView.frame.height - addressTitleView.frame.height) / 2)))
        }
        subtitleView.setFrameOrigin(NSMakePoint(textX, titleView.frame.maxY + 2))
        dateView.setFrameOrigin(NSMakePoint(textX, subtitleView.frame.maxY + 3))

        let amountIconX = containerView.frame.width - rightInset - amountIconView.frame.width
        let amountIconSpacing: CGFloat = item.transaction.collectible == nil ? 3 : 1
        let amountX = amountIconX - amountIconSpacing - amountView.frame.width
        let amountY: CGFloat
        if item.giftCountLayout != nil {
            let topY = 7 + floorToScreenPixels(backingScaleFactor, (titleView.frame.height - giftCountView.frame.height) / 2)
            let giftCountY = item.leadsWithGrams ? topY + amountView.frame.height + 2 : topY
            giftCountView.setFrameOrigin(NSMakePoint(amountIconX - amountIconSpacing - giftCountView.frame.width, giftCountY))
            giftCountIconView.setFrameOrigin(NSMakePoint(amountIconX, giftCountY + floorToScreenPixels(backingScaleFactor, (giftCountView.frame.height - giftCountIconView.frame.height) / 2)))
            amountY = item.leadsWithGrams ? topY : giftCountView.frame.maxY + 2
        } else {
            amountY = 7 + floorToScreenPixels(backingScaleFactor, (titleView.frame.height - amountView.frame.height) / 2)
        }
        amountView.setFrameOrigin(NSMakePoint(amountX, amountY))
        amountIconView.setFrameOrigin(NSMakePoint(amountIconX, amountY + floorToScreenPixels(backingScaleFactor, (amountView.frame.height - amountIconView.frame.height) / 2) - 2))

        if item.transaction.collectible != nil {
            let collectibleY = item.usesGiftLayout ? 7 + item.giftHeaderHeight + 7 : dateView.frame.maxY + 8
            let collectibleFrame = NSMakeRect(textX, collectibleY, item.collectibleContentWidth, item.collectibleChipHeight)
            collectibleBackgroundView.frame = collectibleFrame
            if item.usesGiftLayout {
                dateView.setFrameOrigin(NSMakePoint(textX, collectibleFrame.maxY + 5))
            }
            collectibleImagePlaceholderView.setFrameOrigin(NSMakePoint(collectibleFrame.minX + 2, collectibleFrame.minY + 2))
            collectibleImageView.frame = collectibleImagePlaceholderView.frame
            collectibleArtworkView.frame = collectibleImagePlaceholderView.frame

            let collectibleTextX = collectibleFrame.minX + 50
            collectibleTitleView.setFrameOrigin(NSMakePoint(collectibleTextX, collectibleFrame.minY + 5 + 1 / backingScaleFactor))
            collectibleSubtitleView.setFrameOrigin(NSMakePoint(collectibleTextX, collectibleFrame.minY + 23))
        }

        if let presentation = transferPresentation, item.transferAnimation != nil {
            applyTransferPresentation(expansion: presentation.expansion, iconAlpha: presentation.iconAlpha, iconScale: presentation.iconScale, clockAlpha: presentation.clockAlpha, time: presentation.time)
        }
    }

    override var additionBorderInset: CGFloat {
        return 40 + 10
    }
}

@available(macOS 10.15, *)
private final class WalletTransactionAddressTitleView: View {
    private let chips: [CALayer] = (0 ..< 3).map { _ in CALayer() }
    private let textViews: [TextView] = (0 ..< 3).map { _ in TextView() }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        userInteractionEnabled = false
        for chip in chips {
            layer?.addSublayer(chip)
        }
        for textView in textViews {
            textView.userInteractionEnabled = false
            textView.isSelectable = false
            addSubview(textView)
        }
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(layouts: [TextViewLayout], scale: CGFloat) {
        setFrameSize(NSMakeSize(walletTransactionAddressTitleContentSize.width * scale, walletTransactionAddressTitleContentSize.height * scale))
        for index in 0 ..< min(layouts.count, chips.count) {
            let chipFrame = walletTransactionAddressTitleChipFrame(index: index, scale: scale)
            chips[index].frame = chipFrame
            chips[index].cornerRadius = 6 * scale
            chips[index].backgroundColor = theme.colors.grayText.withAlphaComponent(0.08).cgColor
            let textView = textViews[index]
            textView.update(layouts[index])
            textView.setFrameOrigin(NSMakePoint(
                chipFrame.minX + floorToScreenPixels(backingScaleFactor, (chipFrame.width - textView.frame.width) / 2),
                chipFrame.minY + floorToScreenPixels(backingScaleFactor, (chipFrame.height - textView.frame.height) / 2)
            ))
        }
    }
}
