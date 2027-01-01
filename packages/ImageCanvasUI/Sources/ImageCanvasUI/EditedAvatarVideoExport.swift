import FeatureNavigation
import LoomApp; import LoomUI
import Foundation
import PlatformServices
import LoomCore
import TelegramMedia
import TelegramMediaImages
import SwiftSignalKit

private final class EditedAvatarVideoLayer: LoomSlotLayer {
    let nativeContent: LoomHostLayer
    init(_ layer: LoomHostLayer) { nativeContent = layer }
    func updateSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        if size.width.isFinite, size.height.isFinite, nativeContent.bounds.size != size { nativeContent.bounds = CGRect(origin: .zero, size: size) }
    }
}

final class EditedAvatarVideo {
    let duration: Double
    let renderSize: CGSize
    private let session: PlatformVideoEditSession
    private let geometry: EditedAvatarVideoGeometry
    private let url: URL

    init?(path: String) {
        guard let session = Platform.current.makeVideoEditSession(url: URL(fileURLWithPath: path)),
              canStartAvatarVideo(duration: session.duration) else { return nil }
        guard let geometry = EditedAvatarVideoGeometry(naturalSize: session.naturalSize, transform: session.transform),
              let composition = Self.composition(session, geometry),
              session.configurePlayback(composition: composition) else { return nil }
        self.session = session
        self.geometry = geometry
        self.duration = session.duration
        self.renderSize = geometry.size
        self.url = URL(fileURLWithPath: path)
    }

    func playerLayer() -> LoomHostedLayer? { (session.playbackLayer() as? LoomHostLayer).map(EditedAvatarVideoLayer.init) }

    func seek(to position: Double, in trim: VideoAvatarTrim) -> Double? {
        guard let range = range(trim, keyFrame: position),
              let time = PlatformVideoTime(ticks: range.thumbnailTicks, timescale: EditedAvatarVideoRange.timescale),
              let end = PlatformVideoTime(ticks: range.endTicks, timescale: EditedAvatarVideoRange.timescale) else { return nil }
        session.seek(time: time, end: end)
        return range.thumbnailTime
    }

    func play(progress: @escaping (Double) -> Void, ended: @escaping () -> Void) {
        session.play(progress: progress, ended: ended)
    }

    func stop() { session.stop() }

    func thumbnails(crop: VideoAvatarCrop, count: Int, tile: Double) -> Signal<([LoomPixelImage], Bool), NoError>? {
        composition(crop).flatMap { generatePlatformVideoScrubberThumbs(asset: session.nativeAsset, composition: $0, size: CGSize(width: tile, height: tile), count: count) }
    }

    func preview(at frame: Double, in trim: VideoAvatarTrim, crop: VideoAvatarCrop, small: Double) -> Signal<(LoomPixelImage?, LoomPixelImage?), NoError>? {
        guard let composition = composition(crop), let range = range(trim, keyFrame: frame) else { return nil }
        return generatePlatformVideoAvatarPreview(asset: session.nativeAsset, composition: composition, highSize: crop.rect.size, lowSize: CGSize(width: small, height: small), seconds: range.thumbnailTime)
    }

    func export(crop: VideoAvatarCrop, trim: VideoAvatarTrim, frame: Double?) -> Signal<VideoAvatarState, NoError>? {
        guard let composition = composition(crop), let range = range(trim, keyFrame: frame),
              let time = PlatformVideoTime(ticks: range.thumbnailTicks, timescale: EditedAvatarVideoRange.timescale),
              let selection = geometry.selection(crop.rect, viewSize: crop.size) else { return nil }
        let scale = Double(EditedAvatarVideoRange.timescale)
        var spec = EditVideoRenderSpec(url: url, trimStart: Double(range.startTicks) / scale, trimEnd: Double(range.endTicks) / scale, isMuted: true)
        (spec.crop, spec.quality, spec.maximumBytes, spec.maximumSide) = (selection, .medium, avatarVideoMaximumBytes, editedAvatarMaximumSide)
        return Signal { [session] subscriber in
            let files = AvatarVideoFiles()
            guard let image = session.thumbnail(composition: composition, time: time, maximumSize: CGSize(width: 640, height: 640))?.cgImage,
                  writeCachedImage(image, to: URL(fileURLWithPath: files.thumbnailPath), quality: 0.3) else {
                subscriber.putNext(.error)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            subscriber.putNext(.start(thumb: files.thumbnailPath))
            let export = EditVideoExport.export(spec, to: URL(fileURLWithPath: files.videoPath), progress: { subscriber.putNext(.progress($0)) }).start(next: { saved in
                if saved {
                    files.transfer()
                    let duration = spec.trimEnd - spec.trimStart
                    subscriber.putNext(.complete(thumb: files.thumbnailPath, video: files.videoPath, keyFrame: range.keyFrame.map { max(0, min($0, duration - 0.05)) }))
                } else {
                    subscriber.putNext(.error)
                }
                subscriber.putCompletion()
            })
            return ActionDisposable {
                export.dispose()
                files.removeUnclaimed()
            }
        } |> runOn(Queue(name: "org.telegram.edited-avatar-export"))
    }

    private static func composition(_ session: PlatformVideoEditSession, _ geometry: EditedAvatarVideoGeometry) -> AnyObject? {
        session.composition(size: geometry.size, transform: geometry.transform)
    }

    private func composition(_ crop: VideoAvatarCrop) -> AnyObject? {
        geometry.cropped(selection: crop.rect, viewSize: crop.size).flatMap { Self.composition(session, $0) }
    }

    private func range(_ trim: VideoAvatarTrim, keyFrame: Double?) -> EditedAvatarVideoRange? {
        EditedAvatarVideoRange(duration: duration, leftTrim: trim.start, rightTrim: trim.end, keyFrame: keyFrame)
    }
}
