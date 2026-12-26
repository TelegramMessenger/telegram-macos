import CallParts
import CallVideoCore
import Foundation
import LoomCore

private extension CallVideoSource {
    init?(_ picture: CallPicture) {
        guard case let .planes(planes) = picture.pixels, let layout = CallVideoFrame.I420Layout(width: planes.width, height: planes.height),
              let frame = CallVideoFrame(pixelLayout: .biPlanar(y: layout.luma, uv: layout.chroma), turns: picture.turns, deviceTurns: picture.deviceTurns,
                                         horizontal: picture.isMirroredHorizontally, vertical: picture.isMirroredVertically) else { return nil }
        self.init(frame: frame, pixels: .init(y: [UInt8](planes.y), strideY: planes.strideY, u: [UInt8](planes.u), strideU: planes.strideU,
                                              v: [UInt8](planes.v), strideV: planes.strideV))
    }
}

public final class VideoSourceOutput: CallVideoOutput<LoomPixelImage, Never> {
    public final class PictureBuffer: DataBuffer {
        public let picture: LoomPixelImage
        public let backdrop: LoomPixelImage

        public init(picture: LoomPixelImage, backdrop: LoomPixelImage) {
            (self.picture, self.backdrop) = (picture, backdrop)
            super.init()
        }
    }
}

final class CallVideoOutputMaker {
    private static let backdropInterval = 0.1
    private var backdrop: (picture: LoomPixelImage, metrics: CallVideo.VideoMetrics, time: Double)?

    func output(of picture: CallPicture) -> VideoSourceOutput? {
        guard let source = CallVideoSource(picture), let bitmap = source.frame.bitmap(source.pixels),
              let shown = LoomPixelImage(width: bitmap.width, height: bitmap.height, bytesPerRow: bitmap.width * 4, pixels: bitmap.bytes),
              let backdrop = backdrop(of: bitmap, source.frame.metrics) else { return nil }
        return VideoSourceOutput(frame: source.frame, textureLayout: .bgra(.init(bgra: shown)), dataBuffer: VideoSourceOutput.PictureBuffer(picture: shown, backdrop: backdrop), textureReferences: [])
    }

    private func backdrop(of bitmap: CallVideoBitmap, _ metrics: CallVideo.VideoMetrics) -> LoomPixelImage? {
        let time = ProcessInfo.processInfo.systemUptime
        if let backdrop, backdrop.metrics == metrics, time - backdrop.time < Self.backdropInterval { return backdrop.picture }
        let side = CallVideoBackdrop.side
        guard let picture = LoomPixelImage(width: side, height: side, bytesPerRow: side * 4, pixels: CallVideoBackdrop.pixels(of: bitmap)) else { return nil }
        backdrop = (picture, metrics, time)
        return picture
    }

    func clear() { backdrop = nil }
}

typealias CallPictureMaker = CallVideoPictureMaker<CallPicture, CallVideoSource, LoomPixelImage>

extension CallVideoPictureMaker where Frame == CallPicture, Source == CallVideoSource, Picture == LoomPixelImage {
    static func platform() -> CallPictureMaker {
        CallPictureMaker(source: { CallVideoSource($0).flatMap { $0.isComplete ? $0 : nil } }, frame: { $0.frame }, picture: { source, size in
            source.upright(size).flatMap { LoomPixelImage(width: $0.width, height: $0.height, bytesPerRow: $0.width * 4, pixels: $0.bytes) }
        }, backdrop: { source in
            CallVideoBackdrop.pixels(of: source).flatMap { LoomPixelImage(width: CallVideoBackdrop.side, height: CallVideoBackdrop.side, bytesPerRow: CallVideoBackdrop.side * 4, pixels: $0) }
        })
    }
}
