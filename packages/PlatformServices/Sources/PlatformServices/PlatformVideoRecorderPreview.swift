import Foundation

public protocol PlatformVideoRecorderPreview: AnyObject {
    var captureLayer: AnyObject { get }
    func installCapture(into parentLayer: AnyObject)
    func attach(captureSession: AnyObject)
    func layout(frame: CGRect)
    func showLive() -> Bool
    func showPaused(path: String, in parentLayer: AnyObject, frame: CGRect, onEnded: @escaping () -> Void)
    func seekPaused(range: Range<Double>?, to seconds: Double, play: Bool)
    func showFinished()
    func hideCapture()
}

public enum PlatformVideoRecorderSeek {
    public static func clampedSeekSeconds(_ seconds: Double, duration: Double, itemRange: Range<Double>?) -> Double {
        var position = duration.isFinite && duration > 0 ? min(seconds, duration - 0.05) : seconds
        if let itemRange { position = max(itemRange.lowerBound, min(position, itemRange.upperBound - 0.05)) }
        return max(0, position)
    }
}
