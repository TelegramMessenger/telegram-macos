import Colors
import LoomCore

public struct PeerMediaProfileColors: Equatable {
    public let backgroundColor: PlatformColor
    public let textColor: PlatformColor
    public let accentColor: PlatformColor
    public let borderColor: PlatformColor
    public let grayForeground: PlatformColor
    public let grayTextColor: PlatformColor
    public let selectedImage: LoomPixelImage
    public let unselectedImage: LoomPixelImage

    public init(backgroundColor: PlatformColor, textColor: PlatformColor, accentColor: PlatformColor, borderColor: PlatformColor, grayForeground: PlatformColor, grayTextColor: PlatformColor, selectedImage: LoomPixelImage, unselectedImage: LoomPixelImage) {
        self.backgroundColor = backgroundColor
        self.textColor = textColor
        self.accentColor = accentColor
        self.borderColor = borderColor
        self.grayForeground = grayForeground
        self.grayTextColor = grayTextColor
        self.selectedImage = selectedImage
        self.unselectedImage = unselectedImage
    }
}
