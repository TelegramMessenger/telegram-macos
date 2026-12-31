import Foundation
import TelegramRust

final class PortableVideoMessageRenderer {
    let side: Int
    let look: PlatformVideoFrame.Look
    private let circle: UInt64

    init?(_ frame: PlatformVideoFrame, side: Int, decoration: PlatformVideoMessageDecoration?) {
        (self.side, look) = (side, PlatformVideoFrame.Look(matrix: frame.look.matrix, isFullRange: frame.look.isFullRange))
        var input: [UInt8] = []
        if let decoration {
            let pictures = [decoration.watermark, decoration.planeFrames]
            for number in [decoration.planeFrameCount] + pictures.flatMap({ [$0.width, $0.height] }) { input.append(littleEndian: UInt32(clamping: number)) }
            for picture in pictures { input += picture.pixels?.premultipliedRGBA ?? Data() }
        }
        guard min(frame.width, frame.height) >= 16, PlatformVideoFrame.bytes(width: side, height: side) > 0,
              let circle = telegram_media_mix_circle_open(PlatformVideoFrame.colorFormat(side, side, look, false), input, input.count).object else { return nil }
        self.circle = circle
    }

    deinit { _ = loom_bridge_free(circle) }

    func render(_ frame: PlatformVideoFrame, decorationFrame: Int) -> PlatformVideoFrame? {
        guard frame.look.matrix == look.matrix, frame.look.isFullRange == look.isFullRange else { return nil }
        let shot = [UInt32(frame.width), UInt32(frame.height), frame.look.turn.rawValue, UInt32(clamping: decorationFrame)]
        var isAimed: UInt8 = 0, planes = [UInt8](repeating: 0, count: PlatformVideoFrame.bytes(width: side, height: side))
        guard telegram_media_mix_circle_aim(circle, shot, 16, &isAimed, 1) == TELEGRAM_RUST_DONE,
              telegram_media_mix_circle_draw(circle, frame.planes, frame.planes.count, &planes, planes.count) == TELEGRAM_RUST_DONE else { return nil }
        return PlatformVideoFrame(width: side, height: side, look: look, planes: planes)
    }
}

extension PlatformVideoFrame {
    var mirrored: PlatformVideoFrame? {
        var result: [UInt8] = []
        result.reserveCapacity(planes.count)
        let chroma = (width: (width + 1) / 2, height: (height + 1) / 2)
        for (row, rows) in [(width, height), (chroma.width, chroma.height * 2)] {
            let first = result.count
            for line in 0 ..< rows { result += planes[first + line * row ..< first + (line + 1) * row].reversed() }
        }
        var look = look
        switch look.turn {
        case .quarter: look.turn = .threeQuarters
        case .threeQuarters: look.turn = .quarter
        case .none, .half: break
        }
        return PlatformVideoFrame(width: width, height: height, look: look, planes: result)
    }
}
