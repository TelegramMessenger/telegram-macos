import Foundation
import LoomUI
import QuartzCore
import TelegramCore

enum QrStudioClock {
    private static let epoch = CACurrentMediaTime()
    static var now: Double { CACurrentMediaTime() - self.epoch }
}

extension QrStudioColor {
    var cgColor: CGColor { CGColor.loomSRGB(red: self.r, green: self.g, blue: self.b, alpha: 1.0) }
}

struct QrStudioEmojiItem: Equatable {
    let file: TelegramMediaFile
    let unicode: String?

    var id: Int64 { self.file.fileId.id }
    var isTemplate: Bool { self.file.isCustomTemplateEmoji }

    static func ==(lhs: QrStudioEmojiItem, rhs: QrStudioEmojiItem) -> Bool {
        lhs.id == rhs.id && lhs.unicode == rhs.unicode
    }
}

struct QrStudioGift: Equatable {
    let id: Int64
    let gift: StarGift.UniqueGift
    let reference: StarGiftReference?
    let model: TelegramMediaFile
    let pattern: TelegramMediaFile
    let inner: QrStudioColor
    let outer: QrStudioColor
    let patternColor: QrStudioColor
    let text: QrStudioColor

    static func ==(lhs: QrStudioGift, rhs: QrStudioGift) -> Bool { lhs.id == rhs.id }
}

struct QrStudioTheme: Equatable {
    let id: String
    let wallpaper: TelegramWallpaper
    let colors: [QrStudioColor]

    var ink: QrStudioColor {
        guard let first = self.colors.first, let last = self.colors.last else { return QrStudioColor(rgb: 0x3E88F7).ink }
        return QrStudioColor.ink(center: first, edge: last)
    }

    static func ==(lhs: QrStudioTheme, rhs: QrStudioTheme) -> Bool {
        lhs.id == rhs.id && lhs.colors == rhs.colors
    }
}

enum QrStudioBackdrop: Equatable {
    case color(QrStudioPalette)
    case theme(QrStudioTheme)
    case emoji([QrStudioEmojiItem], palette: QrStudioPalette)
    case gift(QrStudioGift)

    var key: String {
        switch self {
        case let .color(palette): return "color-\(palette.name)"
        case let .emoji(_, palette): return "emoji-\(palette.name)"
        case let .gift(gift): return "gift-\(gift.id)"
        case let .theme(theme): return "theme-\(theme.id)"
        }
    }

    var signature: String {
        if case let .emoji(items, palette) = self {
            return "emoji-\(palette.name)-" + items.map { "\($0.id)" }.joined(separator: ",")
        }
        return self.key
    }

    var baseColor: QrStudioColor {
        switch self {
        case let .color(palette): return palette.colors.count > 4 ? palette.colors[4] : (palette.colors.first ?? QrStudioColor(1, 1, 1))
        case let .emoji(_, palette): return palette.colors.count > 4 ? palette.colors[4] : (palette.colors.first ?? QrStudioColor(0, 0, 0))
        case let .gift(gift): return gift.outer
        case let .theme(theme): return theme.colors.first ?? QrStudioColor(1, 1, 1)
        }
    }

    var isLight: Bool {
        if case .theme = self { return true }
        return false
    }

    var glassBase: QrStudioColor {
        switch self {
        case let .gift(gift): return QrStudioColor.mix(gift.outer, gift.inner, 0.1)
        case let .theme(theme) where !theme.colors.isEmpty:
            let n = CGFloat(theme.colors.count)
            return QrStudioColor(theme.colors.reduce(0) { $0 + $1.r } / n, theme.colors.reduce(0) { $0 + $1.g } / n, theme.colors.reduce(0) { $0 + $1.b } / n)
        default: return self.baseColor
        }
    }

    static func ==(lhs: QrStudioBackdrop, rhs: QrStudioBackdrop) -> Bool { lhs.signature == rhs.signature }
}

struct QrStudioLook: Equatable {
    enum Kind: Int32, CaseIterable {
        case color = 0, emoji = 1, gift = 2
        var name: String { ["color", "emoji", "gift"][Int(self.rawValue)] }
        init(name: String) { self = name == "emoji" ? .emoji : (name == "gift" ? .gift : .color) }
    }


    var kind: Kind = .color
    var palettes: [QrStudioPalette] = []
    var backdrops: [QrStudioPalette] = []
    var colorId: Int32?
    var backdropId: Int32?
    var emoji: [QrStudioEmojiItem] = []
    var gifts: [QrStudioGift] = []
    var giftId: Int64?
    var themes: [QrStudioTheme] = []
    var themeId: String?

    var selectedTheme: QrStudioTheme? { self.themeId.flatMap { id in self.themes.first { $0.id == id } } }
    private var colorBackdrop: QrStudioBackdrop { self.selectedTheme.map(QrStudioBackdrop.theme) ?? .color(self.palette) }

    var palette: QrStudioPalette {
        if let backdropId = self.backdropId, let p = self.backdrops.first(where: { $0.id == .backdrop(backdropId) }) { return p }
        if let colorId = self.colorId, let p = self.palettes.first(where: { $0.id == .color(colorId) }) { return p }
        return self.backdrops.first(where: { $0.id == QrStudioPalette.fallback.id }) ?? .fallback
    }

    var selectedGift: QrStudioGift? { self.giftId.flatMap { id in self.gifts.first { $0.id == id } } }

    var backdrop: QrStudioBackdrop {
        switch self.kind {
        case .color: return self.colorBackdrop
        case .emoji: return self.emoji.isEmpty ? self.colorBackdrop : .emoji(self.emoji, palette: self.palette)
        case .gift: return self.selectedGift.map(QrStudioBackdrop.gift) ?? self.colorBackdrop
        }
    }

    var ink: QrStudioColor {
        switch self.backdrop {
        case let .color(palette), let .emoji(_, palette): return palette.ink
        case let .gift(gift): return QrStudioColor.ink(center: gift.inner, edge: gift.outer)
        case let .theme(theme): return theme.ink
        }
    }
}
