#if canImport(AppKit)
import AppKit
import Colors

public extension NSColor {
    static func ==(lhs: NSColor, rhs: NSColor) -> Bool {
        return lhs === rhs || lhs.argb == rhs.argb
    }
}
#endif
