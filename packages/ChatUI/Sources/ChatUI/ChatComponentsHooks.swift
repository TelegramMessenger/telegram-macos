import Cocoa

public enum ChatComponentsHooks {
    public static var detachedWindowReservedWidth: (NSWindow?) -> CGFloat = { _ in 0 }
    public static var makeSendingClockProgress: (NSRect, CGImage, CGImage, CGImage) -> NSView? = { _, _, _, _ in nil }
}
