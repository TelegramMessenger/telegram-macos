import Foundation

open class CallVideo {
    public struct VideoMetrics: Equatable {
        public var resolution: CGSize
        public var rotationAngle: Float
        public var followsDeviceOrientation: Bool
        public var sourceId: Int

        public init(resolution: CGSize, rotationAngle: Float, followsDeviceOrientation: Bool, sourceId: Int) {
            self.resolution = resolution
            self.rotationAngle = rotationAngle
            self.followsDeviceOrientation = followsDeviceOrientation
            self.sourceId = sourceId
        }

        public var displayResolution: CGSize {
            if self.rotationAngle == Float.pi * 0.5 || self.rotationAngle == Float.pi * 3.0 / 2.0 {
                return CGSize(width: self.resolution.height, height: self.resolution.width)
            }
            return self.resolution
        }
    }

    public var videoMetricsDidUpdate: ((VideoMetrics?) -> Void)?
    public var firstFrameRendered: (() -> Void)?
    open var isPaused = false

    public internal(set) var videoMetrics: VideoMetrics? {
        didSet { if oldValue != videoMetrics { videoMetricsDidUpdate?(videoMetrics) } }
    }

    func notifyFirstFrameIfReady(requiresMetrics: Bool = true) {
        guard !requiresMetrics || videoMetrics != nil, let handler = firstFrameRendered else { return }
        firstFrameRendered = nil
        handler()
    }

    public init() {}
}

extension CallVideoFrame {
    var metrics: CallVideo.VideoMetrics {
        CallVideo.VideoMetrics(resolution: resolution, rotationAngle: rotationAngle, followsDeviceOrientation: followsDeviceOrientation, sourceId: sourceId)
    }
}

func callVideoMetrics(displayAspect aspect: CGFloat) -> CallVideo.VideoMetrics? {
    guard aspect.isFinite, aspect > 0 else { return nil }
    return CallVideo.VideoMetrics(resolution: CGSize(width: aspect * 1000, height: 1000), rotationAngle: 0, followsDeviceOrientation: false, sourceId: 0)
}

func nativeCallVideoDisplayAspect(reported: CGFloat, fallback: CGFloat) -> CGFloat {
    reported.isFinite && reported > 0 ? reported : fallback
}

struct CallVideoPlayback {
    var received = false
    private var rendered = false

    func wantsFrames(shown: Bool, playing: Bool, optimized: Bool) -> Bool {
        !optimized || !received || (shown && playing)
    }

    mutating func shouldRender(shown: Bool, playing: Bool, hasOutput: Bool, optimized: Bool) -> Bool {
        guard !optimized || (shown && (playing || (!rendered && hasOutput))) else { return false }
        if hasOutput { rendered = true }
        return true
    }
}
