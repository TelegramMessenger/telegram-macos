import AppKit

public typealias TelegramMediaFile = Int

public enum StarGift {
    public struct UniqueGift {
        public enum Attribute: Equatable {
            public enum Rarity: Equatable {
                case permille(Int32), rare, epic, legendary, uncommon
            }

            case model(String, TelegramMediaFile, Rarity, Bool)
            case backdrop(String, Int32, Int32, Int32, Int32, Int32, Rarity)
            case pattern(String, TelegramMediaFile, Rarity)
            case originalInfo
        }

        let attributes: [Attribute]
    }

    case generic
    case unique(UniqueGift)

    var title: String { "Model builder" }
}

struct UniqueGiftColors {
    let center: UInt32

    init(center: Int32, edge: Int32, pattern: Int32) {
        self.center = UInt32(bitPattern: center)
    }
}

struct UniqueGiftBackgroundContent {
    let colors: UniqueGiftColors
    let pattern: Int?
}

extension NSColor {
    convenience init(_ rgb: UInt32) {
        self.init(deviceRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

final class GiftBuilderInput {
    typealias Attribute = StarGift.UniqueGift.Attribute
    enum Section: Int { case models, backdrops, symbols }
    var gift = StarGift.generic
    var defaultMode = Section.models
    var onlyCraftedModels = false
    var initialModeOverride: String?
    var selectedModelOverride: Attribute?
    var selectedBackdropOverride: Attribute?
    var selectedSymbolOverride: Attribute?
    var preloadedAttributes: [Attribute]?
    var isLoadingOverride = false
    var models: [Attribute] = []
    var backdrops: [Attribute] = []
    var symbols: [Attribute] = []
}
