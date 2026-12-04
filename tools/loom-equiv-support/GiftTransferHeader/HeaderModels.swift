import AppKit

enum CurrencyAmount { enum Currency { case stars, ton } }
enum System { static let liquidGlass = false }
struct StarsHooks {
    static var shared = Self()
    var restrictGiftResaleToStars = false
}
enum StarGiftOnchainOfferCard {
    static let artworkSize: CGFloat = 116
    static let artworkStickerSize: CGFloat = 100
    static let artworkCornerRadius: CGFloat = 16
}
extension theme.colors { static let listGrayText = NSColor.gray }
enum TextSystem {
    static func shapeAttributedText(_ text: NSAttributedString, maxWidth: CGFloat, alignment: NSTextAlignment) -> CGRect? {
        text.boundingRect(with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin])
    }
}
