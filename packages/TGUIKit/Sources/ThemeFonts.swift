import AppKit
import CoreText
import ColorPalette

public final class ThemeFonts {
    public enum Style: Int {
        case normal
        case medium
        case semibold
        case bold
        case light
        case ultraLight
        case italic
        case boldItalic
        case normalMonospaced
        case italicMonospace
        case semiboldItalicMonospace
        case semiboldMonospace
        case avatar
        case roundTimer
        case digitalRound
        case code
        case menlo
        case blockchain
    }

    private struct Key: Hashable {
        let style: Style
        let size: CGFloat
    }

    private struct WeightKey: Hashable {
        let size: CGFloat
        let weight: CGFloat
        let italic: Bool
        let digits: Bool
    }

    public let family: ThemeFontFamily
    private static let cacheLimit = 256
    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private var cache: [Key: NSFont] = [:]
    private var weighted: [WeightKey: NSFont] = [:]

    public init(family: ThemeFontFamily = .system) {
        self.family = family
        self.lock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        self.lock.initialize(to: os_unfair_lock())
    }

    deinit {
        lock.deinitialize(count: 1)
        lock.deallocate()
    }

    public func font(_ style: Style, _ size: CGFloat) -> NSFont {
        let key = Key(style: style, size: size)
        os_unfair_lock_lock(lock)
        if let font = cache[key] {
            os_unfair_lock_unlock(lock)
            return font
        }
        os_unfair_lock_unlock(lock)
        let font = make(style, size)
        os_unfair_lock_lock(lock)
        let stored = cache[key] ?? font
        if cache[key] == nil, cache.count >= ThemeFonts.cacheLimit {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = stored
        os_unfair_lock_unlock(lock)
        return stored
    }

    public func text(_ size: CGFloat, weight: NSFont.Weight, italic: Bool = false) -> NSFont {
        return weightedFont(size, weight: weight, italic: italic, digits: false)
    }

    public func digits(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        return weightedFont(size, weight: weight, italic: false, digits: true)
    }

    private func weightedFont(_ size: CGFloat, weight: NSFont.Weight, italic: Bool, digits: Bool) -> NSFont {
        let key = WeightKey(size: size, weight: weight.rawValue, italic: italic, digits: digits)
        os_unfair_lock_lock(lock)
        if let font = weighted[key] {
            os_unfair_lock_unlock(lock)
            return font
        }
        os_unfair_lock_unlock(lock)
        let font = digits ? makeDigits(size, weight: weight) : makeText(size, weight: weight, italic: italic)
        os_unfair_lock_lock(lock)
        let stored = weighted[key] ?? font
        if weighted[key] == nil, weighted.count >= ThemeFonts.cacheLimit {
            weighted.removeAll(keepingCapacity: true)
        }
        weighted[key] = stored
        os_unfair_lock_unlock(lock)
        return stored
    }

    var cachedCount: Int {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        return cache.count + weighted.count
    }

    public func normal(_ size: CGFloat) -> NSFont { font(.normal, size) }
    public func medium(_ size: CGFloat) -> NSFont { font(.medium, size) }
    public func semibold(_ size: CGFloat) -> NSFont { font(.semibold, size) }
    public func bold(_ size: CGFloat) -> NSFont { font(.bold, size) }
    public func light(_ size: CGFloat) -> NSFont { font(.light, size) }
    public func italic(_ size: CGFloat) -> NSFont { font(.italic, size) }

    private func make(_ style: Style, _ size: CGFloat) -> NSFont {
        switch style {
        case .normal:
            return makeText(size, weight: .regular, italic: false)
        case .medium:
            return makeText(size, weight: .medium, italic: false)
        case .semibold, .bold:
            return makeText(size, weight: .semibold, italic: false)
        case .light:
            return makeText(size, weight: .light, italic: false)
        case .ultraLight:
            return makeText(size, weight: .ultraLight, italic: false)
        case .italic:
            return makeText(size, weight: .regular, italic: true)
        case .boldItalic:
            return makeText(size, weight: .medium, italic: true)
        case .normalMonospaced:
            if #available(macOS 10.15, *), let descriptor = NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.monospaced), let font = NSFont(descriptor: descriptor, size: size) {
                return font
            }
            return makeText(size, weight: .regular, italic: false)
        case .italicMonospace:
            if #available(macOS 10.15, *) {
                let base = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
                return ThemeFonts.italic(base) ?? base
            }
            return NSFont(name: "Menlo-Italic", size: size) ?? makeText(size, weight: .regular, italic: true)
        case .semiboldItalicMonospace:
            if #available(macOS 10.15, *) {
                let base = NSFont.monospacedSystemFont(ofSize: size, weight: .semibold)
                return ThemeFonts.italic(base) ?? base
            }
            return NSFont(name: "Menlo-BoldItalic", size: size) ?? makeText(size, weight: .semibold, italic: true)
        case .semiboldMonospace:
            if #available(macOS 10.15, *) {
                return .monospacedSystemFont(ofSize: size, weight: .semibold)
            }
            return NSFont(name: "Menlo-Bold", size: size) ?? makeText(size, weight: .semibold, italic: false)
        case .avatar:
            if #available(macOS 10.15, *), let descriptor = NSFont.boldSystemFont(ofSize: size).fontDescriptor.withDesign(.rounded), let font = NSFont(descriptor: descriptor, size: size) {
                return font
            }
            return NSFont(name: ".SFCompactRounded-Semibold", size: size) ?? .systemFont(ofSize: size, weight: .heavy)
        case .roundTimer:
            if #available(macOS 10.15, *), let descriptor = NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.rounded), let font = NSFont(descriptor: descriptor, size: size) {
                return font
            }
            return NSFont(name: ".SFCompactRounded-Semibold", size: size) ?? .systemFont(ofSize: size, weight: .medium)
        case .digitalRound:
            if #available(macOS 10.15, *) {
                if let descriptor = NSFont.monospacedSystemFont(ofSize: size, weight: .bold).fontDescriptor.withDesign(.rounded), let font = NSFont(descriptor: descriptor, size: size) {
                    return font
                }
                return .systemFont(ofSize: size, weight: .heavy)
            }
            return make(.code, size)
        case .code:
            if #available(macOS 10.15, *) {
                return .monospacedSystemFont(ofSize: size, weight: .medium)
            }
            return NSFont(name: "Menlo-Regular", size: size) ?? .systemFont(ofSize: size)
        case .menlo:
            return NSFont(name: "Menlo-Regular", size: size) ?? .systemFont(ofSize: size)
        case .blockchain:
            return NSFont(name: "PT Mono", size: size) ?? .systemFont(ofSize: size)
        }
    }

    private func makeText(_ size: CGFloat, weight: NSFont.Weight, italic: Bool) -> NSFont {
        let base: NSFont
        switch family {
        case .system:
            base = .systemFont(ofSize: size, weight: weight)
        case .rounded:
            base = ThemeFonts.system(size, weight: weight, design: "rounded")
        case .serif:
            base = ThemeFonts.system(size, weight: weight, design: "serif")
        case .monospaced:
            if #available(macOS 10.15, *) {
                base = .monospacedSystemFont(ofSize: size, weight: weight)
            } else {
                base = NSFont(name: "Menlo-Regular", size: size) ?? .systemFont(ofSize: size, weight: weight)
            }
        case .helveticaNeue, .avenirNext:
            if let font = ThemeFonts.named(family, size, weight: weight, italic: italic) {
                return font
            }
            base = .systemFont(ofSize: size, weight: weight)
        }
        guard italic else {
            return base
        }
        if let font = ThemeFonts.italic(base) {
            return font
        }
        let system = NSFont.systemFont(ofSize: size, weight: weight)
        return ThemeFonts.italic(system) ?? system
    }

    private func makeDigits(_ size: CGFloat, weight: NSFont.Weight) -> NSFont {
        if family == .system {
            return .monospacedDigitSystemFont(ofSize: size, weight: weight)
        }
        let base = makeText(size, weight: weight, italic: false)
        let feature: [NSFontDescriptor.FeatureKey: Int] = [.typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector]
        let descriptor = base.fontDescriptor.addingAttributes([.featureSettings: [feature]])
        return NSFont(descriptor: descriptor, size: size) ?? base
    }

    private static func italic(_ font: NSFont) -> NSFont? {
        let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.italic))
        guard let result = NSFont(descriptor: descriptor, size: font.pointSize), result.fontDescriptor.symbolicTraits.contains(.italic) else {
            return nil
        }
        return result
    }

    private static func system(_ size: CGFloat, weight: NSFont.Weight, design: String) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        if #available(macOS 10.15, *) {
            let systemDesign: NSFontDescriptor.SystemDesign = design == "rounded" ? .rounded : .serif
            if let descriptor = base.fontDescriptor.withDesign(systemDesign), let font = NSFont(descriptor: descriptor, size: size) {
                return font
            }
        }
        return base
    }

    private static func named(_ family: ThemeFontFamily, _ size: CGFloat, weight: NSFont.Weight, italic: Bool) -> NSFont? {
        let face: String
        switch family {
        case .helveticaNeue:
            switch weight {
            case .ultraLight:
                face = italic ? "HelveticaNeue-UltraLightItalic" : "HelveticaNeue-UltraLight"
            case .thin:
                face = italic ? "HelveticaNeue-ThinItalic" : "HelveticaNeue-Thin"
            case .light:
                face = italic ? "HelveticaNeue-LightItalic" : "HelveticaNeue-Light"
            case .medium:
                face = italic ? "HelveticaNeue-MediumItalic" : "HelveticaNeue-Medium"
            case .semibold, .bold, .heavy, .black:
                face = italic ? "HelveticaNeue-BoldItalic" : "HelveticaNeue-Bold"
            default:
                face = italic ? "HelveticaNeue-Italic" : "HelveticaNeue"
            }
        case .avenirNext:
            switch weight {
            case .ultraLight, .thin, .light:
                face = italic ? "AvenirNext-UltraLightItalic" : "AvenirNext-UltraLight"
            case .medium:
                face = italic ? "AvenirNext-MediumItalic" : "AvenirNext-Medium"
            case .semibold:
                face = italic ? "AvenirNext-DemiBoldItalic" : "AvenirNext-DemiBold"
            case .bold:
                face = italic ? "AvenirNext-BoldItalic" : "AvenirNext-Bold"
            case .heavy, .black:
                face = italic ? "AvenirNext-HeavyItalic" : "AvenirNext-Heavy"
            default:
                face = italic ? "AvenirNext-Italic" : "AvenirNext-Regular"
            }
        default:
            return nil
        }
        return NSFont(name: face, size: size)
    }
}
