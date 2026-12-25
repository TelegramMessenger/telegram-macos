import AppKit
import PlatformServices

public extension PlatformColor {
    init(_ color: NSColor) { self.init((color.usingColorSpace(.sRGB) ?? color).cgColor) }
    var nsColor: NSColor { NSColor(cgColor: cgColor) ?? .clear }
    var deviceRGB: PlatformColor? {
        nsColor.usingColorSpace(.deviceRGB).map { PlatformColor(space: .deviceRGB, components: [$0.redComponent, $0.greenComponent, $0.blueComponent, $0.alphaComponent]) }
    }
}

public extension PlatformAppearance {
    var nsAppearance: NSAppearance {
        guard self == .dark else { return NSAppearance(named: .aqua)! }
        if #available(macOS 10.14, *) { return NSAppearance(named: .darkAqua)! }
        return NSAppearance(named: .vibrantDark)!
    }
}

extension PlatformSystemColor {
    func resolved(for appearance: PlatformAppearance?) -> PlatformColor {
        let current = NSAppearance.current
        if let appearance { NSAppearance.current = appearance.nsAppearance }
        defer { NSAppearance.current = current }
        return PlatformColor(native)
    }

    private var native: NSColor {
        switch self {
        case .red: return .systemRed
        case .orange: return .systemOrange
        case .yellow: return .systemYellow
        case .green: return .systemGreen
        case .teal: return .systemTeal
        case .blue: return .systemBlue
        case .gray: return .systemGray
        case .label: return .labelColor
        case .secondaryLabel: return .secondaryLabelColor
        case .placeholder: return .placeholderTextColor
        case .link: return .linkColor
        case .textBackground: return .textBackgroundColor
        case .selection: return .selectedTextBackgroundColor
        case .inactiveSelection:
            guard #available(macOS 10.14, *) else { return .secondarySelectedControlColor }
            return .unemphasizedSelectedTextBackgroundColor
        }
    }
}
