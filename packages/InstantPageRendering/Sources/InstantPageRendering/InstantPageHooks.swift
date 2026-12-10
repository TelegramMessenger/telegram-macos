import AudioPlayerCore
import Cocoa

public struct InstantPageHooks {
    public let highlightCode: (_ code: String, _ language: String, _ isDark: Bool, _ textColor: NSColor, _ textFont: NSFont, _ italicFont: NSFont, _ mediumFont: NSFont, _ themeKeys: [String: NSColor]) -> NSAttributedString?
    public let audioPlayer: () -> APController?

    public init(highlightCode: @escaping (_ code: String, _ language: String, _ isDark: Bool, _ textColor: NSColor, _ textFont: NSFont, _ italicFont: NSFont, _ mediumFont: NSFont, _ themeKeys: [String: NSColor]) -> NSAttributedString?,
                audioPlayer: @escaping () -> APController?) {
        self.highlightCode = highlightCode
        self.audioPlayer = audioPlayer
    }

    public static var shared: InstantPageHooks = InstantPageHooks(highlightCode: { _, _, _, _, _, _, _, _ in return nil }, audioPlayer: { return nil })
}

public func installInstantPageHooks(_ hooks: InstantPageHooks) {
    InstantPageHooks.shared = hooks
}

public func applyHighlightedCode(_ code: NSAttributedString, to: NSMutableAttributedString, offset: Int) {
    guard offset >= 0, offset <= to.length, code.length <= to.length - offset,
          (to.string as NSString).substring(with: NSRange(location: offset, length: code.length)) == code.string else {
        return
    }
    code.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: code.length)) { value, range, _ in
        if let color = value as? NSColor {
            to.addAttribute(.foregroundColor, value: color, range: NSRange(location: offset + range.location, length: range.length))
        }
    }
}
