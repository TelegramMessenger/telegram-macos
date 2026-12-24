import ImageDecodeXPC
import Foundation
import PlatformServices
import LoomUI; import LoomCore
import SwiftSignalKit
import TelegramCore
import TelegramContext

func qrStudioTintKey(_ color: PlatformColor?) -> String {
    guard let c = color?.sRGB else { return "none" }
    return String(format: "%.4f-%.4f-%.4f-%.4f", Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), Double(c.alphaComponent))
}

private let qrStudioPhasedFrames = NSMapTable<NSString, QrStudioExportSticker>.strongToWeakObjects()
private let qrStudioPhasedEpoch = ProcessInfo.processInfo.systemUptime

private extension QrStudioExportSticker {
    func play(on layer: SimpleLayer, key: String, group: Int, epoch: Double, paused: Bool, first: Bool) {
        let plan = qrStudioMotion("frames", .int(frames.count), .double(period), .int(group), .int(qrStudioPhaseGroupCount),
            .double(epoch), .double(ProcessInfo.processInfo.systemUptime), .bool(paused), .bool(first))
        LoomHostedKeyframes.sequence(plan, frames: frames, on: layer, key: key)
    }
}

private final class QrStudioPhaseMember {
    weak var layer: SimpleLayer?
    let group: Int
    init(layer: SimpleLayer, group: Int) { self.layer = layer; self.group = group }
}

final class QrStudioPhasedAnimation {
    private static let animationKey = "qrPhasedFrames"

    let file: TelegramMediaFile
    private var members: [ObjectIdentifier: QrStudioPhaseMember] = [:]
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
        let tintKey = qrStudioTintKey(tint)
        let pixelSide = Int(floor(max(pointSize.width, pointSize.height) * System.backingScale))
        let framesKey = "\(file.fileId.id)-\(pixelSide)-\(tintKey)"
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
            for member in self.members.values {
                guard let layer = member.layer else { continue }
                if !startsFromFirstFrame { qrStudioFade(layer) }
                self.apply(layer, group: member.group, startsFromFirstFrame: startsFromFirstFrame)
            }
            self.firstFrame = nil
            self.firstFrameDisposable?.dispose()
            self.onFirstFrame?()
            self.onFirstFrame = nil
        })
    }

    private func show(_ image: LoomPixelImage) {
        firstFrame = image
        for member in members.values { member.layer?.contents = image }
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
        for member in self.members.values {
            if let layer = member.layer { self.apply(layer, group: member.group) }
        }
    }

    private func apply(_ layer: SimpleLayer, group: Int, startsFromFirstFrame: Bool = false) {
        guard let frames = self.frames, !frames.frames.isEmpty else {
            layer.contents = self.firstFrame
            return
        }
        frames.play(on: layer, key: Self.animationKey, group: group, epoch: qrStudioPhasedEpoch, paused: isPaused, first: startsFromFirstFrame)
    }

    func attach(_ layer: SimpleLayer, group: Int) {
        let key = ObjectIdentifier(layer)
        if let current = self.members[key], current.layer === layer, current.group == group { return }
        self.members[key] = QrStudioPhaseMember(layer: layer, group: group)
        self.apply(layer, group: group)
    }

    func detach(_ layer: SimpleLayer) {
        guard self.members.removeValue(forKey: ObjectIdentifier(layer)) != nil else { return }
        layer.removeAnimation(forKey: Self.animationKey)
    }
}

private let qrStudioPlaneFrames = NSMapTable<NSNumber, QrStudioExportSticker>.strongToWeakObjects()

final class QrStudioPlaneLayer: SimpleLayer {
    private static let animationKey = "frames"

    private var pixelSide = 0
    private(set) var sticker: QrStudioExportSticker?
    private var disposable: Disposable?

    override init() {
        super.init()
        self.contentsGravity = .resizeAspect
    }

    override init(layer: Any) { super.init(layer: layer) }
    required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.disposable?.dispose() }

    func update(pointSize: CGSize) {
        let pixelSide = Int(floor(min(pointSize.width, pointSize.height) * System.backingScale))
        guard pixelSide != self.pixelSide, pixelSide > 0 else { return }
        self.pixelSide = pixelSide
        if let sticker = qrStudioPlaneFrames.object(forKey: NSNumber(value: pixelSide)) {
            self.apply(sticker)
            return
        }
        self.disposable?.dispose()
        self.disposable = (Signal<QrStudioExportSticker?, NoError> { subscriber in
            subscriber.putNext(qrStudioDecodeExportPlane(pixelSide: pixelSide))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(Queue.concurrentDefaultQueue()) |> deliverOnMainQueue).start(next: { [weak self] sticker in
            guard let self, let sticker, self.pixelSide == pixelSide else { return }
            qrStudioPlaneFrames.setObject(sticker, forKey: NSNumber(value: pixelSide))
            self.apply(sticker)
        })
    }

    private func apply(_ sticker: QrStudioExportSticker) {
        self.sticker = sticker
        qrStudioNoActions {
            sticker.play(on: self, key: Self.animationKey, group: 0, epoch: ProcessInfo.processInfo.systemUptime, paused: false, first: false)
        }
    }
}
