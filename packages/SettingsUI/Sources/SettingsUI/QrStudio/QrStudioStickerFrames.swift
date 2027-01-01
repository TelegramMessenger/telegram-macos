import ImageDecodeXPC
import Foundation
import PlatformServices
import LoomApp; import LoomUI; import LoomCore
import SwiftSignalKit
import TelegramCore
import TelegramContext

private let qrStudioPhasedFrames = NSMapTable<NSString, QrStudioExportSticker>.strongToWeakObjects()
private let qrStudioPhasedEpoch = QrStudioClock.uptime

final class QrStudioPhasedAnimation {
    private static let animationKey = "qrPhasedFrames"

    let file: TelegramMediaFile
    private var members: [ObjectIdentifier: (layer: SimpleLayer, group: Int)] = [:]
    private var firstFrameDisposable: Disposable?
    private var framesDisposable: Disposable?
    private var placeholder: ImageDecodeTask?
    private var firstFrame: LoomPixelImage?
    private var frames: QrStudioExportSticker?
    private var isPaused = false

    var hasPreview: Bool { frames != nil || firstFrame != nil }
    var onFirstFrame: (() -> Void)?

    init(context: any AccountContextProtocol, file: TelegramMediaFile, pointSize: CGSize, tint: PlatformColor? = nil, placeholderColor: PlatformColor?) {
        self.file = file
        let pixelSide = Int(floor(max(pointSize.width, pointSize.height) * System.backingScale))
        let framesKey = "\(file.fileId.id)-\(pixelSide)-\(tint?.loomSRGBHex ?? "none")"
        if let frames = qrStudioPhasedFrames.object(forKey: framesKey as NSString) {
            self.frames = frames
            return
        }
        if let placeholderColor {
            placeholder = qrStudioStickerPlaceholder(file: file, size: pointSize, scale: min(2, System.backingScale), color: placeholderColor) { [weak self] image in
                guard let self, !self.hasPreview else { return }
                self.show(image)
            }
        }
        self.firstFrameDisposable = (qrStudioDecodeExportSticker(context: context, file: file, pixelSide: pixelSide, tint: tint, firstFrameOnly: true)
        |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, self.frames == nil, let image = result?.frames.first else { return }
            self.show(image)
        })
        self.framesDisposable = (qrStudioDecodeExportSticker(context: context, file: file, pixelSide: pixelSide, tint: tint, firstFrameOnly: false)
        |> deliverOnMainQueue).start(next: { [weak self] frames in
            guard let self, let frames else { return }
            qrStudioPhasedFrames.setObject(frames, forKey: framesKey as NSString)
            self.frames = frames
            let startsFromFirstFrame = self.firstFrame != nil
            for (layer, group) in self.members.values {
                if !startsFromFirstFrame { qrStudioFade(layer) }
                self.apply(layer, group: group, startsFromFirstFrame: startsFromFirstFrame)
            }
            self.firstFrame = nil
            self.firstFrameDisposable?.dispose()
            self.onFirstFrame?()
            self.onFirstFrame = nil
        })
    }

    private func show(_ image: LoomPixelImage) {
        firstFrame = image
        for member in members.values { member.layer.contents = image }
        onFirstFrame?()
        onFirstFrame = nil
    }

    deinit {
        self.firstFrameDisposable?.dispose()
        self.framesDisposable?.dispose()
    }

    func setPaused(_ isPaused: Bool) {
        guard self.isPaused != isPaused else { return }
        self.isPaused = isPaused
        for (layer, group) in self.members.values { self.apply(layer, group: group) }
    }

    private func apply(_ layer: SimpleLayer, group: Int, startsFromFirstFrame: Bool = false) {
        guard let frames = self.frames, !frames.frames.isEmpty else {
            layer.contents = self.firstFrame
            return
        }
        let plan = qrStudioMotion("frames", .int(frames.frames.count), .double(frames.period), .int(group), .int(qrStudioPhaseGroupCount),
            .double(qrStudioPhasedEpoch), .double(QrStudioClock.uptime), .bool(isPaused), .bool(startsFromFirstFrame))
        LoomHostedKeyframes.sequence(plan, frames: frames.frames, on: layer, key: Self.animationKey)
    }

    func attach(_ layer: SimpleLayer, group: Int) {
        let key = ObjectIdentifier(layer)
        if self.members[key]?.group == group { return }
        self.members[key] = (layer, group)
        self.apply(layer, group: group)
    }

    func detach(_ layer: SimpleLayer) {
        guard self.members.removeValue(forKey: ObjectIdentifier(layer)) != nil else { return }
        layer.removeAnimation(forKey: Self.animationKey)
    }
}
