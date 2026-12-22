import Foundation
import CoreGraphics

public protocol PlatformIconRendering {
    func renderIcon(_ icon: PlatformApplicationIcon, scale: CGFloat) -> CGImage?
}

public extension PlatformWorkspace {
    func iconImage(_ icon: PlatformApplicationIcon, scale: CGFloat) -> CGImage? {
        if let renderer = self as? PlatformIconRendering { return renderer.renderIcon(icon, scale: scale) }
        return icon.bitmap(pixelSize: CGSize(width: icon.size.width * scale, height: icon.size.height * scale))
    }
}
