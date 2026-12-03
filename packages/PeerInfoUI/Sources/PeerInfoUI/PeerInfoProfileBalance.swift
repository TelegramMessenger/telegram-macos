import Cocoa
import TGUIKit
import TelegramTheme
import CurrencyFormat
import Localization
import LoomUI

private func peerInfoBalanceIcon(_ color: NSColor, colorfull: Bool) -> CGImage? {
    let fill = colorfull ? color.withAlphaComponent(color.alphaComponent * 0.45) : color
    guard let icon = NSImage(named: "Wallet_TransactionGram")?.precomposed(fill), let sparkle = NSImage(named: "Wallet_TransactionGramHighlight")?.precomposed(color) else {
        return nil
    }
    return generateImage(NSMakeSize(14, 14), contextGenerator: { size, ctx in
        ctx.clear(size.bounds)
        ctx.draw(icon, in: size.bounds)
        ctx.setBlendMode(.destinationOut)
        ctx.draw(sparkle, in: size.bounds)
        if colorfull {
            ctx.setBlendMode(.normal)
            ctx.draw(sparkle, in: size.bounds)
        }
    })
}

final class PeerInfoProfileBalance {
    static let height: CGFloat = 20
    static let spacing: CGFloat = 7
    private static let inset: CGFloat = 8
    private static let iconSize = NSMakeSize(14, 14)

    private var titleLayout: LoomHostTextLayout?
    private var amountLayout: LoomHostTextLayout?
    private var iconImage: CGImage?
    private var chevronImage: CGImage?
    private var label = ""
    private var loomGlass: PeerInfoLoomPillGlass?
    private var loomFill: NSColor = .clear
    func update(balance: Int64, textColor: NSColor, iconColor: NSColor, backgroundColor: NSColor, colorfull: Bool, useGlass: Bool, overPhoto: Bool = false) {
        loomGlass = useGlass ? PeerInfoLoomPillGlass(radius: PeerInfoProfileBalance.height / 2, tint: overPhoto ? NSColor.black.withAlphaComponent(0.1) : (colorfull ? backgroundColor : nil), appearance: colorfull || overPhoto ? .forceDark : theme.appearance.glassAppearance) : nil
        loomFill = backgroundColor

        let title = NSAttributedString.initialize(string: L.peerInfo.balanceViewTitle, color: textColor, font: .normal(.short))
        titleLayout = PeerInfoLoomPillText.measure(title)

        var amountText = formatTonAmountText(balance, maxDecimalPositions: 2)
        if let separator = amountText.range(of: walletDecimalSeparator) {
            amountText += String(repeating: "0", count: max(0, 2 - amountText[separator.upperBound...].count))
        } else {
            amountText += walletDecimalSeparator + "00"
        }
        let amount = NSMutableAttributedString()
        if let separator = amountText.range(of: walletDecimalSeparator) {
            amount.append(string: String(amountText[..<separator.lowerBound]), color: textColor, font: .semibold(.short))
            amount.append(string: String(amountText[separator.lowerBound...]), color: textColor, font: .semibold(9))
        } else {
            amount.append(string: amountText, color: textColor, font: .semibold(.short))
        }
        amountLayout = PeerInfoLoomPillText.measure(amount)

        iconImage = peerInfoBalanceIcon(iconColor, colorfull: colorfull)
        chevronImage = TelegramThemeHooks.shared.image(.iconPeerMusicChevron).precomposed(textColor)
        label = L.peerInfo.balanceViewAccessibility(amountText)
    }

    func record() -> PeerInfoLoomPillRecord {
        let titleSize = titleLayout?.size ?? .zero
        let amountSize = amountLayout?.size ?? .zero
        let iconSize = Self.iconSize
        let chevronSize = chevronImage?.backingSize ?? .zero

        func centeredRect(x: CGFloat, size: NSSize) -> NSRect {
            NSRect(x: x, y: ((Self.height - size.height) / 2).rounded(), width: size.width, height: size.height)
        }

        let titleFrame = centeredRect(x: PeerInfoProfileBalance.inset, size: titleSize)
        let iconFrame = centeredRect(x: titleFrame.maxX + 2, size: iconSize)
        let amountFrame = centeredRect(x: iconFrame.maxX + 1, size: amountSize)
        let chevronFrame = centeredRect(x: amountFrame.maxX + 2, size: chevronSize)

        let record = PeerInfoPillLoomLibrary.record(
            size: size,
            texts: [PeerInfoLoomPillText(layout: titleLayout, frame: titleFrame), PeerInfoLoomPillText(layout: amountLayout, frame: amountFrame)],
            images: [PeerInfoLoomPillImage(name: "balanceIcon", image: iconImage, frame: iconFrame), PeerInfoLoomPillImage(name: "balanceChevron", image: chevronImage, frame: chevronFrame)],
            glass: loomGlass, fill: loomFill, label: label, outset: 0)
        return record
    }

    var size: NSSize {
        let titleWidth = titleLayout?.size.width ?? 0
        let amountWidth = amountLayout?.size.width ?? 0
        let chevronWidth = chevronImage?.backingSize.width ?? 0
        let width = titleWidth + 2 + Self.iconSize.width + 1 + amountWidth + 2 + chevronWidth
        return NSMakeSize(width + PeerInfoProfileBalance.inset * 2, PeerInfoProfileBalance.height)
    }

}
