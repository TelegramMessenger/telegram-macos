import CallParts
import CallVideoCore
import Foundation
import FoundationUtils
import LoomCore
import LoomUI

final class CallVideoLayers {
    let root = SimpleLayer()
    let backdrop = SimpleLayer()
    let content = SimpleLayer()
    private(set) var output: VideoSourceOutput?

    init() {
        backdrop.opacity = CallVideoBackdrop.opacity
        backdrop.contentsGravity = .resize
        backdrop.isHidden = true
        content.contentsGravity = .resizeAspect
        root.masksToBounds = true
        root.addSublayer(backdrop)
        root.addSublayer(content)
    }

    func resize(to size: CGSize, curve: LoomCurve?) {
        for layer in [root, content] { layer.frame = CGRect(origin: .zero, size: size) }
    }

    func setGravity(fills: Bool) { content.contentsGravity = fills ? .resizeAspectFill : .resizeAspect }

    func clear() {
        output = nil
        content.contents = nil
        backdrop.contents = nil
        backdrop.isHidden = true
    }

    func show(_ next: VideoSourceOutput) -> Bool {
        guard let buffer = next.dataBuffer as? VideoSourceOutput.PictureBuffer else { return false }
        output = next
        content.contents = buffer.picture
        backdrop.contents = buffer.backdrop
        return true
    }

    func render() {}

    func placeBackdrop() {
        let size = root.bounds.size
        guard let resolution = output?.frame.metrics.displayResolution, resolution.width > 0, resolution.height > 0, size.width > 0, size.height > 0 else {
            backdrop.isHidden = true
            return
        }
        let fill = max(size.width / resolution.width, size.height / resolution.height)
        let filled = CGSize(width: resolution.width * fill, height: resolution.height * fill)
        backdrop.frame = CGRect(x: (size.width - filled.width) / 2, y: (size.height - filled.height) / 2, width: filled.width, height: filled.height)
        let covers = content.contentsGravity == .resizeAspectFill || CallVideoRenderLayout.covers(size, fitted: resolution.aspectFitted(size))
        backdrop.isHidden = CallVideoTuning.isOptimized && covers
    }
}
