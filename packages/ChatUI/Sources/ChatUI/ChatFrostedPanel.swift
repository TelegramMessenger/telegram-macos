import PlatformServices
import Colors
import Foundation
import LoomApp

struct ChatFrostedPanel {
    let rect: CGRect
    let cornerRadius: CGFloat
    let blurTint: PlatformColor
    let flatColor: PlatformColor
    var mask: LoomPixelImage?
}
