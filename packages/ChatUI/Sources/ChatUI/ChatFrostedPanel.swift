import PlatformServices
import Colors
import Foundation
import LoomCore; import LoomUI

struct ChatFrostedPanel {
    let rect: CGRect
    let cornerRadius: CGFloat
    let blurTint: PlatformColor
    let flatColor: PlatformColor
    let mask: CGImage?

    init(rect: CGRect, cornerRadius: CGFloat, blurTint: PlatformColor, flatColor: PlatformColor, mask: CGImage? = nil) {
        self.rect = rect
        self.cornerRadius = cornerRadius
        self.blurTint = blurTint
        self.flatColor = flatColor
        self.mask = mask
    }
}
