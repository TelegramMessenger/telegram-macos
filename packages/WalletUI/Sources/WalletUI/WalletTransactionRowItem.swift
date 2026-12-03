import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI
import Localization
import Cocoa
import CoreText
import LoomUI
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
        return L.time.preciseMediumDateM1(day, time)
    case 2:
        return L.time.preciseMediumDateM2(day, time)
    case 3:
        return L.time.preciseMediumDateM3(day, time)
    case 4:
        return L.time.preciseMediumDateM4(day, time)
    case 5:
        return L.time.preciseMediumDateM5(day, time)
    case 6:
        return L.time.preciseMediumDateM6(day, time)
    case 7:
        return L.time.preciseMediumDateM7(day, time)
    case 8:
        return L.time.preciseMediumDateM8(day, time)
    case 9:
        return L.time.preciseMediumDateM9(day, time)
    case 10:
        return L.time.preciseMediumDateM10(day, time)
    case 11:
        return L.time.preciseMediumDateM11(day, time)
    case 12:
        return L.time.preciseMediumDateM12(day, time)
    default:
        return time
    }
}

@available(macOS 10.15, *)
func walletOnchainGiftActionTitle(_ action: WalletOnchainGiftAction, direction: WalletContext.Transaction.Direction) -> String {
    switch action {
    case .buy: return action.isSoldLot(direction: direction) ? L.wallet.transactionRowItemSold : L.wallet.transactionRowItemPurchased
    case .list: return L.wallet.transactionRowItemPutOnSale
    case let .changePrice(oldPrice, newPrice):
        let newValue = formatTonAmountText(newPrice, maxDecimalPositions: nil)
        if let oldPrice {
            let oldValue = formatTonAmountText(oldPrice, maxDecimalPositions: nil)
            return L.wallet.transactionRowItemRepriced(oldValue, newValue)
        }
        return L.wallet.transactionRowItemPutOnSaleFor(newValue)
    case .delist: return L.wallet.transactionRowItemRemovedFromSale
    case .offerCreate: return L.wallet.transactionRowItemOfferSent
    case .offerAccept: return L.wallet.transactionRowItemOfferAccepted
    case .offerCancel: return L.wallet.transactionRowItemOfferCancelled
    case .offerDecline: return L.wallet.transactionRowItemOfferDeclined
    case .offerExpire: return L.wallet.transactionRowItemOfferExpired
    }
}

struct WalletOnchainGiftOfferDetails: Equatable {
    let address: String
    let counterpartyTitle: String
    let counterpartyAddress: String?
    private(set) var price: Int64? = nil
    private(set) var fundedAmount: Int64? = nil
    private(set) var serviceFee: Int64? = nil
    private(set) var refundAmount: Int64? = nil
    private(set) var fine: Int64? = nil
    private(set) var expiresAt: Int32? = nil

    @available(macOS 10.15, *)
    init?(_ action: WalletOnchainGiftAction, giftOwner: StarGift.UniqueGift.Owner?, walletAddress: String?) {
        guard let offer = action.offer else {
            return nil
        }
        self.address = offer.offerAddress
        switch action {
        case let .offerCreate(_, price, amount, serviceFee, expiresAt):
            self.counterpartyTitle = L.wallet.transactionControllerRecipient
            self.price = price
            self.fundedAmount = amount
            self.serviceFee = serviceFee
            self.expiresAt = expiresAt
        case let .offerAccept(_, isBuyer, price, serviceFee):
            self.counterpartyTitle = isBuyer ? L.wallet.transactionControllerSeller : L.wallet.transactionControllerBuyer
            self.price = price
            self.serviceFee = serviceFee
        case let .offerCancel(_, price, refundAmount, fine):
            self.counterpartyTitle = L.wallet.transactionControllerRecipient
            self.price = price
            self.refundAmount = refundAmount
            self.fine = fine
        case let .offerDecline(_, price, refundAmount), let .offerExpire(_, price, refundAmount):
            self.counterpartyTitle = L.wallet.transactionControllerSeller
            self.price = price
            self.refundAmount = refundAmount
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
}

@available(macOS 10.15, *)
func walletTransactionCollectibleKindText(_ kind: WalletContext.Transaction.CollectibleTransfer.Kind) -> String {
    switch kind {
    case .gift:
        return L.wallet.transactionRowItemCollectibleGift
    case .username:
        return L.wallet.transactionRowItemUsername
    case .anonymousNumber:
        return L.wallet.transactionRowItemAnonymousNumber
    case .other:
        return L.wallet.transactionRowItemCollectible
    }
}

func walletTransactionPendingMaskImage() -> CGImage? {
    let side: CGFloat = 40
    let badge: CGFloat = 14
    let center = NSMakePoint(side / 2.0 + cos(CGFloat.pi / 4.0) * side / 2.0 + 1.0, side / 2.0 - sin(CGFloat.pi / 4.0) * side / 2.0 - 1.0)
    var cutout = NSMakeRect(center.x - badge / 2.0, center.y - badge / 2.0, badge, badge).insetBy(dx: -2.0, dy: -2.0)
    cutout.origin.y = side - cutout.maxY
    return generateImage(NSMakeSize(side, side), contextGenerator: { size, ctx in
        ctx.clear(NSMakeRect(0, 0, size.width, size.height))
        ctx.addRect(NSMakeRect(0, 0, size.width, size.height))
        ctx.addEllipse(in: cutout)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fillPath(using: .evenOdd)
    })
}

@available(macOS 10.15, *)
func walletTransactionKeyChangeImage() -> CGImage? {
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

func walletTransactionOnrampImage(providerName: String) -> CGImage? {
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

func walletTransactionPendingGramIcon() -> CGImage? {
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

func formatWalletTokenAmountText(_ value: Int64, decimalDigits: Int, showPlus: Bool, maxDecimalPositions: Int) -> String {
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
        return (L.wallet.transactionRowItemUnknownAddress, nil)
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
