import Foundation
import TelegramRust

extension PlatformVideoFrame {
    func shown(by transform: AffineTransform) -> PlatformVideoFrame? {
        let turn: Turn
        switch (transform.m11, transform.m12, transform.m21, transform.m22) {
        case (1, 0, 0, 1): return self
        case (0, 1, -1, 0): turn = .quarter
        case (-1, 0, 0, -1): turn = .half
        case (0, -1, 1, 0): turn = .threeQuarters
        default: return nil
        }
        return PlatformVideoFrame(width: width, height: height, look: Look(matrix: look.matrix, isFullRange: look.isFullRange, turn: turn), planes: planes)
    }

    func placed(by transform: AffineTransform, width target: Int, height rows: Int) -> PlatformVideoFrame? {
        let count = Self.bytes(width: target, height: rows)
        guard count > 0, !planes.isEmpty else { return nil }
        var args = SIMD16<UInt64>()
        args[0] = UInt64(width); args[1] = UInt64(height); args[2] = UInt64(target); args[3] = UInt64(rows)
        args[4] = Double(transform.m11).bitPattern; args[5] = Double(transform.m12).bitPattern
        args[6] = Double(transform.m21).bitPattern; args[7] = Double(transform.m22).bitPattern
        args[8] = Double(transform.tX).bitPattern; args[9] = Double(transform.tY).bitPattern
        guard let request = telegram_media_mix_place_open(0, &args, 80).object else { return nil }
        defer { _ = loom_bridge_free(request) }
        var result = [UInt8](repeating: 0, count: count)
        guard telegram_media_mix_place_run(request, planes, planes.count, &result, count) == TELEGRAM_RUST_DONE else { return nil }
        return PlatformVideoFrame(width: target, height: rows, look: look, planes: result)
    }
}
