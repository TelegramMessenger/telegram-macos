import Foundation
import LoomCore
import PlatformMac
import SwiftSignalKit
import CallEngine

extension CallVideoPictures {
    public convenience init(frames: Signal<Frame, NoError>) {
        self.init(frames: frames, maker: { CallPictureMaker() })
    }
}

final class CallPictureMaker: CallPictureMaking {
    private struct Size: Hashable { let width, height: Int }

    private let pool = CallVideoPixelPool()
    private var pending: CallVideoPictures.Frame?
    private var pixels: CallVideoPixels?
    private var made: Set<Int> = []
    private var pictures: [Size: MacVideoPictures] = [:]

    func make(_ next: CallVideoPictures.Frame?, for wanted: [Int: CGSize]) -> CallVideoPictures.Shown? {
        pending = next ?? pending
        let isNew = pending != nil && (pixels == nil || !wanted.isEmpty)
        if isNew, let frame = pending {
            pending = nil
            guard let mapped = pool.pixels(of: frame) else { return nil }
            (pixels, made) = (mapped, [])
        }
        guard let pixels, isNew || !made.isSuperset(of: wanted.keys) else { return nil }
        made = Set(wanted.keys)
        var bySize: [Size: LoomPixelImage] = [:]
        var result: [Int: LoomPixelImage] = [:]
        for (id, size) in wanted {
            let fitted = Self.fitted(pixels.frame.resolution, covering: size)
            if bySize[fitted] == nil { bySize[fitted] = picture(of: pixels, fitted) }
            result[id] = bySize[fitted]
        }
        pictures = pictures.filter { bySize[$0.key] != nil }
        return .init(metrics: pixels.frame.metrics, pictures: result)
    }

    private func picture(of pixels: CallVideoPixels, _ size: Size) -> LoomPixelImage? {
        guard let buffer = pixels.buffer else { return pixels.software.flatMap { CallVideoFrame(pixelLayout: pixels.frame.pixelLayout)?.render($0) }?.cgImage }
        if pictures[size] == nil { pictures[size] = MacVideoPictures(width: size.width, height: size.height) }
        return pictures[size]?.picture(of: buffer)
    }

    private static func fitted(_ frame: CGSize, covering size: CGSize) -> Size {
        let scale = min(1, max(size.width / frame.width, size.height / frame.height))
        return Size(width: max(1, Int((frame.width * scale).rounded(.up))), height: max(1, Int((frame.height * scale).rounded(.up))))
    }
}
