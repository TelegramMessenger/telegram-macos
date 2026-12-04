import AppKit

protocol AccountContextProtocol { var peerId: Int { get } }
struct TransferAccount: AccountContextProtocol { let peerId = 1 }
struct EnginePeer {
    let id: Int
    let displayTitle: String
    func _asPeer() -> Self { self }
}
enum LoomPeerAvatars {
    static func name(_ id: Int) -> String { "peer:\(id)" }
}
struct UniqueGiftBackgroundContent {
    init?(gift: StarGift.UniqueGift) {
        if gift.file == nil { return nil }
    }
}
struct UniqueGiftLoomImages {
    func backdrop(_ value: UniqueGiftBackgroundContent, giftCenterY: CGFloat, cornerRadius: CGFloat) -> String { "backdrop" }
}
enum StarGift {
    struct UniqueGift {
        enum Attribute {
            struct Rarity {
                let badgeText: String
                var badgeColor: NSColor? { nil }
            }
            case model(String, Int, Rarity, Int)
            case pattern(String, Int, Rarity)
            case backdrop(String, Int, Int, Int, Int, Int, Rarity)
            case other
        }
        let title: String
        let number: Int
        var file: Int?
        var attributes: [Attribute] = []
        var valueAmount: Int?
        var valueCurrency: String?
    }
}
enum StarGiftLoomFormat {
    static func hex(_ color: NSColor) -> String { "#aabbcc" }
}
enum theme {
    enum colors { static let text = NSColor.black }
}
extension NSAttributedString {
    enum Size: CGFloat { case text = 13, small = 11 }
    struct Font {
        let value: NSFont
        static func normal(_ size: Size) -> Self { .init(value: NSFont.systemFont(ofSize: size.rawValue)) }
    }
    static func initialize(string: String, color: NSColor = .black, font: Font) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: font.value, .foregroundColor: color])
    }
}
func formatCurrencyAmount(_ amount: Int, currency: String) -> String { "\(amount) \(currency)" }
