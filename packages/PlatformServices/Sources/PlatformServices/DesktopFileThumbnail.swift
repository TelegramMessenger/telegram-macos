import Foundation

package struct DesktopFileThumbnail {
    package static let maximumPixels: CGFloat = 1024
    package static let timeout: TimeInterval = 10
    private let side: CGFloat
    private let scale: CGFloat
    package let pixels: Int

    package init?(size: CGSize, scale: CGFloat) {
        let side = max(size.width, size.height)
        guard size.width > 0, size.height > 0, side.isFinite, scale > 0, scale.isFinite else { return nil }
        self.side = side
        self.scale = scale
        pixels = Int(min(side * scale, Self.maximumPixels).rounded(.up))
    }

    package func fitted(_ image: PlatformImage?, isReduced: (Int) -> Bool = { _ in false }) -> PlatformImage? {
        guard let image else { return nil }
        let longest = max(image.width, image.height)
        guard longest > 0 else { return nil }
        let fit = CGFloat(longest) / side
        return PlatformImage(width: image.width, height: image.height, scale: isReduced(longest) ? fit : max(scale, fit), storage: image.storage)
    }
}

package final class DesktopThumbnailReply<Value> {
    private let lock = NSLock()
    private var completion: ((Value) -> Void)?
    private var observations: [PlatformObservation] = []

    package init(_ completion: @escaping (Value) -> Void) { self.completion = completion }

    package var isFinished: Bool { lock.withLock { completion == nil } }

    package func keep(_ observation: PlatformObservation) {
        let kept = lock.withLock {
            guard completion != nil else { return false }
            observations.append(observation)
            return true
        }
        if !kept { observation.cancel() }
    }

    package func finish(_ value: Value) {
        let (send, kept) = lock.withLock {
            defer { (completion, observations) = (nil, []) }
            return (completion, observations)
        }
        kept.forEach { $0.cancel() }
        send?(value)
    }
}
