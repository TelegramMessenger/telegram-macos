import AppKit
import PlatformServices

extension MacWorkspace: PlatformIconRendering {
    func renderIcon(_ icon: PlatformApplicationIcon, scale: CGFloat) -> CGImage? {
        icon.nativeImage?.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: scale)])
    }
}
