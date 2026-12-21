import Cocoa
import LoomAppKit; import Colors; import Strings
import TelegramTheme

enum WebAppColorHex {
    static func rgb(_ value: UInt32) -> String {
        String(format: "#%06x", value & 0xffffff)
    }

    static func parse(_ text: String) -> String? {
        let chars = Array(text.utf8)
        guard let rgba = HexColorLiteral.rgba(text), !chars[1..<7].contains(UInt8(ascii: "#")) else { return nil }
        let alpha = chars.count == 9 && chars[8] == UInt8(ascii: "#") ? 0 : rgba & 0xff
        return alpha < 255 ? rgb(rgba >> 8) + String(format: "%02x", alpha) : rgb(rgba >> 8)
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
