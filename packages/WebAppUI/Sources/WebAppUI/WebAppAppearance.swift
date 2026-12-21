import Cocoa
import LoomAppKit; import Colors
import TelegramTheme

enum WebAppColorHex {
    static func rgb(_ value: UInt32) -> String {
        String(format: "#%06x", value & 0xffffff)
    }

    static func parse(_ text: String) -> String? {
        let scalars = Array(text.lowercased().unicodeScalars)
        guard (7...9).contains(scalars.count), scalars.allSatisfy({ "#0123456789abcdef".unicodeScalars.contains($0) }) else { return nil }
        let start = scalars.first == "#" ? 1 : 0
        guard let rgb = UInt32(String(String.UnicodeScalarView(scalars[start..<7])), radix: 16) else { return nil }
        guard scalars.count == 9 else { return Self.rgb(rgb) }
        let alpha = UInt32(String(String.UnicodeScalarView(scalars[7..<9])), radix: 16) ?? 0
        return alpha < 255 ? Self.rgb(rgb) + String(format: "%02x", alpha) : Self.rgb(rgb)
    }
}

final class OneShot<T> {
    private var completion: ((T) -> Void)?
    private let fallback: (() -> T)?

    init(_ completion: @escaping (T) -> Void, onDeinit: (() -> T)? = nil) {
        self.completion = completion
        self.fallback = onDeinit
    }

    func finish(_ value: T) {
        guard let callback = completion else { return }
        completion = nil
        callback(value)
    }

    deinit {
        if let fallback { finish(fallback()) }
    }
}

public func generateWebAppThemeParams(_ presentationTheme: PresentationTheme) -> [String: Any] {
    let colors = presentationTheme.colors
    let rgb: (NSColor) -> Int32 = { Int32(bitPattern: $0.rgb) }
    return [
        "bg_color": rgb(colors.background),
        "text_color": rgb(colors.text),
        "hint_color": rgb(colors.grayText),
        "link_color": rgb(colors.link),
        "button_color": rgb(colors.accent),
        "button_text_color": rgb(colors.underSelectedColor),
        "secondary_bg_color": rgb(colors.listBackground),
        "header_bg_color": rgb(colors.listBackground),
        "accent_text_color": rgb(colors.accent),
        "section_bg_color": rgb(colors.background),
        "section_header_text_color": rgb(colors.listGrayText),
        "subtitle_text_color": rgb(colors.grayText),
        "destructive_text_color": rgb(colors.redUI),
        "bottom_bar_bg_color": rgb(colors.grayForeground),
        "section_separator_color": rgb(colors.border)
    ]
}
