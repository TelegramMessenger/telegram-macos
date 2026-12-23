import AppKit
import PlatformServices

public enum PlatformTextAttributes {
    public static var link: NSAttributedString.Key { .link }
    public static func foreground(in text: NSAttributedString, at index: Int) -> PlatformColor? {
        guard index >= 0, index < text.length else { return nil }
        return (text.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor).map(PlatformColor.init)
    }
}

public protocol PlatformColorProviding { var cgColor: CGColor { get } }
extension NSColor: PlatformColorProviding {}
extension PlatformColor: PlatformColorProviding {
    public init(_ color: NSColor) { self.init((color.usingColorSpace(.sRGB) ?? color).cgColor) }
    public var nsColor: NSColor { NSColor(cgColor: cgColor) ?? .clear }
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
        }
    }
}
