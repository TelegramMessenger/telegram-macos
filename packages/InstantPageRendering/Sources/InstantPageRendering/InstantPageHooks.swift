import Cocoa

public struct InstantPageHooks {
    public let highlightCode: (_ code: String, _ language: String, _ isDark: Bool, _ textColor: NSColor, _ textFont: NSFont, _ italicFont: NSFont, _ mediumFont: NSFont, _ themeKeys: [String: NSColor]) -> CodeSyntax.Highlight?
    public let audioPlayer: () -> AnyObject?

    public init(highlightCode: @escaping (_ code: String, _ language: String, _ isDark: Bool, _ textColor: NSColor, _ textFont: NSFont, _ italicFont: NSFont, _ mediumFont: NSFont, _ themeKeys: [String: NSColor]) -> CodeSyntax.Highlight?,
                audioPlayer: @escaping () -> AnyObject?) {
        self.highlightCode = highlightCode
        self.audioPlayer = audioPlayer
    }

    public static var shared: InstantPageHooks = InstantPageHooks(highlightCode: { _, _, _, _, _, _, _, _ in return nil }, audioPlayer: { return nil })
}

public func installInstantPageHooks(_ hooks: InstantPageHooks) {
    InstantPageHooks.shared = hooks
}
