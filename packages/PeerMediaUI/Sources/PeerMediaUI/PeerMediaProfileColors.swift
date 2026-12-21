import Cocoa
import LoomUI

public struct PeerMediaProfileColors: Equatable {
    public let backgroundColor: NSColor
    public let textColor: NSColor
    public let accentColor: NSColor
    public let borderColor: NSColor
    public let grayForeground: NSColor
    public let grayTextColor: NSColor
    public let selectedImage: CGImage
    public let unselectedImage: CGImage

    public init(backgroundColor: NSColor, textColor: NSColor, accentColor: NSColor, borderColor: NSColor, grayForeground: NSColor, grayTextColor: NSColor, selectedImage: CGImage, unselectedImage: CGImage) {
        self.backgroundColor = backgroundColor
        self.textColor = textColor
        self.accentColor = accentColor
        self.borderColor = borderColor
        self.grayForeground = grayForeground
        self.grayTextColor = grayTextColor
        self.selectedImage = selectedImage
        self.unselectedImage = unselectedImage
    }

    public var grayTextHex: String { Self.hex(grayTextColor) }

    static func hex(_ color: NSColor) -> String {
        color.loomSRGBHex(uppercase: false)
    }
}
