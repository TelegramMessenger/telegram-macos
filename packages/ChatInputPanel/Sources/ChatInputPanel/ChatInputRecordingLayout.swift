import Foundation
import QuartzCore
import LoomAppKit
import LoomUI

final class RecordingTimerClock {
    var onValue: ((Int) -> Void)?
    private var base: Double = 0, baseTimestamp: Double = 0
    private var displayed: Double = 0
    private var value = -1
    private var animator: LoomFrameLink?

    func update(duration: TimeInterval, running: Bool) {
        if duration < base { displayed = duration }
        base = duration
        baseTimestamp = CACurrentMediaTime()
        if !running { stop() }
        else if animator == nil { animator = LoomScreenFrames.shared.link { [weak self] _ in self?.render() } }
        render()
    }

    func stop() {
        animator?.isPaused = true
        animator = nil
    }

    private func render() {
        let elapsed = animator != nil ? max(0, CACurrentMediaTime() - baseTimestamp) : 0
        displayed = max(displayed, base + elapsed)
        let seconds = Int(displayed)
        let value = seconds * 100 + Int((displayed - TimeInterval(seconds)) * 100)
        guard value != self.value else { return }
        self.value = value
        onValue?(value)
    }

    deinit { stop() }
}

enum RecordingTrimGeometry {
    static let cropInset: CGFloat = 0.15
    static let trimmableDuration: Double = 2

    static func thumbnailRequest(size: NSSize) -> (size: NSSize, pixel: NSSize, count: Int)? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        let thumbnailSize = NSMakeSize(size.height, size.height)
        let pixelSize = thumbnailSize.multipliedByScreenScale()
        guard pixelSize.width.isFinite, pixelSize.height.isFinite, pixelSize.width > 0, pixelSize.height > 0, pixelSize.width <= 4096, pixelSize.height <= 4096, let count = Int(exactly: ceil(size.width / size.height)), count > 0, count <= 4096 else { return nil }
        return (thumbnailSize, pixelSize, count)
    }

    static func croppedThumbnail(_ image: CGImage, cell: NSSize) -> CGImage {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        guard width > 0, height > 0, cell.width > 0, cell.height > 0 else { return image }
        let innerWidth = width * (1 - cropInset * 2), innerHeight = height * (1 - cropInset * 2)
        let aspect = cell.width / cell.height
        let w = min(innerWidth, innerHeight * aspect), h = min(innerHeight, innerWidth / aspect)
        let crop = CGRect(x: (width - w) / 2, y: (height - h) / 2, width: w, height: h)
        return image.cropping(to: crop.integral) ?? image
    }
}
