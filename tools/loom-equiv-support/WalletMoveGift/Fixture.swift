import AppKit
import LoomCore
import LoomUI

extension NSFont {
    static func normal(_ size: CGFloat) -> NSFont { systemFont(ofSize: size) }
}

extension NSAttributedString {
    static func initialize(string: String, color: NSColor, font: NSFont) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
    }
}

enum WalletDetailsLoomLibrary {
    static func measure(_ text: NSAttributedString, width: CGFloat) -> (size: CGSize, lineCount: Int) {
        let layout = TextSystem.shapeAttributedText(text, maxWidth: width, alignment: .natural)
        return (layout?.size ?? .zero, layout?.lines.count ?? 0)
    }
}

@available(macOS 10.15, *)
public func moveGiftLibrary() -> LoomLibraries {
    walletMoveGiftToWalletLoomLibrary(copyAddress: {})
}
