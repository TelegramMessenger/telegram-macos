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

    func notifyFirstFrameIfReady() {
        guard videoMetrics != nil, let handler = firstFrameRendered else { return }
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
