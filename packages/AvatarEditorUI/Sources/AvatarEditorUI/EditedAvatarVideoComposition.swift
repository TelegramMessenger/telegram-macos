import Foundation
import AVFoundation
import LoomAppKit
import LoomCore
import SwiftSignalKit
import TelegramMediaImages

struct EditedAvatarVideoGeometry {
    let size: CGSize
    let transform: CGAffineTransform

    init?(naturalSize: CGSize, transform: CGAffineTransform) {
        guard naturalSize.width.isFinite, naturalSize.height.isFinite, naturalSize.width > 0, naturalSize.height > 0, [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty].allSatisfy({ $0.isFinite }) else { return nil }
        let bounds = CGRect(origin: .zero, size: naturalSize).applying(transform)
        guard bounds.minX.isFinite, bounds.minY.isFinite, bounds.maxX.isFinite, bounds.maxY.isFinite, bounds.width > 0, bounds.height > 0 else { return nil }
        let determinant = transform.a * transform.d - transform.b * transform.c
        guard determinant.isFinite, determinant != 0 else { return nil }
        self.size = bounds.size
        self.transform = transform.concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
    }

    func cropped(selection: CGRect, viewSize: CGSize) -> EditedAvatarVideoGeometry? {
        guard viewSize.width.isFinite, viewSize.height.isFinite, viewSize.width > 0, viewSize.height > 0, selection.origin.x.isFinite, selection.origin.y.isFinite, selection.width.isFinite, selection.height.isFinite, selection.width > 0, selection.height > 0 else { return nil }
        let scaleX = self.size.width / viewSize.width
        let scaleY = self.size.height / viewSize.height
        let rect = CGRect(x: selection.minX * scaleX, y: selection.minY * scaleY, width: selection.width * scaleX, height: selection.height * scaleY)
        guard rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite else { return nil }
        let bounded = rect.intersection(CGRect(origin: .zero, size: self.size))
        guard !bounded.isNull, bounded.width > 0, bounded.height > 0 else { return nil }
        let side = min(bounded.width, bounded.height)
        let outputSide = max(16, floor(side / 16) * 16)
        let scale = outputSide / side
        let transform = self.transform.concatenating(CGAffineTransform(translationX: -bounded.minX, y: -bounded.minY)).concatenating(CGAffineTransform(scaleX: scale, y: scale))
        guard scale.isFinite, [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty].allSatisfy({ $0.isFinite }) else { return nil }
        return EditedAvatarVideoGeometry(size: CGSize(width: outputSide, height: outputSide), transform: transform)
    }

    private init(size: CGSize, transform: CGAffineTransform) {
        self.size = size
        self.transform = transform
    }
}

func editedAvatarVideoComposition(track: AVAssetTrack, duration: CMTime, selection: CGRect? = nil, viewSize: CGSize? = nil) -> AVVideoComposition? {
    guard duration.isNumeric, duration > .zero, var geometry = EditedAvatarVideoGeometry(naturalSize: track.naturalSize, transform: track.preferredTransform) else { return nil }
    if let selection {
        guard let viewSize, let cropped = geometry.cropped(selection: selection, viewSize: viewSize) else { return nil }
        geometry = cropped
    }
    let composition = AVMutableVideoComposition()
    composition.renderSize = geometry.size
    composition.frameDuration = CMTime(value: 1, timescale: 30)
    let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
    layer.setTransform(geometry.transform, at: .zero)
    let instruction = AVMutableVideoCompositionInstruction()
    instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
    instruction.layerInstructions = [layer]
    composition.instructions = [instruction]
    return composition
}

func prepareEditedAvatarVideo(_ asset: AVAsset) -> (composition: AVMutableComposition, track: AVMutableCompositionTrack)? {
    guard let source = asset.tracks(withMediaType: .video).first, source.timeRange.duration.isNumeric, source.timeRange.duration > .zero, EditedAvatarVideoGeometry(naturalSize: source.naturalSize, transform: source.preferredTransform) != nil else { return nil }
    let composition = AVMutableComposition()
    guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
    do {
        try track.insertTimeRange(source.timeRange, of: source, at: .zero)
        track.preferredTransform = source.preferredTransform
        return (composition, track)
    } catch {
        return nil
    }
}

final class EditedAvatarVideo {
    let duration: Double
    let renderSize: CGSize
    private let holder: AVAsset
    private let asset: AVComposition
    private let track: AVAssetTrack
    private let item: AVPlayerItem
    private let player: AVPlayer
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?

    init?(path: String) {
        let holder = AVURLAsset(url: URL(fileURLWithPath: path))
        guard let prepared = prepareEditedAvatarVideo(holder),
              canStartAvatarVideo(duration: prepared.composition.duration.seconds),
              let composition = editedAvatarVideoComposition(track: prepared.track, duration: prepared.composition.duration) else { return nil }
        self.holder = holder
        asset = prepared.composition
        track = prepared.track
        duration = prepared.composition.duration.seconds
        renderSize = composition.renderSize
        item = AVPlayerItem(asset: prepared.composition)
        item.videoComposition = composition
        player = AVPlayer(playerItem: item)
    }

    func playerLayer() -> LoomSizedLayer {
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        return LoomSizedLayer(layer: layer) { _ in }
    }

    func seek(to position: Double, in trim: VideoAvatarTrim) -> Double? {
        guard let range = range(trim, keyFrame: position) else { return nil }
        stop()
        item.forwardPlaybackEndTime = CMTimeRangeGetEnd(range.timeRange)
        player.seek(to: range.thumbnailTime, toleranceBefore: .zero, toleranceAfter: .zero)
        return range.thumbnailTime.seconds
    }

    func play(progress: @escaping (Double) -> Void, ended: @escaping () -> Void) {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.032, preferredTimescale: 1_000_000_000), queue: .main) { time in
            if time.isNumeric { progress(time.seconds) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { _ in ended() }
        player.play()
    }

    func stop() {
        player.pause()
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
    }

    func thumbnails(crop: VideoAvatarCrop, count: Int, tile: Double) -> Signal<([LoomPixelImage], Bool), NoError>? {
        composition(crop).map { generateVideoScrubberThumbs(for: asset, composition: $0, size: CGSize(width: tile, height: tile), count: count, gradually: true, blur: true) }
    }

    func preview(at frame: Double, in trim: VideoAvatarTrim, crop: VideoAvatarCrop, small: Double) -> Signal<(LoomPixelImage?, LoomPixelImage?), NoError>? {
        guard let composition = composition(crop), let range = range(trim, keyFrame: frame) else { return nil }
        return generateVideoAvatarPreview(for: asset, composition: composition, highSize: crop.rect.size, lowSize: CGSize(width: small, height: small), at: range.thumbnailTime.seconds)
    }

    func export(crop: VideoAvatarCrop, trim: VideoAvatarTrim, frame: Double?) -> Signal<VideoAvatarGeneratorState, NoError>? {
        guard let composition = composition(crop), range(trim, keyFrame: frame) != nil else { return nil }
        return generateEditedAvatarVideo(asset, composition: composition, quality: AVAssetExportPresetMediumQuality, leftTrim: trim.start, rightTrim: trim.end, keyFrame: frame)
    }

    private func composition(_ crop: VideoAvatarCrop) -> AVVideoComposition? {
        editedAvatarVideoComposition(track: track, duration: asset.duration, selection: crop.rect, viewSize: crop.size)
    }

    private func range(_ trim: VideoAvatarTrim, keyFrame: Double?) -> EditedAvatarVideoRange? {
        EditedAvatarVideoRange(duration: duration, leftTrim: trim.start, rightTrim: trim.end, keyFrame: keyFrame)
    }
}
