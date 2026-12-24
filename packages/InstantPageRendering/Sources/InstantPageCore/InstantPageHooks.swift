import LoomCore; import Foundation; import Colors

public struct InstantPageHooks {
    public let highlightCode: (_ code: String, _ language: String, _ isDark: Bool, _ textColor: PlatformColor, _ textFont: LoomFont, _ italicFont: LoomFont, _ mediumFont: LoomFont, _ themeKeys: [String: PlatformColor]) -> CodeSyntax.Highlight?
    public let audioPlayer: () -> AnyObject?

    public init(highlightCode: @escaping (_ code: String, _ language: String, _ isDark: Bool, _ textColor: PlatformColor, _ textFont: LoomFont, _ italicFont: LoomFont, _ mediumFont: LoomFont, _ themeKeys: [String: PlatformColor]) -> CodeSyntax.Highlight?,
                audioPlayer: @escaping () -> AnyObject?) {
        self.highlightCode = highlightCode
        self.audioPlayer = audioPlayer
    }

    public static var shared: InstantPageHooks = InstantPageHooks(highlightCode: { _, _, _, _, _, _, _, _ in return nil }, audioPlayer: { return nil })
}

public func installInstantPageHooks(_ hooks: InstantPageHooks) {
    InstantPageHooks.shared = hooks
}
