import AppKit
import Strings
@_exported import PlatformTextMac

public typealias KeyboardKey = Strings.KeyboardKey
public typealias TextLine = CTLine
public typealias TextRun = CTRun
public typealias PlatformResponder = NSResponder
public typealias TextAlignment = NSTextAlignment
public extension CATransform3D { static let identity = CATransform3DIdentity }
public extension CGColorSpace { static let device = CGColorSpaceCreateDeviceRGB() }

public extension NSTextContainer {
    var lineFragments: [(frame: CGRect, text: String)] {
        guard let manager = layoutManager, let storage = manager.textStorage else { return [] }
        let string = storage.string as NSString
        var lines: [(frame: CGRect, text: String)] = []
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: self)) { _, used, _, glyphs, _ in
            lines.append((used, string.substring(with: manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))))
        }
        return lines
    }
}
