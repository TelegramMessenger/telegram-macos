import Foundation
import TelegramRust

struct EditedAvatarVideoGeometry {
    private let video: TelegramAvatarGeometry

    var size: CGSize { CGSize(width: video.width, height: video.height) }
    var transform: AffineTransform {
        AffineTransform(m11: video.m11, m12: video.m12, m21: video.m21, m22: video.m22, tX: video.tx, tY: video.ty)
    }

    init?(naturalSize: CGSize, transform: AffineTransform) {
        self.init(askAvatarVideo(telegram_avatar_video_geometry, TelegramAvatarGeometry(width: naturalSize.width, height: naturalSize.height,
            m11: transform.m11, m12: transform.m12, m21: transform.m21, m22: transform.m22, tx: transform.tX, ty: transform.tY), TelegramAvatarGeometry()))
    }

    func cropped(selection: CGRect, viewSize: CGSize) -> EditedAvatarVideoGeometry? {
        EditedAvatarVideoGeometry(askAvatarVideo(telegram_avatar_video_crop, TelegramAvatarCrop(video: video, x: selection.origin.x, y: selection.origin.y,
            width: selection.size.width, height: selection.size.height, view_width: viewSize.width, view_height: viewSize.height), TelegramAvatarGeometry()))
    }

    private init?(_ video: TelegramAvatarGeometry?) {
        guard let video else { return nil }
        self.video = video
    }
}
