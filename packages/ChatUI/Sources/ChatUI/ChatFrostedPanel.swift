import PlatformServices
import Colors
import Foundation
import LoomCore

struct ChatFrostedPanel {
    let rect: CGRect
    let cornerRadius: CGFloat
    let blurTint: PlatformColor
    let flatColor: PlatformColor
    var mask: LoomPixelImage?
}
