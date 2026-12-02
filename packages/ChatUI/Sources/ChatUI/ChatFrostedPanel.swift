import Cocoa

public struct ChatFrostedPanel {
    public let rect: CGRect
    public let cornerRadius: CGFloat
    public let blurTint: NSColor
    public let flatColor: NSColor
    public let mask: CGImage?

    public init(rect: CGRect, cornerRadius: CGFloat, blurTint: NSColor, flatColor: NSColor, mask: CGImage? = nil) {
        self.rect = rect
        self.cornerRadius = cornerRadius
        self.blurTint = blurTint
        self.flatColor = flatColor
        self.mask = mask
    }
}
