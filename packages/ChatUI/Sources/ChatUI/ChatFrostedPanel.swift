import Cocoa

struct ChatFrostedPanel {
    let rect: CGRect
    let cornerRadius: CGFloat
    let blurTint: NSColor
    let flatColor: NSColor
    let mask: CGImage?

    init(rect: CGRect, cornerRadius: CGFloat, blurTint: NSColor, flatColor: NSColor, mask: CGImage? = nil) {
        self.rect = rect
        self.cornerRadius = cornerRadius
        self.blurTint = blurTint
        self.flatColor = flatColor
        self.mask = mask
    }
}
