import Cocoa
import AppKit

public func systemFont(_ size: CGFloat) -> NSFont {
    return presentation.fonts.normal(size)
}

public extension NSFont {

    static func themed(_ size: FontSize, weight: NSFont.Weight, italic: Bool = false) -> NSFont {
        return presentation.fonts.text(size, weight: weight, italic: italic)
    }

    static func normal(_ size: FontSize) -> NSFont {
        return presentation.fonts.font(.normal, size)
    }

    static func normalMonospaced(_ size: FontSize) -> NSFont {
        return presentation.fonts.font(.normalMonospaced, size)
    }

    static func light(_ size: FontSize) -> NSFont {
        return presentation.fonts.font(.light, size)
    }

    static func ultraLight(_ size: FontSize) -> NSFont {
        return presentation.fonts.font(.ultraLight, size)
    }

    static func italic(_ size: FontSize) -> NSFont {
        return presentation.fonts.font(.italic, size)
    }

    static func boldItalic(_ size: FontSize) -> NSFont {
        return presentation.fonts.font(.boldItalic, size)
    }

    static func italicMonospace(_ size: FontSize) -> NSFont {
        return presentation.fonts.font(.italicMonospace, size)
    }

    static func semiboldItalicMonospace(_ size: FontSize) -> NSFont {
        return presentation.fonts.font(.semiboldItalicMonospace, size)
    }

    static func semiboldMonospace(_ size: FontSize) -> NSFont {
        return presentation.fonts.font(.semiboldMonospace, size)
    }

    static func avatar(_ size: FontSize) -> NSFont {
        return presentation.fonts.font(.avatar, size)
    }

    static func roundTimer(_ size: FontSize) -> NSFont {
        return presentation.fonts.font(.roundTimer, size)
    }

    static func digits(_ size: FontSize, weight: NSFont.Weight = .regular) -> NSFont {
        return presentation.fonts.digits(size, weight: weight)
    }

    static func serif(_ size: FontSize, weight: NSFont.Weight = .regular, italic: Bool = false) -> NSFont {
        if #available(OSX 10.15, *) {
            var descriptor = NSFont.systemFont(ofSize: size).fontDescriptor
            if italic {
                descriptor = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.italic))
            }
            guard let serifDescriptor = descriptor.withDesign(.serif) else {
                return .systemFont(ofSize: size, weight: weight)
            }
            descriptor = serifDescriptor
            if weight != .regular {
                descriptor = descriptor.addingAttributes([.traits: [NSFontDescriptor.TraitKey.weight: weight]])
            }
            return NSFont(descriptor: descriptor, size: size) ?? .systemFont(ofSize: size, weight: weight)
        } else {
            return .systemFont(ofSize: size, weight: weight)
        }
    }

    static func medium(_ size: FontSize) -> NSFont {
        return presentation.fonts.font(.medium, size)
    }

    static func semibold(_ size: FontSize) -> NSFont {
        return presentation.fonts.font(.semibold, size)
    }

    static func bold(_ size: FontSize) -> NSFont {
        return presentation.fonts.font(.bold, size)
    }

    static func digitalRound(_ size: FontSize) -> NSFont {
        return presentation.fonts.font(.digitalRound, size)
    }

    static func code(_ size: FontSize) -> NSFont {
        return presentation.fonts.font(.code, size)
    }

    static func menlo(_ size: FontSize) -> NSFont {
        return presentation.fonts.font(.menlo, size)
    }

    static func blockchain(_ size: FontSize) -> NSFont {
        return presentation.fonts.font(.blockchain, size)
    }
}

public typealias FontSize = CGFloat

public extension FontSize {
    static let small: CGFloat = 11.0
    static let short: CGFloat = 12.0
    static let text: CGFloat = 13.0
    static let title: CGFloat = 14.0
    static let header: CGFloat = 15.0
    static let huge: CGFloat = 18.0
}

public struct TGFont {

    public static var textSize: CGFloat {
        return 13
    }

    public static var headerSize: CGFloat {
        return 15
    }

    public static var titleSize: CGFloat {
        return 14
    }
}
