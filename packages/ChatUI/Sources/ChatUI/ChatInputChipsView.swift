import Cocoa
import TGUIKit

enum ChatInputChipsView {
    static let height: CGFloat = 38

    static func symbol(_ name: String, color: NSColor, size: CGFloat, weight: NSFont.Weight = .medium) -> CGImage? {
        guard #available(macOS 11.0, *), let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: weight)) else {
            return nil
        }
        return image.precomposed(color)
    }
}
