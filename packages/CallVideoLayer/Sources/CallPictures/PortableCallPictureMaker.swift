#if !canImport(CoreGraphics)
import Foundation
import LoomCore
import SwiftSignalKit
import CallEngine
import CallVideoCore

final class PortableCallPictureMaker: CallPictureMaking {
    private let maker = CallVideoPictureMaker<LoomPixelImage> { LoomPixelImage(width: $0.width, height: $0.height, bytesPerRow: $0.width * 4, pixels: $0.bytes) }

    func make(_ next: CallPicture?, for wanted: [Int: CGSize]) -> CallVideoPictures.Shown? {
        maker.make(next.flatMap(Self.source), for: wanted).map { CallVideoPictures.Shown(metrics: $0.metrics, pictures: $0.pictures) }
    }

    private static func source(_ picture: CallPicture) -> CallVideoSource? {
        guard case let .planes(planes) = picture.pixels, let layout = CallVideoFrame.I420Layout(width: planes.width, height: planes.height),
              let frame = CallVideoFrame(pixelLayout: .biPlanar(y: layout.luma, uv: layout.chroma), turns: picture.turns, deviceTurns: picture.deviceTurns,
                                         horizontal: picture.isMirroredHorizontally, vertical: picture.isMirroredVertically) else { return nil }
        return CallVideoSource(frame: frame, pixels: .init(y: [UInt8](planes.y), strideY: planes.strideY, u: [UInt8](planes.u), strideU: planes.strideU,
                                                         v: [UInt8](planes.v), strideV: planes.strideV))
    }
}

extension CallVideoPictures {
    public convenience init(frames: Signal<Frame, NoError>) {
        self.init(frames: frames, maker: { PortableCallPictureMaker() })
    }
}
#endif
