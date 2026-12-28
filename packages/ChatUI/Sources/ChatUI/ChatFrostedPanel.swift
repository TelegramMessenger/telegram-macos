import PlatformServices
import Colors
import Foundation
import LoomCore; import LoomUI

struct ChatFrostedPanel {
    let rect: CGRect
    let cornerRadius: CGFloat
    let blurTint: PlatformColor
    let flatColor: PlatformColor
    var mask: LoomPixelImage?
}
