import Foundation
import TelegramRust

struct EditedAvatarVideoGeometry {
    private let video: TelegramAvatarGeometry

    var size: CGSize {
        CGSize(width: video.width, height: video.height)
    }

    var transform: AffineTransform {
        AffineTransform(m11: video.m11, m12: video.m12, m21: video.m21, m22: video.m22, tX: video.tx, tY: video.ty)
    }

    init?(naturalSize: CGSize, transform: AffineTransform) {
        var input = TelegramAvatarGeometry(width: naturalSize.width, height: naturalSize.height,
            m11: transform.m11, m12: transform.m12, m21: transform.m21, m22: transform.m22, tx: transform.tX, ty: transform.tY)
        var output = TelegramAvatarGeometry()
        let size = MemoryLayout<TelegramAvatarGeometry>.size
        guard telegram_avatar_video_geometry(0, &input, size, &output, size) == TELEGRAM_RUST_DONE else { return nil }
        video = output
    }

    func cropped(selection: CGRect, viewSize: CGSize) -> EditedAvatarVideoGeometry? {
        var input = TelegramAvatarCrop(video: video, x: selection.origin.x, y: selection.origin.y,
            width: selection.size.width, height: selection.size.height, view_width: viewSize.width, view_height: viewSize.height)
        var output = TelegramAvatarGeometry()
        let status = telegram_avatar_video_crop(0, &input, MemoryLayout<TelegramAvatarCrop>.size, &output, MemoryLayout<TelegramAvatarGeometry>.size)
        return status == TELEGRAM_RUST_DONE ? EditedAvatarVideoGeometry(video: output) : nil
    }

    func selection(_ rect: CGRect, viewSize: CGSize) -> CGRect? {
        let size = self.size, sx = size.width / viewSize.width, sy = size.height / viewSize.height
        let left = max(0, rect.minX * sx), top = max(0, rect.minY * sy)
        let side = min(min(rect.maxX * sx, size.width) - left, min(rect.maxY * sy, size.height) - top)
        guard side > 0 else { return nil }
        return CGRect(x: left / size.width, y: top / size.height, width: side / size.width, height: side / size.height)
    }

    private init(video: TelegramAvatarGeometry) {
        self.video = video
    }
}
