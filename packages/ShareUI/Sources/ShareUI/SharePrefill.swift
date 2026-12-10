import AppKit
import LoomCore
import LoomUI

public protocol ShareObjectPrefill: AnyObject {
    var initialComment: String { get }
    var previewImage: CGImage? { get }
}

final class SharePreviewControl: LoomNativeControl {
    private let container = NSView()
    private let imageLayer = CALayer()
    var view: NSView { container }

    init(image: CGImage) {
        container.wantsLayer = true
        imageLayer.contents = image
        imageLayer.contentsGravity = .resizeAspect
        imageLayer.masksToBounds = true
        container.layer?.addSublayer(imageLayer)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let size = element.frame.size
        guard size.width > 0, size.height > 0 else { return }
        if container.frame.size != size {
            container.frame = NSRect(origin: .zero, size: size)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = CGRect(origin: .zero, size: size)
        CATransaction.commit()
    }
}
